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
    private var returnPage: ReturnPageHost?
    /// 3.0.2 (#144, otiumvisuals): the return page in WebKit (H.264 in hardware) instead of the embedded Chromium.
    /// Option, off by default (Chromium as before); per Mac.
    static let returnWebKitKey = "guestReturnWebKit"
    static var returnWebKit: Bool { UserDefaults.standard.bool(forKey: returnWebKitKey) }
    /// This call: WebKit's page process kept dying, so the return feed went back to Chromium.
    private var webKitGaveUp = false
    /// Shown under the return feed status when WebKit gave up ("" = nothing to say).
    @Published private(set) var returnNote = ""
    /// Which page sends the return feed now: "webkit", "cef" or "" (off). QC hook TestGuestReturn.
    var returnPath: String { returnPage is ReturnWebPage ? "webkit" : returnPage == nil ? "" : "cef" }
    /// The return feed's state: "" (off), "connecting", "live" or an error message.
    @Published private(set) var returnState = ""
    /// The switcher (audio mixer for the return sound); set by SwitcherEngine.
    weak var engine: SwitcherEngine? { didSet { GuestReturnServer.shared.engine = engine } }
    private var timer: Timer?
    private var pollSent: Date?     // a poll whose answer hasn't come (lost when the page wasn't ready yet)
    /// Since when the director page hasn't answered (unreachable server, network down): reloaded now and then.
    private var silentSince: Date?
    /// Since when the return feed reports an error (SDK not loaded, room not joined): restarted now and then.
    private var returnErrorSince: Date?
    /// Bumped by every start / stop of the return feed: an answer from the server for an older one is dropped.
    private var returnGeneration = 0

    /// Nothing runs until a call starts: the timers only exist during a call (option off = never).
    private init() {
        GuestReturnServer.shared.onFailure = { [weak self] in
            guard let self, self.active else { return }
            AppLog.info("Remote Guests: return feed restarted (local server failed)")
            self.stopReturn(); self.startReturn()
        }
    }
    private var onAirTimer: Timer?

    private func startTimers() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        onAirTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.updateOnAir() }
    }

    private func stopTimers() {
        timer?.invalidate(); timer = nil
        onAirTimer?.invalidate(); onAirTimer = nil
        pollSent = nil
        silentSince = nil
        returnErrorSince = nil
        if !GuestReturnServer.shared.onAir.isEmpty { GuestReturnServer.shared.onAir = [] }
    }

    /// The guests in the broadcast right now: their input is on air (Program, an overlay …) or their sound is
    /// open (LIVE). Shown to the guests as a bar on the return picture.
    private func updateOnAir() {
        var names: [String] = []
        var ids: Set<String> = []
        if active, let e = engine {
            for i in inputs() where i.config.kind == .videoCall {
                guard let sid = call.streamID(onSlot: i.config.guestSlot), let g = call.guest(sid) else { continue }
                if e.tally(of: i) == 1 || g.live { names.append(g.label); ids.insert(sid) }
            }
        }
        if GuestReturnServer.shared.onAir != names { GuestReturnServer.shared.onAir = names }
        if ids != onAirIDs { onAirIDs = ids; syncGroups() }      // cut to / away from a guest: regroup at once
    }
    /// Guests in the broadcast (their input on Program, or LIVE).
    private var onAirIDs: Set<String> = []

    /// With the option "groups" only: each admitted guest in its group (stage / green room). The action toggles,
    /// so `GroupSync` waits for the director page to confirm each toggle (one retry). Option off: nothing is sent.
    private func syncGroups() {
        guard active, let r = room, r.useGroups, !groupsOff else { return }
        if call.groupsUnreported {
            // VDO.Ninja no longer reports getDetailedState().group: toggling blind would flip guests in and out
            groupsOff = true
            AppLog.info("Remote Guests: the director page reports no guest groups; groups off for this call")
            groupNote = L("VDO.Ninja가 게스트 그룹을 알려 주지 않아 이번 통화에서는 그룹을 쓰지 않습니다")
            return
        }
        let s = groupSync.step(call, onAir: onAirIDs, standbyHearsStage: r.standbyHearsStage, now: Date())
        for t in s.send { send(.group(t.streamID, t.group)) }
        for sid in s.gaveUp {
            let name = call.guest(sid)?.label ?? sid
            AppLog.info("Remote Guests: group change for \(name) not confirmed by VDO.Ninja; left as it is")
            groupNote = L("VDO.Ninja에서 그룹 변경이 확인되지 않아 그대로 둡니다:") + " " + name
        }
    }
    private var groupSync = GroupSync()
    /// The director page doesn't report groups: no group toggles for the rest of this call.
    private var groupsOff = false
    /// Why grouping isn't working right now ("" = fine); shown in the window.
    @Published private(set) var groupNote = ""

    /// Groups on or off; only while no call runs (links already sent out and the return feed depend on it).
    @discardableResult func setUseGroups(_ on: Bool) -> String? {
        guard var r = room, r.useGroups != on else { return nil }
        guard !active else { return Self.busy }
        r.useGroups = on
        room = r
        return nil
    }

    func setStandbyHearsStage(_ on: Bool) {
        guard var r = room, r.standbyHearsStage != on else { return }
        r.standbyHearsStage = on
        room = r
        syncGroups()
    }

    // MARK: Room and call

    /// Opening a project: its room (the call itself stays off until started).
    func load(_ r: GuestRoom?) {
        if active || director != nil { stop() }
        room = r
        call = GuestCall()
        if inputs().contains(where: { $0.config.kind == .videoCall }) { syncInputs() }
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
        guard Self.enabled else { return }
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
        silentSince = Date()
        startTimers()
        startReturn()
    }

    /// Close the director page and take every guest off the inputs.
    func stop() {
        stopReturn()
        webKitGaveUp = false
        returnNote = ""
        stopTimers()
        director?.stop()
        director = nil
        active = false
        connected = false
        call = GuestCall()
        lastAdmit = [:]
        groupSync = GroupSync()
        groupsOff = false
        groupNote = ""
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

    /// Opens the local server (without blocking the main thread), then the hidden page that publishes the feed.
    private func startReturn() {
        guard room != nil, returnPage == nil else { return }
        returnGeneration += 1
        let gen = returnGeneration
        returnState = "connecting"
        returnErrorSince = nil
        GuestReturnServer.shared.start { [weak self] port in
            guard let self, self.active, gen == self.returnGeneration, self.returnPage == nil else { return }
            guard let port else { self.returnState = L("로컬 서버를 열 수 없음"); self.returnErrorSince = Date(); return }
            self.openReturnPage(port)
        }
    }

    private func openReturnPage(_ port: UInt16) {
        guard let r = room else { return }
        applyReturnVideo()
        GuestReturnServer.shared.hd = r.returnHD
        applyReturnAudio()
        var q = URLComponents(string: "http://127.0.0.1:\(port)/\(GuestReturnServer.shared.token)/return.html")!
        q.queryItems = [URLQueryItem(name: "room", value: r.room), URLQueryItem(name: "password", value: r.password),
                        URLQueryItem(name: "sid", value: r.returnStreamID), URLQueryItem(name: "label", value: r.name),
                        URLQueryItem(name: "w", value: r.returnHD ? "1920" : "1280"),
                        URLQueryItem(name: "h", value: r.returnHD ? "1080" : "720"),
                        URLQueryItem(name: "audio", value: r.returnAudio == "off" ? "0" : "1")]
        if r.useGroups { q.queryItems?.append(URLQueryItem(name: "groups", value: "1")) }   // off: no group message at all
        if Self.returnWebKit && !webKitGaveUp {
            if ReturnWebPage.logStats { q.queryItems?.append(URLQueryItem(name: "stats", value: "1")) }
            q.queryItems?.append(URLQueryItem(name: "codec", value: "h264"))   // WebKit only: Chromium (option off) stays as 3.0.1
            // WebKit, not the embedded Chromium: H.264 in hardware instead of a software VP8 encode per viewer
            returnPage = ReturnWebPage(url: q.url!, onGiveUp: { [weak self] in self?.webKitFailed() })
            return
        }
        var c = InputConfig(kind: .browser, name: "Video Call return")
        c.browserURL = q.url!.absoluteString
        c.browserWidth = 640
        c.browserHeight = 360
        let p = BrowserInput(config: c)
        p.headless = true          // its picture goes out through WebRTC, not into HongMix
        p.start()
        returnPage = p
    }

    /// WebKit's page process died more than ReturnWebPage.maxReloads times: the rest of this call uses Chromium.
    private func webKitFailed() {
        guard returnPage is ReturnWebPage else { return }
        AppLog.info("Remote Guests: return page (WebKit) kept stopping, back to the standard (Chromium) return feed")
        webKitGaveUp = true
        returnNote = L("하드웨어 H.264 리턴 피드가 계속 멈춰, 이번 통화는 기본(Chromium) 리턴 피드로 보냅니다.")
        stopReturn()
        startReturn()
    }

    /// QC hook (TestGuestReturn): Value=crash ends the WebKit page as if its process died; "" reports.
    func testReturn(_ v: String) -> String {
        if v == "viewurl" {      // QC: the return feed as a guest sees it (a local dummy guest page)
            guard let r = room else { return "No room" }
            return r.viewURL(streamID: r.returnStreamID).absoluteString
        }
        if v == "crash" {
            guard let p = returnPage as? ReturnWebPage else { return "No WebKit return page" }
            p.simulateProcessEnd()
        }
        return "state=\(returnState);path=\(returnPath);note=\(returnNote)"
    }

    private func stopReturn() {
        returnGeneration += 1
        returnErrorSince = nil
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
        call.forget(sid)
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
        guard call.setLive(sid, on) else { return }      // green room / waiting: never LIVE
        syncInputs()
        send(.pinned(on ? "🔴 LIVE" : "Off air", to: sid))
    }

    /// A guest back under a new stream ID with a dropped guest's name: the operator confirms it is them.
    func confirmRejoin(_ sid: String) {
        call.confirmRejoin(sid)
        syncInputs()
        if call.needsAdmit.contains(sid) { admit(sid) }
    }

    /// Put a guest on Video Call input `slot` (0 = off the inputs).
    func assign(_ sid: String, slot: Int) {
        call.confirmRejoin(sid)                           // placing a guest by hand is the operator's confirmation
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
            if g.confirmRejoin { confirmRejoin(g.streamID) } else { admit(g.streamID) }
        case "guestcallassign":                // Value = guest,slot (0 = off the inputs)
            guard let g = guestArg(), let s = apiInt(rest) else { return "Value=guest,slot" }
            assign(g.streamID, slot: s)
        case "guestcalllive", "guestcalloffair":       // Value = guest
            guard let g = guestArg() else { return "Guest not found: \(value)" }
            if fn == "guestcalllive", case .onInput = g.stage {} else if fn == "guestcalllive" { return "Guest is not on an input" }
            if fn == "guestcalllive" && g.confirmRejoin { return "Guest rejoined: admit first (GuestCallAdmit)" }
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


    private func tick() {
        let now = Date()
        if let p = returnPage {
            let t = p.pageTitle
            let st = t == "hm:live" ? "live" : t.hasPrefix("hm:error") ? String(t.dropFirst(9)) : "connecting"
            if st != returnState { returnState = st }
            // an error (SDK not loaded, server unreachable, network down): try again every 20 s
            if st == "live" || st == "connecting" { returnErrorSince = nil }
            else if let since = returnErrorSince {
                if now.timeIntervalSince(since) > 20 {
                    AppLog.info("Remote Guests: return feed error (\(st)), restarting")
                    stopReturn(); startReturn()
                }
            } else { returnErrorSince = now }
        } else if active, room != nil, let since = returnErrorSince, now.timeIntervalSince(since) > 20 {
            stopReturn(); startReturn()      // the local server failed to open: try again
        }
        guard let d = director else { return }
        // the director page hasn't answered for 30 s (server unreachable when it loaded, network drop): reload it.
        // The guests' own links and the inputs' view links don't depend on it.
        if connected { silentSince = nil }
        else if let since = silentSince, now.timeIntervalSince(since) > 30, let r = room {
            AppLog.info("Remote Guests: director page not answering, reloading")
            silentSince = now
            pollSent = nil
            d.navigate(r.directorURL.absoluteString)
        } else if silentSince == nil { silentSince = now }
        if let t = pollSent, Date().timeIntervalSince(t) < 3 { return }
        pollSent = Date()
        d.evalJS(GuestCall.pollJS) { [weak self] text in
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
        for sid in lastAdmit.keys where call.guest(sid) == nil { lastAdmit[sid] = nil }
        syncInputs()
        // let in, but VDO.Ninja still queues them (admit sent before the director page listed the guest): retry
        let now = Date()
        for sid in call.needsAdmit where now.timeIntervalSince(lastAdmit[sid] ?? .distantPast) > 3 {
            lastAdmit[sid] = now
            admit(sid)
        }
        syncGroups()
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


extension GuestCallEngine {
    /// Test hook (API "testguestcall", local only): `n` dummy guests in the call model (0 = none), no network.
    func testSetDummyGuests(_ n: Int) {
        var d: [String: Any] = [:]
        for i in 0..<max(0, n) { d["\(i)"] = ["streamID": "dummy\(i + 1)", "label": "Guest \(i + 1)"] }
        guard let data = try? JSONSerialization.data(withJSONObject: d) else { return }
        if n == 0 { for g in call.guests { call.forget(g.streamID) } } else { call.update(details: data) }
    }
}
