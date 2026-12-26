import Foundation

/// One Blackmagic HyperDeck on the network (Tools › HyperDeck; off by default, Settings › Extra features).
/// Linked to the HongMix input that carries its picture: that input going on Program plays the deck, leaving
/// Program does `offAction`. Main thread.
final class HyperDeckDevice: ObservableObject, Identifiable {
    let id: UUID
    @Published var name: String { didSet { changed() } }
    @Published var host: String { didSet { changed() } }
    /// Off: not connected, not linked (kept in the list).
    @Published var enabled: Bool { didSet { changed(tiles: true); enabled ? start() : disconnect() } }
    /// The HongMix input showing the deck's output (a capture card, …); nil = not linked.
    @Published var linkedInput: UUID? { didSet { changed(tiles: true) } }
    @Published var offAction: HyperDeckLogic.OffAction { didSet { changed() } }

    @Published private(set) var state = HyperDeckState()
    @Published private(set) var status = HyperDeckClient.Status.off
    /// 1, 2, … (its place in the list); set by HyperDeckEngine.
    @Published fileprivate(set) var number = 1

    /// tiles: true when what input tiles show changed (link, on/off); typing a name doesn't redraw every tile.
    fileprivate var onChange: ((_ tiles: Bool) -> Void)?
    private let client = HyperDeckClient()
    private var linkedHost: String?      // the address the link was opened with
    /// The screen shows one address, commands go to another.
    var addressNotApplied: Bool { status != .off && HyperDeckLogic.notApplied(typed: host, connected: linkedHost) }
    private var startedEarly = false
    private var justPlayed = false       // a CUT reports the new Program first and goingLive right after it: one play
    private var poll: Timer?

    init(_ c: HyperDeckDeviceConfig) {
        id = c.id; name = c.name; host = c.host; enabled = c.enabled
        linkedInput = c.linkedInput; offAction = c.offAction
        client.onChange = { [weak self] st, s in
            guard let self else { return }
            self.state = st; self.status = s
            self.updatePoll()
        }
    }

    var config: HyperDeckDeviceConfig {
        HyperDeckDeviceConfig(id: id, name: name, host: host, enabled: enabled, linkedInput: linkedInput, offAction: offAction)
    }
    /// The name people gave it, else "HyperDeck 2".
    var displayName: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "HyperDeck \(number)" : n
    }
    var connected: Bool { status == .connected }
    var clip: HyperDeckClip? { state.clips.first { $0.id == state.clipID } }
    var playing: Bool { state.status == "play" }
    var recording: Bool { state.status == "record" }
    /// Seconds left in the current clip (nil when the deck didn't say enough).
    var remaining: Int? { clip.flatMap { HyperDeckLogic.remaining(of: $0, at: state.timecode) } }

    private func changed(tiles: Bool = false) { onChange?(tiles) }

    deinit { poll?.invalidate() }

    /// App start / the option turned on: connect when an address is set.
    func start() {
        guard HyperDeckEngine.enabled, enabled else { return }
        let (h, p) = HyperDeckLogic.address(host)
        if !h.isEmpty { linkedHost = host; client.connect(host: h, port: p) }
    }
    /// The Connect button: a switched-off deck is switched on first (so it is linked and on its tile, too).
    func connect() {
        if !enabled { enabled = true }
        let (h, p) = HyperDeckLogic.address(host); linkedHost = host; client.connect(host: h, port: p)
    }
    func disconnect() { client.disconnect(); poll?.invalidate(); poll = nil }

    func play() { client.send(HyperDeckLogic.play) }
    func stop() { client.send(HyperDeckLogic.stop) }
    func record() { client.send(HyperDeckLogic.record) }
    func playPause() { playing ? stop() : play() }
    func recordToggle() { recording ? stop() : record() }
    func cue(clip id: Int) { client.send(HyperDeckLogic.goto(clip: id)) }
    func toStart() { client.send(HyperDeckLogic.gotoClipStart) }
    /// The next / previous clip on the disk (stays on the first / last one).
    func step(_ by: Int) {
        let ids = state.clips.map(\.id)
        guard !ids.isEmpty else { return }
        let at = state.clipID.flatMap { ids.firstIndex(of: $0) } ?? (by > 0 ? -1 : ids.count)
        let k = min(max(at + by, 0), ids.count - 1)
        if k != at { cue(clip: ids[k]) }
    }

    /// While it plays, ask where it is twice a second (the deck only notifies status changes), for the time left.
    private func updatePoll() {
        let want = connected && (playing || recording)
        if want, poll == nil {
            let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.client.send(HyperDeckLogic.transportInfo) }
            RunLoop.main.add(t, forMode: .common); poll = t
        } else if !want, let t = poll {
            t.invalidate(); poll = nil
        }
    }

    /// Program changed (ME 1, and ME 2 while it is on): `old` → `new`.
    fileprivate func programChanged(from old: [UUID?], to new: [UUID?]) {
        guard enabled, connected, let l = linkedInput else { return }
        guard let now = HyperDeckLogic.onAirChange(linked: l, from: old, to: new) else { return }
        if now, startedEarly { startedEarly = false; return }   // already rolling since the transition began
        startedEarly = false
        if recording { return }                      // a deck that records goes on recording
        for c in HyperDeckLogic.commands(onAir: now, off: offAction) { client.send(c) }
        if now { justPlayed = true; DispatchQueue.main.async { [weak self] in self?.justPlayed = false } }
    }

    /// A transition (or cut) to `id` begins. Play now, so the mix shows the deck moving, not a still.
    fileprivate func goingLive(_ id: UUID?) {
        guard enabled, connected, !recording, let l = linkedInput, id == l else { return }
        if justPlayed { return }
        startedEarly = true
        for c in HyperDeckLogic.commands(onAir: true, off: offAction) { client.send(c) }
    }
}

