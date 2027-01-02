import AppKit
import Combine
import SwiftUI

// Mac link, Audio Mixer. The strips read a `MixerDesk`: this Mac's engine, or (window "Audio Mixer" only, on a sub Mac) `MixerMirror`,
// a copy of the main Mac's mixer that owns no engine: no timers, devices, files or audio. Values go both ways as MixFlat (MixerLinkLogic).

/// What the mixer's views need. SwitcherEngine has all of it already.
protocol MixerDesk: AnyObject {
    var inputs: [InputSource] { get }
    var busSettings: [BusSettings] { get set }
    var visibleBuses: [Int] { get }
    var headphonesVolume: Float { get set }
    var monitorOn: Bool { get set }
    var audioOutputRoutes: [AudioOutputRoute] { get set }
    var ducking: DuckSettings { get set }
    var programID: UUID? { get }
    var previewID: UUID? { get }
    func overlayChannels(of id: UUID) -> [Int]
    func busInUse(_ b: Int) -> Bool
    func number(of input: InputSource) -> Int
    func input(withID id: UUID?) -> InputSource?
    func meter(input id: UUID) -> (Float, Float)
    func meter(bus b: Int) -> (Float, Float)
    func reachesMaster(_ id: UUID) -> Bool
}

extension SwitcherEngine: MixerDesk {
    func meter(input id: UUID) -> (Float, Float) { audioMixer.meter(for: id) }
    func meter(bus b: Int) -> (Float, Float) { audioMixer.busMeter(b) }
    func reachesMaster(_ id: UUID) -> Bool { audioMixer.reachesMaster(id) }
}

extension MixerDesk {
    func bus<T>(_ b: Int, _ k: WritableKeyPath<BusSettings, T>) -> Binding<T> {
        Binding(get: { self.busSettings[b][keyPath: k] }, set: { self.busSettings[b][keyPath: k] = $0 })
    }
    func duck<T>(_ k: WritableKeyPath<DuckSettings, T>) -> Binding<T> {
        Binding(get: { self.ducking[keyPath: k] }, set: { self.ducking[keyPath: k] = $0 })
    }
    var headphones: Binding<Float> { Binding(get: { self.headphonesVolume }, set: { self.headphonesVolume = $0 }) }
    var monitor: Binding<Bool> { Binding(get: { self.monitorOn }, set: { self.monitorOn = $0 }) }
}

private struct MixerMirrorKey: EnvironmentKey { static let defaultValue: MixerMirror? = nil }
extension EnvironmentValues {
    /// Set in the Audio Mixer window while it operates the main Mac; nil everywhere else.
    var mixerMirror: MixerMirror? {
        get { self[MixerMirrorKey.self] }
        set { self[MixerMirrorKey.self] = newValue }
    }
}

// MARK: Values of a strip ↔ names

enum MixerValues {
    static func target(_ i: UUID) -> String { "in:" + i.uuidString }

    static func read(_ i: InputSource) -> MixFlat {
        var f: [String: MixVal] = [
            "name": .s(i.name), "vol": n(i.volume), "mute": .b(i.muted), "afv": .b(i.audioFollowsVideo), "solo": .b(i.solo),
            "gain": n(i.gainDB), "bal": n(i.balance), "ch1": n(i.channel1), "ch2": n(i.channel2), "hid": .b(i.hiddenInInputs),
            "fx.mode": .n(Double(i.audioFX.channelMode)), "fx.delay": .n(Double(i.audioFX.delayMs)),
            "fx.vis": .b(i.audioFX.visibleInMixer), "fx.dt": .b(i.audioFX.duckTrigger), "fx.dd": .b(i.audioFX.ducked)
        ]
        let on = i.buses.uppercased(), muted = i.mutedBuses.uppercased()
        for l in MixerRules.letters {
            f["on." + l] = .b(on.contains(l))
            f["bm." + l] = .b(muted.contains(l))
            if l == "M" { continue }
            let s = i.busSends[l] ?? BusSend()
            f["lvl." + l] = n(s.level)
            f["post." + l] = .b(s.followsFader)
        }
        plugins(i.audioFX, &f)
        return MixFlat(f)
    }
    static func read(_ b: BusSettings) -> MixFlat {
        var f: [String: MixVal] = ["vol": n(b.volume), "mute": .b(b.muted), "toM": .b(b.sendToMaster), "solo": .b(b.solo), "en": .b(b.enabled),
                                   "name": .s(b.name), "color": .s(b.color)]
        plugins(b.fx, &f)
        return MixFlat(f)
    }
    static func read(desk d: MixerDesk) -> MixFlat {
        var f: [String: MixVal] = ["hp": n(d.headphonesVolume), "mon": .b(d.monitorOn), "duck.on": .b(d.ducking.enabled),
                                   "duck.amt": n(d.ducking.amountDB), "duck.thr": n(d.ducking.thresholdDB), "duck.rel": n(d.ducking.releaseMs)]
        for (i, r) in d.audioOutputRoutes.prefix(9).enumerated() {
            f["route.\(i).on"] = .b(r.enabled); f["route.\(i).dev"] = .s(r.deviceUID); f["route.\(i).ch"] = .n(Double(r.firstChannel))
        }
        return MixFlat(f)
    }
    private static func n(_ v: Float) -> MixVal { .n(Double(v)) }
    private static func plugins(_ x: AudioFX, _ f: inout [String: MixVal]) {
        f["fx.nrOn"] = .b(x.denoiseOn); f["fx.nr"] = n(x.denoiseAmount)
        f["fx.gateOn"] = .b(x.gateOn); f["fx.gate"] = n(x.gateThreshold)
        f["fx.eqOn"] = .b(x.eqOn); f[MixerRules.eqKey] = .eq(x.eq)
        f["fx.compOn"] = .b(x.compOn); f["fx.comp"] = n(x.compThreshold); f["fx.ratio"] = n(x.compRatio)
        f[MixerRules.auKey] = .au(x.au.map { MixAU(id: $0.id, c: $0.component, n: $0.name, m: $0.manufacturer, by: $0.bypass) })
    }

