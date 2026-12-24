import AppKit
import Combine

/// One-button update (3.0.4): "Update Now" downloads and checks the new version while HongMix goes on;
/// "Install and Restart" quits and lets the small updater (Sources/Updater) swap the app. Nothing happens without
/// those two clicks, and nothing at all while recording, streaming or recording replay.
/// A download counts only if it matches the manifest signed with our key (UpdatePackage).
final class UpdateInstaller: ObservableObject {
    static let shared = UpdateInstaller()

    enum Failure: Equatable { case network, manifest, file, space, place, copy, onAir, update(UpdateState.Reason) }
    enum Phase: Equatable {
        case idle
        case downloading(done: Int64, total: Int64)
        case checking
        case ready(String)
        case quitting(String)
        case failed(Failure)
    }

    @Published private(set) var phase: Phase = .idle
    /// The last update or going back, shown until ✕.
    @Published private(set) var result: UpdateState?
    /// The kept version HongMix can go back to.
    @Published private(set) var previous: String?
    @Published var later = false             // "Later": out of sight until the window opens again
    /// Pictures only (UISnapshots).
    @Published var forced: (phase: Phase, result: UpdateState?, live: String?)?

    private let queue = DispatchQueue(label: "hongmix.update", qos: .utility)
    private var job: Job?
    private var pending: UpdatePlan?         // main: handed to the updater when HongMix is on its way out

    // MARK: places

