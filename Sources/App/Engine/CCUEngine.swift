import Foundation
import Combine

/// CCU on the live engine (main thread). Cameras whose PTZ link speaks VISCA are read (polled, one inquiry at a
/// time: VISCA answers carry no tag) and set; network cameras (Blackmagic REST, ATEM, Panasonic, Canon) go through
/// CCUNetLink. The values shown are what the camera last reported (or, where it can't be read, what was sent).
final class CCUEngine: ObservableObject {
    static let shared = CCUEngine()

    @Published var states: [UUID: CCUState] = [:]   // set here and in CCURCP.swift (optimistic RCP values)
    /// The camera the panel controls.
    @Published var selected: UUID?
    /// The camera selected before (Compare shows it next to the selected one).
    @Published private(set) var previous: UUID?
    /// 2.9.6: which input each CAM key controls (the connection sheet's "video input").
    @Published var order: CCUCameraOrder = CCUEngine.loadOrder() {
        didSet { if let d = try? JSONEncoder().encode(order) { UserDefaults.standard.set(d, forKey: "ccuCameraOrder") } }
    }
    /// Network cameras: values (read back or sent), the camera's lists, connection health.
    @Published var net: [UUID: CCUNetState] = [:]
    /// COARSE: knobs and the joystick move 4 steps at a time (HongMix panel setting).
    @Published var coarse = false

    static func loadOrder() -> CCUCameraOrder {
        guard let d = UserDefaults.standard.data(forKey: "ccuCameraOrder"),
              let o = try? JSONDecoder().decode(CCUCameraOrder.self, from: d) else { return CCUCameraOrder() }
        return o
    }

    private final class Poll {
        var waiting: CCUInquiry?
        var sentAt = Date.distantPast
        var queue: [CCUInquiry] = []
        var cycleAt = Date.distantPast
        var misses: [CCUInquiry: Int] = [:]
        /// After a timeout: ask nothing until then, so a late answer finds nothing waiting (answers carry no tag).
        var restUntil = Date.distantPast
    }
    private var polls: [UUID: Poll] = [:]

    // MARK: 2.9.6 RCP state (main thread; see CCURCP.swift)
    /// PANEL ACTIVE / LOCKED: locked = every control off, values are still read.
    @Published var locked = false
    /// IRIS LOCK per camera (HongMix only: the iris fader and AUTO IRIS hold still).
    @Published var irisLocked: Set<UUID> = []
    /// CALL: the camera whose CAM key and picture blink (until the date).
    @Published var calling: (id: UUID, until: Date)?
    /// Value changes waiting to go out, coalesced per camera (≈13 commands / s at most).
    var coalescers: [UUID: CCUCoalescer] = [:]
    var flushScheduled: Set<UUID> = []
    /// When each group of values ("exp", "wb") was last answered by the camera.
    var readAt: [UUID: [String: Date]] = [:]
    /// The operator's last change per camera: an answer that differs soon after is our own change, not the body's.
    var operatorAt: [UUID: Date] = [:]
    /// Values changed on the camera body (newest first, 4 at most per camera).
    @Published var bodyChanges: [UUID: [(at: Date, text: String)]] = [:]
    /// Scene files 1–6 per camera (HongMix's own store: Application Support/HongMix/ccu-scenes.json).
    @Published var scenes = CCUSceneBook()
    var scenesLoaded = false
    private var sonyAt: [UUID: Date] = [:]
    private var timer: AnyCancellable?
    private weak var engine: SwitcherEngine?

    /// Inputs that get a CAM key: live camera sources, and anything with a PTZ link or a camera protocol.
    static func isCamera(_ i: InputSource) -> Bool {
        if i.config.ptz != nil || i.config.ccu != nil || (i.config.cameraBrand.map { $0 != .none } ?? false) { return true }
        switch i.kind {
        case .camera, .ndi, .decklink, .stream, .omt: return true
        default: return false
        }
    }

    /// The CAM keys' inputs, key 1 first.
    func cameras(_ e: SwitcherEngine) -> [InputSource] {
        let ids = order.keys(cameras: e.inputs.filter(Self.isCamera).map(\.id), existing: Set(e.inputs.map(\.id)))
        return ids.compactMap { e.input(withID: $0) }
    }

    /// Key `n` (0-based) controls input `i` (the connection sheet's video input).
    func assign(_ n: Int, to i: InputSource, _ e: SwitcherEngine) {
        order.set(n, to: i.id, current: cameras(e).map(\.id))
    }

    /// The camera's make / protocol: chosen per input, else VISCA when its PTZ link speaks it.
    func brand(_ i: InputSource) -> CameraBrand {
        CameraBrand.effective(chosen: i.config.cameraBrand, ptzSpeaksVISCA: i.config.ptz.map { $0.transport != .ndi } ?? false)
    }

    func setBrand(_ b: CameraBrand, for i: InputSource) {
        i.config.cameraBrand = b
        objectWillChange.send()
    }

    /// The camera can be shaded from here over VISCA (its PTZ link).
    func controllable(_ i: InputSource) -> Bool {
        brand(i).usesVISCA && (i.config.ptz.map { $0.transport != .ndi && !$0.host.isEmpty } ?? false)
    }

