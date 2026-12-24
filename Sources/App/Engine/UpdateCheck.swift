import Foundation
import Combine
import Network

/// "New version available" notice (2.9.x). Asks GitHub for the latest release's version number only:
/// no server, no account; UpdateInstaller downloads and installs, only when asked. At every launch and whenever the pre-show check opens, off the
/// main thread, never while recording/streaming, and never when the operator turned off outside connections in the
/// pre-show check (SystemCheck.internetCheck). Errors never reach the UI as anything but `.failed`.
/// Shown only inside the pre-show check window (and a small hint in Settings › About when not live).
final class UpdateCheck: ObservableObject {
    static let shared = UpdateCheck()

    enum State: Equatable {
        case unknown
        case checking
        case upToDate
        case newer(version: String, url: String)
        case failed
        /// 2.9.5: no internet connection (told apart from other failures); rechecked once when it comes back
        case offline
    }

    static let enabledKey = "updateCheckEnabled"           // Settings › General › 업데이트 확인 (default on)
    static let dismissedKey = "updateCheckDismissed"       // "이 버전 알림 끄기": the version string
    static let lastAttemptKey = "updateCheckLastAttempt"   // seconds since 1970
    static let lastOKKey = "updateCheckLastOK"             // the last attempt succeeded
    static let latestKey = "updateCheckLatest"             // cached latest version ("2.9.1")
    static let urlKey = "updateCheckURL"
    static let notesKey = "updateCheckNotes"
    static let autoSizeKey = "updateCheckAutoSize"         // bytes of the update file; 0 = this release has none
    /// Same key as SystemCheck.internetCheckKey ("인터넷 속도 측정"): off = no outside connections.
    static let outsideNetworkKey = "startupCheckInternet"

    /// QC copies (own bundle id) can use a test server; what it serves must still carry our signature.
    private static let testBase: String? = Bundle.main.bundleIdentifier?.hasSuffix(".qc") == true ? UserDefaults.standard.string(forKey: "updateTestBase") : nil
    static let apiURL = testBase.map { $0 + "latest.json" } ?? "https://api.github.com/repos/HongMix/HongMix/releases/latest"
    static let downloads = testBase ?? UpdatePackage.downloads
    static let fallbackPage = "https://github.com/HongMix/HongMix/releases/latest"
    static let interval: TimeInterval = 24 * 3600
    static let retryAfterFailure: TimeInterval = 3600
    static let launchDelay: TimeInterval = 10

    @Published private(set) var state: State = .unknown
    /// Release notes (plain text from GitHub, cut short) for "변경 내용".
    @Published private(set) var notes = ""
    /// Size of the file "Update Now" gets; 0 = this release can only be installed by hand.
    @Published private(set) var autoSize: Int64 = 0
    /// Screenshot hook (UISnapshots "preflight-update"): shown instead of `state` for a moment.
    @Published var forced: State?
    @Published private(set) var dismissed: String

    var shown: State { forced ?? state }