    /// Sets checked values with the setters a click uses, each only when it differs (a setter redraws and tells the mixer).
    static func write(_ v: MixFlat, to i: InputSource) {
        var fx = i.audioFX
        for (k, x) in v.v {
            switch (k, x) {
            case ("name", .s(let s)): let t = s.trimmingCharacters(in: .whitespaces); if !t.isEmpty, t != i.name { i.name = t }     // an empty name is not kept, as on the strip
            case ("vol", .n(let n)): if i.volume != Float(n) { i.volume = Float(n) }
            case ("mute", .b(let b)): if i.muted != b { i.muted = b }
            case ("afv", .b(let b)): if i.audioFollowsVideo != b { i.audioFollowsVideo = b }
            case ("solo", .b(let b)): if i.solo != b { i.solo = b }
            case ("gain", .n(let n)): if i.gainDB != Float(n) { i.gainDB = Float(n) }
            case ("bal", .n(let n)): if i.balance != Float(n) { i.balance = Float(n) }
            case ("ch1", .n(let n)): if i.channel1 != Float(n) { i.channel1 = Float(n) }
            case ("ch2", .n(let n)): if i.channel2 != Float(n) { i.channel2 = Float(n) }
            case ("hid", .b(let b)): if i.hiddenInInputs != b { i.hiddenInInputs = b }
            case ("fx.mode", .n(let n)): fx.channelMode = Int(n)
            case ("fx.delay", .n(let n)): fx.delayMs = Int(n)
            case ("fx.vis", .b(let b)): fx.visibleInMixer = b
            case ("fx.dt", .b(let b)): fx.duckTrigger = b
            case ("fx.dd", .b(let b)): fx.ducked = b
            default: plugin(k, x, &fx)
            }
        }
        for l in MixerRules.letters {
            if case .b(let b)? = v["on." + l], i.onBus(l) != b { i.setBus(l, b) }
            if case .b(let b)? = v["bm." + l], i.mutedOn(l) != b { i.setMutedOn(l, b) }
            if l == "M" { continue }
            var s = i.send(l)
            if case .n(let n)? = v["lvl." + l] { s.level = Float(n) }
            if case .b(let b)? = v["post." + l] { s.followsFader = b }
            if s != i.send(l) { i.setSend(l, s) }
        }
        if fx != i.audioFX { i.audioFX = fx }
    }
    static func write(_ v: MixFlat, to b: inout BusSettings) {
        for (k, x) in v.v {
            switch (k, x) {
            case ("vol", .n(let n)): b.volume = Float(n)
            case ("mute", .b(let o)): b.muted = o
            case ("toM", .b(let o)): b.sendToMaster = o
            case ("solo", .b(let o)): b.solo = o
            case ("en", .b(let o)): b.enabled = o
            case ("name", .s(let s)): b.name = s
            case ("color", .s(let s)): b.color = s
            default: plugin(k, x, &b.fx)
            }
        }
    }
    static func write(_ v: MixFlat, toDesk d: MixerDesk) {
        var duck = d.ducking, routes = d.audioOutputRoutes, mon: Bool?
        for (k, x) in v.v {
            switch (k, x) {
            case ("hp", .n(let n)): if d.headphonesVolume != Float(n) { d.headphonesVolume = Float(n) }
            case ("mon", .b(let b)): mon = b
            case ("duck.on", .b(let b)): duck.enabled = b
            case ("duck.amt", .n(let n)): duck.amountDB = Float(n)
            case ("duck.thr", .n(let n)): duck.thresholdDB = Float(n)
            case ("duck.rel", .n(let n)): duck.releaseMs = Float(n)
            default:
                let p = k.split(separator: ".")
                guard p.count == 3, p[0] == "route", let i = Int(p[1]), routes.indices.contains(i) else { continue }
                switch (p[2], x) {
                case ("on", .b(let b)): routes[i].enabled = b
                case ("dev", .s(let s)): routes[i].deviceUID = s
                case ("ch", .n(let n)): routes[i].firstChannel = Int(n)
                default: break
                }
            }
        }
        if duck != d.ducking { d.ducking = duck }
        if routes != d.audioOutputRoutes { d.audioOutputRoutes = routes }
        if let mon, mon != d.monitorOn { d.monitorOn = mon }        // after the device it should play on
    }
    private static func plugin(_ k: String, _ v: MixVal, _ f: inout AudioFX) {
        switch (k, v) {
        case ("fx.nrOn", .b(let b)): f.denoiseOn = b
        case ("fx.nr", .n(let n)): f.denoiseAmount = Float(n)
        case ("fx.gateOn", .b(let b)): f.gateOn = b
        case ("fx.gate", .n(let n)): f.gateThreshold = Float(n)
        case ("fx.eqOn", .b(let b)): f.eqOn = b
        case (MixerRules.eqKey, .eq(let e)): f.eq = e
        case ("fx.compOn", .b(let b)): f.compOn = b
        case ("fx.comp", .n(let n)): f.compThreshold = Float(n)
        case ("fx.ratio", .n(let n)): f.compRatio = Float(n)
        case (MixerRules.auKey, .au(let a)):
            f.au = a.map { x in
                var s = f.au.first { $0.id == x.id } ?? {        // the plugin's own settings stay with the slot
                    var s = AUPluginSlot(component: x.c, name: x.n, manufacturer: x.m); s.id = x.id; return s
                }()
                s.bypass = x.by
                return s
            }
        default: break
        }
    }
}

