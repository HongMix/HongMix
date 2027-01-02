import Foundation
import AppKit
import CoreVideo
import QuartzCore
import Network

/// Teleprompter: the script and the ONE playback state on this Mac (PrompterLogic.swift). Every view follows it:
/// the native inputs (PrompterInput, any number, each with a display profile), the operator preview in the
/// Teleprompter window and browsers (PrompterRemote). Main thread; render queues read `snapshot()`.
final class PrompterEngine: ObservableObject {
    static let shared = PrompterEngine()

    @Published private(set) var doc = PrompterDoc()
    @Published private(set) var playback = PrompterPlayback(script: PrompterScript())
    /// Goes up with every applied script change (browsers fetch the text again).
    @Published private(set) var version = 1
    /// A browser holds the control (paired with the PIN).
    @Published private(set) var remoteControl = false
    @Published private(set) var pin: String
    private var pairing = PrompterPairing()

    /// The profile the operator preview shows (exactly as that output, WYSIWYG), and whether mirrored too.
    /// Per session, not saved. Read by the preview on the main thread.
    @Published var previewProfile: UUID?
    @Published var previewMirrored = false

    /// Characters on a line of the operator preview: "one line back" from a browser uses it.
    var lineChars: Double = 40

    struct Snapshot {
        var script: PrompterScript
        var playback: PrompterPlayback
        var profiles: [PrompterProfile]
        var version: Int
        var looks: Int          // goes up with every profile change
    }
    private let lock = NSLock()
    private var snap: Snapshot
    private var looks = 0

    // MARK: 3.0.8 Mac link
    /// Set only on the copy of the main Mac's prompter (PrompterMirror): every change is sent there, nothing is
    /// computed or saved here. nil on `shared`.
    private let forward: ((String, PrompterArgs) -> Bool)?
    var isMirror: Bool { forward != nil }
    @Published private(set) var net = PrompterNet()
    /// Error text of a command the main Mac could not do.
    @Published var linkError: String?
    /// The window's unapplied text while it shows the other Mac.
    var stash: PrompterStash?
    /// Goes up when the copy belongs to another main Mac: a window still open then does not leave its text here.
    private(set) var owner = 0
    private var frozenAt: Double?               // link down: the picture stands
    private var last: PrompterState?
    private var offset: Double?                 // this Mac's clock minus the main Mac's
    private var held: [UUID: Double] = [:]      // profiles just changed here: older states don't put them back

    /// true: this is the mirror, the command went to the main Mac (or could not: link down).
    private func sent(_ name: String, _ args: PrompterArgs = PrompterArgs()) -> Bool {
        guard let forward else { return false }
        _ = forward(name, args)
        return true
    }

    init(forward: ((String, PrompterArgs) -> Bool)? = nil) {
        self.forward = forward
        PrompterProfile.names = (L("글라스"), L("연출"))
        PrompterScript.openingName = L("오프닝")
        pin = pairing.pin
        snap = Snapshot(script: PrompterScript(), playback: PrompterPlayback(script: PrompterScript()), profiles: PrompterProfile.standard, version: 1, looks: 0)
        publish()
    }

    func snapshot() -> Snapshot { lock.lock(); defer { lock.unlock() }; return snap }
    private func publish() {
        let s = Snapshot(script: doc.script, playback: playback, profiles: doc.profiles, version: version, looks: looks)
        lock.lock(); snap = s; lock.unlock()
    }
    var now: Double { frozenAt ?? CACurrentMediaTime() }
    var script: PrompterScript { doc.script }

    /// Characters before each block, worked out once per script version (the scrubber reads it 10 times a second).
    private var startsCache: (version: Int, starts: [Int]) = (0, [])
    func blockStarts() -> [Int] {
        if startsCache.version != version {
            var n = 0
            startsCache = (version, doc.script.blocks.map { b in defer { n += b.text.utf16.count }; return n })
        }
        return startsCache.starts
    }
    func pos() -> PrompterPos { playback.pos(doc.script, at: now) }

    // MARK: Transport (operator, browser)

    private func change(_ f: (inout PrompterPlayback, PrompterScript, Double) -> Void) {
        f(&playback, doc.script, now)
        doc.wpm = playback.wpm
        publish()
    }
    func toggle() { if !sent("toggle") { change { $0.toggle($1, at: $2) } } }
    func play() { if !sent("play") { change { p, _, t in p.play(at: t) } } }
    func pause() { if !sent("pause") { change { $0.pause($1, at: $2) } } }
    func faster() { if !sent("faster") { change { $0.setWPM($0.wpm + 10, $1, at: $2) } } }
    func slower() { if !sent("slower") { change { $0.setWPM($0.wpm - 10, $1, at: $2) } } }
    func setWPM(_ w: Double) { if !sent("wpm", PrompterArgs(n: w)) { change { $0.setWPM(w, $1, at: $2) } } }
    func lineBack() { let n = lineChars; if !sent("lineBack", PrompterArgs(n: n)) { change { $0.back(chars: n, $1, at: $2) } } }
    func lineForward() { let n = lineChars; if !sent("lineForward", PrompterArgs(n: n)) { change { $0.scroll(by: n, $1, at: $2) } } }
    func scroll(chars: Double) { if !sent("scroll", PrompterArgs(n: chars)) { change { $0.scroll(by: chars, $1, at: $2) } } }
    func move(to p: PrompterPos) {
        if !sent("move", PrompterArgs(n: p.char, id: p.block)) {
            change { pb, s, t in pb.scroll(by: s.global(p) - s.global(pb.pos(s, at: t)), s, at: t) }
        }
    }
    func nextBlock() { if !sent("next") { change { $0.nextBlock($1, at: $2) } } }
    func previousBlock() { if !sent("previous") { change { $0.previousBlock($1, at: $2) } } }
    func jump(to id: UUID) { if !sent("jump", PrompterArgs(id: id)) { change { $0.jump(to: id, $1, at: $2) } } }
    func setBlack(_ on: Bool) { if !sent("black", PrompterArgs(on: on)) { change { $0.setBlack(on, $1, at: $2) } } }
    func toggleBlack() { setBlack(!playback.black) }

    // MARK: Script and profiles

