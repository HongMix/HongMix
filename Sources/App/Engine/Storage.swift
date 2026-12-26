import Foundation
import AppKit

/// Settings › Storage (2.8.4): what HongMix keeps on disk, how much, and clearing it — like Premiere's media cache.
/// Logs (incidents, freeze reports) are cleaned automatically by age and total size; caches on request; the replay
/// buffer when HongMix quits; recordings never automatically (the operator picks them and they go to the Trash).
final class StorageManager: ObservableObject {
    static let shared = StorageManager()

    enum Category: String, CaseIterable, Identifiable {
        case replay, incidents, browser, appCache, slides, recordings
        var id: String { rawValue }
    }

    static let autoKey = "storageAutoClean"
    static let keepDaysKey = "storageKeepDays"
    static let capKey = "storageCapBytes"
    static let replayOnQuitKey = "storageReplayOnQuit"
    static let browserOnLaunchKey = "storageClearBrowserOnLaunch"

    static var auto: Bool { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }
    static var keepDays: Int {
        let v = UserDefaults.standard.integer(forKey: keepDaysKey)
        return StorageRules.keepDayChoices.contains(v) ? v : 30
    }
    static var capBytes: Int64 {
        let v = (UserDefaults.standard.object(forKey: capKey) as? NSNumber)?.int64Value ?? 0
        return StorageRules.capChoices.contains(v) ? v : 1_000_000_000
    }
    static var replayOnQuit: Bool { UserDefaults.standard.object(forKey: replayOnQuitKey) as? Bool ?? true }

    @Published private(set) var sizes: [Category: Int64] = [:]
    @Published private(set) var counts: [Category: Int] = [:]
    @Published private(set) var scanning = false
    @Published private(set) var lastCleanText = ""
    private let queue = DispatchQueue(label: "hongmix.storage", qos: .utility)
    private var timer: Timer?
    weak var engine: SwitcherEngine?

    // MARK: places

    static var support: String {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("HongMix").path
    }
    static var browserDir: String { (support as NSString).appendingPathComponent("Browser") }
    static var slideCacheDir: String { (support as NSString).appendingPathComponent("SlideCache") }
    static var appCacheDir: String {
        let c = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return c.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.hongseunghoon.HongMix").path
    }
    var replayFolder: String { ReplayEngine.shared.settings.folderPath }

    /// Folders recordings go to (record outputs, their backup copies, MultiCorder), without duplicates.
    func recordingFolders() -> [String] {
        var f: [String] = []
        if let e = engine {
            for o in e.outputs where o.config.kind == .record {
                f.append((o.config.recordFolder as NSString).expandingTildeInPath)
                // the running one too: SetRecordBackup may have stored another for the next start
                for b in [o.config.backupFolder, o.runOrStored.backupFolder] where !b.isEmpty { f.append((b as NSString).expandingTildeInPath) }
            }
            f.append((e.multiCorderSettings.folder as NSString).expandingTildeInPath)
        }
        f.append(("~/Movies/HongMix" as NSString).expandingTildeInPath)
        var seen = Set<String>()
        return f.filter { seen.insert(($0 as NSString).standardizingPath).inserted }
    }

    /// Files being written right now (never offered for the Trash): each running recording's file, and — for its
    /// backup copy, a continuation on another disk and MultiCorder takes — anything changed in the last 2 minutes.
    func busyFiles() -> Set<String> {
        guard let e = engine else { return [] }
        return Set(e.outputs.filter { $0.running && $0.config.kind == .record }.map { $0.lastFile }.filter { !$0.isEmpty })
    }

    static let recentlyWritten: TimeInterval = 120
    static func isBusy(_ i: StoredItem, busy: Set<String>, now: Date = Date()) -> Bool {
        busy.contains(i.path) || now.timeIntervalSince(i.date) < recentlyWritten
    }

    // MARK: scan