// MARK: Main Mac

/// Shows the main Mac's mixer to a sub Mac and runs its commands.
@MainActor final class MixerHost: MacToolHost {
    private let e: SwitcherEngine
    private var acks = MixerAcks()
    private var gen = 0, order: [UUID] = []
    /// Any input's strip in the sub Mac's EQ window: its spectrum goes along with the meters.
    private var spectrumOn = false, lastFast = 0.0
    private var devices: [MixerDevice] = [], devicesAt = -1e9
    /// Counts changes of the plugin list; watched from the first question on.
    private var lib = 1, libWatch: AnyCancellable?
    private lazy var params = AUParamHost(unit: { AUHost.shared.unit($0) }, trouble: { [weak self] in self?.trouble($0) },
                                          closed: { AUHost.shared.refreshState($0) })

    init(_ e: SwitcherEngine) { self.e = e }

    /// Why this slot's plugin can't be set now.
    private func trouble(_ id: UUID) -> String? {
        guard AUChainBox.enabled else { return L("메인 맥에서 Audio Unit이 꺼져 있습니다") }
        if let x = AUHost.shared.errors[id] { return x }
        return AUHost.shared.unit(id) == nil && hasSlot(id) ? L("메인 맥이 플러그인을 불러오는 중입니다") : nil
    }
    private func hasSlot(_ id: UUID) -> Bool { (e.inputs.map(\.audioFX.au) + e.busSettings.map(\.fx.au)).contains { $0.contains { $0.id == id } } }

    private func ordered() -> [InputSource] {
        let list = e.inputs, ids = list.map(\.id)
        if ids != order { order = ids; gen += 1 }
        return list
    }

