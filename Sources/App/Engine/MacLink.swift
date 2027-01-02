import AppKit
import Combine
import SystemConfiguration

// Two copies of HongMix joined with a PIN (Tools › Mac Link). MacLinkAPI.swift says what the tools see of it.
//   MacLinkModel  pairing, encryption, messages (no sockets)      MacLinkNet   connections, both sides, on the link's queue
//   MacLinkFile   large files on their own connections            MacLink      this file: settings, tools, the main thread
// Pairing based on PR #162 by otiumvisuals.
//
// Off (default): no listener, no search, no timer. The long-term keys are kept in this Mac's settings like the SRT
// passphrases (SRTPresets says why not in the Keychain); never in a project, a log or the API.

/// Newest state and fast value per tool on the way to the main thread: a main thread that stands still finds one, not a
/// hundred. `epoch` changes with every connection, so nothing of an old one is shown after the new one's.
private final class LinkInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var state: [String: Data] = [:], fast: [String: Data] = [:], waiting = false, epoch = 0
    /// The epoch when somebody has to come for it, nil when somebody is on the way.
    func put(_ tool: String, _ d: Data, isFast: Bool) -> Int? {
        lock.lock(); defer { lock.unlock() }
        if isFast { fast[tool] = d } else { state[tool] = d }
        guard !waiting else { return nil }
        waiting = true
        return epoch
    }
    func take(_ e: Int) -> (state: [String: Data], fast: [String: Data])? {
        lock.lock(); defer { lock.unlock() }
        guard e == epoch else { return nil }
        defer { state = [:]; fast = [:]; waiting = false }
        return (state, fast)
    }
    func clear() { lock.lock(); state = [:]; fast = [:]; waiting = false; epoch += 1; lock.unlock() }
}

private final class LinkCount: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var zero: Bool { lock.lock(); defer { lock.unlock() }; return n == 0 }
    func add(_ d: Int) { lock.lock(); n += d; lock.unlock() }
}

/// Newest progress of a file, 10×/s at most.
private final class LinkFileFace: @unchecked Sendable {
    private let lock = NSLock()
    private var newest = LinkFileState(), waiting = false
    func put(_ s: LinkFileState, _ show: @escaping @MainActor (LinkFileState) -> Void) {
        lock.lock()
        newest = s
        let go = !waiting
        waiting = true
        lock.unlock()
        guard go else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (s.over ? 0 : 0.1)) { [self] in
            lock.lock(); let n = newest; waiting = false; lock.unlock()
            MainActor.assumeIsolated { show(n) }
        }
    }
}

@MainActor final class MacLink: ObservableObject, MacLinking, MacFileSending {
    static let shared = MacLink()
    enum Role: String { case off, main, sub }
    private static let roleKey = "macLinkRole", idKey = "macLinkID", bookKey = "macLinkSubs", mainKey = "macLinkMain", remoteKey = "macLinkRemote", portKey = "macLinkPort"

    @Published private(set) var role = Role.off
    @Published private(set) var connected = false
    /// What the window shows (holds keys: never into a log or the API).
    @Published private(set) var host = LinkHost.Snapshot()
    @Published private(set) var client = LinkClient.Snapshot()
    @Published private var remote: Set<MacTool> = []
    /// What the main Mac answered to a command that asked for no answer; gone after 5 s.
    @Published private(set) var notes: [MacTool: String] = [:]
    /// Sub Mac: the network connection ("en0") in use, nil = not connected.
    var onInterface: ((String?) -> Void)?
    /// While macCommand runs: the id of the sub Mac it came from.
    private(set) var commandFrom: String?

    private let q = DispatchQueue(label: "maclink", qos: .userInitiated)
    private var hostNet: LinkHost?, clientNet: LinkClient?
    private var hosts: [MacTool: MacToolHost] = [:], mirrors: [MacTool: MacToolMirror] = [:]
    /// Mirrors that have been told "up" and got a state from this connection.
    private var told: Set<MacTool> = []
    private var mediaWanted = false
    private var timer: Timer?, beat = 0
    private let encoding = LinkCount()
    private var tooLarge: Set<MacTool> = []
    private var clock = LinkClock()
    private var takers: [String: (folder: (String, Int64, String) -> URL?, got: (URL, String) -> Void)] = [:]
    private var wake: NSObjectProtocol?
    private var noteCount = 0

