import Foundation
import CoreGraphics
import CoreVideo
import Vision

/// What the monitors show while a PTZ camera follows someone.
struct PTZTrackStatus: Equatable {
    /// Outline of the person followed (picture 0…1, origin top-left); nil until found.
    var box: CGRect?
    /// Unseen for a while: the camera holds still and waits for them ("Person lost, waiting...").
    var lost: Bool
}

/// Finds people in a PTZ camera's own picture with Vision (body pose, ~10 per second on a utility queue: never
/// the render or audio thread, main only receives the result) and lets `PTZFramer` decide how to move.
final class PTZTracker {
    typealias Output = (_ cmd: (pan: Double, tilt: Double), _ box: CGRect?, _ lost: Bool) -> Void
    private let q = DispatchQueue(label: "hongmix.ptz.tracker", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var framer: PTZFramer
    private weak var input: InputSource?
    private let output: Output
    private let request = VNDetectHumanBodyPoseRequest()
    private let start = DispatchTime.now().uptimeNanoseconds

    init(input: InputSource, pick: CGPoint?, output: @escaping Output) {
        self.input = input
        self.framer = PTZFramer(pick: pick)
        self.output = output
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now(), repeating: 0.1, leeway: .milliseconds(20))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    /// Stops the timer; a frame being analysed is dropped (its result never reaches main).
    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        let now = Double(DispatchTime.now().uptimeNanoseconds &- start) / 1e9
        var people: [PTZTrackPerson] = []
        // no picture (signal lost, stale): nobody seen, the framer holds and then reports lost
        if let input, input.video.age < 0.5, let pb = input.video.latest() {
            let h = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
            if (try? h.perform([request])) != nil {
                people = (request.results ?? []).compactMap(Self.person)
            }
        }
        let cmd = framer.step(people, now: now)
        let box = framer.target?.box, lost = framer.lost
        DispatchQueue.main.async { [weak self] in
            guard self?.timer != nil else { return }
            self?.output(cmd, box, lost)
        }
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
        return PTZTrackPerson(eyes: mid(p(.leftEye), p(.rightEye)) ?? p(.nose),
                              shoulders: mid(p(.leftShoulder), p(.rightShoulder)),
                              hips: mid(p(.leftHip), p(.rightHip)), box: box)
    }
}