struct HyperDeckDeviceConfig: Codable, Equatable {
    var id = UUID()
    var name = ""
    var host = ""
    var enabled = true
    var linkedInput: UUID?
    var offAction = HyperDeckLogic.OffAction.stop
}

extension HyperDeckDeviceConfig {
    init(from decoder: Decoder) throws {   // a missing or unknown field keeps its default (a later version's save still loads)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        host = (try? c.decodeIfPresent(String.self, forKey: .host)) ?? ""
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        linkedInput = try? c.decodeIfPresent(UUID.self, forKey: .linkedInput)
        offAction = (try? c.decodeIfPresent(HyperDeckLogic.OffAction.self, forKey: .offAction)) ?? .stop
    }
    /// Each deck on its own: one bad entry never loses the others.
    static func list(from data: Data) -> [Self] {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return raw.compactMap { o in
            (try? JSONSerialization.data(withJSONObject: o)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
        }
    }
}

/// Every HyperDeck (any number, each its own address). Device 1 is what HongMix had before 2.8.6 (one deck), so
/// old settings, Stream Deck buttons and API calls without a deck keep working. Main thread.
final class HyperDeckEngine: ObservableObject {
    static let shared = HyperDeckEngine()
    static let enabledKey = "hyperdeckEnabled"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    private static let devicesKey = "hyperdeckDevices"

    @Published private(set) var devices: [HyperDeckDevice] = []

    private init() {
        let d = UserDefaults.standard
        var list = d.data(forKey: Self.devicesKey).map { HyperDeckDeviceConfig.list(from: $0) } ?? []
        if list.isEmpty {   // before 2.8.6: one deck in three keys
            list = [HyperDeckDeviceConfig(host: d.string(forKey: "hyperdeckHost") ?? "",
                                          linkedInput: d.string(forKey: "hyperdeckInput").flatMap(UUID.init),
                                          offAction: HyperDeckLogic.OffAction(rawValue: d.string(forKey: "hyperdeckOff") ?? "") ?? .stop)]
        }
        devices = list.map(HyperDeckDevice.init)
        wire()
    }

    private func wire() {
        for (k, dev) in devices.enumerated() {
            if dev.number != k + 1 { dev.number = k + 1 }
            dev.onChange = { [weak self] tiles in self?.save(tiles: tiles) }
        }
    }

    private func save(tiles: Bool = true) {
        if tiles { objectWillChange.send() }     // tiles follow a deck's link to an input
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(devices.map(\.config)) { d.set(data, forKey: Self.devicesKey) }
        if let first = devices.first {   // deck 1 also in the old keys, so going back to 2.8.5 finds it as it is now
            d.set(first.host, forKey: "hyperdeckHost")
            d.set(first.linkedInput?.uuidString, forKey: "hyperdeckInput")
            d.set(first.offAction.rawValue, forKey: "hyperdeckOff")
        }
    }

