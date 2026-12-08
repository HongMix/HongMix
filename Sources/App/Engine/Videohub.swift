import Foundation

/// Tools › Videohub (off by default, Settings › Extra features): a Blackmagic Videohub router on the network.
/// Routes wait for the hub's own confirmation (pending until the routing update arrives, 2 s at most).
final class VideohubEngine: ObservableObject {
    static let shared = VideohubEngine()
    static let enabledKey = "videohubEnabled"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    @Published private(set) var state = VideohubState()
    @Published private(set) var status = VideohubClient.Status.off
    @Published private(set) var pending: [Int: Int] = [:]        // output → input sent, not confirmed yet
    @Published private(set) var lastRoute: (output: Int, from: Int)? = nil
    @Published var message: String? = nil
    @Published var host = UserDefaults.standard.string(forKey: "videohubHost") ?? "" {
        didSet { UserDefaults.standard.set(host, forKey: "videohubHost"); loadLayouts() }
    }
    /// How inputs / outputs are arranged on this Mac (groups, order, hidden), saved per hub address.
    @Published var inputLayout = VideohubLayout() { didSet { saveLayout(inputLayout, "in") } }
    @Published var outputLayout = VideohubLayout() { didSet { saveLayout(outputLayout, "out") } }

    private func layoutKey(_ side: String) -> String { "videohubLayout.\(side).\(host.trimmingCharacters(in: .whitespaces))" }
    private func saveLayout(_ l: VideohubLayout, _ side: String) {
        if let d = try? JSONEncoder().encode(l) { UserDefaults.standard.set(d, forKey: layoutKey(side)) }
    }
    private func loadLayouts() {
        func read(_ side: String) -> VideohubLayout {
            UserDefaults.standard.data(forKey: layoutKey(side)).flatMap { try? JSONDecoder().decode(VideohubLayout.self, from: $0) } ?? VideohubLayout()
        }
        let i = read("in"), o = read("out")
        if inputLayout != i { inputLayout = i }
        if outputLayout != o { outputLayout = o }
    }
    private let client = VideohubClient()

    private init() {
        loadLayouts()
        client.onChange = { [weak self] st, s in
            guard let self else { return }
            self.state = st; self.status = s
            for (o, i) in self.pending where st.routing.indices.contains(o) && st.routing[o] == i { self.pending[o] = nil }
        }
    }

    /// App start / the option turned on: connect when a hub address is set.
    func start() { if Self.enabled, !host.isEmpty { client.connect(host: host) } }
    func connect() { message = nil; client.connect(host: host) }
    func disconnect() { client.disconnect(); pending = [:] }

    /// Main thread. Output ← input (0-based); nil, or why it can't.
    @discardableResult
    func route(output o: Int, input i: Int) -> String? {
        guard status == .connected else { return "Videohub not connected" }
        guard state.routing.indices.contains(o), state.inputLabels.indices.contains(i) else { return "No such output or input" }
        guard state.locks[o] != .lockedByOther else { return "\(state.outputLabels[o]) is locked by another panel" }
        if state.routing[o] == i { return nil }
        lastRoute = (o, state.routing[o])
        pending[o] = i
        client.route(output: o, input: i)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.pending[o] == i else { return }
            self.pending[o] = nil
            self.message = Lf("Videohub가 %@ ← %@ 전환을 확인하지 않았습니다", self.state.outputLabels[o], self.state.inputLabels[i])
        }
        return nil
    }

    /// Main thread. A new name for input / output `n` (0-based), on the hub itself; nil, or why it can't.
    @discardableResult
    func rename(input: Bool, _ n: Int, _ name: String) -> String? {
        guard status == .connected else { return "Videohub not connected" }
        let labels = input ? state.inputLabels : state.outputLabels
        guard labels.indices.contains(n) else { return "No such \(input ? "input" : "output")" }
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != labels[n] else { return nil }
        client.rename(input: input, n, t)
        return nil
    }

    func undo() {
        guard let l = lastRoute else { return }
        route(output: l.output, input: l.from)
        lastRoute = nil
    }

    /// VideohubRoute Value=output,input (1-based numbers or labels);
    /// VideohubSetInputLabel / VideohubSetOutputLabel Value=number,new name.
    func api(_ fn: String, _ value: String) -> String? {
        if fn == "videohubsetinputlabel" || fn == "videohubsetoutputlabel" {
            let p = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 2, let n = Int(p[0]), n >= 1 else { return "Value=number,name" }
            return rename(input: fn == "videohubsetinputlabel", n - 1, p[1])
        }
        guard fn == "videohubroute" else { return "Unknown Videohub function" }
        guard let r = state.resolve(value) else { return "Value=output,input (number or label)" }
        return route(output: r.output, input: r.input)
    }
}
