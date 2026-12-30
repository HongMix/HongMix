import Foundation
import Network
import CryptoKit
import AppKit
import SystemConfiguration

/// This Mac runs as a satellite: the main window shows SatelliteWindow, the own project is not opened or saved
/// (ProjectFile.autosaveURL). Fixed while HongMix runs; switching restarts it.
enum SatelliteMode {
    static let key = "satelliteMode"
    static let active = UserDefaults.standard.bool(forKey: key)
    /// Set by `restart`, stored only when HongMix really quits (the quit question can be cancelled).
    static var next: Bool?

    static func restart(as satellite: Bool) { next = satellite; ProjectIO.requestRestart() }
    static func commit() { if let n = next { UserDefaults.standard.set(n, forKey: key) } }

    static var computerName: String { (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac" }
}

/// One line-based connection, on the main queue (a few small messages a second).
@MainActor final class SatConnection {
    let c: NWConnection
    let nonce = SatelliteLink.random(16)
    let mine = Curve25519.KeyAgreement.PrivateKey()
    let opened = Date()
    var nonces = ""                   // host's + satellite's
    var satellite: String?            // signed in as
    var webKey = ""                   // opens the pages (SatelliteWeb) while this connection lives
    private(set) var heard = Date()
    private var buffer = Data()
    private var closed = false
    var onMessage: ((SatMessage) -> Void)?
    var onClose: (() -> Void)?

    init(_ c: NWConnection) { self.c = c }

    static var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        tcp.connectionDropTime = 10
        return NWParameters(tls: nil, tcp: tcp)
    }

    func start() {
        c.stateUpdateHandler = { [weak self] s in
            MainActor.assumeIsolated {
                switch s {
                case .failed, .cancelled: self?.close()
                case .waiting: self?.close()          // no route or refused: the client tries again by itself
                default: break
                }
            }
        }
        c.start(queue: .main)
        read()
    }

    private func read() {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] d, _, done, err in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                if let d {
                    self.buffer.append(d)
                    guard let ms = SatMessage.take(&self.buffer) else { self.close(); return }
                    if !ms.isEmpty { self.heard = Date() }
                    for m in ms where !self.closed { self.onMessage?(m) }
                }
                if done || err != nil { self.close() } else if !self.closed { self.read() }
            }
        }
    }

    func send(_ m: SatMessage, thenClose: Bool = false) {
        c.send(content: m.line, completion: .contentProcessed { [weak self] _ in
            if thenClose { MainActor.assumeIsolated { self?.close() } }
        })
    }

    func close() {
        guard !closed else { return }
        closed = true
        c.cancel()
        let f = onClose
        onMessage = nil; onClose = nil
        f?()
    }

    /// This Mac's IPv4 address on the network the other side came in on: a page address can't have the "%en0" of a
    /// link-local IPv6 one, which is what Bonjour often picks.
    lazy var myIPv4: String? = {
        guard case .hostPort(let h, _)? = c.currentPath?.localEndpoint else { return nil }
        if case .ipv4(let a) = h { return "\(a)".split(separator: "%").first.map(String.init) }
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        func text(_ p: ifaddrs) -> String? {
            guard let sa = p.ifa_addr else { return nil }
            var b = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            return getnameinfo(sa, socklen_t(sa.pointee.sa_len), &b, socklen_t(b.count), nil, 0, NI_NUMERICHOST) == 0 ? String(cString: b) : nil
        }
        let all = Array(sequence(first: list, next: { $0?.pointee.ifa_next }).compactMap { $0?.pointee })
        let mine = "\(h)".replacingOccurrences(of: "::ffff:", with: "")
        guard let on = all.first(where: { text($0) == mine }) ?? all.first(where: { text($0)?.split(separator: "%").first == mine.split(separator: "%").first }) else { return nil }
        let name = String(cString: on.ifa_name)
        return all.first { $0.ifa_addr?.pointee.sa_family == UInt8(AF_INET) && String(cString: $0.ifa_name) == name }.flatMap(text)
    }()

    /// Other side's IP address, without the interface ("fe80::1%en0").
    var address: String? {
        guard case .hostPort(let h, _)? = c.currentPath?.remoteEndpoint else { return nil }
        return "\(h)".split(separator: "%").first.map(String.init)
    }
}

