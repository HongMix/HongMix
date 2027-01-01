import AVFoundation
import Foundation

// A clip out of the Replay store as a movie without compressing again: the recorded pictures as they are (every one is a key
// frame), the sound as PCM. For the Mac link (MacMedia.swift); tests/macmedia.

enum AnnexB {
    /// The NAL units between start codes (00 00 01), without them. Empty = not that format.
    static func units(_ p: UnsafeBufferPointer<UInt8>) -> [Range<Int>] {
        let n = p.count
        guard n > 4, p[0] == 0, p[1] == 0, p[2] == 1 || (p[2] == 0 && p[3] == 1) else { return [] }
        var out: [Range<Int>] = [], start = -1, i = 0
        while i + 2 < n {
            if p[i + 2] > 1 { i += 3; continue }
            guard p[i] == 0, p[i + 1] == 0, p[i + 2] == 1 else { i += 1; continue }
            if start >= 0 { out.append(start..<trim(p, start, i)) }
            start = i + 3; i += 3
        }
        if start >= 0, start < n { out.append(start..<n) }
        return out.filter { !$0.isEmpty }
    }
    private static func trim(_ p: UnsafeBufferPointer<UInt8>, _ from: Int, _ to: Int) -> Int { var e = to; while e > from, p[e - 1] == 0 { e -= 1 }; return e }
}

final class ReplayCopyMovie {
    enum Kind { case h264, hevc, proxy, lt
        /// ReplaySettings.codecKind
        init(_ k: Int) { self = k == 1 ? .proxy : (k == 2 ? .hevc : (k == 3 ? .lt : .h264)) }
    }
    let url: URL
    private let kind: Kind, width: Int, height: Int, num: Int32, den: Int64
    private var writer: AVAssetWriter?, vin: AVAssetWriterInput?, ain: AVAssetWriterInput?
    private var desc: CMVideoFormatDescription?, sets: [[UInt8]] = []
    private(set) var pictures = 0
    private(set) var problem = ""

    init(url: URL, kind: Kind, width: Int, height: Int, fpsNum: Int, fpsDen: Int) {
        self.url = url; self.kind = kind; self.width = width; self.height = height; num = Int32(fpsNum); den = Int64(fpsDen)
    }