    static var folder: URL { URL(fileURLWithPath: StorageManager.support).appendingPathComponent("Updates") }
    private static var staged: URL { folder.appendingPathComponent("Ready/HongMix.app") }
    private static var kept: URL { folder.appendingPathComponent("Previous/HongMix.app") }
    private static var stateURL: URL { folder.appendingPathComponent(UpdateFiles.state) }
    private static var appPath: String { Bundle.main.bundleURL.resolvingSymlinksInPath().path }
    private static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "" }
    private static var id: String { Bundle.main.bundleIdentifier ?? "" }

    /// Recording, streaming or replay recording: what is going on, or nil.
    static var live: String? {
        guard let e = ProjectIO.engineRef else { return nil }
        if e.multiCorderOn || e.outputs.contains(where: { $0.running && $0.config.kind == .record }) { return "REC" }
        if e.outputs.contains(where: { $0.running && $0.config.kind == .stream }) { return "LIVE" }
        return ReplayEngine.shared.recording ? "REPLAY" : nil
    }

    private static func unquarantine(_ app: URL) {
        let all = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for u in [app] + all { removexattr(u.path, "com.apple.quarantine", XATTR_NOFOLLOW) }
    }

    /// The app can be exchanged by this user, where it is: not run from the DMG, not installed by someone else.
    static func canReplace(_ app: String) -> Bool {
        !app.contains("/AppTranslocation/") && app.hasSuffix(".app") && access(app, W_OK) == 0
            && !app.hasPrefix(folder.path + "/")        // the kept previous version, opened by hand: not from there
            && access((app as NSString).deletingLastPathComponent, W_OK) == 0
    }

    // MARK: launch and quit

    /// This launch is the first of a version the updater just put in place, and it isn't settled yet. Backstage waits
    /// with its own restarting until then: a version that crashes is replaced, not started again.
    private(set) var proving = false

    /// Main thread, first launch steps: an update just ended, or a checked download is waiting.
    func onLaunch() {
        UpdateCheck.shared.answered = { [weak self] in self?.latestIs($0) }
        if let s = UpdateFiles.read(UpdateState.self, Self.stateURL) {
            let here = s.phase == .failed ? s.from == UpdateCheck.current : s.to == UpdateCheck.current && s.toBuild == Self.build
            if !here { forgetState() } else if s.phase == .failed { phase = .failed(.update(s.reason ?? .replace)); forgetState() } else {
                proving = s.phase == .starting
                if s.seen != true { result = s }
                if s.revert && proving { UpdateCheck.shared.setDismissed(true, version: s.from) }     // don't offer it again at once
            }
        }
        // while the updater works, Ready and Previous are its business
        guard !proving else { return }
        findPrevious()
        if phase == .idle, let v = UpdateFiles.version(Self.staged.path), v.id == Self.id, v.version != UpdateCheck.shared.dismissed,
           (UpdateCheck.compare(v.version, UpdateCheck.current) ?? 0) > 0 { phase = .ready(v.version) }
        let keepReady = phase != .idle
        queue.async { Self.cleanUp(ready: !keepReady) }
    }

    /// What an interrupted download left behind.
    private static func cleanUp(ready: Bool) {
        let fm = FileManager.default, mount = folder.appendingPathComponent("mount")
        guard fm.fileExists(atPath: folder.path) else { return }
        if fm.fileExists(atPath: mount.path) { _ = Job().run("/usr/bin/hdiutil", ["detach", "-force", mount.path]); try? fm.removeItem(at: mount) }
        for n in ["download.dmg", "Unpacking"] + (ready ? ["Ready"] : []) { try? fm.removeItem(at: folder.appendingPathComponent(n)) }
    }

    private func findPrevious() {
        if let v = UpdateFiles.version(Self.kept.path), v.id == Self.id, v.version != UpdateCheck.current { previous = v.version } else { previous = nil }
    }

    /// Main thread: monitors, outputs and connections are back (AfterLaunch). If that holds for 10 s, this version is up.
    func settled() {
        guard proving else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.markStarted() }
    }

    /// Tells the updater; without it the old version comes back when this one is gone.
    private func markStarted(leaving out: Bool = false) {
        guard proving, var s = UpdateFiles.read(UpdateState.self, Self.stateURL), s.phase == .starting else { return }
        s.phase = .started
        do { try UpdateFiles.write(s, Self.stateURL); AppLog.info("Update: \(s.from) → \(s.to) is up") } catch { AppLog.error("Update: \(error)"); return }
        proving = false
        if !out { BackstageLink.start() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.findPrevious() }       // the updater moves it there now
    }

    /// GitHub answered: a download that is no longer the latest version (withdrawn, or a newer one is out) is dropped.
    func latestIs(_ v: String) {
        guard case let .ready(r) = phase, r != v else { return }
        phase = .idle
        queue.async { try? FileManager.default.removeItem(at: Self.staged.deletingLastPathComponent()) }
    }

    /// Both ways out of HongMix (ProjectIO). True = the updater starts HongMix again.
    func leaving(signal: Bool) -> Bool {
        job?.cancel()
        markStarted(leaving: true)
        guard let p = pending, !signal else { return false }
        pending = nil
        let plan = Self.folder.appendingPathComponent(UpdateFiles.plan)
        do {
            try UpdateFiles.write(p, plan)
            let u = Process()
            u.executableURL = Self.folder.appendingPathComponent("HongMix Updater.app/Contents/MacOS/HongMix Updater")
            u.arguments = [plan.path]
            try u.run()
            AppLog.info("Update: updater started (\(p.from) → \(p.to))")
            return true
        } catch {
            AppLog.error("Update: updater did not start: \(error)")
            ProjectIO.relaunchAfterQuit = true          // nothing changed: this version opens again
            return false
        }
    }

    /// "Cancel" on the outputs-running question.
    func quitCancelled() {
        guard let p = pending else { return }
        pending = nil
        phase = p.keep.isEmpty ? .idle : .ready(p.to)
    }

    /// "Quit" on that question: a recording or stream that started meanwhile keeps HongMix open.
    func stoppedByShow() -> Bool {
        guard pending != nil, Self.live != nil else { return false }
        quitCancelled()
        return true
    }

    func closeResult() {
        result = nil
        if var s = UpdateFiles.read(UpdateState.self, Self.stateURL) { s.seen = true; try? UpdateFiles.write(s, Self.stateURL) }
    }
    func closeFailure() { if case .failed = phase { phase = .idle } }
    private func forgetState() { try? FileManager.default.removeItem(at: Self.stateURL) }

    func deletePrevious() {
        guard pending == nil else { return }
        previous = nil
        queue.async { try? FileManager.default.removeItem(at: Self.kept) }
    }

    // MARK: download

    private final class Job {
        private let lock = NSLock()
        private var off = false
        private var process: Process?
        var task: URLSessionTask?            // main
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return off }
        func cancel() { lock.lock(); off = true; let p = process; lock.unlock(); if p?.isRunning == true { p?.terminate() }; task?.cancel() }

        /// A system tool; true = it ended with 0.
        func run(_ tool: String, _ args: [String], evenCancelled: Bool = false) -> Bool {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            p.qualityOfService = .utility
            lock.lock()
            if off && !evenCancelled { lock.unlock(); return false }
            do { try p.run() } catch { lock.unlock(); return false }
            if !evenCancelled { process = p }
            lock.unlock()
            p.waitUntilExit()
            return p.terminationStatus == 0
        }
    }

    func start() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard job == nil, pending == nil, !proving, case let .newer(version, _) = UpdateCheck.shared.state, UpdateCheck.shared.autoSize > 0 else { return }
        guard Self.live == nil else { return }
        guard Self.canReplace(Self.appPath) else { phase = .failed(.place); return }
        if case .ready(version) = phase { return }
        let j = Job()
        job = j
        phase = .downloading(done: 0, total: UpdateCheck.shared.autoSize)
        AppLog.info("Update: getting \(version)")
        watch(j)
        let base = UpdateCheck.downloads + "v\(version)/"
        guard let mu = URL(string: base + UpdatePackage.assetName), let du = URL(string: base + UpdatePackage.fileName(version)) else { end(j, .manifest); return }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.httpAdditionalHeaders = ["User-Agent": "HongMix/\(UpdateCheck.current)"]
        let small = URLSession(configuration: cfg)
        let t = small.dataTask(with: mu) { data, resp, err in
            small.finishTasksAndInvalidate()
            guard err == nil, (resp as? HTTPURLResponse)?.statusCode == 200, let data else { self.end(j, .network); return }
            let os = ProcessInfo.processInfo.operatingSystemVersion
            let m: UpdateManifest
            do {
                m = try UpdatePackage.open(data, version: version, current: UpdateCheck.current, bundleID: Self.id,
                                           macOS: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
            } catch { AppLog.error("Update: refused: \(error)"); self.end(j, .manifest); return }
            DispatchQueue.main.async { self.download(j, m, du, cfg) }
        }
        j.task = t
        t.resume()
    }

    private func download(_ j: Job, _ m: UpdateManifest, _ url: URL, _ cfg: URLSessionConfiguration) {
        guard !j.cancelled else { return }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // the download, the unpacked app and room to breathe; the old version is moved, not copied
            let free = try Self.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? 0
            guard free > m.size * 5 + 2_000_000_000 else { end(j, .space); return }
        } catch { end(j, .copy); return }
        let file = Self.folder.appendingPathComponent("download.dmg")
        try? fm.removeItem(at: file)
        phase = .downloading(done: 0, total: m.size)
        let d = Download(to: file, limit: m.size) { done in
            DispatchQueue.main.async { if self.job === j, !j.cancelled { self.phase = .downloading(done: done, total: m.size) } }
        } finished: { ok in
            DispatchQueue.main.async {
                guard self.job === j, !j.cancelled else { return }
                guard ok else { self.end(j, .network); return }
                self.phase = .checking
                self.queue.async { self.unpack(j, m, file) }
            }
        }
        let s = URLSession(configuration: cfg, delegate: d, delegateQueue: nil)
        let t = s.downloadTask(with: url)
        j.task = t
        t.resume()
        s.finishTasksAndInvalidate()
    }

    private final class Download: NSObject, URLSessionDownloadDelegate {
        let file: URL, limit: Int64, progress: (Int64) -> Void, finished: (Bool) -> Void
        private var saved = false, last = Date.distantPast
        init(to: URL, limit: Int64, progress: @escaping (Int64) -> Void, finished: @escaping (Bool) -> Void) {
            file = to; self.limit = limit; self.progress = progress; self.finished = finished
        }
        func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite: Int64) {
            if n > limit { t.cancel(); return }
            if Date().timeIntervalSince(last) > 0.25 { last = Date(); progress(n) }
        }
        func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo u: URL) {
            guard (t.response as? HTTPURLResponse)?.statusCode == 200 else { return }
            do { try FileManager.default.moveItem(at: u, to: file); saved = true } catch { AppLog.error("Update: \(error)") }
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { finished(e == nil && saved) }
    }

    /// Background: checksum, then the app out of the disk image, then its own signature and version.
    private func unpack(_ j: Job, _ m: UpdateManifest, _ file: URL) {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: file) }
        guard let d = UpdatePackage.digest(file, cancelled: { j.cancelled }) else { end(j, .file); return }
        guard d.size == m.size, d.sha256 == m.sha256 else { AppLog.error("Update: the file is not the one that was signed"); end(j, .file); return }
        let mount = Self.folder.appendingPathComponent("mount"), ready = Self.staged.deletingLastPathComponent()
        let half = Self.folder.appendingPathComponent("Unpacking")
        try? fm.removeItem(at: half); try? fm.removeItem(at: ready)
        do {
            try fm.createDirectory(at: mount, withIntermediateDirectories: true)
            try fm.createDirectory(at: half, withIntermediateDirectories: true)
        } catch { end(j, .copy); return }
        var ok = j.run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-noverify", "-mountpoint", mount.path, file.path])
        let app = half.appendingPathComponent("HongMix.app")
        if ok { ok = j.run("/usr/bin/ditto", [mount.path + "/HongMix.app", app.path]) }
        if !j.run("/usr/bin/hdiutil", ["detach", mount.path], evenCancelled: true) { _ = j.run("/usr/bin/hdiutil", ["detach", "-force", mount.path], evenCancelled: true) }
        try? fm.removeItem(at: mount)
        guard ok, !j.cancelled else { try? fm.removeItem(at: half); end(j, .copy); return }
        guard let v = UpdateFiles.version(app.path), v.version == m.version, v.build == m.build, v.id == m.bundleID, Self.intact(app.path, j) else {
            AppLog.error("Update: the app in the download is damaged"); try? fm.removeItem(at: half); end(j, .file); return
        }
        do { try fm.moveItem(at: half, to: ready) } catch { try? fm.removeItem(at: half); end(j, .copy); return }
        end(j, nil, ready: m.version)
    }

    private static func intact(_ app: String, _ j: Job) -> Bool { j.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app]) }

    private func end(_ j: Job, _ f: Failure?, ready: String? = nil) {
        DispatchQueue.main.async {
            guard self.job === j else { return }
            self.job = nil
            if j.cancelled { return }          // cancel() set the phase
            if let f { self.phase = .failed(f); AppLog.warn("Update: stopped (\(f))") }
            if let ready { self.phase = .ready(ready); self.later = false; AppLog.info("Update: \(ready) is ready to install") }
        }
    }

    func cancel(_ why: Failure? = nil) {
        guard let j = job else { return }
        j.cancel()
        job = nil
        phase = why.map { .failed($0) } ?? .idle
        AppLog.info("Update: canceled\(why == nil ? "" : " (on air)")")
    }

    /// Going on air stops the download at once.
    private func watch(_ j: Job) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.job === j else { return }
            if Self.live != nil { self.cancel(.onAir); return }
            self.watch(j)
        }
    }

    // MARK: install, go back

    func install() {
        guard case let .ready(v) = phase else { return }
        hand(fresh: Self.staged.path, keep: Self.kept.path, to: v)
    }

    func goBack() {
        guard let v = previous, job == nil, pending == nil, !proving, Self.live == nil else { return }
        let a = NSAlert()
        a.messageText = UpdateNotice.say("%@으로 되돌릴까요?", v)
        a.informativeText = L("HongMix가 꺼졌다가 다시 켜집니다. 지금 작업은 저장됩니다.")
        a.addButton(withTitle: L("이전 버전으로")); a.addButton(withTitle: L("취소"))
        NonModalAlert.show(a, id: "updateGoBack", replace: true, focus: NSApp.isActive) { r in
            if r == .alertFirstButtonReturn, self.previous == v { self.hand(fresh: Self.kept.path, keep: "", to: v) }
        }
    }

    /// Checks the bundle once more, gets the updater out of the app, then the normal quit.
    private func hand(fresh: String, keep: String, to: String) {
        guard job == nil, pending == nil, Self.live == nil else { return }
        guard Self.canReplace(Self.appPath) else { phase = .failed(.place); return }
        let j = Job()
        job = j
        phase = .checking
        watch(j)
        queue.async {
            let fm = FileManager.default, u = Self.folder.appendingPathComponent("HongMix Updater.app")
            guard let v = UpdateFiles.version(fresh), v.version == to, v.id == Self.id, Self.intact(fresh, j) else {
                if !j.cancelled, !keep.isEmpty { try? fm.removeItem(atPath: fresh) }
                self.end(j, .file); return
            }
            do {
                try? fm.removeItem(at: u)
                try fm.copyItem(at: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/HongMix Updater.app"), to: u)
                // Part of this app, which the user has already approved and is running. Were macOS to ask about the
                // copy again, it would do so after HongMix has quit.
                Self.unquarantine(u)
            } catch { AppLog.error("Update: \(error)"); self.end(j, .copy); return }
            DispatchQueue.main.async {
                guard self.job === j, !j.cancelled else { return }
                self.job = nil
                guard Self.live == nil else { self.phase = .failed(.onAir); return }
                self.pending = self.plan(fresh: fresh, keep: keep, to: to, build: v.build)
                self.phase = .quitting(to)
                ProjectIO.requestQuit()
            }
        }
    }

    private func plan(fresh: String, keep: String, to: String, build: String) -> UpdatePlan {
        let back = keep.isEmpty, now = UpdateCheck.current, qc = Self.id.hasSuffix(".qc")
        return UpdatePlan(pid: getpid(), app: Self.appPath, fresh: fresh, keep: keep, bundleID: Self.id, from: now, to: to, toBuild: build,
                          support: StorageManager.support,
                          preferences: qc ? [Self.id] : [Self.id, Backstage.bundleID],
                          hidden: qc,               // a test copy never comes to the front
                          environment: qc ? ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("HONGMIX_") || $0.key == "CFFIXED_USER_HOME" } : [:],
                          title: back ? UpdateNotice.say("%@으로 되돌리는 중", to) : Lf("%@ 설치 중", to),
                          note: L("끝나면 HongMix가 저절로 켜집니다."),
                          steps: [L("설정과 프로젝트 백업"), Lf("%@ 확인", to), back ? L("이전 버전으로 바꾸는 중") : L("새 버전으로 바꾸는 중"), L("다시 켜서 확인")],
                          broken: L("이전 버전을 제자리에 돌려놓지 못했습니다. 아래 폴더의 HongMix를 응용 프로그램 폴더로 옮기세요."))
    }
}