    /// Tests: HongMix was started with HONGMIX_MACLINK_TEST=1. Then only this Mac is listened to and nothing is announced;
    /// 2 = the hooks with the normal network.
    static let testing = ProcessInfo.processInfo.environment["HONGMIX_MACLINK_TEST"]

    private init() {
        let d = UserDefaults.standard
        host.subs = d.data(forKey: Self.bookKey).flatMap { try? JSONDecoder().decode([LinkSub].self, from: $0) } ?? []
        client.main = d.data(forKey: Self.mainKey).flatMap { try? JSONDecoder().decode(LinkMain.self, from: $0) }
        remote = Set((d.stringArray(forKey: Self.remoteKey) ?? []).compactMap(MacTool.init(rawValue:)))
        role = d.string(forKey: Self.roleKey).flatMap(Role.init(rawValue:)) ?? .off
    }

    /// Once, when the project is open.
    func start() { if role != .off, hostNet == nil, clientNet == nil { open() } }

    func setRole(_ r: Role) {
        guard r != role else { return }
        shut()
        role = r
        UserDefaults.standard.set(r.rawValue, forKey: Self.roleKey)
        AppLog.info("Mac link: \(r.rawValue)")
        if r != .off { open() }
        if r == .main, host.subs.isEmpty { newPin() }
    }

    private var identity: LinkIdentity {
        let d = UserDefaults.standard
        let id = d.string(forKey: Self.idKey).flatMap { UUID(uuidString: $0) }?.uuidString ?? UUID().uuidString
        d.set(id, forKey: Self.idKey)
        return LinkIdentity(id: id, name: MacLinkProto.cleanName(SCDynamicStoreCopyComputerName(nil, nil) as String?, or: "Mac"), app: AppInfo.version)
    }

