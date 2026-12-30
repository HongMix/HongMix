import Foundation
import Network

/// The intercom's server on this Mac (127.0.0.1 only, its own random port): the hub page under a secret path, the
/// WebSocket the hub page talks through, and a test copy of the phone page for browsers on this Mac.
final class IntercomServer {
    static let page = "intercom-phone", hub = "intercom-hub"
    /// The SDK line in both pages; a local file takes its place in offline tests.
    static let sdkMark = "<!--sdk-->"

    var onText: (([String: Any]) -> Void)?               // main: the hub's messages, read on the server queue
    var onMix: ((UnsafeRawBufferPointer) -> Void)?       // server queue: the Mac's own sound, Int16 mono
    var onClosed: (() -> Void)?                          // main: the hub's socket closed
    var onFailed: (() -> Void)?                          // main: the server cannot run (any more)
    /// Offline tests: a file with the SDK (nil = the CDN).
    var sdkFile: URL?

    let queue = DispatchQueue(label: "HongMix.intercom.server", qos: .userInteractive)
    private let token = IntercomDoc.random(24)
    private(set) var port: UInt16 = 0                    // main
    private var listener: NWListener?                    // main
    private var conns: [ObjectIdentifier: NWConnection] = [:]      // queue, like everything below
    private var socket: NWConnection?
    private var buffer = Data()
    private var inFlight = 0
    private static let maxInFlight = 262_144             // sound and picture beyond this are dropped, messages never

    var hubURL: String { "http://127.0.0.1:\(port)/\(token)/hub.html" }
    /// The phone page for browsers on this Mac (a microphone needs https or localhost).
    var localPage: String { "http://localhost:\(port)/phone.html" }

    func start(_ ready: @escaping () -> Void) {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        if let t = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options { t.noDelay = true }
        guard let l = try? NWListener(using: params) else { DispatchQueue.main.async { self.onFailed?() }; return }
        listener = l
        l.stateUpdateHandler = { [weak self, weak l] s in
            DispatchQueue.main.async {
                guard let self, let l, self.listener === l else { return }
                switch s {
                case .ready where self.port == 0: self.port = l.port?.rawValue ?? 0; ready()
                case .failed(let e): AppLog.info("Intercom: local server failed: \(e)"); self.onFailed?()
                default: break
                }
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.start(queue: queue)
    }

    func stop() {
        onText = nil; onClosed = nil; onFailed = nil
        listener?.cancel(); listener = nil
        port = 0
        queue.async {
            self.onMix = nil
            for c in self.conns.values { c.cancel() }
            self.conns = [:]
            self.socket = nil
        }
    }

    // MARK: HTTP

    private func accept(_ c: NWConnection) {
        guard conns.count < 32 else { c.cancel(); return }
        let key = ObjectIdentifier(c)
        conns[key] = c
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: self?.closed(key)
            default: break
            }
        }
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { [weak self, weak c] in
            if let self, let c, self.conns[key] != nil, self.socket !== c { c.cancel() }
        }
        request(c, Data())
    }

    private func closed(_ key: ObjectIdentifier) {
        guard let c = conns.removeValue(forKey: key), c === socket else { return }
        socket = nil
        DispatchQueue.main.async { self.onClosed?() }
    }

