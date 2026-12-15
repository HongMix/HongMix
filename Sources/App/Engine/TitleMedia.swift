import Foundation
import AVFoundation
import CoreGraphics
import ImageIO
import VideoToolbox

// 3.0.2 — media for title layers: Lottie animations, movies (alpha ProRes 4444 / plain MOV / MP4) and PNG sequences.
// One cache per title input, used only on that input's render thread (no locks on the hot path except the
// shared Lottie parse cache). Movies are decoded forward with AVAssetReader; a seek backwards (re-take, loop)
// reopens the reader at that time.

final class TitleMediaCache {
    /// Editor canvas / thumbnails (any thread; serialised by the lock).
    static let shared = TitleMediaCache()
    private let lock = NSLock()
    private var videos: [String: TitleVideoDecoder] = [:]
    private var sequences: [String: TitlePNGSequence] = [:]

    func lottie(_ path: String) -> LottieComposition? { LottieStore.shared.composition(path) }

    /// Duration in seconds of the media behind a field (0 = unknown / missing).
    func duration(_ f: TitleField) -> Double {
        lock.lock(); defer { lock.unlock() }
        switch f.kind {
        case .lottie: return lottie(f.imagePath)?.duration ?? 0
        case .video:
            if isSequence(f.imagePath) { return sequence(f.imagePath, fps: f.mediaRate)?.duration ?? 0 }
            return video(f.imagePath)?.duration ?? 0
        default: return 0
        }
    }

    func frame(_ f: TitleField, at t: Double) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        if isSequence(f.imagePath) { return sequence(f.imagePath, fps: f.mediaRate)?.frame(at: t) }
        return video(f.imagePath)?.frame(at: t)
    }

    private func isSequence(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: (path as NSString).expandingTildeInPath, isDirectory: &dir) && dir.boolValue
    }

    private func video(_ path: String) -> TitleVideoDecoder? {
        if path.isEmpty { return nil }
        if let v = videos[path] { return v.failed ? nil : v }
        if videos.count >= 8 { videos.removeAll() }
        let v = TitleVideoDecoder(url: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        videos[path] = v
        return v.failed ? nil : v
    }

    private func sequence(_ path: String, fps: Double) -> TitlePNGSequence? {
        let key = path + "@\(fps)"
        if let s = sequences[key] { return s.frames.isEmpty ? nil : s }
        if sequences.count >= 8 { sequences.removeAll() }
        let s = TitlePNGSequence(folder: URL(fileURLWithPath: (path as NSString).expandingTildeInPath), fps: fps > 0 ? fps : 30)
        sequences[key] = s
        return s.frames.isEmpty ? nil : s
    }
}

/// Parsed Lottie files, shared by every title (parse once; compositions are immutable).
final class LottieStore {
    static let shared = LottieStore()
    private var cache: [String: (date: Date?, comp: LottieComposition?)] = [:]
    private let lock = NSLock()

    func composition(_ path: String) -> LottieComposition? {
        if path.isEmpty { return nil }
        let full = (path as NSString).expandingTildeInPath
        let date = (try? FileManager.default.attributesOfItem(atPath: full))?[.modificationDate] as? Date
        lock.lock()
        if let c = cache[path], c.date == date { lock.unlock(); return c.comp }
        lock.unlock()
        let url = URL(fileURLWithPath: full)
        let comp = (try? Data(contentsOf: url)).flatMap { try? LottieComposition(data: $0, baseURL: url.deletingLastPathComponent()) }
        lock.lock()
        if cache.count >= 32 { cache.removeAll() }
        cache[path] = (date, comp)
        lock.unlock()
        return comp
    }
}

/// Sequential movie decoder (BGRA with alpha) for one title layer.
final class TitleVideoDecoder {
    let asset: AVURLAsset
    private(set) var duration: Double = 0
    private(set) var failed = false
    private var track: AVAssetTrack?
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var current: (t: Double, img: CGImage)?
    private var next: (t: Double, buf: CMSampleBuffer)?
    private var frameDur: Double = 1.0 / 30

    init(url: URL) {
        asset = AVURLAsset(url: url)
        let sem = DispatchSemaphore(value: 0)
        var tr: AVAssetTrack?
        var dur = 0.0
        var fps: Float = 30
        Task.detached {
            tr = try? await self.asset.loadTracks(withMediaType: .video).first
            if let d = try? await self.asset.load(.duration) { dur = d.seconds }
            if let tr, let f = try? await tr.load(.nominalFrameRate), f > 0 { fps = f }
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 3)
        track = tr
        duration = dur.isFinite ? dur : 0
        frameDur = 1 / Double(fps)
        failed = tr == nil || duration <= 0
    }

    private func open(at t: Double) {
        reader?.cancelReading()
        reader = nil; output = nil; next = nil
        guard let track, let r = try? AVAssetReader(asset: asset) else { failed = true; return }
        let start = max(0, t - frameDur)
        r.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: .positiveInfinity)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        o.alwaysCopiesSampleData = false
        guard r.canAdd(o) else { failed = true; return }
        r.add(o)
        guard r.startReading() else { failed = true; return }
        reader = r; output = o
    }

    /// The frame shown at `t` seconds (the last frame whose time is ≤ t).
    func frame(at t: Double) -> CGImage? {
        if failed { return nil }
        if let c = current, t >= c.t, t < c.t + frameDur * 0.999, next == nil || t < next!.t { return c.img }
        if reader == nil || current.map({ t < $0.t - 0.0001 || t > $0.t + 2 }) == true { open(at: t); current = nil }
        guard let output else { return current?.img }
        var best: CMSampleBuffer?, bestT = -1.0
        if let n = next, n.t <= t + 0.0001 { best = n.buf; bestT = n.t; next = nil }
        else if let n = next, n.t > t + 0.0001 { return current?.img }
        while let sb = output.copyNextSampleBuffer() {
            let st = CMSampleBufferGetPresentationTimeStamp(sb).seconds
            guard CMSampleBufferGetImageBuffer(sb) != nil else { continue }
            if st <= t + 0.0001 { best = sb; bestT = st } else { next = (st, sb); break }
        }
        if let best, let pb = CMSampleBufferGetImageBuffer(best) {
            var img: CGImage?
            VTCreateCGImageFromCVPixelBuffer(pb, options: nil, imageOut: &img)
            if let img { current = (bestT, img) }
        }
        return current?.img
    }
}

/// Folder of numbered PNG frames (After Effects "PNG Sequence" render), decoded on demand.
final class TitlePNGSequence {
    let frames: [URL]
    let fps: Double
    var duration: Double { Double(frames.count) / fps }
    private var last: (i: Int, img: CGImage)?

    init(folder: URL, fps: Double) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        frames = files.filter { ["png", "tif", "tiff"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        self.fps = fps
    }

    func frame(at t: Double) -> CGImage? {
        guard !frames.isEmpty else { return nil }
        let i = min(frames.count - 1, max(0, Int(t * fps)))
        if let l = last, l.i == i { return l.img }
        guard let src = CGImageSourceCreateWithURL(frames[i] as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return last?.img }
        last = (i, img)
        return img
    }
}
