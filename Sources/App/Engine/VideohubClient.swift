import Foundation

/// One connection to a Blackmagic Videohub (port 9990) over TextLink (reconnect, ping, silence = gone).
/// Callbacks on the main thread. No app types: also built standalone by tests/videohub against a fake hub.
final class VideohubClient {
    typealias Status = TextLink.Status

    var onChange: ((VideohubState, Status) -> Void)?
    private let link = TextLink(ping: VideohubLogic.ping)
    private var state = VideohubState()           // link queue
    private var status = Status.off
    private var buffer = ""

    init() {
        link.onStatus = { [weak self] s in
            guard let self else { return }
            self.buffer = ""; self.state = VideohubState()
            self.publish(s == .connected ? .connecting : s)      // connected once the prelude has arrived
        }
        link.onText = { [weak self] t in
            guard let self else { return }
            self.buffer += t
            if self.buffer.count > 1 << 20 { self.buffer = "" }     // never grows without end
            var changed = false
            for b in VideohubLogic.blocks(from: &self.buffer) where self.state.apply(b) == nil { changed = true }
            if changed { self.publish(self.state.ready ? .connected : .connecting) }
        }
    }

    /// Main thread.
    func connect(host: String, port: UInt16 = VideohubLogic.port) { link.connect(host: host, port: port) }
    func disconnect() { link.disconnect() }
    /// Output ← input (0-based). Ignored while not connected.
    func route(output: Int, input: Int) { link.send(VideohubLogic.route(output: output, input: input)) }
    /// Renames input or output `n` (0-based) on the hub; every panel sees the new name.
    func rename(input: Bool, _ n: Int, _ name: String) { link.send(VideohubLogic.label(input: input, n, name)) }

    private func publish(_ s: Status) {
        status = s
        let st = state
        DispatchQueue.main.async { self.onChange?(st, s) }
    }
}
