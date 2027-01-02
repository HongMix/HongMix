import Foundation
import QuartzCore

/// Transition effects.
enum TransitionType: String, Codable, CaseIterable, Identifiable {
    case fade, merge, wipe, slide, fly, crossZoom, zoom, dip

    var id: String { rawValue }
    var label: String {
        switch self {
        case .fade: return "Fade"
        case .merge: return "Merge"
        case .wipe: return "Wipe"
        case .slide: return "Slide"
        case .fly: return "Fly"
        case .crossZoom: return "CrossZoom"
        case .zoom: return "Zoom"
        case .dip: return "FadeToBlack"
        }
    }
    var shaderCode: Int32 {
        switch self {
        case .fade: return 1
        case .wipe: return 2
        case .slide: return 3
        case .dip: return 4
        case .merge: return 5
        case .fly: return 6
        case .crossZoom: return 7
        case .zoom: return 8
        }
    }
    static func named(_ s: String) -> TransitionType? {
        allCases.first { $0.label.caseInsensitiveCompare(s) == .orderedSame || $0.rawValue.caseInsensitiveCompare(s) == .orderedSame }
    }
}

/// One of the four transition buttons (effect + duration).
struct TransitionSlot: Codable, Equatable {
    var type: TransitionType
    var durationMs: Int
}

enum OverlayEffect: String, Codable, CaseIterable, Identifiable {
    case cut, fade, zoom, slide
    var id: String { rawValue }
    var label: String {
        switch self {
        case .cut: return "Cut"
        case .fade: return "Fade"
        case .zoom: return "Zoom"
        case .slide: return "Slide"
        }
    }
}

struct OverlaySettings: Codable, Equatable {
    var effect: OverlayEffect = .fade
    var durationMs: Int = 500
    var autoCloseSeconds: Double = 0    // 0 = stays until turned off
    var pip = false                     // Picture-in-Picture (else full screen)
    var pipX: Float = 0.9               // pan (-2…2)
    var pipY: Float = 0.9
    var pipZoom: Float = 0.33

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = OverlaySettings()
        effect = c.value(.effect, d.effect)
        durationMs = c.value(.durationMs, d.durationMs)
        autoCloseSeconds = c.value(.autoCloseSeconds, d.autoCloseSeconds)
        pip = c.value(.pip, d.pip)
        pipX = c.value(.pipX, d.pipX)
        pipY = c.value(.pipY, d.pipY)
        pipZoom = c.value(.pipZoom, d.pipZoom)
    }
}

struct OverlayState {
    var id: UUID?
    var target: Float = 0
    var alpha: Float = 0
    /// Going out while its title plays its own Out: seconds the layer still stays as it is. Then it goes at once (`clears`:
    /// nothing of the title is left) or with the channel's effect.
    var hold: Double = 0
    var clears = false
    /// Longest Out an overlay waits for.
    static let longestHold = 10.0

    /// Out; `out` = the title's own Out (seconds, nothing left after it), 0 s = none.
    mutating func leave(out: (seconds: Double, clears: Bool), frameDuration: Double) {
        target = 0
        hold = out.seconds > 0 ? min(OverlayState.longestHold, out.seconds) + 3 * frameDuration : 0
        clears = out.clears && out.seconds <= OverlayState.longestHold
    }
    /// Seconds until it is out of the picture (0 = it is, or it is not going).
    func left(_ s: OverlaySettings) -> Double {
        guard target == 0, alpha > 0 else { return 0 }
        let fade = s.effect == .cut || s.durationMs <= 0 ? 0 : Double(alpha) * Double(s.durationMs) / 1000
        return hold > 0 ? hold + (clears ? 0 : fade) : fade
    }

    /// One frame of overlay fades: each channel moves towards its target at its effect's speed (Cut = at once).
    static func fade(_ overlays: inout [OverlayState], _ settings: [OverlaySettings], frameDuration: Double) {
        for i in 0..<overlays.count {
            let os = i < settings.count ? settings[i] : OverlaySettings()
            let step: Float = (os.effect == .cut || os.durationMs <= 0) ? 1 : Float(frameDuration * 1000 / Double(os.durationMs))
            var o = overlays[i]
            if o.hold > 0 {
                o.hold = o.target > 0 || o.hold <= frameDuration + 1e-6 ? 0 : o.hold - frameDuration      // (no extra frame from rounding)
                if o.target == 0 {
                    if o.hold == 0 && o.clears { o.alpha = 0 }
                    overlays[i] = o
                    continue
                }
            }
            if o.alpha < o.target { o.alpha = min(o.target, o.alpha + step) }
            if o.alpha > o.target { o.alpha = max(o.target, o.alpha - step) }
            overlays[i] = o
        }
    }