    @discardableResult
    func add() -> HyperDeckDevice {
        let d = HyperDeckDevice(HyperDeckDeviceConfig())
        devices.append(d); wire(); save()
        return d
    }

    /// Device 1 always stays (the one from before 2.8.6).
    func remove(_ d: HyperDeckDevice) {
        guard devices.count > 1, let k = devices.firstIndex(where: { $0 === d }) else { return }
        d.disconnect(); d.onChange = nil
        devices.remove(at: k); wire(); save()
    }

    /// The deck linked to this input (the first one, if two are).
    func device(linkedTo input: UUID) -> HyperDeckDevice? { devices.first { $0.enabled && $0.linkedInput == input } }

    /// App start / the option turned on.
    func start() { devices.forEach { $0.start() } }
    func disconnect() { devices.forEach { $0.disconnect() } }
    func recordAll() { devices.filter { $0.enabled && $0.connected }.forEach { $0.record() } }
    func stopAll() { devices.filter { $0.enabled && $0.connected }.forEach { $0.stop() } }

    /// SwitcherEngine: Program changed from `old` to `new`.
    func programChanged(from old: [UUID?], to new: [UUID?]) {
        guard Self.enabled else { return }
        for d in devices { d.programChanged(from: old, to: new) }
    }
    /// SwitcherEngine: a transition (or cut) to `id` begins.
    func goingLive(_ id: UUID?) {
        guard Self.enabled else { return }
        for d in devices { d.goingLive(id) }
    }

    /// `Device=` (number or name); else the deck linked to `Input=` (no deck there: none); else deck 1.
    func pick(_ device: String?, input: UUID?) -> HyperDeckDevice? {
        if let v = device?.trimmingCharacters(in: .whitespaces), !v.isEmpty {
            if let n = apiInt(v) { return devices.indices.contains(n - 1) ? devices[n - 1] : nil }
            return devices.first { $0.displayName.caseInsensitiveCompare(v) == .orderedSame }
        }
        if let i = input { return devices.first { $0.linkedInput == i } }   // even switched off: never another deck
        return devices.first
    }

    /// HyperDeckPlay / Stop / PlayPause / Record / RecordToggle / Rewind / Next / Previous; HyperDeckCue Value=clip
    /// number; HyperDeckRecordAll / HyperDeckStopAll. Device=number or name, or Input= the linked input; else deck 1.
    func api(_ fn: String, _ value: String, device: String?, input: UUID?) -> String? {
        switch fn {
        case "hyperdeckrecordall": recordAll(); return nil
        case "hyperdeckstopall": stopAll(); return nil
        default: break
        }
        guard let d = pick(device, input: input) else { return (device ?? "").isEmpty ? "No HyperDeck is linked to this input" : "No HyperDeck \(device ?? "")" }
        guard d.enabled else { return "HyperDeck \(d.number) is switched off" }
        guard d.connected else { return "HyperDeck \(d.number) not connected" }
        switch fn {
        case "hyperdeckplay": d.play()
        case "hyperdeckstop": d.stop()
        case "hyperdeckplaypause": d.playPause()
        case "hyperdeckrecord": d.record()
        case "hyperdeckrecordtoggle": d.recordToggle()
        case "hyperdeckrewind": d.toStart()
        case "hyperdecknext": d.step(1)
        case "hyperdeckprevious": d.step(-1)
        case "hyperdeckcue":
            guard let n = apiInt(value.trimmingCharacters(in: .whitespaces)), n >= 1 else { return "Value=clip number" }
            d.cue(clip: n)
        default: return "Unknown HyperDeck function"
        }
        return nil
    }

    /// For the XML state (Companion feedback).
    func xml(_ esc: (String) -> String) -> String {
        guard Self.enabled else { return "" }
        var x = "<hyperdecks>"
        for d in devices {
            x += "<hyperdeck number=\"\(d.number)\" name=\"\(esc(d.displayName))\" connected=\"\(d.connected ? "True" : "False")\""
            x += " status=\"\(esc(d.state.status))\" clip=\"\(d.state.clipID.map(String.init) ?? "")\" clipName=\"\(esc(d.clip?.name ?? ""))\""
            x += " remaining=\"\(d.remaining.map(String.init) ?? "")\" />"
        }
        return x + "</hyperdecks>"
    }
}