    func macState() -> any Codable & Sendable {
        var s = MixerState()
        let list = ordered()
        s.gen = gen
        s.rows = list.map { .init(id: $0.id, kind: $0.kind.rawValue, audio: $0.hasAudio) }
        s.t.reserveCapacity(list.count + 32)
        for i in list { s.t[MixerValues.target(i.id)] = MixerValues.read(i) }
        for (b, x) in e.busSettings.enumerated() { s.t["bus:\(b)"] = MixerValues.read(x) }
        s.t["desk"] = MixerValues.read(desk: e)
        for o in e.outputs {
            s.outs.append(.init(id: o.id, name: o.config.name, kind: o.config.kind.rawValue))
            s.t["out:" + o.id.uuidString] = MixFlat(["bus": .s(o.config.audioBus), "minus": .s(o.config.audioMinusInput?.uuidString ?? "")])
        }
        s.ack = acks.last
        s.pgm = e.programID; s.pvw = e.previewID
        s.over = list.map(\.id).filter { !e.overlayChannels(of: $0).isEmpty }
        s.buses = e.visibleBuses
        s.muteOnly = MuteOnly.enabled
        s.au = AUChainBox.enabled
        if libWatch == nil { libWatch = AUPluginLibrary.shared.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in MainActor.assumeIsolated { self?.lib += 1 } } }
        s.lib = lib
        s.fps = VideoSlot.programFPS
        if s.au {
            let h = AUHost.shared
            for a in list.map(\.audioFX.au) + e.busSettings.map(\.fx.au) { for x in a {
                s.auInfo[x.id.uuidString] = .init(err: h.errors[x.id], load: pct(h.loads[x.id]), dry: pct(h.dryShare[x.id]), bad: h.renderErrors[x.id] ?? 0,
                                                  late: Int(min(60, max(0, (h.unit(x.id)?.latency ?? 0).isFinite ? h.unit(x.id)?.latency ?? 0 : 0)) * 1000))
            } }
        }
        return s
    }
    private func pct(_ v: Double?) -> Int { v.map { $0.isFinite ? Int(max(0, min(999, $0 * 100)).rounded()) : 0 } ?? 0 }

    func macFast() -> (any Codable & Sendable)? {
        lastFast = CACurrentMediaTime()
        let list = ordered()
        var m = Data(capacity: 16 + list.count * 3)
        for b in 0..<AudioMixer.busCount { let x = e.audioMixer.busMeter(b); m.append(MeterBytes.pack(x.0)); m.append(MeterBytes.pack(x.1)) }
        for i in list {
            let x = e.audioMixer.meter(for: i.id)
            m.append(MeterBytes.pack(x.0)); m.append(MeterBytes.pack(x.1)); m.append(e.audioMixer.reachesMaster(i.id) ? 1 : 0)
        }
        return MixerFast(g: gen, m: m, s: spectrumOn ? EQSpectrumFeed.shared.remoteSnapshot().map { Data($0.map(MeterBytes.packDB)) } : nil)
    }

    func macCommand(_ name: String, _ body: Data, reply: @escaping (Data?, String?) -> Void) {
        let bad = L("메인 맥이 이 변경을 받지 않았습니다")
        switch name {
        case "set":
            guard let c = try? JSONDecoder().decode(MixSet.self, from: body) else { return reply(nil, bad) }
            let err = set(c)
            acks.saw(c.who, c.seq)          // refused too: the sub Mac shows this Mac's value again
            reply(nil, err)
        case "devices": reply(try? JSONEncoder().encode(outputDevices(fresh: true)), nil)
        case "plugins":
            guard AUChainBox.enabled else { return reply(try? JSONEncoder().encode([MixerPlugin]()), nil) }
            if AUPluginLibrary.shared.items.isEmpty { AUPluginLibrary.shared.refresh() }
            reply(try? JSONEncoder().encode(AUPluginLibrary.shared.shown.map { MixerPlugin(id: $0.id, name: $0.name, manufacturer: $0.manufacturer) }), nil)
        case "reload":
            guard let a = try? JSONDecoder().decode(MixerAsk.self, from: body), let id = UUID(uuidString: a.strip), hasSlot(id) else { return reply(nil, bad) }
            AUHost.shared.reload(id)
            reply(nil, nil)
        case "spectrum":
            guard let a = try? JSONDecoder().decode(MixerAsk.self, from: body) else { return reply(nil, bad) }
            watch(a)
            reply(nil, nil)
        case "library", "library.show", "library.scan": library(name, body, reply)
        default: if name.hasPrefix("au.") { params.command(name, body, reply: reply) } else { reply(nil, bad) }
        }
    }

    /// The plugin manager. Answers with the whole list.
    private func library(_ name: String, _ body: Data, _ reply: (Data?, String?) -> Void) {
        let all = AUPluginLibrary.shared
        guard AUChainBox.enabled else { return reply(nil, L("메인 맥에서 Audio Unit이 꺼져 있습니다")) }
        if name == "library.show" {
            guard let a = try? JSONDecoder().decode(MixerLibraryAsk.self, from: body), all.item(a.id) != nil else { return reply(nil, L("메인 맥에 없는 플러그인입니다")) }
            if a.on { if all.hidden.contains(a.id) { all.hidden.remove(a.id) } } else if !all.hidden.contains(a.id) { all.hidden.insert(a.id) }
        } else if name == "library.scan" {
            // it reads every installed plugin on the main thread: not while something goes out
            guard !e.outputs.contains(where: { $0.running }) else { return reply(nil, L("메인 맥이 송출·녹화 중이라 다시 검색하지 않았습니다")) }
            all.refresh()
        }
        reply(try? JSONEncoder().encode(all.items.prefix(3000).map {
            MixerLibraryItem(id: $0.id, n: String($0.name.prefix(MixerRules.maxName)), m: String($0.manufacturer.prefix(MixerRules.maxName)),
                             ver: String($0.version.prefix(40)), v3: $0.isV3, on: !all.hidden.contains($0.id))
        }), nil)
    }

    private func set(_ c: MixSet) -> String? {
        let bad = L("메인 맥이 이 변경을 받지 않았습니다"), gone = L("메인 맥에 이 채널이 더 이상 없습니다")
        guard !c.v.v.isEmpty else { return bad }
        var v = MixFlat()
        for (k, x) in c.v.v { guard let ok = MixerRules.clean(c.t, k, x) else { return bad }; v[k] = ok }      // all of it or nothing
        if c.t.hasPrefix("in:") {
            guard let id = UUID(uuidString: String(c.t.dropFirst(3))), let i = e.input(withID: id) else { return gone }
            guard plugins(&v, have: i.audioFX.au) else { return L("메인 맥에 없는 플러그인입니다") }
            MixerValues.write(v, to: i)
        } else if let b = MixerRules.bus(c.t) {
            guard plugins(&v, have: e.busSettings[b].fx.au) else { return L("메인 맥에 없는 플러그인입니다") }
            var s = e.busSettings[b]
            MixerValues.write(v, to: &s)
            if s != e.busSettings[b] { e.busSettings[b] = s }
        } else if c.t == "desk" {
            for (k, x) in v.v {
                guard k.hasSuffix(".dev") || k.hasSuffix(".ch"), let i = Int(k.split(separator: ".")[1]) else { continue }
                // only a device and a pair that are there, as in the sheet
                if case .s(let uid) = x, !uid.isEmpty, uid != e.audioOutputRoutes[i].deviceUID, !outputDevices().contains(where: { $0.id == uid }) { return L("메인 맥에 없는 오디오 장치입니다") }
                if case .n(let ch) = x, Int(ch) != e.audioOutputRoutes[i].firstChannel {
                    var uid = e.audioOutputRoutes[i].deviceUID
                    if case .s(let s)? = v["route.\(i).dev"] { uid = s }
                    guard Int(ch) < max(2, outputDevices().first { $0.id == uid }?.channels ?? 2) else { return bad }
                }
            }
            MixerValues.write(v, toDesk: e)
            if case .b(true)? = v["mon"], !e.monitorOn { return e.audioMixer.monitorError ?? L("메인 맥의 헤드폰 모니터를 켤 수 없습니다") }
        } else {
            guard let o = e.outputs.first(where: { "out:" + $0.id.uuidString == c.t }) else { return L("메인 맥에 이 출력이 더 이상 없습니다") }
            var minus: UUID?
            if case .s(let s)? = v["minus"], let id = UUID(uuidString: s) {
                guard e.input(withID: id)?.hasAudio == true, o.config.kind == .stream else { return gone }
                minus = id
            }
            if case .s(let b)? = v["bus"] { o.config.audioMinusInput = nil; o.config.audioMinusInput2 = nil; o.config.audioBus = b }
            if v["minus"] != nil { if minus == nil { o.config.audioMinusInput2 = nil }; o.config.audioMinusInput = minus }
        }
        return nil
    }

    /// A new plugin must be one of this Mac's; its name comes from here.
    private func plugins(_ v: inout MixFlat, have: [AUPluginSlot]) -> Bool {
        guard case .au(var a)? = v[MixerRules.auKey] else { return true }
        for k in a.indices where !have.contains(where: { $0.id == a[k].id }) {
            if AUPluginLibrary.shared.items.isEmpty { AUPluginLibrary.shared.refresh() }
            let used = (e.inputs.map(\.audioFX.au) + e.busSettings.map(\.fx.au)).contains { $0.contains { $0.id == a[k].id } }
            guard AUChainBox.enabled, !used, let p = AUPluginLibrary.shared.item(a[k].c) else { return false }
            a[k].n = p.name; a[k].m = p.manufacturer
        }
        v[MixerRules.auKey] = .au(a)
        return true
    }

    private func outputDevices(fresh: Bool = false) -> [MixerDevice] {
        let now = CACurrentMediaTime()
        if fresh || now - devicesAt > 5 { devices = CoreAudioOutputs.devices().map { MixerDevice(id: $0.uid, name: $0.name, channels: $0.channels) }; devicesAt = now }
        return devices
    }

    // MARK: Spectrum for the sub Mac's EQ window

    private func watch(_ a: MixerAsk) {
        var tap: Int?
        if a.strip.hasPrefix("in:"), let id = UUID(uuidString: String(a.strip.dropFirst(3))) { tap = e.input(withID: id)?.dsp.tapID }
        else if let b = MixerRules.bus(a.strip) { tap = e.audioMixer.busTapID(b) }
        EQSpectrumFeed.shared.remote(tap.map { ($0, a.pre) })
        let was = spectrumOn
        spectrumOn = tap != nil
        lastFast = CACurrentMediaTime()
        if spectrumOn && !was { lease() }
    }
    /// The sub Mac is gone without a word (nobody asks for the meters any more): the tap goes too.
    private func lease() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.spectrumOn else { return }
            if CACurrentMediaTime() - self.lastFast < 2 { return self.lease() }
            self.spectrumOn = false
            EQSpectrumFeed.shared.remote(nil)
        }
    }
}

