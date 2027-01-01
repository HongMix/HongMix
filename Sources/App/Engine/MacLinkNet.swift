import Foundation
import Network

// Sockets of the Mac link: one connection, the main Mac's side, the sub Mac's side. No app types (tests/maclink runs both
// sides over 127.0.0.1). Everything here runs on the queue it was given, never on the main thread.
// Listener and retries follow PR #162 by otiumvisuals.

/// Can be read from any thread: is the connection a command came in on still there?
final class LinkAlive: @unchecked Sendable {
    private let lock = NSLock()
    private var on = true
    var yes: Bool { lock.lock(); defer { lock.unlock() }; return on }
    func end() { lock.lock(); on = false; lock.unlock() }
}

final class LinkConn: @unchecked Sendable {          // on its queue only
    private let c: NWConnection, q: DispatchQueue
    let hs: LinkHandshake
    let alive = LinkAlive()
    let opened = MacLinkProto.now
    private(set) var done: LinkHandshake.Done?
    private(set) var closed = false
    var onSigned: (() -> Void)?
    var onMessage: ((LinkMessage) -> Void)?
    var onClose: ((LinkRefusal) -> Void)?
    /// A piece has left: there may be room for the next.
    var onRoom: (() -> Void)?

    // tuning: control connection; a file connection waits longer (a slow disk is not a dead Mac)
    var deadAfter = 3.0
    var stuckAfter = 3.0
    static let signInTime = 10.0

    private var frames = LinkFrames(), seal: LinkSeal?, open: LinkOpen?
    private var outbox = LinkOutbox()
    private var wire: [Data] = [], wireBytes = 0, inFlight = 0
    private var reading = false, paused = false, handling = false
    private var heard = MacLinkProto.now, progress = MacLinkProto.now, pinged = 0.0
    /// Not yet taken by the network.
    var unsent: Int { inFlight + wireBytes + outbox.controlBytes }
    var dropped: Int { outbox.droppedFast }

    init(_ c: NWConnection, hs: LinkHandshake, queue: DispatchQueue) { self.c = c; self.hs = hs; q = queue }

