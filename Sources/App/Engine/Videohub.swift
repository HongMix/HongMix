import Foundation

/// One Blackmagic Videohub router on the network (Tools › Videohub; off by default, Settings › Extra features).
/// Routes wait for the hub's own confirmation (pending until the routing update arrives, 2 s at most).
final class VideohubDevice: ObservableObject, Identifiable {
    let id: UUID
    @Published var name: String { didSet { onChange?() } }
    @Published var enabled: Bool { didSet { onChange?(); enabled ? start() : disconnect() } }
    /// 1, 2, … (its place in the list); set by VideohubEngine.
    @Published fileprivate(set) var number = 1
    fileprivate var onChange: (() -> Void)?
    var displayName: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "Videohub \(number)" : n
    }
    var config: VideohubDeviceConfig { VideohubDeviceConfig(id: id, name: name, host: host, enabled: enabled) }

    @Published private(set) var state = VideohubState()
    @Published private(set) var status = VideohubClient.Status.off
    @Published private(set) var pending: [Int: Int] = [:]        // output → input sent, not confirmed yet
    @Published private(set) var lastRoute: (output: Int, from: Int)? = nil
    @Published var message: String? = nil
    @Published var host: String {
        didSet { onChange?(); loadLayouts() }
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
    private var linkedHost: String?      // the address the link was opened with
    /// The screen shows one address, commands go to another.
    var addressNotApplied: Bool { status != .off && VideohubLogic.notApplied(typed: host, connected: linkedHost) }

    init(_ c: VideohubDeviceConfig) {
        id = c.id; name = c.name; host = c.host; enabled = c.enabled
        loadLayouts()
        client.onChange = { [weak self] st, s in
            guard let self else { return }
            self.state = st; self.status = s
            if !st.ready { self.pending = [:] }   // link lost: nothing is waiting for a confirmation any more
            for (o, i) in self.pending where st.routing.indices.contains(o) && st.routing[o] == i { self.pending[o] = nil }
        }
    }

    /// App start / the option turned on: connect when a hub address is set.
    func start() {
        guard VideohubEngine.enabled, enabled else { return }
        let (h, p) = VideohubLogic.address(host)
        if !h.isEmpty { linkedHost = host; client.connect(host: h, port: p) }
    }
    func connect() { if !enabled { enabled = true }; message = nil; let (h, p) = VideohubLogic.address(host); linkedHost = host; client.connect(host: h, port: p) }
    func disconnect() { client.disconnect(); pending = [:] }

    /// Main thread. Output ← input (0-based); nil, or why it can't.
    @discardableResult
    func route(output o: Int, input i: Int) -> String? {
        guard status == .connected else { return L("Videohub가 연결되어 있지 않습니다") }
        guard state.routing.indices.contains(o), state.inputLabels.indices.contains(i) else { return L("그런 출력이나 입력이 없습니다") }
        guard state.locks[o] != .lockedByOther else { return Lf("%@ 출력은 다른 패널이 잠갔습니다", state.outputLabels[o]) }
        if state.routing[o] == i { return nil }
        lastRoute = (o, state.routing[o])
        pending[o] = i
        client.route(output: o, input: i)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.pending[o] == i else { return }
            self.pending[o] = nil
            let out = self.state.outputLabels.indices.contains(o) ? self.state.outputLabels[o] : "\(o + 1)"   // the hub may have dropped meanwhile
            let inp = self.state.inputLabels.indices.contains(i) ? self.state.inputLabels[i] : "\(i + 1)"
            self.message = Lf("Videohub가 %@ ← %@ 전환을 확인하지 않았습니다", out, inp)
        }
        return nil
    }

    /// Main thread. A new name for input / output `n` (0-based), on the hub itself; nil, or why it can't.
    @discardableResult
    func rename(input: Bool, _ n: Int, _ name: String) -> String? {
        guard status == .connected else { return L("Videohub가 연결되어 있지 않습니다") }
        let labels = input ? state.inputLabels : state.outputLabels
        guard labels.indices.contains(n) else { return input ? L("그런 입력이 없습니다") : L("그런 출력이 없습니다") }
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

}

