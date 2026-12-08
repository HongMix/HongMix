import Foundation
import Network

/// A plain-text TCP control link to a device (Videohub, HyperDeck): reconnects by itself every 3 s, sends `ping`
/// after 10 s without data and counts 25 s of silence as gone. Callbacks on its own queue. No app types
/// (built standalone by the device tests).
final class TextLink {
    enum Status: Equatable { case off, connecting, connected, failed(String) }

    /// Text as it arrives (any chunk size).
    var onText: ((String) -> Void)?
    var onStatus: ((Status) -> Void)?
    let queue = DispatchQueue(label: "textlink")

    private let ping: String
    private let hello: String
    private var conn: NWConnection?
    private var host = "", port: UInt16 = 0
    private var wanted = false
    private var ready = false
    private var lastData = Date()
    private var partial = Data()   // a UTF-8 character split across two TCP reads waits here
    private var timer: DispatchSourceTimer?

    /// `hello` is sent on every (re)connect.
    init(ping: String, hello: String = "") { self.ping = ping; self.hello = hello }

    func connect(host: String, port: UInt16) {
        let h = host.trimmingCharacters(in: .whitespaces)
        queue.async {
            self.wanted = !h.isEmpty; self.host = h; self.port = port
            self.restart()
            if self.timer == nil {
                let t = DispatchSource.makeTimerSource(queue: self.queue)
                t.schedule(deadline: .now() + 3, repeating: 3)
                t.setEventHandler { [weak self] in self?.tick() }
                t.resume(); self.timer = t
            }
        }
    }

    func disconnect() {
        queue.async {
            self.wanted = false
            self.timer?.cancel(); self.timer = nil
            self.conn?.cancel(); self.conn = nil; self.ready = false
            self.onStatus?(.off)
        }
    }

    /// Ignored while not connected.
    func send(_ s: String) {
        queue.async { if self.ready { self.conn?.send(content: Data(s.utf8), completion: .contentProcessed { _ in }) } }
    }

    // MARK: queue

    private func restart() {
        partial = Data()
        conn?.cancel(); conn = nil; ready = false
        guard wanted, let p = NWEndpoint.Port(rawValue: port) else { onStatus?(.off); return }
        onStatus?(.connecting)
        let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: .tcp)
        conn = c; lastData = Date()
        c.stateUpdateHandler = { [weak self, weak c] s in
            guard let self, let c, c === self.conn else { return }
            switch s {
            case .ready:
                self.ready = true; self.lastData = Date()
                self.onStatus?(.connected)
                if !self.hello.isEmpty { c.send(content: Data(self.hello.utf8), completion: .contentProcessed { _ in }) }
                self.receive(c)
            case .failed(let e), .waiting(let e): self.fail(e.localizedDescription)
            default: break
            }
        }
        c.start(queue: queue)
    }

    private func fail(_ why: String) {
        onStatus?(.failed(why)); conn?.cancel(); conn = nil; ready = false
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self, weak c] data, _, done, err in
            guard let self, let c, c === self.conn else { return }
            if let data, !data.isEmpty { self.lastData = Date(); self.onText?(self.decode(data)) }
            if done || err != nil { self.fail(err?.localizedDescription ?? "closed"); return }
            self.receive(c)
        }
    }

    /// Text of everything up to the last complete UTF-8 character; an unfinished one is kept for the next read.
    private func decode(_ data: Data) -> String {
        var d = partial + data
        partial = Data()
        // walk back over continuation bytes (10xxxxxx) to the start of the last character
        var k = d.count - 1, back = 0
        while k >= 0, back < 3, d[d.startIndex + k] & 0xC0 == 0x80 { k -= 1; back += 1 }
        if k >= 0 {
            let lead = d[d.startIndex + k]
            let need = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC0 ? 2 : 1
            if need > d.count - k { partial = d.suffix(from: d.startIndex + k); d = d.prefix(k) }
        }
        return String(decoding: d, as: UTF8.self)
    }

    private func tick() {
        guard wanted else { return }
        if conn == nil { restart(); return }
        let quiet = Date().timeIntervalSince(lastData)
        if quiet > 25 { fail("no answer"); restart(); return }
        if ready, quiet > 10 { conn?.send(content: Data(ping.utf8), completion: .contentProcessed { _ in }) }
    }
}