    /// An edit the operator applies: the same words stay on the reading line.
    func apply(_ s: PrompterScript) {
        guard !isMirror, s != doc.script else { return }
        playback.apply(from: doc.script, to: s, at: now)
        doc.script = s
        version += 1
        publish()
    }

    func update(_ p: PrompterProfile) {
        guard let i = doc.profiles.firstIndex(where: { $0.id == p.id }), doc.profiles[i] != p else { return }
        if let forward {
            // shown at once (a name being typed, a slider being dragged must not jump back)
            guard forward("profile", PrompterArgs(profile: p)) else { return }
            held[p.id] = CACurrentMediaTime()
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.hold + 0.1) { [weak self] in self?.reapply() }
        }
        doc.profiles[i] = p
        looks += 1
        publish()
    }
    func addProfile() -> PrompterProfile {
        let p = PrompterProfile(name: L("프로필") + " \(doc.profiles.count + 1)")
        if sent("addProfile", PrompterArgs(profile: p)) { return p }
        doc.profiles.append(p); looks += 1; publish()
        return p
    }
    func removeProfile(_ id: UUID) {
        guard doc.profiles.count > 1, !sent("removeProfile", PrompterArgs(id: id)) else { return }
        doc.profiles.removeAll { $0.id == id }; looks += 1; publish()
    }
    /// A profile the sub Mac added: it keeps the id the sub Mac already chose.
    func adopt(_ made: UUID, as id: UUID, name: String) {
        guard !isMirror, let i = doc.profiles.firstIndex(where: { $0.id == made }) else { return }
        doc.profiles[i].id = id; doc.profiles[i].name = name
        looks += 1; publish()
    }
    func profile(_ id: UUID?) -> PrompterProfile { doc.profiles.first { $0.id == id } ?? doc.profiles[0] }

    /// Opening a production (nil = none in the file): paused at the start of its script.
    func load(_ d: PrompterDoc?) {
        guard !isMirror else { return }
        stash = nil                 // another project: its unapplied text doesn't come back
        doc = d ?? PrompterDoc()
        playback = PrompterPlayback(script: doc.script)
        playback.wpm = doc.wpm
        version += 1; looks += 1
        publish()
    }

    // MARK: Browser control

    /// The operator takes the control back: the browser's session ends, the PIN changes.
    func takeOver() { if !sent("takeOver") { pairing.takeOver(); pin = pairing.pin; remoteControl = false } }
    func setNetwork(_ on: Bool) { _ = sent("network", PrompterArgs(on: on)) }       // mirror only
    func enableServer() { _ = sent("enableServer") }                              // mirror only
    func newViewLink() { _ = sent("newViewLink") }                                // mirror only
    fileprivate func pair(_ tried: String, client: String) -> String? {
        let s = pairing.pair(pin: tried, now: now, client: client)
        if s != nil { remoteControl = true }
        if pin != pairing.pin { pin = pairing.pin }         // paired: the used PIN is replaced
        return s
    }
    fileprivate func pairWaits(_ client: String) -> Bool { pairing.waits(client) }
    fileprivate func allows(_ s: String?) -> Bool { pairing.allows(s) }
}

// MARK: Mac link: what the main Mac says (in this file: the state is private(set))

extension PrompterEngine {
    fileprivate static let hold = 1.0

    func mirrorApply(_ s: PrompterState, at t: Double = CACurrentMediaTime()) {
        guard isMirror else { return }
        last = s
        var profiles = s.doc.profiles.isEmpty ? PrompterProfile.standard : s.doc.profiles
        held = held.filter { t - $0.value < Self.hold }
        for k in profiles.indices where held[profiles[k].id] != nil {
            if let mine = doc.profiles.first(where: { $0.id == profiles[k].id }) { profiles[k] = mine }
        }
        // local counters: the layout and block caches must not be fooled by another Mac's numbers
        if s.doc.script != doc.script { doc.script = s.doc.script; version += 1 }
        if profiles != doc.profiles { doc.profiles = profiles; looks += 1 }
        if s.doc.wpm != doc.wpm { doc.wpm = s.doc.wpm }
        if s.pin != pin { pin = s.pin }
        if s.remoteControl != remoteControl { remoteControl = s.remoteControl }
        if s.net != net { net = s.net }
        follow(t)
    }
    /// The main Mac's clock (only while it plays), taken when it arrived: the delayed ones are ignored.
    func mirrorClock(_ main: Double, at t: Double = CACurrentMediaTime()) {
        guard isMirror, main > 0 else { return }
        offset = offset.map { min($0 + 0.002, t - main) } ?? (t - main)
        follow(t)
    }
    private func follow(_ t: Double) {
        guard let s = last else { return }
        var since = 0.0
        if s.playing {
            since = offset.map { s.since + $0 } ?? t
            // a few ms of network jitter is not worth redrawing the window
            if playback.playing, playback.anchor == s.anchor, abs(playback.since - since) < 0.03 { since = playback.since }
        }
        let p = PrompterPlayback(anchor: s.anchor, since: since, wpm: s.wpm, playing: s.playing, black: s.black)
        if p != playback { playback = p }
        publish()
    }
    fileprivate func reapply() { if let s = last { mirrorApply(s) } }

    func mirrorLink(up: Bool) {
        guard isMirror else { return }
        if up { frozenAt = nil; offset = nil } else if frozenAt == nil { frozenAt = CACurrentMediaTime(); held = [:] }
        objectWillChange.send()
    }

    /// Another main Mac, or none: as new.
    func mirrorReset() {
        guard isMirror else { return }
        owner += 1
        stash = nil; last = nil; offset = nil; frozenAt = nil; held = [:]
        doc = PrompterDoc(); playback = PrompterPlayback(script: doc.script)
        pin = ""; remoteControl = false; net = PrompterNet(); linkError = nil; previewProfile = nil
        version += 1; looks += 1
        publish()
    }

    /// The main Mac took an applied script: shown at once, its state follows.
    func mirrorApplied(_ script: PrompterScript) {
        guard isMirror, script != doc.script else { return }
        doc.script = script; version += 1
        last?.doc.script = script
        publish()
    }

    /// Main side: what the sub Mac's copy is made of.
    func linkState(net: PrompterNet) -> PrompterState {
        PrompterState(doc: doc, anchor: playback.anchor, since: playback.since, wpm: playback.wpm, playing: playback.playing,
                      black: playback.black, pin: pin, remoteControl: remoteControl, net: net)
    }
}

