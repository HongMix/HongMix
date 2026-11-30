import Foundation
import CoreMediaIO
import CoreVideo
import IOKit.audio
import os.log

private let log = Logger(subsystem: "com.hongseunghoon.HongMix.CameraExtension", category: "camera")

/// Shared with HongMix (VirtualCamera.swift): the names HongMix looks for.
enum VirtualCameraIDs {
    static let deviceName = "HongMix Virtual Camera"
    static let deviceID = UUID(uuidString: "6B1C4A5E-2D7F-4E61-9C3A-48F1D2B7A901")!
    static let sourceID = UUID(uuidString: "6B1C4A5E-2D7F-4E61-9C3A-48F1D2B7A902")!
    static let sinkID = UUID(uuidString: "6B1C4A5E-2D7F-4E61-9C3A-48F1D2B7A903")!
    static let width: Int32 = 1920, height: Int32 = 1080, fps: Int32 = 30
}

final class VirtualCameraProvider: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!
    private var device: VirtualCameraDevice!

    init(clientQueue: DispatchQueue?) {
        super.init()
        provider = CMIOExtensionProvider(source: self, clientQueue: clientQueue)
        device = VirtualCameraDevice()
        do { try provider.addDevice(device.device) } catch { fatalError("addDevice: \(error)") }
    }

    func connect(to client: CMIOExtensionClient) throws {}
    func disconnect(from client: CMIOExtensionClient) {}
    var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer] }
    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let p = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) { p.manufacturer = "HongMix" }
        return p
    }
    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {}
}

/// One camera with a source stream (what apps see) and a sink stream (what HongMix sends).
/// Without frames from HongMix (or more than half a second without one) apps get black.
final class VirtualCameraDevice: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!
    private var source: VirtualCameraStream!
    private var sink: VirtualCameraSink!
    private let queue = DispatchQueue(label: "hongmix.virtualcam", qos: .userInteractive)
    private var formatDescription: CMFormatDescription!
    private var pool: CVPixelBufferPool!
    private var timer: DispatchSourceTimer?
    private var streaming = 0                  // apps reading the camera
    private var sinkClient: CMIOExtensionClient?
    private var lastSinkFrame: UInt64 = 0      // host time (ns) of the last frame from HongMix

    override init() {
        super.init()
        device = CMIOExtensionDevice(localizedName: VirtualCameraIDs.deviceName, deviceID: VirtualCameraIDs.deviceID,
                                     legacyDeviceID: nil, source: self)
        CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: kCVPixelFormatType_32BGRA,
                                       width: VirtualCameraIDs.width, height: VirtualCameraIDs.height,
                                       extensions: nil, formatDescriptionOut: &formatDescription)
        let attrs: [CFString: Any] = [kCVPixelBufferWidthKey: VirtualCameraIDs.width, kCVPixelBufferHeightKey: VirtualCameraIDs.height,
                                      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                                      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)
        let frame = CMTime(value: 1, timescale: VirtualCameraIDs.fps)
        let format = CMIOExtensionStreamFormat(formatDescription: formatDescription, maxFrameDuration: frame,
                                               minFrameDuration: frame, validFrameDurations: nil)
        source = VirtualCameraStream(id: VirtualCameraIDs.sourceID, format: format, device: self)
        sink = VirtualCameraSink(id: VirtualCameraIDs.sinkID, format: format, device: self)
        do {
            try device.addStream(source.stream)
            try device.addStream(sink.stream)
        } catch { fatalError("addStream: \(error)") }
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.deviceTransportType, .deviceModel] }
    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let p = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) { p.transportType = kIOAudioDeviceTransportTypeVirtual }
        if properties.contains(.deviceModel) { p.model = "HongMix" }
        return p
    }
    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}

    // MARK: Apps reading the camera

    func startStreaming() {
        queue.async { [self] in
            streaming += 1
            guard timer == nil else { return }
            // black while HongMix sends nothing
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: 1.0 / Double(VirtualCameraIDs.fps), leeway: .milliseconds(2))
            t.setEventHandler { [weak self] in self?.placeholderTick() }
            t.resume()
            timer = t
        }
    }

    func stopStreaming() {
        queue.async { [self] in
            streaming = max(0, streaming - 1)
            if streaming == 0 { timer?.cancel(); timer = nil }
        }
    }

    private func placeholderTick() {
        let now = DispatchTime.now().uptimeNanoseconds
        guard streaming > 0, now - lastSinkFrame > 500_000_000 else { return }
        var pb: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb) == kCVReturnSuccess, let pb else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb) { memset(base, 0, CVPixelBufferGetDataSize(pb)) }
        // memset leaves alpha at 0; apps ignore alpha for a camera, but set it opaque anyway
        if let base = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt32.self) {
            let n = CVPixelBufferGetDataSize(pb) / 4
            for i in 0..<n { base[i] = 0xFF00_0000 }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        send(pb, hostTime: now)
    }

    private func send(_ pb: CVPixelBuffer, hostTime: UInt64) {
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: VirtualCameraIDs.fps),
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var desc: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &desc)
        var sb: CMSampleBuffer?
        guard let desc, CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescription: desc,
                                                                 sampleTiming: &timing, sampleBufferOut: &sb) == noErr, let sb else { return }
        source.stream.send(sb, discontinuity: [], hostTimeInNanoseconds: hostTime)
    }

    // MARK: HongMix sending frames

    func startSink(_ client: CMIOExtensionClient) {
        queue.async { [self] in
            sinkClient = client
            consume(client)
        }
    }

    func stopSink() { queue.async { [self] in sinkClient = nil } }

    private func consume(_ client: CMIOExtensionClient) {
        sink.stream.consumeSampleBuffer(from: client) { [weak self] sb, sequence, _, _, error in
            guard let self else { return }
            self.queue.async {
                guard self.sinkClient === client else { return }
                if let sb, let pb = CMSampleBufferGetImageBuffer(sb) {
                    let now = DispatchTime.now().uptimeNanoseconds
                    self.lastSinkFrame = now
                    if self.streaming > 0 { self.send(pb, hostTime: now) }
                    self.sink.stream.notifyScheduledOutputChanged(
                        CMIOExtensionScheduledOutput(sequenceNumber: sequence, hostTimeInNanoseconds: now))
                } else if let error {
                    log.debug("consume: \(error.localizedDescription, privacy: .public)")
                }
                // next frame (a short pause after an error, so a stopped client doesn't spin)
                if sb == nil {
                    self.queue.asyncAfter(deadline: .now() + 0.01) { if self.sinkClient === client { self.consume(client) } }
                } else {
                    self.consume(client)
                }
            }
        }
    }
}

