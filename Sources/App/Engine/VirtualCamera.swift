import Foundation
import CoreMediaIO
import CoreMedia
import CoreVideo
import VideoToolbox
import SystemExtensions

/// Virtual Camera: HongMix as a webcam in Zoom, Teams, browsers … (like OBS's virtual camera).
/// The camera itself is a CoreMediaIO Camera Extension inside HongMix.app (Sources/CameraExtension); it needs a
/// build signed with an Apple developer team (scripts/build-cli.sh embeds it when tools/virtualcam was built).
/// HongMix renders the chosen source into a display slot and pushes it, 30 times a second at 1920×1080, into the
/// camera's sink stream. Main thread, except the frame pump (own queue).
final class VirtualCamera: NSObject, ObservableObject {
    static let shared = VirtualCamera()
    static let deviceName = "HongMix Virtual Camera"
    static let extensionID = "com.hongseunghoon.HongMix.CameraExtension"
    static let sourceKey = "virtualCameraSource"

    enum State: Equatable {
        case off, installing, needsApproval, waitingForCamera, running
        case failed(String)
    }
    @Published private(set) var state: State = .off
    @Published private(set) var source: BusSource = .program

    /// The extension is inside this build (signed builds only).
    var isBundled: Bool {
        let dir = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/SystemExtensions/\(VirtualCamera.extensionID).systemextension")
        return FileManager.default.fileExists(atPath: dir.path)
    }

