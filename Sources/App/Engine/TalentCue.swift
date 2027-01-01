import Foundation
import QuartzCore
import Combine

/// Talent Cue (a simple stage timer): what the presenter's "Talent Display" shows — a message pushed by
/// the operator, a countdown with colour phases, or an idle screen (clock, logo, title, black).
/// Controlled from the Talent Cue window and by a moderator through `/talent?key=…` (TalentRemote.swift).
/// Main thread only.
final class TalentCue: ObservableObject {
    static let shared = TalentCue()

    struct Message: Codable, Identifiable, Equatable {
        var id = UUID()
        var text: String
        var color = "#FFFFFF"
    }

    enum Idle: String, Codable, CaseIterable, Identifiable {
        case clock, logo, title, black
        var id: String { rawValue }
        var label: String {
            switch self {
            case .clock: return L("시계")
            case .logo: return L("로고")
            case .title: return L("제목만")
            case .black: return L("검은 화면")
            }
        }
    }

    struct Settings: Codable, Equatable {
        var title = ""
        var idle: Idle = .clock
        var background = "#000000"
        var backgroundImage = ""
        var logoPath = ""
        var timerScale = 1.0
        var messageScale = 1.0
        var clockUnderTimer = true
        var clock24h = true
        var colorNormal = "#2ECC40"
        var colorWarning = "#FF9F1A"
        var colorCritical = "#FF3B30"
        var flashOvertime = true
    }

    @Published var settings = Settings() { didSet { if isMirror { mirrorSettings(oldValue) } else { save(); changed() } } }
    /// Prepared messages; one of them can be on the display.
    @Published var messages: [Message] = [] { didSet { if isMirror { mirrorMessages(oldValue) } else { save(); changed() } } }
    @Published var timer = TalentTimer() { didSet { if isMirror { mirrorTimerSetup(oldValue) } else { save(); changed() } } }
    @Published var liveMessageID: UUID? = nil { didSet { changed() } }
    /// Make the live message stand out (it blinks)
    @Published var flash = false { didSet { if isMirror { mirrorFlag("flash", \.flash, oldValue) } else { changed() } } }
    @Published var timerOnDisplay = false { didSet { if isMirror { mirrorFlag("timerShown", \.timerOnDisplay, oldValue) } else { changed() } } }
    /// Everything off: a black screen
    @Published var blackout = false { didSet { if isMirror { mirrorFlag("blackout", \.blackout, oldValue) } else { changed() } } }
    /// Secret part of the moderator link
    @Published private(set) var token: String

    var liveMessage: Message? { messages.first { $0.id == liveMessageID } }

    /// Option (off by default): a strip on the display with the video on air and its time left.
    static let showVideoKey = "talentShowsVideo"
    /// What plays on air now: name + seconds left. Set by the engine; nil in Backstage (no video there).
    static var nowPlaying: (() -> (name: String, remaining: Double)?)?

    private static let key = "talentCue"
    private struct Saved: Codable { var settings: Settings; var messages: [Message]; var timer: TalentTimer }

    /// app = `shared`. mirror = the copy of the main Mac's Talent Cue (3.0.8 Mac link): never reads or writes
    /// anything here, every change is sent there. bench = tests (no disk).
    enum Role { case app, mirror, bench }
    private let role: Role
    private let forward: ((String, TalentArgs) -> Bool)?
    var isMirror: Bool { role == .mirror }
    // mirror only: the main Mac's video strip and web link, an error, the frozen time of a lost link
    @Published var showsVideo = false { didSet { if isMirror { mirrorFlag("showVideo", \.showsVideo, oldValue) } } }
    @Published private(set) var web = TalentWeb()
    @Published var linkError: String?
    private(set) var frozenAt: Date?
    private var video: TalentVideo?
    private var last: TalentState?
    private var offset: Double?                 // this Mac's clock minus the main Mac's
    private var appliedOffset: Double?          // the one the shown timer uses
    private var held: [String: Double] = [:]    // just changed here: older states don't put it back
    private var localImages: [String: String] = [:]     // main Mac's path → copy on this Mac
    private var askedImages: Set<String> = []
    /// (which, the main Mac's path) → that picture's bytes.
    var fetchImage: ((String, @escaping (_ name: String, _ data: Data) -> Void) -> Void)?

