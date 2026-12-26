import Foundation
import Network

/// 2.9.6 CCU v7: sends CCUWire messages to network cameras (HTTP for Blackmagic REST / Panasonic AW / Canon XC,
/// UDP for the ATEM) and reads Blackmagic values back. One serial queue per camera, so commands arrive in order;
/// the panel's coalescer keeps it at ≈13 commands / s. Nothing here touches the render or audio threads.
/// Results come back on the main thread.
final class CCUNetLink {
    static let shared = CCUNetLink()

    struct Target: Equatable {
        var brand: CameraBrand
        var host: String
        var port: Int
        var cameraID: Int
    }

    /// One HTTP answer / failure: path, status (0 = no answer), JSON body.
    typealias Reply = (path: String, status: Int, json: Any?)

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 1.5
        c.timeoutIntervalForResource = 3
        c.httpMaximumConnectionsPerHost = 1
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()
    private var queues: [UUID: DispatchQueue] = [:]
    private var atems: [UUID: ATEMClient] = [:]
    private let lock = NSLock()
    private var reading: Set<UUID> = []       // lock
    /// A read is still waiting for its answer (a camera that is off takes seconds: don't pile more up behind it).
    func isReading(_ id: UUID) -> Bool { lock.lock(); defer { lock.unlock() }; return reading.contains(id) }
    /// An ATEM link came up or was lost (main thread): the panel's status.
    var onLink: ((UUID, Bool) -> Void)?

    private func queue(_ id: UUID) -> DispatchQueue {
        lock.lock(); defer { lock.unlock() }
        if let q = queues[id] { return q }
        let q = DispatchQueue(label: "ccu.net.\(id.uuidString.prefix(8))", qos: .utility)
        queues[id] = q
        return q
    }

    /// Send in order (on the camera's queue). `done` on main with every reply.
    func send(_ wires: [CCUWire], to t: Target, camera id: UUID, done: (([Reply]) -> Void)? = nil) {
        guard !wires.isEmpty, !t.host.isEmpty else { return }
        queue(id).async { [weak self] in
            guard let self else { return }
            var replies: [Reply] = []
            for w in wires {
                switch w {
                case .http(let m, let path, let body): replies.append(self.http(m, path, body, t))
                case .pause(let s): Thread.sleep(forTimeInterval: s)
                case .atem(let c, let p, let ty, let vals):
                    let msg = CCUATEM.ccmd(source: UInt8(clamping: t.cameraID), category: c, parameter: p, type: ty, values: vals)
                    let ok = self.atem(id, t).send(msg)
                    replies.append(("CCmd \(c).\(p)", ok ? 200 : 0, nil))
                case .visca: break   // VISCA goes through the PTZ link (CCUEngine)
                }
            }
            if let done { DispatchQueue.main.async { done(replies) } }
        }
    }

    /// GET one path (Blackmagic read-back), answer on main.
    func read(_ path: String, from t: Target, camera id: UUID, done: @escaping (Reply) -> Void) {
        lock.lock(); reading.insert(id); lock.unlock()
        queue(id).async { [weak self] in
            guard let self else { return }
            let r = self.http("GET", "/control/api/v1" + path, nil, t)
            self.lock.lock(); self.reading.remove(id); self.lock.unlock()
            DispatchQueue.main.async { done(r) }
        }
    }

    /// The connection sheet's Test: one harmless request; answer on main ("" = OK, else the problem).
    func test(_ t: Target, camera id: UUID, done: @escaping (String) -> Void) {
        queue(id).async { [weak self] in
            guard let self else { return }
            var problem = ""
            if t.brand == .atem {
                problem = self.atem(id, t).connect(wait: 1.5, force: true) ? "" : "no answer"
            } else if case .http(let m, let p, let b)? = CCUNet.probe(t.brand) {
                let r = self.http(m, p, b, t)
                problem = r.status == 0 ? "no answer" : (200..<300).contains(r.status) ? "" : "HTTP \(r.status)"
            }
            DispatchQueue.main.async { done(problem) }
        }
    }

    func forget(_ id: UUID) {
        lock.lock(); let a = atems.removeValue(forKey: id); lock.unlock()
        a?.close()
    }

    // MARK: HTTP (synchronous on the camera's queue)