    static var current: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey); shared.objectWillChange.send() }
    }

    /// Outside connections allowed by the pre-show check's network setting.
    static var outsideNetworkAllowed: Bool {
        UserDefaults.standard.object(forKey: outsideNetworkKey) as? Bool ?? true
    }

    /// Main thread, after every answer from GitHub: the latest version (UpdateInstaller).
    var answered: ((String) -> Void)?
    private var running = false
    private var checkedOK = false             // main; 3.0.4: GitHub answered since this launch
    private var scheduled = false
    /// Asked on the main thread before a request: true while REC/STREAM is on (then wait and try later).
    private var isLive: () -> Bool = { false }

    private init() {
        dismissed = UserDefaults.standard.string(forKey: Self.dismissedKey) ?? ""
        loadCache()
        startPathMonitor()
    }

    // MARK: - Connectivity (2.9.5)

    private let pathMonitor = NWPathMonitor()
    private var pathSatisfied = true          // main
    private var recheckWhenOnline = false     // main: the last attempt found no internet

    private func startPathMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            DispatchQueue.main.async {
                guard let self else { return }
                let cameBack = ok && !self.pathSatisfied
                self.pathSatisfied = ok
                // back online after an offline result: one automatic recheck (still never on air: checkIfDue waits)
                if cameBack && self.recheckWhenOnline {
                    self.recheckWhenOnline = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.checkIfDue(force: true) }
                }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "HongMix.updatecheck.path", qos: .utility))
    }

    // MARK: - Dismissal

    func setDismissed(_ on: Bool, version: String) {
        dismissed = on ? version : ""
        UserDefaults.standard.set(dismissed, forKey: Self.dismissedKey)
    }

    /// A newer version the operator has not turned off (banner / About hint).
    var newerNotDismissed: (version: String, url: String)? {
        if case let .newer(v, u) = shown, v != dismissed { return (v, u) }
        return nil
    }

    // MARK: - Scheduling

    /// Called once after launch has settled. Never blocks; the request waits `launchDelay` seconds.
    func start(isLive: @escaping () -> Bool) {
        self.isLive = isLive
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.launchDelay) { [weak self] in
            guard let self else { return }
            self.scheduled = false
            if !self.checkedOK { self.checkIfDue(force: true) }   // every launch asks GitHub once (the pre-show check may have)
        }
    }

    /// Runs a check only if allowed and due (not yet answered since launch, or 24 h ago), or `force`: launch, the
    /// pre-show check opened or run again.
    func checkIfDue(force: Bool = false) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard Self.enabled, Self.outsideNetworkAllowed, !running else { return }
        let d = UserDefaults.standard
        let last = d.double(forKey: Self.lastAttemptKey)
        let wait = d.bool(forKey: Self.lastOKKey) ? Self.interval : Self.retryAfterFailure
        let now = Date().timeIntervalSince1970
        guard force || !checkedOK || last <= 0 || now - last >= wait || now < last else { return }
        if isLive() {     // on air: no network work at all, look again in 10 minutes
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [weak self] in
                self?.scheduled = false
                self?.checkIfDue(force: force)
            }
            return
        }
        let previous = state
        if !pathSatisfied {
            // no network path at all: say so without trying (the path monitor rechecks when it returns)
            recheckWhenOnline = true
            state = Self.keepKnown(previous, else: .offline)
            return
        }
        running = true
        d.set(now, forKey: Self.lastAttemptKey)
        if case .newer = previous {} else { state = .checking }      // a known newer version stays on screen meanwhile
        Self.fetch(current: Self.current) { [weak self] result, offline in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.running = false
                switch result {
                case let .some(r):
                    self.checkedOK = true
                    d.set(true, forKey: Self.lastOKKey)
                    d.set(r.version, forKey: Self.latestKey)
                    d.set(r.url, forKey: Self.urlKey)
                    d.set(r.notes, forKey: Self.notesKey)
                    self.notes = r.notes
                    d.set(NSNumber(value: r.autoSize), forKey: Self.autoSizeKey)
                    self.autoSize = r.autoSize
                    self.state = Self.state(latest: r.version, url: r.url, current: Self.current)
                    self.answered?(r.version)
                case .none:
                    d.set(false, forKey: Self.lastOKKey)
                    // keep a known result from earlier; otherwise "확인 못 함" / "인터넷에 연결되어 있지 않음"
                    let off = offline || !self.pathSatisfied     // the network path went away meanwhile
                    if off { self.recheckWhenOnline = true }
                    self.state = Self.keepKnown(previous, else: off ? .offline : .failed)
                }
            }
        }
    }

    /// A result known from earlier stays; otherwise `fallback`.
    static func keepKnown(_ previous: State, else fallback: State) -> State {
        switch previous {
        case .unknown, .checking, .failed, .offline: return fallback
        default: return previous
        }
    }

    /// 2.9.5: errors that mean "no internet here", not "GitHub / the request failed" (tests/updatecheck).
    static func isOffline(_ error: Error?) -> Bool {
        guard let e = error as? URLError else { return false }
        switch e.code {
        // 2.9.5: only "no connection" counts. cannotFindHost / dnsLookupFailed with a working network is a name that
        // doesn't resolve (DNS, filter, captive portal): a failed check, not offline. A missing network path is
        // caught before the request (pathSatisfied) and after it (fetch completion).
        case .notConnectedToInternet, .networkConnectionLost:
            return true
        default:
            return false
        }
    }

    private func loadCache() {
        let d = UserDefaults.standard
        notes = d.string(forKey: Self.notesKey) ?? ""
        autoSize = (d.object(forKey: Self.autoSizeKey) as? NSNumber)?.int64Value ?? 0
        if let v = d.string(forKey: Self.latestKey), !v.isEmpty {
            state = Self.remembered(latest: v, url: d.string(forKey: Self.urlKey) ?? Self.fallbackPage, current: Self.current)
        }
    }

    /// 3.0.4: what an earlier launch found out. A newer version is still newer; "up to date" may be over by now,
    /// so it is not said again before GitHub answered in this launch.
    static func remembered(latest: String, url: String, current: String) -> State {
        let s = state(latest: latest, url: url, current: current)
        if case .newer = s { return s }
        return .unknown
    }

    static func state(latest: String, url: String, current: String) -> State {
        guard let c = compare(latest, current) else { return .failed }
        return c > 0 ? .newer(version: normalized(latest) ?? latest, url: url) : .upToDate
    }

    // MARK: - Network (background)

    struct Release { let version: String; let url: String; let notes: String; var autoSize: Int64 = 0 }

    /// One GET, 5 s timeout, ephemeral session (no cookies or cache on disk). Completion runs on a
    /// URLSession queue with nil for every kind of failure.
    static func fetch(current: String, completion: @escaping (Release?, _ offline: Bool) -> Void) {
        guard let u = URL(string: apiURL) else { completion(nil, false); return }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 5
        cfg.timeoutIntervalForResource = 5
        cfg.waitsForConnectivity = false
        cfg.httpAdditionalHeaders = ["User-Agent": "HongMix/\(current)", "Accept": "application/vnd.github+json"]
        let session = URLSession(configuration: cfg)
        session.dataTask(with: u) { data, resp, err in
            defer { session.finishTasksAndInvalidate() }
            guard err == nil, (resp as? HTTPURLResponse)?.statusCode == 200, let data = data else {
                completion(nil, isOffline(err)); return
            }
            completion(parse(data), false)
        }.resume()
    }

    /// GitHub `releases/latest` JSON → version, page and notes; nil for drafts, prereleases and odd tags.
    static func parse(_ data: Data) -> Release? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              (obj["draft"] as? Bool) != true, (obj["prerelease"] as? Bool) != true,
              let v = normalized(tag) else { return nil }
        var page = fallbackPage
        if let h = obj["html_url"] as? String, h.hasPrefix("https://github.com/") { page = h }
        var body = (obj["body"] as? String) ?? ""
        if body.count > 4000 { body = String(body.prefix(4000)) + "\n…" }
        // "Update Now" needs both the signed manifest and the file it is about
        let assets = obj["assets"] as? [[String: Any]] ?? []
        func size(_ n: String) -> Int64 { (assets.first { $0["name"] as? String == n }?["size"] as? NSNumber)?.int64Value ?? 0 }
        let auto = size(UpdatePackage.assetName) > 0 ? size(UpdatePackage.fileName(v)) : 0
        return Release(version: v, url: page, notes: body, autoSize: max(0, auto))
    }

    // MARK: - Version numbers (pure; tests/updatecheck)

    /// "v2.9.1" → [2, 9, 1]. nil for anything that is not plain dotted numbers (e.g. "2.9.1-beta").
    static func parts(_ s: String) -> [Int]? {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("v") || t.hasPrefix("V") { t.removeFirst() }
        let comps = t.split(separator: ".", omittingEmptySubsequences: false)
        guard !comps.isEmpty, comps.count <= 6 else { return nil }
        var out: [Int] = []
        for c in comps {
            guard !c.isEmpty, c.count <= 6, c.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(c) else { return nil }
            out.append(n)
        }
        return out
    }

    static func normalized(_ s: String) -> String? {
        parts(s).map { $0.map(String.init).joined(separator: ".") }
    }

    /// >0 if a is newer than b, 0 if equal (2.9 == 2.9.0), <0 if older; nil if either is not a version.
    static func compare(_ a: String, _ b: String) -> Int? {
        guard let x = parts(a), let y = parts(b) else { return nil }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q ? 1 : -1 }
        }
        return 0
    }
}
