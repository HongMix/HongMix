import Foundation

/// Guest Call: guests call in through VDO.Ninja (window "Video Call", inputs of kind Video Call).
/// HongMix keeps the room's director page open in a hidden embedded browser (not an input: no tile, not
/// saved, not mixed) and drives it with VDO.Ninja's own `processMessage()`; once a second it reads the guest
/// list from the page. Each Video Call input is a browser input that shows one guest's clean view link.
/// The logic (links, guest list, commands) is GuestCallLogic.swift. Main thread.
final class GuestCallEngine: ObservableObject {
    /// Settings › Remote Guests (VDO.Ninja): off by default — no button, no Add Input entry, API refused.
    static let enabledKey = "remoteGuestsEnabled"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static let shared = GuestCallEngine()

    /// The project's room (saved with the project); nil until a call is set up.
    @Published private(set) var room: GuestRoom?
    @Published private(set) var call = GuestCall()
    /// The director page is open (call started).
    @Published private(set) var active = false
    /// The director page answers (VDO.Ninja loaded and joined).
    @Published private(set) var connected = false

    /// The switcher's inputs (set by SwitcherEngine): the Video Call inputs are found among them.
    var inputs: () -> [InputSource] = { [] }

    /// What a Video Call input shows with no guest on it.
    static let blankPage = "data:text/html,<html><body style='margin:0;background:black'></body></html>"

    private var director: BrowserInput?
    private var returnPage: BrowserInput?
    /// The return feed's state: "" (off), "connecting", "live" or an error message.
    @Published private(set) var returnState = ""
    /// The switcher (audio mixer for the return sound); set by SwitcherEngine.
    weak var engine: SwitcherEngine? { didSet { GuestReturnServer.shared.engine = engine } }
    private var timer: Timer?
    private var pollSent: Date?     // a poll whose answer hasn't come (lost when the page wasn't ready yet)

