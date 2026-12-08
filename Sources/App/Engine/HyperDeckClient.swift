import Foundation

/// One connection to a Blackmagic HyperDeck (port 9993) over TextLink. Callbacks on the main thread.
/// No app types: also built standalone by tests/hyperdeck against a fake deck.
final class HyperDeckClient {
    typealias Status = TextLink.Status

    var onChange: ((HyperDeckState, Status) -> Void)?
    private let link = TextLink(ping: HyperDeckLogic.ping, hello: HyperDeckLogic.hello)
    private var state = HyperDeckState()         // link queue
    private var status = Status.off
    private var buffer = ""

    init() {
        link.onStatus = { [weak self] s in
            guard let self else { return }
            self.buffer = ""; self.state = HyperDeckState()
            self.publish(s)
        }
        link.onText = { [weak self] t in
            guard let self else { return }
            self.buffer += t
            if self.buffer.count > 1 << 20 { self.buffer = "" }     // never grows without end
            let ms = HyperDeckLogic.messages(from: &self.buffer)
            guard !ms.isEmpty else { return }
            for m in ms { self.state.apply(m) }
            self.publish(self.status)
        }
    }

    /// Main thread.
    func connect(host: String, port: UInt16 = HyperDeckLogic.port) { link.connect(host: host, port: port) }
    func disconnect() { link.disconnect() }
    /// A command from HyperDeckLogic. Ignored while not connected.
    func send(_ command: String) { link.send(command) }

    private func publish(_ s: Status) {
        status = s
        let st = state
        DispatchQueue.main.async { self.onChange?(st, s) }
    }
}