/// The stream apps read.
final class VirtualCameraStream: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    private let format: CMIOExtensionStreamFormat
    private unowned let device: VirtualCameraDevice

    init(id: UUID, format: CMIOExtensionStreamFormat, device: VirtualCameraDevice) {
        self.format = format
        self.device = device
        super.init()
        stream = CMIOExtensionStream(localizedName: VirtualCameraIDs.deviceName, streamID: id, direction: .source,
                                     clockType: .hostTime, source: self)
    }

    var formats: [CMIOExtensionStreamFormat] { [format] }
    var availableProperties: Set<CMIOExtensionProperty> { [.streamActiveFormatIndex, .streamFrameDuration] }
    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let p = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { p.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { p.frameDuration = CMTime(value: 1, timescale: VirtualCameraIDs.fps) }
        return p
    }
    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}
    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool { true }
    func startStream() throws { device.startStreaming() }
    func stopStream() throws { device.stopStreaming() }
}

/// The stream HongMix writes into (a sink, like OBS's virtual camera).
final class VirtualCameraSink: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    private let format: CMIOExtensionStreamFormat
    private unowned let device: VirtualCameraDevice
    private var client: CMIOExtensionClient?

    init(id: UUID, format: CMIOExtensionStreamFormat, device: VirtualCameraDevice) {
        self.format = format
        self.device = device
        super.init()
        stream = CMIOExtensionStream(localizedName: "HongMix Sink", streamID: id, direction: .sink,
                                     clockType: .hostTime, source: self)
    }

    var formats: [CMIOExtensionStreamFormat] { [format] }
    var availableProperties: Set<CMIOExtensionProperty> {
        [.streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize, .streamSinkBuffersRequiredForStartup,
         .streamSinkBufferUnderrunCount, .streamSinkEndOfData]
    }
    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let p = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { p.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { p.frameDuration = CMTime(value: 1, timescale: VirtualCameraIDs.fps) }
        if properties.contains(.streamSinkBufferQueueSize) { p.sinkBufferQueueSize = 1 }
        if properties.contains(.streamSinkBuffersRequiredForStartup) { p.sinkBuffersRequiredForStartup = 1 }
        return p
    }
    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}
    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        self.client = client
        return true
    }
    func startStream() throws { if let client { device.startSink(client) } }
    func stopStream() throws { device.stopSink() }
}