    init(role: Role = .app, forward: ((String, TalentArgs) -> Bool)? = nil) {
        self.role = role
        self.forward = forward
        if role != .app {
            token = role == .bench ? TalentCue.newToken() : ""
            return
        }
        defer { startSync() }
        if TalentCue.inBackstage {
            // HongMix owns the key; Backstage only reads it (linkToken). Up to 2.8.4 Backstage wrote its own copy
            // into its own settings and kept refusing every new link on port 8089: remove that copy.
            UserDefaults.standard.removeObject(forKey: "talentCueToken")
            token = ""
        } else {
            token = UserDefaults.standard.string(forKey: "talentCueToken") ?? TalentCue.newToken()
            UserDefaults.standard.set(token, forKey: "talentCueToken")
        }
        // 2.9.3: Backstage reads HongMix's own saved cues and never keeps a copy of its own: its copy shadowed
        // the main app's (stale messages / settings after a Backstage takeover). Remove any old copy.
        let source: UserDefaults
        if TalentCue.inBackstage {
            UserDefaults.standard.removeObject(forKey: Self.key)
            source = UserDefaults(suiteName: "com.hongseunghoon.HongMix") ?? .standard
        } else {
            source = .standard
        }
        if let d = source.data(forKey: Self.key), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            settings = s.settings
            messages = s.messages
            timer = s.timer
        } else {
            messages = [L("1분 남았습니다"), L("마무리해 주세요"), L("조금 더 크게 말씀해 주세요"), L("질문 받기")]
                .map { Message(text: $0) }
        }
    }

    private func save() {
        if TalentCue.inBackstage || role != .app { return }     // 2.9.3: HongMix owns the saved cues (see init)
        if let d = try? JSONEncoder().encode(Saved(settings: settings, messages: messages, timer: timer)) {
            UserDefaults.standard.set(d, forKey: Self.key)
        }
    }

    // MARK: Live state shared with Backstage (crash safety net)
    //
    // HongMix and its Backstage process (Backstage.swift) both run this model. Every change is written to
    // `talent-live.json`; each side reads the file 4× a second and takes over what the other wrote. The timer
    // is a start time, so both show the same countdown — and it keeps running when HongMix is gone.

    private struct Live: Codable {
        var settings: Settings, messages: [Message], timer: TalentTimer
        var liveMessageID: UUID?, flash: Bool, timerOnDisplay: Bool, blackout: Bool
    }
    private static let liveURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HongMix", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("talent-live.json")
    }()
    private var applying = false
    private var writePending = false
    private var lastLive: Data?
    private var syncTimer: Timer?

    private func changed() {
        guard role == .app, !applying, !writePending else { return }
        writePending = true
        DispatchQueue.main.async { [weak self] in self?.writeLive() }      // one write for several changes
    }

    private func writeLive() {
        writePending = false
        let live = Live(settings: settings, messages: messages, timer: timer, liveMessageID: liveMessageID, flash: flash,
                        timerOnDisplay: timerOnDisplay, blackout: blackout)
        guard let d = try? JSONEncoder().encode(live), d != lastLive else { return }
        lastLive = d
        try? d.write(to: Self.liveURL, options: .atomic)
    }

    private func readLive(maxAge: TimeInterval? = nil) {
        if let maxAge, let m = (try? FileManager.default.attributesOfItem(atPath: Self.liveURL.path))?[.modificationDate] as? Date,
           Date().timeIntervalSince(m) > maxAge {
            // too old to bring back: remember it as seen, so the 0.25 s sync doesn't apply it a moment later
            lastLive = try? Data(contentsOf: Self.liveURL)
            // 2.9.4: but the settings and messages are kept — the file is the newest copy of them (either side
            // writes it on every change), and edits made in Backstage while HongMix was gone were lost otherwise.
            // What was on air (message, flash, blackout, timer) stays off.
            if let d = lastLive, let l = try? JSONDecoder().decode(Live.self, from: d) {
                if settings != l.settings { settings = l.settings }
                if messages != l.messages { messages = l.messages }
            }
            return
        }
        guard let d = try? Data(contentsOf: Self.liveURL) else { return }
        applyLive(d)
    }

    /// Main thread: the live file's content (read elsewhere) if it is new.
    private func applyLive(_ d: Data) {
        guard d != lastLive, let l = try? JSONDecoder().decode(Live.self, from: d) else { return }
        lastLive = d
        applying = true
        if settings != l.settings { settings = l.settings }
        if messages != l.messages { messages = l.messages }
        if timer != l.timer { timer = l.timer }
        if liveMessageID != l.liveMessageID { liveMessageID = l.liveMessageID }
        if flash != l.flash { flash = l.flash }
        if timerOnDisplay != l.timerOnDisplay { timerOnDisplay = l.timerOnDisplay }
        if blackout != l.blackout { blackout = l.blackout }
        applying = false
    }

    private func startSync() {
        readLive(maxAge: 600)     // a restarted HongMix picks up the message and timer that were on (not a day-old one)
        // 2.9.5: the file is looked at off the main thread (its date and size; read only when they change), and the
        // main thread is touched only when it did
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.pollLive() }
        RunLoop.main.add(t, forMode: .common)
        syncTimer = t
    }

    private let pollQueue = DispatchQueue(label: "HongMix.talentcue.poll", qos: .utility)
    private var polling = false                                   // main
    private var pollSkips = 0                                     // main
    private var lastStamp: (Date, Int)?                           // pollQueue

    private func pollLive() {
        guard !polling else { return }
        // #153: Backstage is the only other writer; with it turned off a look every 2 s is enough
        if !TalentCue.inBackstage && !Backstage.enabled {
            pollSkips += 1
            if pollSkips < 8 { return }
        }
        pollSkips = 0
        polling = true
        pollQueue.async { [weak self] in
            guard let self else { return }
            var data: Data?
            let a = try? FileManager.default.attributesOfItem(atPath: Self.liveURL.path)
            if let m = a?[.modificationDate] as? Date, let n = (a?[.size] as? NSNumber)?.intValue {
                if self.lastStamp.map({ $0.0 != m || $0.1 != n }) ?? true {
                    self.lastStamp = (m, n)
                    data = try? Data(contentsOf: Self.liveURL)
                }
            }
            DispatchQueue.main.async {
                self.polling = false
                if let data { self.applyLive(data) }
            }
        }
    }

    private static func newToken() -> String {
        (0..<4).map { _ in String(UInt32.random(in: 0...UInt32.max), radix: 36) }.joined()
    }

    /// Running as the Backstage helper (port 8089), not as HongMix.
    static let inBackstage = CommandLine.arguments.contains(Backstage.flag)

    /// The key the moderator link must carry. In Backstage it is read from HongMix's settings on every request,
    /// so a new link made in HongMix works on port 8089 at once.
    var linkToken: String {
        guard TalentCue.inBackstage else { return token }
        let app = Backstage.mainBundleID as CFString
        CFPreferencesAppSynchronize(app)
        return (CFPreferencesCopyAppValue("talentCueToken" as CFString, app) as? String) ?? ""
    }

    /// New moderator link; the old one stops working.
    func regenerateToken() {
        if sent("newLink") { return }
        token = TalentCue.newToken()
        if role == .app { UserDefaults.standard.set(token, forKey: "talentCueToken") }
    }

    // MARK: Actions (window and web remote)

    func show(_ id: UUID) {
        if sent("show", TalentArgs(id: id)) { return }
        guard messages.contains(where: { $0.id == id }) else { return }
        liveMessageID = id
        blackout = false
    }

    func hideMessage() {
        if sent("hide") { return }
        liveMessageID = nil
        flash = false
    }

    func addMessage(_ text: String, color: String = "#FFFFFF", id: UUID = UUID()) -> Message? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let m = Message(id: id, text: String(t.prefix(500)), color: color)
        if let forward { return forward("msgAdd", TalentArgs(id: id, text: m.text, color: color)) ? m : nil }
        messages.append(m)
        return m
    }

    func deleteMessage(_ id: UUID) {
        if sent("msgDelete", TalentArgs(id: id)) { return }
        if liveMessageID == id { hideMessage() }
        messages.removeAll { $0.id == id }
    }

    func startTimer() { if !sent("start") { timer.start(at: Date()); timerOnDisplay = true; blackout = false } }
    func pauseTimer() { if !sent("pause") { timer.pause(at: Date()) } }
    func resetTimer() { if !sent("reset") { timer.reset() } }
    func addTime(_ seconds: Double) { if !sent("add", TalentArgs(n: seconds)) { timer.add(seconds: seconds) } }
    func setTimer(seconds: Double) {
        if sent("set", TalentArgs(n: seconds)) { return }
        timer.reset()
        timer.duration = max(0, min(24 * 3600, seconds))
    }

    func enableServer() { _ = sent("enableServer") }      // mirror only: this Mac's window does it itself

    /// The video strip's content: this Mac's, or what the main Mac plays.
    var videoNow: (name: String, remaining: Double)? {
        guard isMirror else { return TalentCue.nowPlaying?() }
        return video.map { ($0.name, max(0, $0.ends + (offset ?? 0) - (frozenAt ?? Date()).timeIntervalSince1970)) }
    }

    /// Moderator page commands (`/talent/cmd?key=…&a=…`). Returns an error text, nil = done.
    func perform(_ q: [String: String]) -> String? {
        let id = q["id"].flatMap(UUID.init(uuidString:))
        let on = q["on"] == "1"
        switch q["a"] ?? "" {
        case "show": guard let id else { return "id?" }; show(id)
        case "hide": hideMessage()
        case "flash": flash = on
        case "add":
            guard let m = addMessage(q["text"] ?? "", color: q["color"] ?? "#FFFFFF") else { return "text?" }
            if q["show"] == "1" { show(m.id) }
        case "delete": guard let id else { return "id?" }; deleteMessage(id)
        case "start": startTimer()
        case "pause": pauseTimer()
        case "reset": resetTimer()
        case "set": guard let s = q["sec"].flatMap({ apiDouble($0) }) else { return "sec?" }; setTimer(seconds: s)
        case "plus": guard let s = q["sec"].flatMap({ apiDouble($0) }) else { return "sec?" }; timer.add(seconds: max(-3600, min(3600, s)))
        case "timer": timerOnDisplay = on
        case "blackout": blackout = on
        default: return "unknown action"
        }
        return nil
    }

    /// State for the moderator page (polled). No file paths.
    func stateJSON(now: Date = Date()) -> String {
        let colors: [TalentTimer.Phase: String] = [.normal: settings.colorNormal, .warning: settings.colorWarning,
                                                   .critical: settings.colorCritical, .overtime: settings.colorCritical]
        let phase = timer.phase(at: now)
        let s: [String: Any] = [
            "title": settings.title, "idle": settings.idle.rawValue, "blackout": blackout,
            "live": liveMessageID?.uuidString ?? "", "flash": flash,
            "messages": messages.map { ["id": $0.id.uuidString, "text": $0.text, "color": $0.color] },
            "timer": ["text": TalentTimer.format(timer.displaySeconds(at: now)), "phase": phase.rawValue,
                      "color": colors[phase] ?? "#FFFFFF", "running": timer.running, "visible": timerOnDisplay,
                      "duration": Int(timer.duration)],
        ]
        return WebRemote.json(s)
    }
}