// MARK: - The Mac that runs the show

/// Lets satellites in, tells them what they need to know, and says which of their items may go into Video Cue.
/// Off until it is turned on in Tools › Satellites. A satellite can't switch, change or stop anything here.
@MainActor final class SatelliteHost: ObservableObject {
    static let shared = SatelliteHost()
    private static let enabledKey = "satelliteHost", listKey = "satelliteList", itemsKey = "satelliteItems"

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: enabledKey)
    @Published private(set) var book: SatBook {
        didSet { if book.list != oldValue.list { UserDefaults.standard.set(try? JSONEncoder().encode(book.list), forKey: Self.listKey) } }
    }
    /// Signed-in satellites, and since when the others are gone.
    @Published private(set) var online: Set<String> = []
    @Published private(set) var gone: [String: Date] = [:]
    @Published private(set) var problem = ""

    private weak var engine: SwitcherEngine?
    private var listener: NWListener?
    private var connections: [SatConnection] = []
    private var timer: Timer?
    private var program: OutputChannel?
    private let web: HTTPAPIServer = { let s = HTTPAPIServer(); s.satellites = true; return s }()
    private var webPort: UInt16 = SatelliteLink.webPort
    /// Item files dealt with (name → in Video Cue), kept so that one is never taken in twice.
    private var items = UserDefaults.standard.dictionary(forKey: itemsKey) as? [String: Bool] ?? [:]

    private init() {
        let d = UserDefaults.standard.data(forKey: Self.listKey)
        book = SatBook(list: d.flatMap { try? JSONDecoder().decode([Satellite].self, from: $0) } ?? [])
    }

    func start(_ e: SwitcherEngine) {
        engine = e
        if enabled { open() }
    }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { open() } else { shut() }
    }

    private func open() {
        guard listener == nil, engine != nil else { return }
        let port = UserDefaults.standard.integer(forKey: "satellitePort")        // tests: two copies on one Mac
        let p = SatConnection.parameters
        p.allowLocalEndpointReuse = true
        guard let nw = NWEndpoint.Port(rawValue: UInt16(exactly: port).flatMap { $0 > 0 ? $0 : nil } ?? SatelliteLink.port),
              let l = try? NWListener(using: p, on: nw) else { problem = Lf("포트 %@을(를) 열 수 없습니다.", "\(SatelliteLink.port)"); return }
        l.service = NWListener.Service(name: SatelliteMode.computerName, type: SatelliteLink.service)
        l.newConnectionHandler = { [weak self] c in MainActor.assumeIsolated { self?.accept(c) } }
        l.stateUpdateHandler = { [weak self] s in
            MainActor.assumeIsolated {
                guard let self, self.listener === l else { return }
                if case .failed(let e) = s {
                    AppLog.error("Satellites: \(e)")
                    self.problem = Lf("포트 %@을(를) 열 수 없습니다.", "\(nw)")
                    l.cancel(); self.listener = nil           // the timer tries again
                } else if case .ready = s { self.problem = "" }
            }
        }
        listener = l
        l.start(queue: .main)
        web.engine = engine
        webPort = nw.rawValue - 1
        if !web.isRunning, !web.start(port: webPort) { AppLog.error("Satellites: port \(webPort) for the pages could not be opened") }
        if timer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func shut() {
        timer?.invalidate(); timer = nil
        listener?.cancel(); listener = nil
        web.stop()
        for c in connections { c.close() }
        book.code = nil
        problem = ""
        if let o = program { engine?.removeRemoteOutput(o); program = nil }
    }

    func newCode() { book.code = .new(now: Date()) }

    func setPaused(_ id: String, _ on: Bool) {
        guard let i = book.list.firstIndex(where: { $0.id == id }) else { return }
        book.list[i].paused = on
        tick()
    }

    func set(_ id: String, _ t: SatTool, _ on: Bool) { change(id) { $0.set(t, on) } }
    func setOperate(_ id: String, _ on: Bool) { change(id) { $0.operate = on } }
    private func change(_ id: String, _ f: (inout Satellite) -> Void) {
        guard let i = book.list.firstIndex(where: { $0.id == id }) else { return }
        f(&book.list[i])
        tick()
    }

    /// Who opens a page: only a satellite that is signed in now.
    func satellite(webKey k: String?) -> Satellite? {
        guard enabled, let c = connections.first(where: { $0.satellite != nil && TalentAccess.keyMatches(k, token: $0.webKey) }) else { return nil }
        return book.list.first { $0.id == c.satellite }
    }

    func remove(_ id: String) {
        book.list.removeAll { $0.id == id }
        gone[id] = nil
        for c in connections where c.satellite == id { c.send(SatMessage(t: "no", why: SatRefusal.unknown.rawValue), thenClose: true) }
    }

    private func accept(_ nw: NWConnection) {
        guard connections.count < 16 else { nw.cancel(); return }
        let c = SatConnection(nw)
        connections.append(c)
        c.onClose = { [weak self, weak c] in
            guard let self, let c else { return }
            self.connections.removeAll { $0 === c }
            if let id = c.satellite, !self.connections.contains(where: { $0.satellite == id }) {
                self.online.remove(id)
                if let s = self.book.list.first(where: { $0.id == id }) {
                    self.gone[id] = Date()
                    AppLog.info("Satellite \(s.name): gone")
                }
            }
        }
        c.onMessage = { [weak self, weak c] m in if let self, let c { self.got(m, c) } }
        c.start()
    }

    private func got(_ m: SatMessage, _ c: SatConnection) {
        guard c.satellite == nil else { return }          // signed in: only its "ping" (SatConnection.heard)
        if m.t == "hello", c.nonces.isEmpty {
            guard m.v == SatelliteLink.version else { refuse(c, .version); return }
            c.nonces = c.nonce + "|" + (m.nonce ?? "")
            c.send(SatMessage(t: "hello", v: SatelliteLink.version, name: SatelliteMode.computerName, nonce: c.nonce,
                              pub: c.mine.publicKey.rawRepresentation.base64EncodedString()))
            return
        }
        guard !c.nonces.isEmpty else { c.close(); return }
        switch book.answer(m, mine: c.mine, nonces: c.nonces, now: Date()) {
        case .no(let why): refuse(c, why)
        case .yes(let s, let ok):
            for old in connections where old.satellite == s.id { old.satellite = nil; old.close() }     // came back before we saw it leave
            c.satellite = s.id
            c.webKey = SatAuth.webKey(s.key, c.nonces)
            online.insert(s.id); gone[s.id] = nil
            c.send(ok)
            AppLog.info("Satellite \(s.name): connected")
            showProgram()
            tick()
        }
    }

    private func refuse(_ c: SatConnection, _ why: SatRefusal) { c.send(SatMessage(t: "no", v: SatelliteLink.version, why: why.rawValue), thenClose: true) }

    /// Program over NDI, outside the project's outputs, from the first satellite until satellites are turned off.
    private func showProgram() {
        guard program == nil, let engine else { return }
        var c = OutputConfig.defaultConfig(kind: .ndi)
        c.name = "NDI Satellite"
        let key = "satelliteProgramName"
        c.ndiName = UserDefaults.standard.string(forKey: key) ?? SatelliteLink.newProgramName()
        UserDefaults.standard.set(c.ndiName, forKey: key)
        c.source = .program
        let o = engine.addRemoteOutput(c)
        if let e = engine.startOutput(o) { problem = e; engine.removeRemoteOutput(o); return }
        program = o
    }

    private func tick() {
        guard let engine else { return }
        if listener == nil { open() }
        let now = Date()
        if let c = book.code, !c.valid(now) { book.code = nil }
        for c in connections {
            if now.timeIntervalSince(c.heard) > 7 || (c.satellite == nil && now.timeIntervalSince(c.opened) > 10) { c.close() }
        }
        let recs = engine.outputs.filter { $0.config.kind == .record && $0.running && !$0.lastFile.isEmpty }
        var st = SatHostState()
        st.recording = recs.compactMap(\.uptime).max()
        st.live = engine.outputs.contains { $0.config.kind == .stream && $0.running }
        st.program = program.flatMap { $0.running ? $0.config.ndiName : nil }
        st.files = recs.map { ($0.lastFile as NSString).lastPathComponent }
        for c in connections {
            guard let id = c.satellite, let s = book.list.first(where: { $0.id == id }) else { continue }
            var mine = st
            mine.paused = s.paused
            mine.tools = s.can.map(\.rawValue)
            mine.operate = s.operates
            mine.web = (c.myIPv4 ?? HTTPAPIServer.localIPAddress()).map { "\($0):\(webPort)" }
            mine.items = Dictionary(uniqueKeysWithValues: items.filter { $0.key.contains(Self.tag(id)) }.sorted { $0.key > $1.key }.prefix(50).map { ($0.key, $0.value) })
            c.send(SatMessage(t: "state", name: s.name, state: mine))
        }
    }

    // MARK: their items (ClipStudio.receive)

    nonisolated static func tag(_ id: String) -> String { "-" + id.prefix(8) + "." }

    func result(_ file: String) -> Bool? { items[file] }
    func note(_ file: String, taken: Bool) {
        items[file] = taken
        if items.count > 400 { for k in items.keys.sorted().prefix(items.count - 300) { items[k] = nil } }      // names begin with the time
        UserDefaults.standard.set(items, forKey: Self.itemsKey)
    }
}