struct VideohubDeviceConfig: Codable, Equatable {
    var id = UUID()
    var name = ""
    var host = ""
    var enabled = true
}

extension VideohubDeviceConfig {
    init(from decoder: Decoder) throws {   // a missing field keeps its default
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        host = (try? c.decodeIfPresent(String.self, forKey: .host)) ?? ""
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
    }
    static func list(from data: Data) -> [Self] {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return raw.compactMap { o in
            (try? JSONSerialization.data(withJSONObject: o)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
        }
    }
}

/// Every Videohub (any number, each its own address). Device 1 is what HongMix had before 2.8.6 (one hub), so
/// old settings, buttons and API calls without a hub keep working. Main thread.
final class VideohubEngine: ObservableObject {
    static let shared = VideohubEngine()
    static let enabledKey = "videohubEnabled"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    private static let devicesKey = "videohubDevices"

    @Published private(set) var devices: [VideohubDevice] = []

    private init() {
        let d = UserDefaults.standard
        var list = d.data(forKey: Self.devicesKey).map { VideohubDeviceConfig.list(from: $0) } ?? []
        if list.isEmpty { list = [VideohubDeviceConfig(host: d.string(forKey: "videohubHost") ?? "")] }   // before 2.8.6
        devices = list.map(VideohubDevice.init)
        wire()
    }

    private func wire() {
        for (k, dev) in devices.enumerated() {
            if dev.number != k + 1 { dev.number = k + 1 }
            dev.onChange = { [weak self] in self?.save() }
        }
    }

    private func save() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(devices.map(\.config)) { d.set(data, forKey: Self.devicesKey) }
        if let first = devices.first { d.set(first.host, forKey: "videohubHost") }   // going back to 2.8.5 finds hub 1
    }

    @discardableResult
    func add() -> VideohubDevice {
        let d = VideohubDevice(VideohubDeviceConfig())
        devices.append(d); wire(); save()
        return d
    }

    /// Device 1 always stays (the one from before 2.8.6).
    func remove(_ d: VideohubDevice) {
        guard devices.count > 1, let k = devices.firstIndex(where: { $0 === d }) else { return }
        d.disconnect(); d.onChange = nil
        devices.remove(at: k); wire(); save()
    }

    func start() { devices.forEach { $0.start() } }
    func disconnect() { devices.forEach { $0.disconnect() } }

    /// `Device=` number or name; else hub 1.
    func pick(_ device: String?) -> VideohubDevice? {
        guard let v = device?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return devices.first }
        if let n = apiInt(v) { return devices.indices.contains(n - 1) ? devices[n - 1] : nil }
        return devices.first { $0.displayName.caseInsensitiveCompare(v) == .orderedSame }
    }

    func api(_ fn: String, _ value: String, device: String?) -> String? {
        guard let d = pick(device) else { return "No Videohub \(device ?? "")" }
        return d.api(fn, value)
    }

    /// For the XML state (Companion feedback).
    func xml(_ esc: (String) -> String) -> String {
        guard Self.enabled else { return "" }
        var x = "<videohubs>"
        for d in devices {
            x += "<videohub number=\"\(d.number)\" name=\"\(esc(d.displayName))\" connected=\"\(d.status == .connected ? "True" : "False")\" model=\"\(esc(d.state.model))\" />"
        }
        return x + "</videohubs>"
    }
}

extension VideohubDevice {
    /// VideohubRoute Value=output,input (1-based numbers or labels);
    /// VideohubSetInputLabel / VideohubSetOutputLabel Value=number,new name.
    func api(_ fn: String, _ value: String) -> String? {
        if fn == "videohubsetinputlabel" || fn == "videohubsetoutputlabel" {
            let p = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 2, let n = apiInt(p[0]), n >= 1 else { return "Value=number,name" }
            return rename(input: fn == "videohubsetinputlabel", n - 1, p[1])
        }
        guard fn == "videohubroute" else { return "Unknown Videohub function" }
        guard let r = state.resolve(value) else { return "Value=output,input (number or label)" }
        return route(output: r.output, input: r.input)
    }
}