    /// One frame of a 1 s fade to (or from) black.
    static func fadeToBlack(_ level: inout Float, target: Float, frameDuration: Double) {
        let step = Float(frameDuration / 1.0)
        if level < target { level = min(target, level + step) }
        if level > target { level = max(target, level - step) }
    }
}

/// Stinger transition: a media input (ideally with alpha) played over the cut.
struct StingerConfig: Codable, Equatable {
    var inputID: UUID?
    var cutPointMs: Int = 500
    /// 2.9.4: a name for the button ("" = the media input's name), and whether its sound goes out
    var name = ""
    var audio = true
    /// 2.9.4 v2: the stinger's sound level (dB, -40…0) and "program −10 dB while it plays"
    var levelDB: Float = 0
    var duckProgram = false

    init() {}
    init(inputID: UUID?, cutPointMs: Int) { self.inputID = inputID; self.cutPointMs = cutPointMs }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inputID = try c.decodeIfPresent(UUID.self, forKey: .inputID)
        cutPointMs = (try? c.decodeIfPresent(Int.self, forKey: .cutPointMs)) ?? 500
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        audio = (try? c.decodeIfPresent(Bool.self, forKey: .audio)) ?? true
        levelDB = (try? c.decodeIfPresent(Float.self, forKey: .levelDB)) ?? 0
        duckProgram = (try? c.decodeIfPresent(Bool.self, forKey: .duckProgram)) ?? false
    }
}

struct StingerState {
    var slot: Int
    var id: UUID
    var start: CFTimeInterval
    var cutMs: Int
    var audio = true
    var level: Float = 1          // linear
    var duck = false
    var cutDone = false
}

/// One mix/effects bank (render-thread copy, guarded by the engine's state lock): what is on Program and Preview, its transition, overlays, fade to black and stinger.
/// ME 1 is the main switcher; a second ME renders the same inputs with its own state.
struct MEState {
    var programID: UUID?
    /// The picture before a CUT, kept below a title that plays its In over it (`TitleCutIn.over`). Program is the title already.
    /// Whoever changes `programID` ends it.
    var under: Under?
    var previewID: UUID?
    var transition: TransitionType = .fade
    var transitionActive = false
    var transitionStart: CFTimeInterval = 0
    var transitionDuration: Double = 1.0
    var manualT: Float? = nil
    var overlays = [OverlayState](repeating: OverlayState(), count: 8)
    var overlaySettings = [OverlaySettings](repeating: OverlaySettings(), count: 8)
    var ftbTarget: Float = 0
    var ftb: Float = 0
    var stinger: StingerState? = nil
}

extension MEState {
    /// `end`: the title covers it now (or is fully in); then it fades for a partly transparent title, which would show a jump to black.
    /// `.infinity`: a title that leaves most of the picture free (a lower third): it stays, with its sound, while that title is on Program.
    struct Under: Equatable {
        var id: UUID, end: CFTimeInterval
        var stays: Bool { end == .infinity }
        static let fade = 0.25
        func alpha(_ now: CFTimeInterval) -> Float { Float(max(0, min(1, 1 - (now - end) / Self.fade))) }
        var gone: CFTimeInterval { end + Self.fade }
    }

    /// Moves this ME on by one frame: the running transition (swapping Program and Preview at its end), the
    /// stinger's cut point, overlay fades and fade to black. Returns the transition position for this frame
    /// and whether the transition finished in it.
    mutating func advance(now: CFTimeInterval, frameDuration: Double) -> (t: Float, completed: Bool) {
        var stingerCut = false
        return advance(now: now, frameDuration: frameDuration, stingerCut: &stingerCut)
    }