// MARK: Sub Mac

/// One input of the main Mac as the strips show it. Only the base class, which starts nothing; its plugins are never loaded here.
final class MixerMirrorInput: InputSource {
    override var hostsAudio: Bool { false }
    @Published var sounds = false
    override var hasAudio: Bool { sounds }
}

/// An output's bus in the audio matrix.
@Observable final class MixerMirrorOutput: Identifiable {
    let id: UUID
    var name = ""
    var kind = OutputKind.record
    var bus = "M"
    var minus: UUID?
    init(id: UUID) { self.id = id }
}

/// The main Mac's mixer on this Mac. Nothing in here is saved, and nothing reaches this Mac's engine: a change made in the
/// window becomes a command, the main Mac's answer becomes what the window shows (MixerSync).
@Observable final class MixerMirror: MixerDesk {
    static let shared = MixerMirror()

    // MixerDesk: what the strips read and set
    var inputs: [InputSource] { _ = listRevision; return inputList }
    var busSettings = [BusSettings](repeating: BusSettings(), count: AudioMixer.busCount) { didSet { touched(Self.busTargets) } }
    private(set) var visibleBuses: [Int] = []
    var headphonesVolume: Float = 1 { didSet { touched(["desk"]) } }
    var monitorOn = false { didSet { touched(["desk"]) } }
    var audioOutputRoutes = [AudioOutputRoute](repeating: AudioOutputRoute(), count: 9) { didSet { touched(["desk"]) } }
    var ducking = DuckSettings() { didSet { touched(["desk"]) } }
    private(set) var programID: UUID?
    private(set) var previewID: UUID?
    private(set) var outputs: [MixerMirrorOutput] = []