    private func open() {
        let quiet = Self.testing == "1"
        if role == .main {
            let h = LinkHost(identity, subs: host.subs, queue: q)
            hostNet = h
            h.onChange = { [weak self, weak h] s in DispatchQueue.main.async { MainActor.assumeIsolated { if let self, let h, self.hostNet === h { self.show(s) } } } }
            h.onCommand = { [weak self] c in DispatchQueue.main.async { MainActor.assumeIsolated { self?.run(c) } } }
            wire(h.files)
            let p = UInt16(exactly: UserDefaults.standard.integer(forKey: Self.portKey)).flatMap { $0 > 0 ? $0 : nil } ?? MacLinkProto.port
            q.async { h.start(port: p, advertise: !quiet, loopback: quiet) }
        } else {
            let c = LinkClient(identity, main: client.main, queue: q), box = LinkInbox()
            clientNet = c
            c.onChange = { [weak self, weak c] s in
                if !s.up { box.clear() }            // here, on the link's queue: before anything of the next connection comes in
                DispatchQueue.main.async { MainActor.assumeIsolated { if let self, let c, self.clientNet === c { self.show(s) } } }
            }
            c.onUpdate = { [weak self, weak c] t, d, f in
                guard let e = box.put(t, d, isFast: f) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { if let self, let c, self.clientNet === c, let n = box.take(e) { self.apply(n.state, n.fast) } } }
            }
            c.onClock = { [weak self, weak c] k in DispatchQueue.main.async { MainActor.assumeIsolated { if let self, let c, self.clientNet === c { self.clock = k } } } }
            wire(c.files)
            let use = used
            q.async { c.use(use); c.start(browse: !quiet) }
            wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [q, weak c] _ in q.async { c?.kick() } }
        }
    }

    private func shut() {
        if let h = hostNet { q.async { h.stop() } }
        if let c = clientNet { q.async { c.stop() } }
        hostNet = nil; clientNet = nil
        timer?.invalidate(); timer = nil
        if let w = wake { NSWorkspace.shared.notificationCenter.removeObserver(w); wake = nil }
        let subs = host.subs, main = client.main
        host = .init(); host.subs = subs
        client = .init(); client.main = main
        connected = false; clock = LinkClock(); notes = [:]
        tell()
    }

    // MARK: this Mac is the main Mac

    private func show(_ s: LinkHost.Snapshot) {
        let old = host
        host = s
        if s.subs != old.subs { UserDefaults.standard.set(try? JSONEncoder().encode(s.subs), forKey: Self.bookKey) }
        for (id, _) in s.online where old.online[id] == nil { AppLog.info("Mac link: \(name(of: id)) connected") }
        for (id, _) in old.online where s.online[id] == nil { AppLog.info("Mac link: \(old.subs.first { $0.id == id }?.name ?? "?") gone") }
        if s.port != old.port, let p = s.port { AppLog.info("Mac link: listening on port \(p)") }
        if s.wanted.isEmpty { timer?.invalidate(); timer = nil; tooLarge = [] } else if timer == nil {
            let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            t.tolerance = 0.01
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }
    private func name(of id: String) -> String { host.subs.first { $0.id == id }?.name ?? "?" }

    /// 20×/s, only while a sub Mac operates something: reads the values here, everything else on the link's queue.
    private func tick() {
        guard let net = hostNet, encoding.zero else { return }        // the last ones are still being written: skip, never pile up
        beat &+= 1
        for t in MacTool.allCases where host.wanted.contains(t.rawValue) {
            guard let h = hosts[t] else { continue }
            if beat % 2 == 0 { publish(t, h.macState(), fast: false, net) }
            if let f = h.macFast() { publish(t, f, fast: true, net) }
        }
    }
    private func publish(_ t: MacTool, _ v: any Codable & Sendable, fast: Bool, _ net: LinkHost) {
        encoding.add(1)
        q.async { [encoding, weak self] in
            defer { encoding.add(-1) }
            let e = JSONEncoder()
            e.outputFormatting = .sortedKeys             // same values, same bytes: that is how "changed" is seen
            let d = try? SafeJSON.encode(v, e)
            guard let d, d.count <= LinkMessage.maxBody else {
                if !fast { net.withhold(t.rawValue) }        // the sub Mac shows why
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    if let self, self.tooLarge.insert(t).inserted { AppLog.error("Mac link: the state of \(t.rawValue) can't be sent (\(d?.count ?? 0) bytes)") }
                } }
                return
            }
            if fast { net.publish(t.rawValue, fast: d) } else { net.publish(t.rawValue, state: d) }
        }
    }

    private func run(_ c: LinkCommand) {
        defer { c.ran() }
        // the connection went while this Mac was busy: too late to do it
        guard c.alive.yes, role == .main else { return }
        var answered = false
        let reply: (Data?, String?) -> Void = { d, e in
            guard !answered else { return }
            answered = true
            c.reply(d, e)
        }
        guard let t = MacTool(rawValue: c.tool), let h = hosts[t] else { reply(nil, L("메인 맥에 이 기능이 없습니다")); return }
        commandFrom = c.sub
        h.macCommand(c.name, c.body, reply: reply)
        commandFrom = nil
    }

    func newPin(_ pin: String? = nil) { onHost { $0.showPin(pin) } }
    func hidePin() { onHost { $0.hidePin() } }
    func remove(_ sub: String) { onHost { $0.remove(sub) } }
    func allow(_ sub: String, _ t: MacTool, _ on: Bool) { onHost { $0.allow(sub, t.rawValue, on) } }
    private func onHost(_ f: @escaping (LinkHost) -> Void) { if let h = hostNet { q.async { f(h) } } }
    private func onClient(_ f: @escaping (LinkClient) -> Void) { if let c = clientNet { q.async { f(c) } } }

    // MARK: this Mac is a sub Mac

    var hasMain: Bool { role == .sub && client.main != nil }
    var mainName: String { client.main?.name ?? "" }
    func isRemote(_ t: MacTool) -> Bool { hasMain && (t == .media || remote.contains(t)) }
    /// The main Mac lets this Mac operate it.
    func allowed(_ t: MacTool) -> Bool { !client.denied.contains(t.rawValue) }
    /// Why the main Mac's tool can't be operated from here now; nil = it can. The window is dimmed and says this.
    func trouble(_ t: MacTool) -> String? {
        if !connected { return Self.text(.lost) }
        if !allowed(t) { return Self.text(.left) }
        // .media: its commands do not depend on its state
        return t != .media && client.large.contains(t.rawValue) ? L("메인 맥의 내용이 너무 커서 보낼 수 없습니다. 메인 맥에서 조작하세요.") : nil
    }
    func live(_ t: MacTool) -> Bool { trouble(t) == nil }

    /// `.media` is always the main Mac's; there it means: its state is needed now.
    func setRemote(_ t: MacTool, _ on: Bool) {
        if t == .media { mediaWanted = on } else {
            guard remote.contains(t) != on else { return }
            if on { remote.insert(t) } else { remote.remove(t) }
            UserDefaults.standard.set(remote.map(\.rawValue).sorted(), forKey: Self.remoteKey)
        }
        let use = used
        onClient { $0.use(use) }
        tell()
    }
    private var used: [String] { (remote.union(mediaWanted ? [.media] : [])).map(\.rawValue).sorted() }

    private func show(_ s: LinkClient.Snapshot) {
        let old = client
        client = s
        if s.main != old.main {
            if let m = s.main { UserDefaults.standard.set(try? JSONEncoder().encode(m), forKey: Self.mainKey) } else { UserDefaults.standard.removeObject(forKey: Self.mainKey) }
            // another main Mac (or none): every window begins with this Mac again. Only here, by the operator's own hand.
            if s.main?.id != old.main?.id, !remote.isEmpty {
                remote = []
                UserDefaults.standard.removeObject(forKey: Self.remoteKey)
                let use = used
                onClient { $0.use(use) }
            }
        }
        if s.up != connected {
            connected = s.up
            AppLog.info(s.up ? "Mac link: connected to \(mainName)" : "Mac link: connection to the main Mac lost")
            told = []
            onInterface?(s.up ? s.interface : nil)
            if !s.up { for m in mirrors.values { m.macLink(up: false) } }
        }
        if s.main?.id != old.main?.id { for m in mirrors.values { m.macReset() } }
        tell()
    }

    /// Mirrors whose tool can't be operated any more.
    private func tell() {
        for t in told where !(isRemote(t) && live(t)) {
            told.remove(t)
            mirrors[t]?.macLink(up: false)
        }
    }

    private func apply(_ state: [String: Data], _ fast: [String: Data]) {
        guard connected else { return }
        for t in MacTool.allCases where isRemote(t) && live(t) {
            guard let m = mirrors[t] else { continue }
            if let d = state[t.rawValue] {
                if told.insert(t).inserted { m.macLink(up: true) }
                m.macApply(state: d)
            }
            if let d = fast[t.rawValue], told.contains(t) { m.macApply(fast: d) }
        }
    }

    func add(host: MacToolHost, for t: MacTool) { hosts[t] = host }
    func add(mirror: MacToolMirror, for t: MacTool) {
        mirrors[t] = mirror
        // connected already: its state came before anybody took it
        if connected, isRemote(t) { onClient { $0.again(t.rawValue) } }
    }

    @discardableResult func send(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable) -> Bool {
        guard isRemote(t), live(t) else { return false }
        command(t, name, body) { [weak self] _, e in if let e { self?.note(t, e) } }
        return true
    }
    func ask(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable, done: @escaping (Data?, String?) -> Void) {
        guard isRemote(t) else { done(nil, Self.text(.lost)); return }
        if let why = trouble(t) { done(nil, why); return }
        command(t, name, body, done)
    }
    private func command(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable, _ done: @escaping (Data?, String?) -> Void) {
        let answer: (Data?, String?, LinkRefusal?) -> Void = { d, e, why in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                done(d, why.map { $0 == .garbage ? L("메인 맥으로 보낼 수 없는 값입니다") : Self.text($0) } ?? e.map(AppLanguage.fromOtherMac))
            } }
        }
        onClient { c in
            guard let d = try? JSONEncoder().encode(body) else { answer(nil, nil, .garbage); return }
            c.command(t.rawValue, name, d, done: answer)
        }
    }
    private func note(_ t: MacTool, _ text: String) {
        noteCount += 1
        let n = noteCount
        notes[t] = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if let self, n == self.noteCount { self.notes = [:] }
        }
    }

    func pair(_ to: LinkClient.Target, pin: String) { onClient { $0.pair(to, pin: pin) } }
    func cancelPairing() { onClient { $0.cancelPairing() } }
    func unpair() { onClient { $0.unpair() } }

    /// Main Mac's time of day minus this Mac's. nil = not measured (no connection yet).
    var clockOffset: TimeInterval? {
        guard connected else { return nil }
        return clock.offset(steady: MacLinkProto.now, wall: Date().timeIntervalSince1970)
    }
    func mainTime(for local: Date) -> Date? { clockOffset.map { local.addingTimeInterval($0) } }

    static func text(_ why: LinkRefusal, app: String = "") -> String {
        switch why {
        case .version: return Lf("두 맥의 HongMix 버전이 맞지 않습니다 (다른 맥: %@). 두 맥에 같은 버전을 설치하세요.", app.isEmpty ? "?" : app)
        case .pin: return L("핀 번호가 맞지 않습니다. 메인 맥에 새로 나온 번호를 넣으세요.")
        case .usedPin: return L("이미 써 본 핀 번호입니다. 메인 맥에 새로 나온 번호를 넣으세요.")
        case .noPin: return L("지금 쓸 수 있는 핀 번호가 없습니다. 메인 맥에서 새 핀 번호를 만드세요.")
        case .full: return Lf("메인 맥에 서브 맥이 이미 %@대 있습니다. 메인 맥에서 하나를 끊으세요.", "\(MacLinkProto.maxSubs)")
        case .unknown, .proof: return L("메인 맥이 이 맥을 모릅니다. 연결을 끊고 새 핀 번호로 다시 연결하세요.")
        case .removed: return L("메인 맥에서 이 맥을 끊었습니다. 다시 연결하려면 새 핀 번호가 필요합니다.")
        case .replaced: return L("같은 설정을 쓰는 다른 맥이 대신 연결되었습니다. 연결을 끊고 새 핀 번호로 다시 연결하세요.")
        case .off: return L("메인 맥에서 맥 연결을 껐습니다.")
        case .busy: return L("메인 맥이 바쁩니다. 잠시 뒤에 다시 하세요.")
        case .left: return L("메인 맥에서 이 기능을 허용하지 않았습니다.")
        case .unreachable, .garbage: return L("메인 맥에 연결할 수 없습니다. 주소와 네트워크를 확인하세요.")
        case .lost, .silent, .slow: return L("메인 맥과 연결이 끊겼습니다")
        }
    }

    // MARK: files

    private func wire(_ f: LinkFiles) {
        let fromMain = role == .sub
        f.onOffer = { [weak self] tag, name, size, peer, answer in
            DispatchQueue.main.async { MainActor.assumeIsolated { answer(self?.takers[tag]?.folder(name, size, fromMain ? "" : peer)) } }
        }
        f.onReceived = { [weak self] tag, u, peer in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.takers[tag]?.got(u, fromMain ? "" : peer) } }
        }
    }

    func takeFiles(_ tag: String, folder: @escaping (String, Int64, String) -> URL?, got: @escaping (URL, String) -> Void) { takers[tag] = (folder, got) }

    private final class Sending: MacFileCancelling {
        let stop: () -> Void
        init(_ f: @escaping () -> Void) { stop = f }
        func cancel() { stop() }
    }

    func sendFile(_ url: URL, name: String?, tag: String, to: String?, progress: @escaping (Double) -> Void, done: @escaping (String?) -> Void) -> MacFileCancelling? {
        let peer = role == .sub ? client.main?.id : to ?? (host.online.count == 1 ? host.online.keys.first : nil)
        guard let files = hostNet?.files ?? clientNet?.files, let peer, role == .sub || host.subs.contains(where: { $0.id == peer }) else {
            done(L("연결된 맥이 없습니다")); return nil
        }
        let mbit = UserDefaults.standard.double(forKey: "macLinkFileMbit")          // no screen for it; default 400
        let s = LinkFileSender(url, name: name, kind: tag, peer: peer, megabits: mbit > 0 ? mbit : 400, queue: q), face = LinkFileFace()
        var over = false
        s.onState = { st in
            face.put(st) { n in
                guard !over else { return }
                switch n.step {
                case .done: over = true; progress(1); done(nil)
                case .failed(let e): over = true; done(Self.text(e))
                case .cancelled: over = true; done(L("취소됨"))
                default: if n.size > 0 { progress(Double(n.sent) / Double(n.size)) }
                }
            }
        }
        q.async { files.send(s) }
        return Sending { [q] in q.async { files.cancel(s.id) } }
    }
    private static func text(_ e: LinkFileError) -> String {
        switch e {
        case .gone: return L("파일을 읽을 수 없습니다")
        case .changed: return L("보내는 동안 파일이 바뀌었습니다")
        case .refused: return L("다른 맥이 이 파일을 받지 않습니다")
        case .space: return L("다른 맥의 디스크 공간이 부족합니다")
        case .disk: return L("다른 맥에서 파일을 저장하지 못했습니다")
        case .hash: return L("받은 파일이 원본과 다릅니다. 다시 보내세요.")
        case .removed: return L("연결된 맥이 없습니다")
        }
    }

    // MARK: tests

    private var testAnswer = ""
    /// API TestMacLink, direct calls from this Mac, only when started with HONGMIX_MACLINK_TEST. Never returns a key.
    func test(_ value: String) -> String {
        guard Self.testing != nil else { return "Unknown function" }
        let i = value.firstIndex(of: ":") ?? value.endIndex
        let what = value[..<i].lowercased(), arg = i < value.endIndex ? String(value[value.index(after: i)...]) : ""
        func tool(_ s: String) -> (MacTool, Bool)? {
            let p = s.split(separator: "="); return p.count == 2 ? MacTool(rawValue: String(p[0])).map { ($0, p[1] == "on") } : nil
        }
        switch what {
        case "role": guard let r = Role(rawValue: arg) else { return "off|main|sub" }; setRole(r)
        case "port": guard let p = UInt16(arg) else { return "port?" }; UserDefaults.standard.set(Int(p), forKey: Self.portKey)      // before role:main
        case "pin": newPin(LinkPin.digits(arg) == nil ? nil : arg)
        case "pair":
            let p = arg.split(separator: ",").map(String.init)
            guard p.count == 2 else { return "pair:host:port,PIN" }
            pair(.typed(p[0]), pin: p[1])
        case "unpair": unpair()
        case "remote": guard let (t, on) = tool(arg) else { return "remote:replay=on" }; setRemote(t, on)
        case "allow": guard let (t, on) = tool(arg) else { return "allow:replay=off" }; for s in host.subs { allow(s.id, t, on) }
        case "remove": for s in host.subs { remove(s.id) }
        case "send":        // send:prompter,play,{} : as a window here would; the answer comes with testanswer
            let p = arg.split(separator: ",", maxSplits: 2).map(String.init)
            guard p.count == 3, let t = MacTool(rawValue: p[0]) else { return "send:tool,command,{json}" }
            guard isRemote(t), live(t) else { return "not sent" }
            testAnswer = "waiting"
            let from = MacLinkProto.now, body = Data(p[2].utf8)
            onClient { $0.command(t.rawValue, p[1], body) { d, e, why in
                let ms = (MacLinkProto.now - from) * 1000
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    self.testAnswer = String(format: "%.1f ms ", ms) + (why.map { "refused:\($0.rawValue)" } ?? e.map { "error:\($0)" } ?? "ok:\(String(decoding: d ?? Data(), as: UTF8.self).prefix(4000))")
                } }
            } }
        case "testanswer": return testAnswer
        case "take":        // take:/folder : files sent with file: land there
            takeFiles("test", folder: { _, _, _ in URL(fileURLWithPath: arg) }, got: { [weak self] u, _ in self?.testAnswer = "got \(u.path)" })
        case "file":
            testAnswer = "sending"
            _ = sendFile(URL(fileURLWithPath: arg), name: nil, tag: "test", to: nil, progress: { [weak self] in self?.testAnswer = "sending \(Int($0 * 100))" },
                         done: { [weak self] in self?.testAnswer = $0 ?? "sent" })
        case "play": return MacMedia.shared.host.testPlay(arg)       // play:1,A : the first clip that arrived
        case "cut": onClient { $0.cutForTest() }
        case "cuewatch": MacCueLive.shared.watch(Int(arg) ?? 1, arg != "off")      // as the Video Cue window in sight does: cuewatch:1, cuewatch:off
        case "stall": onClient { $0.stallForTest() }
        case "state":
            var s: [String: Any] = ["role": role.rawValue, "connected": connected, "main": mainName, "remote": remote.map(\.rawValue).sorted(), "port": Int(host.port ?? 0),
                                    "pin": host.pin.pin ?? "", "subs": host.subs.map { ["name": $0.name, "online": host.online[$0.id] != nil, "denied": $0.denied, "tools": (host.online[$0.id]?.tools ?? []).sorted()] as [String: Any] },
                                    "denied": client.denied, "large": client.large, "found": client.found.count, "up": told.map(\.rawValue).sorted(), "notes": notes.values.sorted()]
            s["cue"] = MacCueLive.shared.live == nil ? "still" : MacCueLive.shared.frozen ? "frozen" : "moving"; s["cueFroze"] = MacCueLive.shared.froze
            s["refusal"] = client.refusal?.rawValue; s["clockOffset"] = clockOffset
            return (try? JSONSerialization.data(withJSONObject: s, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        default: return "Value=state|role:off, main, sub|port:N|pin:482913|pair:host:port,PIN|unpair|remote:replay=on|allow:replay=off|remove|cut|stall|cuewatch:1|send:tool,command,{json}|testanswer|take:folder|file:path"
        }
        return "ok"
    }
}