    /// A network camera with an address (Blackmagic REST, ATEM, Panasonic AW, Canon XC).
    func netReady(_ i: InputSource) -> Bool { brand(i).usesNet && !(i.config.ccu?.host.isEmpty ?? true) }

    func netTarget(_ i: InputSource) -> CCUNetLink.Target? {
        guard netReady(i), let c = i.config.ccu else { return nil }
        return CCUNetLink.Target(brand: brand(i), host: c.host, port: c.port, cameraID: c.cameraID)
    }

    /// A Sony camera picked for this input (Camera Remote SDK, SonyLink).
    func isSony(_ i: InputSource) -> Bool { brand(i) == .sony && i.config.sonyCamera != nil }

    /// The window is open: poll the CAM keys' cameras (selected fast, the rest slowly). Idempotent.
    func start(_ e: SwitcherEngine) {
        engine = e
        refreshCameras(e)
        CCUNetLink.shared.onLink = { [weak self] id, up in
            guard let self, self.net[id] != nil else { return }
            self.net[id]?.lastError = up ? nil : L("응답 없음")
            if up { self.net[id]?.lastOK = Date() }
        }
        guard timer == nil else { return }
        timer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect().sink { [weak self] _ in self?.tick() }
        loadScenes()
    }

    /// The window closed: stop polling (the cameras keep their values).
    func stop() {
        timer = nil
        guard let e = engine else { return }
        for id in polls.keys { if let i = e.input(withID: id) { PTZManager.shared.controller(for: i).onVISCAReply = nil } }
        polls = [:]
    }

    func refreshCameras(_ e: SwitcherEngine) {
        let ids = cameras(e).map(\.id)
        if selected.map({ !ids.contains($0) }) ?? true { selected = ids.first }
    }

    /// API calls work with the window closed: they only need the engine.
    func attach(engine e: SwitcherEngine) { if engine == nil { engine = e } }

    var engineRef: SwitcherEngine? { engine }

    /// Ask this camera everything again at the next tick.
    func pollNow(_ id: UUID) { polls[id]?.cycleAt = .distantPast }

    func select(_ id: UUID?) {
        guard id != selected else { return }
        previous = selected
        selected = id
        if let id { polls[id]?.cycleAt = .distantPast }   // fresh values now
    }

    // MARK: polling

    private func tick() {
        guard let e = engine else { return }
        let now = Date()
        for i in cameras(e).prefix(16) {
            let id = i.id
            if isSony(i) { pollSony(i, now); continue }
            if netReady(i) { pollNet(i, now); continue }
            guard controllable(i) else { continue }
            let p = polls[id] ?? attach(i)
            if let w = p.waiting {
                guard now.timeIntervalSince(p.sentAt) > 0.6 else { continue }
                p.misses[w, default: 0] += 1   // no answer: try again next cycle, skip after a few
                p.waiting = nil
                p.restUntil = now.addingTimeInterval(0.3)
            }
            guard now >= p.restUntil else { continue }
            if p.queue.isEmpty {
                let every: TimeInterval = id == selected ? 0.5 : 2
                guard now.timeIntervalSince(p.cycleAt) >= every else { continue }
                p.cycleAt = now
                p.queue = CCUInquiry.all.filter { (p.misses[$0] ?? 0) < 3 }
                if p.queue.isEmpty { p.misses = [:] }   // nothing answers: start over (camera may have been off)
            }
            guard !p.queue.isEmpty else { continue }
            let q = p.queue.removeFirst()
            p.waiting = q
            p.sentAt = now
            PTZManager.shared.controller(for: i).sendVISCA(CCUVISCA.inquiry(q, address: i.config.ptz?.address ?? 1))
        }
    }

    /// Sony: connect once when the window opens (an SSH camera without its password fails and asks for it), then
    /// read on the same rhythm as VISCA.
    private func pollSony(_ i: InputSource, _ now: Date) {
        let sony = SonyLink.shared
        guard sony.available else { return }
        if sony.status[i.id] == nil, SonyLink.consented { sony.connect(i, password: nil) }
        let every: TimeInterval = i.id == selected ? 0.5 : 2
        guard now.timeIntervalSince(sonyAt[i.id] ?? .distantPast) >= every else { return }
        sonyAt[i.id] = now
        sony.poll(i.id)
    }

    private func attach(_ i: InputSource) -> Poll {
        let p = Poll()
        polls[i.id] = p
        let id = i.id
        PTZManager.shared.controller(for: i).onVISCAReply = { [weak self] r in self?.reply(id, r) }
        return p
    }

    private func reply(_ id: UUID, _ r: VISCAReply) {
        guard let p = polls[id], let q = p.waiting else { return }
        switch r {
        case .completion(0, let data) where !data.isEmpty:
            let old = states[id] ?? CCUState()
            var s = old
            if s.apply(q, data: data) {
                p.misses[q] = 0
                noteRead(id, q, old: old, new: s)
            }
            if s != states[id] { states[id] = s }
            p.waiting = nil
        case .error(0, let code):
            // syntax error: the camera doesn't know this one. Buffer full etc. only count as a miss.
            if CCUVISCA.meansNotSupported(errorCode: code) { p.misses[q] = 3 } else { p.misses[q, default: 0] += 1 }
            p.waiting = nil
        default:
            break
        }
    }