    /// As above; `stingerCut` turns true on the frame the stinger reaches its cut point.
    mutating func advance(now: CFTimeInterval, frameDuration: Double, stingerCut: inout Bool) -> (t: Float, completed: Bool) {
        var completed = false
        var t: Float = 0
        if let u = under, now >= u.gone { under = nil }
        if transitionActive, manualT == nil, previewID == nil {      // the incoming input is gone: Program stays
            transitionActive = false
            completed = true
        }
        if transitionActive {
            if let m = manualT {
                t = m
            } else {
                t = Float((now - transitionStart) / transitionDuration)
                if t >= 1 {
                    swap(&programID, &previewID)
                    under = nil
                    transitionActive = false
                    completed = true
                    t = 0
                }
            }
        }
        if var sg = stinger, !sg.cutDone, (now - sg.start) * 1000 >= Double(sg.cutMs) {
            if previewID != nil { swap(&programID, &previewID); under = nil }     // the incoming input was removed: Program stays
            sg.cutDone = true
            stinger = sg
            stingerCut = true
        }
        OverlayState.fade(&overlays, overlaySettings, frameDuration: frameDuration)
        OverlayState.fadeToBlack(&ftb, target: ftbTarget, frameDuration: frameDuration)
        return (t, completed)
    }

    // Switching (the engine calls these under its state lock and mirrors the result on the main thread)

    /// CUT: Preview goes to Program and the old Program to Preview, at once. `over`: until then the old one stays below it.
    mutating func cut(over: CFTimeInterval? = nil) {
        transitionActive = false
        manualT = nil
        stinger?.cutDone = true          // a playing stinger must not swap this cut back at its own cut point
        let old = programID
        programID = previewID
        previewID = old
        keepUnder(old, over)
    }
    private mutating func keepUnder(_ old: UUID?, _ end: CFTimeInterval?) {
        let was = under.flatMap { $0.stays ? $0.id : nil }
        under = nil
        if old == programID {       // the same title again
            if let was { under = Under(id: was, end: .infinity) }
        } else if let end, programID != nil, let id = was ?? old, id != programID {     // from title to title the same picture stays below
            under = Under(id: id, end: end)
        }
    }

    /// Puts `id` straight on Program; Preview stays.
    mutating func cutDirect(_ id: UUID?, over: CFTimeInterval? = nil) {
        transitionActive = false
        manualT = nil
        stinger?.cutDone = true          // a playing stinger must not swap this cut back at its own cut point
        let old = programID
        programID = id
        keepUnder(old, over)
    }

    /// Starts an AUTO transition to Preview. False when one is already running, a stinger plays or Preview is empty.
    mutating func startAuto(_ type: TransitionType, seconds: Double, now: CFTimeInterval) -> Bool {
        guard !transitionActive, stinger == nil, previewID != nil else { return false }
        transition = type
        transitionDuration = seconds
        transitionStart = now
        manualT = nil
        transitionActive = true
        return true
    }

    /// Overlay channel `c` (0-based) fades in with `id`; a different input starts from transparent.
    mutating func overlayIn(_ c: Int, _ id: UUID) {
        if overlays[c].id != id { overlays[c].alpha = 0 }
        overlays[c].id = id
        overlays[c].target = 1
        overlays[c].hold = 0
    }

    mutating func overlayOut(_ c: Int) { overlays[c].target = 0 }

    /// Fade to black on/off; returns whether it is now going to black.
    mutating func toggleFTB() -> Bool {
        ftbTarget = ftbTarget > 0 ? 0 : 1
        return ftbTarget > 0
    }

    /// Clears every reference to a removed input.
    mutating func forget(_ id: UUID) {
        if programID == id { programID = nil; under = nil }
        if under?.id == id { under = nil }
        if previewID == id {
            previewID = nil
            transitionActive = false         // it was coming in: the mix ends and Program stays (it ended black)
            manualT = nil
        }
        for i in 0..<overlays.count where overlays[i].id == id { overlays[i] = OverlayState() }
        if stinger?.id == id { stinger = nil }
    }

    /// Preview is what comes in right now: a transition runs, or a stinger has not reached its cut.
    var mixing: Bool { transitionActive || (stinger.map { !$0.cutDone } ?? false) }

    /// What stays in this ME's picture: while something comes in, that and not Program; overlays that are on. A title that is in the
    /// picture but not here is on its way out (its text waits). Pulling the T-bar back makes Program stay again.
    var staying: [UUID?] {
        [mixing && previewID != nil ? previewID : programID, under.flatMap { $0.stays && !mixing ? $0.id : nil }] + overlays.map { $0.target > 0 ? $0.id : nil }
    }