    // The rest of the window
    /// The first state is here.
    private(set) var ready = false
    private(set) var up = false
    private(set) var muteOnly = false
    /// Audio Units are switched on there / what they report / which ones there are.
    private(set) var auOn = false
    private(set) var auInfo: [String: MixerState.AUInfo] = [:]
    private(set) var plugins: [MixerPlugin] = []
    /// nil: a main Mac on 3.0.8, which has no plugin settings and no plugin manager for a sub Mac.
    private(set) var lib: Int?
    /// The plugin manager's list; asked for while that window is open.
    private(set) var library: [MixerLibraryItem] = []
    @ObservationIgnored var managing = false
    private(set) var devices: [MixerDevice] = []
    private(set) var fps = 0.0
    /// The last refusal, shown for a few seconds.
    private(set) var problem: String?
    /// Which bus the faders set (this Mac's own mixer keeps its own choice).
    var faderBus = 0
    /// The strip the EQ window shows of the main Mac; nil = it shows one of this Mac.
    var eqStrip: String?

    private var inputList: [InputSource] = []
    private var listRevision = 0
    private var overlays: Set<UUID> = []
    @ObservationIgnored private var sync = MixerSync(who: UUID().uuidString)
    @ObservationIgnored private var who = ""
    @ObservationIgnored private var subs: [UUID: AnyCancellable] = [:]
    @ObservationIgnored private var dirty: Set<String> = []
    @ObservationIgnored private var collecting = false
    @ObservationIgnored private var applying = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var problemNo = 0
    @ObservationIgnored private var gen = -1
    @ObservationIgnored private var place: [UUID: Int] = [:]
    @ObservationIgnored private var glide = MeterGlide()
    @ObservationIgnored private(set) var spectrum: [Float] = []
    @ObservationIgnored private var spectrumWanted: MixerAsk?
    private static let busTargets = (0..<AudioMixer.busCount).map { "bus:\($0)" }

    private init() { who = sync.who }

    func overlayChannels(of id: UUID) -> [Int] { overlays.contains(id) ? [1] : [] }
    func busInUse(_ b: Int) -> Bool { b == 0 || visibleBuses.contains(b) || (busSettings.indices.contains(b) && busSettings[b].enabled) }
    func number(of input: InputSource) -> Int { (inputList.firstIndex { $0.id == input.id } ?? -1) + 1 }
    func input(withID id: UUID?) -> InputSource? { id.flatMap { id in inputList.first { $0.id == id } } }

    // MARK: Meters

    func meter(bus b: Int) -> (Float, Float) { bars(b * 2) }
    func meter(input id: UUID) -> (Float, Float) { place[id].map { bars(16 + $0 * 3) } ?? (0, 0) }
    func reachesMaster(_ id: UUID) -> Bool { place[id].map { glide.raw(16 + $0 * 3 + 2) != 0 } ?? false }
    private func bars(_ i: Int) -> (Float, Float) {
        let now = CACurrentMediaTime()
        return (MeterBytes.level(glide.value(i, at: now)), MeterBytes.level(glide.value(i + 1, at: now)))
    }

    // MARK: Changes made here → commands

    func set(_ o: MixerMirrorOutput, bus: String) { o.bus = bus; o.minus = nil; touched(["out:" + o.id.uuidString]) }
    func set(_ o: MixerMirrorOutput, minus: UUID?) { o.minus = minus; touched(["out:" + o.id.uuidString]) }

    /// Read after the change (a publisher says so before it), once for all changes of this turn.
    private func touched(_ t: [String]) {
        guard !applying else { return }
        dirty.formUnion(t)
        guard !collecting else { return }
        collecting = true
        DispatchQueue.main.async { [weak self] in self?.collecting = false; self?.collect(); self?.pump() }
    }

    private func read(_ t: String) -> MixFlat? {
        if t == "desk" { return MixerValues.read(desk: self) }
        if let b = MixerRules.bus(t) { return MixerValues.read(busSettings[b]) }
        if t.hasPrefix("in:") { return UUID(uuidString: String(t.dropFirst(3))).flatMap { input(withID: $0) }.map(MixerValues.read) }
        guard let o = output(t) else { return nil }
        return MixFlat(["bus": .s(o.bus), "minus": .s(o.minus?.uuidString ?? "")])
    }
    private func output(_ t: String) -> MixerMirrorOutput? { outputs.first { "out:" + $0.id.uuidString == t } }

    private func collect() {
        let all = dirty
        dirty = []
        var list = false
        for t in all { if let now = read(t), sync.edited(t, now).contains(where: { $0.hasPrefix("on.") || $0 == "fx.vis" || $0 == "name" }) { list = true } }
        if list { listRevision &+= 1 }      // which strips there are: not on every step of a fader
        if !up { show(sync.dropped(at: CACurrentMediaTime())) }     // never queued: back to what the main Mac said last
    }

    private func pump() {
        let now = CACurrentMediaTime()
        if up {
            for s in sync.due(now) {
                MainActor.assumeIsolated {
                    MacLink.shared.ask(.mixer, "set", s) { [weak self] _, err in if let err { self?.say(err) } }
                }
            }
        }
        if sync.busy, timer == nil {
            let t = Timer(timeInterval: MixerSync.interval, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)       // also while a fader is dragged
            timer = t
        }
    }
    private func tick() {
        collect()
        pump()
        show(sync.settle(pressed: Self.pressed, at: CACurrentMediaTime()))
        if !sync.busy { timer?.invalidate(); timer = nil }
    }
    private static var pressed: Bool { NSEvent.pressedMouseButtons & 1 != 0 }

