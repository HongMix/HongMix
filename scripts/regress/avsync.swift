// 3.0.2: how Apple's reader (QuickTime, Final Cut) places the sound of a recording against its picture, over the whole timeline.
//   avsync <file>               a white flash and a 1 kHz beep start together (tests/output_files_test.c): JSON with both lists of times
//   avsync <file> <pcm file>    JSON with the time of every picture; the sound as 48 kHz 16-bit stereo, placed from 0, goes to <pcm file>
import AVFoundation
let path = CommandLine.arguments[1], pcm: String? = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil
let asset = AVURLAsset(url: URL(fileURLWithPath: path)), finished = DispatchSemaphore(value: 0)
func read(_ v: AVAssetTrack, _ s: [AVAssetTrack]) throws {
    let r = try AVAssetReader(asset: asset), ch = pcm == nil ? 1 : 2
    let vo = AVAssetReaderTrackOutput(track: v, outputSettings: pcm == nil ? [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange] : nil)
    r.add(vo)
    var ao: AVAssetReaderAudioMixOutput?
    if !s.isEmpty { ao = AVAssetReaderAudioMixOutput(audioTracks: s, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: ch, AVSampleRateKey: 48000]); r.add(ao!) }
    guard r.startReading() else { print("{\"error\": \"\(r.error?.localizedDescription ?? "?")\"}"); return }
    var flash: [Double] = [], pts: [Double] = [], beep: [Double] = [], last = -1.0, out = [Int16]()
    // pictures that are not decoded come with the times of their track: put them where the edit list shows them (B-frames, Apple's own writer)
    var shift = 0.0; if pcm != nil, let g = v.segments.first(where: { !$0.isEmpty })?.timeMapping { shift = g.source.start.seconds - g.target.start.seconds }
    let q = DispatchGroup()
    q.enter(); DispatchQueue.global().async {
        var was = false
        while let b = vo.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(b) > 0 else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(b).seconds - shift; pts.append(t)
            guard let p = CMSampleBufferGetImageBuffer(b) else { continue }
            CVPixelBufferLockBaseAddress(p, .readOnly)
            let y = CVPixelBufferGetBaseAddressOfPlane(p, 0)!.assumingMemoryBound(to: UInt8.self), w = CVPixelBufferGetBytesPerRowOfPlane(p, 0), h = CVPixelBufferGetHeightOfPlane(p, 0)
            var sum = 0; for k in 0..<64 { sum += Int(y[(h * k / 64) * w + 200 + k * 3]) }
            CVPixelBufferUnlockBaseAddress(p, .readOnly)
            let on = sum / 64 > 120; if on && !was { flash.append(t) }; was = on
        }
        q.leave() }
    q.enter(); DispatchQueue.global().async {
        while let b = ao?.copyNextSampleBuffer() {
            let t = CMSampleBufferGetPresentationTimeStamp(b).seconds
            var len = 0; var ptr: UnsafeMutablePointer<CChar>?
            guard let d = CMSampleBufferGetDataBuffer(b), CMBlockBufferGetDataPointer(d, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == 0, let ptr else { continue }
            ptr.withMemoryRebound(to: Int16.self, capacity: len / 2) { x in
                if pcm != nil {
                    let at = max(0, Int((t * 48000).rounded())) * 2
                    if out.count < at { out.append(contentsOf: [Int16](repeating: 0, count: at - out.count)) }
                    out.append(contentsOf: UnsafeBufferPointer(start: x, count: len / 2))
                } else { for i in 0..<(len / 2) where abs(Int(x[i])) > 3000 { let u = t + Double(i) / 48000; if u - last > 0.2 { beep.append(u) }; last = u } }
            }
        }
        q.leave() }
    q.wait()
    if let pcm { try out.withUnsafeBytes { try Data($0).write(to: URL(fileURLWithPath: pcm)) } }
    let j: [String: Any] = ["ok": r.status == .completed, "pictures": pts.count, "flash": flash, "beep": beep, "pts": pcm == nil ? [] : pts.sorted()]
    print(String(data: try JSONSerialization.data(withJSONObject: j), encoding: .utf8)!)
}
Task {
    do { let v = try await asset.loadTracks(withMediaType: .video), s = try await asset.loadTracks(withMediaType: .audio)
        if v.isEmpty { print("{\"error\": \"no picture track\"}") } else { try read(v[0], s) } } catch { print("{\"error\": \"\(error.localizedDescription)\"}") }
    finished.signal()
}
finished.wait()
