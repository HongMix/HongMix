import CryptoKit
import Combine
import Foundation
import Network

/// Phone intercom (3.0.7): the crew's phones talk to the director and see their tally. Ties the rules (IntercomLogic),
/// the hidden hub page, sound, tally links and the picture for the phones together. Nothing here touches Program, recordings
/// or streams, and nothing runs until it is started. Main thread. How it works: INTERCOM-PROTOCOL.md.
final class IntercomEngine: ObservableObject {
    static let shared = IntercomEngine()
    weak var engine: SwitcherEngine? { didSet { audio.mixer = engine?.audioMixer } }

    /// What the hub page says about the handshake server.
    enum Hub: String { case starting, connecting, ready, offline, error }

    @Published private(set) var running = false
    @Published private(set) var demo = false
    @Published private(set) var hub = Hub.starting
    /// Seats, people, talk keys. Every change goes through `change`.
    private(set) var room = IntercomRoom(doc: IntercomDoc()) { didSet { if pagePath != room.doc.page { pagePath = room.doc.page } } }
    private var pagePath = "" { didSet { if tunnelMade { tunnel.path = pagePath } } }
    private var tunnelMade = false
    /// One line for the window, gone after a few seconds.
    @Published private(set) var message = ""
    /// Microphone level 0…1 while the sound page is open.
    @Published private(set) var level: Float = 0
    /// The page behind the invitation links: nil = not looked yet.
    @Published private(set) var pageFound: Bool?

    let audio = IntercomAudio()
    let atem = ATEMLink()
    let tsl = TSLLink()
    private var picture: IntercomPicture?
    private var server: IntercomServer?
    private var page: BrowserInput?
    private var used = false                     // the project has an intercom (it is saved)
    private var kept: (doc: IntercomDoc, used: Bool)?       // the project's own while the demo crew is in
    private var manual: [UUID: IntercomTally] = [:]
    private var fast: Timer?
    private var ticks = 0
    private var holds = IntercomHolds()          // talk keys held from Companion
    private var hubHeard = Date.distantPast
    private var sentState: [String: Data] = [:]
    private var sentMix: [String: [String: Float]] = [:]
    private var stateNumber = 0
    private var dirty = false
    private var messageWork: DispatchWorkItem?
    private var demoSteps: [DispatchWorkItem] = []

    // MARK: Settings of this Mac (never in the project)

    static let pageKey = "intercomPageURL", pictureKey = "intercomPictureAllowed", pictureOffKey = "intercomPictureOff", pictureDirectorsKey = "intercomPictureDirectorsOnly"
    static let atemKey = "intercomATEM", atemOnKey = "intercomATEMOn", atemMEKey = "intercomATEMME"
    static let tslOnKey = "intercomTSLOn", tslPortKey = "intercomTSLPort", tslOrderKey = "intercomTSLRedSecond", tslSilentKey = "intercomTSLSilentUnknown"
    static let rowsKey = "intercomMacRows"
    static let doorsOffKey = "intercomDirectOff"        // true = the router is not asked for direct ways
    static let pictureSizeKey = "intercomPictureSize", pictureRateKey = "intercomPictureKbps"        // 0 = Auto
    static let pageMark = "hm-intercom-page"

