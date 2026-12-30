import Foundation
import AppKit

/// 2.9.6 ME 2 v2: the three setup steps of Settings › ME 2 (where it goes, its sound, its multiview), kept on
/// this Mac (outputs and monitors belong to the machine). Nothing here runs until "Turn on ME 2".
struct ME2Setup: Codable, Equatable {
    static let key = "me2Setup"
    /// Step 1: Output 2–4 (their bus carries ME 2), an NDI / OMT sender "HongMix ME 2", a monitor (screen key).
    var outputs: [Int] = []
    var ndi = false
    var omt = false
    var monitorKey: String? = nil
    /// Step 2: bus 1…7 (A…G) for ME 2's sound; 0 = none (Master always stays ME 1).
    var audioBus = 0
    /// Step 3: "window" = open the ME 2 window, "off" = nothing, else a screen key for the ME 2 MultiView.
    var multiview = "window"

    init() {}
    init(from decoder: Decoder) throws {        // tolerant: a missing or unknown field keeps its default
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ME2Setup()
        outputs = c.value(.outputs, d.outputs).filter { (2...4).contains($0) }
        ndi = c.value(.ndi, d.ndi)
        omt = c.value(.omt, d.omt)
        monitorKey = c.value(.monitorKey, d.monitorKey)
        audioBus = c.value(.audioBus, d.audioBus)
        multiview = c.value(.multiview, d.multiview)
    }

    static func load() -> ME2Setup {
        guard let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(ME2Setup.self, from: d) else { return ME2Setup() }
        return s
    }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) } }

    /// The NDI / OMT sender name step 1 uses.
    static let ndiName = "HongMix ME 2"
    /// The ME 2 MultiView's name (step 3, and the ready-made layout).
    static let multiViewName = "ME 2"

    /// The network senders step 1 asks for.
    var senders: [OutputKind] { (ndi ? [.ndi] : []) + (omt ? [.omt] : []) }
}

extension SwitcherEngine {
    /// "Turn on ME 2" with the three steps: ME 2 on, then its outputs, sound and multiview. Returns what it set up
    /// (for the notice). Main thread.
    @discardableResult
    func turnOnME2(_ setup: ME2Setup) -> [String] {
        guard me2 == nil else { return [] }
        setME2Enabled(true)
        guard me2 != nil else { return [] }
        var done: [String] = []
        for n in setup.outputs.sorted() where (2...4).contains(n) {
            setBusSource(n, .me(2))
            done.append("Output \(n)")
        }
        for kind in setup.senders {
            let label = kind == .omt ? "OMT" : "NDI"
            if let o = outputs.first(where: { $0.config.kind == kind && $0.config.netName == ME2Setup.ndiName }) {
                o.config.source = .me(2)
                if !o.running { _ = startOutput(o) }
            } else {
                var c = OutputConfig(kind: kind, name: "\(label) ME 2")
                c.netName = ME2Setup.ndiName
                c.source = .me(2)
                addOutput(c)
                if let o = outputs.last { _ = startOutput(o) }
            }
            done.append(label)
        }
        if let key = setup.monitorKey, let screen = MonitorIdentity.screen(forKey: key) {
            DisplayMap.shared.set(source: .me(2), for: screen)
            done.append(DisplayMap.shared.displayName(screen))
        }
        if setup.audioBus > 0, setup.audioBus < AudioMixer.busCount {
            setME2AudioBus(setup.audioBus)
            done.append("Bus \(AudioBus.all[setup.audioBus])")
        }
        if setup.multiview != "off", setup.multiview != "window", let screen = MonitorIdentity.screen(forKey: setup.multiview) {
            let id = ensureME2MultiView()
            DisplayMap.shared.set(source: multiViewSource(multiViews.firstIndex { $0.id == id } ?? 0), for: screen)
            done.append("MultiView ME 2")
        }
        return done
    }

    /// What `turnOnME2` would take away from a Delay that goes out now (DelaySourceConfirm).
    func me2TakesFromDelay(_ setup: ME2Setup) -> [String] {
        var out = setup.outputs.sorted().filter { (2...4).contains($0) && busGoesOut($0) && leavesDelay(.output($0), .me(2)) }.map { "Output \($0)" }
        for kind in setup.senders {
            if let o = outputs.first(where: { $0.config.kind == kind && $0.config.netName == ME2Setup.ndiName }), o.running,
               leavesDelay(o.config.source ?? ((2...4).contains(o.config.bus) ? .output(o.config.bus) : .program), .me(2)) { out.append(o.config.name) }
        }
        for (key, new) in [(setup.monitorKey, BusSource.me(2)), (setup.multiview, .multiview)] as [(String?, BusSource)] {
            guard let key, let screen = MonitorIdentity.screen(forKey: key), let a = DisplayMap.shared.assignment(for: screen), a.on,
                  leavesDelay(a.source, new) else { continue }
            out.append(DisplayMap.shared.displayName(screen))
        }
        return out
    }

    /// The "ME 2" MultiView (ready-made ME 2 layout); made when missing. Returns its id.
    @discardableResult
    func ensureME2MultiView() -> UUID {
        if let m = multiViews.first(where: { $0.layout == .me2 }) { return m.id }
        var m = MultiViewConfig(name: ME2Setup.multiViewName, layout: .me2)
        m.labels = ["", "", "ME 1 PGM"]     // cell 3 shows ME 1's Program: say so (not "OUTPUT")
        multiViews.append(m)
        return m.id
    }

    /// What would go black (or lose ME 2) if ME 2 were turned off now: running outputs, streams and recordings
    /// showing ME 2 (directly, through Output 2–4, or a MultiView with an ME 2 cell), and monitors showing it.
    /// Empty = nobody uses it: off needs no confirmation.
    func me2Usage() -> [String] {
        guard me2 != nil else { return [] }
        func showsME2(_ s: BusSource?) -> Bool {
            guard let s else { return false }
            switch s {
            case .me(let n): return n == 2
            case .output(let n): return (2...4).contains(n) && showsME2(busSources[n - 2])
            case .multiview: return multiViews.first.map { $0.resolvedSlots.contains { $0 == .me2 || $0 == .me2Preview } } ?? false
            case .multiviewID(let id):
                return multiViews.first { $0.id == id }.map { $0.resolvedSlots.contains { $0 == .me2 || $0 == .me2Preview } } ?? false
            default: return false
            }
        }
        var out: [String] = []
        for o in outputs where o.running {
            let c = o.config
            let src: BusSource? = c.source ?? ((2...4).contains(c.bus) ? busSources[c.bus - 2] : nil)
            if showsME2(src) { out.append(c.name.isEmpty ? c.kind.label : c.name) }
        }
        for (key, a) in DisplayMap.shared.assignments where a.on && showsME2(a.source) {
            if MonitorIdentity.screen(forKey: key) != nil { out.append(a.name) }
        }
        return out
    }
}
