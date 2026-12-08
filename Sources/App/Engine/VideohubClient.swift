import Foundation
import Network

/// One TCP connection to a Blackmagic Videohub (port 9990). Reconnects by itself (every 3 s) and pings every
/// 10 s; a hub that stays silent for 25 s counts as gone. Callbacks on the main thread. No app types: also
/// built standalone by tests/videohub against a fake hub.
final class VideohubClient {
    enum Status: Equatable { case off, connecting, connected, failed(String) }

    var onChange: ((VideohubState, Status) -> Void)?
    private(set) var state = VideohubState()
    private(set) var status = Status.off

    private let queue = DispatchQueue(label: "videohub")
    private var conn: NWConnection?
    private var host = ""
    private var port = VideohubLogic.port
    private var wanted = false
    private var buffer = ""
    private var lastData = Date()
    private var timer: DispatchSourceTimer?

    /// Main thread.
    func connect(host: String, port: UInt16 = VideohubLogic.port) {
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
            self.conn?.cancel(); self.conn = nil
            self.state = VideohubState()
            self.publish(.off)
        }
    }

    /// Output ← input (0-based). Ignored while not connected.
    func route(output: Int, input: Int) { send(VideohubLogic.route(output: output, input: input)) }
    /// Renames input or output `n` (0-based) on the hub; every panel sees the new name.
    func rename(input: Bool, _ n: Int, _ name: String) { send(VideohubLogic.label(input: input, n, name)) }

    private func send(_ s: String) {
        queue.async { self.conn?.send(content: Data(s.utf8), completion: .contentProcessed { _ in }) }
    }

    // MARK: queue

    private func restart() {
        conn?.cancel(); conn = nil; buffer = ""; state = VideohubState()
        guard wanted, let p = NWEndpoint.Port(rawValue: port) else { publish(.off); return }
        publish(.connecting)
        let c = NWConnection(host: NWEndpoint.Host(host), port: p, using: .tcp)
        conn = c; lastData = Date()
        c.stateUpdateHandler = { [weak self, weak c] s in
            guard let self, let c, c === self.conn else { return }
            switch s {
            case .ready: self.receive(c)
            case .failed(let e), .waiting(let e): self.publish(.failed(e.localizedDescription)); c.cancel(); self.conn = nil
            default: break
            }
        }
        c.start(queue: queue)
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self, weak c] data, _, done, err in
            guard let self, let c, c === self.conn else { return }
            if let data, !data.isEmpty {
                self.lastData = Date()
                self.buffer += String(decoding: data, as: UTF8.self)
                if self.buffer.count > 1 << 20 { self.buffer = "" }     // never grows without end
                var changed = false
                for b in VideohubLogic.blocks(from: &self.buffer) where self.state.apply(b) == nil { changed = true }
                if changed { self.publish(self.state.ready ? .connected : .connecting) }
            }
            if done || err != nil { self.publish(.failed(err?.localizedDescription ?? "closed")); c.cancel(); self.conn = nil; return }
            self.receive(c)
        }
    }

    private func tick() {
        guard wanted else { return }
        if conn == nil { restart(); return }
        if Date().timeIntervalSince(lastData) > 25 { publish(.failed("no answer")); restart(); return }
        if status == .connected, Date().timeIntervalSince(lastData) > 10 { conn?.send(content: Data(VideohubLogic.ping.utf8), completion: .contentProcessed { _ in }) }
    }

    private func publish(_ s: Status) {
        status = s
        let st = state
        DispatchQueue.main.async { self.onChange?(st, s) }
    }
}