    static func parameters(background: Bool = false) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        tcp.connectionDropTime = 10
        let p = NWParameters(tls: nil, tcp: tcp)
        if background { p.serviceClass = .background }
        return p
    }

    func start() {
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .waiting: self?.close(.unreachable)       // waiting = refused or no way there: the owner tries again
            case .cancelled: self?.close(.lost)
            default: break
            }
        }
        c.start(queue: q)
        if !hs.isMain { plain(hs.start()) }
        read()
    }

    var remote: (host: String, port: UInt16)? {
        guard case .hostPort(let h, let p)? = c.currentPath?.remoteEndpoint ?? c.endpoint as NWEndpoint? else { return nil }
        return ("\(h)".replacingOccurrences(of: "::ffff:", with: ""), p.rawValue)
    }
    var wired: Bool { c.currentPath?.usesInterfaceType(.wiredEthernet) == true }
    var interface: String? { c.currentPath?.availableInterfaces.first?.name }

    // MARK: in

    /// While a disk writes: nothing more is read, so the other side slows down by itself.
    func pauseReading() { paused = true }
    func resumeReading() { guard paused else { return }; paused = false; heard = MacLinkProto.now; handle() }

    private func read() {
        guard !reading, !paused, !closed else { return }
        reading = true
        c.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] d, _, end, err in
            guard let self else { return }
            self.reading = false
            guard !self.closed else { return }
            if let d, !d.isEmpty {
                self.heard = MacLinkProto.now
                self.frames.add(d)
                self.handle()
            }
            if end || err != nil { self.close(.lost) }
        }
    }

    private func handle() {
        guard !handling else { return }
        handling = true
        defer { handling = false; read() }
        do {
            while !closed, !paused, let f = try frames.next() {
                if done == nil {
                    for a in try hs.receive(f) { plain(a) }
                    if let d = hs.done {
                        done = d; seal = d.seal; open = d.open
                        frames.limit = MacLinkProto.maxFrame + LinkSeal.extra
                        progress = MacLinkProto.now
                        onSigned?()
                    }
                } else if case .message(let m) = try LinkMessage.parse(open!.open(f)) {
                    if m.kind == .ping {
                        send(LinkMessage(kind: .pong, head: .init(t0: m.head.t0, t1: Date().timeIntervalSince1970)))
                    } else { onMessage?(m) }
                }
            }
        } catch {
            let why = error as? LinkRefusal ?? .garbage
            // before sign-in say why; after it a frame that can't be opened is somebody else's
            close(why, plain: done == nil && hs.isMain ? LinkHandshake.parting(why) : nil)
        }
    }

    // MARK: out

    /// false = not taken (closed, or a fast value while too much waits).
    @discardableResult func send(_ m: LinkMessage) -> Bool {
        guard !closed, seal != nil else { return false }
        if m.kind == .fast, unsent >= LinkOutbox.busy { _ = outbox.put(m, unsent: unsent); return false }
        guard m.body.count <= LinkMessage.maxBody else { return false }
        guard outbox.put(m, unsent: unsent) else { close(.slow); return false }
        pump()
        return true
    }
    func drop(tool: String) { outbox.drop(tool: tool) }

    private func plain(_ d: Data) { queue(d); pump() }
    private func queue(_ d: Data) {
        let w = LinkFrames.wrap(d)
        var at = w.startIndex
        while at < w.endIndex { let e = min(at + 65536, w.endIndex); wire.append(w[at..<e]); at = e }
        wireBytes += w.count
    }

    private func pump() {
        guard !closed else { return }
        while inFlight < 256 * 1024 {
            if wire.isEmpty {
                guard seal != nil, var m = outbox.next(unsent: unsent) else { return }
                if m.kind == .ping { m.head.t0 = MacLinkProto.now }
                if m.kind == .pong { m.head.t2 = Date().timeIntervalSince1970 }
                guard let s = try? seal!.seal(m.data) else { close(.garbage); return }
                queue(s)
            }
            // from the front; a frame has at most 129 pieces
            let p = wire.removeFirst()
            wireBytes -= p.count
            if inFlight == 0 { progress = MacLinkProto.now }
            inFlight += p.count
            c.send(content: p, completion: .contentProcessed { [weak self] err in
                guard let self else { return }
                self.inFlight -= p.count
                self.progress = MacLinkProto.now
                guard !self.closed, err == nil else { return }
                self.pump()
                self.onRoom?()
            })
        }
    }

    /// Every half second.
    func tick(_ now: Double) {
        guard !closed else { return }
        if done == nil { if now - opened > Self.signInTime { close(.silent) }; return }
        if inFlight > 0, now - progress > stuckAfter { close(.slow); return }
        if !paused, now - heard > deadAfter { close(.silent); return }
        if now - pinged >= 1 { pinged = now; send(LinkMessage(kind: .ping)) }
    }

    /// `bye`: said before closing, when there is still a way.
    func close(_ why: LinkRefusal, bye: LinkRefusal? = nil, plain last: Data? = nil) {
        guard !closed else { return }
        if let bye, let s = try? seal?.seal(LinkMessage(kind: .bye, head: .init(why: bye.rawValue)).data) { queue(s) } else if let last { queue(last) } else { wire = [] }
        closed = true
        alive.end()
        hs.fail()
        if wire.isEmpty { c.cancel() } else {
            var all = Data()
            for p in wire { all.append(p) }
            wire = []
            let c = c
            c.send(content: all, completion: .contentProcessed { _ in c.cancel() })
            q.asyncAfter(deadline: .now() + 1) { c.cancel() }
        }
        let f = onClose
        onClose = nil; onMessage = nil; onSigned = nil; onRoom = nil
        f?(why)
    }
}

/// A command from a sub Mac.
struct LinkCommand {
    var sub: String, tool: String, name: String, body: Data
    var alive: LinkAlive
    /// It has been given to the tool (or thrown away).
    var ran: () -> Void
    var reply: (Data?, String?) -> Void
}

// MARK: - Main Mac

final class LinkHost: @unchecked Sendable {          // on its queue only
    struct Online: Equatable { var wired: Bool; var tools: Set<String>; var app: String }
    struct Snapshot: Equatable {
        var port: UInt16?
        var failed = false
        var pin = LinkPin()
        var subs: [LinkSub] = []
        var online: [String: Online] = [:]
        /// A Mac with another version tried to sign in.
        var otherVersion: String?
        /// Tools somebody operates now.
        var wanted: Set<String> { online.reduce(into: []) { r, o in r.formUnion(o.value.tools) } }
    }
    static let maxWaiting = 256
    /// Not a window: its commands are taken without the sub Mac asking for its state (MacTool.media).
    static let always: Set<String> = ["media"]