    private func say(_ text: String) {
        problem = text
        problemNo += 1
        let no = problemNo
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in if self?.problemNo == no { self?.problem = nil } }
    }

    // MARK: The main Mac's state → what is shown

    private func show(_ changed: [String: MixFlat]) {
        guard !changed.isEmpty else { return }
        applying = true
        defer { applying = false }
        var buses = busSettings, list = false
        for (t, all) in changed {
            var v = MixFlat()
            for (k, x) in all.v { if let ok = MixerRules.clean(t, k, x) { v[k] = ok } }
            if t.hasPrefix("in:") {
                guard let i = UUID(uuidString: String(t.dropFirst(3))).flatMap({ input(withID: $0) }) else { continue }
                let was = (i.buses, i.audioFX.visibleInMixer, i.name)
                MixerValues.write(v, to: i)
                if was != (i.buses, i.audioFX.visibleInMixer, i.name) { list = true }
            } else if let b = MixerRules.bus(t) {
                MixerValues.write(v, to: &buses[b])
            } else if t == "desk" {
                MixerValues.write(v, toDesk: self)
            } else if let o = output(t) {
                if case .s(let s)? = v["bus"], o.bus != s { o.bus = s }
                if case .s(let s)? = v["minus"], o.minus != UUID(uuidString: s) { o.minus = UUID(uuidString: s) }
            }
        }
        if buses != busSettings { busSettings = buses }
        for t in changed.keys { if let real = read(t) { sync.took(t, real) } }
        if list { listRevision &+= 1 }
    }

    private func apply(_ s: MixerState) {
        collect()       // a change of this very moment is not lost to a state that is a little older
        applying = true
        let rows = Array(s.rows.prefix(MixerRules.maxInputs))
        var seen: Set<UUID> = [], fresh: [InputSource] = [], next: [InputSource] = []
        for r in rows where seen.insert(r.id).inserted {
            let kind = InputKind(rawValue: r.kind) ?? .color
            let i: MixerMirrorInput
            if let old = input(withID: r.id) as? MixerMirrorInput, old.kind == kind { i = old } else {
                var c = InputConfig(kind: kind, name: "")
                c.id = r.id
                i = MixerMirrorInput(config: c)
                let t = MixerValues.target(r.id)
                subs[r.id] = i.objectWillChange.sink { [weak self] _ in self?.touched([t]) }
                fresh.append(i)
            }
            if i.sounds != r.audio { i.sounds = r.audio; listRevision &+= 1 }
            next.append(i)
        }
        if next.map(\.id) != inputList.map(\.id) || !fresh.isEmpty { inputList = next }
        for id in subs.keys where !seen.contains(id) { subs[id] = nil }
        let outs = s.outs.prefix(MixerRules.maxInputs).map { o -> MixerMirrorOutput in
            let x = outputs.first { $0.id == o.id } ?? MixerMirrorOutput(id: o.id)
            if x.name != o.name { x.name = o.name }
            if let k = OutputKind(rawValue: o.kind), x.kind != k { x.kind = k }
            return x
        }
        if outs.map(\.id) != outputs.map(\.id) { outputs = outs }
        if programID != s.pgm { programID = s.pgm }
        if previewID != s.pvw { previewID = s.pvw }
        if overlays != Set(s.over) { overlays = Set(s.over) }
        let vis = s.buses.filter { (1..<AudioMixer.busCount).contains($0) }
        if visibleBuses != vis { visibleBuses = vis }
        if faderBus != 0, !vis.contains(faderBus) { faderBus = 0 }
        if muteOnly != s.muteOnly { muteOnly = s.muteOnly }
        let info = s.auInfo.mapValues { x in var x = x; x.err = x.err.map(AppLanguage.fromOtherMac); return x }
        if auInfo != info { auInfo = info }
        if fps != s.fps { fps = s.fps }
        let list = lib != s.lib
        if list { lib = s.lib }
        if auOn != s.au { auOn = s.au; if auOn { loadPlugins(); loadLibrary() } } else if list, auOn { loadPlugins(); loadLibrary() }
        gen = s.gen
        place = Dictionary(rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        applying = false
        // an input whose object is new (it was replaced by another kind) gets everything
        for i in fresh { if let t = read(MixerValues.target(i.id)) { sync.took(MixerValues.target(i.id), t) } }
        show(sync.incoming(s.t, ack: s.ack[who] ?? 0, pressed: Self.pressed, at: CACurrentMediaTime()))
        if !ready { ready = true }
    }

    // MARK: Questions

    func loadDevices() { ask("devices", MixerAsk()) { [weak self] (d: [MixerDevice]) in self?.devices = d } }
    func loadPlugins() { ask("plugins", MixerAsk()) { [weak self] (p: [MixerPlugin]) in self?.plugins = p } }
    func loadLibrary() { if managing, lib != nil { ask("library", MacNoBody()) { [weak self] (l: [MixerLibraryItem]) in self?.library = l } } }
    func rescanLibrary() { ask("library.scan", MacNoBody()) { [weak self] (l: [MixerLibraryItem]) in self?.library = l } }
    /// In the strips' menus on the main Mac or not.
    func offer(_ id: String, _ on: Bool) {
        guard up, let i = library.firstIndex(where: { $0.id == id }) else { return }
        library[i].on = on
        MainActor.assumeIsolated {
            MacLink.shared.ask(.mixer, "library.show", MixerLibraryAsk(id: id, on: on)) { [weak self] _, err in
                if let err { self?.say(err); self?.loadLibrary() }      // done: its new list number brings the list
            }
        }
    }
    /// A plugin of the main Mac and the strip it is on.
    func plugin(_ id: UUID) -> (slot: AUPluginSlot, strip: String)? {
        for i in inputs { if let s = i.audioFX.au.first(where: { $0.id == id }) { return (s, i.name) } }
        for (b, x) in busSettings.enumerated() { if let s = x.fx.au.first(where: { $0.id == id }) { return (s, Self.busName(x, b)) } }
        return nil
    }
    static func busName(_ x: BusSettings, _ b: Int) -> String { b == 0 ? "Master" : x.title(b) }
    func bypass(_ id: UUID, _ on: Bool) {
        for i in inputs { if let k = i.audioFX.au.firstIndex(where: { $0.id == id }) { i.audioFX.au[k].bypass = on; return } }
        for b in busSettings.indices { if let k = busSettings[b].fx.au.firstIndex(where: { $0.id == id }) { busSettings[b].fx.au[k].bypass = on; return } }
    }
    func reloadPlugin(_ id: UUID) {
        MainActor.assumeIsolated { MacLink.shared.ask(.mixer, "reload", MixerAsk(strip: id.uuidString)) { [weak self] _, err in if let err { self?.say(err) } } }
    }
    /// The EQ window's spectrum of this strip ("in:…", "bus:…"), nil = no longer.
    func watchSpectrum(_ strip: String?, pre: Bool = false) {
        spectrumWanted = strip.map { MixerAsk(strip: $0, pre: pre) }
        spectrum = []
        if up { MainActor.assumeIsolated { _ = MacLink.shared.send(.mixer, "spectrum", spectrumWanted ?? MixerAsk()) } }
    }
    /// Only if no other strip took its place meanwhile (SwiftUI shows the new one first).
    func unwatchSpectrum(_ strip: String) { if spectrumWanted?.strip == strip { watchSpectrum(nil) } }
    private func ask<T: Decodable>(_ name: String, _ body: any Encodable & Sendable, _ then: @escaping (T) -> Void) {
        MainActor.assumeIsolated {
            MacLink.shared.ask(.mixer, name, body) { [weak self] d, err in
                if let d, let v = try? JSONDecoder().decode(T.self, from: d) { then(v) } else if let err { self?.say(err) }
            }
        }
    }
}