    private let d = UserDefaults.standard
    /// An address of one's own for the phone page, "" = this Mac makes a temporary one.
    var ownPage: String { (d.string(forKey: Self.pageKey) ?? "").trimmingCharacters(in: .whitespaces) }
    /// Where the phones find their page, "" = nowhere yet.
    var pageURL: String {
        if let t = testPage { return t }
        if !ownPage.isEmpty { return ownPage }
        if fixedOK { return fixedPage }
        if case .ready(let a) = tunnel.state { return a + room.doc.page }
        return ""
    }
    /// The same page for everybody at a place that is always there. The temporary address is only made when this one fails. It holds no secret
    /// and learns none (all of it is behind #). Its name is the page's own checksum, so every version of HongMix finds its own.
    private static let fixedBase = "https://hongmix.github.io/HongMix/phone/"
    private var testBase: String?                // tests only
    private(set) lazy var pageHTML = Bundle.main.url(forResource: IntercomServer.page, withExtension: "html").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    private lazy var pageName = SHA256.hash(data: Data(pageHTML.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    var fixedPage: String { (testBase ?? Self.fixedBase) + pageName + "/" }
    /// Only while it is, byte for byte, the page inside this app.
    @Published private(set) var fixedOK = false
    var onFixedPage: Bool { fixedOK && pageURL == fixedPage }
    private var fixedAgain: DispatchWorkItem?
    private func checkFixed() {
        fixedAgain?.cancel(); fixedAgain = nil
        guard ownPage.isEmpty, !demo, !pageHTML.isEmpty, let u = URL(string: fixedPage) else { return }
        let asked = fixedPage, want = Data(pageHTML.utf8)
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        r.httpShouldHandleCookies = false
        URLSession.shared.dataTask(with: r) { data, resp, _ in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0, ok = code == 200 && data == want
            DispatchQueue.main.async {
                guard self.fixedPage == asked, self.ownPage.isEmpty else { return }
                let known = code == 0 && self.fixedOK                // no internet just now says nothing about the page
                if !ok, !known, self.testPage == nil, !self.demo {
                    self.tunnel.start()                              // the second way (does nothing when it is on already)
                    let w = DispatchWorkItem { [weak self] in self?.checkFixed() }
                    self.fixedAgain = w                              // the internet may come later than HongMix
                    DispatchQueue.main.asyncAfter(deadline: .now() + (code == 0 ? 15 : 300), execute: w)
                }
                guard code != 0, self.fixedOK != ok else { return }
                self.fixedOK = ok
                if ok, self.lastAddress != nil {                     // links to a temporary address that is gone open no more
                    if case .ready = self.tunnel.state {} else { self.addressChanged = true }
                }
                AppLog.info("Intercom: fixed phone page \(ok ? "found" : "not usable (\(code))")")
            }
        }.resume()
    }
    /// A microphone needs https, or this very Mac.
    static func validPage(_ s: String) -> Bool {
        guard let u = URLComponents(string: s), let h = u.host, !h.isEmpty, u.fragment == nil, u.user == nil else { return false }
        return u.scheme == "https" || u.scheme == "http" && (h == "localhost" || h == "127.0.0.1")
    }
    func setOwnPage(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.isEmpty || Self.validPage(t) else { return false }
        d.set(t, forKey: Self.pageKey)
        pageFound = nil
        makeAddress()                            // an address already made is kept: new ones are few
        objectWillChange.send()
        return true
    }
    /// Making it can take minutes, so it begins when the intercom window opens. It stays until HongMix quits, also while the
    /// intercom is stopped: links already sent go on working.
    func makeAddress() { if ownPage.isEmpty, testPage == nil, !demo { checkFixed() } }
    /// By hand: another address.
    func newAddress() { tunnel.stop(); makeAddress() }
    private(set) lazy var tunnel: IntercomTunnel = {
        let t = IntercomTunnel(html: pageHTML, path: room.doc.page)
        tunnelMade = true
        t.onChange = { [weak self] in
            guard let self else { return }
            if case .ready(let a) = self.tunnel.state {
                if !self.fixedOK {                                   // else no link was made with it
                    self.addressChanged = self.lastAddress != nil && self.lastAddress != a
                    self.lastAddress = a
                }
                if self.ownPage.isEmpty { self.checkPage() }
            } else {
                if self.lastAddress != nil, self.fixedOK { self.addressChanged = true }      // links to the lost address open no more
                if !self.fixedOK { self.checkFixed() }
            }
            self.objectWillChange.send()
        }
        return t
    }()
    // MARK: Relay for phones that cannot come directly
    @Published private(set) var relayHost = ""
    private(set) var relayMs = 0
    /// Where it stands, from its name; "" = not known.
    var relayPlace: String {
        let h = relayHost
        return h.contains("-usw") ? L("미국 서부") : h.contains("-use") ? L("미국 동부") : h.contains("-ca") ? L("캐나다") : h.contains("-de") || h.hasPrefix("www.turn.vdo") ? L("독일") : h.contains("-eu") ? L("유럽") : ""
    }
    private var paths: NWPathMonitor?, lastPath = ""
    /// Another network (cable pulled, another place): the router and the relays are asked anew.
    private func watchNetwork() {
        let p = NWPathMonitor(); paths = p; lastPath = ""
        p.pathUpdateHandler = { [weak self] path in
            let now = "\(path.status) " + path.availableInterfaces.map(\.name).joined(separator: ",") + " " + path.gateways.map { "\($0)" }.joined(separator: ",")
            DispatchQueue.main.async {
                guard let self, self.running, now != self.lastPath else { return }
                let first = self.lastPath.isEmpty; self.lastPath = now
                guard !first, path.status == .satisfied else { return }
                self.doors.networkChanged()
                self.server?.send(["op": "net"])
            }
        }
        p.start(queue: .global(qos: .utility))
    }

    // MARK: Direct ways through the router
    @Published private(set) var doorState = IntercomDoors.State.off
    var doorsOn: Bool { !d.bool(forKey: Self.doorsOffKey) }
    private(set) var doorCount = 0
    private var doorIDs = Set<String>()
    private lazy var doors: IntercomDoors = {
        let r = IntercomDoors()
        r.onChange = { [weak self] s in self?.doorState = s; if s != .asking { AppLog.info("Intercom: direct ways \(s.rawValue)") } }
        r.onOpen = { [weak self] id, ip, out in
            guard let self, self.doorIDs.contains(id) else { return }
            self.doorCount += 1
            self.server?.send(["op": "door", "id": id, "ip": ip, "out": out])
        }
        return r
    }()
    func setDoors(_ on: Bool) {
        d.set(!on, forKey: Self.doorsOffKey)
        if on, running { doors.start() } else if !on { doors.stop(); doorIDs = [] }
        objectWillChange.send()
    }
    private var lastAddress: String?
    /// The helper came back with another address: links sent before do not open any more. Whoever is in stays in.
    private(set) var addressChanged = false
    var atemOn: Bool { d.bool(forKey: Self.atemOnKey) }
    var tslOn: Bool { d.bool(forKey: Self.tslOnKey) }
    var tslPort: Int { d.object(forKey: Self.tslPortKey) as? Int ?? 5727 }
    /// Hidden default: false takes the picture on phones away altogether.
    static var pictureFeature: Bool { UserDefaults.standard.object(forKey: pictureKey) as? Bool ?? true }
    var pictureOn: Bool { Self.pictureFeature && !d.bool(forKey: Self.pictureOffKey) }
    var pictureForAll: Bool { !d.bool(forKey: Self.pictureDirectorsKey) }

    // Tests only (API TestIntercom, this Mac)
    private(set) var relayOnly = false
    private(set) var labHost: String?
    private var testPage: String?
    private var addressShown: Bool?              // may the hub page name this Mac's own address (mc_web.mm)
    private var sdkFile: URL?

    private init() {
        atem.onChange = { [weak self] in self?.dirty = true; self?.objectWillChange.send() }
        tsl.onChange = { [weak self] in self?.dirty = true; self?.objectWillChange.send() }
        room.mac.rows = Self.savedRows()
    }

    // MARK: Project

    /// For the project file; nil = never used, so projects without an intercom stay as they were.
    var docToSave: IntercomDoc? { let k = kept ?? (room.doc, used); return k.used ? k.doc : nil }

    /// Another project was opened: the old crew leaves, a demo crew too.
    func load(_ doc: IntercomDoc?) {
        stopDemoCrew()
        stop()
        used = doc != nil
        fresh(doc ?? IntercomDoc())
        manual = [:]
        objectWillChange.send()
    }

    private func fresh(_ doc: IntercomDoc) {
        let blocked = room.doc.room == doc.room ? room.blocked : [:]
        room = IntercomRoom(doc: doc)
        room.blocked = blocked
        room.mac.rows = Self.savedRows()
        room.directorRole = L("감독")
        room.pictureAllowed = pictureOn
        room.pictureForAll = pictureForAll
    }

    /// First use: one seat for a director's phone.
    func begin() {
        guard !used, !demo else { return }
        used = true
        if room.doc.seats.isEmpty { try? room.addSeat(IntercomSeat(number: nil, role: L("감독"), director: true)) }
        objectWillChange.send()
    }

    // MARK: Start and stop

    func start() {
        guard !running else { return }
        stopDemoCrew()
        begin()
        audio.stop()                             // a sound test
        running = true
        hub = .starting
        AppLog.info("Intercom: started")
        fresh(room.doc)
        if doorsOn, !relayOnly, labHost == nil { doors.start() }
        openServer()
        watchNetwork()
        makeAddress()
        applyLinks()
        startTimer()
    }

    private func openServer() {
        let s = IntercomServer()
        s.sdkFile = sdkFile
        s.onText = { [weak self, weak s] m in if let self, self.server === s { self.fromHub(m) } }
        s.onClosed = { [weak self, weak s] in if let self, self.server === s { self.hubGone() } }
        s.onFailed = { [weak self, weak s] in
            guard let self, self.server === s else { return }
            self.hub = .error
            self.closeServer()
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in if let self, self.running, self.server == nil { self.openServer() } }
        }
        let a = audio
        s.onMix = { [weak a] b in a?.play(b) }
        server = s
        let p = IntercomPicture(server: s)
        p.onFailed = { [weak self] in self?.change { r in r.connected.flatMap { r.pictureOff($0.peer, "nopic") } } }
        p.rules = Self.pictureRules
        picture = p
        audio.start(server: s, queue: s.queue)
        s.start { [weak self, weak s] in if let self, let s, self.server === s { self.openPage(s) } }
    }

    private func closeServer() {
        audio.stop()
        audio.setProgram(false, mixer: engine?.audioMixer)
        picture?.stop(); picture = nil
        page?.stop(); page = nil
        server?.stop(); server = nil
    }

    private func openPage(_ s: IntercomServer) {
        page?.stop()
        var c = InputConfig(kind: .browser, name: "Intercom hub")
        c.browserURL = s.hubURL
        c.browserWidth = 320
        c.browserHeight = 180
        let b = BrowserInput(config: c)
        b.headless = true
        b.start()
        b.setFrameRate(10)                       // nothing to see on it
        page = b
        hubHeard = Date()
    }

    func stop() {
        guard running else { return }
        running = false
        AppLog.info("Intercom: stopped")
        perform(room.end())
        fast?.invalidate(); fast = nil
        applyLinks()
        audio.stop()
        audio.setProgram(false, mixer: engine?.audioMixer)
        picture?.stop(); picture = nil
        sentState = [:]; sentMix = [:]
        doors.stop(); doorIDs = []
        paths?.cancel(); paths = nil
        // the phones hear "ended" first; the page passes it on and closes them
        let s = server, b = page
        server = nil; page = nil
        s?.onText = nil; s?.onClosed = nil; s?.onFailed = nil
        s?.send(["op": "end"])                   // the page gives the room's name back at the handshake server
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { b?.stop(); s?.stop() }
        objectWillChange.send()
    }

    func toggle() { running ? stop() : start() }

    /// Address or test settings changed: everybody comes back by themselves.
    private func restart() {
        guard running else { return }
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.start() }
    }