    /// The T-bar lies at one of its ends (a worn fader jitters by a few steps there).
    static func tbarRests(_ v: Float) -> Bool { v < 0.02 || v > 0.98 }

    /// A T-bar at rest says nothing while an AUTO or a stinger runs; one that is really moved takes over, as before.
    func ignoresTBar(_ v: Float) -> Bool {
        manualT == nil && (transitionActive || stinger != nil) && Self.tbarRests(v)
    }

    /// True when `id` is in this ME's picture: Program, Preview during a transition, a visible overlay, the stinger.
    func isOnAir(_ id: UUID) -> Bool {
        id == programID || (transitionActive && id == previewID) || id == under?.id
            || overlays.contains { $0.id == id && $0.alpha > 0 } || stinger?.id == id
    }

    /// Inputs this ME shows or is about to show (Program, Preview, overlays on or fading, stinger): they must keep decoding.
    func visibleIDs() -> Set<UUID> {
        var ids: Set<UUID> = []
        if let p = programID { ids.insert(p) }
        if let p = previewID { ids.insert(p) }
        if let u = under { ids.insert(u.id) }
        for o in overlays where o.alpha > 0 || o.target > 0 { if let id = o.id { ids.insert(id) } }
        if let s = stinger { ids.insert(s.id) }
        return ids
    }

    /// Audio follow video: how loud each input this ME has on air should be (0–1), at transition position `t`.
    func airWeights(t: Float) -> [UUID: Float] {
        var weights: [UUID: Float] = [:]
        if let a = programID { weights[a] = transitionActive ? (1 - t) : 1 }
        if let u = under, u.stays { weights[u.id] = transitionActive && previewID != u.id ? (1 - t) : 1 }       // (a mix back to it: it was there all the time)
        if transitionActive, let b = previewID { weights[b] = max(weights[b] ?? 0, t) }
        for o in overlays where o.alpha > 0 {
            if let id = o.id { weights[id] = max(weights[id] ?? 0, o.alpha) }
        }
        if let sg = stinger {
            // 2.9.4 v2: "program −10 dB while the stinger plays" (everything else on air), then its own level
            if sg.duck {
                // in place, by index: iterating `weights.keys` while writing copied the dictionary every tick
                var i = weights.startIndex
                while i != weights.endIndex {
                    if weights.keys[i] != sg.id { weights.values[i] *= 0.316 }
                    i = weights.index(after: i)
                }
            }
            if sg.audio { weights[sg.id] = sg.level }
        }
        return weights
    }
}

/// Automatic switches to backup inputs: which inputs were left (oldest first) and what is on Program instead. Any other
/// switch in between (the operator's, a macro's) ends it: then nothing goes back by itself.
struct FailoverTrail {
    private(set) var left: [UUID] = []
    private(set) var now: UUID?
    private var back: Set<UUID> = []

    /// `id` lost its signal on Program and `backup` goes on instead.
    mutating func failed(_ id: UUID, to backup: UUID) {
        if now != id { left = [] }
        if let k = left.firstIndex(of: backup) { left.removeSubrange(k...) } else { left.append(id) }
        now = backup
        back.remove(id)
    }

    mutating func programChanged(to id: UUID?) { if !left.isEmpty, id != now { self = FailoverTrail() } }

    mutating func signal(_ id: UUID, good: Bool) {
        if good, left.contains(id) { back.insert(id) } else { back.remove(id) }
    }

    /// It does not return by itself. One left before it still does, also when this one is on Program as its backup.
    mutating func staysAway(_ id: UUID) {
        left.removeAll { $0 == id }
        back.remove(id)
    }

    /// The input is gone.
    mutating func forget(_ id: UUID) {
        staysAway(id)
        if now == id { self = FailoverTrail() }
    }

    /// The input to go back to (the first one left, of those with a signal again).
    var target: UUID? { left.first { back.contains($0) } }

    mutating func returned(to id: UUID) {
        if let k = left.firstIndex(of: id) { left.removeSubrange(k...) }
        back.remove(id)
        now = id
    }
}

