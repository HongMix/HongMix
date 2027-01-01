import Foundation
import AVFoundation
import VideoToolbox
import CoreImage
import QuartzCore

/// The files of one fragment.
struct TeleFiles {
    let dir: URL
    var work: URL { dir.appendingPathComponent("work.mov") }          // every frame on its own: any frame, any time
    var smooth: URL { dir.appendingPathComponent("smooth.mov") }      // the same with three AI frames between each two
    var tablet: URL { dir.appendingPathComponent("tablet.mp4") }      // small, played by the presenter's own browser
    var audio: URL { dir.appendingPathComponent("audio.f32") }        // 48 kHz stereo float
    var thumb: URL { dir.appendingPathComponent("thumb.jpg") }
}

struct TeleError: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }

/// Opens any frame of an all-intra file: reads just that frame and decodes it in hardware. One owner queue.
final class TeleReader {
    let times: [Double]
    let width: Int, height: Int
    private let spots: [(at: Int, size: Int)]
    private let data: Data
    private let format: CMFormatDescription
    private var session: VTDecompressionSession?
    private var last: (Int, CVPixelBuffer)?

    static func open(_ url: URL) async throws -> TeleReader {
        let a = AVURLAsset(url: url)
        guard let track = try await a.loadTracks(withMediaType: .video).first,
              let f = try await track.load(.formatDescriptions).first else { throw TeleError(L("영상 트랙 없음")) }
        return try TeleReader(url, track, f)
    }

    private init(_ url: URL, _ track: AVAssetTrack, _ f: CMFormatDescription) throws {
        format = f
        let d = CMVideoFormatDescriptionGetDimensions(f)
        width = Int(d.width); height = Int(d.height)
        data = try Data(contentsOf: url, options: .alwaysMapped)
        var t: [Double] = [], s: [(Int, Int)] = []
        if let c = track.makeSampleCursorAtFirstSampleInDecodeOrder() {
            repeat {
                let r = c.currentSampleStorageRange
                guard r.offset >= 0, r.length > 0, r.offset + r.length <= Int64(data.count) else { continue }
                t.append(c.presentationTimeStamp.seconds); s.append((Int(r.offset), Int(r.length)))
            } while c.stepInDecodeOrder(byCount: 1) == 1
        }
        guard !t.isEmpty else { throw TeleError(L("영상 트랙 없음")) }
        times = t; spots = s
    }

    /// A decoder only while the clip is used: a Mac has a limited number of them, a show can have many clips.
    private func wake() -> VTDecompressionSession? {
        if session == nil {
            let want: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey: true,
                                         kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()]
            VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil,
                                         imageBufferAttributes: want as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
            if let session { VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue) }
        }
        return session
    }
    func rest() { if let session { VTDecompressionSessionInvalidate(session) }; session = nil; last = nil }

    deinit { rest() }

    func frame(_ i: Int) -> CVPixelBuffer? {
        if let last, last.0 == i { return last.1 }
        guard let session = wake(), spots.indices.contains(i) else { return nil }
        let (at, size) = spots[i]
        var block: CMBlockBuffer?, sample: CMSampleBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil,
                                           offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let block else { return nil }
        data.withUnsafeBytes { p in _ = CMBlockBufferReplaceDataBytes(with: p.baseAddress! + at, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) }
        var n = size
        CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0,
                                  sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &n, sampleBufferOut: &sample)
        guard let sample else { return nil }
        var out: CVPixelBuffer?
        VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { st, _, img, _, _ in
            if st == noErr { out = img }
        }
        if let out { last = (i, out) }
        return out
    }
}