    /// Sizes of every category (background).
    func scan() {
        guard !scanning else { return }
        scanning = true
        let replay = replayFolder, recFolders = recordingFolders()
        queue.async { [weak self] in
            var s: [Category: Int64] = [:], n: [Category: Int] = [:]
            s[.replay] = Self.replayItems(replay).reduce(0) { $0 + $1.bytes }
            let inc = Self.incidentItems()
            s[.incidents] = inc.reduce(0) { $0 + $1.bytes }
            n[.incidents] = inc.filter { !$0.path.hasSuffix(".txt") }.count
            s[.browser] = StorageRules.browserCacheDirs.reduce(Int64(0)) { $0 + DiskUsage.size(of: (Self.browserDir as NSString).appendingPathComponent($1)) }
            s[.appCache] = DiskUsage.size(of: Self.appCacheDir)
            s[.slides] = DiskUsage.size(of: Self.slideCacheDir)
            let recs = Self.recordings(in: recFolders)
            s[.recordings] = recs.reduce(0) { $0 + $1.bytes }
            n[.recordings] = recs.count
            DispatchQueue.main.async {
                self?.sizes = s
                self?.counts = n
                self?.scanning = false
            }
        }
    }

    /// Incident folders, freeze reports and old incident logs (the current incidents.txt stays).
    static func incidentItems() -> [StoredItem] {
        DiskUsage.items(in: Blackbox.folder) { $0 != "incidents.txt" && !$0.hasPrefix(".") }
    }

    /// Replay buffer folders ("session", "session-ai").
    static func replayItems(_ folder: String) -> [StoredItem] {
        DiskUsage.items(in: folder) { $0.hasPrefix("session") }
    }

