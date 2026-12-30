import Foundation
import Network

/// The connection to one ATEM: reads tally, sends nothing but greeting and acknowledgements. A wrong or silent
/// address only leaves it on "unknown" and trying again; nothing waits for it. Main thread outside, own queue inside.
final class ATEMLink {
    enum State: Equatable { case off, connecting, ready, silent, full }
    /// Main thread, after every change.
    var onChange: (() -> Void)?
    private(set) var state = State.off           // main
    private(set) var session = ATEMSession()     // main: a copy of what the queue has

    private let queue = DispatchQueue(label: "HongMix.intercom.atem", qos: .utility)
    private var conn: NWConnection?              // queue, like everything below
    private var live = ATEMSession()
    private var host = ""
    private var port: UInt16 = 9910
    private var heard = Date.distantPast
    private var began = Date.distantPast
    private var timer: DispatchSourceTimer?
    private var tries = 0
    private var nextTry = Date.distantPast
    private var generation = 0

    static let silence = 5.0

    /// "address" or, for the fake switcher in tests, "address:port".
    func start(_ address: String) {
        let a = address.trimmingCharacters(in: .whitespaces)
        state = .connecting
        queue.async {
            self.close()
            let parts = a.split(separator: ":")
            self.host = parts.count == 2 ? String(parts[0]) : a
            self.port = parts.count == 2 ? UInt16(parts[1]) ?? 9910 : 9910
            self.tries = 0; self.nextTry = .distantPast
            self.connect()
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(100))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            self.timer = t
        }
    }

    func stop() {
        state = .off
        session = ATEMSession()
        queue.async { self.close() }
    }

    private func close() {
        generation += 1
        timer?.cancel(); timer = nil
        conn?.cancel(); conn = nil
    }

    private func connect() {
        conn?.cancel()
        generation += 1
        let gen = generation
        live = ATEMSession(session: UInt16.random(in: 1...0x7FFF))
        began = Date(); heard = Date()
        guard let p = NWEndpoint.Port(rawValue: port), !host.isEmpty else { return }
        let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: .udp)
        conn = c
        c.stateUpdateHandler = { [weak self, weak c] s in
            guard let self, let c, self.generation == gen else { return }
            if case .ready = s { c.send(content: Data(self.live.greeting), completion: .idempotent) }
            if case .failed = s { self.heard = .distantPast }
        }
        c.start(queue: queue)
        receive(c, gen)
    }

    private func receive(_ c: NWConnection, _ gen: Int) {
        c.receiveMessage { [weak self] data, _, _, err in
            guard let self, self.generation == gen else { return }
            if let data {
                self.heard = Date()
                let was = (self.live.phase, self.live.changes)
                for r in self.live.receive([UInt8](data)) { c.send(content: Data(r), completion: .idempotent) }
                if self.live.phase == .ready { self.tries = 0 }
                if (self.live.phase, self.live.changes) != was { self.publish() }
            }
            if err == nil { self.receive(c, gen) } else { self.heard = .distantPast }     // refused: tried again below
        }
    }

    private func tick() {
        let now = Date()
        if nextTry > now { return }
        if live.phase == .greeting, now.timeIntervalSince(heard) < Self.silence, let c = conn, case .ready = c.state,
           now.timeIntervalSince(began) > 1 {
            c.send(content: Data(live.greeting), completion: .idempotent)         // the first one may have been lost
        }
        if now.timeIntervalSince(heard) > Self.silence || live.phase == .full {
            let full = live.phase == .full
            if conn != nil {
                generation += 1
                conn?.cancel(); conn = nil
                live = ATEMSession()
                publish(full ? .full : .silent)
                nextTry = now + [1, 2, 4, 8, 15][min(tries, 4)]
                tries += 1
            } else { connect() }
        }
    }

    private func publish(_ s: State? = nil) {
        let copy = live
        let st = s ?? (copy.phase == .ready ? .ready : .connecting)
        DispatchQueue.main.async {
            guard self.state != .off else { return }
            self.state = st
            self.session = copy
            self.onChange?()
        }
    }
}