    let q: DispatchQueue
    private let me: LinkIdentity
    private var snap = Snapshot(), told: Snapshot?
    private var listener: NWListener?, timer: DispatchSourceTimer?
    private var wantPort: UInt16 = 0, retryAt = 0.0, triesLeft = 4, advertise = true, loopback = false
    private var door = LinkDoor()
    private final class Link {
        let c: LinkConn
        let peer: String
        var uses: Set<String> = [], sentState: [String: Int] = [:], sentFast: [String: Int] = [:]
        var waiting = 0, atDoor = true
        init(_ c: LinkConn, _ peer: String) { self.c = c; self.peer = peer }
    }
    private var fresh: [ObjectIdentifier: Link] = [:]
    private var links: [String: Link] = [:]
    private var state: [String: (Data, Int)] = [:], fast: [String: (Data, Int)] = [:], gen = 0, large: Set<String> = []
    let files: LinkFiles

    var onChange: ((Snapshot) -> Void)?
    var onCommand: ((LinkCommand) -> Void)?

    init(_ me: LinkIdentity, subs: [LinkSub], queue: DispatchQueue) {
        self.me = me; q = queue
        snap.subs = subs
        files = LinkFiles(queue: queue)
        files.up = { [weak self] id in self?.links[id] != nil }
        files.open = { [weak self] id, token in self?.links[id]?.c.send(LinkMessage(kind: .dial, head: .init(token: token))) }
    }