    private weak var engine: SwitcherEngine?
    private var slot: Int?
    private let pumpQueue = DispatchQueue(label: "hongmix.virtualcam.pump", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var deviceID: CMIOObjectID = 0
    private var sinkID: CMIOStreamID = 0
    private var queue: Unmanaged<CMSimpleQueue>?      // under queueLock (main thread sets it, the pump reads it)
    private let queueLock = NSLock()
    private var transfer: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?
    private var waitTries = 0

    override init() {
        super.init()
        if let d = UserDefaults.standard.data(forKey: VirtualCamera.sourceKey),
           let s = try? JSONDecoder().decode(BusSource.self, from: d) { source = s }
    }

    // MARK: Main thread

    func setSource(_ s: BusSource) {
        source = s
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: VirtualCamera.sourceKey) }
        if let k = slot { engine?.setDisplaySource(k, s) }
    }

    /// Start sending: installs the camera the first time (macOS asks the user to allow it once).
    func start(engine: SwitcherEngine) {
        self.engine = engine
        guard state == .off || isFailed else { return }
        guard isBundled else {
            state = .failed(L("이 빌드에는 가상 카메라가 들어 있지 않습니다 (개발자 서명 빌드 필요)."))
            return
        }
        if findDevice() { connect() } else { install() }
    }

    func stop() {
        stopPump()
        if let k = slot { engine?.releaseDisplaySlot(k) }
        slot = nil
        state = .off
    }

    /// Remove the camera from macOS (asks for the admin password).
    func uninstall() {
        stop()
        let r = OSSystemExtensionRequest.deactivationRequest(forExtensionWithIdentifier: VirtualCamera.extensionID, queue: .main)
        r.delegate = self
        OSSystemExtensionManager.shared.submitRequest(r)
    }

    private var isFailed: Bool { if case .failed = state { return true }; return false }

    private func install() {
        state = .installing
        let r = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: VirtualCamera.extensionID, queue: .main)
        r.delegate = self
        OSSystemExtensionManager.shared.submitRequest(r)
    }

    /// After install / approval the camera shows up a moment later.
    private func waitForCamera() {
        state = .waitingForCamera
        waitTries = 0
        func poll() {
            guard state == .waitingForCamera else { return }
            if findDevice() { connect(); return }
            waitTries += 1
            if waitTries > 40 { state = .failed(L("가상 카메라가 나타나지 않았습니다. HongMix를 다시 시작해 보세요.")); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: poll)
        }
        poll()
    }

    private func connect() {
        guard let engine else { return }
        guard let sink = findSinkStream() else { state = .failed(L("가상 카메라의 입력 스트림을 찾지 못했습니다.")); return }
        sinkID = sink
        var q: Unmanaged<CMSimpleQueue>?
        let err = CMIOStreamCopyBufferQueue(sinkID, { _, _, _ in }, nil, &q)
        guard err == noErr, let q else { state = .failed(Lf("가상 카메라 연결 실패 (%@)", "\(err)")); return }
        let startErr = CMIODeviceStartStream(deviceID, sinkID)
        guard startErr == noErr else { q.release(); state = .failed(Lf("가상 카메라 시작 실패 (%@)", "\(startErr)")); return }
        queueLock.lock(); queue = q; queueLock.unlock()
        if slot == nil {
            guard let k = engine.claimDisplaySlot() else { state = .failed(L("출력이 너무 많습니다")); return }
            slot = k
        }
        engine.setDisplaySource(slot!, source)
        startPump(slot: engine.displaySlots[slot!])
        state = .running
    }

    // MARK: Frame pump (own queue)

    private func startPump(slot: VideoSlot) {
        let t = DispatchSource.makeTimerSource(queue: pumpQueue)
        t.schedule(deadline: .now(), repeating: 1.0 / 30, leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.pump(slot) }
        t.resume()
        timer = t
    }

    private func stopPump() {
        timer?.cancel()
        timer = nil
        queueLock.lock(); let q = queue; queue = nil; queueLock.unlock()
        let dev = deviceID, sink = sinkID
        pumpQueue.async {
            if dev != 0, sink != 0 { CMIODeviceStopStream(dev, sink) }
            q?.release()
        }
    }

    private func pump(_ slot: VideoSlot) {
        queueLock.lock(); let ref = queue; queueLock.unlock()
        guard let q = ref?.takeUnretainedValue(), let frame = slot.latest() else { return }
        guard CMSimpleQueueGetCount(q) < CMSimpleQueueGetCapacity(q) else { return }   // the camera is behind: skip
        guard let pb = conformed(frame) else { return }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var desc: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &desc)
        var sb: CMSampleBuffer?
        guard let desc, CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescription: desc,
                                                                 sampleTiming: &timing, sampleBufferOut: &sb) == noErr, let sb else { return }
        // the queue owns one reference; the extension side releases it
        if CMSimpleQueueEnqueue(q, element: Unmanaged.passRetained(sb).toOpaque()) != noErr {
            Unmanaged.passUnretained(sb).release()
        }
    }

    /// The camera's format: 1920×1080 BGRA. Program frames already are BGRA; other sizes are scaled.
    private func conformed(_ pb: CVPixelBuffer) -> CVPixelBuffer? {
        let w = 1920, h = 1080
        if CVPixelBufferGetWidth(pb) == w, CVPixelBufferGetHeight(pb) == h,
           CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA { return pb }
        if pool == nil {
            let attrs: [CFString: Any] = [kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
                                          kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                                          kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)
        }
        if transfer == nil { VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &transfer) }
        var out: CVPixelBuffer?
        guard let pool, let transfer, CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &out) == kCVReturnSuccess,
              let out, VTPixelTransferSessionTransferImage(transfer, from: pb, to: out) == noErr else { return nil }
        return out
    }

    // MARK: CoreMediaIO lookup

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func objects(_ object: CMIOObjectID, _ selector: Int) -> [CMIOObjectID] {
        var addr = address(selector)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(object, &addr, 0, nil, size, &used, &ids) == noErr else { return [] }
        return ids
    }

    private static func name(_ object: CMIOObjectID) -> String? {
        var addr = address(kCMIOObjectPropertyName)
        var name: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard CMIOObjectGetPropertyData(object, &addr, 0, nil, size, &used, &name) == noErr, let n = name else { return nil }
        return n.takeRetainedValue() as String
    }

    private func findDevice() -> Bool {
        for d in VirtualCamera.objects(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices)
        where VirtualCamera.name(d) == VirtualCamera.deviceName {
            deviceID = d
            return true
        }
        return false
    }

    private func findSinkStream() -> CMIOStreamID? {
        let streams = VirtualCamera.objects(deviceID, kCMIODevicePropertyStreams)
        return streams.first { VirtualCamera.name($0) == "HongMix Sink" } ?? (streams.count > 1 ? streams[1] : nil)
    }

    /// API: VirtualCameraStart / VirtualCameraStop / VirtualCameraSource (Value = like SetOutputSource).
    var stateText: String {
        switch state {
        case .off: return L("꺼짐")
        case .installing: return L("설치 중…")
        case .needsApproval: return L("시스템 설정에서 허용하세요")
        case .waitingForCamera: return L("카메라 기다리는 중…")
        case .running: return L("켜짐")
        case .failed(let m): return m
        }
    }
}

extension VirtualCamera: OSSystemExtensionRequestDelegate {
    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction { .replace }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        state = .needsApproval
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        if state == .installing || state == .needsApproval { waitForCamera() }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        if state == .off { return }   // uninstall
        state = .failed(Lf("가상 카메라 설치 실패: %@", error.localizedDescription))
    }
}
