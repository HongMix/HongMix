// Reads a whole movie the way QuickTime and Final Cut do:  avcheck <file> → "ok frames <n> audio <samples>" or "FAIL …"
import AVFoundation
let a = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
let sem = DispatchSemaphore(value: 0)
Task {
    defer { sem.signal() }
    do {
        guard try await a.load(.isPlayable), let v = try await a.loadTracks(withMediaType: .video).first else { print("FAIL not playable"); return }
        let r = try AVAssetReader(asset: a), o = AVAssetReaderTrackOutput(track: v, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        r.add(o); r.startReading(); var n = 0
        while let s = o.copyNextSampleBuffer() { if CMSampleBufferGetImageBuffer(s) != nil { n += 1 } }
        guard r.status == .completed else { print("FAIL", r.error.map { "\($0)" } ?? "\(r.status.rawValue)", "after", n); return }
        var m = 0
        for t in try await a.loadTracks(withMediaType: .audio) {
            let r2 = try AVAssetReader(asset: a), o2 = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
            r2.add(o2); r2.startReading(); while let s = o2.copyNextSampleBuffer() { m += CMSampleBufferGetNumSamples(s) }
            guard r2.status == .completed else { print("FAIL audio"); return }
        }
        print("ok frames \(n) audio \(m)")
    } catch { print("FAIL", error) }
}
sem.wait()