/// The layer above every ME (like a downstream keyer): 2 Master Overlays and a Master fade to black that
/// cover ME 1 and ME 2 alike. Render thread copy.
struct MasterState {
    static let overlayCount = 2
    var overlays = [OverlayState](repeating: OverlayState(), count: overlayCount)
    var overlaySettings = [OverlaySettings](repeating: OverlaySettings(), count: overlayCount)
    var ftbTarget: Float = 0
    var ftb: Float = 0

    mutating func advance(frameDuration: Double) {
        OverlayState.fade(&overlays, overlaySettings, frameDuration: frameDuration)
        OverlayState.fadeToBlack(&ftb, target: ftbTarget, frameDuration: frameDuration)
    }

    func isOnAir(_ id: UUID) -> Bool { overlays.contains { $0.id == id && $0.alpha > 0 } }

    mutating func forget(_ id: UUID) {
        for i in 0..<overlays.count where overlays[i].id == id { overlays[i] = OverlayState() }
    }

    func visibleIDs() -> Set<UUID> {
        Set(overlays.filter { $0.alpha > 0 || $0.target > 0 }.compactMap(\.id))
    }

    /// Audio follow video for the Master Overlays.
    func airWeights() -> [UUID: Float] {
        var w: [UUID: Float] = [:]
        for o in overlays where o.alpha > 0 { if let id = o.id { w[id] = max(w[id] ?? 0, o.alpha) } }
        return w
    }
}

/// What the operator sees of ME 2 (main thread) and what a project saves of it.
struct MEPanel: Codable, Equatable {
    static let overlayCount = 4
    var name = "ME 2"
    var programID: UUID?
    var previewID: UUID?
    var overlayIDs = [UUID?](repeating: nil, count: overlayCount)
    var overlayOn = [Bool](repeating: false, count: overlayCount)
    var overlaySettings = [OverlaySettings](repeating: OverlaySettings(), count: overlayCount)
    var ftbOn = false
    /// CUT/AUTO transition of ME 2 (one effect + duration).
    var transition = TransitionSlot(type: .fade, durationMs: 500)
    /// ME 2 copies what ME 1 switches until someone switches on ME 2 itself.
    var follow = true
    var transitioning = false
    /// Bus (1…7 = A…G) that carries ME 2's audio follow video; nil = none.
    var audioBus: Int?
    /// ME 2's stinger (media input + cut point); no input = ME 1's Stinger 1.
    var stinger = StingerConfig()

    mutating func forget(_ id: UUID) {
        if programID == id { programID = nil }
        if previewID == id { previewID = nil }
        if stinger.inputID == id { stinger.inputID = nil }
        for i in 0..<overlayIDs.count where overlayIDs[i] == id { overlayIDs[i] = nil; overlayOn[i] = false }
    }
}

/// The Master Overlays and Master FTB as the operator sees them (main thread) and a project saves them.
struct MasterPanel: Codable, Equatable {
    var overlayIDs = [UUID?](repeating: nil, count: MasterState.overlayCount)
    var overlayOn = [Bool](repeating: false, count: MasterState.overlayCount)
    var overlaySettings = [OverlaySettings](repeating: OverlaySettings(), count: MasterState.overlayCount)
    var ftbOn = false

    mutating func forget(_ id: UUID) {
        for i in 0..<overlayIDs.count where overlayIDs[i] == id { overlayIDs[i] = nil; overlayOn[i] = false }
    }
}

/// Where an input may go when ME 2 exists (Input settings › Destination).
enum InputDestination: String, Codable, CaseIterable {
    /// Goes where it is switched; ME 2 comes along while it follows ME 1.
    case normal
    /// Always on both MEs (an intro video), even when ME 2 is on its own.
    case both
    /// Never on ME 2 (a countdown for the hall).
    case me1Only
    /// Never on ME 1 (commercials for the stream): switched on ME 1 it goes to ME 2 only.
    case me2Only

    var label: String {
        switch self {
        case .normal: return "Normal"
        case .both: return "Both"
        case .me1Only: return "ME1"
        case .me2Only: return "ME2"
        }
    }
    static func named(_ s: String) -> InputDestination? {
        switch s.lowercased().replacingOccurrences(of: " ", with: "") {
        case "normal", "": return .normal
        case "both", "always", "alwaysboth": return .both
        case "me1", "me1only", "only1": return .me1Only
        case "me2", "me2only", "only2": return .me2Only
        default: return nil
        }
    }
}

