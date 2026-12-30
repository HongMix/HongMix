import CoreMedia
import QuartzCore
import Foundation
import os
import VideoToolbox

/// Program for the phones, as H.264. Copies the packets of a running stream when that costs no more, else one light software
/// encoder. One picture for all phones, however many look; nothing runs while nobody does.
final class IntercomPicture {
    static let fps = 15.0
    /// Size and rate, by hand or by themselves.
    var rules = IntercomPictureRules()               // main
    private(set) var step = IntercomPictureRules.steps[0]

    /// Main thread: the picture cannot be made.
    var onFailed: (() -> Void)?
    private(set) var copying = false                 // main: the stream's own packets are used

    private weak var server: IntercomServer?
    private var encoder: Encoder?                    // main
    private weak var tapped: OutputChannel?

    init(server: IntercomServer) { self.server = server }

    /// Main thread, on every change and once a second.
    func update(viewers: Int, outside: Int, engine: SwitcherEngine) {
        rules.tick(CACurrentMediaTime())
        step = rules.now(outside: outside)
        let o = viewers == 0 ? nil : engine.outputs.first {
            $0.canFeedIntercom && max($0.lastKbps, Double($0.config.videoKbps)) <= Double(step.kbps)
        }
        if let t = tapped, t !== o { t.intercomTap(nil) }
        tapped = o
        PacketTap.shared.server = o == nil ? nil : server
        o?.intercomTap(PacketTap.shared)             // again every second: a restarted stream has a new output
        copying = o != nil

        guard viewers > 0, o == nil else {
            encoder?.close(); encoder = nil
            return
        }
        if encoder == nil {
            encoder = Encoder(send: { [weak server] d in
                guard let server else { return }
                server.queue.async { server.sendBinary(d) }
            }, failed: { [weak self] in DispatchQueue.main.async { self?.onFailed?() } })
        }
        encoder?.set(step)
        encoder?.start(engine.programSlot)
    }

    /// nil while the stream's own packets are used (another clock).
    var clock: Int? { copying ? nil : encoder?.clock }
    /// A phone's line is behind.
    func behind(_ peer: String, viewers: Int) { rules.behind(CACurrentMediaTime(), peer, viewers: viewers) }

    /// A viewer needs a full picture. A stream sends its own every few seconds.
    func key() { encoder?.wantKey() }

    func stop() {
        encoder?.close(); encoder = nil
        tapped?.intercomTap(nil); tapped = nil
        PacketTap.shared.server = nil
        copying = false
    }

    /// Hub message 4: flags, milliseconds, Annex B.
    static func header(key: Bool, ms: Int64) -> Data {
        let t = UInt32(truncatingIfNeeded: ms)
        return Data([4, key ? 1 : 0, UInt8(t >> 24), UInt8(t >> 16 & 0xFF), UInt8(t >> 8 & 0xFF), UInt8(t & 0xFF)])
    }

    // MARK: Packets of a running stream

    /// One object for the app's life, so the output thread never holds a dead one.
    final class PacketTap {
        static let shared = PacketTap()
        private struct State { weak var server: IntercomServer?; var begun = false }
        private let lock = OSAllocatedUnfairLock(uncheckedState: State())
        /// nil = off. A new receiver starts with a full picture.
        var server: IntercomServer? {
            get { lock.withLockUnchecked { $0.server } }
            set { lock.withLockUnchecked { s in if s.server !== newValue { s.server = newValue; s.begun = false } } }
        }
        /// Output thread: copy and go.
        static let callback: mc_packet_tap = { user, data, size, key, ms, extra, extraSize in
            guard let user, let data, size > 0 else { return }
            let me = Unmanaged<PacketTap>.fromOpaque(user).takeUnretainedValue()
            guard let server = me.lock.withLockUnchecked({ s -> IntercomServer? in
                if key != 0 { s.begun = true }
                return s.begun ? s.server : nil
            }) else { return }
            var d = IntercomPicture.header(key: key != 0, ms: ms)
            let p = UnsafeBufferPointer(start: data, count: Int(size))
            if key != 0, !IntercomPicture.hasSPS(p), let extra, extraSize > 0 { d.append(extra, count: Int(extraSize)) }
            d.append(p)
            if key != 0 { d = d.prefix(6) + IntercomH264.lowDelay(d.dropFirst(6)) }
            server.queue.async { server.sendBinary(d) }
        }
    }