/// Input "Teleprompter": the script drawn natively with one display profile (mirrored glass, straight control
/// view …), so it routes like any source (monitor, display, HDMI/DeckLink, MultiView) without the network.
/// Draws on its own queue at 60 Hz, only when the picture changes.
final class PrompterInput: InputSource {
    private let queue = DispatchQueue(label: "hongmix.prompter", qos: .userInitiated)
    private var tick: DispatchSourceTimer?
    private var pool: CVPixelBufferPool?
    private var layout: PrompterLayout?
    private var layoutKey = ""
    private var lastKey = ""
    private static let size = (w: 1920, h: 1080)
    /// replaceInput makes a new input when the profile changes, so a copy is enough (read on the draw queue)
    private let profileID: UUID?

    override init(config: InputConfig) {
        profileID = config.prompterProfile
        super.init(config: config)
        video.followsProgramRate = true
    }

    override func start() {
        pool = PixelBufferFactory.makePool(width: Self.size.w, height: Self.size.h, minimumCount: 3)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0 / 60, leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.draw() }
        t.resume()
        tick = t
        postStatus(Int32(MC_STATE_RUNNING), L("텔레프롬프터"))
    }

    override func stop() {
        tick?.cancel()
        tick = nil
    }

    private func draw() {
        let s = PrompterEngine.shared.snapshot()
        let profile = s.profiles.first { $0.id == profileID } ?? s.profiles[0]
        let W = CGFloat(Self.size.w), H = CGFloat(Self.size.h)
        let lk = "\(s.version)|\(s.looks)|\(profile.id)"
        if lk != layoutKey { layout = PrompterPainter.layout(s.script, profile, W: W, H: H, names: false); layoutKey = lk }
        let pos = s.playback.pos(s.script, at: CACurrentMediaTime())
        let y = layout.map { $0.y(pos) } ?? 0
        let key = "\(lk)|\(Int((y * 4).rounded()))|\(s.playback.black)"
        if key == lastKey { return }
        lastKey = key
        guard let pool, let pb = PixelBufferFactory.makeBuffer(pool: pool) else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb),
              let ctx = CGContext(data: base, width: Self.size.w, height: Self.size.h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        PrompterPainter.paint(ctx, W: W, H: H, profile: profile, layout: layout, at: pos, black: s.playback.black,
                              labels: (L("왼쪽"), L("오른쪽")))
        video.store(pb)
    }
}

/// Browser views of the teleprompter on the HongMix web server, off unless switched on (Teleprompter window):
///   /prompter/view/<profile>?key=  read-only reading page (its own key; the text is laid out by the browser)
///   /prompter/control              control page; pairs with the 8-digit PIN shown in HongMix
///   /prompter/state?key=|s=&v=     state (script only when the version differs), polled
///   /prompter/pair?pin=  /prompter/cmd?s=&a=   pairing and commands (the paired session only)
/// Views follow a place in the text (block + character), never pixels.
enum PrompterRemote {
    static let enabledKey = "prompterNetwork"
    static let tokenKey = "prompterViewToken"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var token: String {
        if let t = UserDefaults.standard.string(forKey: tokenKey), !t.isEmpty { return t }
        return newToken()
    }
    @discardableResult static func newToken() -> String {
        let t = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        UserDefaults.standard.set(t, forKey: tokenKey)
        return t
    }

    static func isPath(_ p: String) -> Bool { p == "/prompter" || p.hasPrefix("/prompter/") }
    /// Routes guarded only by the PIN or session (no key in the URL): a DNS-rebound page must not reach them.
    static func needsSafeHost(_ p: String) -> Bool { ["/prompter/pair", "/prompter/cmd", "/prompter/edit", "/prompter/state"].contains(p) }

    /// The links are built in SwiftUI bodies (every slider tick): the interface lookup is cached for a few seconds.
    private static var host: (name: String, at: Double) = ("", -10)
    static func link(_ path: String) -> String {
        let now = CACurrentMediaTime()
        if now - host.at > 5 {
            host = (APIAccess.mode == "local" ? "localhost" : (HTTPAPIServer.localIPAddress() ?? "localhost"), now)
        }
        return "http://\(host.name):8088\(path)"
    }
    static func viewLink(_ p: PrompterProfile) -> String { link("/prompter/view/\(p.id.uuidString.lowercased())?key=\(token)") }
    static var controlLink: String { link("/prompter/control") }

    private static let json = "application/json; charset=utf-8", htmlType = "text/html; charset=utf-8", text = "text/plain; charset=utf-8"

    /// `client`: the requester's IP (wrong PINs are counted per device).
    static func route(_ path: String, _ q: [String: String], client: String = "") -> (String, String, String)? {
        guard isPath(path) else { return nil }
        guard Thread.isMainThread else { return DispatchQueue.main.sync { route(path, q, client: client) } }
        guard enabled else { return ("404 Not Found", text, "teleprompter network access is off (HongMix › Teleprompter)") }
        let e = PrompterEngine.shared
        let viewer = TalentAccess.keyMatches(q["key"], token: token)
        let controller = e.allows(q["s"])
        switch path {
        case "/prompter/control", "/prompter/control/":
            return ("200 OK", htmlType, page(control: true, profile: nil))
        case "/prompter/pair":
            guard let s = e.pair(q["pin"] ?? "", client: client) else {
                return e.pairWaits(client) ? ("429 Too Many Requests", text, "too many wrong PINs, wait a minute") : ("403 Forbidden", text, "wrong PIN")
            }
            return ("200 OK", json, "{\"s\":\"\(s)\"}")
        case "/prompter/state":
            guard viewer || controller else { return ("403 Forbidden", text, q["s"] != nil ? "control taken over" : "invalid or expired link") }
            return ("200 OK", json, state(e, since: apiInt(q["v"] ?? "") ?? -1, profile: q["pr"], controller: controller))
        case "/prompter/cmd":
            guard controller else { return ("403 Forbidden", text, "control taken over") }      // a view key never controls
            if let err = perform(e, q) { return ("400 Bad Request", text, err) }
            return ("200 OK", json, state(e, since: apiInt(q["v"] ?? "") ?? -1, profile: q["pr"], controller: true))
        default:
            if path.hasPrefix("/prompter/view/") {
                guard viewer else { return ("403 Forbidden", text, "invalid or expired link") }
                let id = String(path.dropFirst("/prompter/view/".count))
                guard let p = e.doc.profiles.first(where: { $0.id.uuidString.lowercased() == id || $0.name.lowercased() == id }) else {
                    return ("404 Not Found", text, "no such profile")
                }
                return ("200 OK", htmlType, page(control: false, profile: p))
            }
            return ("404 Not Found", text, "not found")
        }
    }