    private func http(_ method: String, _ path: String, _ body: String?, _ t: Target) -> Reply {
        let host = t.host.contains(":") && !t.host.hasPrefix("[") ? "[\(t.host)]" : t.host
        guard let url = URL(string: "http://\(host):\(t.port)\(path)") else { return (path, 0, nil) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let body {
            req.httpBody = Data(body.utf8)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let sem = DispatchSemaphore(value: 0)
        var out: Reply = (path, 0, nil)
        session.dataTask(with: req) { data, resp, _ in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let json = data.flatMap { $0.isEmpty ? nil : try? JSONSerialization.jsonObject(with: $0) }
            out = (path, code, json)
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 3.5)
        return out
    }

    private func atem(_ id: UUID, _ t: Target) -> ATEMClient {
        lock.lock(); defer { lock.unlock() }
        if let a = atems[id], a.host == t.host, a.port == t.port { return a }
        atems[id]?.close()
        let a = ATEMClient(host: t.host, port: t.port)
        a.onState = { [weak self] up in DispatchQueue.main.async { self?.onLink?(id, up) } }
        atems[id] = a
        return a
    }
}

/// The smallest ATEM client camera control needs: hello, session, acknowledge what the switcher sends, send
/// commands with acknowledge requested. Experimental (no retransmit): built from the community protocol notes.
/// A link that goes quiet (switcher restarted, cable out) is dropped and made again with back-off.
final class ATEMClient {
    let host: String
    let port: Int
    /// A switcher sends packets all the time: this long without one = the link is dead.
    private let silence: TimeInterval
    /// Link up / lost, called on the client queue.
    var onState: ((Bool) -> Void)?
    private let q = DispatchQueue(label: "ccu.atem", qos: .utility)
    // q only:
    private var conn: NWConnection?
    private var session: UInt16 = 0x53AB
    private var nextID: UInt16 = 1
    private var ready = false
    private var closed = false
    private var lastRx: UInt64 = 0
    private var retryDelay: TimeInterval = 1
    private var retry: DispatchWorkItem?          // the next hello (a switcher that is off gets one every ≤ 10 s)
    private var deadline: DispatchWorkItem?       // no answer to this hello
    private var watchdog: DispatchSourceTimer?
    private var waiters: [DispatchSemaphore] = []

    init(host: String, port: Int, silence: TimeInterval = 5) {
        self.host = host
        self.port = port
        self.silence = silence
    }

    var isReady: Bool { q.sync { ready } }

    /// Hello and wait for the switcher's answer. While a retry is waiting its turn this says false at once
    /// (`force`: the Test button, try now). Never call on the main thread.
    func connect(wait: Double, force: Bool = false) -> Bool {
        let sem = DispatchSemaphore(value: 0)
        let now: Bool? = q.sync {
            if ready { return true }
            if closed || (!force && (retry != nil || (conn != nil && retryDelay > 1))) { return false }
            if conn == nil { open(wait: wait) }
            waiters.append(sem)
            return nil
        }
        if let now { return now }
        _ = sem.wait(timeout: .now() + wait + 0.1)
        return isReady
    }

    func send(_ ccmd: [UInt8]) -> Bool {
        guard connect(wait: 1.5) else { return false }
        return q.sync {
            guard ready, let c = conn else { return false }
            let id = nextID
            nextID = nextID >= 0x7FFF ? 1 : nextID + 1
            c.send(content: Data(CCUATEM.packet(flags: CCUATEM.flagAckRequest, session: session, id: id, payload: ccmd)),
                   completion: .contentProcessed { _ in })
            return true
        }
    }

    func close() {
        q.async {
            self.closed = true
            self.retry?.cancel(); self.retry = nil
            self.tearDown()
        }
    }

    // MARK: client queue

    private func open(wait: Double) {
        retry?.cancel(); retry = nil
        session = 0x53AB
        nextID = 1
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? 9910, using: .udp)
        conn = c
        c.start(queue: q)
        receive(c)
        c.send(content: Data(CCUATEM.hello), completion: .contentProcessed { _ in })
        let d = DispatchWorkItem { [weak self] in self?.lost() }
        deadline = d
        q.asyncAfter(deadline: .now() + wait, execute: d)
    }

    private func tearDown() {
        deadline?.cancel(); deadline = nil
        watchdog?.cancel(); watchdog = nil
        conn?.cancel(); conn = nil
        ready = false
        waiters.forEach { $0.signal() }
        waiters = []
    }

    /// No answer, a receive error or silence: drop it and say hello again later.
    private func lost() {
        let was = ready
        tearDown()
        guard !closed, retry == nil else { return }
        let r = DispatchWorkItem { [weak self] in
            guard let self, !self.closed, self.conn == nil else { return }
            self.open(wait: 1.5)
        }
        retry = r
        q.asyncAfter(deadline: .now() + retryDelay, execute: r)
        retryDelay = min(10, retryDelay * 2)
        if was { onState?(false) }
    }

    private func came() {
        deadline?.cancel(); deadline = nil
        ready = true
        retryDelay = 1
        let t = DispatchSource.makeTimerSource(queue: q)
        let every = min(1, silence / 4)
        t.schedule(deadline: .now() + every, repeating: every)
        t.setEventHandler { [weak self] in
            guard let self, self.ready else { return }
            if Double(DispatchTime.now().uptimeNanoseconds &- self.lastRx) / 1e9 > self.silence { self.lost() }
        }
        watchdog = t
        t.resume()
        waiters.forEach { $0.signal() }
        waiters = []
        onState?(true)
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self] data, _, _, err in
            guard let self, c === self.conn else { return }
            if let d = data, d.count >= 12 {
                let b = [UInt8](d)
                let flags = b[0] >> 3
                self.session = UInt16(b[2]) << 8 | UInt16(b[3])
                let pid = UInt16(b[10]) << 8 | UInt16(b[11])
                if flags & CCUATEM.flagHello != 0 || flags & CCUATEM.flagAckRequest != 0 {
                    c.send(content: Data(CCUATEM.packet(flags: CCUATEM.flagAckReply, session: self.session, ack: pid)),
                           completion: .contentProcessed { _ in })
                }
                self.lastRx = DispatchTime.now().uptimeNanoseconds
                if !self.ready { self.came() }
            }
            if err == nil { self.receive(c) } else { self.lost() }
        }
    }
}