    /// `loopback`, no `advertise`: tests.
    func start(port: UInt16, advertise: Bool = true, loopback: Bool = false) {
        wantPort = port; self.advertise = advertise; self.loopback = loopback
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(50))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
        listen(port)
        changed()
    }

    private func listen(_ port: UInt16) {
        let p = LinkConn.parameters()
        if loopback { p.requiredInterfaceType = .loopback }
        guard let l = try? port == 0 ? NWListener(using: p) : NWListener(using: p, on: NWEndpoint.Port(rawValue: port)!) else { listenFailed(port); return }
        if advertise {
            var txt = NWTXTRecord()
            txt["id"] = me.id; txt["v"] = "\(MacLinkProto.version)"; txt["app"] = me.app
            l.service = NWListener.Service(name: me.name, type: MacLinkProto.service, txtRecord: txt)
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.stateUpdateHandler = { [weak self, weak l] s in
            guard let self, let l, self.listener === l else { return }
            switch s {
            case .ready:
                self.snap.port = l.port?.rawValue; self.snap.failed = false
                self.changed()
            case .failed: l.cancel(); self.listenFailed(port)
            default: break
            }
        }
        listener = l
        l.start(queue: q)
    }
    /// The port may still be ours from a moment ago: a few more tries. Then somebody else has it: a free one, which Bonjour
    /// tells the sub Macs. That fails too: again in 2 s.
    private func listenFailed(_ port: UInt16) {
        listener = nil
        snap.port = nil
        if port != 0 {
            triesLeft -= 1
            retryAt = .infinity
            if triesLeft <= 0 { listen(0); return }
            q.asyncAfter(deadline: .now() + 0.3) { [weak self] in if let self, self.timer != nil, self.listener == nil { self.listen(port) } }
            return
        }
        triesLeft = 4
        snap.failed = true
        retryAt = MacLinkProto.now + 2
        changed()
    }

    func stop(_ why: LinkRefusal = .off) {
        timer?.cancel(); timer = nil
        let l = listener
        listener = nil
        l?.cancel()
        for f in Array(fresh.values) { f.c.close(.off) }
        for f in Array(links.values) { f.c.close(.off, bye: why) }
        files.stop()
        snap.pin.hide(); snap.port = nil; snap.failed = false
        changed()
    }

    func showPin(_ pin: String? = nil) {
        if let pin { snap.pin.show(now: MacLinkProto.now, pin: pin) } else { snap.pin.show(now: MacLinkProto.now) }
        snap.otherVersion = nil
        changed()
    }
    func hidePin() { snap.pin.hide(); changed() }

    func remove(_ id: String) {
        snap.subs.removeAll { $0.id == id }
        links[id]?.c.close(.removed, bye: .removed)
        files.end(peer: id)
        changed()
    }
    func allow(_ id: String, _ tool: String, _ on: Bool) {
        guard let i = snap.subs.firstIndex(where: { $0.id == id }) else { return }
        snap.subs[i].denied.removeAll { $0 == tool }
        if !on { snap.subs[i].denied.append(tool) }
        if let l = links[id] {
            if !on { l.c.drop(tool: tool) }
            l.sentState[tool] = nil; l.sentFast[tool] = nil
            inform(l, snap.subs[i])
        }
        changed()
    }

    private func inform(_ l: Link, _ s: LinkSub) {
        l.c.send(LinkMessage(kind: .info, head: .init(name: me.name, tools: s.denied, large: large.sorted(), app: me.app)))
    }

    private func changed() {
        snap.online = links.reduce(into: [:]) { r, l in
            guard let s = snap.subs.first(where: { $0.id == l.key }) else { return }
            r[l.key] = Online(wired: l.value.c.wired, tools: l.value.uses.filter(s.may), app: l.value.c.done?.app ?? "")
        }
        let w = snap.wanted
        state = state.filter { w.contains($0.key) }; fast = fast.filter { w.contains($0.key) }
        guard snap != told else { return }
        told = snap
        onChange?(snap)
    }

    private func accept(_ nw: NWConnection) {
        var peer = "?"
        if case .hostPort(let h, _) = nw.endpoint { peer = "\(h)" }
        guard door.enter(peer, now: MacLinkProto.now) else { nw.cancel(); return }
        let hs = LinkHandshake(main: me, book: .init(
            key: { [weak self] id in self?.snap.subs.first { $0.id == id }?.key },
            room: { [weak self] id in guard let s = self?.snap.subs else { return false }; return s.count < MacLinkProto.maxSubs || s.contains { $0.id == id } },
            beginPin: { [weak self] in self?.snap.pin.begin(now: MacLinkProto.now) ?? .failure(.off) },
            endPin: { [weak self] ok in self?.snap.pin.finish(ok: ok, now: MacLinkProto.now); self?.changed() }))
        let l = Link(LinkConn(nw, hs: hs, queue: q), peer)
        fresh[ObjectIdentifier(l)] = l
        l.c.onSigned = { [weak self, weak l] in if let self, let l { self.signed(l) } }
        l.c.onClose = { [weak self, weak l] why in if let self, let l { self.gone(l, why) } }
        l.c.start()
    }

    private func enter(_ l: Link) {
        if l.atDoor { l.atDoor = false; door.leave(l.peer) }
    }

    private func signed(_ l: Link) {
        enter(l)
        guard let d = l.c.done else { return }
        if d.purpose == .file {
            fresh[ObjectIdentifier(l)] = nil
            files.incoming(l.c, peer: d.id)
            return
        }
        if let i = snap.subs.firstIndex(where: { $0.id == d.id }) {
            snap.subs[i].name = d.name
            if d.paired { snap.subs[i].key = d.key }
        } else { snap.subs.append(LinkSub(id: d.id, name: d.name, key: d.key)) }
        fresh[ObjectIdentifier(l)] = nil
        let old = links[d.id]
        links[d.id] = l
        old?.c.close(.replaced, bye: .replaced)          // came back before we saw it leave
        l.c.onMessage = { [weak self, weak l] m in if let self, let l { self.got(m, l, d.id) } }
        if let s = snap.subs.first(where: { $0.id == d.id }) { inform(l, s) }
        changed()
    }

    private func gone(_ l: Link, _ why: LinkRefusal) {
        enter(l)
        fresh[ObjectIdentifier(l)] = nil
        if why == .version, let h = l.c.hs.other { snap.otherVersion = "\(l.c.hs.otherName) · HongMix \(MacLinkProto.cleanName(h.app, or: "?"))" }
        if let id = links.first(where: { $0.value === l })?.key { links[id] = nil }
        changed()
    }

    private func got(_ m: LinkMessage, _ l: Link, _ id: String) {
        switch m.kind {
        case .use:
            let now = Set((m.head.tools ?? []).prefix(32).map { String($0.prefix(32)) })
            for t in l.uses.symmetricDifference(now) { l.sentState[t] = nil; l.sentFast[t] = nil; l.c.drop(tool: t) }
            l.uses = now
            changed()
        case .command:
            guard let n = m.head.id, let tool = m.head.tool, let name = m.head.name else { return }
            let c = l.c
            func answer(_ d: Data?, _ err: String?, _ why: LinkRefusal? = nil) {
                guard d.map({ $0.count <= LinkMessage.maxBody }) ?? true else { answer(nil, nil, .garbage); return }
                c.send(LinkMessage(kind: .reply, head: .init(id: n, err: err.map { String($0.prefix(2000)) }, why: why?.rawValue), body: d ?? Data()))
            }
            guard let s = snap.subs.first(where: { $0.id == id }), s.may(tool), l.uses.contains(tool) || Self.always.contains(tool) else { answer(nil, nil, .left); return }
            guard l.waiting < Self.maxWaiting else { answer(nil, nil, .busy); return }     // the main thread stands still
            guard let onCommand else { answer(nil, nil, .unknown); return }
            l.waiting += 1
            let q = q
            onCommand(LinkCommand(sub: id, tool: tool, name: name, body: m.body, alive: c.alive,
                                  ran: { [weak l] in q.async { l?.waiting -= 1 } },
                                  reply: { d, e in q.async { answer(d, e) } }))
        case .bye:
            if m.head.why == LinkRefusal.left.rawValue { remove(id) } else { l.c.close(.lost) }
        default: break
        }
    }

    /// Newest state of a tool; goes to those who operate it and don't have it yet.
    func publish(_ tool: String, state d: Data) {
        if d.count > LinkMessage.maxBody { withhold(tool); return }
        if large.remove(tool) != nil { tellLarge(tool) }
        spread(tool, d, \.state, \.sentState, .state)
    }
    /// The state can't be sent: the sub Macs hear it, so that they don't go on operating an old one.
    func withhold(_ tool: String) { if large.insert(tool).inserted { tellLarge(tool) } }
    /// Goes out before any state that is sent after it; then everything of this tool once more.
    private func tellLarge(_ tool: String) {
        for (id, l) in links {
            l.c.drop(tool: tool)
            l.sentState[tool] = nil; l.sentFast[tool] = nil
            if let s = snap.subs.first(where: { $0.id == id }) { inform(l, s) }
        }
    }
    func publish(_ tool: String, fast d: Data) { spread(tool, d, \.fast, \.sentFast, .fast) }
    private func spread(_ tool: String, _ d: Data, _ store: ReferenceWritableKeyPath<LinkHost, [String: (Data, Int)]>,
                        _ sent: ReferenceWritableKeyPath<Link, [String: Int]>, _ kind: LinkMessage.Kind) {
        guard snap.wanted.contains(tool) else { return }
        if self[keyPath: store][tool]?.0 != d { gen += 1; self[keyPath: store][tool] = (d, gen) }
        guard let g = self[keyPath: store][tool]?.1 else { return }
        for (id, l) in links where snap.online[id]?.tools.contains(tool) == true && l[keyPath: sent][tool] != g {
            if l.c.send(LinkMessage(kind: kind, head: .init(tool: tool), body: d)) { l[keyPath: sent][tool] = g }
        }
    }

    private func tick() {
        let now = MacLinkProto.now
        if listener == nil, now >= retryAt { listen(wantPort) }
        for l in Array(fresh.values) { l.c.tick(now) }
        for l in Array(links.values) { l.c.tick(now) }
        files.tick(now)
        if snap.pin.tick(now: now) { changed() }
    }

    /// Tests: how much waits for a sub Mac, fast values not sent.
    func load(_ id: String) -> (unsent: Int, dropped: Int)? { links[id].map { ($0.c.unsent, $0.c.dropped) } }
}