    /// POST /prompter/edit?s=&b=&name=  body = the block's new text (UTF-8, at most 64 KB). Applied like the
    /// operator's Apply: the line being read stays where it is. HTTP queue; the script changes on the main thread.
    /// The option and the session are checked before any body is read; a body not complete in 10 s drops the connection.
    static func edit(_ conn: NWConnection, first: Data, headers: [String: String], query q: [String: String],
                     reply: @escaping (String, String) -> Void) {
        guard let size = Int(headers["content-length"] ?? ""), size >= 0, size <= 65_536 else { return reply("413 Payload Too Large", "at most 64 KB") }
        var body = first
        var over = false        // main thread: answered or timed out
        func done() {
            DispatchQueue.main.async {
                guard !over else { return }
                over = true
                let e = PrompterEngine.shared
                // again: the operator may have taken over while the body came in
                guard enabled else { return reply("404 Not Found", "teleprompter network access is off") }
                guard e.allows(q["s"]) else { return reply("403 Forbidden", "control taken over") }
                guard let id = UUID(uuidString: q["b"] ?? ""), let i = e.script.index(of: id) else { return reply("404 Not Found", "no such block") }
                guard let text = String(data: body.prefix(size), encoding: .utf8) else { return reply("400 Bad Request", "text must be UTF-8") }
                var s = e.script
                s.blocks[i].text = text
                if let n = q["name"]?.trimmingCharacters(in: .whitespaces), !n.isEmpty { s.blocks[i].name = String(n.prefix(80)) }
                e.apply(s)
                reply("200 OK", "ok")
            }
        }
        func more() {
            if body.count >= size { return done() }
            conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { d, _, complete, err in
                if let d, !d.isEmpty { body.append(d); return more() }
                if complete || err != nil { conn.cancel(); return }
                more()
            }
        }
        DispatchQueue.main.async {
            // a stranger (no session) or the option off: answered at once, no body read into memory
            guard enabled else { over = true; return reply("404 Not Found", "teleprompter network access is off") }
            guard PrompterEngine.shared.allows(q["s"]) else { over = true; return reply("403 Forbidden", "control taken over") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { if !over { over = true; conn.cancel() } }
            more()
        }
    }

    private static func perform(_ e: PrompterEngine, _ q: [String: String]) -> String? {
        switch q["a"] ?? "" {
        case "wpm":
            guard let w = apiDouble(q["w"] ?? "") else { return "w = words per minute" }
            e.setWPM((w / 5).rounded() * 5)
        case "toggle": e.toggle()
        case "play": e.play()
        case "pause": e.pause()
        case "faster": e.faster()
        case "slower": e.slower()
        case "line": e.lineBack()
        case "linefwd": e.lineForward()
        case "next": e.nextBlock()
        case "prev": e.previousBlock()
        case "black": e.setBlack(q["on"] == "1")
        case "scroll":
            guard let c = apiDouble(q["c"] ?? "") else { return "c = characters" }
            e.scroll(chars: max(-5000, min(5000, c)))
        case "jump":
            guard let id = UUID(uuidString: q["b"] ?? "") else { return "b = block id" }
            e.jump(to: id)
        default: return "unknown action"
        }
        return nil
    }

    /// The state as JSON: playback (PrompterWire), the script when the browser's version is older, the profile.
    /// The control page gets the profile list and shows the chosen one (else the first) exactly as that output.
    private static func state(_ e: PrompterEngine, since v: Int, profile: String?, controller: Bool) -> String {
        var d: [String: Any] = [:]
        let w = e.playback.wire(e.script, version: e.version, now: e.now)
        d["w"] = ["v": w.v, "b": w.b, "c": w.c, "cps": w.cps, "p": w.p, "k": w.k, "wpm": w.wpm]
        d["remote"] = e.remoteControl
        if v != e.version {
            d["script"] = e.script.blocks.map { ["id": $0.id.uuidString, "name": $0.name, "text": $0.text] }
        }
        let chosen = e.doc.profiles.first { $0.id.uuidString.lowercased() == profile?.lowercased() }
        if controller { d["profiles"] = e.doc.profiles.map { ["id": $0.id.uuidString, "name": $0.name] } }
        if let p = chosen ?? (controller ? e.doc.profiles.first : nil),
           let data = try? JSONEncoder().encode(p), let o = try? JSONSerialization.jsonObject(with: data) {
            d["profile"] = o
        }
        let data = (try? JSONSerialization.data(withJSONObject: d)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func page(control: Bool, profile: PrompterProfile?) -> String {
        let WL = WebRemote.WL
        return WebRemote.fill(html, [
            "lost": WL("연결 끊김"), "pin": WL("HongMix 텔레프롬프터 창에 있는 PIN을 입력하세요"), "pair": WL("제어 연결"),
            "wrong": WL("PIN이 틀렸습니다"), "waitpin": WL("잘못된 PIN이 너무 많습니다. 1분 뒤에 다시 하세요"), "taken": WL("HongMix에서 제어를 가져갔습니다. 다시 연결하려면 새 PIN을 입력하세요."),
            "play": WL("시작"), "pause": WL("일시정지"), "black": WL("블랙"), "line": WL("한 줄 뒤로"),
            "prev": WL("이전 블록"), "next": WL("다음 블록"), "slower": WL("느리게"), "faster": WL("빠르게"),
            "left": WL("왼쪽"), "right": WL("오른쪽"), "apply": WL("적용"), "cancel": WL("취소"),
            "edhint": WL("[ ] 안의 줄은 색이 있는 제목이 됩니다 (예: [Instart Video (2:31)])."),
            "edfail": WL("저장하지 못했습니다. 글은 그대로 있습니다. 다시 눌러 주세요."),
        ]).replacingOccurrences(of: "__MODE__", with: control ? "control" : "view")
          .replacingOccurrences(of: "__PROFILE__", with: profile?.id.uuidString ?? "")
    }

    // One page for both: the view shows only the text (with the profile's look); the control page adds the
    // blocks, the transport and the reading line. Text is laid out by the browser; the synced place
    // (block + character) is put on the reading line, moving on by itself at `cps` between polls.
    private static let html = #"""
<!doctype html><html lang="__LANG__"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="mobile-web-app-capable" content="yes"><title>Teleprompter</title>
<style>
:root{color-scheme:dark}button{touch-action:manipulation}@media(pointer:coarse){input,textarea,select{font-size:16px}}
*{box-sizing:border-box}html,body{margin:0;height:100%;overflow:hidden;background:#000;color:#fff;font-family:-apple-system,system-ui,sans-serif}
#stage{position:fixed;inset:0;overflow:hidden}#rot{position:absolute;inset:0}
#clip{position:absolute;left:0;right:0;overflow:hidden}
#txt{position:absolute;left:0;right:0;margin:auto;will-change:transform;font-weight:700;white-space:pre-wrap;overflow-wrap:break-word}
.blk{display:block}.cue{color:var(--cue,#FFD60A)}.nm{display:block;font-size:.45em;opacity:.5;letter-spacing:.06em;text-transform:uppercase}
#line{position:absolute;left:0;right:0;height:3px;display:none}.mk{position:absolute;width:0;height:0;border:3vh solid transparent;display:none}
#lost{position:fixed;top:8px;right:10px;font-size:13px;color:#ff6b6b;display:none;z-index:9;background:#000a;padding:3px 8px;border-radius:6px}
#blackv{position:absolute;inset:0;background:#000;display:none}
#tp{position:absolute;inset:8px;border:4px solid;display:none;font-size:12vh;font-weight:700}
#tp span{position:absolute;top:50%;transform:translateY(-50%)}
body.control{background:#0c0c0e!important}body.control #stage{right:auto;bottom:auto;outline:1px solid #333}
#side{width:340px!important}@media(max-width:700px){body.control #side{width:auto!important;top:auto!important;left:0!important;right:0!important;height:55vh!important}}#cols{display:flex;gap:8px}#cols>div:first-child{flex:1;min-width:0}
#lever{width:74px;flex:none;background:linear-gradient(#303034,#1b1b1e);border-radius:10px;padding:6px;display:flex;flex-direction:column;align-items:center;gap:4px;border:1px solid #ffffff12;user-select:none;touch-action:none}
#wpmv{width:100%;text-align:center;background:#000;color:#ffa838;font:700 20px ui-monospace,monospace;border-radius:5px;padding:3px 0}
#track{position:relative;flex:1;width:100%;min-height:260px;cursor:ns-resize}
#slot{position:absolute;left:50%;top:22px;bottom:22px;width:10px;margin-left:-5px;background:#000;border-radius:5px}
#lit{position:absolute;left:50%;bottom:22px;width:6px;margin-left:-3px;background:#ff9e33c0;border-radius:3px}
#cap{position:absolute;left:8%;width:84%;height:44px;border-radius:5px;border:1px solid #0009;
 background:linear-gradient(#eee 0,#bdbdbd 42%,#4d4d4d 47%,#333 53%,#9e9e9e 58%,#d6d6d6 100%);box-shadow:0 3px 5px #000a}
.tick{position:absolute;left:0;right:0;height:1px;background:#ffffff40}.tick span{position:absolute;left:2px;top:-6px;font-size:9px;color:#aaa}
#ed{position:fixed;inset:0;background:#000c;display:none;align-items:center;justify-content:center;z-index:11}
#edbox{background:#1d1d21;border-radius:12px;padding:14px;width:min(760px,94vw);display:flex;flex-direction:column;gap:8px}
#edbox input,#edbox textarea{font:16px -apple-system,system-ui,sans-serif;background:#111;color:#fff;border:1px solid #444;border-radius:8px;padding:8px}
#edbox textarea{height:55vh;resize:vertical}#edbox .row button{padding:10px}
.brow{display:flex;gap:4px}.brow .b{flex:1}.brow .e{flex:none;width:40px}
#side{display:none;position:fixed;top:0;right:0;bottom:0;width:280px;background:#151517;padding:10px;overflow:auto;font-size:14px}
body.control #side{display:block}
#side button{font:inherit;border:0;border-radius:8px;padding:10px;background:#2c2c31;color:#fff;cursor:pointer;margin:3px 0}
#side button.on{background:#d12b2b}#side button.go{background:#2f6fe0}.row{display:flex;gap:6px}.row button{flex:1}
.b{display:block;width:100%;text-align:left}.b.cur{outline:2px solid #2f6fe0}
#pairbox{position:fixed;inset:0;background:#151517;display:none;align-items:center;justify-content:center;flex-direction:column;gap:12px;z-index:10;padding:20px;text-align:center}
#pairbox input{font:28px ui-monospace,monospace;width:270px;text-align:center;padding:10px;border-radius:8px;border:1px solid #444;background:#222;color:#fff;letter-spacing:.2em}
#pairbox button{font:inherit;padding:10px 24px;border:0;border-radius:8px;background:#2f6fe0;color:#fff}
#wpm{color:#aaa;text-align:center;margin:6px 0}
</style></head><body>
<div id="stage"><div id="rot"><div id="clip"><div id="txt"></div></div><div id="line"></div><div class="mk" id="mkl"></div><div class="mk" id="mkr"></div>
<div id="tp"><span id="tpl"></span><span id="tpr"></span></div><div id="blackv"></div></div></div>
<div id="lost"></div>
<div id="side"><select id="prof" style="width:100%;font:inherit;padding:7px;border-radius:8px;background:#2c2c31;color:#fff;border:0;margin-bottom:6px"></select><div class="row"><button id="play" class="go"></button><button id="blk"></button></div>
<div id="cols"><div>
<div class="row"><button id="slower"></button><button id="faster"></button></div><div id="wpm"></div>
<div class="row"><button id="prev"></button><button id="next"></button></div><button id="line1" class="b"></button>
<div id="blocks"></div></div>
<div id="lever"><div id="wpmv">140</div><div style="font:700 9px sans-serif;color:#999">WPM</div><div id="track"><div id="slot"></div><div id="lit"></div><div id="cap"></div></div></div>
</div></div>
<div id="ed"><div id="edbox"><input id="edname"><textarea id="edtext"></textarea><div id="edhint" style="font-size:12px;color:#999"></div>
<div class="row"><button id="edno"></button><button id="edok" class="go"></button></div></div></div>
<div id="pairbox"><div id="pinmsg"></div><input id="pin" inputmode="numeric" maxlength="9" autocomplete="off"><button id="pairb"></button></div>
<script>
const T=__T__,$=id=>document.getElementById(id),Q=new URLSearchParams(location.search),MODE='__MODE__',PR='__PROFILE__';
const lang=document.documentElement.lang,t=k=>T[k][__LANGS__.indexOf(lang)]||T[k][1];
const K=Q.get('key')||'';let S=localStorage.getItem('hmPrompterSession')||'';
if(MODE=='control')document.body.classList.add('control');
// control view: straight, names on, a reading line
let P={mirrorH:false,mirrorV:false,x:0,y:0,scale:1,rotation:0,fontSize:.06,lineSpacing:1.3,width:.85,margin:.03,fg:'#FFFFFF',bg:'#000000',readLine:.33,showLine:true,showMarks:true,testPattern:false};
let blocks=[],ver=-1,W=null,recv=0,lost=false,lines=null,lastLook='';
function texts(){$('lost').textContent=t('lost');$('play').textContent=t('play');$('blk').textContent=t('black');$('slower').textContent=t('slower');
 $('faster').textContent=t('faster');$('prev').textContent=t('prev');$('next').textContent=t('next');$('line1').textContent=t('line');
 $('pinmsg').textContent=t('pin');$('edok').textContent=t('apply');$('edno').textContent=t('cancel');$('edhint').textContent=t('edhint');$('pairb').textContent=t('pair');$('tpl').textContent='← '+t('left');$('tpr').textContent=t('right')+' →'}
function buildText(){const x=$('txt');x.innerHTML='';blocks.forEach((b,i)=>{const d=document.createElement('div');d.className='blk';
 if(i>0)d.style.marginTop='0.6em';
 b.len=b.text.length;b.segs=[];b.el=d;let at=0,cur=null;
 // a line that is only "[…]" is a title (own colour), shown as "▶… " with the same length (sync is by character)
 b.text.split('\n').forEach((ln,k,all)=>{const t=ln+(k<all.length-1?'\n':''),cue=/^\s*\[.*\]\s*$/.test(ln);
  if(cue){const sp=document.createElement('span');sp.className='cue';const o=ln.indexOf('['),c=ln.lastIndexOf(']');
   sp.textContent=ln.slice(0,o)+'▶'+ln.slice(o+1,c)+' '+ln.slice(c+1)+t.slice(ln.length);d.appendChild(sp);b.segs.push({node:sp.firstChild,start:at});cur=null}
  else if(t.length){if(!cur){cur=document.createElement('span');cur.appendChild(document.createTextNode(''));d.appendChild(cur);b.segs.push({node:cur.firstChild,start:at})}cur.firstChild.appendData(t)}
  at+=t.length});
 x.appendChild(d)});
 lines=null;const bl=$('blocks');bl.innerHTML='';blocks.forEach(b=>{const r=document.createElement('div');r.className='brow';
 const e=document.createElement('button');e.className='b';e.textContent=b.name;e.onclick=()=>cmd('jump',{b:b.id});b.btn=e;r.appendChild(e);
 const w=document.createElement('button');w.className='e';w.textContent='✎';w.onclick=()=>openEdit(b);r.appendChild(w);bl.appendChild(r)})}
// editing a block from the control page: applied like HongMix's Apply (the line being read stays in place)
let editing=null;function openEdit(b){editing=b.id;$('edhint').textContent=t('edhint');$('edname').value=b.name;$('edtext').value=b.text;$('ed').style.display='flex';$('edtext').focus()}
$('edno').onclick=()=>{$('ed').style.display='none';editing=null};
$('edok').onclick=()=>{if(!editing)return;fetch('/prompter/edit?'+new URLSearchParams({s:S,b:editing,name:$('edname').value}),{method:'POST',body:$('edtext').value,cache:'no-store'})
 .then(r=>{if(r.status==403){needPin(t('taken'));return}if(!r.ok){edFail();return}$('ed').style.display='none';editing=null;ver=-1;poll()}).catch(edFail)};
// not saved: the window stays open with the text
function edFail(){$('edhint').textContent=t('edfail')}
// the speed lever: drag the cap up = faster (moves from where it is), shown at once, sent ~10× a second
const R=[40,400];let lw=null,lstart=null,ly=0,lsent=0,ltimer=null;
function lever(){const tr=$('track'),h=tr.clientHeight-44,w=lw!=null?lw:(W?W.wpm:140),f=(w-R[0])/(R[1]-R[0]),y=(1-f)*h;
 $('cap').style.top=y+'px';$('lit').style.height=Math.max(0,h-y)+'px';$('wpmv').textContent=Math.round(w)}
function ticks(){const tr=$('track');tr.querySelectorAll('.tick').forEach(x=>x.remove());const h=tr.clientHeight-44;
 [60,100,140,200,260,330,400].forEach(m=>{const d=document.createElement('div');d.className='tick';d.style.top=(22+(1-(m-R[0])/(R[1]-R[0]))*h)+'px';d.innerHTML='<span>'+m+'</span>';tr.appendChild(d)})}
function sendW(){ltimer=null;if(lw!=null){cmd('wpm',{w:lw});lsent=performance.now()}}
$('track').addEventListener('pointerdown',e=>{$('track').setPointerCapture(e.pointerId);lstart=W?W.wpm:140;ly=e.clientY;lw=lstart;lever()});
$('track').addEventListener('pointermove',e=>{if(lstart==null)return;const h=$('track').clientHeight-44;
 lw=Math.round(Math.min(R[1],Math.max(R[0],lstart-(e.clientY-ly)/h*(R[1]-R[0])))/5)*5;lever();if(!ltimer)ltimer=setTimeout(sendW,100)});
const lend=()=>{if(lstart==null)return;lstart=null;sendW();setTimeout(()=>{lw=null;lever()},400)};
$('track').addEventListener('pointerup',lend);$('track').addEventListener('pointercancel',lend);
$('track').addEventListener('dblclick',()=>cmd('wpm',{w:140}));
function look(){fit();const st=$('stage'),H=st.clientHeight,Wd=st.clientWidth;document.body.style.background=MODE=='control'?'#0c0c0e':'#000';st.style.background=P.bg;
 const x=$('txt');x.style.color=P.fg;x.style.setProperty('--cue',P.cueColor||'#FFD60A');x.style.fontSize=(P.fontSize*H)+'px';x.style.lineHeight=P.lineSpacing;x.style.width=(P.width*100)+'%';
 const m=P.margin*H;$('clip').style.top=m+'px';$('clip').style.bottom=m+'px';
 $('rot').style.transform=`translate(${P.x*100}%,${P.y*100}%) rotate(${P.rotation}deg) scale(${P.scale*(P.mirrorH?-1:1)},${P.scale*(P.mirrorV?-1:1)})`;
 const ry=P.readLine*H;$('line').style.top=(ry-1.5)+'px';$('line').style.background=P.fg;$('line').style.opacity=.3;$('line').style.display=P.showLine?'block':'none';
 const my=ry+P.fontSize*H*.5;[['mkl','left','borderLeftColor'],['mkr','right','borderRightColor']].forEach(([id,side,bc])=>{const k=$(id);k.style.display=P.showMarks?'block':'none';
  k.style.top=`calc(${my}px - 3vh)`;k.style[side]='0';k.style.borderLeftColor=k.style.borderRightColor='transparent';k.style[bc]=P.fg;k.style.opacity=.55});
 $('tp').style.display=P.testPattern?'block':'none';$('tp').style.color=P.fg;$('tp').style.borderColor=P.fg;$('tpl').style.left='5%';$('tpr').style.right='5%';
 $('clip').style.display=P.testPattern?'none':'block';lines=null}
// per block: the starts of its lines (found once per layout, binary search on the text's rectangles)
function topOf(node,i){const r=document.createRange();r.setStart(node,i);r.setEnd(node,Math.min(i+1,node.length));const q=r.getClientRects();return q.length?q[0].top:null}
function measure(){const rot=$('rot'),tf=rot.style.transform;rot.style.transform='';const base=$('txt').getBoundingClientRect().top;blocks.forEach(b=>{const starts=[],ys=[];
 b.segs.forEach(g=>{const n=g.node,L=n.length;let s=0;
  while(s<L){const y=topOf(n,s);if(y==null)break;const prev=ys.length?ys[ys.length-1]:null;
   if(prev==null||Math.abs(y-base-prev)>1){ys.push(y-base);starts.push(g.start+s)}
   let lo=s,hi=L-1;while(lo<hi){const m=(lo+hi+1)>>1;if(topOf(n,m)<=y+1)lo=m;else hi=m-1}s=lo+1}});
 if(!starts.length){const r=b.el.getBoundingClientRect();starts.push(0);ys.push(r.top-base)}
 b.starts=starts;b.ys=ys;b.lh=parseFloat(getComputedStyle($('txt')).fontSize)*P.lineSpacing});rot.style.transform=tf;lines=1}
function yOf(bid,c){const b=blocks.find(x=>x.id==bid)||blocks[0];if(!b)return 0;if(!lines)measure();
 let k=0;while(k+1<b.starts.length&&b.starts[k+1]<=c)k++;const s=b.starts[k],e=k+1<b.starts.length?b.starts[k+1]:b.len;
 return b.ys[k]+(e>s?Math.min(1,(c-s)/(e-s)):0)*b.lh}
// the place now: the last state, moved on while playing (frozen when the connection is lost)
function place(){if(!W)return null;let c=W.c,bi=blocks.findIndex(b=>b.id==W.b);if(bi<0)return null;
 if(W.p&&!lost)c+=W.cps*(performance.now()-recv)/1000;
 while(bi<blocks.length-1&&c>=blocks[bi].len){c-=blocks[bi].len;bi++}c=Math.min(c,blocks[bi].len)
 return[blocks[bi].id,c]}
let shown=null;function frame(){const p=place();if(p){const H=$('stage').clientHeight,target=P.readLine*H-P.margin*H-yOf(p[0],p[1]);
 shown=(shown==null||Math.abs(target-shown)>H*.5)?target:shown+(target-shown)*.35;$('txt').style.transform=`translateY(${shown}px)`}
 requestAnimationFrame(frame)}
function apply(d){if(d.script){blocks=d.script;buildText();ver=d.w.v}
 if(d.profiles){const sel=$('prof'),k=d.profiles.map(p=>p.id+p.name).join();if(sel.dataset.k!=k){sel.dataset.k=k;sel.innerHTML='';d.profiles.forEach(p=>{const o=document.createElement('option');o.value=p.id;o.textContent=p.name;sel.appendChild(o)})}
  if(d.profile)sel.value=d.profile.id}
 if(d.profile){if(MODE=='control'){d.profile.mirrorH=false;d.profile.mirrorV=false;d.profile.testPattern=false}   // the operator reads along: straight
  const k=JSON.stringify(d.profile);if(k!=lastLook){lastLook=k;P=d.profile;look()}}
 W=d.w;recv=performance.now();lost=false;$('lost').style.display='none';
 $('blackv').style.display=(W.k&&MODE!='control')?'block':'none';$('txt').style.opacity=(W.k&&MODE=='control')?.35:1;
 $('play').textContent=W.p?t('pause'):t('play');$('play').className=W.p?'on':'go';$('blk').className=W.k?'on':'';$('wpm').textContent=Math.round(W.wpm)+' wpm';lever();
 blocks.forEach(b=>b.btn&&b.btn.classList.toggle('cur',b.id==W.b))}
let PRC=localStorage.getItem('hmPrompterProfile')||'';
function q(extra){const p=new URLSearchParams(Object.assign({v:ver},extra));if(MODE=='control'){p.set('s',S);if(PRC)p.set('pr',PRC)}else{p.set('key',K);p.set('pr',PR)}return p}
// control page: the picture as a 16:9 box next to the side panel (same proportions as the output: WYSIWYG)
// the picture as a box of the profile's proportions (default 16:9, letterboxed), so a browser shows exactly the
// lines the screens show; aspect 0 = fill the window. The control page puts it next to its side panel.
function fit(){const st=$('stage'),c=MODE=='control',narrow=c&&innerWidth<700,pad=c?5:0,aw=innerWidth-(c&&!narrow?350:0)-2*pad,ah=(narrow?innerHeight*.45:innerHeight)-2*pad,a=P.aspect;
 if(!a&&!c){st.style.left=st.style.top=st.style.right=st.style.bottom='0';st.style.width=st.style.height='';return}
 const ar=a||16/9;let w=aw,h=w/ar;if(h>ah){h=ah;w=h*ar}
 st.style.right=st.style.bottom='auto';st.style.left=(pad+(aw-w)/2)+'px';st.style.top=(pad+(ah-h)/2)+'px';st.style.width=w+'px';st.style.height=h+'px'}
$('prof').onchange=e=>{PRC=e.target.value;localStorage.setItem('hmPrompterProfile',PRC);lastLook='';poll()};
function needPin(msg){if($('pairbox').style.display=='flex')return;$('pairbox').style.display='flex';if(msg)$('pinmsg').textContent=msg;$('pin').focus()}
function cmd(a,extra){if(MODE!='control')return;fetch('/prompter/cmd?'+q(Object.assign({a:a},extra||{})),{cache:'no-store'}).then(r=>{if(r.status==403){needPin(t('taken'));return null}return r.ok?r.json():null}).then(d=>{if(d)apply(d)}).catch(()=>{})}
let busy=false;function poll(){if(busy)return;busy=true;const c=new AbortController(),tm=setTimeout(()=>c.abort(),2000);
 fetch('/prompter/state?'+q({}),{cache:'no-store',signal:c.signal}).then(r=>{if(r.status==403&&MODE=='control'){needPin(S?t('taken'):'');throw 1}if(!r.ok)throw 0;return r.json()}).then(apply)
 .catch(e=>{if(e!==1){if(W&&W.p&&!lost){W.c+=W.cps*(performance.now()-recv)/1000}lost=true;$('lost').style.display='block'}}).finally(()=>{clearTimeout(tm);busy=false})}
$('pairb').onclick=()=>fetch('/prompter/pair?pin='+encodeURIComponent($('pin').value),{cache:'no-store'}).then(r=>r.ok?r.json():r.status).then(d=>{
 if(typeof d=='number'){$('pinmsg').textContent=t(d==429?'waitpin':'wrong');return}S=d.s;localStorage.setItem('hmPrompterSession',S);$('pairbox').style.display='none';$('pin').value='';ver=-1;poll()});
$('pin').onkeydown=e=>{if(e.key=='Enter')$('pairb').click()};
$('play').onclick=()=>cmd(W&&W.p?'pause':'play');$('blk').onclick=()=>cmd('black',{on:W&&W.k?0:1});$('slower').onclick=()=>cmd('slower');$('faster').onclick=()=>cmd('faster');
$('prev').onclick=()=>cmd('prev');$('next').onclick=()=>cmd('next');$('line1').onclick=()=>cmd('line');
// manual scrolling (control page): wheel / touch drag, in characters at the current line's density
function cpl(){const p=place();if(!p||!lines)return 40;const b=blocks.find(x=>x.id==p[0]);return b&&b.starts.length>1?b.len/b.starts.length:40}
let acc=0,accT=null;function scrollBy(px){if(MODE!='control')return;const lh=parseFloat(getComputedStyle($('txt')).fontSize)*P.lineSpacing;acc+=px/lh*cpl();
 if(!accT)accT=setTimeout(()=>{const c=Math.round(acc);acc=0;accT=null;if(c)cmd('scroll',{c:c})},80)}
$('stage').addEventListener('wheel',e=>{e.preventDefault();scrollBy(e.deltaY)},{passive:false});
let ty=null;$('stage').addEventListener('touchstart',e=>{ty=e.touches[0].clientY});$('stage').addEventListener('touchmove',e=>{e.preventDefault();const y=e.touches[0].clientY;scrollBy(ty-y);ty=y},{passive:false});
document.addEventListener('keydown',e=>{if(MODE!='control'||['INPUT','TEXTAREA','SELECT'].includes(e.target.tagName))return;const k={' ':'toggle','ArrowLeft':'slower','ArrowRight':'faster','ArrowUp':'line','ArrowDown':'linefwd','PageUp':'prev','PageDown':'next','b':'black'}[e.key];
 if(!k)return;e.preventDefault();if(k=='toggle')cmd(W&&W.p?'pause':'play');else if(k=='black')cmd('black',{on:W&&W.k?0:1});else cmd(k)});
window.addEventListener('resize',()=>{if(MODE=='control'){ticks();lever()}look()});
document.addEventListener('dblclick',()=>{if(MODE=='view'&&document.documentElement.requestFullscreen)document.documentElement.requestFullscreen().catch(()=>{})});
texts();look();if(MODE=='control'){ticks();lever()}if(MODE=='control'&&!S)needPin('');poll();setInterval(poll,250);requestAnimationFrame(frame);
</script><!--__WAKE__--></body></html>
"""#
}

extension PrompterEngine {
    /// Prompter… API functions (scripts, shortcuts, MIDI, Companion): the same controls as the browser remote.
    func api(_ fn: String, _ value: String) -> String? {
        switch fn {
        case "prompterplay": play()
        case "prompterpause": pause()
        case "prompterplaypause": toggle()
        case "prompterfaster": faster()
        case "prompterslower": slower()
        case "prompternext": nextBlock()
        case "prompterprevious": previousBlock()
        case "prompterlineback": lineBack()
        case "prompterlineforward": lineForward()
        case "prompterspeed":     // Value = words per minute
            guard let w = apiDouble(value), w > 0 else { return "Value=words per minute" }
            setWPM((min(w, 1000) / 5).rounded() * 5)
        case "prompterblack":     // Value = on | off (empty = toggle)
            switch value.lowercased() {
            case "on", "true", "1": setBlack(true)
            case "off", "false", "0": setBlack(false)
            case "": setBlack(!playback.black)
            default: return "Value=on|off"
            }
        default: return "Unknown prompter function"
        }
        return nil
    }
}
