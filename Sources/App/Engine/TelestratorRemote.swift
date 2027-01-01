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

    /// The page answers only while there is a Telestrator input, or once its window has been opened (and the link is on).
    private static let used = OSAllocatedUnfairLock(initialState: (inputs: Set<ObjectIdentifier>(), window: false))
    static func input(_ i: ObjectIdentifier, on: Bool) { used.withLock { if on { $0.inputs.insert(i) } else { $0.inputs.remove(i) } } }
    static func windowOpened() { used.withLock { $0.window = true } }
    static var answers: Bool { WebFeature.telestrator.isOn && used.withLock { $0.window || !$0.inputs.isEmpty } }

    /// Every connection the page holds open (drawing socket, also a displaced one, live picture, clip download) with
    /// the key it came in with, so a new link or "off" closes all of them.
    private static let held = OSAllocatedUnfairLock(uncheckedState: [(conn: NWConnection, key: String)]())
    private static func over(_ c: NWConnection) -> Bool { switch c.state { case .cancelled, .failed: true; default: false } }
    static func keep(_ c: NWConnection, key: String) { held.withLockUnchecked { $0.removeAll { over($0.conn) }; $0.append((c, key)) } }
    static var openCount: Int { held.withLockUnchecked { $0.removeAll { over($0.conn) }; return $0.count } }
    static func sweep() {
        let on = answers, t = token
        let gone = held.withLockUnchecked { l -> [NWConnection] in
            l.removeAll { over($0.conn) }
            let g = l.filter { !on || $0.key != t || !APIAccess.permits($0.conn) }.map(\.conn)
            l.removeAll { e in g.contains { $0 === e.conn } }
            return g
        }
        for c in gone { c.forceCancel() }
    }

    /// HTTP queue, after the server's own address and cross-site checks.
    /// `handOver`: the connection leaves the server's count of open requests (the live picture has its own limit).
    static func handle(_ conn: NWConnection, _ path: String, _ q: [String: String], headers: [String: String], queue: DispatchQueue,
                       handOver: () -> Void, reply: @escaping (String, String, Data, String) -> Void) {
        func say(_ s: String, _ m: String) { reply(s, "text/plain; charset=utf-8", Data(m.utf8), "") }
        guard WebFeature.telestrator.isOn else { return say("404 Not Found", "the Telestrator link is off (HongMix › Settings › Web server)") }
        guard answers else { return say("404 Not Found", "the Telestrator link is off until there is a Telestrator input (or open Tools › Telestrator)") }
        let key = token
        guard TalentAccess.keyMatches(q["key"], token: key) else { return say("403 Forbidden", "invalid or expired link") }
        switch path {
        case "/telestrator", "/telestrator/":
            reply("200 OK", "text/html; charset=utf-8", Data(TelestratorPage.html().utf8), "Cache-Control: no-store\r\n")
        case "/telestrator/ws":
            guard headers["upgrade"]?.lowercased() == "websocket", let k = headers["sec-websocket-key"] else { return say("426 Upgrade Required", "WebSocket only") }
            keep(conn, key: key)
            TeleSocket(conn, page: q["page"] ?? "", auto: q["auto"] == "1").start(k)
        case "/telestrator/clip", "/telestrator/thumb":
            guard let id = q["id"].flatMap(UUID.init(uuidString:)) else { return say("404 Not Found", "no such fragment") }
            let f = Telestrator.files(id), clip = path.hasSuffix("clip")
            if clip { keep(conn, key: key); return TeleDownload(conn, f.tablet, type: "video/mp4").start(range: headers["range"]) }
            DispatchQueue.global(qos: .userInitiated).async {
                guard let d = try? Data(contentsOf: f.thumb, options: .alwaysMapped) else { return say("404 Not Found", "no such fragment") }
                reply("200 OK", "image/jpeg", d, "Cache-Control: private, max-age=86400\r\n")
            }
        case "/telestrator/live":
            handOver()
            keep(conn, key: key)
            WebStreamHub.shared.attach(conn, query: ["source": "program"], large: true)
            DispatchQueue.main.async { MainActor.assumeIsolated { Telestrator.shared.begin() } }      // its timer closes it on "off"
        default: say("404 Not Found", "not found")
        }
    }
}