    // MARK: changes (only from the operator)

    private func send(_ id: UUID, _ payload: (Int) -> [UInt8]) {
        guard let e = engine, let i = e.input(withID: id), controllable(i) else { return }
        PTZManager.shared.controller(for: i).sendVISCA(payload(i.config.ptz?.address ?? 1))
    }

    /// Set a value: the mode it needs first (manual exposure / manual WB), then the value. Shown at once; the next
    /// answer from the camera is the truth.
    func set(_ p: CCUParam, _ v: Int, camera id: UUID) {
        guard !locked else { return }   // PANEL LOCKED: nothing goes to the camera
        operatorAt[id] = Date()
        var s = states[id] ?? CCUState()
        switch CCUVISCA.needsMode(p, s) {
        case .exposure(let m)?: send(id) { CCUVISCA.exposure(m, address: $0) }; s.exposure = m
        case .whiteBalance(let m)?: send(id) { CCUVISCA.whiteBalance(m, address: $0) }; s.whiteBalance = m
        case nil: break
        }
        let c = CCUScale.codes(p)
        let value = min(max(v, c.first!), c.last!)
        send(id) { CCUVISCA.direct(p, value, address: $0) }
        s.values[p] = value
        states[id] = s
        if let poll = polls[id], !poll.queue.contains(.value(p)) { poll.queue.insert(.value(p), at: 0) }
    }

    func step(_ p: CCUParam, up: Bool, camera id: UUID) {
        guard !locked else { return }   // PANEL LOCKED: nothing goes to the camera
        guard let v = states[id]?.values[p] else { return }
        set(p, CCUScale.next(p, from: v, up: up), camera: id)
    }

    func setExposure(_ m: CCUExposureMode, camera id: UUID) {
        guard !locked else { return }   // PANEL LOCKED: nothing goes to the camera
        operatorAt[id] = Date()
        send(id) { CCUVISCA.exposure(m, address: $0) }
        states[id, default: CCUState()].exposure = m
        polls[id]?.cycleAt = .distantPast
    }

    func setWhiteBalance(_ m: CCUWhiteBalance, camera id: UUID) {
        guard !locked else { return }   // PANEL LOCKED: nothing goes to the camera
        operatorAt[id] = Date()
        send(id) { CCUVISCA.whiteBalance(m, address: $0) }
        states[id, default: CCUState()].whiteBalance = m
        polls[id]?.cycleAt = .distantPast
    }

    /// One-push white balance: the camera measures white now (it switches to one-push mode first).
    func onePushWB(camera id: UUID) {
        guard !locked else { return }   // PANEL LOCKED: nothing goes to the camera
        operatorAt[id] = Date()
        if states[id]?.whiteBalance != .onePush { setWhiteBalance(.onePush, camera: id) }
        send(id) { CCUVISCA.onePushTrigger(address: $0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.polls[id]?.cycleAt = .distantPast }
    }

    /// 25 / 50 Hz programme: the camera's shutter table for that rate.
    func fifty(_ e: SwitcherEngine) -> Bool { Int(e.format.fps.rounded()) % 25 == 0 }

    /// "f4 · 0 dB · 1/50 · AWB": what the camera reported, for its tile.
    func summary(_ id: UUID, _ e: SwitcherEngine) -> String {
        if let p = SonyLink.shared.props[id] {
            var parts = [SonyParam.iris, .iso, .shutter].compactMap { k in p[k].map { k.label($0.current) } }
            if let wb = p[.whiteBalance] {
                parts.append(wb.current == 0x100 ? p[.kelvin].map { SonyParam.kelvin.label($0.current) } ?? "K" : SonyParam.whiteBalance.label(wb.current))
            }
            if p[.recording]?.current == 1 { parts.insert("● REC", at: 0) }
            return parts.joined(separator: "  ·  ")
        }
        guard let s = states[id] else { return "" }
        var parts: [String] = []
        for p in [CCUParam.iris, .gain, .shutter] { if let v = s.values[p] { parts.append(CCUScale.label(p, v, fifty: fifty(e))) } }
        switch s.whiteBalance {
        case .auto?: parts.append("AWB")
        case .indoor?: parts.append("3200K")
        case .outdoor?: parts.append("5600K")
        case .onePush?: parts.append("WB 1-push")
        case .manual?:
            let r = s.values[.redGain].map { "R" + CCUScale.label(.redGain, $0) } ?? ""
            let b = s.values[.blueGain].map { "B" + CCUScale.label(.blueGain, $0) } ?? ""
            parts.append(([r, b].filter { !$0.isEmpty }).joined(separator: " ").ifEmpty("WB M"))
        case nil: break
        }
        if s.exposure == .auto { parts.insert("AUTO", at: 0) }
        return parts.joined(separator: "  ·  ")
    }
}

private extension String {
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}