    // MARK: The hub page

    private func fromHub(_ m: [String: Any]) {
        guard let op = m["op"] as? String else { return }
        hubHeard = Date()
        let peer = m["p"] as? String ?? ""
        switch op {
        case "hub":                              // the page (re)loaded: it knows nobody
            hubGone()
            var o: [String: Any] = ["op": "start", "stream": room.doc.room, "key": room.doc.key, "relay": relayOnly, "lab": labHost != nil]
            if let h = labHost { o["host"] = h }
            server?.send(o)
        case "state":
            let h = Hub(rawValue: m["s"] as? String ?? "") ?? .connecting
            if h != hub { hub = h; AppLog.info("Intercom: handshake \(h.rawValue)") }
        case "open": if !peer.isEmpty { perform(room.opened(peer, bind: m["f"] as? String ?? "", now: Date())) }
        case "gone":
            sentState[peer] = nil; sentMix[peer] = nil
            change { r in r.closed(peer, now: Date()); return [] }
        case "late": picture?.behind(peer, viewers: pictureNow.viewers)
        case "addr": addressShown = m["shown"] as? Bool
        case "path": room.measured(peer, path: m["v"] as? String, rtt: (m["ms"] as? NSNumber)?.intValue); dirty = true
        case "slow": change { $0.pictureOff(peer, "slow") }
        case "key": picture?.key()
        case "relay":
            relayHost = String((m["host"] as? String ?? "").prefix(80)); relayMs = (m["ms"] as? NSNumber)?.intValue ?? 0
            AppLog.info("Intercom: relay \(relayHost.isEmpty ? "as offered" : relayHost) \(relayMs) ms")
        case "door":
            // only the ports in the network of the router: not those of a VPN. A browser that hides the address names none
            guard doorsOn, let id = m["id"] as? String, let port = (m["port"] as? NSNumber)?.intValue, let a = m["a"] as? String,
                  a.hasSuffix(".local") || a == IntercomDoors.gateway().flatMap(IntercomDoors.address(toward:)), doorIDs.count < IntercomDoors.most else { return }
            doorIDs.insert(id); doors.open(id, port: port)
        case "shut": if let id = m["id"] as? String, doorIDs.remove(id) != nil { doors.close(id) }
        case "from":
            guard let msg = m["m"] as? [String: Any], room.knows(peer, msg["t"] as? String ?? "") else { return }
            perform(room.receive(peer, msg, now: Date()))
            dirty = true                         // the clock tells everyone, 25 times a second at most: a flood costs no more
        default: break
        }
    }

