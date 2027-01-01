import AVFoundation
import Foundation

/// Every picture carries its number as 12 blocks of black and white, every sample its own place (sample / 2^20).
enum Movies {
    static func write(_ path: String, codec: AVVideoCodecType, w: Int, h: Int, num: Int32, den: Int64, count: Int, gop: Int, lost: Set<Int> = [], sound: Bool = true) {
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.removeItem(at: url)
        let wr = try! AVAssetWriter(outputURL: url, fileType: .mov)
        var set: [String: Any] = [AVVideoCodecKey: codec, AVVideoWidthKey: w, AVVideoHeightKey: h]
        if codec == .h264 || codec == .hevc { set[AVVideoCompressionPropertiesKey] = [AVVideoMaxKeyFrameIntervalKey: gop, AVVideoAverageBitRateKey: 8_000_000, AVVideoAllowFrameReorderingKey: gop > 1] }
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: set)
        v.mediaTimeScale = num
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h, kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()])
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        v.expectsMediaDataInRealTime = false; a.expectsMediaDataInRealTime = false
        wr.add(v); if sound { wr.add(a) }
        precondition(wr.startWriting()); wr.startSession(atSourceTime: .zero)
        func ready(_ i: AVAssetWriterInput) { while !i.isReadyForMoreMediaData { precondition(wr.status == .writing, "\(String(describing: wr.error))"); usleep(500) } }
        // each track on its own: the encoder keeps pictures back, and the writer keeps both tracks together
        let both = DispatchGroup()
        both.enter()
        DispatchQueue.global().async {
          for f in 0..<count {
            if !lost.contains(f) {
                ready(v)
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, ad.pixelBufferPool!, &pb)
                CVPixelBufferLockBaseAddress(pb!, [])
                let y = CVPixelBufferGetBaseAddressOfPlane(pb!, 0)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(pb!, 0)
                for x in 0..<w { y[x] = f >> min(11, x * 12 / w) & 1 == 1 ? 235 : 16 }
                for l in 1..<h { memcpy(y + l * row, y, w) }
                memset(CVPixelBufferGetBaseAddressOfPlane(pb!, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(pb!, 1) * h / 2)
                CVPixelBufferUnlockBaseAddress(pb!, [])
                precondition(ad.append(pb!, withPresentationTime: CMTime(value: Int64(f) * den, timescale: num)))
            }
          }
          v.markAsFinished(); both.leave()
        }
        if sound {
            var done: Int64 = 0
            for f in 0..<count {
                let to = Int64((Double(f + 1) * Double(den) / Double(num) * 48000).rounded()), n = Int(to - done)
                var x = [Float](repeating: 0, count: n * 2)
                for k in 0..<n { x[k * 2] = Float(Int(done) + k) / 1_048_576; x[k * 2 + 1] = x[k * 2] }
                var d = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
                                                    mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
                var fd: CMAudioFormatDescription?, bb: CMBlockBuffer?, sb: CMSampleBuffer?
                CMAudioFormatDescriptionCreate(allocator: nil, asbd: &d, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fd)
                CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 8, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: n * 8, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &bb)
                CMBlockBufferReplaceDataBytes(with: x, blockBuffer: bb!, offsetIntoDestination: 0, dataLength: n * 8)
                CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: bb!, formatDescription: fd!, sampleCount: n, presentationTimeStamp: CMTime(value: done, timescale: 48000), packetDescriptions: nil, sampleBufferOut: &sb)
                ready(a); precondition(a.append(sb!))
                done = to
            }
        }
        if sound { a.markAsFinished() }
        both.wait()
        wr.endSession(atSourceTime: CMTime(value: Int64(count) * den, timescale: num))
        let s = DispatchSemaphore(value: 0); wr.finishWriting { s.signal() }; s.wait()
        precondition(wr.status == .completed, "\(String(describing: wr.error))")
    }
    /// The number in a picture; nil = not one of ours (a mix of two, or black).
    static func number(_ pb: CVPixelBuffer) -> Int64? {
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), planar = CVPixelBufferIsPlanar(pb)
        guard let p = planar ? CVPixelBufferGetBaseAddressOfPlane(pb, 0) : CVPixelBufferGetBaseAddress(pb) else { return nil }
        let row = planar ? CVPixelBufferGetBytesPerRowOfPlane(pb, 0) : CVPixelBufferGetBytesPerRow(pb), b = p.assumingMemoryBound(to: UInt8.self)
        var n: Int64 = 0
        for k in 0..<12 {
            let x = (k * 2 + 1) * w / 24, v = b[h / 2 * row + (planar ? x : x * 4 + 1)]
            if v > 190 { n |= 1 << Int64(k) } else if v > 60 { return nil }
        }
        return n
    }
}