// MARK: - Sub Mac

final class LinkClient: @unchecked Sendable {          // on its queue only
    struct Found: Equatable, Identifiable { var id: String, name: String, app: String, usable: Bool; var endpoint: NWEndpoint }
    struct Snapshot: Equatable {
        var main: LinkMain?
        var up = false
        var pairing = false
        /// Why it is not connected, if somebody said so or a PIN did not work.
        var refusal: LinkRefusal?
        /// Version of the other Mac, for `.version`.
        var otherApp = ""
        var found: [Found] = []
        var denied: [String] = []
        /// Tools whose state the main Mac can't send (too large): what is here is old.
        var large: [String] = []
        var wired = false
        /// "en0": for the speed of the connection
        var interface: String?
    }
    enum Target { case found(NWEndpoint), typed(String) }

    let q: DispatchQueue
    private let me: LinkIdentity
    private var snap = Snapshot(), told: Snapshot?
    private var conn: LinkConn?, target: (Target, pin: String, since: Double)?
    private var triedPins: Set<String> = []
    private var timer: DispatchSourceTimer?, browser: NWBrowser?, path: NWPathMonitor?
    private var browse = true, running = false, halted = false
    private var backoff = LinkBackoff(), retryAt = 0.0, turn = 0
    private var uses: [String] = []
    private var pending: [UInt64: (Data?, String?, LinkRefusal?) -> Void] = [:], nextID: UInt64 = 1
    private(set) var clock = LinkClock()
    private var fileConns: [ObjectIdentifier: LinkConn] = [:]
    let files: LinkFiles

