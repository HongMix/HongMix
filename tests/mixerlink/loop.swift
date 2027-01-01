import AppKit

// See loop.sh. This MacLink takes the place of the app's: both ends in one process, everything through JSON.
@MainActor final class MacLink: ObservableObject, MacLinking {
    static let shared = MacLink()
    @Published var connected = false
    @Published var hasMain = true
    @Published var mainName = "Main"
    var hosts: [MacTool: MacToolHost] = [:], mirrors: [MacTool: MacToolMirror] = [:]
    var commands = 0, errors: [String] = []
    func isRemote(_ t: MacTool) -> Bool { true }
    func setRemote(_ t: MacTool, _ on: Bool) {}
    func send(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable) -> Bool { ask(t, name, body) { _, _ in }; return connected }
    func ask(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable, done: @escaping (Data?, String?) -> Void) {
        guard connected, let d = try? JSONEncoder().encode(body) else { return done(nil, "down") }
        commands += 1
        hosts[t]?.macCommand(name, d) { r, e in if let e { self.errors.append(e) }; done(r, e) }
    }
    func add(host: MacToolHost, for t: MacTool) { hosts[t] = host }
    func add(mirror: MacToolMirror, for t: MacTool) { mirrors[t] = mirror }
    func up(_ on: Bool) { connected = on; mirrors[.mixer]?.macLink(up: on) }
    func state() { mirrors[.mixer]?.macApply(state: json(hosts[.mixer]!.macState())) }
    func fast() { mirrors[.mixer]?.macApply(fast: json(hosts[.mixer]!.macFast()!)) }
}

func json(_ v: any Encodable) -> Data { try! JSONEncoder().encode(v) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("FAIL \(what)") } }
func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func threads() -> Int { var l: thread_act_array_t?, n: mach_msg_type_number_t = 0; task_threads(mach_task_self_, &l, &n); return Int(n) }