    private func hubGone() {
        for id in doorIDs { doors.close(id) }; doorIDs = []
        sentState = [:]; sentMix = [:]
        for p in room.connected { room.closed(p.peer, now: Date()) }
        sync()
    }

    /// Every change of the room, then everyone is told what is new.
    private func change(_ f: (inout IntercomRoom) -> [IntercomRoom.Out]) {
        perform(f(&room))
        sync()
    }

    private func perform(_ out: [IntercomRoom.Out]) {
        for o in out {
            switch o {
            case .send(let p, let m): server?.send(["op": "to", "p": p, "m": m])
            case .join(let p): sentState[p] = nil; sentMix[p] = nil; server?.send(["op": "join", "p": p])
            case .drop(let p): sentState[p] = nil; sentMix[p] = nil; server?.send(["op": "drop", "p": p])
            case .picture(let p, let on): server?.send(["op": "pic", "p": p, "on": on])
            case .ring(_, let number, let all):
                audio.tone(.call)
                AppLog.info("Intercom: call from \(number.map(String.init) ?? "-")\(all ? " (everyone)" : "")")
            case .answered(let name): audio.tone(.answered); say(Lf("%@ 응답함", name))
            case .changed: used = used || !demo
            }
        }
    }

    /// As the mixer shows it.
    func busName(_ b: Int) -> String {
        let own = engine?.busSettings[b].name ?? ""
        return b == 0 ? "Master" : own.isEmpty ? "Bus " + AudioBus.all[b] : "\(AudioBus.all[b]) · \(own)"
    }
    /// Another bus for the phones' program sound.
    func programBusChanged() { audio.programBusChanged(); sync() }

    /// Sends each phone its state and each listener's mix, only what changed.
    private func sync() {
        dirty = false
        objectWillChange.send()
        guard running else { return }
        let bus = IntercomAudio.programBus
        room.programName = bus == 0 ? "" : busName(bus)
        let l = room.connected
        for p in l {
            guard let st = room.state(for: p.peer), let j = try? JSONSerialization.data(withJSONObject: st, options: .sortedKeys),
                  j != sentState[p.peer] else { continue }
            sentState[p.peer] = j
            stateNumber += 1
            var m = st
            m["n"] = stateNumber
            server?.send(["op": "to", "p": p.peer, "m": m])
        }
        var program = false
        for n in ["mac"] + l.map(\.peer) {
            let g = room.mix(for: n)
            program = program || g["pgm"] != nil
            if g != sentMix[n] ?? [:] {
                sentMix[n] = g
                server?.send(["op": "mix", "d": n, "g": g.mapValues { Double($0) }])
            }
        }
        audio.setProgram(program, mixer: engine?.audioMixer)
        audio.setTalking(!room.mac.talk.isEmpty && !room.mac.micOff)
        updatePicture()
    }

    static var pictureRules: IntercomPictureRules {
        IntercomPictureRules(height: UserDefaults.standard.integer(forKey: pictureSizeKey), kbps: UserDefaults.standard.integer(forKey: pictureRateKey))
    }
    /// Chosen in the setup window.
    func pictureRulesChanged() { picture?.rules = Self.pictureRules; dirty = true; objectWillChange.send() }
    /// What goes out now: size and rate for one phone, and how many look.
    var pictureNow: (step: IntercomPictureRules.Step, viewers: Int) {
        let v = room.connected.filter(\.picture)
        return (picture.map { v.isEmpty ? $0.rules.now(outside: 0) : $0.step } ?? Self.pictureRules.now(outside: 0), v.count)
    }

    private func updatePicture() {
        guard let engine, let picture else { return }
        let v = room.connected.filter(\.picture)
        picture.update(viewers: v.count, outside: v.filter { $0.path != "local" }.count, engine: engine)
    }

    // MARK: Clock: 25 times a second while someone needs it

    private func startTimer() {
        guard fast == nil else { return }
        let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.005
        RunLoop.main.add(t, forMode: .common)
        fast = t
        tick()
    }

    private func tick() {
        ticks += 1
        var t: [UUID: IntercomTally] = [:]
        for s in room.doc.seats { t[s.id] = tallyNow(s) }
        if t != room.tallies { room.tallies = t; dirty = true }
        let c = Set(room.doc.seats.filter(noCamera).map(\.id))
        if c != room.noCamera { room.noCamera = c; dirty = true }
        if !holds.isEmpty { holds.expired(now: ProcessInfo.processInfo.systemUptime).forEach { setTalk($0, false) } }
        if ticks % 25 == 0 { second() }
        if dirty { sync() }
    }