/// Receives TSL tally on one port, UDP and TCP together.
final class TSLLink {
    var onChange: (() -> Void)?                                  // main
    private(set) var tallies: [Int: (tally: IntercomTally, text: String)] = [:]      // main
    /// nil = listening; else why not.
    private(set) var problem: String?
    private(set) var running = false

    private let queue = DispatchQueue(label: "HongMix.intercom.tsl", qos: .utility)
    private var listeners: [NWListener] = []                     // queue, like everything below
    private struct Peer { var conn: NWConnection; var stream: TSLStream?; let id: Int; let host: String; var heard = Date() }
    private var watch = TSLWatch(), ids = 0
    private let lock = NSLock()
    private var last: Double?                                    // lock
    /// A clock that goes on while the Mac sleeps.
    private static var now: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9 }
    /// Seconds since the last packet from any TSL sender; nil = none yet.
    var quiet: Double? { lock.withLock { last }.map { max(0, Self.now - $0) } }
    /// The switch "unknown when the signal stops". Changes at once, without a restart: the tallies stay.
    func unknownWhenSilent(_ on: Bool) { queue.async { self.strict = on; self.watch.strict = on } }
    private var strict = false
    private var peers: [ObjectIdentifier: Peer] = [:]
    private var redIsFirst = true
    private var timer: DispatchSourceTimer?
    private var generation = 0

    private var waiting: [Int: (tally: IntercomTally, text: String)] = [:], told = 0.0, telling = false

    static let maxPeers = 32, maxAddresses = TSLWatch.addresses

    func start(port: Int, redIsFirst: Bool) {
        running = true; problem = nil; tallies = [:]
        queue.async {
            self.close()
            self.redIsFirst = redIsFirst
            let gen = self.generation
            guard let p = UInt16(exactly: port).flatMap(NWEndpoint.Port.init(rawValue:)), port > 0 else { self.fail(L("포트를 1–65535로 적으세요"), gen); return }
            for tcp in [false, true] {
                // a pulled cable closes nothing: after half a minute without an answer the connection counts as ended
                let o = NWProtocolTCP.Options(); o.enableKeepalive = true; o.keepaliveIdle = 15; o.keepaliveInterval = 5; o.keepaliveCount = 3
                let params: NWParameters = tcp ? NWParameters(tls: nil, tcp: o) : .udp
                params.allowLocalEndpointReuse = true
                guard let l = try? NWListener(using: params, on: p) else { self.fail(L("이 포트를 열 수 없습니다"), gen); continue }
                l.stateUpdateHandler = { [weak self] s in
                    if case .failed = s { self?.fail(L("이 포트를 열 수 없습니다"), gen) }
                }
                l.newConnectionHandler = { [weak self] c in self?.accept(c, tcp: tcp, gen) }
                l.start(queue: self.queue)
                self.listeners.append(l)
            }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            self.timer = t
        }
    }

    func stop() {
        running = false; problem = nil; tallies = [:]
        queue.async { self.close() }
    }

    private func close() {
        generation += 1
        timer?.cancel(); timer = nil
        for l in listeners { l.cancel() }
        for p in peers.values { p.conn.cancel() }
        listeners = []; peers = [:]; waiting = [:]; watch = TSLWatch(); watch.strict = strict
        lock.withLock { last = nil }
    }

    private func fail(_ why: String, _ gen: Int) {
        guard gen == generation else { return }
        DispatchQueue.main.async { guard self.running else { return }; self.problem = why; self.onChange?() }
    }

    private func accept(_ c: NWConnection, tcp: Bool, _ gen: Int) {
        guard gen == generation else { c.cancel(); return }
        // full: the one silent for the longest time leaves, a UDP sender first (its next message brings it back)
        if peers.count >= Self.maxPeers, let old = peers.min(by: { a, b in
            (a.value.stream == nil) != (b.value.stream == nil) ? a.value.stream == nil : a.value.heard < b.value.heard }) { leave(old.key) }
        let key = ObjectIdentifier(c)
        var s = TSLStream(); s.redIsFirst = redIsFirst
        ids += 1
        let host = Self.host(c.endpoint)
        peers[key] = Peer(conn: c, stream: tcp ? s : nil, id: ids, host: host)
        if tcp { watch.opened(ids, host, now: Self.now) }
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: self?.gone(key)
            default: break
            }
        }
        c.start(queue: queue)
        read(c, key, tcp: tcp)
    }

    /// The sender without its port; an IPv4 address looks the same on both kinds of socket.
    private static func host(_ e: NWEndpoint) -> String {
        guard case .hostPort(let h, _) = e else { return "\(e)" }
        if case .ipv6(let a) = h, let four = a.asIPv4 { return "\(four)" }
        return "\(h)"
    }

    private func read(_ c: NWConnection, _ key: ObjectIdentifier, tcp: Bool) {
        let done: (Data?, Bool, NWError?) -> Void = { [weak self] data, end, err in
            guard let self, self.peers[key] != nil else { return }
            if let data, !data.isEmpty { self.take([UInt8](data), key) }
            if err != nil || end { c.cancel(); self.gone(key, clean: err == nil); return }
            self.read(c, key, tcp: tcp)
        }
        if tcp { c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { d, _, end, err in done(d, end, err) } }
        else { c.receiveMessage { d, _, _, err in done(d, false, err) } }
    }

    private func take(_ d: [UInt8], _ key: ObjectIdentifier) {
        guard var p = peers[key] else { return }
        let l = p.stream?.feed(d) ?? TSLParser.datagram(d, redIsFirst: redIsFirst)
        p.heard = Date(); peers[key] = p
        let v = watch.hear(p.host, p.stream != nil ? p.id : nil, l, now: Self.now)
        lock.withLock { last = watch.last }
        if !v.isEmpty { put(v) }
    }

    private func gone(_ key: ObjectIdentifier, clean: Bool = false) {
        guard let p = peers.removeValue(forKey: key), p.stream != nil else { return }
        watch.closed(p.id, clean: clean, now: Self.now)
    }
    /// Closed here: no tally is lost by it. A UDP sender's next message makes a new one.
    private func leave(_ key: ObjectIdentifier) {
        guard let p = peers[key] else { return }
        gone(key, clean: true)
        p.conn.cancel()
    }

    private func tick() {
        for (k, p) in peers where p.stream == nil && -p.heard.timeIntervalSinceNow > 30 { leave(k) }
        let v = watch.tick(Self.now)
        if !v.isEmpty { put(v) }
    }

    /// The first change goes on at once, those within the next 40 ms together: a flood costs the main thread 25 looks a second.
    private func put(_ l: [Int: (tally: IntercomTally, text: String)]) {
        for (k, v) in l { waiting[k] = (v.tally, v.text.isEmpty ? waiting[k]?.text ?? "" : v.text) }
        guard !telling else { return }
        telling = true
        queue.asyncAfter(deadline: .now() + max(0, told + 0.04 - ProcessInfo.processInfo.systemUptime)) { [weak self] in
            guard let self else { return }
            self.telling = false
            let l = self.waiting
            self.waiting = [:]; self.told = ProcessInfo.processInfo.systemUptime
            self.tell(l)
        }
    }
    private func tell(_ l: [Int: (tally: IntercomTally, text: String)]) {
        DispatchQueue.main.async {
            guard self.running else { return }
            for (k, v) in l where self.tallies[k] != nil || self.tallies.count < Self.maxAddresses { self.tallies[k] = (v.tally, v.text.isEmpty ? self.tallies[k]?.text ?? "" : v.text) }
            self.onChange?()
        }
    }
}
