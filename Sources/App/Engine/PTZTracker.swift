import Foundation
import CoreGraphics
import Combine
import CoreImage
import CoreVideo
import Vision

/// Tracking on a PTZ camera: changes only when it's found / lost (the controller publishes it, so the PTZ
/// module and buttons redraw only then, not on every analysed frame).
struct PTZTrackStatus: Equatable {
    /// Someone has been found (the outline is in `PTZTrackOutline`).
    var found: Bool
    /// Unseen for a while: the camera holds still and waits for them ("Person lost, waiting...").
    var lost: Bool
}

/// Outline of the person followed (picture 0…1, origin top-left; nil until found). Updated up to 10× a second:
/// only the camera tile's overlay observes it.
final class PTZTrackOutline: ObservableObject {
    @Published var box: CGRect?
}

/// Finds people in a PTZ camera's own picture with Vision (body pose, ~10 per second on a utility queue: never
/// the render or audio thread, main only receives the result) and lets `PTZFramer` decide how to move.
final class PTZTracker {
    typealias Output = (_ cmd: (pan: Double, tilt: Double, zoom: Double), _ box: CGRect?, _ lost: Bool) -> Void
    private let q = DispatchQueue(label: "hongmix.ptz.tracker", qos: .utility, autoreleaseFrequency: .workItem)
    private var timer: DispatchSourceTimer?
    private var framer: PTZFramer
    private weak var input: InputSource?
    private let output: Output
    private let request = VNDetectHumanBodyPoseRequest()
    /// Analysed small (640 wide): cheap, and the previous frame is kept without holding a camera buffer.
    private let ci = CIContext(options: [.cacheIntermediates: false, .priorityRequestLow: true])
    private var previous: CGImage?
    static let width: CGFloat = 640
    private let start = DispatchTime.now().uptimeNanoseconds

    init(input: InputSource, pick: CGPoint?, framing: PTZFraming, output: @escaping Output) {
        self.input = input
        self.framer = PTZFramer(pick: pick, framing: framing)
        self.output = output
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now(), repeating: 0.1, leeway: .milliseconds(20))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    /// Follow whoever is at this point of the picture (0…1, top-left) instead.
    func pick(_ at: CGPoint) { q.async { self.framer.repick(at) } }

    /// Another shot / zoom setting while following the same person.
    func setFraming(_ f: PTZFraming) { q.async { self.framer.framing = f } }

    /// Stops the timer; a frame being analysed is dropped (its result never reaches main).
    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        let now = Double(DispatchTime.now().uptimeNanoseconds &- start) / 1e9
        var people: [PTZTrackPerson] = []
        var scene: CGVector?
        // no picture (signal lost, stale): nobody seen, the framer holds and then reports lost
        if let input, input.video.age < 0.5, let pb = input.video.latest(), let small = Self.small(pb, ci) {
            // how far the background slid since the last frame: the camera's own motion as the picture shows it
            var reqs: [VNRequest] = [request]
            let reg = previous.map { VNTranslationalImageRegistrationRequest(targetedCGImage: $0) }
            if let reg { reqs.append(reg) }
            if (try? VNImageRequestHandler(cgImage: small, orientation: .up).perform(reqs)) != nil {
                people = (request.results ?? []).compactMap(Self.person)
                if !people.isEmpty, let data = small.dataProvider?.data, let px = CFDataGetBytePtr(data),
                   small.bitsPerPixel == 32, CFDataGetLength(data) >= small.bytesPerRow * small.height {
                    for k in people.indices {
                        people[k].look = PTZLook(rgba: px, width: small.width, height: small.height,
                                                 rowBytes: small.bytesPerRow, of: people[k])
                    }
                }
                if let t = (reg?.results?.first as? VNImageTranslationAlignmentObservation)?.alignmentTransform {
                    // content moved right → tx > 0; moved down (screen) → ty < 0 (Vision's y is up)
                    scene = CGVector(dx: t.tx / CGFloat(small.width), dy: -t.ty / CGFloat(small.height))
                }
            }
            previous = small
        } else { previous = nil }
        let cmd = framer.step(people, scene: scene, now: now)
        let box = framer.target?.box, lost = framer.lost
        DispatchQueue.main.async { [weak self] in
            guard self?.timer != nil else { return }
            self?.output(cmd, box, lost)
        }
    }

    /// The camera frame scaled down to `width` (aspect kept), as a CGImage.
    private static func small(_ pb: CVPixelBuffer, _ ci: CIContext) -> CGImage? {
        let img = CIImage(cvPixelBuffer: pb)
        guard img.extent.width > 0 else { return nil }
        let s = min(1, width / img.extent.width)
        let scaled = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        // RGBA8 sRGB: PTZLook reads the clothing colours straight from these bytes
        return ci.createCGImage(scaled, from: scaled.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    /// Vision's body points (origin bottom-left) → picture coordinates (origin top-left), confident points only.
    private static func person(_ o: VNHumanBodyPoseObservation) -> PTZTrackPerson? {
        guard let pts = try? o.recognizedPoints(.all) else { return nil }
        func p(_ n: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let q = pts[n], q.confidence > 0.3 else { return nil }
            return CGPoint(x: q.location.x, y: 1 - q.location.y)
        }
        func mid(_ a: CGPoint?, _ b: CGPoint?) -> CGPoint? {
            switch (a, b) {
            case let (a?, b?): return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            default: return a ?? b
            }
        }
        let found = pts.values.filter { $0.confidence > 0.3 }.map { CGPoint(x: $0.location.x, y: 1 - $0.location.y) }
        guard found.count >= 3 else { return nil }
        let xs = found.map(\.x), ys = found.map(\.y)
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        let eyes = mid(p(.leftEye), p(.rightEye))
        return PTZTrackPerson(eyes: eyes ?? p(.nose),
                              shoulders: mid(p(.leftShoulder), p(.rightShoulder)),
                              hips: mid(p(.leftHip), p(.rightHip)), eyesGuessed: eyes == nil, box: box)
    }
}