    private func second() {
        perform(room.tick(now: Date()))
        dirty = dirty || running                 // ping times, expired calls
        if demo {
            for a in room.demoAnswers(now: Date(), after: 1.5) {
                say(Lf("%@ 응답함", a.name))
                demoSpeaks(a.peer)
            }
        }
        guard running else { return }
        audio.check()
        if room.pictureAllowed != pictureOn { room.pictureAllowed = pictureOn }
        if room.pictureForAll != pictureForAll { room.pictureForAll = pictureForAll }
        let viewers = room.connected.filter(\.picture)
        if !viewers.isEmpty {
            let hot = [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
            let lost = engine?.stats.history.samples.suffix(10).contains { $0.droppedFrames > 0 } ?? false
            let stop = viewers.filter { hot || lost || !room.mayWatch($0) }
            if !stop.isEmpty { change { r in stop.flatMap { r.pictureOff($0.peer, r.mayWatch($0) ? "busy" : "nopic") } } }
        }
        if page != nil, Date().timeIntervalSince(hubHeard) > 15, let s = server {
            AppLog.info("Intercom: hub page silent, started again")
            hub = .starting
            hubGone()
            openPage(s)
        }
    }

    // MARK: Tally

    /// Graphics, Replay and the like: their number is not shown as a camera on air.
    private func noCamera(_ s: IntercomSeat) -> Bool {
        guard case .input(let id) = s.source, let i = engine?.input(withID: id) else { return false }
        return !Self.likeCameras.contains(i.kind)
    }
    private func tallyNow(_ s: IntercomSeat) -> IntercomTally {
        switch s.source {
        case .input(let id):
            guard let engine, let i = engine.input(withID: id) else { return .unknown }
            let t = engine.tally(of: i)
            return t == 1 ? .program : t == 2 ? .preview : .idle
        case .atem(let n): return atem.state == .ready ? atem.session.tally(n, me: d.integer(forKey: Self.atemMEKey)) : .unknown
        case .tsl(let n): return tsl.tallies[n]?.tally ?? .unknown
        case .manual: return manual[s.id] ?? .unknown
        }
    }

    /// The setup page is open: the links run so names and state can be seen before the intercom starts.
    var linksShown = false { didSet { if linksShown != oldValue { applyLinks() } } }
    private var atemRunning = "", tslRunning = ""

    /// ATEM and TSL run only when switched on and needed.
    func applyLinks() {
        let need = running || linksShown
        let a = (d.string(forKey: Self.atemKey) ?? "").trimmingCharacters(in: .whitespaces)
        let wantA = need && atemOn ? a : ""
        if wantA != atemRunning { atemRunning = wantA; if wantA.isEmpty { atem.stop() } else { atem.start(wantA) } }
        tsl.unknownWhenSilent(d.bool(forKey: Self.tslSilentKey))
        let wantT = need && tslOn ? "\(tslPort) \(d.bool(forKey: Self.tslOrderKey))" : ""
        if wantT != tslRunning { tslRunning = wantT; if wantT.isEmpty { tsl.stop() } else { tsl.start(port: tslPort, redIsFirst: !d.bool(forKey: Self.tslOrderKey)) } }
        dirty = true
        objectWillChange.send()
    }

    // MARK: The window: listen, talk, call

    /// Keys as in the protocol: s:<seat>, all, dir.
    func key(_ s: IntercomSeat) -> String { "s:" + s.id.uuidString }
    func talking(_ k: String) -> Bool { room.mac.talk.contains(k) }

    func setTalk(_ k: String, _ on: Bool) {
        holds.drop(k)                            // the last press decides: a key latched since then stays open
        guard running || demo, on != talking(k) else { return }
        if on, room.mac.micOff { say(L("내 마이크가 꺼져 있습니다")); return }
        if on, running, let p = audio.micProblem { say(p); return }
        change { r in if on { r.mac.talk.insert(k) } else { r.mac.talk.remove(k) }; return [] }
    }
    func endTalk() { holds.clear(); if !room.mac.talk.isEmpty { change { r in r.mac.talk = []; return [] } } }

    private var press: (key: String, was: Bool, at: Date)?
    /// Held = talk while held. A tap (under 250 ms) leaves the key open or closes it.
    func pressTalk(_ k: String) {
        guard press == nil else { return }
        press = (k, talking(k), Date())
        setTalk(k, true)
    }
    func releaseTalk() {
        guard let p = press else { return }
        press = nil
        setTalk(p.key, Date().timeIntervalSince(p.at) < 0.25 ? !p.was : false)
    }

    func setRow(_ k: String, on: Bool? = nil, volume: Double? = nil) {
        change { r in
            var x = r.mac.row(k)
            if let on { x.on = on }
            if let volume { x.vol = min(100, max(0, volume)) }
            r.mac.rows[k] = x
            return []
        }
        if !demo { d.set(room.mac.rows.mapValues { [$0.on ? 1 : 0, $0.vol] }, forKey: Self.rowsKey) }
    }
    private static func savedRows() -> [String: IntercomRoom.Row] {
        (UserDefaults.standard.dictionary(forKey: rowsKey) as? [String: [Double]] ?? [:]).compactMapValues {
            $0.count == 2 ? IntercomRoom.Row(on: $0[0] > 0, vol: min(100, max(0, $0[1]))) : nil
        }
    }

    func setMicOff(_ off: Bool) { if off { holds.clear() }; change { r in r.mac.micOff = off; if off { r.mac.talk = [] }; return [] } }
    func setSoundOff(_ off: Bool) { change { r in r.mac.soundOff = off; return [] } }

    func call(_ k: String) {
        guard running || demo else { return }
        let n = room.reach(k, from: "mac").count
        change { $0.macCall(k, now: Date()) }
        say(n == 0 ? L("접속한 사람이 없습니다") : L("호출했습니다"))
    }
    /// Who waits for an answer: number and name.
    var waiting: (number: Int?, name: String)? {
        guard let c = room.mac.call, let p = room.people[c.from], let s = room.seat(p.seat) else { return nil }
        return (s.number, s.name.isEmpty ? s.role : s.name)
    }
    /// Answers the waiting call (`k` = of that person) and opens the talk key to them.
    func reply(_ k: String? = nil) {
        guard let a = answer(k) else { return }
        setTalk(a, true)
    }
    @discardableResult private func answer(_ k: String?) -> String? {
        guard let a = room.macAnswer(k) else { return nil }
        perform(a.out)
        sync()
        return a.key
    }

    func say(_ s: String) {
        message = s
        messageWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.message = "" }
        messageWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
    }

    /// Connections go on, an open microphone does not: nobody sees it any more.
    func windowClosed() { press = nil; endTalk(); linksShown = false; soundPage(false) }

    // MARK: Numbers, roles, links

