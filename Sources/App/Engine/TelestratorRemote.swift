import Foundation
import Network
import QuartzCore
import os

/// The presenter's page on the web server, with its own link key (it opens nothing else):
///   /telestrator?key=         page (tablet or touch screen)
///   /telestrator/ws?key=      drawings and transport in, fragments and tally out (TeleMessage)
///   /telestrator/clip?key=&id=   the small copy the page plays itself, /telestrator/thumb the picture for its button
///   /telestrator/live?key=    Program, to follow the match
enum TelestratorRemote {
    static let tokenKey = "telestratorToken"
    static var token: String {
        if let t = UserDefaults.standard.string(forKey: tokenKey), !t.isEmpty { return t }
        return newToken()
    }
    @discardableResult static func newToken() -> String {
        let t = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        UserDefaults.standard.set(t, forKey: tokenKey)
        return t
    }
    static func isPath(_ p: String) -> Bool { p == "/telestrator" || p.hasPrefix("/telestrator/") }
    static var link: String { PrompterRemote.link("/telestrator?key=\(token)") }

    /// HTTP queue, after the server's own address and cross-site checks.
    static func handle(_ conn: NWConnection, _ path: String, _ q: [String: String], headers: [String: String], queue: DispatchQueue,
                       reply: @escaping (String, String, Data, String) -> Void) {
        func say(_ s: String, _ m: String) { reply(s, "text/plain; charset=utf-8", Data(m.utf8), "") }
        guard WebFeature.telestrator.isOn else { return say("404 Not Found", "the Telestrator link is off (HongMix › Settings › Web server)") }
        guard TalentAccess.keyMatches(q["key"], token: token) else { return say("403 Forbidden", "invalid or expired link") }
        switch path {
        case "/telestrator", "/telestrator/":
            reply("200 OK", "text/html; charset=utf-8", Data(TelestratorPage.html().utf8), "Cache-Control: no-store\r\n")
        case "/telestrator/ws":
            guard headers["upgrade"]?.lowercased() == "websocket", let k = headers["sec-websocket-key"] else { return say("426 Upgrade Required", "WebSocket only") }
            TeleSocket(conn, queue: queue, page: q["page"] ?? "", auto: q["auto"] == "1").start(k)
        case "/telestrator/clip", "/telestrator/thumb":
            guard let id = q["id"].flatMap(UUID.init(uuidString:)) else { return say("404 Not Found", "no such fragment") }
            let f = Telestrator.files(id), clip = path.hasSuffix("clip")
            DispatchQueue.global(qos: .userInitiated).async {
                guard let d = try? Data(contentsOf: clip ? f.tablet : f.thumb, options: .alwaysMapped) else { return say("404 Not Found", "no such fragment") }
                reply("200 OK", clip ? "video/mp4" : "image/jpeg", d, "Cache-Control: private, max-age=86400\r\n")
            }
        case "/telestrator/live": WebStreamHub.shared.attach(conn, query: ["source": "program"], large: true)
        default: say("404 Not Found", "not found")
        }
    }
}

/// The page's connection. Drawings and positions go straight to the player, not over the main thread.
final class TeleSocket: @unchecked Sendable {
    private let conn: NWConnection, queue: DispatchQueue
    let page: String, auto: Bool        // which page; auto: it came back by itself (nobody asked for this screen)
    private let key = TelestratorRemote.token
    private var buffer = Data()
    private let state = OSAllocatedUnfairLock(initialState: (active: true, closed: false, flying: 0))
    /// false: another tablet took over.
    var active: Bool { get { state.withLock { $0.active } } set { state.withLock { $0.active = newValue } } }

    init(_ c: NWConnection, queue q: DispatchQueue, page p: String, auto a: Bool) { conn = c; queue = q; page = p; auto = a }

    /// A new link, the page or remote control switched off: also for a screen that is already connected.
    var allowed: Bool { key == TelestratorRemote.token && WebFeature.telestrator.isOn && APIAccess.permits(conn) }

    func start(_ key: String) {
        conn.send(content: Data(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: "
                                 + WebSocketFrame.acceptKey(key) + "\r\n\r\n").utf8), completion: .contentProcessed { _ in })
        DispatchQueue.main.async { MainActor.assumeIsolated { Telestrator.shared.take(self) } }
        receive()
    }

    func send(_ s: String) {
        // a tablet that stopped reading: close it, it reconnects and gets everything anew
        guard state.withLock({ $0.flying += 1; return !$0.closed && $0.flying < 100 }) else { return close() }
        conn.send(content: WebSocketFrame.text(s), completion: .contentProcessed { [weak self] e in
            self?.state.withLock { $0.flying -= 1 }
            if e != nil { self?.close() }
        })
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { d, _, done, err in
            if let d { self.buffer.append(d) }
            while true {
                let r = WebSocketFrame.decode(self.buffer, limit: TeleMessage.limit)
                if r.tooBig { return self.close() }
                guard let f = r.frame else { break }
                self.buffer = Data(self.buffer.dropFirst(f.length))
                switch f.opcode {
                case 0x1: self.got(f.payload)
                case 0x8: return self.close()
                case 0x9: self.conn.send(content: WebSocketFrame.encode(opcode: 0xA, f.payload), completion: .idempotent)
                default: break
                }
            }
            if done || err != nil { return self.close() }
            self.receive()
        }
    }

    private func got(_ d: Data) {
        guard active, let m = TeleMessage.read(d) else { return }
        switch m.op {
        case "play", "ink", "pts", "laser":
            TelePlayer.shared.apply(m) { [weak self] at in self?.send(#"{"op":"hold","t":[\#(at.map { String(format: "%.4f", $0) }.joined(separator: ","))]}"#) }
        case "ping": send(#"{"op":"pong"}"#)
        default: DispatchQueue.main.async { MainActor.assumeIsolated { Telestrator.shared.handle(m) } }
        }
    }

    func close() {
        guard state.withLock({ let was = $0.closed; $0.closed = true; return !was }) else { return }
        conn.cancel()
        DispatchQueue.main.async { MainActor.assumeIsolated { Telestrator.shared.gone(self) } }
    }
}
