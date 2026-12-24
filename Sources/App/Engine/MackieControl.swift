import CoreMIDI
import Foundation

/// Behringer X-Touch (or any Mackie Control surface) as a mixer: motor faders follow the input
/// strips of the audio mixer (same list and order), scribble strips show names and tally colours,
/// MUTE / SOLO / SELECT (= Preview) / REC (= audio follows video) buttons with LEDs, V-Pots = pan,
/// meters, fader 9 = Master, BANK / CHANNEL buttons page through more than 8 inputs. Main thread.
final class MackieControl: ObservableObject {
    @Published var enabled = UserDefaults.standard.object(forKey: "mackieEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "mackieEnabled"); sent.removeAll(); updateRate() }
    }
    /// MIDI port of the surface; "" = find an X-Touch / Mackie by name. Network MIDI (RTP-MIDI,
    /// macOS "MIDI Network Setup") shows up as a session port with its own name: pick it here.
    @Published var port = UserDefaults.standard.string(forKey: "mackiePort") ?? "" {
        didSet { UserDefaults.standard.set(port, forKey: "mackiePort") }
    }
    /// All MIDI inputs, for the port picker.
    @Published private(set) var ports: [String] = []
    /// The connected surface (nil = none found).
    @Published private(set) var deviceName: String?
    @Published private(set) var bankStart = 0
    /// 2.9.6: ME 2 layer (F1, only while ME 2 is on): SELECT = ME 2 Preview, its LED and the scribble colours follow
    /// ME 2, the bottom row says "ME2 n". Faders, mute, solo, rec stay the audio mixer (same layout).
    @Published private(set) var me2Layer = false

    private weak var router: MIDIRouter?
    private weak var engine: SwitcherEngine?
    private var timer: Timer?
    private var source: Int32?
    private var dest: MIDIEndpointRef = 0
    private var touched = Set<Int>()
    private var sent: [String: [UInt8]] = [:]     // last message per control: only changes are sent

    static func isSurface(_ name: String) -> Bool {
        let n = name.lowercased()
        // X-Touch Mini / Compact / Extender speak their own MIDI layouts (often mapped by MIDI learn): never taken
        return (n.contains("x-touch") && !n.contains("mini") && !n.contains("ext") && !n.contains("compact")) || n.contains("mackie") || n.contains("mcu")
    }

    func start(router r: MIDIRouter, engine e: SwitcherEngine) {
        router = r
        engine = e
        r.onBatch = { [weak self] in self?.handle($0) ?? IndexSet() }
        schedule()
    }

    /// #153: no surface, or turned off and already blanked: only the once-a-second look for one is left.
    private var slow = false
    private func updateRate() {
        let idle = dest == 0 || (!enabled && !shown)
        guard timer != nil, idle != slow else { return }
        slow = idle
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        let t = Timer(timeInterval: slow ? 1 : 0.05, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)   // keeps running while a menu is open or a dialog is up
        timer = t
    }

    private func channels(_ e: SwitcherEngine) -> [InputSource] {
        e.inputs.filter { $0.hasAudio && $0.audioFX.visibleInMixer }
    }

    private func input(_ strip: Int, _ e: SwitcherEngine) -> InputSource? {
        let c = channels(e), i = bankStart + strip
        return i < c.count ? c[i] : nil
    }

    /// Main. Returns the messages it used (they do not also run the learned MIDI mappings).
    private func handle(_ batch: [(MIDIInMessage, MIDISourceInfo)]) -> IndexSet {
        var taken = IndexSet()
        guard enabled, dest != 0, let e = engine, let src = source else { return taken }
        // a fast fader move arrives as many values in one burst: only the last per fader is applied
        var lastFader: [Int: Int] = [:]
        for (k, (m, info)) in batch.enumerated() where info.uniqueID == src {
            let b = m.bytes
            if b.count > 2, b[0] & 0xF0 == 0xE0 { lastFader[Int(b[0] & 0x0F)] = k }
        }
        for (k, (m, info)) in batch.enumerated() where info.uniqueID == src {
            let b = m.bytes
            guard !b.isEmpty, let ev = Mackie.parse(status: b[0], b.count > 1 ? b[1] : 0, b.count > 2 ? b[2] : 0) else { continue }
            taken.insert(k)
            switch ev {
            case .fader(let s, _) where lastFader[s] != k:
                touchedAt[s] = ticks                      // an earlier value of the same burst: skipped
            case .fader(8, let v): e.masterVolume = Float(v); touchedAt[8] = ticks
            case .fader(let s, let v): input(s, e)?.volume = Float(v); touchedAt[s] = ticks
            case .touch(let s, let on):
                if on { touched.insert(s); touchedAt[s] = ticks } else { touched.remove(s); sent["f\(s)"] = nil }   // release: snap to the value
            case .vpot(let s, let d):
                if let i = input(s, e) { i.balance = min(1, max(-1, i.balance + Float(d) * 0.05)) }
            case .button(let button, true):
                press(button, e)
            case .button:
                break
            }
        }
        return taken
    }

    private func press(_ b: Mackie.Button, _ e: SwitcherEngine) {
        let count = channels(e).count
        switch b {
        case .mute(let s): input(s, e)?.muted.toggle()
        case .solo(let s): input(s, e)?.solo.toggle()
        case .select(let s):
            if let i = input(s, e) { if me2Layer && e.me2 != nil { e.me2SetPreview(i.id) } else { e.setPreview(i.id) } }
        case .f1: me2Layer = e.me2 != nil ? !me2Layer : false
        case .rec(let s): input(s, e)?.audioFollowsVideo.toggle()
        case .vpotPush(let s): input(s, e)?.balance = 0
        case .bankLeft: bankStart = Mackie.bank(bankStart, by: -8, channels: count)
        case .bankRight: bankStart = Mackie.bank(bankStart, by: 8, channels: count)
        case .channelLeft: bankStart = Mackie.bank(bankStart, by: -1, channels: count)
        case .channelRight: bankStart = Mackie.bank(bankStart, by: 1, channels: count)
        }
    }

