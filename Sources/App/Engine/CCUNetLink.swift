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
        queue(id).async { [weak self] in
            guard let self else { return }
            let r = self.http("GET", "/control/api/v1" + path, nil, t)
            DispatchQueue.main.async { done(r) }
        }
    }

    /// The connection sheet's Test: one harmless request; answer on main ("" = OK, else the problem).
    func test(_ t: Target, camera id: UUID, done: @escaping (String) -> Void) {
        queue(id).async { [weak self] in
            guard let self else { return }
            var problem = ""
            if t.brand == .atem {
                problem = self.atem(id, t).connect(wait: 1.5) ? "" : "no answer"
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
        atems[id] = a
        return a
    }
}

/// The smallest ATEM client camera control needs: hello, session, acknowledge what the switcher sends, send
/// commands with acknowledge requested. Experimental (no retransmit): built from the community protocol notes.
final class ATEMClient {
    let host: String
    let port: Int
    private var conn: NWConnection?
    private let q = DispatchQueue(label: "ccu.atem", qos: .utility)
    private var session: UInt16 = 0x53AB
    private var nextID: UInt16 = 1
    private var ready = false
    private let readySem = DispatchSemaphore(value: 0)

    init(host: String, port: Int) { self.host = host; self.port = port }

    /// Hello and wait for the switcher's answer.
    func connect(wait: Double) -> Bool {
        if ready { return true }
        if conn == nil {
            let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? 9910, using: .udp)
            conn = c
            c.start(queue: q)
            receive()
        }
        conn?.send(content: Data(CCUATEM.hello), completion: .contentProcessed { _ in })
        return readySem.wait(timeout: .now() + wait) == .success || ready
    }

    func send(_ ccmd: [UInt8]) -> Bool {
        guard connect(wait: 1.5) else { return false }
        let id = nextID
        nextID = nextID >= 0x7FFF ? 1 : nextID + 1
        conn?.send(content: Data(CCUATEM.packet(flags: CCUATEM.flagAckRequest, session: session, id: id, payload: ccmd)),
                   completion: .contentProcessed { _ in })
        return true
    }

    func close() { conn?.cancel(); conn = nil; ready = false }

    private func receive() {
        conn?.receiveMessage { [weak self] data, _, _, err in
            guard let self else { return }
            if let d = data, d.count >= 12 {
                let b = [UInt8](d)
                let flags = b[0] >> 3
                self.session = UInt16(b[2]) << 8 | UInt16(b[3])
                let pid = UInt16(b[10]) << 8 | UInt16(b[11])
                if flags & CCUATEM.flagHello != 0 || flags & CCUATEM.flagAckRequest != 0 {
                    self.conn?.send(content: Data(CCUATEM.packet(flags: CCUATEM.flagAckReply, session: self.session, ack: pid)),
                                    completion: .contentProcessed { _ in })
                }
                if !self.ready { self.ready = true; self.readySem.signal() }
            }
            if err == nil { self.receive() }
        }
    }
}