// MARK: - The satellite

@MainActor final class SatelliteClient: ObservableObject {
    static let shared = SatelliteClient()
    private static let savedKey = "satelliteHostPaired", nameKey = "satelliteName", folderKey = "satelliteFolder"

    /// The host this Mac is paired with.
    struct Paired: Codable { var address: String; var bonjour: Bool; var host: String; var id: String; var key: String }
    enum ItemState { case exporting, sending, sent, received, refused, failed }
    struct Item: Identifiable { let id: String; let name: String; var state: ItemState }

    @Published private(set) var paired: Paired?
    @Published private(set) var connected = false
    @Published private(set) var pairing = false
    @Published private(set) var message = ""
    /// Last known; stays when the connection drops.
    @Published private(set) var state = SatHostState()
    @Published private(set) var hosts: [String] = []
    @Published private(set) var program: InputSource?
    /// The running recording as this Mac sees it (shared folder), nil = not found.
    @Published private(set) var recording: URL?
    /// What was sent to the host since the start, newest first.
    @Published private(set) var items: [Item] = []
    var name: String {
        get { UserDefaults.standard.string(forKey: Self.nameKey) ?? SatelliteMode.computerName }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: Self.nameKey) }
    }

    /// The tool on screen.
    @Published var tool = SatTool.clip
    @Published private(set) var webKey = ""
    var tools: [SatTool] { state.tools.map { t in SatTool.allCases.filter { t.contains($0.rawValue) } } ?? [.clip] }
    /// The host's page for a tool. Changes with every connection and with the rights, so that the page loads again.
    func page(_ t: SatTool) -> URL? {
        guard let p = t.page, let w = state.web, !webKey.isEmpty else { return nil }
        return URL(string: "http://\(w)\(p)?key=\(webKey)")
    }

    private weak var engine: SwitcherEngine?
    private var connection: SatConnection?
    private var target: (address: String, bonjour: Bool, code: String?)?
    private var hostName = "", key = "", signedIn = false
    private var browser: NWBrowser?
    private var timer: Timer?
    private var ticks = 0, retryAt = Date.distantPast, pairSince = Date.distantPast
    private var searching = false, scanning = false
    private let io = DispatchQueue(label: "satellite.io", qos: .utility)        // a share can hang

    private init() {
        paired = UserDefaults.standard.data(forKey: Self.savedKey).flatMap { try? JSONDecoder().decode(Paired.self, from: $0) }
    }

    func start(_ e: SwitcherEngine) {
        engine = e
        // nothing of this Mac's own sound set-up plays here: Program is heard on Headphones only, when asked
        e.audioMixer.setOutputRoutes([AudioOutputRoute](repeating: AudioOutputRoute(), count: 9))
        if paired == nil { browse() }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    private func browse() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: SatelliteLink.service, domain: nil), using: NWParameters())
        b.browseResultsChangedHandler = { [weak self] found, _ in
            let names = found.compactMap { r -> String? in if case .service(let n, _, _, _) = r.endpoint { return n }; return nil }
            MainActor.assumeIsolated { self?.hosts = Set(names).sorted() }
        }
        b.start(queue: .main)
        browser = b
    }

    // MARK: connection

    func pair(_ address: String, bonjour: Bool, code: String) {
        connection?.close()
        target = (address, bonjour, code)
        pairing = true; message = ""; pairSince = Date()
        connect()
    }

    /// Forget the host (its list keeps this satellite until it is removed there).
    func unpair() {
        paired = nil
        UserDefaults.standard.removeObject(forKey: Self.savedKey)
        connection?.close()
        state = SatHostState(); recording = nil
        if let p = program { engine?.removeInput(p); program = nil }
        engine?.monitorOn = false
        browse()
    }

    private func connect() {
        guard connection == nil else { return }
        let to: (address: String, bonjour: Bool)
        if let t = target { to = (t.address, t.bonjour) } else if let p = paired { to = (p.address, p.bonjour) } else { return }
        let endpoint: NWEndpoint
        if to.bonjour { endpoint = .service(name: to.address, type: SatelliteLink.service, domain: "local.", interface: nil) } else {
            let parts = to.address.split(separator: ":")          // tests: another port
            let port = parts.count == 2 ? UInt16(parts[1]) ?? SatelliteLink.port : SatelliteLink.port
            endpoint = .hostPort(host: NWEndpoint.Host(parts.count == 2 ? String(parts[0]) : to.address), port: NWEndpoint.Port(rawValue: port)!)
        }
        let c = SatConnection(NWConnection(to: endpoint, using: SatConnection.parameters))
        connection = c
        signedIn = false
        c.onMessage = { [weak self, weak c] m in if let self, let c { self.got(m, c) } }
        c.onClose = { [weak self, weak c] in
            guard let self, let c, self.connection === c else { return }
            self.connection = nil
            self.retryAt = Date().addingTimeInterval(2)
            if self.connected { self.connected = false; AppLog.info("Satellite: connection to the host lost") }
            if self.pairing, Date().timeIntervalSince(self.pairSince) < 6 {          // the first try can fail while macOS lets us onto the network
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if self.pairing { self.connect() } }
            } else if self.pairing { self.failed(L("이 맥에 연결할 수 없습니다. 주소와 네트워크를 확인하세요.")) }
        }
        c.start()
        c.send(SatMessage(t: "hello", v: SatelliteLink.version, nonce: c.nonce))
    }

    private func failed(_ text: String) {
        pairing = false; target = nil
        message = text
        connection?.close()
    }

    private func got(_ m: SatMessage, _ c: SatConnection) {
        switch m.t {
        case "hello" where c.nonces.isEmpty:
            guard m.v == SatelliteLink.version, let n = m.nonce else { return refused(.version) }
            c.nonces = n + "|" + c.nonce
            hostName = m.name ?? ""
            if let t = target {
                guard let k = SatAuth.key(mine: c.mine, theirs: m.pub ?? "", code: t.code ?? "", nonces: c.nonces) else { c.close(); return }
                key = k
                c.send(SatMessage(t: "pair", name: name, pub: c.mine.publicKey.rawRepresentation.base64EncodedString(), mac: SatAuth.proof(k, "pair" + c.nonces)))
            } else if let p = paired {
                key = p.key
                c.send(SatMessage(t: "auth", name: name, id: p.id, mac: SatAuth.proof(key, "auth" + c.nonces)))
            }
        case "ok" where !signedIn:
            guard let id = m.id, !key.isEmpty, SatAuth.check(m.mac, key, "ok" + c.nonces) else { c.close(); return }
            signedIn = true
            webKey = SatAuth.webKey(key, c.nonces)
            if let t = target {
                paired = Paired(address: t.address, bonjour: t.bonjour, host: hostName, id: id, key: key)
                UserDefaults.standard.set(try? JSONEncoder().encode(paired), forKey: Self.savedKey)
                target = nil; pairing = false
                browser?.cancel(); browser = nil
            }
            connected = true; message = ""
            AppLog.info("Satellite: connected to \(hostName)")
            if let a = c.address {          // NDI finds the host too when the network blocks its discovery
                let ips = [UserDefaults.standard.string(forKey: "ndiExtraIPs") ?? "", a].filter { !$0.isEmpty }.joined(separator: ",")
                io.async { mc_ndi_set_extra_ips(ips) }        // waits for a search that runs
            }
        case "state" where signedIn:
            guard let s = m.state else { return }
            if s != state { state = s }
            for i in items.indices where items[i].state == .sent {
                if let ok = s.items[items[i].id] { items[i].state = ok ? .received : .refused }
            }
        case "no": refused(SatRefusal(rawValue: m.why ?? "") ?? .unknown)
        default: break
        }
    }

    private func refused(_ why: SatRefusal) {
        switch why {
        case .version: failed(L("두 맥의 HongMix 버전이 다릅니다. 두 맥에 같은 버전을 설치하세요."))
        case .code: failed(L("코드가 틀렸습니다."))
        case .expired: failed(L("코드가 만료되었습니다. 진행 맥에서 새 코드를 만드세요."))
        case .full: failed(Lf("위성이 이미 %@대 있습니다. 진행 맥에서 하나를 삭제하세요.", "\(SatelliteLink.maxSatellites)"))
        case .unknown:
            failed(L("진행 맥에서 이 위성이 삭제되었습니다. 다시 연결하려면 새 코드가 필요합니다."))
            unpair()
        }
    }

    private func tick() {
        ticks += 1
        let now = Date()
        if let c = connection {
            if now.timeIntervalSince(c.heard) > 7 { c.close() }
            else if connected, ticks % 2 == 0 { c.send(SatMessage(t: "ping")) }
        } else if paired != nil, target == nil, now >= retryAt { connect() }
        if connected, let n = state.program, ticks % 3 == 0, program?.config.ndiSource.hasSuffix("(\(n))") != true { findProgram(n) }
        if ticks % 4 == 0 { findRecording() }
    }

    var hostAddress: String? { connection?.address }

    // MARK: Program

    private func findProgram(_ name: String) {
        guard !searching else { return }
        searching = true
        io.async { [weak self] in
            var buf = [CChar](repeating: 0, count: 16384)
            _ = mc_ndi_list_sources(&buf, Int32(buf.count), 1500)
            let src = SatelliteLink.programSource(String(cString: buf).split(separator: "\n").map(String.init), name: name)
            DispatchQueue.main.async {
                guard let self else { return }
                self.searching = false
                guard let src, let e = self.engine, self.paired != nil else { return }
                if let old = self.program { e.removeInput(old) }
                var c = InputConfig(kind: .ndi, name: "Program")
                c.ndiSource = src
                c.ndiLowBandwidth = true            // the small picture: light on the network
                c.volume = 1
                e.addInput(c)
                self.program = e.inputs.last
                if let id = self.program?.id { e.cutDirect(id) }
            }
        }
    }

    // MARK: the recording in the shared folder

    /// The host's running recording, by name: in the folder found before or picked, a mounted volume, or one folder below.
    private func findRecording() {
        guard !scanning, let file = state.files.first else { return }
        scanning = true
        let known = [recording?.deletingLastPathComponent().path, UserDefaults.standard.string(forKey: Self.folderKey)].compactMap { $0 }
        io.async { [weak self] in
            let fm = FileManager.default
            func below(_ d: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: d)) ?? []).filter { !$0.hasPrefix(".") }.map { d + "/" + $0 } }
            func hit(_ ds: [String]) -> String? { ds.first { fm.fileExists(atPath: $0 + "/" + file) } }
            // the start disk's own link in /Volumes is not a share
            let volumes = below("/Volumes").filter { (try? fm.destinationOfSymbolicLink(atPath: $0)) == nil }
            let dir = hit(known) ?? hit(volumes) ?? hit(volumes.flatMap(below))
            DispatchQueue.main.async {
                guard let self else { return }
                self.scanning = false
                let u = dir.map { URL(fileURLWithPath: $0).appendingPathComponent(file) }
                if self.recording != u { self.recording = u }
                if let u, ClipStudio.shared.url == nil { ClipStudio.shared.open(u) }
            }
        }
    }

    func pickFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.directoryURL = URL(fileURLWithPath: "/Volumes")
        p.message = L("진행 맥이 녹화하는 공유 폴더를 고르세요.")
        p.begin { r in
            guard r == .OK, let u = p.url else { return }
            MainActor.assumeIsolated { UserDefaults.standard.set(u.path, forKey: Self.folderKey); self.findRecording() }
        }
    }

    /// Finder's own window to connect to the host's shared folders.
    func connectShare() {
        if let a = hostAddress, let u = URL(string: a.contains(":") ? "smb://[\(a)]" : "smb://\(a)") { NSWorkspace.shared.open(u) }
    }

    /// Still being recorded, also when the network is down and the file seems to stand still.
    func stillRecording(_ u: URL) -> Bool { state.files.contains(u.lastPathComponent) }

    // MARK: items for the host

    /// A new item on its way; the answer is its file name.
    func begin(_ name: String) -> String {
        let f = "\(Int(Date().timeIntervalSince1970 * 1000))" + SatelliteHost.tag(paired?.id ?? "") + ClipItemFile.ext
        items.insert(Item(id: f, name: name, state: .exporting), at: 0)
        return f
    }
    func set(_ file: String, _ s: ItemState) { if let i = items.firstIndex(where: { $0.id == file }) { items[i].state = s } }

    /// Writes the item file next to its clips; tries again until the folder is back.
    func deliver(_ item: ClipItemFile, as file: String, in folder: URL) {
        guard let p = paired, let d = try? JSONEncoder().encode(item.signed(id: p.id, key: p.key)) else { set(file, .failed); return }
        set(file, .sending)
        let u = folder.appendingPathComponent(file)
        Task.detached(priority: .utility) { [weak self] in
            while (try? d.write(to: u, options: .atomic)) == nil { try? await Task.sleep(nanoseconds: 3_000_000_000) }
            await MainActor.run { self?.set(file, .sent) }
        }
    }

    // MARK: test hooks (SatelliteTest)

    func test(_ v: String) {
        let a = v.split(separator: "=", maxSplits: 1).map(String.init)
        switch a.first ?? "" {
        case "pair": let p = (a.last ?? "").split(separator: ",").map(String.init); if p.count == 2 { pair(p[0], bonjour: false, code: p[1]) }
        case "unpair": unpair()
        case "folder": UserDefaults.standard.set(a.last, forKey: Self.folderKey); findRecording()
        case "listen": engine?.monitorOn.toggle()
        case "drop": connection?.close()
        case "tool": if let t = SatTool(rawValue: a.last ?? "") { tool = t }
        default: break
        }
    }
    var summary: String {
        "satellite paired=\(paired != nil) connected=\(connected) msg=\(message) hosts=\(hosts.joined(separator: "|")) rec=\(state.recording.map { "\(Int($0))" } ?? "-") paused=\(state.paused) "
            + "tools=\(tools.map(\.rawValue).joined(separator: "+")) operate=\(state.operate ?? false) page=\(page(tool)?.absoluteString ?? "-") "
            + "ndi=\(state.program ?? "-") program=\(program.map { "\($0.name)/\($0.video.frameCount)" } ?? "-") listen=\(engine?.monitorOn ?? false) file=\(recording?.path ?? "-") items=\(items.map { "\($0.name):\($0.state)" }.joined(separator: "|"))"
    }
}

extension SatelliteHost {
    func test(_ v: String) {
        let a = v.split(separator: "=", maxSplits: 1).map(String.init)
        let id = book.list.first { $0.name == a.last }?.id ?? ""
        switch a.first ?? "" {
        case "on": setEnabled(true)
        case "off": setEnabled(false)
        case "code": newCode()
        case "pause": setPaused(id, true)
        case "resume": setPaused(id, false)
        case "remove": remove(id)
        case "tools":           // name:stats+mixer
            let p = (a.last ?? "").split(separator: ":").map(String.init)
            if p.count == 2, let s = book.list.first(where: { $0.name == p[0] }) { change(s.id) { $0.tools = p[1].split(separator: "+").map(String.init) } }
        case "operate": setOperate(id, true)
        case "look": setOperate(id, false)
        default: break
        }
    }
    var summary: String {
        "host on=\(enabled) code=\(book.code?.code ?? "-") problem=\(problem) list=\(book.list.map { "\($0.name):\(online.contains($0.id) ? "online" : "gone")\($0.paused ? ":paused" : ""):\($0.can.map(\.rawValue).joined(separator: "+"))\($0.operates ? ":operate" : "")" }.joined(separator: "|"))"
    }
}