// MARK: Mac link (3.0.8): the copy of the main Mac's Talent Cue

extension TalentCue {
    private static let hold = 1.0
    private func sent(_ name: String, _ args: TalentArgs = TalentArgs()) -> Bool {
        guard let forward else { return false }
        _ = forward(name, args)
        return true
    }

    /// A change made in this Mac's window: sent; not sent (link down) = taken back.
    private func forwardChange(_ name: String, _ args: TalentArgs, hold key: String, undo: () -> Void) {
        if forward?(name, args) == true {
            held[key] = CACurrentMediaTime()
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.hold + 0.1) { [weak self] in
                if let self, let s = self.last { self.mirrorApply(s) }
            }
        } else {
            applying = true; undo(); applying = false
        }
    }

    private func mirrorFlag(_ name: String, _ kp: ReferenceWritableKeyPath<TalentCue, Bool>, _ old: Bool) {
        guard !applying, self[keyPath: kp] != old else { return }
        forwardChange(name, TalentArgs(on: self[keyPath: kp]), hold: name) { self[keyPath: kp] = old }
    }

    private func mirrorSettings(_ old: Settings) {
        guard !applying, settings != old else { return }
        if settings.logoPath != old.logoPath { sendImage("logo", settings.logoPath) }
        if settings.backgroundImage != old.backgroundImage { sendImage("background", settings.backgroundImage) }
        var a = settings, b = old
        a.logoPath = ""; a.backgroundImage = ""; b.logoPath = ""; b.backgroundImage = ""
        if a != b { forwardChange("settings", TalentArgs(settings: a), hold: "settings") { self.settings = old } }
    }

    private func mirrorMessages(_ old: [Message]) {
        guard !applying else { return }
        for m in messages {
            if let o = old.first(where: { $0.id == m.id }), o != m {
                forwardChange("msgEdit", TalentArgs(id: m.id, text: m.text, color: m.color), hold: m.id.uuidString) { self.messages = old }
            }
        }
    }

    private func mirrorTimerSetup(_ old: TalentTimer) {
        guard !applying, timer != old else { return }
        forwardChange("timerSetup", TalentArgs(timer: TalentSetup(duration: timer.duration, warnAt: timer.warnAt,
                                                                  criticalAt: timer.criticalAt, countUp: timer.countUp)),
                      hold: "timer") { self.timer = old }
    }

    /// The file was chosen on this Mac: read it here, send its bytes.
    private func sendImage(_ which: String, _ path: String) {
        guard !path.isEmpty else { _ = sent("image", TalentArgs(text: which)); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue ?? 0
            let data = size > 0 && size <= TalentArgs.maxImage ? try? Data(contentsOf: URL(fileURLWithPath: path)) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                guard let data else { self.linkError = TalentArgs.tooBig; return }
                _ = self.sent("image", TalentArgs(text: which, name: (path as NSString).lastPathComponent, data: data))
            }
        }
    }

    /// The path this Mac can show for a picture of the main Mac (asked once).
    private func localImage(_ which: String, _ path: String) -> String {
        if path.isEmpty { return "" }
        if let l = localImages[path] { return l }
        if !askedImages.contains(path), let fetchImage {
            askedImages.insert(path)
            fetchImage(which) { [weak self] name, data in
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HongMix-maclink/\(which)-\(UUID().uuidString)")
                let url = dir.appendingPathComponent((name as NSString).lastPathComponent)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                guard let self, (try? data.write(to: url)) != nil else { return }
                self.localImages[path] = url.path
                if let s = self.last { self.mirrorApply(s) }
            }
        }
        return path     // its name shows; the picture follows
    }

    func mirrorApply(_ s: TalentState, at t: Double = CACurrentMediaTime()) {
        guard isMirror else { return }
        last = s
        held = held.filter { t - $0.value < Self.hold }
        var n = s.settings
        if held["settings"] != nil {
            n = settings
        }
        n.logoPath = localImage("logo", s.settings.logoPath)
        n.backgroundImage = localImage("background", s.settings.backgroundImage)
        let msgs = s.messages.map { m in held[m.id.uuidString] != nil ? messages.first { $0.id == m.id } ?? m : m }
        var tm = s.timer
        tm.shift(by: appliedOffset ?? 0)
        if held["timer"] != nil {
            tm.duration = timer.duration; tm.warnAt = timer.warnAt; tm.criticalAt = timer.criticalAt; tm.countUp = timer.countUp
        }
        applying = true
        if settings != n { settings = n }
        if messages != msgs { messages = msgs }
        if timer != tm { timer = tm }
        if liveMessageID != s.liveMessageID { liveMessageID = s.liveMessageID }
        if held["flash"] == nil, flash != s.flash { flash = s.flash }
        if held["timerShown"] == nil, timerOnDisplay != s.timerOnDisplay { timerOnDisplay = s.timerOnDisplay }
        if held["blackout"] == nil, blackout != s.blackout { blackout = s.blackout }
        if held["showVideo"] == nil, showsVideo != s.web.showVideo { showsVideo = s.web.showVideo }
        applying = false
        if web != s.web { web = s.web }
    }

    func mirrorClock(_ c: TalentClock, at t: Double = CACurrentMediaTime(), wall: Double = Date().timeIntervalSince1970) {
        guard isMirror, c.now > 0 else { return }
        let sample = wall - c.now
        let new = offset.map { min($0 + 0.002, sample) } ?? sample
        offset = new
        let moved = abs(new - (appliedOffset ?? .infinity)) > 0.05     // a few ms of jitter: not a change
        if moved { appliedOffset = new }
        if video?.name != c.video?.name || video?.ends != c.video?.ends { video = c.video; objectWillChange.send() }
        if moved, let s = last { mirrorApply(s, at: t) }
    }

    func mirrorLink(up: Bool) {
        guard isMirror else { return }
        if up { frozenAt = nil; offset = nil; appliedOffset = nil; askedImages = [] } else if frozenAt == nil { frozenAt = Date(); held = [:] }
        objectWillChange.send()
    }
    /// Another main Mac, or none: as new.
    func mirrorReset() {
        guard isMirror else { return }
        last = nil; video = nil; offset = nil; appliedOffset = nil; frozenAt = nil
        held = [:]; localImages = [:]; askedImages = []
        applying = true
        settings = Settings(); messages = []; timer = TalentTimer(); liveMessageID = nil
        flash = false; timerOnDisplay = false; blackout = false; showsVideo = false
        applying = false
        web = TalentWeb(); linkError = nil
    }
}