@MainActor func runLoopTest() {
    let link = MacLink.shared
    let main = SwitcherEngine()
    for k in 1...3 { main.addInput(InputConfig(kind: .color, name: "In \(k)")) }
    for i in main.inputs { i.noteAudioTrack(true) }
    main.addOutput(OutputConfig(kind: .stream, name: "Stream"))      // never started
    AUChainBox.enabled = true          // Audio Units on, and a strip with one: the mirror must not load it
    spin(0.3)
    MixerLink.register(main)
    let mirror = MixerMirror.shared

    main.inputs[2].audioFX.au = [AUPluginSlot(component: "aufx:none:none", name: "Ghost")]
    spin(1.0)
    let slot = main.inputs[2].audioFX.au[0].id
    let defaults = UserDefaults.standard.dictionaryRepresentation().keys.sorted()
    let files = FileManager.default.enumerator(atPath: NSHomeDirectory())!.allObjects.count
    let threads0 = threads()

    link.up(true); link.state()
    check(mirror.ready && mirror.inputs.map(\.id) == main.inputs.map(\.id) && mirror.inputs.map(\.name) == main.inputs.map(\.name), "inputs")
    check(zip(mirror.inputs, main.inputs).allSatisfy { $0 !== $1 && type(of: $0) == MixerMirrorInput.self && $0.hasAudio }, "own objects")
    for (a, b) in zip(mirror.inputs, main.inputs) { check(MixerValues.read(a) == MixerValues.read(b), "values of \(b.name)") }
    check(MixerValues.read(desk: mirror) == MixerValues.read(desk: main) && mirror.outputs.count == 1, "desk, outputs")
    spin(0.2)
    check(link.commands <= 1, "showing a state sends nothing (\(link.commands), 1 = the plugin list)")

    // nothing was started for the mirror
    check(SwitcherEngine.main === main, "one engine")
    check(mirror.inputs[2].audioFX.au.first?.id == slot && mirror.inputs[2].auChain.current == nil, "plugin listed, not hosted")
    check(threads() <= threads0 + 1, "threads \(threads0) → \(threads())")
    check(UserDefaults.standard.dictionaryRepresentation().keys.sorted() == defaults, "no setting written")
    check(FileManager.default.enumerator(atPath: NSHomeDirectory())!.allObjects.count == files, "no file written")
    check(!main.inputs.contains { $0 is MixerMirrorInput }, "no mirror in the project")

    // a change of each kind, made as the strips make it
    let a = mirror.inputs[0], b = main.inputs[0]
    func sync() { spin(0.12); link.state(); spin(0.12) }
    a.volume = 0.25; a.muted = true; a.audioFollowsVideo = false; a.solo = true; a.gainDB = 6; a.balance = -0.5; a.name = "Host"
    a.setBus("B", true); a.setSend("B", BusSend(level: 0.4, followsFader: false)); a.setMutedOn("M", true)
    a.audioFX.eqOn = true; a.audioFX.eqMid = 4; a.audioFX.gateOn = true; a.audioFX.compRatio = 8; a.audioFX.delayMs = 120; a.audioFX.channelMode = 1
    mirror.busSettings[2].volume = 0.5; mirror.busSettings[2].name = "IEM"; mirror.busSettings[2].color = "#22C55E"
    mirror.busSettings[2].enabled = true; mirror.busSettings[2].fx.compOn = true
    mirror.busSettings[0].volume = 0.7; mirror.busSettings[0].muted = true
    mirror.headphonesVolume = 0.3; mirror.ducking.amountDB = -20
    mirror.set(mirror.outputs[0], bus: "B")
    sync()
    check(b.volume == 0.25 && b.muted && !b.audioFollowsVideo && b.solo && b.gainDB == 6 && b.balance == -0.5 && b.name == "Host", "strip")
    check(b.onBus("B") && b.send("B") == BusSend(level: 0.4, followsFader: false) && b.mutedOn("M"), "buses, sends")
    check(b.audioFX.eqOn && b.audioFX.eqMid == 4 && b.audioFX.gateOn && b.audioFX.compRatio == 8 && b.audioFX.delayMs == 120 && b.audioFX.channelMode == 1, "plugins, delay")
    check(main.busSettings[2].volume == 0.5 && main.busSettings[2].name == "IEM" && main.busSettings[2].color == "#22C55E"
        && main.busSettings[2].enabled && main.busSettings[2].fx.compOn, "bus")
    check(main.masterVolume == 0.7 && main.masterMuted && main.headphonesVolume == 0.3 && main.ducking.amountDB == -20 && main.outputs[0].config.audioBus == "B", "Master, headphones, ducking, output")
    check(mirror.visibleBuses == main.visibleBuses && mirror.visibleBuses.contains(2), "visible buses")
    check(link.errors.isEmpty, "errors \(link.errors)")
    for (x, y) in zip(mirror.inputs, main.inputs) { check(MixerValues.read(x) == MixerValues.read(y), "same again") }
    mirror.set(mirror.outputs[0], minus: a.id); sync()
    check(main.outputs[0].config.audioMinusInput == b.id, "mix-minus")

    // a plugin that is not on the main Mac: refused, and it disappears here again
    a.audioFX.au.append(AUPluginSlot(component: "aufx:evil:evil", name: "x")); sync(); spin(0.2)
    check(b.audioFX.au.isEmpty && a.audioFX.au.isEmpty && link.errors.count == 1 && mirror.problem != nil, "unknown plugin refused")
    mirror.audioOutputRoutes[3].deviceUID = "no such device"; sync(); spin(0.2)
    check(main.audioOutputRoutes[3].deviceUID.isEmpty && mirror.audioOutputRoutes[3].deviceUID.isEmpty && link.errors.count == 2, "unknown device refused")

    // hostile commands straight at the host
    let before = main.inputs.map(MixerValues.read), bus = main.busSettings
    let hostile: [(String, String)] = [
        ("set", ""), ("set", "{}"), ("cut", "{}"),
        ("set", "{\"who\":\"z\",\"seq\":1,\"t\":\"in:\(UUID().uuidString)\",\"v\":{\"n\":{\"vol\":1}}}"),
        ("set", "{\"who\":\"z\",\"seq\":2,\"t\":\"bus:99\",\"v\":{\"n\":{\"vol\":1}}}"),
        ("set", "{\"who\":\"z\",\"seq\":3,\"t\":\"in:\(b.id.uuidString)\",\"v\":{\"n\":{\"vol\":0.9,\"zzz\":1}}}"),
        ("reload", "{\"strip\":\"x\",\"pre\":false}"), ("spectrum", "[]"),
        ("set", "{\"who\":\"z\",\"seq\":4,\"t\":\"desk\",\"v\":{\"n\":{\"route.1.ch\":64}}}")]
    var answers = 0
    for (n, j) in hostile {
        link.hosts[.mixer]!.macCommand(n, Data(j.utf8)) { d, e in answers += 1; check(e != nil && d == nil, "refused \(n) \(j)") }
    }
    check(answers == hostile.count && main.inputs.map(MixerValues.read) == before && main.busSettings == bus, "nothing changed, one answer each")

    // meters and a removed input
    link.fast()
    check(mirror.meter(input: a.id) == (0, 0) && mirror.meter(bus: 7) == (0, 0), "meters")
    main.removeInput(main.inputs[1]); link.fast(); link.state()
    check(mirror.inputs.count == 2 && mirror.number(of: mirror.inputs[1]) == 2, "removed input")

    // connection lost
    link.up(false)
    a.volume = 0.9; spin(0.2)
    check(b.volume == 0.25 && a.volume == 0.25, "down: not sent, not kept")
    link.up(true); link.state(); spin(0.2)
    check(b.volume == 0.25, "not sent later")
    var t = Double.infinity
    for _ in 0..<20 { let s = CACurrentMediaTime(); _ = link.hosts[.mixer]!.macState(); t = min(t, (CACurrentMediaTime() - s) * 1000) }
    print(String(format: "macState with %d inputs, debug build: %.2f ms", main.inputs.count, t))
}
MainActor.assumeIsolated { runLoopTest() }
print(failed == 0 ? "mixerlink loop: all \(passed) checks passed" : "mixerlink loop: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