    private func findSurface() {
        guard let t = router?.transport else { return }
        let s = t.sources.first { port.isEmpty ? Self.isSurface($0.name) : $0.name == port }
        let names = t.sources.map(\.name)
        if ports != names { ports = names }
        let d = s.flatMap { t.destination(for: $0.info) }?.ref ?? 0
        if s?.uniqueID != source || d != dest { sent.removeAll(); touched.removeAll() }   // (re)plugged: send everything
        source = s?.uniqueID
        dest = d
        if deviceName != s?.name { deviceName = s?.name }
    }

    private var ticks = 0
    /// Tick of the last fader / touch message per fader: a touch whose release got lost ends after 2 s of quiet.
    private var touchedAt: [Int: Int] = [:]
    /// Something was sent since the surface was last cleared (turned off: blanked once, not left looking live).
    private var shown = false
    private func tick() {
        // the device list once a second (plugging a surface in shows within a second); off or no surface: nothing else
        ticks += 1
        if slow || ticks % 20 == 1 { findSurface() }
        defer { updateRate() }
        if !enabled, shown, dest != 0, let t = router?.transport {
            shown = false
            t.send((0..<9).map { Mackie.fader(strip: $0, 0) } + (Mackie.Button.allLEDs + [.f1]).map { Mackie.led($0, .off) }
                   + (0..<8).map { Mackie.ringOff(strip: $0) }, to: dest)
            t.sendSysEx((0..<8).flatMap { [Mackie.lcd(strip: $0, row: 0, ""), Mackie.lcd(strip: $0, row: 1, "")] }
                        + [Mackie.colors(Array(repeating: .off, count: 8))], to: dest)
            return
        }
        guard enabled, dest != 0, let e = engine, let t = router?.transport else { return }
        shown = true
        // once a second everything again: a surface that just came up (or was switched off and on) drops the first messages
        if ticks % 20 == 0 {
            sent.removeAll()
            for s in touched where ticks - (touchedAt[s] ?? 0) > 40 { touched.remove(s) }
        }
        let strips = channels(e)          // once per tick (it filters every input)
        let count = strips.count
        if bankStart != Mackie.bank(bankStart, by: 0, channels: count) { bankStart = Mackie.bank(bankStart, by: 0, channels: count) }
        if me2Layer && e.me2 == nil { me2Layer = false }      // ME 2 turned off: back to ME 1
        let layer2 = me2Layer
        var short: [(String, [UInt8])] = [("F1", Mackie.led(.f1, layer2 ? .on : .off))]
        var sysex: [(String, [UInt8])] = []
        var colors: [Mackie.Color] = []
        for s in 0..<8 {
            let i = bankStart + s < count ? strips[bankStart + s] : nil
            if !touched.contains(s) { short.append(("f\(s)", Mackie.fader(strip: s, Double(i?.volume ?? 0)))) }
            short.append(("m\(s)", Mackie.led(.mute(s), i?.muted == true ? .on : .off)))
            short.append(("s\(s)", Mackie.led(.solo(s), i?.solo == true ? .on : .off)))
            let pvw = layer2 ? e.me2?.previewID : e.previewID
            short.append(("p\(s)", Mackie.led(.select(s), i != nil && i?.id == pvw ? .on : .off)))
            short.append(("r\(s)", Mackie.led(.rec(s), i?.audioFollowsVideo == true ? .on : .off)))
            short.append(("v\(s)", Mackie.ring(strip: s, pan: Double(i?.balance ?? 0))))
            sysex.append(("t\(s)", Mackie.lcd(strip: s, row: 0, i?.name ?? "")))
            sysex.append(("b\(s)", Mackie.lcd(strip: s, row: 1, i.map { (layer2 ? "ME2 " : "") + "\(e.number(of: $0))" } ?? "")))
            if layer2 {
                colors.append(i.map { [Mackie.Color.white, .red, .green][e.me2Tally(of: $0.id)] } ?? .off)
            } else {
                // the app's tally (with "one tally rule" on also layers, MultiLayout boxes and virtual inputs)
                colors.append(i.map { e.tallyIsME2($0) ? .yellow : [Mackie.Color.white, .red, .green][e.tally(of: $0)] } ?? .off)
            }
        }
        if !touched.contains(8) { short.append(("f8", Mackie.fader(strip: 8, Double(e.masterVolume)))) }
        sysex.append(("c", Mackie.colors(colors)))
        let shortOut = short.filter { sent[$0.0] != $0.1 }
        let sysexOut = sysex.filter { sent[$0.0] != $0.1 }
        for (k, v) in shortOut + sysexOut { sent[k] = v }
        // meters fall by themselves on the surface: send the level every tick while there is signal
        let meters = (0..<8).compactMap { s -> [UInt8]? in
            guard bankStart + s < count else { return nil }
            let i = strips[bankStart + s]
            let (l, r) = e.audioMixer.meter(for: i.id)
            let level = Mackie.meterLevel(peak: max(l, r))
            return level > 0 ? Mackie.meter(strip: s, level: level) : nil
        }
        t.send(shortOut.map(\.1) + meters, to: dest)
        if !sysexOut.isEmpty { t.sendSysEx(sysexOut.map(\.1), to: dest) }
    }
}