    func add(_ s: IntercomSeat) throws {
        begin()
        try room.addSeat(s)
        change { _ in [.changed] }
    }
    func update(_ s: IntercomSeat) throws {
        let was = room.seat(s.id)?.source
        try room.updateSeat(s)
        if was != s.source { manual[s.id] = nil }
        change { _ in [.changed] }
    }
    func remove(_ id: UUID) { manual[id] = nil; change { $0.removeSeat(id) + [.changed] } }
    func renewLink(_ l: IntercomLink) { change { $0.renewLink(l) + [.changed] } }
    func setPhoneEdit(_ on: Bool) { change { r in r.doc.phoneEdit = on; return [.changed] } }
    /// Every link dead, a new room name at the handshake server too; everybody has to be invited again.
    func renewAllLinks() {
        let was = running
        change { $0.renewAll() + [.changed] }
        if was { restart() }
    }
    /// Phones that were hung up may come back.
    func allowAll() { change { r in r.blocked = [:]; return [] } }
    func hangUp(_ peer: String, renew: Bool = false) { change { $0.hangUp(peer, renew: renew) } }
    func decide(_ id: Int, _ ok: Bool) { change { $0.decide(id, ok) } }

    static let cameraKinds: Set<InputKind> = [.camera, .ndi, .omt, .decklink, .stream]
    /// Also counted as cameras: files standing for cameras, guests.
    private static let likeCameras: Set<InputKind> = cameraKinds.union([.media, .videoCall])
    /// Inputs with a picture and without a number yet. `camera`: chosen by itself; files only when there is no real camera.
    var openInputs: [(number: Int, input: InputSource, camera: Bool)] {
        guard let engine else { return [] }
        let all = engine.inputs.enumerated().filter { !$0.element.kind.isAudioOnly }
        let kinds = all.contains { Self.cameraKinds.contains($0.element.kind) } ? Self.cameraKinds : Self.likeCameras
        let taken = Set(room.doc.seats.compactMap { s -> UUID? in if case .input(let i) = s.source { return i }; return nil })
        return all.filter { !taken.contains($0.element.id) }.map { ($0.offset + 1, $0.element, kinds.contains($0.element.kind)) }
    }
    /// One seat per input, with the input's number when it is free; nil = the cameras. Returns how many.
    @discardableResult func addFromInputs(_ chosen: Set<UUID>? = nil) -> Int {
        begin()
        var n = 0
        for (k, i, camera) in openInputs where chosen?.contains(i.id) ?? camera {
            let taken = Set(room.doc.seats.compactMap(\.number))
            guard let num = taken.contains(k) ? (1...999).first(where: { !taken.contains($0) }) : k else { break }
            if (try? room.addSeat(IntercomSeat(number: num, role: IntercomDoc.clean(i.name), source: .input(i.id)))) != nil { n += 1 }
        }
        if n > 0 { change { _ in [.changed] } }
        return n
    }

    /// An invitation. Everything after # stays in the browser.
    func link(_ l: IntercomLink) -> String {
        guard !pageURL.isEmpty else { return "" }
        let secret: String
        switch l {
        case .crew: secret = room.doc.openSecret
        case .director: secret = room.doc.directorSecret
        case .seat(let id): secret = room.seat(id)?.secret ?? ""
        }
        var s = "\(pageURL)#r=\(room.doc.room)&k=\(room.doc.key)&s=\(l.code)&t=\(secret)"
        if relayOnly { s += "&relay=1" }
        if let h = labHost { s += "&lab=1&w=" + (h.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? h) }
        return s
    }

    /// Is the phone page there? Asked only while the invitation page is open.
    func checkPage() {
        pageFound = nil
        checkFixed()
        guard !pageURL.isEmpty, let u = URL(string: pageURL) else { return }
        let asked = pageURL
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        r.httpShouldHandleCookies = false
        URLSession.shared.dataTask(with: r) { data, resp, _ in
            let code = (resp as? HTTPURLResponse)?.statusCode, ok = code == 429 || code == 200 && data.map { String(decoding: $0, as: UTF8.self).contains(Self.pageMark) } == true
            DispatchQueue.main.async { if self.pageURL == asked { self.pageFound = ok } }
        }.resume()
    }

    // MARK: Sound page