    private init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        onAirTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.updateOnAir() }
    }
    private var onAirTimer: Timer?

    /// The guests in the broadcast right now: their input is on air (Program, an overlay …) or their sound is
    /// open (LIVE). Shown to the guests as a bar on the return picture.
    private func updateOnAir() {
        var names: [String] = []
        if active, let e = engine {
            for i in inputs() where i.config.kind == .videoCall {
                guard let sid = call.streamID(onSlot: i.config.guestSlot), let g = call.guest(sid) else { continue }
                if e.tally(of: i) == 1 || g.live { names.append(g.label) }
            }
        }
        if GuestReturnServer.shared.onAir != names { GuestReturnServer.shared.onAir = names }
    }

    // MARK: Room and call

    /// Opening a project: its room (the call itself stays off until started).
    func load(_ r: GuestRoom?) {
        stop()
        room = r
        call = GuestCall()
        syncInputs()
    }

    /// Room, server and name only change while no call runs: changing them restarts the room and would drop
    /// every guest in the middle of a show. Returns the reason when refused.
    static let busy = "Stop the call first: changing the room, server or name drops every guest"

    @discardableResult func newRoom() -> String? {
        guard !active else { return Self.busy }
        room = GuestRoom.make()
        return nil
    }

    @discardableResult func setServer(_ s: String) -> String? {
        guard var r = room, r.server != s else { return nil }
        guard !active else { return Self.busy }
        r.server = s
        room = r
        return nil
    }

    /// Open the director page: guests can now be admitted.
    func start() {
        if room == nil { room = GuestRoom.make() }
        guard let r = room, director == nil else { return }
        var c = InputConfig(kind: .browser, name: "Video Call director")
        c.browserURL = r.directorURL.absoluteString
        c.browserWidth = 1280
        c.browserHeight = 720
        let d = BrowserInput(config: c)
        d.headless = true
        d.start()
        director = d
        // (its paint rate stays: at 1 fps VDO.Ninja itself stalls — it was tried; headless already skips the copies)
        active = true
        startReturn()
    }

    /// Close the director page and take every guest off the inputs.
    func stop() {
        stopReturn()
        director?.stop()
        director = nil
        active = false
        connected = false
        call = GuestCall()
        syncInputs()
    }

    // MARK: Name and return feed (what the guests see and hear)

    @discardableResult func setName(_ n: String) -> String? {
        let t = n.trimmingCharacters(in: .whitespaces)
        guard var r = room, !t.isEmpty, r.name != t else { return nil }
        guard !active else { return Self.busy }
        r.name = t
        room = r
        return nil
    }

    func setReturn(video: String? = nil, audio: String? = nil, hd: Bool? = nil) {
        guard var r = room else { return }
        let old = r
        if let v = video { r.returnVideo = v }
        if let a = audio { r.returnAudio = a }
        if let h = hd { r.returnHD = h }
        room = r
        applyReturnVideo()
        applyReturnAudio()
        // canvas size, and having a sound track at all, are fixed when the page publishes: republish
        if active && (old.returnHD != r.returnHD || (old.returnAudio == "off") != (r.returnAudio == "off")) {
            stopReturn(); startReturn()
        }
    }

    /// Mixer mode for the return sound: -1 off, a bus index, or busCount = mix-minus.
    private var returnAudioMode: Int {
        guard let a = room?.returnAudio, active else { return -1 }
        if a == "minus" { return AudioMixer.busCount }
        if a.hasPrefix("bus:"), let b = Int(a.dropFirst(4)), (0..<AudioMixer.busCount).contains(b) { return b }
        return -1
    }

    /// Where the return picture comes from (main thread resolves the input once; frames are read off-main).
    private func applyReturnVideo() {
        guard let e = engine, let v = room?.returnVideo else { return }
        if v == "preview" {
            GuestReturnServer.shared.frameSource = { [weak e] in e?.previewSlot.latest() ?? e?.programSlot.latest() }
        } else if v.hasPrefix("input:"), let id = UUID(uuidString: String(v.dropFirst(6))), let i = e.input(withID: id) {
            GuestReturnServer.shared.frameSource = { [weak i] in i?.currentFrame() }
        } else {
            GuestReturnServer.shared.frameSource = { [weak e] in e?.programSlot.latest() }
        }
    }

    private func applyReturnAudio() { engine?.audioMixer.setReturnAudio(returnAudioMode) }

    private func startReturn() {
        guard let r = room, returnPage == nil, let port = GuestReturnServer.shared.start() else { return }
        applyReturnVideo()
        GuestReturnServer.shared.hd = r.returnHD
        applyReturnAudio()
        var q = URLComponents(string: "http://127.0.0.1:\(port)/\(GuestReturnServer.shared.token)/return.html")!
        q.queryItems = [URLQueryItem(name: "room", value: r.room), URLQueryItem(name: "password", value: r.password),
                        URLQueryItem(name: "sid", value: r.returnStreamID), URLQueryItem(name: "label", value: r.name),
                        URLQueryItem(name: "w", value: r.returnHD ? "1920" : "1280"),
                        URLQueryItem(name: "h", value: r.returnHD ? "1080" : "720"),
                        URLQueryItem(name: "audio", value: r.returnAudio == "off" ? "0" : "1")]
        var c = InputConfig(kind: .browser, name: "Video Call return")
        c.browserURL = q.url!.absoluteString
        c.browserWidth = 640
        c.browserHeight = 360
        let p = BrowserInput(config: c)
        p.headless = true          // its picture goes out through WebRTC, not into HongMix
        p.start()
        returnPage = p
        returnState = "connecting"
    }

    private func stopReturn() {
        returnPage?.stop()
        returnPage = nil
        returnState = ""
        engine?.audioMixer.setReturnAudio(-1)
        GuestReturnServer.shared.stop()
    }

    // MARK: Actions (window, API)

    func admit(_ sid: String) { send(.admit(sid)) }
    func mute(_ sid: String, _ on: Bool) { send(.mute(sid, on)) }
    func hangUp(_ sid: String) {
        call.unassign(sid)
        syncInputs()
        send(.hangUp(sid))
    }
    func chat(_ text: String, to sid: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        send(.chat(t, to: sid))
        call.sent(t, to: sid)
    }
    /// A message that stays on the guest's screen (to everyone: one per guest).
    func pinned(_ text: String, to sid: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        for g in call.guests where sid == nil || g.streamID == sid { send(.pinned(t, to: g.streamID)) }
        call.sent("📌 " + t, to: sid)
    }
    func setReady(_ sid: String, _ on: Bool) { call.setReady(sid, on) }
    /// LIVE: the guest's sound stays open whatever the picture shows; the guest sees it on screen.
    func setLive(_ sid: String, _ on: Bool) {
        call.setLive(sid, on)
        syncInputs()
        send(.pinned(on ? "🔴 LIVE" : "Off air", to: sid))
    }

    /// Put a guest on Video Call input `slot` (0 = off the inputs).
    func assign(_ sid: String, slot: Int) {
        if slot <= 0 { call.unassign(sid) } else { call.assign(sid, slot: slot) }
        syncInputs()
        if call.needsAdmit.contains(sid) { admit(sid) }   // put on an input straight from the queue
    }

    /// Slot numbers of the Video Call inputs in the project.
    var slots: [Int] { Array(Set(inputs().filter { $0.config.kind == .videoCall }.map(\.config.guestSlot))).sorted() }

    /// The guest on a Video Call input (tile lamp, API).
    func guest(onInput i: InputSource) -> CallGuest? {
        guard i.config.kind == .videoCall, let sid = call.streamID(onSlot: i.config.guestSlot) else { return nil }
        return call.guest(sid)
    }

    private func send(_ c: GuestCommand) {
        let js = c.js
        if !js.isEmpty { director?.runJS(js) }
    }

    // MARK: API (GuestCall… functions)

    /// A guest by stream ID, name (case-insensitive) or position in the list (1-based).
    func find(_ key: String) -> CallGuest? {
        let k = key.trimmingCharacters(in: .whitespaces)
        if let g = call.guest(k) { return g }
        if let g = call.guests.first(where: { $0.label.caseInsensitiveCompare(k) == .orderedSame }) { return g }
        if let n = Int(k), call.guests.indices.contains(n - 1) { return call.guests[n - 1] }
        return nil
    }

    func api(_ fn: String, _ value: String) -> String? {
        guard Thread.isMainThread else { return DispatchQueue.main.sync { api(fn, value) } }
        // "guest,rest" values
        let parts = value.split(separator: ",", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
        let rest = parts.count > 1 ? parts[1] : ""
        func guestArg() -> CallGuest? { parts.first.flatMap(find) }
        guard GuestCallEngine.enabled || fn == "guestcallstop" else { return "Remote Guests is off (Settings)" }
        switch fn {
        case "guestcallstart": start()
        case "guestcallstop": stop()
        case "guestcalladmit":                 // Value = guest
            guard let g = guestArg() else { return "Guest not found: \(value)" }
            admit(g.streamID)
        case "guestcallassign":                // Value = guest,slot (0 = off the inputs)
            guard let g = guestArg(), let s = Int(rest) else { return "Value=guest,slot" }
            assign(g.streamID, slot: s)
        case "guestcalllive", "guestcalloffair":       // Value = guest
            guard let g = guestArg() else { return "Guest not found: \(value)" }
            setLive(g.streamID, fn == "guestcalllive")
        case "guestcallready", "guestcallnotready":    // Value = guest
            guard let g = guestArg() else { return "Guest not found: \(value)" }
            setReady(g.streamID, fn == "guestcallready")
        case "guestcallmute", "guestcallunmute":       // Value = guest
            guard let g = guestArg() else { return "Guest not found: \(value)" }
            mute(g.streamID, fn == "guestcallmute")
        case "guestcallhangup":                // Value = guest
            guard let g = guestArg() else { return "Guest not found: \(value)" }
            hangUp(g.streamID)
        case "guestcallchat", "guestcallpin":  // Value = text (everyone) or guest,text
            if let g = guestArg(), !rest.isEmpty {
                fn == "guestcallpin" ? pinned(rest, to: g.streamID) : chat(rest, to: g.streamID)
            } else {
                fn == "guestcallpin" ? pinned(value, to: nil) : chat(value, to: nil)
            }
        case "guestcallname": return setName(value)                // Value = name in VDO.Ninja (refused during a call)
        case "guestcallreturnvideo":                               // Value = program | preview | input
            let v = value.trimmingCharacters(in: .whitespaces).lowercased()
            if v == "program" || v == "preview" { setReturn(video: v); return nil }
            guard let e = engine, let i = APIProcessor.resolveInput(value, e) else { return "Value=program|preview|input" }
            setReturn(video: "input:" + i.id.uuidString)
        case "guestcallreturnaudio":                               // Value = minus | off | master | A…G
            let v = value.trimmingCharacters(in: .whitespaces).lowercased()
            let letters = Array("abcdefg")
            if v == "minus" || v == "off" { setReturn(audio: v) }
            else if v == "master" { setReturn(audio: "bus:0") }
            else if v.count == 1, let k = letters.firstIndex(of: Character(v)) { setReturn(audio: "bus:\(k + 1)") }
            else { return "Value=minus|off|master|A…G" }
        default: return "Unknown function"
        }
        return nil
    }

    // MARK: Director page

    /// Installs the chat hook once, then returns the guests (slimmed) and the chats since the last poll.
    private static let pollJS = """
    (function(){
      if (typeof getDetailedState !== 'function') return '';
      if (!window.__hmChat) {
        window.__hmChat = [];
        var orig = window.pokeAPI;
        window.pokeAPI = function(a, d, s) {
          if (a === 'chat' && d) window.__hmChat.push(d);
          if (orig) { try { return orig.apply(this, arguments); } catch (e) {} }
        };
      }
      var out = {}, all = {};
      try { all = getDetailedState() || {}; } catch (e) {}
      for (var k in all) {
        var x = all[k] || {}, o = x.others || {};
        out[k] = {streamID: x.streamID, label: x.label, director: !!x.director, muted: !!x.muted || String(o['mute-guest']) === '1',   // own mute or muted by a director
                  
                  others: {'remove-queue': o['remove-queue'] === true, 'hand-raised': o['hand-raised'] === true}};
      }
      var c = window.__hmChat; window.__hmChat = [];
      return JSON.stringify({d: out, c: c});
    })()
    """

    private func tick() {
        if let p = returnPage {
            let t = p.pageTitle
            let st = t == "hm:live" ? "live" : t.hasPrefix("hm:error") ? String(t.dropFirst(9)) : "connecting"
            if st != returnState { returnState = st }
        }
        guard let d = director else { return }
        if let t = pollSent, Date().timeIntervalSince(t) < 3 { return }
        pollSent = Date()
        d.evalJS(Self.pollJS) { [weak self] text in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pollSent = nil
                guard self.director === d else { return }
                self.read(text)
            }
        }
    }

    private func read(_ text: String) {
        guard let data = text.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            if connected { connected = false }
            return
        }
        if !connected { connected = true }
        var next = call
        if let list = o["d"], let ld = try? JSONSerialization.data(withJSONObject: list) {
            next.update(details: ld, ignoring: room.map { [$0.returnStreamID] } ?? [])
        }
        for c in o["c"] as? [Any] ?? [] {
            if let cd = try? JSONSerialization.data(withJSONObject: c) { next.received(chat: cd) }
        }
        if next.guests != call.guests || next.messages != call.messages { call = next }
        syncInputs()
        // let in, but VDO.Ninja still queues them (admit sent before the director page listed the guest): retry
        let now = Date()
        for sid in call.needsAdmit where now.timeIntervalSince(lastAdmit[sid] ?? .distantPast) > 3 {
            lastAdmit[sid] = now
            admit(sid)
        }
    }
    private var lastAdmit: [String: Date] = [:]

    /// MultiView label extra per Video Call input ("Anna · LIVE"); read on the render thread.
    private static var tileLabels: [UUID: (name: String, live: Bool)] = [:]
    private static let tileLock = NSLock()
    static func tileLabel(_ input: UUID) -> (name: String, live: Bool)? { tileLock.lock(); defer { tileLock.unlock() }; return tileLabels[input] }

    /// Each Video Call input shows the guest on its slot, or black.
    private func syncInputs() {
        var labels: [UUID: (name: String, live: Bool)] = [:]
        defer { Self.tileLock.lock(); Self.tileLabels = labels; Self.tileLock.unlock() }
        for i in inputs() where i.config.kind == .videoCall {
            guard let b = i as? BrowserInput else { continue }
            var page = Self.blankPage
            if active, let r = room, let sid = call.streamID(onSlot: i.config.guestSlot) {
                page = r.viewURL(streamID: sid).absoluteString
            }
            // LIVE guest: sound open whatever the picture shows; otherwise sound follows the picture
            let live = active && call.liveSlots.contains(i.config.guestSlot)
            if active, let sid = call.streamID(onSlot: i.config.guestSlot), let g = call.guest(sid) {
                labels[i.id] = (g.label, live)
            }
            if b.audioFollowsVideo == live { b.audioFollowsVideo = !live }
            // running: navigate; not started yet: it opens config.browserURL
            if b.config.browserURL != page {
                b.navigate(page)
                b.config.browserURL = page
            }
        }
    }
}