    private func request(_ c: NWConnection, _ have: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] d, _, end, err in
            guard let self else { c.cancel(); return }
            let buf = have + (d ?? Data())
            guard let stop = buf.range(of: Data("\r\n\r\n".utf8)) else {
                if end || err != nil || buf.count > 8192 { c.cancel() } else { self.request(c, buf) }
                return
            }
            let lines = String(decoding: buf[..<stop.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let first = lines[0].split(separator: " ")
            guard first.count >= 2, first[0] == "GET" else { c.cancel(); return }
            var head: [String: String] = [:]
            for l in lines.dropFirst() {
                guard let i = l.firstIndex(of: ":") else { continue }
                head[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
            }
            // only by these names: another site cannot reach in under its own name (DNS rebinding)
            let host = (head["host"] ?? "").split(separator: ":").first.map(String.init) ?? ""
            guard host == "127.0.0.1" || host == "localhost" else { c.cancel(); return }
            let path = String(first[1].split(separator: "?").first ?? "")
            switch path {
            case "/\(self.token)/hub.html": self.reply(c, "text/html; charset=utf-8", self.html(Self.hub))
            case "/phone.html": self.reply(c, "text/html; charset=utf-8", self.html(Self.page).map(Self.forTests))
            case "/sdk.js": self.reply(c, "text/javascript", self.sdkFile.flatMap { try? Data(contentsOf: $0) })
            case "/\(self.token)/ws":
                guard let k = head["sec-websocket-key"], head["origin"]?.hasPrefix("http://127.0.0.1:") == true else { c.cancel(); return }
                self.upgrade(c, k, rest: Data(buf[stop.upperBound...]))
            default: self.reply(c, "text/plain", nil)
            }
        }
    }

    /// The page's own policy lets it speak only to the real handshake server; browsers on this Mac may use the one of the tests, too.
    static func forTests(_ page: Data) -> Data {
        Data(String(decoding: page, as: UTF8.self).replacingOccurrences(of: "; connect-src ", with: "; connect-src ws://127.0.0.1:* ")
            .replacingOccurrences(of: "\"default-src 'none'; script-src ", with: "\"default-src 'none'; script-src 'self' ").utf8)
    }

    private func html(_ name: String) -> Data? {
        guard let u = Bundle.main.url(forResource: name, withExtension: "html"), var s = try? String(contentsOf: u, encoding: .utf8) else { return nil }
        if sdkFile != nil, let a = s.range(of: Self.sdkMark), let b = s.range(of: "</script>", range: a.upperBound..<s.endIndex) {
            s.replaceSubrange(a.lowerBound..<b.upperBound, with: "<script src=\"/sdk.js\"></script>")
        }
        return Data(s.utf8)
    }

    private func reply(_ c: NWConnection, _ type: String, _ body: Data?) {
        let b = body ?? Data("not found".utf8)
        var r = Data("HTTP/1.1 \(body == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: \(type)\r\nContent-Length: \(b.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n".utf8)
        r.append(b)
        c.send(content: r, completion: .contentProcessed { _ in c.cancel() })
    }

    // MARK: WebSocket

    private func upgrade(_ c: NWConnection, _ key: String, rest: Data) {
        if let old = socket { socket = nil; conns[ObjectIdentifier(old)] = nil; old.cancel() }        // a reloaded hub page
        socket = c
        buffer = rest
        inFlight = 0
        let head = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(WebSocketFrame.acceptKey(key))\r\n\r\n"
        c.send(content: Data(head.utf8), completion: .idempotent)
        frames(c)
        DispatchQueue.main.async { self.onText?(["op": "hub"]) }
        read(c)
    }

    private func read(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, end, err in
            guard let self, self.socket === c else { c.cancel(); return }
            if let d { self.buffer.append(d) }
            self.frames(c)
            if end || err != nil { c.cancel() } else { self.read(c) }
        }
    }

    private func frames(_ c: NWConnection) {
        while true {
            let r = WebSocketFrame.decode(buffer)
            if r.tooBig { c.cancel(); return }
            guard let f = r.frame else { return }
            buffer = Data(buffer.dropFirst(f.length))
            switch f.opcode {
            case 0x1: if let m = IntercomRoom.parse(f.payload) { DispatchQueue.main.async { self.onText?(m) } }
            case 0x2:
                if f.payload.first == 3 { f.payload.withUnsafeBytes { b in onMix?(UnsafeRawBufferPointer(rebasing: b[1...])) } }
            case 0x8: c.cancel(); return
            case 0x9: c.send(content: WebSocketFrame.encode(opcode: 0xA, f.payload), completion: .idempotent)
            default: break
            }
        }
    }

    /// Any thread. A message to the hub page.
    func send(_ m: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(m), let d = try? JSONSerialization.data(withJSONObject: m) else { return }
        queue.async { self.socket?.send(content: WebSocketFrame.encode(opcode: 1, d), completion: .idempotent) }
    }

    /// Server queue. Sound or picture: dropped (false) when the page does not keep up.
    @discardableResult func sendBinary(_ d: Data) -> Bool {
        guard let c = socket, inFlight < Self.maxInFlight else { return false }
        let n = d.count
        inFlight += n
        c.send(content: WebSocketFrame.encode(opcode: 2, d), completion: .contentProcessed { [weak self] _ in
            guard let self, self.socket === c else { return }
            self.inFlight -= n
        })
        return true
    }
}