/// A fragment's small copy, sent in pieces as the other side takes them (never the whole file in memory), from any
/// byte on: a download that broke goes on where it stopped. Only a connection that takes nothing for 30 s is dropped.
final class TeleDownload: @unchecked Sendable {
    private let conn: NWConnection, url: URL, type: String
    private let queue = DispatchQueue(label: "hongmix.telestrator.send", qos: .utility)
    private var file: FileHandle?, left = 0
    private var idle: DispatchWorkItem?
    static let piece = 65_536, patience = 30.0

    init(_ c: NWConnection, _ u: URL, type t: String) { conn = c; url = u; type = t }

    func start(range: String?) {
        queue.async { [self] in
            guard let h = try? FileHandle(forReadingFrom: url), let size = try? h.seekToEnd() else {
                return send(head("404 Not Found", 0), then: finish)
            }
            guard let r = TeleMath.range(range, size: Int(size)) else {
                return send(head("416 Range Not Satisfiable", 0, "Content-Range: bytes */\(size)\r\n"), then: finish)
            }
            try? h.seek(toOffset: UInt64(r.from))
            file = h; left = r.count
            send(head(r.partial ? "206 Partial Content" : "200 OK", r.count, "Accept-Ranges: bytes\r\nCache-Control: private, no-store\r\n"
                      + (r.partial ? "Content-Range: bytes \(r.from)-\(r.from + r.count - 1)/\(size)\r\n" : "")), then: more)
        }
    }
    private func head(_ status: String, _ length: Int, _ extra: String = "") -> Data {
        Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(length)\r\n\(extra)Connection: close\r\n\r\n".utf8)
    }
    private func send(_ d: Data, then: @escaping () -> Void) {
        let w = DispatchWorkItem { [conn] in conn.forceCancel() }
        idle = w
        queue.asyncAfter(deadline: .now() + Self.patience, execute: w)
        conn.send(content: d, completion: .contentProcessed { [self] e in
            queue.async { [self] in
                idle?.cancel(); idle = nil
                if e == nil { then() } else { conn.cancel() }
            }
        })
    }
    private func more() {
        guard left > 0, let d = try? file?.read(upToCount: min(left, Self.piece)), !d.isEmpty else { return finish() }
        left -= d.count
        send(d, then: more)
    }
    /// The other side closes first (as the server does it: no TIME_WAIT here); else this Mac, shortly after.
    private func finish() {
        try? file?.close(); file = nil
        queue.asyncAfter(deadline: .now() + 0.5) { [conn] in conn.cancel() }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [conn] _, _, done, err in if done || err != nil { conn.cancel() } }
    }
}

/// The page's connection. Drawings and positions go straight to the player, not over the main thread.
final class TeleSocket: @unchecked Sendable {
    private let conn: NWConnection
    /// Decoding a page's drawings must not hold up the web server's queue, where the connection's callbacks arrive.
    private let queue = DispatchQueue(label: "hongmix.telestrator.socket", qos: .userInitiated)
    let page: String, auto: Bool        // which page; auto: it came back by itself (nobody asked for this screen)
    private let key = TelestratorRemote.token
    private var buffer = Data()
    private let state = OSAllocatedUnfairLock(initialState: (active: true, closed: false, flying: 0))
    /// false: another tablet took over.
    var active: Bool { get { state.withLock { $0.active } } set { state.withLock { $0.active = newValue } } }

    init(_ c: NWConnection, page p: String, auto a: Bool) { conn = c; page = p; auto = a }

    /// A new link, the page or remote control switched off: also for a screen that is already connected.
    var allowed: Bool { key == TelestratorRemote.token && TelestratorRemote.answers && APIAccess.permits(conn) }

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
            self.queue.async { self.take(d, over: done || err != nil) }
        }
    }
    /// Own queue; the next piece is asked for when this one is done, so they stay in order.
    private func take(_ d: Data?, over: Bool) {
        if let d { buffer.append(d) }
        while true {
            let r = WebSocketFrame.decode(buffer, limit: TeleMessage.limit)
            if r.tooBig { return close() }
            guard let f = r.frame else { break }
            buffer = Data(buffer.dropFirst(f.length))
            switch f.opcode {
            case 0x1: got(f.payload)
            case 0x8: return close()
            case 0x9: conn.send(content: WebSocketFrame.encode(opcode: 0xA, f.payload), completion: .idempotent)
            default: break
            }
        }
        if over { return close() }
        receive()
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