    /// One recorded picture as a sample for the movie, and what describes it.
    private func sample(_ p: UnsafeBufferPointer<UInt8>) -> (Data, CMVideoFormatDescription)? {
        if kind == .proxy || kind == .lt {
            guard p.count > 20, p[4] == 0x69, p[5] == 0x63, p[6] == 0x70, p[7] == 0x66 else { return nil }      // "icpf"
            if desc == nil {
                let ext = [kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
                           kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
                           kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2] as CFDictionary
                CMVideoFormatDescriptionCreate(allocator: nil, codecType: kind == .lt ? kCMVideoCodecType_AppleProRes422LT : kCMVideoCodecType_AppleProRes422Proxy,
                                               width: Int32(Int(p[16]) << 8 | Int(p[17])), height: Int32(Int(p[18]) << 8 | Int(p[19])), extensions: ext, formatDescriptionOut: &desc)
            }
            return desc.map { (Data(buffer: p), $0) }
        }
        let units = AnnexB.units(p)
        var body = Data(capacity: p.count + 16), found: [[UInt8]] = []
        for u in units {
            let type = kind == .hevc ? Int(p[u.lowerBound] >> 1 & 63) : Int(p[u.lowerBound] & 31)
            if kind == .hevc ? (32...34).contains(type) : (type == 7 || type == 8) { found.append(Array(p[u])); continue }
            if type == (kind == .hevc ? 35 : 9) { continue }        // access unit delimiter
            var n = UInt32(u.count).bigEndian
            withUnsafeBytes(of: &n) { body.append(contentsOf: $0) }
            body.append(contentsOf: p[u])
        }
        guard !body.isEmpty else { return nil }
        if !found.isEmpty, found != sets {
            guard desc == nil else { problem = "other picture settings in the middle"; return nil }
            sets = found
            var ptrs: [UnsafePointer<UInt8>] = [], sizes: [Int] = []
            let copies = found.map { s -> UnsafeMutablePointer<UInt8> in let m = UnsafeMutablePointer<UInt8>.allocate(capacity: s.count); m.initialize(from: s, count: s.count); return m }
            defer { copies.forEach { $0.deallocate() } }
            for (k, s) in found.enumerated() { ptrs.append(UnsafePointer(copies[k])); sizes.append(s.count) }
            if kind == .hevc { CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil, parameterSetCount: ptrs.count, parameterSetPointers: ptrs, parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &desc) }
            else { CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: ptrs.count, parameterSetPointers: ptrs, parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &desc) }
        }
        return desc.map { (body, $0) }
    }

    private func open(_ d: CMVideoFormatDescription) -> Bool {
        guard let w = try? AVAssetWriter(outputURL: url, fileType: .mov) else { problem = "file"; return false }
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: d)
        v.expectsMediaDataInRealTime = false
        v.mediaTimeScale = num
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        a.expectsMediaDataInRealTime = false
        guard w.canAdd(v), w.canAdd(a) else { problem = "tracks"; return false }
        w.add(v); w.add(a)
        guard w.startWriting() else { problem = w.error?.localizedDescription ?? "writer"; return false }
        w.startSession(atSourceTime: .zero)
        writer = w; vin = v; ain = a
        return true
    }

    /// Pictures and sound the writer does not take yet. It wants one track up to a second or more ahead of the other before it goes on:
    /// waiting with one of them in hand would be waiting for ever.
    private var pictureWait: [CMSampleBuffer] = [], soundWait: [CMSampleBuffer] = []
    private(set) var mostWaiting = (pictures: 0, sound: 0)

    /// Gives the writer all it takes now. `keep`: this many pictures may stay in hand; more = wait for the writer, 20 s without any progress at most.
    private func drain(keep: Int) -> Bool {
        guard let vin, let ain else { return true }
        func give(_ q: inout [CMSampleBuffer], _ i: AVAssetWriterInput) -> Int? {
            var n = 0
            while n < q.count, i.isReadyForMoreMediaData {
                guard i.append(q[n]) else { problem = writer?.error?.localizedDescription ?? "append"; return nil }
                n += 1
            }
            q.removeFirst(n)
            return n
        }
        var last = DispatchTime.now()
        while true {
            guard let v = give(&pictureWait, vin), let a = give(&soundWait, ain) else { return false }
            if pictureWait.count <= keep && soundWait.count <= keep { return true }
            if v + a > 0 { last = .now(); continue }
            guard writer?.status == .writing, DispatchTime.now().uptimeNanoseconds - last.uptimeNanoseconds < 20_000_000_000 else {
                problem = writer?.error?.localizedDescription ?? "writer waits"; return false
            }
            usleep(1000)
        }
    }

    /// The picture for place `index`, with its sound. False = this clip can't be copied like this.
    func add(_ p: UnsafeBufferPointer<UInt8>, index: Int64, sound: CMSampleBuffer?) -> Bool {
        guard let (data, d) = sample(p) else { if problem.isEmpty { problem = "not a picture as expected" }; return false }
        if writer == nil, !open(d) { return false }
        var block: CMBlockBuffer?, sb: CMSampleBuffer?
        let n = data.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n, blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: n, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block,
              data.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: n) }) == noErr else { problem = "memory"; return false }
        var time = CMSampleTimingInfo(duration: CMTime(value: den, timescale: num), presentationTimeStamp: CMTime(value: index * den, timescale: num), decodeTimeStamp: .invalid), size = n
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: d, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &time,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sb) == noErr, let sb else { problem = "sample"; return false }
        pictureWait.append(sb)
        if let sound { soundWait.append(sound) }
        pictures += 1
        let ok = drain(keep: max(30, 3 * Int(num) / Int(den)))        // 3 s
        mostWaiting = (max(mostWaiting.pictures, pictureWait.count), max(mostWaiting.sound, soundWait.count))
        return ok
    }

    private func finishTracks() -> Bool {
        guard let vin, let ain else { return false }
        var last = DispatchTime.now(), openV = true, openA = true
        while openV || openA {
            var moved = false
            while openV, !pictureWait.isEmpty, vin.isReadyForMoreMediaData { guard vin.append(pictureWait.removeFirst()) else { problem = writer?.error?.localizedDescription ?? "append"; return false }; moved = true }
            while openA, !soundWait.isEmpty, ain.isReadyForMoreMediaData { guard ain.append(soundWait.removeFirst()) else { problem = writer?.error?.localizedDescription ?? "append"; return false }; moved = true }
            if openV, pictureWait.isEmpty { vin.markAsFinished(); openV = false; moved = true }
            if openA, soundWait.isEmpty { ain.markAsFinished(); openA = false; moved = true }
            if moved { last = .now(); continue }
            guard writer?.status == .writing, DispatchTime.now().uptimeNanoseconds - last.uptimeNanoseconds < 20_000_000_000 else {
                problem = writer?.error?.localizedDescription ?? "writer waits"; return false
            }
            usleep(1000)
        }
        return true
    }

    /// `length`: pictures the clip has in all (the last one stays until then).
    func finish(length: Int64) -> Bool {
        guard let w = writer, pictures > 0 else { cancel(); return false }
        // the end: the track that is through says so, else the other one waits for it
        guard finishTracks() else { cancel(); return false }
        w.endSession(atSourceTime: CMTime(value: length * den, timescale: num))
        let done = DispatchSemaphore(value: 0)
        w.finishWriting { done.signal() }
        guard done.wait(timeout: .now() + 60) == .success, w.status == .completed else { problem = w.error?.localizedDescription ?? "not finished"; try? FileManager.default.removeItem(at: url); return false }
        return true
    }
    func cancel() {
        if writer?.status == .writing { writer?.cancelWriting() }
        try? FileManager.default.removeItem(at: url)
    }
}