    var onChange: ((Snapshot) -> Void)?
    var onUpdate: ((_ tool: String, _ data: Data, _ fast: Bool) -> Void)?
    var onClock: ((LinkClock) -> Void)?

    init(_ me: LinkIdentity, main: LinkMain?, queue: DispatchQueue) {
        self.me = me; q = queue
        snap.main = main
        files = LinkFiles(queue: queue)
        files.up = { [weak self] _ in self?.snap.up == true }
        files.open = { [weak self] _, token in self?.openFile(token, mine: true) }
    }

    /// `browse` off: tests.
    func start(browse: Bool = true) {
        running = true; self.browse = browse
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now(), repeating: 0.25, leeway: .milliseconds(30))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
        let p = NWPathMonitor()
        var first = true
        p.pathUpdateHandler = { [weak self] _ in if first { first = false } else { self?.kick() } }
        p.start(queue: q)
        path = p
        look()
        changed()
    }

    func stop() {
        running = false
        timer?.cancel(); timer = nil
        path?.cancel(); path = nil
        browser?.cancel(); browser = nil
        target = nil
        conn?.close(.off, bye: .off)
        files.stop()
        for c in Array(fileConns.values) { c.close(.off) }
        snap.found = []; snap.refusal = nil; snap.pairing = false
        changed()
    }

    /// Network or sleep: try now, not when the waiting time is over.
    func kick() { backoff.reset(); retryAt = 0 }

    private func look() {
        guard browse, running, browser == nil else { return }
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: MacLinkProto.service, domain: nil), using: NWParameters())
        b.browseResultsChangedHandler = { [weak self] all, _ in
            guard let self else { return }
            self.snap.found = all.compactMap { r -> Found? in
                guard case .service(let n, _, _, _) = r.endpoint, case .bonjour(let txt) = r.metadata, let id = txt["id"], id != self.me.id else { return nil }
                return Found(id: id, name: MacLinkProto.cleanName(n, or: "Mac"), app: MacLinkProto.cleanName(txt["app"], or: "?"),
                             usable: txt["v"] == "\(MacLinkProto.version)", endpoint: r.endpoint)
            }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
            if let m = self.snap.main, !self.snap.up, self.snap.found.contains(where: { $0.id == m.id }) { self.kick() }
            self.changed()
        }
        b.stateUpdateHandler = { [weak self, weak b] s in
            if case .failed = s, let self, let b, self.browser === b {
                b.cancel(); self.browser = nil
                self.q.asyncAfter(deadline: .now() + 2) { [weak self] in self?.look() }
            }
        }
        b.start(queue: q)
        browser = b
    }

    // MARK: pairing

    func pair(_ to: Target, pin: String) {
        guard let d = LinkPin.digits(pin) else { refuse(.pin); return }
        let p = d.map(String.init).joined()
        // part of the pairing's safety, see LinkHandshake
        guard !triedPins.contains(p) else { refuse(.usedPin); return }
        if case .typed(let s) = to, LinkAddress.parse(s) == nil { refuse(.unreachable); return }
        target = nil
        conn?.close(.left, bye: .off)
        target = (to, p, MacLinkProto.now)
        snap.pairing = true; snap.refusal = nil
        changed()
        connect()
    }
    func cancelPairing() {
        guard target != nil else { return }
        target = nil; snap.pairing = false
        conn?.close(.off)
        changed()
    }
    private func refuse(_ why: LinkRefusal) { target = nil; snap.pairing = false; snap.refusal = why; changed() }

    /// Forget the main Mac; it forgets this one too if it hears it.
    func unpair() {
        target = nil
        conn?.close(.left, bye: .left)
        files.stop()
        snap.main = nil; snap.refusal = nil; snap.denied = []; snap.large = []; snap.pairing = false
        halted = false; uses = []
        clock = LinkClock(); onClock?(clock)
        changed()
    }

    // MARK: connection

    private func ways() -> [NWEndpoint] {
        guard let m = snap.main else { return [] }
        var w: [NWEndpoint] = []
        if let f = snap.found.first(where: { $0.id == m.id }) { w.append(f.endpoint) }
        for a in [m.last, m.typed] { if let e = Self.endpoint(a), !w.contains(e) { w.append(e) } }
        return w
    }
    private static func endpoint(_ s: String) -> NWEndpoint? {
        LinkAddress.parse(s).map { .hostPort(host: NWEndpoint.Host($0.host), port: NWEndpoint.Port(rawValue: $0.port)!) }
    }

    private func connect() {
        guard running, conn == nil else { return }
        let to: NWEndpoint, way: LinkHandshake.Way
        if let t = target {
            switch t.0 {
            case .found(let e): to = e
            case .typed(let s): guard let e = Self.endpoint(s) else { refuse(.unreachable); return }; to = e
            }
            way = .pair(pin: t.pin)
        } else {
            let w = ways()
            guard let m = snap.main, !w.isEmpty, !halted else { return }
            to = w[turn % w.count]; turn += 1
            way = .key(m.key)
        }
        let c = LinkConn(NWConnection(to: to, using: LinkConn.parameters()), hs: LinkHandshake(sub: me, way: way, purpose: .control), queue: q)
        conn = c
        c.onSigned = { [weak self, weak c] in if let self, let c { self.signed(c) } }
        c.onMessage = { [weak self] m in self?.got(m) }
        c.onClose = { [weak self, weak c] why in if let self, let c { self.gone(c, why) } }
        c.start()
    }

    private func signed(_ c: LinkConn) {
        guard let d = c.done else { return }
        let at = c.remote.map { LinkAddress.text($0.host, $0.port) } ?? ""
        if let t = target {
            var typed = ""
            if case .typed(let s) = t.0 { typed = s }
            if snap.main?.id != d.id { uses = [] }
            snap.main = LinkMain(id: d.id, name: d.name, key: d.key, typed: typed, last: at)
            triedPins.insert(t.pin)
            target = nil
        } else {
            snap.main?.name = d.name
            if !at.isEmpty { snap.main?.last = at }
        }
        snap.up = true; snap.pairing = false; snap.refusal = nil; snap.wired = c.wired; snap.interface = c.interface; snap.otherApp = d.app
        halted = false
        backoff.reset(); turn = 0
        clock = LinkClock()
        browser?.cancel(); browser = nil        // while connected nothing is searched
        snap.found = []
        c.send(LinkMessage(kind: .use, head: .init(tools: uses)))
        changed()
    }

    private func gone(_ c: LinkConn, _ why: LinkRefusal) {
        guard conn === c else { return }
        conn = nil
        snap.up = false
        let waiting = pending
        pending = [:]
        for f in waiting.values { f(nil, nil, .lost) }
        let now = MacLinkProto.now
        if let t = target {
            if c.hs.pinSpent { triedPins.insert(t.pin) }
            if c.hs.other == nil, [.unreachable, .lost, .silent].contains(why), now - t.since < 8 {
                // the first try can fail while macOS lets HongMix onto the local network
                q.asyncAfter(deadline: .now() + 1) { [weak self] in if self?.target != nil { self?.connect() } }
            } else {
                snap.otherApp = MacLinkProto.cleanName(c.hs.other?.app, or: "?")
                refuse(c.hs.pinSpent && [.lost, .silent].contains(why) ? .pin : why == .lost || why == .silent ? .unreachable : why)
            }
        } else {
            if [.version, .unknown, .proof, .full].contains(why) { snap.refusal = why; snap.otherApp = MacLinkProto.cleanName(c.hs.other?.app, or: "?") }
            retryAt = now + backoff.next()
        }
        look()
        changed()
    }

    private func got(_ m: LinkMessage) {
        switch m.kind {
        case .pong:
            guard let t0 = m.head.t0, let t1 = m.head.t1, let t2 = m.head.t2 else { return }
            clock.add(t0: t0, t1: t1, t2: t2, t3: MacLinkProto.now)
            onClock?(clock)
        case .reply:
            guard let id = m.head.id, let f = pending.removeValue(forKey: id) else { return }
            if let w = m.head.why { f(nil, nil, LinkRefusal(rawValue: w) ?? .garbage) }
            else { f(m.body.isEmpty ? nil : m.body, m.head.err, nil) }
        case .state, .fast:
            guard let t = m.head.tool, uses.contains(t) else { return }
            onUpdate?(t, m.body, m.kind == .fast)
        case .info:
            snap.denied = m.head.tools ?? []; snap.large = m.head.large ?? []
            if let n = m.head.name { snap.main?.name = MacLinkProto.cleanName(n, or: "Mac") }
            changed()
        case .dial:
            if let t = m.head.token { openFile(t, mine: false) }
        case .bye:
            let why = LinkRefusal(rawValue: m.head.why ?? "") ?? .lost
            // these come sealed, so they are true: no use in trying again
            if why == .removed || why == .replaced { halted = true }
            snap.refusal = why
            conn?.close(why)
        default: break
        }
    }

    private func changed() {
        guard snap != told else { return }
        told = snap
        onChange?(snap)
    }

    private func tick() {
        let now = MacLinkProto.now
        conn?.tick(now)
        for c in Array(fileConns.values) where c.done == nil { c.tick(now) }
        files.tick(now)
        if conn == nil, target == nil, now >= retryAt { connect() }
    }

    // MARK: tools

    func use(_ tools: [String]) {
        guard tools != uses else { return }
        uses = tools
        conn?.send(LinkMessage(kind: .use, head: .init(tools: tools)))
    }

    /// The state of a tool once more.
    func again(_ tool: String) {
        guard uses.contains(tool) else { return }
        conn?.send(LinkMessage(kind: .use, head: .init(tools: uses.filter { $0 != tool })))
        conn?.send(LinkMessage(kind: .use, head: .init(tools: uses)))
    }

    func command(_ tool: String, _ name: String, _ body: Data, done: @escaping (Data?, String?, LinkRefusal?) -> Void) {
        guard let c = conn, snap.up else { done(nil, nil, .lost); return }
        guard body.count <= LinkMessage.maxBody, name.utf8.count < 200 else { done(nil, nil, .garbage); return }
        let id = nextID
        nextID += 1
        pending[id] = done
        c.send(LinkMessage(kind: .command, head: .init(id: id, tool: tool, name: name), body: body))
    }

    /// Another connection for one file. `mine`: this Mac sends; else the main Mac asked for it.
    private func openFile(_ token: String, mine: Bool) {
        guard snap.up, let m = snap.main, let e = Self.endpoint(m.last), fileConns.count < LinkFiles.maxOpen else { return }
        let c = LinkConn(NWConnection(to: e, using: LinkConn.parameters(background: true)), hs: LinkHandshake(sub: me, way: .key(m.key), purpose: .file), queue: q)
        fileConns[ObjectIdentifier(c)] = c
        c.onClose = { [weak self, weak c] _ in if let c { self?.fileConns[ObjectIdentifier(c)] = nil } }
        c.onSigned = { [weak self, weak c] in
            guard let self, let c else { return }
            self.fileConns[ObjectIdentifier(c)] = nil
            if mine { self.files.attach(c, token: token) } else {
                self.files.incoming(c, peer: m.id)
                c.send(LinkMessage(kind: .dial, head: .init(token: token)))
            }
        }
        c.start()
    }

    /// Tests: a connection that is cut, not ended.
    func cutForTest() { conn?.close(.lost) }
    /// Tests: takes nothing more, but goes on sending.
    func stallForTest() { conn?.pauseReading() }
}
