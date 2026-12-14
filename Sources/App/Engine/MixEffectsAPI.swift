import Foundation

/// API for ME 2, the Master Overlays and Master FTB, following vMix: switching functions take `Mix=`
/// (0 = ME 1, 1 = ME 2; overlays also a list, `Mix=0,1` = both), and the XML state has one
/// `<mix number="2">` block, so Companion's vMix module works unchanged (its "Mix 2" = ME 2).
enum MixEffectsAPI {
    struct Outcome { var handled: Bool; var error: String? }
    private static let pass = Outcome(handled: false, error: nil)
    private static func done(_ error: String? = nil) -> Outcome { Outcome(handled: true, error: error) }

    static func perform(_ fn: String, _ q: [String: String], input: InputSource?, durationMs: Int?,
                        _ e: SwitcherEngine) -> Outcome {
        let value = q["value"] ?? ""
        switch fn {
        case "me2on": e.setME2Enabled(true); return done()
        case "me2off": e.setME2Enabled(false); return done()
        case "me2onoff": e.setME2Enabled(e.me2 == nil); return done()
        case "setmename":       // Value=2,Name
            let p = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 2, p[0] == "2", !p[1].isEmpty else { return done("Value=2,Name") }
            guard e.me2 != nil else { return done(me2Off) }
            e.setME2Name(p[1]); return done()
        case "setme2transition":   // Value=Effect[,ms]
            let p = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let name = p.first, let t = TransitionType.named(name), t != .dip else { return done("Value=Fade|Merge|Wipe|Slide|Fly|CrossZoom|Zoom[,ms]") }
            guard let cur = e.me2 else { return done(me2Off) }
            let ms = p.count > 1 ? Int(p[1]) : cur.transition.durationMs
            guard let ms, ms >= 0 else { return done("Duration in ms") }
            e.setME2Transition(TransitionSlot(type: t, durationMs: ms)); return done()
        case "masterfadetoblack": e.toggleMasterFTB(); return done()
        case "setme2audiobus":   // Value=A…G or None
            guard e.me2 != nil else { return done(me2Off) }
            let v = value.trimmingCharacters(in: .whitespaces).uppercased()
            if v.isEmpty || v == "NONE" || v == "OFF" { e.setME2AudioBus(nil); return done() }
            guard let b = AudioBus.index(v.hasPrefix("BUS") ? String(v.dropFirst(3)) : v), b > 0 else { return done("Value=A…G or None") }
            e.setME2AudioBus(b); return done()
        case "me2follow":
            guard e.me2 != nil else { return done(me2Off) }
            e.me2Follow(); return done()
        case "me2own":
            guard e.me2 != nil else { return done(me2Off) }
            e.me2Own(); return done()
        case "cutboth":
            guard e.me2 != nil else { return done(me2Off) }
            if let i = input { e.setPreview(i.id) }
            e.cutBoth(); return done()
        case "autoboth":
            guard e.me2 != nil else { return done(me2Off) }
            if let i = input { e.setPreview(i.id) }
            e.autoBoth(); return done()
        case "setme2stinger":   // Value=input (number / name) [,cut point ms], or None = ME 1's Stinger 1
            guard e.me2 != nil else { return done(me2Off) }
            let parts = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            if parts.first?.lowercased() == "none" || parts.isEmpty { e.setME2Stinger(StingerConfig()); return done() }
            guard let i = APIProcessor.resolveInput(parts[0], e) ?? input else { return done("Input not found") }
            let cut = parts.count > 1 ? Int(parts[1]) : nil
            e.setME2Stinger(StingerConfig(inputID: i.id, cutPointMs: cut ?? e.me2?.stinger.cutPointMs ?? 500))
            return done()
        case "setinputdestination":   // Input=…, Value=Normal|Both|ME1|ME2
            guard let i = input else { return done("Input not found") }
            guard let d = InputDestination.named(value) else { return done("Value=Normal|Both|ME1|ME2") }
            i.destination = d; return done()
        default: break
        }
        if fn.hasPrefix("masteroverlay") { return done(masterOverlay(fn.dropFirst("masteroverlay".count), input, e)) }

        guard let raw = q["mix"]?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return pass }
        let parts = raw.split(separator: ",").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard !parts.contains(where: { $0 == nil }) else { return done("Mix=0 (ME 1) or 1 (ME 2)") }
        let mixes = Set(parts.compactMap { $0 })
        if let bad = mixes.first(where: { $0 < 0 || $0 > 1 }) { return done("Mix \(bad) not available (0 = ME 1, 1 = ME 2)") }
        guard mixes.contains(1) else { return pass }
        guard e.me2 != nil else { return done(me2Off) }
        if mixes.count > 1 && !fn.hasPrefix("overlayinput") { return done("A list of mixes only for overlays") }
        guard let err = me2(fn, input: input, durationMs: durationMs, e) else {
            return mixes.contains(0) ? pass : done()      // Mix=0,1: ME 1 runs its own part next
        }
        return done(err)
    }

    private static let me2Off = "ME 2 is off (ME2On)"

    /// One switching function on ME 2. nil = done, else an error.
    private static func me2(_ fn: String, input: InputSource?, durationMs: Int?, _ e: SwitcherEngine) -> String? {
        if let i = input, i.destination == .me1Only { return "Input is Only ME 1" }
        if let t = TransitionType.named(fn), t != .dip {
            if let i = input { e.me2SetPreview(i.id) }
            guard e.me2?.previewID != nil else { return "ME 2 has no Preview" }
            e.me2Auto(t, durationMs: durationMs)
            return nil
        }
        if fn.hasPrefix("overlayinput") {
            let rest = fn.dropFirst("overlayinput".count)
            guard let ch = rest.first.flatMap({ Int(String($0)) }), (1...MEPanel.overlayCount).contains(ch) else {
                return "ME 2 has overlays 1…\(MEPanel.overlayCount)"
            }
            switch rest.dropFirst() {
            case "", "zoom":
                guard let i = input else { return "Input not found" }
                e.me2ToggleOverlay(ch, i.id)
            case "in":
                guard let i = input else { return "Input not found" }
                e.me2OverlayIn(ch, i.id)
            case "out", "off": e.me2OverlayOut(ch)
            case "last": e.me2ToggleOverlay(ch, nil)
            default: return "Unknown overlay function"
            }
            return nil
        }
        if fn.hasPrefix("stinger") {
            guard fn == "stinger1" else { return "ME 2 has Stinger1 only" }
            if let i = input { e.me2SetPreview(i.id) }
            guard e.me2?.previewID != nil else { return "ME 2 has no Preview" }
            e.me2Stinger()
            return nil
        }
        // Transition1…4 (Companion's Transition action): ME 1's effect and duration on that button, run on ME 2
        if fn.hasPrefix("transition"), let n = Int(fn.dropFirst("transition".count)), (1...4).contains(n) {
            if let i = input { e.me2SetPreview(i.id) }
            guard e.me2?.previewID != nil else { return "ME 2 has no Preview" }
            let slot = e.transitionSlots[n - 1]
            guard slot.type != .dip else { return "ME 2 has no FadeToBlack transition" }
            e.me2Auto(slot.type, durationMs: slot.durationMs)
            return nil
        }
        switch fn {
        case "previewinput":
            guard let i = input else { return "Input not found" }
            e.me2SetPreview(i.id)
        case "activeinput", "cutdirect":
            guard let i = input else { return "Input not found" }
            e.me2CutDirect(i.id)
        case "cut":
            if let i = input { e.me2SetPreview(i.id) }
            e.me2Cut()
        case "quickplay":
            guard let i = input else { return "Input not found" }
            e.me2SetPreview(i.id)
            e.me2Auto()
        case "fadetoblack", "ftb":
            e.me2ToggleFTB()
        default:
            return "\(fn) does not take Mix"
        }
        return nil
    }

    /// MasterOverlay1, …1In, …1Out (Input= for the input; none = the channel's last input).
    private static func masterOverlay(_ rest: Substring, _ input: InputSource?, _ e: SwitcherEngine) -> String? {
        guard let ch = rest.first.flatMap({ Int(String($0)) }), (1...MasterState.overlayCount).contains(ch) else {
            return "Master overlays 1…\(MasterState.overlayCount)"
        }
        switch rest.dropFirst() {
        case "": e.toggleMasterOverlay(ch, input?.id)
        case "in":
            guard let id = input?.id ?? e.master.overlayIDs[ch - 1], e.input(withID: id) != nil else { return "Input not found" }
            e.masterOverlayIn(ch, id)
        case "out", "off": e.masterOverlayOut(ch)
        default: return "Unknown master overlay function"
        }
        return nil
    }

    /// `<mix number="2">` (as vMix, read by Companion) plus HongMix's own `<hmME>` and `<hmMaster>`.
    static func stateXML(_ e: SwitcherEngine) -> String {
        var x = ""
        if let m = e.me2 {
            let pvw = e.number(ofID: m.previewID), pgm = e.number(ofID: m.programID)
            x += "<mix number=\"2\"><preview>\(pvw)</preview><active>\(pgm)</active></mix>"
            x += "<hmME number=\"2\" name=\"\(esc(m.name))\" follow=\"\(tf(m.follow))\" transitioning=\"\(tf(m.transitioning))\""
            let bus = m.audioBus.map { AudioBus.all[$0] } ?? ""
            let sg = e.me2StingerConfig
            x += " fadeToBlack=\"\(tf(m.ftbOn))\" effect=\"\(m.transition.type.label)\" duration=\"\(m.transition.durationMs)\" audioBus=\"\(bus)\""
            x += " stingerInput=\"\(e.number(ofID: sg.inputID))\" stingerCut=\"\(sg.cutPointMs)\" stingerOwn=\"\(tf(m.stinger.inputID != nil))\">"
            for c in 0..<MEPanel.overlayCount { x += overlay(c, m.overlayOn[c] ? m.overlayIDs[c] : nil, e) }
            x += "</hmME>"
        }
        x += "<hmMaster fadeToBlack=\"\(tf(e.master.ftbOn))\">"
        for c in 0..<MasterState.overlayCount { x += overlay(c, e.master.overlayOn[c] ? e.master.overlayIDs[c] : nil, e) }
        x += "</hmMaster>"
        return x
    }

    private static func overlay(_ c: Int, _ id: UUID?, _ e: SwitcherEngine) -> String {
        let n = id.map { e.number(ofID: $0) } ?? 0
        return n > 0 ? "<overlay number=\"\(c + 1)\">\(n)</overlay>" : "<overlay number=\"\(c + 1)\" />"
    }
    private static func tf(_ b: Bool) -> String { b ? "True" : "False" }
    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