    /// Does this Annex B picture bring its own parameters (they come first)?
    static func hasSPS(_ p: UnsafeBufferPointer<UInt8>) -> Bool {
        var i = 0
        while i + 3 < min(p.count, 256) {
            if p[i] == 0, p[i + 1] == 0, p[i + 2] == 1 {
                if p[i + 3] & 31 == 7 { return true }
                i += 3
            } else { i += 1 }
        }
        return false
    }

    // MARK: Light encoder

    /// In software on purpose: opening a hardware encoder makes macOS share out the hardware again (a recording could
    /// lose pictures).
    private final class Encoder {
        private let send: (Data) -> Void
        private let failed: () -> Void
        /// Not .utility: with every core busy the phones got 7.8 instead of 15 pictures a second (measured).
        private let queue = DispatchQueue(label: "HongMix.intercom.picture", qos: .userInitiated)
        private var clockwork: DispatchSourceTimer?   // queue
        private var session: VTCompressionSession?   // queue, like everything below
        private var transfer: VTPixelTransferSession?
        private var pool: CVPixelBufferPool?
        private var size = (0, 0)
        private var forceKey = true
        private var step = IntercomPictureRules.steps[0]
        private var closed = false
        private let began = CACurrentMediaTime()
        /// Now, on the clock of the pictures' times: for measuring the delay.
        var clock: Int { Int((CACurrentMediaTime() - began) * 1000) }

        init(send: @escaping (Data) -> Void, failed: @escaping () -> Void) {
            self.send = send; self.failed = failed
        }

        func wantKey() { queue.async { self.forceKey = true } }
        /// Another size makes a new session with the next picture, which is a full one with its own parameters.
        func set(_ s: IntercomPictureRules.Step) {
            queue.async {
                guard s != self.step else { return }
                self.step = s
                if let e = self.session { VTSessionSetProperty(e, key: kVTCompressionPropertyKey_AverageBitRate, value: s.kbps * 1000 as CFTypeRef) }
            }
        }

        /// Its own clock: while the window stands still (macOS can hold the main thread for seconds) the phones' picture goes on.
        /// A picture is left out while the last one is still being made.
        func start(_ slot: VideoSlot) {
            queue.async {
                guard self.clockwork == nil, !self.closed else { return }
                let t = DispatchSource.makeTimerSource(queue: self.queue)
                t.schedule(deadline: .now(), repeating: 1 / IntercomPicture.fps, leeway: .milliseconds(10))
                t.setEventHandler { [weak self, weak slot] in
                    if let self, let pb = slot?.latest() { self.work(pb) }
                }
                t.resume()
                self.clockwork = t
            }
        }

        func close() {
            queue.async {
                self.closed = true
                self.clockwork?.cancel(); self.clockwork = nil
                if let s = self.session { VTCompressionSessionInvalidate(s) }
                if let t = self.transfer { VTPixelTransferSessionInvalidate(t) }
                self.session = nil; self.transfer = nil; self.pool = nil
            }
        }