extension MixerMirror: MacToolMirror {
    func macApply(state: Data) { if let s = try? JSONDecoder().decode(MixerState.self, from: state) { apply(s) } }

    func macApply(fast: Data) {
        guard let f = try? JSONDecoder().decode(MixerFast.self, from: fast), f.g == gen else { return }
        glide.set([UInt8](f.m), at: CACurrentMediaTime())
        spectrum = f.s?.map(MeterBytes.db) ?? []
    }

    func macLink(up on: Bool) {
        guard up != on else { return }
        up = on
        if on {
            if auOn { loadPlugins(); loadLibrary() }
            if let w = spectrumWanted { watchSpectrum(w.strip, pre: w.pre) }
        } else {
            dirty = []
            show(sync.dropped(at: CACurrentMediaTime()))
            glide.clear(); spectrum = []
        }
    }

    /// Another main Mac, or none: as new. A new name too, so that no old number answers for a new change.
    func macReset() {
        applying = true
        defer { applying = false }
        timer?.invalidate(); timer = nil
        dirty = []; subs = [:]; place = [:]; gen = -1
        sync = MixerSync(who: UUID().uuidString); who = sync.who
        glide.clear(); spectrum = []; spectrumWanted = nil; eqStrip = nil
        ready = false; problem = nil
        inputList = []; outputs = []; overlays = []; visibleBuses = []; faderBus = 0
        programID = nil; previewID = nil; muteOnly = false; fps = 0
        busSettings = [BusSettings](repeating: BusSettings(), count: AudioMixer.busCount)
        headphonesVolume = 1; monitorOn = false; ducking = DuckSettings()
        audioOutputRoutes = [AudioOutputRoute](repeating: AudioOutputRoute(), count: 9)
        auOn = false; auInfo = [:]; plugins = []; devices = []; lib = nil; library = []
        MainActor.assumeIsolated { MainMacWindows.closeAll() }
        listRevision &+= 1
    }
}

enum MixerLink {
    /// Once at launch. Two small objects; the link calls them only while a sub Mac operates this mixer / this window the main Mac's.
    @MainActor static func register(_ e: SwitcherEngine) {
        MacLink.shared.add(host: MixerHost(e), for: .mixer)
        MacLink.shared.add(mirror: MixerMirror.shared, for: .mixer)
    }
}
