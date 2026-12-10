import Foundation

/// Tools › HyperDeck (off by default, Settings › Extra features): a Blackmagic HyperDeck on the network as a
/// playback deck. Linked to the HongMix input that carries its picture: that input going on Program plays the
/// deck, leaving Program does `offAction`. Main thread.
final class HyperDeckEngine: ObservableObject {
    static let shared = HyperDeckEngine()
    static let enabledKey = "hyperdeckEnabled"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    @Published private(set) var state = HyperDeckState()
    @Published private(set) var status = HyperDeckClient.Status.off
    @Published var host = UserDefaults.standard.string(forKey: "hyperdeckHost") ?? "" {
        didSet { UserDefaults.standard.set(host, forKey: "hyperdeckHost") }
    }
    /// The HongMix input showing the deck's output (a capture card, …); nil = not linked.
    @Published var linkedInput = UserDefaults.standard.string(forKey: "hyperdeckInput").flatMap(UUID.init) {
        didSet { UserDefaults.standard.set(linkedInput?.uuidString, forKey: "hyperdeckInput") }
    }
    @Published var offAction = HyperDeckLogic.OffAction(rawValue: UserDefaults.standard.string(forKey: "hyperdeckOff") ?? "") ?? .stop {
        didSet { UserDefaults.standard.set(offAction.rawValue, forKey: "hyperdeckOff") }
    }
    private let client = HyperDeckClient()

    private init() { client.onChange = { [weak self] st, s in self?.state = st; self?.status = s } }

    /// App start / the option turned on: connect when an address is set.
    func start() { if Self.enabled, !host.isEmpty { client.connect(host: host) } }
    func connect() { client.connect(host: host) }
    func disconnect() { client.disconnect() }

    func play() { client.send(HyperDeckLogic.play) }
    func stop() { client.send(HyperDeckLogic.stop) }
    func record() { client.send(HyperDeckLogic.record) }
    func cue(clip id: Int) { client.send(HyperDeckLogic.goto(clip: id)) }
    func toStart() { client.send(HyperDeckLogic.gotoClipStart) }

    /// SwitcherEngine: what is on Program changed (ME 1, and ME 2 while it is on): `old` → `new`.
    func programChanged(from old: [UUID?], to new: [UUID?]) {
        guard Self.enabled, status == .connected, let l = linkedInput else { return }
        guard let now = HyperDeckLogic.onAirChange(linked: l, from: old, to: new) else { return }
        if now, startedEarly { startedEarly = false; return }   // already rolling since the transition began
        startedEarly = false
        for c in HyperDeckLogic.commands(onAir: now, off: offAction) { client.send(c) }
    }

    /// SwitcherEngine: a transition (or cut) to `id` begins. Play now, so the mix shows the deck moving, not a still.
    func goingLive(_ id: UUID?) {
        guard Self.enabled, status == .connected, let l = linkedInput, id == l else { return }
        startedEarly = true
        for c in HyperDeckLogic.commands(onAir: true, off: offAction) { client.send(c) }
    }
    private var startedEarly = false

    /// HyperDeckPlay / HyperDeckStop / HyperDeckRecord / HyperDeckRewind; HyperDeckCue Value=clip number.
    func api(_ fn: String, _ value: String) -> String? {
        guard status == .connected else { return "HyperDeck not connected" }
        switch fn {
        case "hyperdeckplay": play()
        case "hyperdeckstop": stop()
        case "hyperdeckrecord": record()
        case "hyperdeckrewind": toStart()
        case "hyperdeckcue":
            guard let n = Int(value.trimmingCharacters(in: .whitespaces)), n >= 1 else { return "Value=clip number" }
            cue(clip: n)
        default: return "Unknown HyperDeck function"
        }
        return nil
    }
}