/// Makes a fragment's files. Runs off the main thread at utility priority.
enum TeleMaker {
    /// Working copy, tablet copy, sound and thumbnail from `range` of a file that may still be growing (fragmented recording).
    /// One encoder at a time (the working copy, then the small one from it), paced frame by frame. `wait`: called before
    /// each frame, gives way to the program; false = stop. `reserve`: bytes that stay free on the disk.
    static func make(_ src: URL, from start: Double, to end: Double?, size: (w: Int, h: Int), files: TeleFiles,
                     reserve: Int64 = 5_000_000_000, wait: () async -> Bool = { true }) async throws -> (duration: Double, fps: Double) {
        // AVFoundation only says that it could not finish. A part (`end`) is a saved moment, else it is a file that was added.
        guard FileManager.default.fileExists(atPath: src.path) else { throw TeleError(Lf(end == nil ? "원본 파일이 없습니다: %@" : "녹화 파일이 없습니다: %@", src.lastPathComponent)) }
        let asset = AVFragmentedAsset(url: src, options: nil)
        let total = try await asset.load(.duration).seconds
        guard let vt = try await asset.loadTracks(withMediaType: .video).first else { throw TeleError(L("영상 트랙 없음")) }
        let stop = min(end ?? total, total)
        guard total.isFinite, stop - start > 0.1 else { throw TeleError(L("마커가 파일 밖에 있습니다")) }
        // the tablet holds its copies in memory
        guard stop - start <= 180 else { throw TeleError(L("클립은 최대 3분입니다. 먼저 잘라 주세요.")) }
        let natural = try await vt.load(.naturalSize), turn = try await vt.load(.preferredTransform)
        let fps = frameRate(vt, at: start) ?? 25
        let shape = CGRect(origin: .zero, size: natural).applying(turn).size
        let (w, h) = TeleMath.fit(abs(shape.width), abs(shape.height), in: Double(size.w), Double(size.h))

        try room(files.dir, reserve)
        try? FileManager.default.removeItem(at: files.dir)
        try FileManager.default.createDirectory(at: files.dir, withIntermediateDirectories: true)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 90000), end: CMTime(seconds: stop, preferredTimescale: 90000))
        let pix: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                  kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        let vo: AVAssetReaderOutput
        if turn.isIdentity { vo = AVAssetReaderTrackOutput(track: vt, outputSettings: pix) } else {      // a phone's upright video
            let o = AVAssetReaderVideoCompositionOutput(videoTracks: [vt], videoSettings: pix)
            o.videoComposition = try await AVVideoComposition.videoComposition(withPropertiesOf: asset); vo = o
        }
        vo.alwaysCopiesSampleData = false
        reader.add(vo)

        guard await wait() else { throw TeleError(L("내보내기 실패")) }
        let intra = try AVAssetWriter(outputURL: files.work, fileType: .mov)
        let wi = input(.hevc, w, h, [AVVideoQualityKey: 0.85, AVVideoMaxKeyFrameIntervalKey: 1, AVVideoAllowFrameReorderingKey: false])
        intra.add(wi)
        guard reader.startReading(), intra.startWriting() else { throw reader.error ?? intra.error ?? TeleError(L("내보내기를 시작할 수 없습니다")) }
        intra.startSession(atSourceTime: .zero)
        // frames on an even grid: a cut-in first frame or a phone's uneven timing would make slow motion limp
        var first: CMTime?, lastK = -1, count = 0
        var t0 = CACurrentMediaTime()
        while let s = vo.copyNextSampleBuffer() {
            guard CMSampleBufferGetImageBuffer(s) != nil else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(s)
            if first == nil { first = pts }
            let k = Int((CMTimeSubtract(pts, first!).seconds * fps).rounded())
            guard k > lastK else { continue }
            let t = CMTime(seconds: Double(k) / fps, preferredTimescale: 90000)
            var timing = CMSampleTimingInfo(duration: CMSampleBufferGetDuration(s), presentationTimeStamp: t, decodeTimeStamp: .invalid)
            var out: CMSampleBuffer?
            CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: s, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &out)
            guard let out else { continue }
            try await push(out, wi, intra)
            lastK = k; count += 1
            guard await pace(since: t0, fps, wait) else { intra.cancelWriting(); throw TeleError(L("내보내기 실패")) }
            t0 = CACurrentMediaTime()
        }
        if reader.status == .failed { throw reader.error ?? TeleError(L("내보내기 실패")) }
        guard count > 1 else { throw TeleError(L("영상 트랙 없음")) }
        wi.markAsFinished(); await intra.finishWriting()
        guard intra.status == .completed else { throw intra.error ?? TeleError(L("내보내기 실패")) }
        let (tw, th) = TeleMath.fit(Double(w), Double(h), in: 1280, 720)
        try await tablet(files, tw, th, fps: fps, wait: wait)
        try await sound(asset, from: first!.seconds, to: stop, into: files.audio)
        try? await thumbnail(files)
        return (Double(lastK + 1) / fps, fps)
    }

    /// The small copy for the presenter's page, from the working copy.
    private static func tablet(_ files: TeleFiles, _ tw: Int, _ th: Int, fps: Double, wait: () async -> Bool) async throws {
        let asset = AVURLAsset(url: files.work)
        guard let t = try await asset.loadTracks(withMediaType: .video).first else { throw TeleError(L("영상 트랙 없음")) }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: t, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                                                      kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()])
        out.alwaysCopiesSampleData = false
        reader.add(out)
        let small = try AVAssetWriter(outputURL: files.tablet, fileType: .mp4)
        // a key frame every 5: quick to scrub in a browser at a size Wi-Fi carries in a moment
        let si = input(.h264, tw, th, [AVVideoAverageBitRateKey: 9_000_000, AVVideoMaxKeyFrameIntervalKey: 5, AVVideoAllowFrameReorderingKey: false,
                                       AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel])
        small.shouldOptimizeForNetworkUse = true
        small.add(si)
        guard reader.startReading(), small.startWriting() else { throw reader.error ?? small.error ?? TeleError(L("내보내기를 시작할 수 없습니다")) }
        small.startSession(atSourceTime: .zero)
        var t0 = CACurrentMediaTime()
        while let s = out.copyNextSampleBuffer() {
            guard CMSampleBufferGetImageBuffer(s) != nil else { continue }
            try await push(s, si, small)
            guard await pace(since: t0, fps, wait) else { small.cancelWriting(); throw TeleError(L("내보내기 실패")) }
            t0 = CACurrentMediaTime()
        }
        if reader.status == .failed { throw reader.error ?? TeleError(L("내보내기 실패")) }
        si.markAsFinished(); await small.finishWriting()
        guard small.status == .completed else { throw small.error ?? TeleError(L("내보내기 실패")) }
    }

    private static func pace(since t0: Double, _ fps: Double, _ wait: () async -> Bool) async -> Bool {
        try? await Task.sleep(nanoseconds: UInt64(TeleMath.pause(spent: CACurrentMediaTime() - t0, fps: fps) * 1e9))
        return await wait()
    }

    /// Three AI frames between each two, so half and quarter speed stay fluent. `wait`: called before each frame, gives way
    /// to the program; false = stop.
    static func smooth(_ files: TeleFiles, model: AIInterpolator, reserve: Int64 = 5_000_000_000, wait: () async -> Bool, progress: (Double) -> Void) async throws -> Bool {
        try room(files.dir, reserve)
        let r = try await TeleReader.open(files.work)
        guard model.width == r.width, model.height == r.height,
              let pool = PixelBufferFactory.makePool(width: r.width, height: r.height, minimumCount: 8) else { throw TeleError(L("영상을 열 수 없습니다")) }
        let tmp = files.dir.appendingPathComponent("smooth-part.mov")
        try? FileManager.default.removeItem(at: tmp)
        let writer = try AVAssetWriter(outputURL: tmp, fileType: .mov)
        let wi = input(.hevc, r.width, r.height, [AVVideoQualityKey: 0.65, AVVideoMaxKeyFrameIntervalKey: 1, AVVideoAllowFrameReorderingKey: false])
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: wi, sourcePixelBufferAttributes: nil)
        writer.add(wi)
        guard writer.startWriting() else { throw writer.error ?? TeleError(L("내보내기를 시작할 수 없습니다")) }
        writer.startSession(atSourceTime: .zero)
        func add(_ pb: CVPixelBuffer, _ t: Double) async throws {
            while !wi.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? TeleError(L("내보내기 실패")) }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            guard ad.append(pb, withPresentationTime: CMTime(seconds: t, preferredTimescale: 90000)) else { throw writer.error ?? TeleError(L("내보내기 실패")) }
        }
        var a = r.frame(0)
        for i in r.times.indices {
            guard await wait() else { writer.cancelWriting(); try? FileManager.default.removeItem(at: tmp); return false }
            let t0 = CACurrentMediaTime()
            guard let now = a else { throw TeleError(L("영상을 열 수 없습니다")) }
            try await add(now, r.times[i])
            guard i + 1 < r.times.count, let next = r.frame(i + 1) else { break }
            let d = r.times[i + 1] - r.times[i]
            // across a cut there is nothing between the two pictures: hold instead of morphing one into the other
            let mids = isCut(now, next) ? [now, now, next] : model.interpolate(now, next, phases: [0.25, 0.5, 0.75], bgraPool: pool) ?? [now, now, next]
            for (k, m) in mids.enumerated() { try await add(m, r.times[i] + d * Double(k + 1) / 4) }
            a = next
            try? await Task.sleep(nanoseconds: UInt64(min(0.25, (CACurrentMediaTime() - t0) * 0.5) * 1e9))       // 2/3 of the machine at most
            if i % 10 == 0 { progress(Double(i) / Double(r.times.count)) }
        }
        wi.markAsFinished(); await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? TeleError(L("내보내기 실패")) }
        try? FileManager.default.removeItem(at: files.smooth)
        try FileManager.default.moveItem(at: tmp, to: files.smooth)
        return true
    }

    /// The recording comes first: nothing is made when the disk gets full.
    private static func room(_ dir: URL, _ reserve: Int64) throws {
        let up = dir.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: up, withIntermediateDirectories: true)
        let free = try up.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? .max
        guard free > reserve else { throw TeleError(Lf("디스크 공간이 부족합니다 (%@ GB 필요)", "\(reserve / 1_000_000_000)")) }
    }

    /// Two frames of different shots: most of a coarse grid of points changed a lot.
    static func isCut(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(a, .readOnly); CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly); CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let pa = CVPixelBufferGetBaseAddress(a), let pb = CVPixelBufferGetBaseAddress(b) else { return false }
        let W = CVPixelBufferGetWidth(a), H = CVPixelBufferGetHeight(a), ra = CVPixelBufferGetBytesPerRow(a), rb = CVPixelBufferGetBytesPerRow(b)
        var changed = 0
        for y in 0..<18 { for x in 0..<32 {
            let X = (2 * x + 1) * W / 64, Y = (2 * y + 1) * H / 36
            let p = pa.advanced(by: Y * ra + X * 4).assumingMemoryBound(to: UInt8.self), q = pb.advanced(by: Y * rb + X * 4).assumingMemoryBound(to: UInt8.self)
            let d = abs(Int(p[0]) - Int(q[0])) + abs(Int(p[1]) - Int(q[1])) + abs(Int(p[2]) - Int(q[2]))
            if d > 60 { changed += 1 }
        } }
        return changed > 32 * 18 * 55 / 100
    }

    /// From the frames themselves: a file's average rate is a little off when it still grows or a frame is missing.
    private static func frameRate(_ t: AVAssetTrack, at start: Double) -> Double? {
        guard let c = t.makeSampleCursor(presentationTimeStamp: CMTime(seconds: start, preferredTimescale: 90000)) else { return nil }
        var p = [c.presentationTimeStamp.seconds]
        while p.count < 120, c.stepInPresentationOrder(byCount: 1) == 1 { p.append(c.presentationTimeStamp.seconds) }
        return TeleMath.rate(p)
    }

    private static func input(_ codec: AVVideoCodecType, _ w: Int, _ h: Int, _ c: [String: Any]) -> AVAssetWriterInput {
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoCompressionPropertiesKey: c,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
        i.expectsMediaDataInRealTime = false
        i.mediaTimeScale = 90000            // the default (600) rounds 59.94 fps
        return i
    }

    private static func push(_ s: CMSampleBuffer, _ i: AVAssetWriterInput, _ w: AVAssetWriter) async throws {
        while !i.isReadyForMoreMediaData {
            guard w.status == .writing else { throw w.error ?? TeleError(L("내보내기 실패")) }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        guard i.append(s) else { throw w.error ?? TeleError(L("내보내기 실패")) }
    }

    /// The first sound track, from the first video frame on (no sound: no file).
    private static func sound(_ asset: AVAsset, from: Double, to: Double, into url: URL) async throws {
        guard let t = try await asset.loadTracks(withMediaType: .audio).first else { return }
        let r = try AVAssetReader(asset: asset)
        r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48000), end: CMTime(seconds: to, preferredTimescale: 48000))
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        r.add(o)
        guard r.startReading() else { return }
        var all = Data()
        while let s = o.copyNextSampleBuffer() {
            guard let b = CMSampleBufferGetDataBuffer(s) else { continue }
            if all.isEmpty {      // sound that starts later than the picture stays in step
                let late = Int((CMSampleBufferGetPresentationTimeStamp(s).seconds - from) * 48000)
                if late > 0 { all.append(Data(count: late * 8)) }
            }
            let n = CMBlockBufferGetDataLength(b)
            var d = Data(count: n)
            d.withUnsafeMutableBytes { p in _ = CMBlockBufferCopyDataBytes(b, atOffset: 0, dataLength: n, destination: p.baseAddress!) }
            all.append(d)
        }
        if !all.isEmpty { try all.write(to: url) }
    }

    private static func thumbnail(_ files: TeleFiles) async throws {
        let r = try await TeleReader.open(files.work)
        guard let pb = r.frame(r.times.count / 3) else { return }
        let img = CIImage(cvPixelBuffer: pb), k = 320 / img.extent.width
        guard let j = CIContext().jpegRepresentation(of: img.transformed(by: .init(scaleX: k, y: k)), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { return }
        try j.write(to: files.thumb)
    }
}