        private func open(_ w: Int, _ h: Int) -> Bool {
            if let s = session { VTCompressionSessionInvalidate(s) }
            session = nil; pool = nil
            size = (w, h)
            let spec = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: false] as CFDictionary
            var s: VTCompressionSession?
            guard VTCompressionSessionCreate(allocator: nil, width: Int32(w), height: Int32(h), codecType: kCMVideoCodecType_H264,
                                             encoderSpecification: spec, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                             outputCallback: nil, refcon: nil, compressionSessionOut: &s) == noErr, let s else { return false }
            func set(_ k: CFString, _ v: Any) { VTSessionSetProperty(s, key: k, value: v as CFTypeRef) }
            set(kVTCompressionPropertyKey_RealTime, true)
            set(kVTCompressionPropertyKey_AllowFrameReordering, false)
            set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Main_AutoLevel)
            set(kVTCompressionPropertyKey_AverageBitRate, step.kbps * 1000)
            set(kVTCompressionPropertyKey_ExpectedFrameRate, IntercomPicture.fps)
            set(kVTCompressionPropertyKey_MaxKeyFrameInterval, 150)     // full pictures are large; a phone asks when it needs one
            VTCompressionSessionPrepareToEncodeFrames(s)
            let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                          kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
                                          kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()]
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
            if transfer == nil { VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer) }
            session = s
            forceKey = true
            return pool != nil && transfer != nil
        }

        private func work(_ src: CVPixelBuffer) {
            guard !closed else { return }
            let sw = CVPixelBufferGetWidth(src), sh = CVPixelBufferGetHeight(src)
            guard sw > 0, sh > 0 else { return }
            let k = min(1, min(Double(step.width) / Double(sw), Double(step.height) / Double(sh)))
            let w = max(16, Int(Double(sw) * k / 2) * 2), h = max(16, Int(Double(sh) * k / 2) * 2)
            if session == nil || size != (w, h), !open(w, h) { closed = true; failed(); return }
            var small: CVPixelBuffer?
            guard let session, let pool, let transfer, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &small) == kCVReturnSuccess, let small,
                  VTPixelTransferSessionTransferImage(transfer, from: src, to: small) == noErr else { return }
            let ms = Int64((CACurrentMediaTime() - began) * 1000)
            let props = forceKey ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
            forceKey = false
            let send = self.send
            let r = VTCompressionSessionEncodeFrame(session, imageBuffer: small, presentationTimeStamp: CMTime(value: ms, timescale: 1000),
                                                    duration: .invalid, frameProperties: props, infoFlagsOut: nil) { status, _, sample in
                if status == noErr, let sample, let d = Self.annexB(sample, ms: ms) { send(d) }
            }
            // out at once: left alone, the software encoder holds back 16 pictures (measured: 1.03 s at 15/s; so: 10 ms, and smaller pictures at a cut)
            if r == noErr { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: CMTime(value: ms, timescale: 1000)) }
            if r != noErr {                          // made again with the next picture
                VTCompressionSessionInvalidate(session)
                self.session = nil
            }
        }

        private static func annexB(_ s: CMSampleBuffer, ms: Int64) -> Data? {
            guard let block = CMSampleBufferGetDataBuffer(s) else { return nil }
            let att = (CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: false) as? [[CFString: Any]])?.first
            let key = !(att?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
            var d = IntercomPicture.header(key: key, ms: ms)
            let start: [UInt8] = [0, 0, 0, 1]
            if key, let f = CMSampleBufferGetFormatDescription(s) {
                for i in 0..<2 {
                    var p: UnsafePointer<UInt8>?, n = 0
                    guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(f, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &n,
                                                                             parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let p else { return nil }
                    let set = [UInt8](UnsafeBufferPointer(start: p, count: n))       // without this phones showed everything 333 ms late (measured)
                    d.append(contentsOf: start); d.append(contentsOf: i == 0 ? IntercomH264.sps(set) ?? set : set)
                }
            }
            let total = CMBlockBufferGetDataLength(block)
            var bytes = [UInt8](repeating: 0, count: total)
            guard total > 4, CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: total, destination: &bytes) == noErr else { return nil }
            var at = 0
            while at + 4 < total {                   // 4-byte lengths → start codes
                let n = Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
                guard n > 0, at + 4 + n <= total else { return nil }
                d.append(contentsOf: start); d.append(contentsOf: bytes[(at + 4)..<(at + 4 + n)])
                at += 4 + n
            }
            return d
        }
    }
}