    /// Recording files in these folders (and one level of subfolders, e.g. MultiCorder takes).
    static func recordings(in folders: [String]) -> [StoredItem] {
        let fm = FileManager.default
        var out: [StoredItem] = []
        var seen = Set<String>()
        func add(_ dir: String, depth: Int) {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for n in names where !n.hasPrefix(".") {
                let p = (dir as NSString).appendingPathComponent(n)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    if depth == 0 && n != "Incidents" && n != "Replay" { add(p, depth: 1) }
                } else if StorageRules.recordingExtensions.contains((n as NSString).pathExtension.lowercased()),
                          seen.insert(p).inserted {
                    let a = try? fm.attributesOfItem(atPath: p)
                    out.append(StoredItem(path: p, bytes: (a?[.size] as? NSNumber)?.int64Value ?? 0,
                                          date: a?[.modificationDate] as? Date ?? Date()))
                }
            }
        }
        for f in folders { add(f, depth: 0) }
        return out.sorted { $0.date > $1.date }
    }

    // MARK: clean

    /// Clear one category now (Settings › Storage). Recordings are not cleared here (see trash(_:)).
    func clear(_ c: Category, done: (() -> Void)? = nil) {
        switch c {
        case .replay:
            let r = ReplayEngine.shared
            if r.recording { return }
            if r.hasStore { r.clearAll() }       // the open buffer: through the replay engine (closes it first)
            let folder = replayFolder, cutoff = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                let busy = Self.replayFoldersInUse()
                self?.queue.async {
                    Self.removeStaleReplay(folder, olderThan: cutoff, busy: busy)
                    DispatchQueue.main.async { self?.note(L("리플레이 버퍼를 비웠습니다")); self?.scan(); done?() }
                }
            }
            return
        case .browser:
            UserDefaults.standard.set(true, forKey: Self.browserOnLaunchKey)
            note(L("브라우저 캐시는 HongMix를 다음에 켤 때 비웁니다"))
            done?()
            return
        case .recordings:
            return
        case .incidents, .appCache, .slides:
            break
        }
        queue.async { [weak self] in
            let fm = FileManager.default
            switch c {
            case .incidents:
                for i in Self.incidentItems() { try? fm.removeItem(atPath: i.path) }
            case .appCache:
                for i in DiskUsage.items(in: Self.appCacheDir) { try? fm.removeItem(atPath: i.path) }
            case .slides:
                for i in DiskUsage.items(in: Self.slideCacheDir) { try? fm.removeItem(atPath: i.path) }
            default: break
            }
            DispatchQueue.main.async { self?.note(L("비웠습니다")); self?.scan(); done?() }
        }
    }

    /// Recordings the operator picked → Trash (can be put back). Returns how many could not be moved.
    func trash(_ paths: [String], done: @escaping (Int) -> Void) {
        let busy = busyFiles()
        queue.async { [weak self] in
            var failed = 0
            for p in paths {
                let d = (try? FileManager.default.attributesOfItem(atPath: p))?[.modificationDate] as? Date ?? Date()
                if Self.isBusy(StoredItem(path: p, bytes: 0, date: d), busy: busy) { failed += 1; continue }
                do { try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil) } catch { failed += 1 }
            }
            AppLog.info("Storage: \(paths.count - failed) recordings moved to the Trash")
            DispatchQueue.main.async { self?.scan(); done(failed) }
        }
    }

    /// Replay buffer files no open buffer uses (left by a HongMix that didn't close them). Only files from before
    /// `cutoff`, checked file by file: a replay recording started meanwhile keeps every segment it writes.
    /// `busy`: this HongMix's own buffer folders. nil = another HongMix runs too, and a folder with a time in its name may be its.
    static func removeStaleReplay(_ folder: String, olderThan cutoff: Date, busy: Set<String>?) {
        let fm = FileManager.default
        func old(_ p: String) -> Bool {
            ((try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date ?? Date()) < cutoff
        }
        for n in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] {
            let dir = (folder as NSString).appendingPathComponent(n)
            // made while "session" was being deleted, left by a crash: hundreds of GB stayed for good
            let timed = StorageRules.isOldReplayFolder(n, before: cutoff)
            guard n == "session" || n == "session-ai" || timed else { continue }
            if timed {
                guard let busy, !busy.contains(dir),
                      (try? fm.attributesOfItem(atPath: dir))?[.type] as? FileAttributeType == .typeDirectory else { continue }
            }
            if n != "session-ai" {
                for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where StorageRules.isReplaySegment(f) {
                    if ReplayEngine.shared.hasStore { return }
                    let p = (dir as NSString).appendingPathComponent(f)
                    if old(p) { try? fm.removeItem(atPath: p) }
                }
            } else {
                // rendered slow-motion clips of a buffer that is gone (one folder per clip)
                for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] {
                    if ReplayEngine.shared.hasStore { return }
                    let p = (dir as NSString).appendingPathComponent(f)
                    if old(p) { try? fm.removeItem(atPath: p) }
                }
            }
            if !ReplayEngine.shared.hasStore { rmdir(dir) }   // only an empty folder goes (rmdir never removes contents)
        }
    }

    /// Main thread: see removeStaleReplay.
    private static func replayFoldersInUse() -> Set<String>? {
        if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 { return nil }
        return ReplayEngine.shared.foldersInUse
    }

    /// Automatic: logs past the age / total size limits.
    func autoClean() {
        guard Self.auto else { return }
        let days = Self.keepDays, cap = Self.capBytes
        queue.async { [weak self] in
            let gone = StorageRules.toDelete(Self.incidentItems(), now: Date(), keepDays: days, capBytes: cap)
            var freed: Int64 = 0
            for i in gone where (try? FileManager.default.removeItem(atPath: i.path)) != nil { freed += i.bytes }
            if !gone.isEmpty {
                AppLog.info("Storage: removed \(gone.count) old incident records (\(StorageRules.bytesText(freed)))")
                DispatchQueue.main.async {
                    self?.note(Lf("자동 정리: 오래된 기록 %@개 (%@)", "\(gone.count)", StorageRules.bytesText(freed)))
                }
            }
        }
    }

    private func note(_ s: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        lastCleanText = "\(f.string(from: Date())) · \(s)"
    }

    // MARK: lifecycle

    /// Very early at launch, before the browser engine starts: the cache clear asked for last time.
    static func beforeLaunch() {
        guard UserDefaults.standard.bool(forKey: browserOnLaunchKey) else { return }
        UserDefaults.standard.set(false, forKey: browserOnLaunchKey)
        let fm = FileManager.default
        for d in StorageRules.browserCacheDirs { try? fm.removeItem(atPath: (browserDir as NSString).appendingPathComponent(d)) }
    }

    /// After the session is loaded (replay folder known), before replay can start: leftovers, then the schedule.
    func start(engine: SwitcherEngine) {
        self.engine = engine
        // after a crash the last buffer's files are still there (unindexed, unusable): off the main thread
        if Self.replayOnQuit {
            let folder = replayFolder, cutoff = Date()
            let busy = Self.replayFoldersInUse()
            queue.async { Self.removeStaleReplay(folder, olderThan: cutoff, busy: busy) }
        }
        timer?.invalidate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.autoClean() }
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.autoClean() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Quit, after the render loop stopped.
    static func atQuit() {
        if replayOnQuit { ReplayEngine.shared.finishForQuit() }
    }
}
