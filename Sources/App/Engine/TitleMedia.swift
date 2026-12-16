import Foundation
import AVFoundation
import CoreGraphics
import ImageIO
import VideoToolbox

// 3.0.1 — media for title layers: Lottie animations, movies (alpha ProRes 4444 / plain MOV / MP4) and PNG sequences.
// One cache per title input, used only on that input's render thread (no locks on the hot path except the
// shared Lottie parse cache). Movies are decoded forward with AVAssetReader; a seek backwards (re-take, loop)
// reopens the reader at that time.

final class TitleMediaCache {
    /// Editor canvas / thumbnails (any thread; serialised by the lock).
    static let shared = TitleMediaCache()
    private let lock = NSLock()
    private var videos: [String: TitleVideoDecoder] = [:]
    private var videoFailedAt: [String: Date] = [:]   // a slow or missing movie is tried again (5 s) instead of blank for good
    private var sequences: [String: TitlePNGSequence] = [:]
    /// 3.0.1: a title input's own cache (its render thread) never opens a movie or parses a Lottie file itself:
    /// that happens on `loadQueue` (started by `warm` when the document is set); until then the layer is skipped.
    let background: Bool
    private var loading: Set<String> = []
    var onLoad: (() -> Void)?
    private static let loadQueue = DispatchQueue(label: "hongmix.title-media-load", qos: .utility)

    init(background: Bool = false) { self.background = background }

    /// Opens every media file of `doc` in the background (import, project load, document edits).
    func warm(_ doc: TitleDocument) {
        guard background else { return }
        for f in doc.fields where f.kind == .lottie || f.kind == .video { _ = duration(f) }
    }

    func lottie(_ path: String) -> LottieComposition? {
        guard background else { return LottieStore.shared.composition(path) }
        if let c = LottieStore.shared.cached(path) { return c }
        startLoad("lottie:" + path) { _ = LottieStore.shared.composition(path) }
        return nil
    }

    /// Runs `work` once on the load queue (caller holds no lock); `onLoad` afterwards so the title redraws.
    private func startLoad(_ key: String, _ work: @escaping () -> Void) {
        lock.lock()
        let fresh = loading.insert(key).inserted
        lock.unlock()
        guard fresh else { return }
        Self.loadQueue.async { [weak self] in
            work()
            guard let self else { return }
            self.lock.lock(); self.loading.remove(key); self.lock.unlock()
            self.onLoad?()
        }
    }

    /// Duration in seconds of the media behind a field (0 = unknown / missing).
    func duration(_ f: TitleField) -> Double {
        if f.kind == .lottie { return lottie(f.imagePath)?.duration ?? 0 }
        if background, f.kind == .video, !isSequence(f.imagePath) { return video(f.imagePath)?.duration ?? 0 }
        lock.lock(); defer { lock.unlock() }
        switch f.kind {
        case .video:
            if isSequence(f.imagePath) { return sequence(f.imagePath, fps: f.mediaRate)?.duration ?? 0 }
            return video(f.imagePath)?.duration ?? 0
        default: return 0
        }
    }

    func frame(_ f: TitleField, at t: Double) -> CGImage? {
        if background, !isSequence(f.imagePath) { return video(f.imagePath)?.frame(at: t) }   // own render thread only
        lock.lock(); defer { lock.unlock() }
        if isSequence(f.imagePath) { return sequence(f.imagePath, fps: f.mediaRate)?.frame(at: t) }
        return videoNow(f.imagePath)?.frame(at: t)
    }

    private func isSequence(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: (path as NSString).expandingTildeInPath, isDirectory: &dir) && dir.boolValue
    }

    /// Background cache: the decoder if it is open, else starts opening it and returns nil.
    private func video(_ path: String) -> TitleVideoDecoder? {
        guard background else { return videoNow(path) }   // callers of the shared cache hold the lock
        if path.isEmpty { return nil }
        lock.lock()
        var v = videos[path]
        if let f = v, f.failed, Date().timeIntervalSince(videoFailedAt[path] ?? .distantPast) > 5 {
            videos[path] = nil; videoFailedAt[path] = nil; v = nil
        }
        lock.unlock()
        if let v { return v.failed ? nil : v }
        startLoad("video:" + path) { [weak self] in
            let d = TitleVideoDecoder(url: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
            guard let self else { return }
            self.lock.lock()
            if self.videos.count >= 8 { self.videos.removeAll(); self.videoFailedAt.removeAll() }
            self.videos[path] = d
            if d.failed { self.videoFailedAt[path] = Date() }
            self.lock.unlock()
        }
        return nil
    }

    private func videoNow(_ path: String) -> TitleVideoDecoder? {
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

    /// The parsed composition if this file was already read (outer nil = not read yet); never parses.
    func cached(_ path: String) -> LottieComposition?? {
        if path.isEmpty { return .some(nil) }
        lock.lock(); defer { lock.unlock() }
        guard let c = cache[path] else { return nil }
        return .some(c.comp)
    }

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
        // 3.0.1: the async load writes into a locked box (after a timeout it may still finish: no data race)
        final class Box: @unchecked Sendable { let lock = NSLock(); var tr: AVAssetTrack?; var dur = 0.0; var fps: Float = 30 }
        let box = Box(), sem = DispatchSemaphore(value: 0), asset = asset
        Task.detached {
            let tr = try? await asset.loadTracks(withMediaType: .video).first
            let dur = (try? await asset.load(.duration))?.seconds ?? 0
            var fps: Float = 30
            if let tr, let f = try? await tr.load(.nominalFrameRate), f > 0 { fps = f }
            box.lock.lock(); box.tr = tr; box.dur = dur; box.fps = fps; box.lock.unlock()
            sem.signal()
        }
        let done = sem.wait(timeout: .now() + 3) == .success
        box.lock.lock()
        track = done ? box.tr : nil
        duration = done && box.dur.isFinite ? box.dur : 0
        frameDur = 1 / Double(box.fps)
        box.lock.unlock()
        failed = track == nil || duration <= 0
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