/// The ME a switch was made on.
enum MESide { case me1, me2 }

/// Which MEs a switch (CUT, AUTO, direct cut, Preview) lands on, and whether ME 2 follows ME 1 afterwards.
struct SwitchRoute: Equatable {
    var me1 = false
    var me2 = false
    var me2FollowsAfter = false
    /// The input may not go to the ME it was switched on (Only ME 1 switched on ME 2).
    var refused = false

    static func decide(_ d: InputDestination, from side: MESide, me2Follows: Bool) -> SwitchRoute {
        switch (d, side) {
        case (.normal, .me1): return SwitchRoute(me1: true, me2: me2Follows, me2FollowsAfter: me2Follows)
        case (.normal, .me2): return SwitchRoute(me1: false, me2: true, me2FollowsAfter: false)
        case (.both, _): return SwitchRoute(me1: true, me2: true, me2FollowsAfter: true)
        case (.me1Only, .me1): return SwitchRoute(me1: true, me2: false, me2FollowsAfter: me2Follows)
        case (.me1Only, .me2): return SwitchRoute(refused: true)
        case (.me2Only, _): return SwitchRoute(me1: false, me2: true, me2FollowsAfter: false)
        }
    }

    /// CUT both / AUTO both: both MEs, unless the input is kept off one of them.
    static func both(_ d: InputDestination) -> SwitchRoute {
        switch d {
        case .me1Only: return SwitchRoute(me1: true, me2: false, me2FollowsAfter: true)
        case .me2Only: return SwitchRoute(me1: false, me2: true, me2FollowsAfter: false)
        default: return SwitchRoute(me1: true, me2: true, me2FollowsAfter: true)
        }
    }
}

extension MEPanel {
    enum CodingKeys: String, CodingKey {
        case name, programID, previewID, overlayIDs, overlayOn, overlaySettings, ftbOn, transition, follow, transitioning,
             audioBus, stinger
    }

    /// Every field optional: a project saved by an older build (without a newer field) still opens.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? name
        programID = try c.decodeIfPresent(UUID.self, forKey: .programID)
        previewID = try c.decodeIfPresent(UUID.self, forKey: .previewID)
        func fixed<T>(_ a: [T]?, _ fallback: [T]) -> [T] {
            guard let a else { return fallback }
            return Array((a + fallback).prefix(MEPanel.overlayCount))
        }
        overlayIDs = fixed(try c.decodeIfPresent([UUID?].self, forKey: .overlayIDs), overlayIDs)
        overlayOn = fixed(try c.decodeIfPresent([Bool].self, forKey: .overlayOn), overlayOn)
        overlaySettings = fixed(try c.decodeIfPresent([OverlaySettings].self, forKey: .overlaySettings), overlaySettings)
        ftbOn = try c.decodeIfPresent(Bool.self, forKey: .ftbOn) ?? false
        transition = try c.decodeIfPresent(TransitionSlot.self, forKey: .transition) ?? transition
        follow = try c.decodeIfPresent(Bool.self, forKey: .follow) ?? true
        transitioning = false
        audioBus = try c.decodeIfPresent(Int.self, forKey: .audioBus)
        stinger = try c.decodeIfPresent(StingerConfig.self, forKey: .stinger) ?? StingerConfig()
    }
}

/// One audio block of an input on ME 2's bus (AudioMixer, mixer thread; no allocation). A bus change used to
/// drop the old bus to 0 and start the new one at full level in one step: a click whenever it changed during sound.
enum ME2BusRamp {
    struct Ramp: Equatable { var bus: Int; var from: Float; var to: Float }

    /// `lastBus`/`lastGain`: where and how loud the previous block went (-1 = nowhere). `bus` -1 = no ME 2 bus now.
    static func plan(lastBus: Int, lastGain: Float, bus: Int, target: Float) -> (fadeOut: Ramp?, fadeIn: Ramp?) {
        let moved = lastBus >= 0 && lastBus != bus && lastGain != 0
        let start: Float = lastBus == bus ? lastGain : 0
        let fadeIn = bus >= 0 && (start != 0 || target != 0) ? Ramp(bus: bus, from: start, to: target) : nil
        return (moved ? Ramp(bus: lastBus, from: lastGain, to: 0) : nil, fadeIn)
    }
}
