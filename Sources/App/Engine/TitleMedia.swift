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
    /// that happens on its disk's queue (`VolumeQueues`, started by `warm` when the document is set); until then the layer is skipped.
    let background: Bool
    private var loading: Set<String> = []
    private var inUse: Set<String> = []               // movies and folders of the title's document
    private var asked: [String: Date] = [:]           // … and when each was last drawn or measured
    private var dates: [String: Date] = [:]           // of the files when they were opened
    private var looked: [String: Date] = [:]          // shared cache: last look at the file
    private var unsettled: [String: MediaLook.Stamp] = [:]        // PNG folders that looked different last time
    var onLoad: (() -> Void)?
    /// The title is on air with this file: what plays stays.
    var airs: ((String) -> Bool)?
    private static let all = NSHashTable<TitleMediaCache>.weakObjects(), allLock = NSLock()
    /// Lottie files are shared by all titles.
    static func onAir(_ path: String) -> Bool { allLock.withLock { all.allObjects }.contains { $0.airs?(path) == true } }

    init(background: Bool = false) {
        self.background = background
        if background { Self.allLock.withLock { Self.all.add(self) } }
    }

    /// Opens every media file of `doc` in the background (import, project load, document edits).
    func warm(_ doc: TitleDocument) {
        guard background else { return }
        lock.withLock { inUse = Set(doc.fields.filter { $0.kind == .video }.flatMap { [$0.imagePath, Self.key($0)] }) }
        for f in doc.fields where f.kind == .lottie || f.kind == .video { _ = duration(f) }
    }

    private static func key(_ f: TitleField) -> String { f.imagePath + "@\(f.mediaRate)" }
    /// Caller holds the lock. Room for more: only what the document does not use goes (nor what was still drawn a moment ago:
    /// a title on its way out shows the document before).
    private func keeps(_ key: String) -> Bool { inUse.contains(key) || asked[key].map { Date().timeIntervalSince($0) < 10 } == true }
    private func makeRoom() {
        if sequences.count >= 8 { sequences = sequences.filter { keeps($0.key) } }
        if background, videos.count >= 8 {
            videos = videos.filter { keeps($0.key) }
            videoFailedAt = videoFailedAt.filter { videos[$0.key] != nil }; dates = dates.filter { videos[$0.key] != nil }
        }
        asked = asked.filter { sequences[$0.key] != nil || videos[$0.key] != nil }
    }

    private static func fileDate(_ path: String) -> Date? { MediaLook.date((path as NSString).expandingTildeInPath) }

    /// Files saved again under the same name are read again, in the background; until the new one opens (it may still be
    /// copied) the old one stays.
    func refresh(_ doc: TitleDocument) {
        guard background else { return }
        for f in doc.fields where f.visible && !f.imagePath.isEmpty && (f.kind == .lottie || f.kind == .video) {
            let path = f.imagePath, key = "again:" + path
            lock.lock()
            let folder = f.kind == .video ? sequences.first(where: { $0.key.hasPrefix(path + "@") })?.value : nil
            let open = f.kind == .lottie || folder != nil || videos[path].map { !$0.failed } == true
            let ask = open && loading.insert(key).inserted          // one look at a time
            lock.unlock()
            guard ask else { continue }
            MediaLook.ask(path, ends: folder?.ends ?? []) { [weak self] now in
                guard let self else { return }
                var work: (() -> Bool)?
                if let now, let d = now.date {
                    if f.kind == .lottie {
                        if LottieStore.shared.isOlder(path, than: d) { work = { LottieStore.shared.reload(path, date: d) } }
                    } else if let folder {
                        if self.settled(path, now, loaded: folder) { work = { self.dropSequence(path) } }
                    } else if self.lock.withLock({ self.dates[path] != d }) {
                        work = { self.reopen(path, date: d) }
                    }
                }
                guard let work else { self.lock.withLock { _ = self.loading.remove(key) }; return }
                (folder == nil ? VolumeQueues.loads : .folders).async(path) { [weak self] in
                    let changed = work()
                    guard let self else { return }
                    self.lock.withLock { _ = self.loading.remove(key) }
                    if changed { self.onLoad?() }
                }
            }
        }
    }

    /// A PNG folder is read again only when it looks the same twice: a render or a copy may still be writing into it.
    private func settled(_ path: String, _ now: MediaLook.Stamp, loaded: TitlePNGSequence) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let before = unsettled[path]
        unsettled[path] = now == loaded.stamp ? nil : now
        return now != loaded.stamp && now == before
    }

    private func dropSequence(_ path: String) -> Bool {
        if airs?(path) == true { return false }
        lock.lock(); let old = sequences.filter { $0.key.hasPrefix(path + "@") }; lock.unlock()
        // the folder is listed here, not at the title's next picture (a slow disk)
        let new = old.mapValues { TitlePNGSequence(folder: URL(fileURLWithPath: (path as NSString).expandingTildeInPath), fps: $0.fps) }
        if airs?(path) == true { return false }
        lock.lock(); defer { lock.unlock() }
        for (k, s) in new where sequences[k] != nil { sequences[k] = s }
        unsettled[path] = nil
        return true
    }

    private func reopen(_ path: String, date: Date) -> Bool {
        let v = TitleVideoDecoder(url: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        guard !v.failed, airs?(path) != true else { return false }
        lock.lock(); videos[path] = v; dates[path] = date; lock.unlock()
        return true
    }

    func lottie(_ path: String) -> LottieComposition? {
        guard background else { return LottieStore.shared.composition(path) }
        if let c = LottieStore.shared.cached(path) { return c }
        startLoad("lottie:", path) { _ = LottieStore.shared.composition(path) }
        return nil
    }

    /// Runs `work` once on the queue of the file's disk (caller holds no lock); `onLoad` afterwards so the title redraws.
    private func startLoad(_ what: String, _ path: String, _ work: @escaping () -> Void) {
        let key = what + path
        lock.lock()
        let fresh = loading.insert(key).inserted
        lock.unlock()
        guard fresh else { return }
        VolumeQueues.loads.async(path) { [weak self] in work(); self?.loaded(key) }
    }
    private func loaded(_ key: String) {
        lock.lock(); loading.remove(key); lock.unlock()
        onLoad?()
    }

    /// Duration in seconds of the media behind a field (0 = unknown / missing).
    func duration(_ f: TitleField) -> Double {
        if f.kind == .lottie { return lottie(f.imagePath)?.duration ?? 0 }
        if background { return f.kind == .video ? opened(f).map { $0.movie?.duration ?? $0.folder?.duration ?? 0 } ?? 0 : 0 }
        lock.lock(); defer { lock.unlock() }
        switch f.kind {
        case .video:
            if isSequence(f.imagePath) { return sequence(f.imagePath, fps: f.mediaRate)?.duration ?? 0 }
            return videoNow(f.imagePath)?.duration ?? 0
        default: return 0
        }
    }

    func frame(_ f: TitleField, at t: Double) -> CGImage? {
        if background { return opened(f).flatMap { $0.movie?.frame(at: t) ?? $0.folder?.frame(at: t) } }     // own render thread only, no lock held
        lock.lock(); defer { lock.unlock() }
        if isSequence(f.imagePath) { return sequence(f.imagePath, fps: f.mediaRate)?.frame(at: t) }
        return videoNow(f.imagePath)?.frame(at: t)
    }

    private func isSequence(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: (path as NSString).expandingTildeInPath, isDirectory: &dir) && dir.boolValue
    }

    /// Background cache: the movie or PNG folder if it is open, else starts opening it and returns nil. Never asks the disk itself.
    private func opened(_ f: TitleField) -> (movie: TitleVideoDecoder?, folder: TitlePNGSequence?)? {
        let path = f.imagePath, fps = f.mediaRate, key = Self.key(f)
        if path.isEmpty { return nil }
        lock.lock()
        asked[sequences[key] == nil ? path : key] = Date()
        if let s = sequences[key], !s.frames.isEmpty || Date().timeIntervalSince(s.read) < 5 { lock.unlock(); return s.frames.isEmpty ? nil : (nil, s) }
        var v = videos[path]
        if let f = v, f.failed, Date().timeIntervalSince(videoFailedAt[path] ?? .distantPast) > 5 {
            videos[path] = nil; videoFailedAt[path] = nil; v = nil
        }
        lock.unlock()
        if let v { return v.failed ? nil : (v, nil) }
        // a folder is only listed: it does not wait behind the movies being opened
        let load = "video:" + path
        guard lock.withLock({ loading.insert(load).inserted }) else { return nil }
        VolumeQueues.folders.async(path) { [weak self] in
            guard let self else { return }
            guard self.isSequence(path) else { VolumeQueues.loads.async(path) { [weak self] in self?.openMovie(path); self?.loaded(load) }; return }
            let s = TitlePNGSequence(folder: URL(fileURLWithPath: (path as NSString).expandingTildeInPath), fps: fps > 0 ? fps : 30)
            self.lock.withLock { self.makeRoom(); self.sequences[key] = s; self.asked[key] = Date() }
            self.loaded(load)
        }
        return nil
    }

    private func openMovie(_ path: String) {
        let date = Self.fileDate(path)          // before reading: a save during it counts as newer
        let d = TitleVideoDecoder(url: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        lock.lock(); defer { lock.unlock() }
        makeRoom()
        videos[path] = d; dates[path] = date
        if d.failed { videoFailedAt[path] = Date() }
    }

    private func videoNow(_ path: String) -> TitleVideoDecoder? {
        if path.isEmpty { return nil }
        if let v = videos[path] {
            let now = Date()
            if now.timeIntervalSince(looked[path] ?? .distantPast) < 5 { return v.failed ? nil : v }
            looked[path] = now
            // the caller may be the main thread: looked at and opened elsewhere, the next picture shows it
            let key = "again:" + path
            if loading.insert(key).inserted {
                MediaLook.ask(path, ends: []) { [weak self] now in
                    VolumeQueues.loads.async(path) {
                        guard let self else { return }
                        var changed = false
                        if let d = now?.date, self.lock.withLock({ self.dates[path] != d }) { changed = self.reopen(path, date: d) }
                        self.lock.withLock { _ = self.loading.remove(key) }
                        if changed { self.onLoad?() }
                    }
                }
            }
            return v.failed ? nil : v
        }
        if videos.count >= 8 { videos.removeAll(); dates.removeAll(); looked.removeAll() }
        dates[path] = Self.fileDate(path); looked[path] = Date()
        let v = TitleVideoDecoder(url: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        videos[path] = v
        return v.failed ? nil : v
    }

    private func sequence(_ path: String, fps: Double) -> TitlePNGSequence? {
        let key = path + "@\(fps)"
        asked[key] = Date()
        if let s = sequences[key], !s.frames.isEmpty || Date().timeIntervalSince(s.read) < 5 { return s.frames.isEmpty ? nil : s }
        makeRoom()
        let s = TitlePNGSequence(folder: URL(fileURLWithPath: (path as NSString).expandingTildeInPath), fps: fps > 0 ? fps : 30)
        sequences[key] = s
        return s.frames.isEmpty ? nil : s
    }
}

/// One queue per disk for media files: a network disk that hangs holds up its own files only. Local disks share one.
final class VolumeQueues {
    static let loads = VolumeQueues("hongmix.title-media-load"), looks = VolumeQueues("hongmix.title-media-look")
    static let folders = VolumeQueues("hongmix.title-media-folder", .userInitiated)
    // not only titles: still images, cue thumbnails, the Audio Player's next track, files of a project being closed, the recent projects
    static let pictures = VolumeQueues("HongMix.imageLoad", .userInitiated), thumbs = VolumeQueues("HongMix.cueStillThumb", .userInitiated)
    static let tracks = VolumeQueues("audioplayer.open", .userInitiated), closes = VolumeQueues("HongMix.mediaClose", .userInitiated)
    static let projects = VolumeQueues("hongmix.recentprojects")
    /// The kernel's own list (MNT_NOWAIT): no disk is asked. (Tests put theirs here.)
    static var mounts: () -> [(path: String, local: Bool)] = {
        var list = Array(repeating: statfs(), count: Int(max(0, getfsstat(nil, 0, MNT_NOWAIT))) + 8)
        let n = getfsstat(&list, Int32(list.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        return list.prefix(Int(max(0, n))).map { s in
            (withUnsafeBytes(of: s.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }, s.f_flags & UInt32(MNT_LOCAL) != 0)
        }
    }
    private let label: String, qos: DispatchQoS, lock = NSLock()
    private var queues: [String: DispatchQueue] = [:]
    private init(_ label: String, _ qos: DispatchQoS = .utility) { self.label = label; self.qos = qos }

    private func queue(_ volume: String) -> DispatchQueue {
        lock.withLock {
            if let q = queues[volume] { return q }
            let q = DispatchQueue(label: label, qos: qos); queues[volume] = q
            return q
        }
    }

    /// Never blocks. Work for one path runs in the order it came.
    func async(_ path: String, _ work: @escaping () -> Void) {
        let parts = Self.parts((path as NSString).expandingTildeInPath), table = Self.mounts(), v = Self.volume(parts, table)
        queue(v).async {
            if v.isEmpty, let far = Self.linked(parts, table) { self.queue(far).async(execute: work) } else { work() }
        }
    }

    private static func parts(_ path: String) -> [String] {
        var out: [String] = []
        for p in path.split(separator: "/") where p != "." { if p == ".." { _ = out.popLast() } else { out.append(String(p)) } }
        return out
    }

    /// "" = a local disk; else the network disk or cloud folder (its files may have to be fetched) the path is on.
    static func volume(_ parts: [String], _ table: [(path: String, local: Bool)]) -> String {
        let low = parts.map { $0.lowercased() }
        var best = 0, found = ""
        for m in table {
            let p = m.path.lowercased().split(separator: "/").map(String.init)
            if p.count >= best, low.starts(with: p) { best = p.count; found = m.local ? "" : "/" + p.joined(separator: "/") }
        }
        if !found.isEmpty { return found }
        if let k = low.firstIndex(of: "library"), low.count > k + 2, low[k + 1] == "cloudstorage" || low[k + 1] == "mobile documents" { return "/" + low[...(k + 2)].joined(separator: "/") }
        return ""
    }

    /// On the local queue: where the links in a path lead, if that is not a local disk. Read only as far as the path is local.
    private static func linked(_ path: [String], _ table: [(path: String, local: Bool)]) -> String? {
        var done: [String] = [], rest = path, links = 0
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        while !rest.isEmpty {
            let c = rest.removeFirst()
            if c == "." { continue }
            if c == ".." { _ = done.popLast(); continue }
            done.append(c)
            let v = volume(done, table)
            if !v.isEmpty { return v }
            let n = readlink("/" + done.joined(separator: "/"), &buf, Int(PATH_MAX))
            guard n > 0 else { continue }
            links += 1
            if links > 32 { return nil }
            buf[n] = 0
            let to = String(cString: buf)
            if to.hasPrefix("/") { done = [] } else { done.removeLast() }
            rest = to.split(separator: "/").map(String.init) + rest
        }
        return nil
    }
}

/// When a media file was saved, looked up apart from the loading: a network disk that hangs stops its own looks only.
/// One look waits per file, however many titles ask.
enum MediaLook {
    struct Stamp: Equatable { var date: Date?; var ends: [Date?] = [] }
    private static let lock = NSLock()
    private static var waiting: [String: [(Stamp?) -> Void]] = [:]

    static func date(_ path: String) -> Date? { (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date }

    /// `ends`: files whose dates count too. `then` runs on the look queue (nil: the file is not there).
    static func ask(_ path: String, ends: [URL], then: @escaping (Stamp?) -> Void) {
        let key = ([path] + ends.map(\.path)).joined(separator: "\n")
        let first = lock.withLock { () -> Bool in waiting[key, default: []].append(then); return waiting[key]!.count == 1 }
        guard first else { return }
        VolumeQueues.looks.async(path) {
            let d = date((path as NSString).expandingTildeInPath)
            let s = d.map { Stamp(date: $0, ends: ends.map { date($0.path) }) }
            for w in lock.withLock({ waiting.removeValue(forKey: key) }) ?? [] { w(s) }
        }
    }
}

/// Parsed Lottie files, shared by every title (parse once; compositions are immutable).
final class LottieStore {
    static let shared = LottieStore()
    private var cache: [String: (date: Date?, comp: LottieComposition?, read: Date)] = [:]
    private let lock = NSLock()

    /// The parsed composition if this file was already read (outer nil = not read yet); never parses.
    func cached(_ path: String) -> LottieComposition?? {
        if path.isEmpty { return .some(nil) }
        lock.lock(); defer { lock.unlock() }
        guard let c = cache[path] else { return nil }
        // missing or damaged when it was read (a disk plugged in late): read again after 5 s
        if c.comp == nil, Date().timeIntervalSince(c.read) > 5 { return nil }
        return .some(c.comp)
    }

    func isOlder(_ path: String, than date: Date) -> Bool {
        lock.lock(); let was = cache[path]; lock.unlock()
        return was?.comp != nil && was?.date != date
    }

    /// A file saved again since it was read: true = the new one is in. One that can't be read (yet) leaves the old one,
    /// and so does a title that is on air with it.
    func reload(_ path: String, date: Date) -> Bool {
        guard isOlder(path, than: date), !TitleMediaCache.onAir(path) else { return false }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard let c = (try? Data(contentsOf: url)).flatMap({ try? LottieComposition(data: $0, baseURL: url.deletingLastPathComponent()) }),
              !TitleMediaCache.onAir(path) else { return false }
        lock.lock(); cache[path] = (date, c, Date()); lock.unlock()
        return true
    }

    func composition(_ path: String) -> LottieComposition? {
        if path.isEmpty { return nil }
        let full = (path as NSString).expandingTildeInPath
        let date = (try? FileManager.default.attributesOfItem(atPath: full))?[.modificationDate] as? Date
        lock.lock()
        let was = cache[path]
        if let c = was, c.date == date { cache[path]?.read = Date(); lock.unlock(); return c.comp }
        lock.unlock()
        if let c = was?.comp, TitleMediaCache.onAir(path) { return c }          // the title editor, while another title is on air with it
        let url = URL(fileURLWithPath: full)
        let comp = (try? Data(contentsOf: url)).flatMap { try? LottieComposition(data: $0, baseURL: url.deletingLastPathComponent()) }
        lock.lock()
        if cache.count >= 32 { cache.removeAll() }
        cache[path] = (date, comp, Date())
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
    let read = Date()           // an empty folder is looked into again
    /// First and last picture: one written over in place does not change the folder's date.
    let ends: [URL]
    let stamp: MediaLook.Stamp
    var duration: Double { Double(frames.count) / fps }
    private var last: (i: Int, img: CGImage)?

    init(folder: URL, fps: Double) {
        let date = MediaLook.date(folder.path)          // before the list: a file that comes meanwhile counts as newer
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        frames = files.filter { ["png", "tif", "tiff"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        ends = [frames.first, frames.last].compactMap { $0 }
        stamp = MediaLook.Stamp(date: date, ends: ends.map { MediaLook.date($0.path) })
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