    private var meter: Timer?
    private let testQueue = DispatchQueue(label: "HongMix.intercom.soundtest", qos: .userInteractive)
    /// The meter and the test sound work before the intercom is started.
    func soundPage(_ open: Bool) {
        guard open != (meter != nil), !(open && demo) else { return }
        if open {
            if !running { audio.start(server: nil, queue: testQueue) }
            let t = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.level = self.audio.takePeak()
            }
            RunLoop.main.add(t, forMode: .common)
            meter = t
        } else {
            meter?.invalidate(); meter = nil
            level = 0
            if !running { audio.stop() }
        }
    }

    // MARK: Demo crew

    /// The demo project fills the window with a crew marked "체험용": tally follows Program and Preview, they answer calls.
    /// No network, no microphone, nothing saved. Ends with stopDemoCrew() or when any project is opened.
    func startDemoCrew(_ people: [(number: Int, role: String, name: String, input: UUID)]) {
        stop()
        soundPage(false)
        if !demo { kept = (room.doc, used) }
        room = .demo(people)
        demo = true
        startTimer()
        // a moment later the first one calls, so the answer button has something to answer
        demoLater(6) { [weak self] in
            guard let self, let p = self.room.connected.map(\.peer).sorted().first else { return }
            self.change { $0.demoCall(p, now: Date()) }
        }
        sync()
    }

    func stopDemoCrew() {
        guard demo else { return }
        demoSteps.forEach { $0.cancel() }
        demoSteps = []
        demo = false
        fast?.invalidate(); fast = nil
        fresh(kept?.doc ?? IntercomDoc())
        used = kept?.used ?? false
        kept = nil
        objectWillChange.send()
    }

    private func demoLater(_ s: Double, _ f: @escaping () -> Void) {
        let w = DispatchWorkItem(block: f)
        demoSteps.append(w)
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }
    private func demoSpeaks(_ peer: String) {
        change { $0.demoTalk(peer, ["dir"]); return [] }
        demoLater(2.5) { [weak self] in self?.change { $0.demoTalk(peer, []); return [] } }
    }

    // MARK: API

    /// "2", "all", "directors" or a role → a key of the window's list.
    private func target(_ v: String) -> String? {
        let s = v.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }     // else it would match a seat without a name
        switch s.lowercased() {
        case "all", "everyone": return "all"
        case "directors", "director": return "dir"
        default: break
        }
        if let n = Int(s) { return room.doc.seats.first { $0.number == n }.map(key) }
        return room.doc.seats.first { $0.role.caseInsensitiveCompare(s) == .orderedSame || $0.name.caseInsensitiveCompare(s) == .orderedSame }.map(key)
    }
    private static func onOff(_ v: String, now: Bool) -> Bool? {
        switch v.lowercased() {
        case "", "toggle": return !now
        case "on", "true", "1": return true
        case "off", "false", "0": return false
        default: return nil
        }
    }

    private static let words: [IntercomTally: String] = [.program: "program", .preview: "preview", .idle: "off", .unknown: "unknown"]

    /// Intercom… functions (Companion, HTTP). nil = done.
    func api(_ fn: String, _ value: String) -> String? {
        let part = value.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let first = part.first ?? "", second = part.count > 1 ? part[1] : ""
        let noOne = "Value=number, role, all or directors"
        switch fn {
        case "intercomstart": start(); return nil
        case "intercomstop": stopDemoCrew(); stop(); return nil
        case "intercomtoggle": toggle(); return nil
        case "intercomwindow":
            guard let f = FeatureCenter.feature("intercom") else { return "Unknown function" }
            MainActor.assumeIsolated {
                let c = FeatureCenter.shared
                if !c.isOn(f) { c.turnOn(f) }
                c.open(f, keepFocus: true)
            }
            return nil
        case "intercompicture":
            if ["directors", "everyone"].contains(value.lowercased()) { setPictureForAll(value.lowercased() == "everyone"); return nil }
            guard let on = Self.onOff(value, now: pictureOn) else { return "Value=on|off|toggle|directors|everyone" }
            setPicture(on); return nil
        case "intercomtally":
            guard let n = Int(first), let s = room.doc.seats.first(where: { $0.number == n }) else { return "Value=number;program|preview|off|unknown" }
            guard s.source == .manual else { return "Number \(n) gets its tally from another source" }
            guard let t = Self.words.first(where: { $0.value == second.lowercased() })?.key else { return "Value=number;program|preview|off|unknown" }
            setManual(s.id, t); return nil
        default: break
        }
        guard running || demo else { return "The intercom is off (IntercomStart)" }
        switch fn {
        case "intercomtalk", "intercomtalkon", "intercomtalkhold":
            guard let k = target(first) else { return noOne }
            if let p = audio.micProblem, running { return p }
            let on = fn != "intercomtalk" || !talking(k)
            // a microphone does not open for everyone in the network
            if on, APIProcessor.isRemoteCall, APIAccess.password.isEmpty { return "Set a remote control password first (Settings > Web Server)" }
            if on, room.mac.micOff { return "The microphone is muted (IntercomMicMute)" }
            if on { answer(k) }                  // talking to someone who calls answers the call
            setTalk(k, on)
            if fn == "intercomtalkhold" { holds.renew(k, now: ProcessInfo.processInfo.systemUptime) }
        case "intercomtalkoff":
            if first.isEmpty { endTalk() } else { guard let k = target(first) else { return noOne }; setTalk(k, false) }
        case "intercomlisten":
            guard let k = target(first) else { return noOne }
            guard let on = Self.onOff(second, now: room.mac.row(k).on) else { return "Value=number;on|off|toggle" }
            setRow(k, on: on)
        case "intercomvolume":
            guard let k = target(first) else { return noOne }
            guard let v = Double(second), v.isFinite, abs(v) <= 100 else { return "Value=number;0-100|+5|-5" }
            setRow(k, volume: second.hasPrefix("+") || second.hasPrefix("-") ? room.mac.row(k).vol + v : v)
        case "intercomcall":
            guard let k = target(first) else { return noOne }
            call(k)
        case "intercomreply":
            let k = target(first)
            guard first.isEmpty || k != nil else { return noOne }
            guard room.macCalls.contains(where: { k == nil || room.answerKey($0, for: "mac") == k }) else { return "No call is waiting" }
            if APIProcessor.isRemoteCall, APIAccess.password.isEmpty { return "Set a remote control password first (Settings > Web Server)" }
            reply(k)
        case "intercomcallclear":
            let k = target(first)
            guard first.isEmpty || k != nil else { return noOne }
            change { $0.macClear(k); return [] }
        case "intercommicmute":
            guard let on = Self.onOff(value, now: room.mac.micOff) else { return "Value=on|off|toggle" }
            setMicOff(on)
        case "intercomsoundmute":
            guard let on = Self.onOff(value, now: room.mac.soundOff) else { return "Value=on|off|toggle" }
            setSoundOff(on)
        default: return "Unknown function"
        }
        return nil
    }

    func setPicture(_ on: Bool) {
        d.set(!on, forKey: Self.pictureOffKey)
        let ok = pictureOn
        change { r in
            r.pictureAllowed = ok
            return ok ? [] : r.connected.flatMap { r.pictureOff($0.peer, "nopic") }
        }
    }
    /// Who gets the picture: every phone, or only directors.
    func setPictureForAll(_ all: Bool) {
        d.set(!all, forKey: Self.pictureDirectorsKey)
        change { r in
            r.pictureForAll = all
            return r.connected.flatMap { r.mayWatch($0) ? [] : r.pictureOff($0.peer, "nopic") }
        }
    }
    /// Tally of a number without a source, from Companion or by hand.
    func setManual(_ id: UUID, _ t: IntercomTally) {
        manual[id] = t
        room.tallies[id] = t
        change { _ in [] }
    }
    func manualTally(_ id: UUID) -> IntercomTally { manual[id] ?? .unknown }

    /// For Companion and /api/state: no links, names of keys or addresses.
    var apiState: [String: Any] {
        let word = Self.words, on = running || demo
        let calls = Set(room.macCalls.map(\.from))
        let to = (talking("all") ? ["all"] : []) + (talking("dir") ? ["directors"] : [])
            + room.doc.seats.filter { talking(key($0)) }.map(IntercomRoom.label)
        return ["on": on, "connected": on ? room.connected.filter { room.live($0) }.count : 0,
                "micMuted": room.mac.micOff, "soundMuted": room.mac.soundOff, "talkAll": talking("all"), "talkDirectors": talking("dir"),
                "talkingTo": to.joined(separator: ", "), "calls": on ? calls.count : 0,
                "calling": waiting?.number ?? 0, "callingName": waiting?.name ?? "", "picture": pictureOn, "pictureFor": pictureForAll ? "everyone" : "directors",
                "seats": room.doc.seats.map { s -> [String: Any] in
                    let p = on ? room.person(on: s.id) : nil
                    return ["number": s.number ?? 0, "role": s.role, "name": s.name, "tally": word[on ? room.tally(s.id) : .unknown] ?? "unknown",
                            "connected": p.map { room.live($0) } ?? false,
                            "speaking": p.map { room.live($0) && !$0.ear.micOff && !$0.ear.talk.isEmpty } ?? false,
                            "calling": p.map { calls.contains($0.peer) } ?? false, "muted": p?.ear.micOff ?? false,
                            "ping": p.flatMap { room.live($0) ? $0.rtt : nil } ?? -1,
                            "talk": talking(key(s)), "listen": room.mac.row(key(s)).on, "volume": Int(room.mac.row(key(s)).vol)]
                }]
    }

    /// Only for tests: HongMix started with HONGMIX_INTERCOM_TEST=1 in its environment. Read once.
    static let testing = ProcessInfo.processInfo.environment["HONGMIX_INTERCOM_TEST"] == "1"
    /// API TestIntercom, this Mac only (INTERCOM-PROTOCOL.md, tests/intercom). Not for users: links hold secrets.
    func test(_ value: String) -> String {
        let i = value.firstIndex(of: ":") ?? value.endIndex
        let what = value[..<i].lowercased(), arg = i < value.endIndex ? String(value[value.index(after: i)...]) : ""
        guard Self.testing else { return "Unknown function" }
        switch what {
        case "relay": relayOnly = arg == "on"; restart()
        case "stall": DispatchQueue.main.async { Thread.sleep(forTimeInterval: min(5, Double(arg) ?? 0)) }      // the window stands still
        case "lab": labHost = arg.isEmpty || arg == "off" ? nil : arg; restart()
        case "sdk": sdkFile = arg.isEmpty || arg == "off" ? nil : URL(fileURLWithPath: arg); restart()
        case "page":                             // local = the copy this Mac serves, for browsers on this Mac
            if arg == "local" { guard let s = server else { return "start the intercom first" }; testPage = s.localPage }
            else { testPage = arg.isEmpty || arg == "off" ? nil : arg }
        case "fixed": testBase = arg.isEmpty || arg == "off" ? nil : arg; fixedOK = false; checkFixed()
        case "tunnel": IntercomTunnel.useForTests(URL(fileURLWithPath: arg)); newAddress()       // the helper, before it is in the app
        case "link":
            if arg == "open" { return link(.crew) }
            if arg == "director" { return link(.director) }
            guard let n = Int(arg), let s = room.doc.seats.first(where: { $0.number == n }) else { return "no such seat" }
            return link(.seat(s.id))
        case "inputs": return "\(addFromInputs())"
        case "demo":
            if arg == "off" { stopDemoCrew() }
            else if let engine { startDemoCrew(engine.inputs.prefix(4).enumerated().map { ($0.offset + 1, IntercomDoc.clean($0.element.name), "", $0.element.id) }) }
        case "sound": soundPage(arg == "on"); audio.devicesChanged()      // the sound page without its window; again after a changed setting
        case "state":
            var s = apiState
            s["hub"] = hub.rawValue; s["page"] = "\(tunnel.state)"; s["fixedPage"] = onFixedPage; s["fixedOK"] = fixedOK; s["pictureHeight"] = pictureNow.step.height; s["pictureKbps"] = pictureNow.step.kbps; s["pictureClock"] = picture?.clock ?? -1; s["relayOnly"] = relayOnly; s["addressShown"] = addressShown.map { "\($0)" } ?? "?"; s["copyingStream"] = picture?.copying ?? false
            s["relayHost"] = relayHost; s["relayMs"] = relayMs
            s["direct"] = doorState.rawValue; s["directWays"] = doorIDs.count; s["directOpened"] = doorCount
            s["micProblem"] = audio.micProblem ?? ""; s["outProblem"] = audio.outProblem ?? ""; s["level"] = level
            s["people"] = room.connected.map { p -> [String: Any] in
                ["number": room.seat(p.seat)?.number ?? 0, "path": p.path, "ping": p.rtt ?? -1, "picture": p.picture, "entered": p.entered,
                 "micOK": p.micOK, "away": p.away, "talk": p.ear.talk.sorted(), "hears": room.speaking(to: p.peer).count]
            }
            return (try? JSONSerialization.data(withJSONObject: s, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        default: return "Value=state|relay:on|lab:<ws>|sdk:<file>|page:local|tunnel:<file>|link:<number>|inputs|demo:on"
        }
        return "ok"
    }

    /// The app quits.
    func shutdown() { stop(); tunnel.stop(); doors.stop(wait: true); atem.stop(); tsl.stop() }
}
