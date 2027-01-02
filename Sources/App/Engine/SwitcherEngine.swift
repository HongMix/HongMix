import Foundation
import AppKit
import CoreVideo
import CoreImage
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import QuartzCore
import Combine
import Observation
import os
import IOKit


/// What an auxiliary output bus (Output 2–4) carries.
enum BusSource: Codable, Equatable, Hashable {
    case program, clean, preview, multiview, input(UUID)
    /// A user-made MultiView other than the first (`.multiview` = the first one, kept for old sessions)
    case multiviewID(UUID)
    /// Talent Cue screen (Displays only — drawn by TalentDisplayView, not by the render engine)
    case talent
    /// Overlay channels only on a transparent background (key & fill for NDI / DeckLink / downstream keyers)
    case overlaysAlpha, overlaysAlphaStraight
    /// Program without some overlay channels (bit i = overlay i + 1 left off): a clean feed per output,
    /// e.g. the logo on the stream but no lower third on the hall screen. Rendered once per distinct mask.
    case programWithout(UInt8)
    /// A mix/effects bank: ME 1 (= Program) or ME 2 (drawn only while something shows it).
    case me(Int)
    /// Follow Output 2–4 (an aux): whatever that output carries, so changing the output changes every
    /// monitor / display on it at once. Monitors and Displays only (an output can't follow an output).
    case output(Int)

    var isOutput: Bool { if case .output = self { return true }; return false }

    /// Overlays left off this source (only Program can leave some off).
    var hiddenOverlays: UInt8 { if case .programWithout(let m) = self { return m }; return 0 }
    var isProgram: Bool { self == .program || hiddenOverlays != 0 }
    /// Program with exactly these overlays left off (0 = all on = plain Program).
    static func program(hiding m: UInt8) -> BusSource { m == 0 ? .program : .programWithout(m) }
    /// "2, 3" for the overlays left off
    static func overlayList(_ m: UInt8) -> String {
        (0..<8).filter { m & UInt8(1 << $0) != 0 }.map { String($0 + 1) }.joined(separator: ", ")
    }

    var label: String {
        switch self {
        case .program: return L("Output (프로그램)")
        case .programWithout(let m): return Lf("Output — 오버레이 %@ 없이", BusSource.overlayList(m))
        case .clean: return L("Clean (오버레이 없음)")
        case .overlaysAlpha: return L("Overlay 알파 (Premultiplied)")
        case .overlaysAlphaStraight: return L("Overlay 알파 (Straight)")
        case .preview: return "Preview"
        case .multiview, .multiviewID: return "MultiView"
        case .input: return L("입력")
        case .talent: return "Talent Display"
        case .me(let n): return "ME \(n)"
        case .output(let n): return "Output \(n)"
        }
    }

    /// Same JSON as the synthesized Codable (old files and older builds read it unchanged).
    private enum Coding: Codable {
        case program, clean, preview, multiview, input(UUID), multiviewID(UUID), talent, overlaysAlpha, overlaysAlphaStraight,
             programWithout(UInt8), me(Int), output(Int)
    }

    /// 2.9.6: tolerant. A source this build doesn't know (written by a newer HongMix) becomes Program
    /// instead of failing the whole project.
    init(from decoder: Decoder) throws {
        guard let c = try? Coding(from: decoder) else { self = .program; return }
        switch c {
        case .program: self = .program
        case .clean: self = .clean
        case .preview: self = .preview
        case .multiview: self = .multiview
        case .input(let id): self = .input(id)
        case .multiviewID(let id): self = .multiviewID(id)
        case .talent: self = .talent
        case .overlaysAlpha: self = .overlaysAlpha
        case .overlaysAlphaStraight: self = .overlaysAlphaStraight
        case .programWithout(let m): self = .programWithout(m)
        case .me(let n): self = .me(n)
        case .output(let n): self = .output(n)
        }
    }

    func encode(to encoder: Encoder) throws {
        let c: Coding
        switch self {
        case .program: c = .program
        case .clean: c = .clean
        case .preview: c = .preview
        case .multiview: c = .multiview
        case .input(let id): c = .input(id)
        case .multiviewID(let id): c = .multiviewID(id)
        case .talent: c = .talent
        case .overlaysAlpha: c = .overlaysAlpha
        case .overlaysAlphaStraight: c = .overlaysAlphaStraight
        case .programWithout(let m): c = .programWithout(m)
        case .me(let n): c = .me(n)
        case .output(let n): c = .output(n)
        }
        try c.encode(to: encoder)
    }

    /// For `ProjectFile.busSources`, which builds before 2.9.6 decode strictly: ME 2 written as Program there
    /// (the real list goes in `busSourcesME`), so a backup Mac on an older build still opens the show.
    var forOlderBuilds: BusSource { if case .me = self { return .program }; return self }
}


struct MultiCorderSettings: Codable, Equatable {
    var folder: String = "~/Movies/HongMix/MultiCorder"
    var videoCodec: String = "hevc"     // h264 | hevc | prores (3.0.2: new projects HEVC + MP4, was H.264 + MOV)
    var container: String = "mp4"
    var videoKbps: Int = 20000
    var audioFromMaster = false         // false = the input's own (pre-fader) audio
    var splitMinutes: Int = 0           // "New file every" (0 = off)

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MultiCorderSettings.before302
        folder = c.value(.folder, d.folder)
        videoCodec = c.value(.videoCodec, d.videoCodec)
        container = c.value(.container, d.container)
        videoKbps = c.value(.videoKbps, d.videoKbps)
        audioFromMaster = c.value(.audioFromMaster, d.audioFromMaster)
        splitMinutes = c.value(.splitMinutes, d.splitMinutes)
    }

    /// What a project file that does not say meant.
    static let before302: MultiCorderSettings = { var s = MultiCorderSettings(); s.videoCodec = "h264"; s.container = "mov"; return s }()

    /// New Project keeps these settings; only the old default becomes the new one. Anything else was somebody's choice.
    var forNewProject: MultiCorderSettings {
        var s = self
        if s.videoCodec == "h264" && s.container == "mov" { s.videoCodec = "hevc"; s.container = "mp4" }
        return s
    }
}

/// How an overlay channel animates in/out (Overlay settings window).

/// State shared between the UI (main thread) and the render thread. Guarded by `SwitcherEngine.stateLock`.
private struct RenderState {
    /// Mix/effects banks; [0] = ME 1 (the main switcher), [1] = ME 2 when it is switched on.
    var mes = [MEState()]
    /// Master Overlays and Master FTB, above every ME.
    var master = MasterState()
    /// Bus (1…7 = A…G) that carries ME 2's audio follow video; nil = none.
    var me2AudioBus: Int?
    /// ME 2 monitors on screen (ME 2 window, main-window strip): ME 2 is drawn into `me2Slot` while > 0.
    var me2Monitors = 0

    func isOnAir(_ id: UUID) -> Bool { mes.contains { $0.isOnAir(id) } || master.isOnAir(id) }
    /// On air on ME 1 or a Master Overlay (what the red tally means without ME 2).
    func isOnAirME1(_ id: UUID) -> Bool { mes[0].isOnAir(id) || master.isOnAir(id) }

    /// Runs `body` on ME 2 when it exists.
    mutating func me2(_ body: (inout MEState) -> Void) { if mes.count > 1 { body(&mes[1]) } }
    var busSources: [BusSource] = [.preview, .multiview, .clean]   // Output 2, 3, 4
    /// A monitor / display source with an aux (Output 2–4) replaced by what that output carries.
    func resolved(_ s: BusSource) -> BusSource {
        if case .output(let n) = s, (2...4).contains(n), !busSources[n - 2].isOutput { return busSources[n - 2] }
        return s
    }
    var fullscreenSource: BusSource? = nil                         // nil = fullscreen off
    /// Per-monitor display outputs (DisplayMap), slot index → source; nil = slot unused.
    var displaySources = [BusSource?](repeating: nil, count: SwitcherEngine.displaySlotCount)
    /// Rotation / mirror per display slot and for the fullscreen output (monitors, output windows).
    var displayOrientations = [OutputOrientation](repeating: OutputOrientation(), count: SwitcherEngine.displaySlotCount)
    var fullscreenOrientation = OutputOrientation()
    var isoMasterAudio = false
    var multiViews: [MultiViewConfig] = [.standard()]
    /// Since the project was opened: inputs that were or contained a Delay, outputs that showed one (DelayRules).
    var delayInputs: Set<UUID> = [], delayOutputs: Set<UUID> = []
    var delayOnMixes = DelayOption.mixesDefault
}

/// The switcher: owns inputs, outputs, the render clock, GPU mixer and audio mixer.
final class EngineStats: ObservableObject {
    @Published var tick: Int = 0
    let history = HealthHistory()
}

/// Transition state shown by the transition panel (AUTO lamp, T-bar). Main thread.
final class TransitionUI: ObservableObject {
    static let shared = TransitionUI()
    @Published var transitioning = false
    @Published var tbar: Double = 0
}

/// One input tile's tally: 0 none, 1 program, 2 preview, 10 + n overlay channel n (2.9.6).
@Observable final class TileTally { var code = 0 }

@Observable
final class SwitcherEngine {
    static let overlayCount = 8
    /// Frames made by the render loop (render thread writes, the heartbeat thread reads; a plain aligned Int64).
    nonisolated(unsafe) static var renderFrames: Int64 = 0
    nonisolated(unsafe) static var testFreezeRender = false
    /// The canvas format and the engine, for inputs that make their own picture at the canvas size and rate
    /// (Test Signal). Written on the main thread when the format changes; read under the lock.
    private static let liveLock = NSLock()
    nonisolated(unsafe) private static var _liveFormat = VideoFormat.defaultFormat
    static var liveFormat: VideoFormat {
        get { liveLock.lock(); defer { liveLock.unlock() }; return _liveFormat }
        set { liveLock.lock(); _liveFormat = newValue; liveLock.unlock() }
    }
    nonisolated(unsafe) private static var _liveInterlaced = false
    /// Interlaced DeckLink/NDI output for outputs starting now (2.8.9).
    static var liveInterlaced: Bool {
        get { liveLock.lock(); defer { liveLock.unlock() }; return _liveInterlaced }
        set { liveLock.lock(); _liveInterlaced = newValue; liveLock.unlock() }
    }
    nonisolated(unsafe) static weak var main: SwitcherEngine?

    // Published UI state (main thread only)
    /// Reading `inputs` / `outputs` also tracks their children's changes (batched, see `watch`), so views
    /// that show input or output state through the engine update when one of them changes.
    private(set) var inputs: [InputSource] {
        get { _ = inputChildRevision; return inputList }
        set { inputList = newValue }
    }
    private(set) var outputs: [OutputChannel] {
        get { _ = outputChildRevision; return outputList }
        set { outputList = newValue }
    }
    private var inputList: [InputSource] = [] { didSet { inputsSubject.send(inputList); refreshVisibleBuses() } }
    private var outputList: [OutputChannel] = [] { didSet { refreshVisibleBuses() } }
    /// Remote Studio (Hongmix2Hongmix) outputs: rendered like outputs, but not part of the broadcast (Stream button,
    /// ON AIR, Outputs list, API, Companion, project file). Kept across projects; settings in RemoteLinkStore.
    private(set) var remoteOutputs: [OutputChannel] = []
    private var inputChildRevision = 0
    private var outputChildRevision = 0
    /// 2.9.6: narrower revisions so input tiles and the grid don't redraw whenever ANY input changes.
    /// keyLinkRevision moves only when some input's fill/key link changes; inputListRevision only when
    /// what the grid filters and sorts on (hidden, folded, category, name) changes. Checked in the
    /// same 100 ms batch as inputChildRevision.
    private var keyLinkRevision = 0
    private var inputListRevision = 0
    @ObservationIgnored private var keyLinkSignature = 0
    @ObservationIgnored private var inputListSignature = 0
    /// Inputs for views that show key links (KEY→n): follows key-setting changes only.
    var inputsKeyLinked: [InputSource] { _ = keyLinkRevision; return inputList }
    /// Inputs for the input grid: follows add/remove/reorder and hidden/folded/category/name only.
    var inputsForGrid: [InputSource] { _ = inputListRevision; return inputList }
    private func refreshNarrowRevisions() {
        var k = Hasher(), l = Hasher()
        for i in inputList {
            if i.alphaKey.mode == "key" { k.combine(i.id); k.combine(i.alphaKey.keyInputID) }
            l.combine(i.id); l.combine(i.hiddenInInputs); l.combine(i.folded); l.combine(i.category); l.combine(i.name)
        }
        let ks = k.finalize(), ls = l.finalize()
        if ks != keyLinkSignature { keyLinkSignature = ks; keyLinkRevision &+= 1 }
        if ls != inputListSignature { inputListSignature = ls; inputListRevision &+= 1 }
    }
    private(set) var programID: UUID? { didSet { if programID != oldValue { programBefore = oldValue; failover.programChanged(to: programID); programIDSubject.send(programID); videoCueOnAir(oldValue); decksFollow([oldValue, me2?.programID]); refreshTileTallies() } } }
    /// Video Cue: start the next cue when its input goes on air / ready the next one when it leaves (per cue).
    private func videoCueOnAir(_ old: UUID?) {
        // per player: a cut from one player's input to another's is one leaving and the other going on air
        let was = (old.flatMap { input(withID: $0) } as? VideoCueInput)?.player
        let now = (programID.flatMap { input(withID: $0) } as? VideoCueInput)?.player
        if let was, let old, was !== now, isBelow(old) {       // still in the picture, below a title that comes in
            whenOut(old, { [weak self] in
                guard let self, self.cuePlayerInPicture !== was else { return }
                was.programChanged(onAir: false)
                DispatchQueue.main.async { was.readyItem() }
            })
            now?.programChanged(onAir: true)
            return
        }
        if was !== now { was?.programChanged(onAir: false); now?.programChanged(onAir: true) }
        // once the switch has settled: the next item waits on its first frame
        if let was, was !== now { DispatchQueue.main.async { was.readyItem() } }
    }
    /// The player on Program, or the one mixing in.
    private var cuePlayerInPicture: VideoCueEngine? {
        if let p = previewID, mixingIn(p), let v = input(withID: p) as? VideoCueInput { return v.player }
        return (programID.flatMap { input(withID: $0) } as? VideoCueInput)?.player
    }
    /// Linked HyperDecks: one whose input is still below a title stops when it is out of the picture.
    private func decksFollow(_ old: [UUID?]) {
        let new = [programID, me2?.programID], stay = Set(old.compactMap { $0 }.filter { isBelow($0) && !new.contains($0) })
        HyperDeckEngine.shared.programChanged(from: old, to: new + stay.map { $0 })
        for id in stay {
            whenOut(id, { [weak self] in
                guard let self else { return }
                let now = [self.programID, self.me2?.programID]
                HyperDeckEngine.shared.programChanged(from: now + [id], to: now)
            })
        }
    }
    /// What was on Program before (a MultiLayout going on air animates out of it).
    @ObservationIgnored private var programBefore: UUID?
    private(set) var previewID: UUID? { didSet { if previewID != oldValue { previewIDSubject.send(previewID); refreshTileTallies(); videoCueOnPreview() } } }
    private func videoCueOnPreview() {
        guard let id = previewID, let p = (input(withID: id) as? VideoCueInput)?.player else { return }
        if isBelow(id) {
            whenOut(id, { [weak self] in if let self, self.cuePlayerInPicture !== p { p.readyItem() } })
            return
        }
        DispatchQueue.main.async { p.readyItem() }
    }
    /// Combine streams for non-view observers (MIDI tally, PTZ). Like @Published, they send the
    /// current value on subscribe.
    @ObservationIgnored let programIDSubject = CurrentValueSubject<UUID?, Never>(nil)
    @ObservationIgnored let previewIDSubject = CurrentValueSubject<UUID?, Never>(nil)
    @ObservationIgnored let inputsSubject = CurrentValueSubject<[InputSource], Never>([])
    private(set) var overlayIDs: [UUID?] = Array(repeating: nil, count: overlayCount) { didSet { refreshTileTallies() } }
    private(set) var overlayOn: [Bool] = Array(repeating: false, count: overlayCount) { didSet { refreshTileTallies() } }
    /// 2.9.6: each input tile's tally colour as its own observable, so a cut redraws the two tiles that
    /// change instead of every tile (tiles used to read programID / previewID directly).
    @ObservationIgnored private var tileTallies: [UUID: TileTally] = [:]
    func tileTally(for id: UUID) -> TileTally {
        if let t = tileTallies[id] { return t }
        let t = TileTally(); t.code = tallyCode(id); tileTallies[id] = t; return t
    }
    /// Reads the backing storage so a tile's body never tracks programID / previewID / overlays.
    private func tallyCode(_ id: UUID) -> Int {
        if _programID == id || below[0] == id { return 1 }
        if _previewID == id { return TransitionUI.shared.transitioning && _stingerActive == nil ? 1 : 2 }
        for ch in 0..<SwitcherEngine.overlayCount where _overlayOn[ch] && _overlayIDs[ch] == id { return 10 + ch + 1 }
        return 0
    }
    private func refreshTileTallies() {
        for (id, t) in tileTallies { let c = tallyCode(id); if t.code != c { t.code = c } }
    }
    private(set) var ftbOn = false
    /// ME 2 as the operator sees it; nil = no second ME (the switcher works as before).
    private(set) var me2: MEPanel? {
        didSet {      // a linked HyperDeck plays when its input is on Program of any ME
            if me2?.programID != oldValue?.programID {
                decksFollow([programID, oldValue?.programID])
            }
        }
    }
    /// Master Overlays and Master FTB (above ME 1 and ME 2).
    private(set) var master = MasterPanel()
    /// Inputs ME 2 has on air (for Auto Play / Auto Restart across MEs).
    @ObservationIgnored private var me2Air: Set<UUID> = []
    /// AUTO/T-bar state lives in `TransitionUI` (observed by the transition panel only): a transition start
    /// or a T-bar drag used to rebuild every view that observes the engine (~0.3 s, monitors froze).
    private(set) var transitioning: Bool {
        get { TransitionUI.shared.transitioning }
        set {
            guard TransitionUI.shared.transitioning != newValue else { return }
            TransitionUI.shared.transitioning = newValue
            refreshTileTallies()        // the incoming camera is on air from here on: its tally says so
            switchEvents.send()
        }
    }
    var transitionSlots: [TransitionSlot] = [
        TransitionSlot(type: .fade, durationMs: 500),
        TransitionSlot(type: .merge, durationMs: 1000),
        TransitionSlot(type: .wipe, durationMs: 1000),
        TransitionSlot(type: .fly, durationMs: 1000),
    ]
    var defaultTransition: TransitionSlot { transitionSlots[0] }
    /// Transition the AUTO button and the T-bar use (0–3), picked on the transition tabs. Persisted.
    var autoSlot: Int = min(3, max(0, UserDefaults.standard.integer(forKey: "autoTransitionSlot"))) {
        didSet { UserDefaults.standard.set(autoSlot, forKey: "autoTransitionSlot") }
    }
    /// 2.9.4: Stinger 1–4 (up to 2.9.3 only Stinger 1)
    static let stingerCount = 4
    var stingers: [StingerConfig] = Array(repeating: StingerConfig(), count: SwitcherEngine.stingerCount)
    private(set) var stingerActive: Int? = nil
    var busSources: [BusSource] = [.preview, .multiview, .clean] {
        didSet { withState { $0.busSources = busSources } }
    }
    /// Option, saved with the project: a Delay in Program, ME 2 or Preview → outputs on Master send only its sound (DelayOption).
    var delayOnMixes = DelayOption.mixesDefault { didSet { withState { $0.delayOnMixes = delayOnMixes } } }
    /// Main window: module columns between the inputs and the mixer, and the mixer width (ModuleLayout.swift).
    /// Name given in the New Project window (or the file it was opened from); "" = none.
    var projectName = ""
    var bottomLayout = BottomLayout.standard {
        // ContentView / BottomBar only need "is the mixer in the row": reading bottomLayout itself re-rendered the
        // whole main window on every layout write (divider drag end, Move, PTZ picker, scoreboard steps)
        didSet { let v = bottomLayout.mixer != nil; if layoutMixerVisible != v { layoutMixerVisible = v } }
    }
    private(set) var layoutMixerVisible = BottomLayout.standard.mixer != nil
    /// User-made MultiViews (layout + what each cell shows). Never empty: the first one is `.multiview`.
    /// 3.0.8 Mac link: drawn for a sub Mac, not in the project and in no list.
    var macMultiView: MultiViewConfig? {
        didSet { let mv = multiViews + (macMultiView.map { [$0] } ?? []); withState { $0.multiViews = mv } }
    }
    var multiViews: [MultiViewConfig] = [.standard()] {
        didSet {
            if multiViews.isEmpty { multiViews = [.standard()] }   // didSet does not run again for this
            let mv = multiViews + (macMultiView.map { [$0] } ?? [])
            withState { $0.multiViews = mv }
            TalentFrames.shared.setActive(mv.contains { $0.resolvedSlots.contains(.talent) })
        }
    }
    /// Auto ducking (presenter mic lowers music/VT automatically)
    var ducking = DuckSettings() { didSet { audioMixer.setDucking(ducking) } }
    var busSettings: [BusSettings] = [BusSettings](repeating: BusSettings(), count: AudioMixer.busCount) {
        didSet { for (i, b) in busSettings.enumerated() { audioMixer.setBus(i, b) }; refreshVisibleBuses() }
    }
    var headphonesVolume: Float = 1 { didSet { audioMixer.setHeadphones(volume: headphonesVolume) } }
    var audioOutputRoutes: [AudioOutputRoute] = {
        if let d = UserDefaults.standard.data(forKey: "audioOutputRoutes"),
           var r = try? JSONDecoder().decode([AudioOutputRoute].self, from: d) {
            if r.count == 8 { r.append(AudioOutputRoute()) }
            if r.count == 9 { return r }
        }
        var r = [AudioOutputRoute](repeating: AudioOutputRoute(), count: 9)
        r[8].deviceUID = UserDefaults.standard.string(forKey: "monitorDeviceUID") ?? ""
        return r
    }() {
        didSet {
            if let d = try? JSONEncoder().encode(audioOutputRoutes) { UserDefaults.standard.set(d, forKey: "audioOutputRoutes") }
            audioMixer.setOutputRoutes(audioOutputRoutes)
            audioMixer.setMonitoringDevice(uid: audioOutputRoutes[8].deviceUID,
                                           firstChannel: audioOutputRoutes[8].firstChannel)
        }
    }
    var multiCorderSettings = MultiCorderSettings()
    @ObservationIgnored var multiCorderCodecOnce: String?       // 3.0.2: "Use HEVC" in the warning; the setting stays
    var overlaySettings = [OverlaySettings](repeating: OverlaySettings(), count: overlayCount) {
        didSet {
            withState { $0.mes[0].overlaySettings = overlaySettings }
            // ME 2 channels that still show ME 1's input follow its effect / PIP position too
            if let p = me2 {
                for c in 0..<MEPanel.overlayCount where p.overlayIDs[c] != nil && p.overlayIDs[c] == overlayIDs[c]
                    && p.overlaySettings[c] != overlaySettings[c] {
                    setME2OverlaySettings(c + 1, overlaySettings[c])
                }
            }
        }
    }
    private(set) var multiCorderOn = false
    /// MultiViews render on every n-th frame (1 = full rate); raised automatically when rendering gets tight.
    private(set) var multiViewDivider = 1
    /// Latest MultiCorder failure ("input: reason"), shown on the button. Before, ISO recordings that
    /// failed to open or hit a write error (disk full) still showed "recording".
    private(set) var multiCorderError: String?
    @ObservationIgnored private var multiCorderGen = 0
    @ObservationIgnored private var multiCorderLate = LateStart()
    /// Embedded audio mixer shown in the main window. Lives in `MixerDock` so popping the mixer out (or back)
    /// re-lays out only the main window instead of refreshing every view that observes the engine.
    var mixerVisible: Bool {
        get { ModulesLayout.on ? bottomLayout.mixer != nil : MixerDock.shared.visible }
        set {
            guard ModulesLayout.on else { MixerDock.shared.visible = newValue; return }
            if newValue != mixerVisible { bottomLayout.toggle(.audioMixer) }      // the mixer is a module column
        }
    }
    var tbar: Double {
        get { TransitionUI.shared.tbar }
        set { if TransitionUI.shared.tbar != newValue { TransitionUI.shared.tbar = newValue } }
    }
    private(set) var format: VideoFormat
    /// 2.8.9 Settings › Video › Scan: interlaced DeckLink/NDI output (the canvas runs at the field rate).
    /// Only meaningful where `CanvasFormat.interlaceAllowed`; see `scanInterlaced`.
    private(set) var interlaced = false
    var scanInterlaced: Bool {
        interlaced && CanvasFormat.interlaceAllowed(width: format.width, height: format.height, num: format.fpsNum, den: format.fpsDen)
    }
    /// "1080p59.94", "1080i50": the format as shown everywhere.
    var formatLabel: String {
        CanvasFormat.name(width: format.width, height: format.height, num: format.fpsNum, den: format.fpsDen, interlaced: scanInterlaced)
    }
    /// API/Companion/web-remote `format` value, unchanged since before 2.8.9 ("1080p 50").
    var apiFormatName: String {
        CanvasFormat.legacyName(width: format.width, height: format.height, num: format.fpsNum, den: format.fpsDen)
    }
    /// Same rule as setFormat: outputs that are running keep the scan they started with.
    func setInterlaced(_ on: Bool) -> Bool {
        if on == interlaced { return true }
        if (outputs + remoteOutputs).contains(where: { $0.running && !$0.macLink }) || multiCorderOn { return false }
        let mac = pauseMacOutputs()
        defer { mac.forEach { startOutput($0) } }
        interlaced = on
        SwitcherEngine.liveInterlaced = scanInterlaced
        return true
    }
    /// Per-second statistics live in their own observable so updating them doesn't redraw the window.
    let stats = EngineStats()
    let scheduler = Scheduler()
    let rundown = Rundown()
    let captions = CaptionEngine()
    /// 3.0.2 (#143): finished caption lines → CEA-608 in the outputs that have closed captions on
    let closedCaptions = ClosedCaptionFeed()
    let midi = MIDIControl()   // MIDI controllers (MIDIControl.swift)
    @ObservationIgnored private var appActivity: NSObjectProtocol?
    @ObservationIgnored private var pendingSwitchToken = UUID()
    let srtMonitor = SRTMonitor()
    let recordingSafety = RecordingSafety()   // [Recording safety hook] disk time left / warnings (Outputs.swift)
    let blackbox = Blackbox()
    /// Recording: "≈ 3.2 h left" on the disk of the record folder (updated every second).
    private(set) var recordRemaining: String = ""
    @ObservationIgnored private var lastDropForBlackbox = 0
    /// vMix Data Sources (Google Sheets / CSV → title fields)
    let dataSources = DataSourceManager()
    @ObservationIgnored private(set) var renderMs: Double = 0
    @ObservationIgnored private(set) var droppedTicks: Int = 0
    /// When the program last dropped a frame or a tick used more than 70 % of its frame time (render thread
    /// writes, any thread reads). Optional GPU work — replay AI slow motion — backs off while this is recent.
    private let stressLock = NSLock()
    @ObservationIgnored private var lastStress: CFTimeInterval = 0
    func programStressed(within seconds: Double) -> Bool {
        stressLock.lock(); defer { stressLock.unlock() }
        return lastStress > 0 && CACurrentMediaTime() - lastStress < seconds
    }
    private func noteStress() { stressLock.lock(); lastStress = CACurrentMediaTime(); stressLock.unlock() }
    /// When renderer drops happened (last 10 min) — the pre-show check judges the recent ones, not the
    /// launch hiccup counted since start.
    @ObservationIgnored private var dropTimes: [(t: Date, n: Int)] = []
    private let launchedAt = Date()
    func recentDrops(within seconds: TimeInterval) -> Int {
        let from = max(Date().addingTimeInterval(-seconds), launchedAt.addingTimeInterval(60))
        return dropTimes.filter { $0.t >= from }.reduce(0) { $0 + $1.n }
    }
    /// Slowest frame in the last stats window (ms).
    @ObservationIgnored private(set) var renderMsPeak: Double = 0
    /// Longest main-thread (UI) stall in the last second — monitors and buttons stutter when this is high.
    @ObservationIgnored private(set) var uiStallMs: Double = 0
    @ObservationIgnored private var uiLastTick: CFTimeInterval = 0
    @ObservationIgnored private var uiMaxGap: Double = 0
    var monitorOn = false { didSet {
        let hp = audioOutputRoutes[8]
        audioMixer.setMonitoringDevice(uid: hp.deviceUID, firstChannel: hp.firstChannel)
        audioMixer.setMonitoring(monitorOn)
        if monitorOn && !audioMixer.monitoring { monitorOn = false }
    } }
    var apiStatus: String = ""
    var lastMessage: String = ""

    var masterVolume: Float {
        get { busSettings[0].volume }
        set { busSettings[0].volume = max(0, min(1, newValue)) }
    }
    var masterMuted: Bool {
        get { busSettings[0].muted }
        set { busSettings[0].muted = newValue }
    }

    let audioMixer = AudioMixer()
    let programSlot = VideoSlot()
    /// ME 2's Program for its monitors; filled only while an ME 2 monitor is visible.
    let me2Slot = VideoSlot()
    /// Preview composed like the program (input Position/crop applied) — what the Preview monitor shows.
    let previewSlot = VideoSlot()
    /// Render thread: true when `previewSlot` holds the composed preview (read by the monitor's display thread).
    var previewComposed: Bool {
        get { previewComposedLock.lock(); defer { previewComposedLock.unlock() }; return _previewComposed }
        set { previewComposedLock.lock(); _previewComposed = newValue; previewComposedLock.unlock() }
    }
    @ObservationIgnored private var _previewComposed = false
    private let previewComposedLock = NSLock()
    /// Drag-to-position mode on the monitors.
    var positionEdit = false
    /// Trigger recursion guard (main thread).
    @ObservationIgnored var triggerDepth = 0

    /// vMix-style: an aux bus (1…7 = A…G) is shown when it was enabled, or something routes to / records it.
    func busInUse(_ b: Int) -> Bool {
        guard b > 0, b < AudioMixer.busCount else { return b == 0 }
        if busSettings[b].enabled { return true }
        let letter = AudioBus.all[b]
        if inputs.contains(where: { $0.onBus(letter) }) { return true }
        if outputs.contains(where: { $0.config.audioBus.uppercased() == letter || $0.config.extraAudioBuses.uppercased().contains(letter) }) { return true }
        return false
    }
    /// Buses A–G shown in the mixer. Stored and only replaced when the list changes, so a volume or
    /// mute change on a bus doesn't re-run every channel strip and the main window (they read this).
    private(set) var visibleBuses: [Int] = []
    private func refreshVisibleBuses() {
        let v = (1..<AudioMixer.busCount).filter { busInUse($0) }
        if v != visibleBuses { visibleBuses = v }
    }

    /// Layers visible in the Output monitor, bottom → top, for the position editor.
    func outputEditLayers() -> [EditableLayer] {
        var out: [EditableLayer] = []
        if let p = input(withID: programID) { out.append(EditableLayer(input: p, label: p.name)) }
        for k in 0..<overlayIDs.count where overlayOn[k] {
            guard let id = overlayIDs[k], let i = input(withID: id) else { continue }
            let os = overlaySettings[k]
            out.append(EditableLayer(input: i, extraZoom: os.pip ? os.pipZoom : 1, extraPanX: os.pip ? os.pipX : 0,
                                     extraPanY: os.pip ? os.pipY : 0, label: "Overlay \(k + 1): \(i.name)"))
        }
        return out
    }
    /// Latest frame of Output 1…4 (index 0…3).
    let busSlots = [VideoSlot(), VideoSlot(), VideoSlot(), VideoSlot()]
    /// Latest frame of the Fullscreen output.
    let fullscreenSlot = VideoSlot()
    /// Latest frames of the per-monitor display outputs (DisplayMap).
    static let displaySlotCount = 8
    let displaySlots = (0..<SwitcherEngine.displaySlotCount).map { _ in VideoSlot() }

    /// Fired on the main thread whenever program/preview/overlay/output state changes (TCP subscriptions).
    let switchEvents = PassthroughSubject<Void, Never>()

    /// Off: a change to an input that is on air (position, crop, colour …) shows in Preview first and goes
    /// live with the next take or "Apply changes" (Wirecast-style). On (default): changes are live at once.
    var changesDirectLive: Bool = UserDefaults.standard.object(forKey: "changesDirectLive") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(changesDirectLive, forKey: "changesDirectLive")
            if changesDirectLive { applyHeldChanges() }
        }
    }
    /// Inputs whose changes wait for a take (for the "Apply changes" key).
    var heldChangeCount: Int { _ = heldTick; return inputs.filter { $0.hasHeld }.count }
    /// Bumped when an input's waiting changes start or stop (inputs are ObservableObjects, the engine is @Observable).
    private var heldTick = 0
    func applyHeldChanges() { for i in inputs { i.applyHeld() } }
    /// On air on any ME as Program itself or as an overlay, also one still on its way out (not as a layer inside them).
    func isAirRoot(_ id: UUID) -> Bool { airRoots.contains(id) || leavingOverlays().contains(id) }
    @ObservationIgnored private var heldSub: AnyCancellable?

    private let stateLock = OSAllocatedUnfairLock()   // 2.9.4 A17: owner boost (no priority inversion), not re-entrant
    @ObservationIgnored private var rs = RenderState()
    @ObservationIgnored private var renderInputs: [InputSource] = []      // stateLock
    @ObservationIgnored private var renderOutputs: [OutputChannel] = []   // stateLock
    @ObservationIgnored private var isoOutputs: [UUID: OpaquePointer] = [:] // stateLock (MultiCorder)
    @ObservationIgnored private var isoBoxes: [UUID: Unmanaged<IsoStatusBox>] = [:] // stateLock — status callback contexts
    /// #151 (PR #156, otiumvisuals): the render thread pushes into ISO handles under this lock (step 6) and only into
    /// handles still in isoOutputs; every close takes it once after removing its handles, so none is freed during a push.
    private let isoPushLock = OSAllocatedUnfairLock()
    @ObservationIgnored private var mixer: MetalMixer?
    @ObservationIgnored private var renderThread: Thread?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var renderFormat: VideoFormat
    @ObservationIgnored private var audioAccumulator: Int = 0
    /// Mix-minus requests for this tick (render thread), reused so a running Remote Studio link allocates nothing per tick.
    @ObservationIgnored private var minusScratch: [UUID: UUID] = [:]
    @ObservationIgnored private var statsTimer: Timer?
    @ObservationIgnored private var languageObserver: NSObjectProtocol?
    @ObservationIgnored private var mediaTimer: Timer?
    private let childChangeSubject = PassthroughSubject<UUID, Never>()
    @ObservationIgnored private var childChangeBatch: AnyCancellable?
    @ObservationIgnored private var renderMsAccum: Double = 0
    @ObservationIgnored private var renderMsCount = 0
    @ObservationIgnored private var renderMsMax: Double = 0
    @ObservationIgnored private var droppedCount = 0
    /// 2.9.2: the pre-2.9.2 count (every late tick, catch-up ticks included) — kept only for comparing in
    /// the API stats (`droppedRaw`); the UI and history use `droppedCount`
    @ObservationIgnored private var droppedRawCount = 0
    @ObservationIgnored private(set) var droppedRawTicks = 0
    // MultiView frame skipping under load (render thread only)
    @ObservationIgnored private var mvThrottle = MultiViewThrottle()
    @ObservationIgnored private var mvLastFrames: [BusSource: CVPixelBuffer] = [:]
    /// 2.8.7, render thread: a scope cell's label, kept until the input's name changes (no string work per frame)
    @ObservationIgnored private var scopeLabels: [MultiViewSpecial: (k: Int?, name: String, label: String)] = [:]
    @ObservationIgnored private var mvUsed: Set<BusSource> = []
    @ObservationIgnored private var mvTicks = 0
    @ObservationIgnored private var mvDroppedSeen = 0
    /// Mac sleep (lid closed …): frames missed while asleep and shortly after waking are not drops (stateLock).
    @ObservationIgnored private var systemAsleep = false
    @ObservationIgnored private var ignoreDropsUntil: Double = 0       // CACurrentMediaTime
    @ObservationIgnored private var sleepStarted: Date?
    @ObservationIgnored private var sleepByLid = false
    @ObservationIgnored private var sleepObservers: [NSObjectProtocol] = []
    func resetDrops() {
        stateLock.lock(); droppedCount = 0; droppedRawCount = 0; stateLock.unlock()
        droppedRawTicks = 0
        droppedTicks = 0
        dropTimes.removeAll()
        lastDropForBlackbox = 0
        lastDroppedForHistory = 0
    }
    @ObservationIgnored private var volumeFades: [UUID: (from: Float, to: Float, start: CFTimeInterval, duration: Double)] = [:]
    let api = HTTPAPIServer()
    let tcpAPI = TCPAPIServer()
    @ObservationIgnored private var childSubscriptions: [UUID: AnyCancellable] = [:]

    init(format: VideoFormat = .defaultFormat) {
        self.format = format
        self.renderFormat = format
        api.engine = self
        SwitcherEngine.liveFormat = format
        SwitcherEngine.main = self
        WebStreamHub.shared.engine = self
        tcpAPI.engine = self
        InputSource.eventSink = { [weak self] input, e in self?.fireTriggers(input, e) }
        MultiLayoutInput.cancelExit = { [weak self] in self?.cancelLayoutExit() }
        GuestCallEngine.shared.inputs = { [weak self] in self?.inputs ?? [] }
        GuestCallEngine.shared.engine = self
        IntercomEngine.shared.engine = self
        VideoCueEngine.inputs = { [weak self] in self?.inputs.compactMap { $0 as? VideoCueInput } ?? [] }
        VideoCueEngine.offAir = { [weak self] p in
            guard let self else { return false }
            return !p.outputs.contains { self.goesOut($0.id) } && !self.transitioning && self.stingerActive == nil && (self.tbar <= 0 || self.tbar >= 1)
        }
        VideoCueInbox.outputsLive = { [weak self] in self?.outputs.contains { $0.running } ?? false }
        VideoCueEngine.cueStarted = { [weak self] p, cue in self?.videoCueStarted(cue, player: p) }
        VideoCueEngine.cueEnded = { [weak self] p, cue, next in self?.videoCueEnded(cue, next: next, player: p) }
    }

    private func watch(_ id: UUID, _ publisher: ObservableObjectPublisher, output: Bool = false) {
        // Child views observe their own input/output directly. Only invalidate the parent switcher
        // for dependent controls, and batch all children together so N active sources cannot cause
        // N × 10 full-window updates per second.
        if childChangeBatch == nil {
            childChangeBatch = childChangeSubject
                .collect(.byTime(DispatchQueue.main, .milliseconds(100)))
                .sink { [weak self] ids in
                    guard let self else { return }
                    var inChanged = false, outChanged = false
                    for childID in Set(ids) {
                        self.childChanges[childID, default: 0] += 1
                        if self.outputWatchIDs.contains(childID) { outChanged = true } else { inChanged = true }
                    }
                    if inChanged { self.inputChildRevision &+= 1; self.refreshNarrowRevisions() }
                    if outChanged { self.outputChildRevision &+= 1 }
                    self.refreshVisibleBuses()
                    self.engineChangeCount += 1
                }
        }
        if output { outputWatchIDs.insert(id) } else { outputWatchIDs.remove(id) }
        childSubscriptions[id] = publisher.sink { [weak self] _ in
            self?.childChangeSubject.send(id)
        }
    }
    /// Diagnostics: how often each child forced a window update (per second, reset in publishStats).
    @ObservationIgnored var childChanges: [UUID: Int] = [:]
    @ObservationIgnored private var outputWatchIDs = Set<UUID>()
    @ObservationIgnored private(set) var uiUpdateReport = ""
    @ObservationIgnored private var engineChangeCount = 0
    @ObservationIgnored private var audioOutputSub: AnyCancellable?

    private func unwatch(_ id: UUID) {
        childSubscriptions[id] = nil
        outputWatchIDs.remove(id)
    }

    // MARK: Lifecycle

    func startEngine() {
        guard !running else { return }
        InputSource.heldChanged = { [weak self] in self?.heldTick &+= 1 }
        MainActor.assumeIsolated { PrompterTalentLink.register(self) }     // Mac link: Teleprompter, Talent Cue
        // Talent Display video strip: the live Video Cue first, else a media file playing on Program
        TalentCue.nowPlaying = { [weak self] in
            for vc in VideoCueEngine.players { if let c = vc.liveCue, let r = vc.remaining { return (c.displayName, r) } }
            guard let self, let i = self.input(withID: self.programID), i.kind == .media, i.playing, i.duration > 0 else { return nil }
            let end = i.markOut > 0 ? min(i.markOut, i.duration) : i.duration
            guard i.rate > 0.01 else { return nil }          // paused, stopped or playing backwards: no time left to show
            return (i.name, max(0, end - i.position) / i.rate)
        }
        InputSource.layersEnter = { [weak self] i, ids in self?.layersEnter(i, ids) }
        InputSource.holdOnAir = { [weak self] i in
            guard let self else { return false }
            if InputSource.forceHold.contains(i.id) { return self.isAirRoot(i.id) }   // 2.9.4 colour match
            guard !self.changesDirectLive else { return false }
            // only Program and overlay roots: layer compositing reads the input's own look, so a layer child's
            // change would go on air at once anyway (and its "Waiting" badge would be wrong)
            return self.isAirRoot(i.id)
        }
        // an input no longer on air shows its new look the next time it goes live anyway
        heldSub = switchEvents.receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            for i in self.inputs where i.hasHeld && !self.isAirRoot(i.id) { i.applyHeld() }
        }
        // Do not let the first watchdog sample after an engine restart compare against
        // the previous run's last tick; that interval is downtime, not a UI stall.
        uiLastTick = CACurrentMediaTime()
        uiMaxGap = 0
        uiStallMs = 0
        ReplayEngine.shared.engine = self
        MainActor.assumeIsolated { ReplayMacHooks.join() }
        MainActor.assumeIsolated { Telestrator.shared.engine = self }
        MainActor.assumeIsolated { VideoCueHost.start(self) }    // before the link connects: a first state nobody takes is lost
        MainActor.assumeIsolated { MacMedia.start(self) }        // 3.0.8 Mac link: pictures and clips
        AudioPlayerEngine.ensureInput = { [weak self] in
            guard let self, !self.inputs.contains(where: { $0.kind == .audioPlayer }) else { return }
            var c = InputConfig(kind: .audioPlayer, name: "Audio Player")
            c.audioFollowsVideo = false        // music: always to its buses, not only while "on air"
            c.volume = 0                       // 2.9.6: starts at −∞ (silent) until the operator raises the fader
            self.addInput(c)
        }
        audioMixer.setOutputRoutes(audioOutputRoutes)
        let hp = audioOutputRoutes[8]
        audioMixer.setMonitoringDevice(uid: hp.deviceUID, firstChannel: hp.firstChannel)
        // No App Nap / timer coalescing while HongMix runs — even minimised or behind other windows.
        // (macOS otherwise slows background apps, which shows up as dropped frames.) The display never sleeps
        // either: an idle screen-off would also blank HDMI outputs (LED walls, stage monitors).
        appActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled, .idleDisplaySleepDisabled],
            reason: "HongMix live production")
        startRenderThread()
        watchSystemSleep()
        dataSources.start(engine: self)
        TitleDeskEngine.shared.attach(self)
        ScoreboardClocks.shared.engine = self
        captions.engine = self
        DispatchQueue.global(qos: .utility).async { TitleInk.warm(); _ = Slates.black; _ = Slates.noSignal }     // before anything is on air
        closedCaptions.engine = self
        midi.start(engine: self)   // MIDI: CoreMIDI client, mappings, LED tally
        ShortcutManager.shared.install(engine: self)
        PTZManager.shared.attach(engine: self)   // PTZ: "Move to preset when put in Preview" hook (PTZ.swift)
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.publishStats()
        }
        let uiProbeInterval = 0.02
        let watch = Timer(timeInterval: uiProbeInterval, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let now = CACurrentMediaTime()
            if self.uiLastTick > 0 {
                self.uiMaxGap = max(self.uiMaxGap, (now - self.uiLastTick) * 1000 - uiProbeInterval * 1000)
            }
            self.uiLastTick = now
        }
        RunLoop.main.add(watch, forMode: .common)
        mediaTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.mediaTick()
        }
        // keep failover, scheduler and stats running while a menu is open or a window is being resized
        for t in [statsTimer, mediaTimer].compactMap({ $0 }) { RunLoop.main.add(t, forMode: .common) }
        applyRemoteControl()
        if let old = languageObserver { NotificationCenter.default.removeObserver(old) }
        languageObserver = NotificationCenter.default.addObserver(forName: .hongMixLanguageChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.composeRemoteStatus()   // text only: never starts or stops a server
                self?.localizeDefaultInputNames()
            }
        }
    }

    /// Inputs still carrying a HongMix default name ("기본 하단 자막") switch to the new language's name;
    /// names the operator typed are never touched.
    func localizeDefaultInputNames() {
        for i in inputs {
            if let n = AppLanguage.localizedDefaultName(i.name, kind: i.kind, template: (i as? TitleInput)?.document.template) { i.name = n }
        }
    }

    /// Settings › Network › Remote control: opens or closes HTTP 8088 / TCP 8099 (off = no open port).
    func applyRemoteControl() {
        APIAccess.keepEarlierTCP()
        guard APIAccess.enabled else {
            api.stop(); tcpAPI.stop()
            apiStatus = L("원격 제어 꺼짐")
            return
        }
        // QC: a second test copy on the same Mac (Mac link tests) uses 8088 / 8099 + N
        let second = Bundle.main.bundleIdentifier?.contains(".qc") == true ? UInt16(ProcessInfo.processInfo.environment["HONGMIX_QC_PORT_OFFSET"] ?? "") ?? 0 : 0
        let httpOK = api.isRunning || api.start(port: 8088 + min(second, 100))
        let tcpOK = tcpAPI.isRunning || tcpAPI.start(port: 8099 + min(second, 100))
        composeRemoteStatus(httpOK: httpOK, tcpOK: tcpOK)
    }

    /// The remote-control line in the current language, from the servers' state as they are.
    func composeRemoteStatus(httpOK: Bool? = nil, tcpOK: Bool? = nil) {
        guard APIAccess.enabled else { apiStatus = L("원격 제어 꺼짐"); return }
        let httpOK = httpOK ?? api.isRunning, tcpOK = tcpOK ?? tcpAPI.isRunning
        let ip = HTTPAPIServer.localIPAddress() ?? "localhost"
        // the address other devices use — "this Mac only" says so instead of showing a LAN address that refuses
        let addr = APIAccess.mode == "local"
            ? "Web/API http://localhost:8088 · " + L("이 맥에서만")
            : "Web/API http://\(ip):8088" + (APIAccess.allowed.isEmpty ? "" : " · " + L("허용한 IP만"))
        apiStatus = (httpOK ? addr : L("HTTP 8088 사용 불가")) +
            (tcpOK ? " · TCP 8099" : L(" · TCP 8099 사용 불가"))
    }

    private func startRenderThread() {
        ReplayEngine.shared.frameNumbersRestart()   // 3.0.2: renderLoop counts from 0 again
        VideoSlot.programFPS = format.fps
        mc_hang_set_render_fps(format.fps)          // 3.0.1: for the hang watchdog's thread (no main-thread state there)
        SlideOutput.size = CGSize(width: format.width, height: format.height)   // [Slides/Virtual Set] render size
        // program rate changed → re-evaluate each file's 60 ↔ 59.94 conform
        NotificationCenter.default.post(name: .hongMixRateConformChanged, object: nil)
        mixer = MetalMixer(format: format)
        renderFormat = format
        stateLock.lock()
        running = true
        clockSnap = nil; clockTaps = nil
        stateLock.unlock()
        if AudioBlockClock.enabled {
            // 2.9.5: the audio mix on its own clock (option, off by default; read at launch)
            audioMixer.setOwnClockActive(true)
            ownAudioClock = true
            let c = AudioBlockClock(blockFrames: 480) { [weak self] n in self?.audioBlock(frames: n) }
            audioClock = c
            c.start()
        }
        let t = Thread { [weak self] in self?.renderLoop() }
        t.name = "HongMix.render"
        t.qualityOfService = .userInteractive
        renderThread = t
        t.start()
    }

    func shutdown() {
        captions.appQuits()
        // 2.9.4: one shared deadline for all outputs (each still closes cleanly when it can)
        // 3.0.2: they all start closing now. One after the other, a file on a stuck disk used up the time of the next ones,
        // and MultiCorder came on top of it (up to 22 s). The steps inside each file are the same as before.
        let closeDeadline = DispatchTime.now() + 12, closing = DispatchGroup()
        let files = multiCorderOn || mc_movie_finish_pending(nil) > 0 || mc_output_finishing(nil, nil) >= 0 || (outputs + remoteOutputs).contains { $0.running && $0.config.kind == .record }
        for o in outputs + remoteOutputs where o.running { o.stop(closing: closing) }
        stopMultiCorder(closing: closing)
        QuitScreen.says = files
        // a long delay is written after the stop: as long as that goes on it is waited for, up to 10 minutes (a script's SIGTERM: 12 s)
        let longest: Double = ProjectIO.terminatingFromSignal ? 12 : 600, most = DispatchTime.now() + longest
        QuitScreen.wait("files", atMost: longest > 12 ? longest + 6 : 12.5) {
            if !EncoderLoss.wait(closing, until: closeDeadline, most: most) { AppLog.error("Quit: an output was still closing (stuck disk or network?), not waiting") }
            DeckLinkCloser.drain(until: closeDeadline)
            EncoderLoss.waitForFiles(until: closeDeadline, most: most)      // stopped just before the quit
            EncoderLoss.waitForIndexes(until: longest > 12 ? max(closeDeadline, .now() + 5) : closeDeadline)
        }
        stopRenderLoop()
        // files, streams and cameras beside main: one on a disk or a USB port that hangs must not keep the app from quitting
        let slow = inputs.filter { $0 is FFmpegInput || $0 is CameraInput }
        for i in inputs where !slow.contains(where: { $0 === i }) { i.stop() }
        QuitScreen.wait("inputs", atMost: 3) {
            DispatchQueue.concurrentPerform(iterations: slow.count + 1) { n in
                if n < slow.count { slow[n].stop() } else { CameraInput.closeAllKept() }
            }
        }
        api.stop()
        tcpAPI.stop()
        audioMixer.setMonitoring(false)
    }

    private func stopRenderLoop() {
        stateLock.lock()
        running = false
        stateLock.unlock()
        while renderThread?.isFinished == false { usleep(2000) }
        renderThread = nil
        if let c = audioClock {
            c.stopAndWait()               // its last block is done before a new render / clock may start
            audioClock = nil
            audioMixer.setOwnClockActive(false)
            ownAudioClock = false
        }
    }

    // MARK: 2.9.5 audioOwnClock

    struct ClockSnapshot {
        var ins: [InputSource]
        var weights: [UUID: Float]
        /// ME 2's bus and what ME 2 has on air (nil = ME 2 off or no bus)
        var me2: (bus: Int, weights: [UUID: Float])?
        var isoIDs: Set<UUID>
        var minus: [UUID: UUID]
        var outs: [OutputChannel]
        var ftb: Float
        var me2Ftb: Float = 0
        var masterFtb: Float = 0
        var avs: AVSyncTap.Tick?
        var cuePumps: [(VideoCueEngine, [(output: UUID, ring: AudioRing)])]
        /// 2.9.6: the Audio Player input's ring (the first such input only; nil = none, the decks still drain)
        var playerRing: AudioRing?
        /// 3.0.2: what outputs that show a Delay channel send instead of the live Master (nil = no Delay). Looked up with the
        /// output's routing of this moment: switched to a Delay, it gets no live sound until the next tick.
        var delays: DelayMap?
        var buses: [BusSource] = []
    }

    private static let silence: UnsafePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: 96000)
        p.initialize(repeating: 0, count: 96000)
        return UnsafePointer(p)
    }()
    // MARK: Delay on outputs (rules: DelayRules.swift)
    //
    // 3.0.2: an output whose picture is a Replay channel in Delay, with the bus left at Master, gets that channel's own delayed
    // sound: the live sound must not run ahead of a delayed picture. Another bus is the operator's choice.
    // After 3.0.4: also when the Delay is wrapped in the input (virtual input, layers, MultiLayout, key). Program, ME 2 and Preview
    // keep Master, the operator's own mix. With the option `delayOnMixes` they too send only the Delay's sound for as long as any of
    // it is in the picture (cut, transition, overlay, Master Overlay, stinger). On Program it then follows the Delay's channel fader
    // and mute, the Master fader and Fade to Black, and Master is back when the Delay is out of the picture.

    /// Any thread, no engine lock held: which picture contains which Delay. nil = no Delay, and none since the project was opened (the
    /// usual case, a few comparisons). Once per tick, before the mix.
    private func delayMap(_ ins: [InputSource], _ st: RenderState) -> DelayMap? {
        let late = ins.contains { ($0 as? ReplayInput).map { ReplayEngine.shared.isDelay($0.channel) } ?? false }
        guard late || !st.delayInputs.isEmpty || !st.delayOutputs.isEmpty else { return nil }
        var nodes: [UUID: DelayNode] = [:]
        nodes.reserveCapacity(ins.count)
        for i in ins {
            var n = DelayNode()
            if let r = i as? ReplayInput, ReplayEngine.shared.isDelay(r.channel) { n.channel = r.channel }
            if let v = i as? VirtualInput { n.original = v.originalID }
            let ak = i.alphaKeySnapshot
            if ak.mode == "key", let k = UUID(uuidString: ak.keyInputID), k != i.id { n.key = k }
            n.layers = i.layersSnapshot.compactMap { $0.visible && $0.inputID != i.id ? $0.inputID : nil }
            nodes[i.id] = n
        }
        let me2: (base: UUID?, over: [UUID])? = st.mes.count > 1 ? (st.mes[1].programID, st.mes[1].drawnOver(master: st.master)) : nil
        return DelayMap(DelayGraph(nodes: nodes, ever: st.delayInputs), mixes: st.delayOnMixes, program: st.mes[0].drawnParts(master: st.master), preview: st.mes[0].previewID, me2: me2, outputs: st.delayOutputs)
    }

    /// The picture an output takes: its own source, else its bus.
    private static func delayPicture(_ source: BusSource?, bus: Int, buses: [BusSource]) -> DelayPicture {
        var s = source ?? ((2...4).contains(bus) ? buses[bus - 2] : .program)
        if case .output(let k) = s, (2...4).contains(k) { s = buses[k - 2] }
        switch s {
        case .input(let id): return .input(id)
        case .preview: return .preview
        case .me(let n): return n > 1 ? .me2 : .program(0)
        case .program: return .program(0)
        case .programWithout(let m): return .program(m)
        case .clean: return .clean
        case .overlaysAlpha, .overlaysAlphaStraight: return .overlays
        default: return .other
        }
    }

    /// Render thread: remembers what had a Delay, and says it when an output falls silent.
    private func noteDelays(_ d: inout DelayMap, _ outs: [OutputChannel], _ st: RenderState) {
        var silent: Set<UUID> = []
        for o in outs {
            let r = o.routing
            let p = Self.delayPicture(r.source, bus: r.bus, buses: st.busSources)
            guard let s = d.sound(p, output: o.id) else { continue }
            if !p.fromProgram { d.outputs.insert(o.id) }       // a Delay that was once on Program must not silence it later
            if s == .gone || (s == .two && r.audioBus == 0) { silent.insert(o.id) }
            if !delaySilent.contains(o.id), silent.contains(o.id) {
                DispatchQueue.main.async { [weak self, weak o] in
                    guard let self, let o, let t = self.delayNote(o) else { return }
                    self.lastMessage = "\(o.config.name): \(t)"
                }
            }
        }
        delaySilent = silent
        if !d.containing.isSubset(of: st.delayInputs) || d.outputs != st.delayOutputs {
            let now = d
            withState { s in s.delayInputs.formUnion(now.containing); s.delayOutputs.formUnion(now.outputs) }
        }
    }
    @ObservationIgnored private var delaySilent: Set<UUID> = []      // render thread

    /// The sound of an output that shows a Delay, for the thread that mixed. What fades to black fades its sound too, and on
    /// Program the faders the operator has for it still work. `scratch`: that thread's own (`frames` of stereo).
    private func delayFeed(_ s: DelaySound, _ p: DelayPicture, ins: [InputSource], ftb: (me1: Float, me2: Float, master: Float),
                           frames n: Int, scratch: UnsafeMutablePointer<Float>, output: UUID) -> UnsafePointer<Float> {
        guard case .one(let id) = s, let iso = audioMixer.iso(id) else { return Self.silence }
        var g: Float = 1
        if p == .me2 { g = (1 - ftb.me2) * (1 - ftb.master) }
        if p.fromProgram {
            let a = ins.first { $0.id == id }?.audioParams
            g = (1 - ftb.me1) * (1 - ftb.master) * audioMixer.masterGain * (a.map { $0.muted ? 0 : $0.gain } ?? 1)
        }
        // option: an output that shows the Delay itself follows its strip in the mixer too
        if !p.fromProgram, audioMixer.delayFollowsStrip, let a = ins.first(where: { $0.id == id })?.audioParams {
            g *= a.muted ? 0 : a.gain
        }
        let g0 = delayGain.start(output, g)      // ramped from the last block's, like the buses (BlackFade)
        if g == 1 && g0 == 1 { return iso }
        let m = min(n, 48000)
        scratch.update(from: iso, count: m * 2)
        BlackFade.ramp(scratch, m, g0, g)
        for i in 0..<(m * 2) { scratch[i] = max(-1, min(1, scratch[i])) }
        return UnsafePointer(scratch)
    }
    static let delayFollowsStripKey = "delayOutputsFollowStrip"
    @ObservationIgnored private var delayGain = OutputGains()     // the thread that mixes
    /// One for each thread that hands sound to outputs.
    @ObservationIgnored private let delayScratchClock = UnsafeMutablePointer<Float>.allocate(capacity: 96000)
    @ObservationIgnored private let delayScratchRender = UnsafeMutablePointer<Float>.allocate(capacity: 96000)

    /// Render thread: black for an output that showed a Delay when its picture cannot be drawn (never Program). Made once.
    private func delayBlackFrame(_ fmt: VideoFormat) -> CVPixelBuffer? {
        if let b = delayBlack, CVPixelBufferGetWidth(b) == fmt.width, CVPixelBufferGetHeight(b) == fmt.height { return b }
        guard let b = PixelBufferFactory.makePool(width: fmt.width, height: fmt.height, minimumCount: 1).flatMap({ PixelBufferFactory.makeBuffer(pool: $0) }),
              CVPixelBufferLockBaseAddress(b, []) == kCVReturnSuccess else { return nil }
        if let p = CVPixelBufferGetBaseAddress(b) {
            var px: UInt32 = 0xFF00_0000       // BGRA, opaque
            memset_pattern4(p, &px, CVPixelBufferGetDataSize(b))
        }
        CVPixelBufferUnlockBaseAddress(b, [])
        delayBlack = b
        return b
    }
    @ObservationIgnored private var delayBlack: CVPixelBuffer?

    /// Main thread: the state the render thread draws from.
    private func delayMapNow() -> (map: DelayMap, st: RenderState)? {
        var st = RenderState()
        withState { st = $0 }
        return delayMap(inputs, st).map { ($0, st) }
    }
    private func delaySound(_ o: OutputChannel) -> DelaySound? {
        let c = o.config, p = Self.delayPicture(c.source, bus: c.bus, buses: busSources)
        if p == .preview { _ = previewID }                 // read here so that a view showing it follows
        if p == .me2 { _ = me2; _ = master }
        if p.fromProgram { _ = programID; _ = previewID; _ = overlayIDs; _ = overlayOn; _ = transitioning; _ = master }
        return delayMapNow()?.map.sound(p, output: o.id)
    }

    /// Main thread: this output shows a Delay channel, or showed one that is gone (live captions must not run ahead of it).
    func showsDelay(_ o: OutputChannel) -> Bool { delaySound(o) != nil }

    /// Main thread: what such an output sends as its sound, for its settings. nil = as chosen.
    func delayNote(_ o: OutputChannel) -> String? {
        guard let s = delaySound(o) else {
            // Program / ME 2 / Preview on Master with a Delay in use: say that live is heard, before it goes out
            guard !delayOnMixes, o.config.audioBus == "M", Self.delayPicture(o.config.source, bus: o.config.bus, buses: busSources).isMix,
                  inputs.contains(where: { ($0 as? ReplayInput).map { ReplayEngine.shared.isDelay($0.channel) } ?? false }) else { return nil }
            return L("소리: Master (라이브). 이 화면에 딜레이가 보여도 지금 소리가 나갑니다. 막으려면 리플레이 설정 › 딜레이에서 '라이브 소리 섞임 막기'를 켜세요.")
        }
        if s == .gone { return L("이 출력이 내보내던 딜레이가 없어졌습니다. 라이브가 새지 않게 소리를 끄고 Program으로 바꾸지 않습니다. 비디오 소스를 다시 고르세요.") }
        guard o.config.audioBus == "M" else { return nil }
        return s == .two ? L("소리 없음: 이 화면에는 딜레이가 두 개 있어 어느 소리도 내보내지 않습니다. 오디오 버스를 고르면 그 버스가 나갑니다.")
                         : L("소리: Master는 라이브라서, 이 딜레이 화면의 소리가 대신 나갑니다.")
    }

    /// Main thread: MultiCorder records Master's sound, and an input it records shows a Delay.
    var isoDelayNote: String? {
        guard multiCorderSettings.audioFromMaster, let m = delayMapNow()?.map,
              inputs.contains(where: { $0.multiCorder && m.containing.contains($0.id) }) else { return nil }
        return L("Master는 라이브라서, 딜레이가 보이는 입력의 녹화에는 그 딜레이의 소리가 대신 들어갑니다. 딜레이가 두 개 보이면 소리가 없습니다.")
    }

    /// What goes out: on air on any ME, the full screen output, the displays, and what running outputs take. `set`: also outputs that
    /// are off and Output 2-4 set straight to an input.
    private func delayRoots(_ st: RenderState, set: Bool) -> [UUID] {
        var taken: [BusSource] = []
        for o in outputs + remoteOutputs where !o.onlyLook {
            let s = o.config.source ?? ((2...4).contains(o.config.bus) ? st.busSources[o.config.bus - 2] : .program)
            if o.running { taken.append(s) } else if set, case .input = s { taken.append(s) }
        }
        if let s = st.fullscreenSource { taken.append(s) }
        taken += st.displaySources.compactMap { $0 }
        if set { taken += st.busSources.filter { if case .input = $0 { return true }; return false } }
        var roots = airRoots.compactMap { $0 }
        for s in taken {
            switch Self.delayPicture(s, bus: 1, buses: st.busSources) {
            case .input(let id): roots.append(id)
            case .preview: if let p = st.mes[0].previewID { roots.append(p) }
            case .me2, .program, .clean, .overlays, .other: break       // on air counts already
            }
        }
        return roots
    }

    /// Main thread: this Delay input goes out somewhere, also wrapped in others (goesOut does not follow keys).
    func delayGoesOut(_ id: UUID) -> Bool {
        if goesOut(id) { return true }
        guard let (map, st) = delayMapNow() else { return false }
        return map.graph.find(delayRoots(st, set: false)).seen.contains(id)
    }

    /// Main thread: `old` shows a Delay now and `new` does not (DelaySourceConfirm).
    func leavesDelay(_ old: BusSource, _ new: BusSource) -> Bool {
        guard let m = delayMapNow()?.map else { return false }
        return m.shows(Self.delayPicture(old, bus: 1, buses: busSources)) && !m.shows(Self.delayPicture(new, bus: 1, buses: busSources))
    }

    /// Main thread: the input or MultiView this names is still there.
    func hasSource(_ s: BusSource) -> Bool {
        switch s {
        case .input(let id): return input(withID: id) != nil
        case .multiviewID(let id): return multiViews.contains { $0.id == id } || macMultiView?.id == id
        default: return true
        }
    }

    /// Main thread: a running output or a display takes Output 2-4 (`bus`).
    func busGoesOut(_ bus: Int) -> Bool {
        if (outputs + remoteOutputs).contains(where: { $0.running && ($0.config.source ?? .output($0.config.bus)) == .output(bus) }) { return true }
        var on = false
        withState { s in on = s.fullscreenSource == .output(bus) || s.displaySources.contains(.output(bus)) }
        return on
    }

    /// Main thread: a Delay channel, or an input that contains one, that an output is set to. Closing it would put live Program there.
    func delayInUse(_ i: InputSource) -> Bool {
        guard let (map, st) = delayMapNow(), map.containing.contains(i.id) else { return false }
        return goesOut(i.id) || map.graph.find(delayRoots(st, set: true)).seen.contains(i.id)
    }

    /// Audio clock thread, one 10 ms block: the whole audio path the render loop runs per tick without the clock
    /// (VideoCue pump, mix, A/V test beep, captions, FTB, outputs), plus the rings replay / ISO / A/V analysis
    /// read on the render thread. The newest render state is used (a cut is heard ≤ 10 ms later).
    private func audioBlock(frames n: Int) {
        stateLock.lock()
        let snap = clockSnap, taps = clockTaps
        stateLock.unlock()
        guard let snap, let taps else { return }
        for (p, rings) in snap.cuePumps { p.pumpAudio(into: rings, frames: n) }
        AudioPlayerEngine.shared.pumpAudio(into: snap.playerRing, frames: n)
        let got = audioMixer.mix(inputs: snap.ins, weights: snap.weights, me2: snap.me2, frames: n, isoIDs: snap.isoIDs,
                                 minus: snap.minus, fromOwnClock: true)
        guard got > 0 else { return }
        if let avs = snap.avs { AVSyncTap.shared.injectTest(avs, mixer: audioMixer, frames: got) }
        captions.feed(UnsafePointer(audioMixer.bus(captions.feedBus)), frames: got)
        taps.put(mixer: audioMixer, frames: got, post: false)
        fadeBusesToBlack(frames: got, me1: snap.ftb, me2: snap.me2Ftb, me2Bus: snap.me2?.bus, master: snap.masterFtb)
        taps.put(mixer: audioMixer, frames: got, post: true)
        for o in snap.outs {
            if let avs = snap.avs, let tsig = AVSyncTap.shared.override(avs, o) {
                if let p = audioMixer.iso(tsig.id) { o.pushAudio(p, frames: got) }
                continue
            }
            let r = o.routing
            let shows = Self.delayPicture(r.source, bus: r.bus, buses: snap.buses)
            if let late = snap.delays?.sound(shows, output: o.id), r.audioBus == 0 || late == .gone {
                // every track of a recording gets the delayed sound: the buses are live, and its picture is not
                let p = delayFeed(late, shows, ins: snap.ins, ftb: (snap.ftb, snap.me2Ftb, snap.masterFtb), frames: got, scratch: delayScratchClock, output: o.id)
                clockExtra.removeAll(keepingCapacity: true)
                for _ in r.extra { clockExtra.append(p) }
                o.pushAudio(p, extra: clockExtra, frames: got)
            } else if let own = o.ownSound {
                if let id = own, let p = audioMixer.iso(id) { o.pushAudio(p, frames: got) }
            } else if let id = r.minus, let p = audioMixer.minus(id) {
                o.pushAudio(UnsafePointer(p), frames: got)
            } else if r.extra.isEmpty {
                o.pushAudio(UnsafePointer(audioMixer.bus(r.audioBus)), frames: got)
            } else {
                // 2.9.5: a buffer kept for this thread (r.extra.map made a new array every 10 ms)
                clockExtra.removeAll(keepingCapacity: true)
                for b in r.extra { clockExtra.append(UnsafePointer(audioMixer.bus(b))) }
                o.pushAudio(UnsafePointer(audioMixer.bus(r.audioBus)), extra: clockExtra, frames: got)
            }
        }
        clockExtra.removeAll(keepingCapacity: true)   // pushAudio's copy, if any, is gone: unique again next block
    }
    /// Fade to black also fades the sound: ME 2's bus with ME 2's FTB, every other bus with ME 1's, Master FTB all.
    /// With ME 2 off this is exactly the old ME 1 fade (one gain on every bus). No allocation (audio threads).
    private func fadeBusesToBlack(frames n: Int, me1: Float, me2: Float, me2Bus: Int?, master: Float) {
        delayGain.next()
        audioMixer.setBlack { b in (1 - (b == me2Bus ? me2 : me1)) * (1 - master) }
        blackFade.apply({ audioMixer.bus($0) }, frames: n) { b in (1 - (b == me2Bus ? me2 : me1)) * (1 - master) }
    }
    @ObservationIgnored private var blackFade = BlackFade()       // the thread that mixes

    /// Render thread only: the same for the render loop's audio push (audio clock off).
    @ObservationIgnored private var renderExtra: [UnsafePointer<Float>?] = {
        var a = [UnsafePointer<Float>?](); a.reserveCapacity(32); return a
    }()
    /// Audio clock thread only: the extra-track pointers of one output (capacity kept between blocks).
    @ObservationIgnored private var clockExtra: [UnsafePointer<Float>?] = {
        var a = [UnsafePointer<Float>?](); a.reserveCapacity(32); return a
    }()

    @discardableResult
    func setFormat(_ f: VideoFormat) -> Bool {
        if f == format { return true }
        if (outputs + remoteOutputs).contains(where: { $0.running && !$0.macLink }) || multiCorderOn { return false }
        let mac = pauseMacOutputs()
        defer { mac.forEach { startOutput($0) } }
        stopRenderLoop()
        format = f
        // 2.8.10: a format without an interlaced variant (e.g. 25) clears the scan, so coming back to 50 later
        // is 1080p50 as shown, not a hidden 1080i50
        if !CanvasFormat.interlaceAllowed(width: f.width, height: f.height, num: f.fpsNum, den: f.fpsDen) { interlaced = false }
        SwitcherEngine.liveFormat = f
        SwitcherEngine.liveInterlaced = scanInterlaced
        // 2.9.3: replay kept recording at the old size / rate (its player timed to the old fps): stop it before the
        // new render thread runs (no new-size frames into old-size encoders), start it again in the new format
        ReplayEngine.shared.restartForNewFormat()
        startRenderThread()
        return true
    }

    private func withState(_ body: (inout RenderState) -> Void) {
        stateLock.lock()
        body(&rs)
        stateLock.unlock()
    }

    // MARK: Inputs

    /// takesBus false: the input is never put on an empty Program / Preview (Clip Studio items).
    func addInput(_ config: InputConfig, takesBus: Bool = true) {
        let input = InputSource.make(config)
        inputs.append(input)
        watch(input.id, input.objectWillChange)
        syncRenderLists()
        input.start()
        linkVirtualInputs()
        if input.neverOnAir || !takesBus {
            // a clock for the MultiView: never put on Program / Preview by itself
        } else if programID == nil {
            withState { $0.mes[0].programID = input.id }
            programID = input.id
        } else if previewID == nil {
            withState { $0.mes[0].previewID = input.id }
            previewID = input.id
        }
        switchEvents.send()
    }

    func removeInput(_ input: InputSource) {
        InputMonitorWindow.close(input.id)
        ARFollowWindow.close(input.id)
        // a removed graphic stops following; follows on a removed camera stop too
        let ar = ARFollowEngine.shared
        for (g, f) in ar.follows where g == input.id || f.camera == input.id { ar.stop(graphic: g) }
        // It is or had a Delay, or an output that takes it showed one: that output keeps it as its source, which is black and
        // silent from now on. Back to Program would be the live picture.
        var hadDelay = delayMapNow()?.map.containing.contains(input.id) ?? false, delayed: Set<UUID> = []
        withState { s in
            if hadDelay { s.delayInputs.insert(input.id) }
            hadDelay = hadDelay || s.delayInputs.contains(input.id)
            delayed = s.delayOutputs
        }
        if !hadDelay {      // an ordinary camera on Output 2-4: only the outputs that once showed a Delay are held, not the others on it
            for o in outputs + remoteOutputs where delayed.contains(o.id) && o.config.source == nil && (2...4).contains(o.config.bus)
                && busSources[o.config.bus - 2] == .input(input.id) { o.config.source = .input(input.id) }
        }
        inputs.removeAll { $0.id == input.id }
        tileTallies[input.id] = nil     // 3.0.0: its tile is gone; the entry was kept forever before
        freezeFixes[input.id] = nil
        (input as? VirtualInput)?.link(nil)
        linkVirtualInputs()
        unwatch(input.id)
        stopISO(input.id)
        syncRenderLists()
        // it was coming in on AUTO / the T-bar: that ends with it (a stinger plays on, over Program)
        if previewID == input.id, stingerActive == nil, transitioning {
            withState { tbarHeld = $0.mes[0].manualT != nil }
            transitioning = false; tbar = 0
        }
        if me2?.previewID == input.id, me2StingerRestoreLoop == nil { me2?.transitioning = false }
        me2Air.remove(input.id)
        failover.forget(input.id)
        if case .some(.some(input.id)) = waitingPreview { waitingPreview = nil }
        withState { s in
            for k in s.mes.indices { s.mes[k].forget(input.id) }
            s.master.forget(input.id)
            for k in s.busSources.indices where s.busSources[k] == .input(input.id) && !hadDelay { s.busSources[k] = .program }
        }
        for k in busSources.indices where busSources[k] == .input(input.id) && !hadDelay { busSources[k] = .program }
        // an output that showed this input directly goes back to its bus (Program) instead of sending black
        for o in outputs where o.config.source == .input(input.id) && !hadDelay && !delayed.contains(o.id) { o.config.source = nil }
        if programID == input.id { programID = nil }
        if previewID == input.id { previewID = nil }
        for i in 0..<overlayIDs.count where overlayIDs[i] == input.id {
            overlayIDs[i] = nil
            overlayOn[i] = false
        }
        for i in 0..<stingers.count where stingers[i].inputID == input.id { stingers[i].inputID = nil }
        me2?.forget(input.id)
        master.forget(input.id)
        ReplayEngine.shared.updateSounds()      // a CAM that recorded its sound goes back to its own
        switchEvents.send()
        input.willStop()
        DispatchQueue.global(qos: .userInitiated).async { input.stop() }
    }

    func replaceInput(_ input: InputSource, with config: InputConfig) {
        guard let idx = inputs.firstIndex(where: { $0.id == input.id }) else { return }
        input.willStop()
        var c = config
        c.id = input.id
        let fresh = InputSource.make(c)
        // Replay A / B made anew shows its deck's picture at once, also in its virtual copies: an output on it got black pictures
        let deck = (fresh as? ReplayInput).flatMap { ReplayEngine.shared.deckSlots[$0.channel].latest() }
        if let deck { fresh.video.ingest(pixelBuffer: deck) }
        inputs[idx] = fresh
        if deck != nil || fresh is VirtualInput { linkVirtualInputs() }
        watch(fresh.id, fresh.objectWillChange)
        syncRenderLists()
        DispatchQueue.global(qos: .userInitiated).async { input.stop() }
        fresh.start()
        // the input on Program now shows another Video Cue player (same id, so programID's didSet won't see it):
        // the old player leaves the air, the new one goes on
        if input.id == programID {
            let was = (input as? VideoCueInput)?.player, now = (fresh as? VideoCueInput)?.player
            if was !== now { was?.programChanged(onAir: false); now?.programChanged(onAir: true) }
        }
    }

    func moveInput(from: Int, to: Int) {
        guard inputs.indices.contains(from), to >= 0, to < inputs.count, from != to else { return }
        let item = inputs.remove(at: from)
        inputs.insert(item, at: to)
        syncRenderLists()
        switchEvents.send()
    }

    private func syncRenderLists() {
        stateLock.lock()
        renderInputs = inputs
        renderOutputs = outputs + remoteOutputs
        stateLock.unlock()
    }

    func input(withID id: UUID?) -> InputSource? {
        guard let id = id else { return nil }
        return inputs.first { $0.id == id }
    }

    /// 2.9.1: the input list without following its children's changes (reorder / add / remove still tracked).
    /// For views that only need numbers or ids: reading `inputs` re-renders them whenever ANY input changes
    /// (up to 10 a second with files playing), which made every input tile redraw.
    var inputsUntracked: [InputSource] { inputList }

    func number(of input: InputSource) -> Int {
        (inputList.firstIndex { $0.id == input.id } ?? -1) + 1
    }

    func number(ofID id: UUID?) -> Int {
        guard let id = id else { return 0 }
        return (inputList.firstIndex { $0.id == id } ?? -1) + 1
    }

    /// 0 = off, 1 = program (incl. visible overlays and what they show through layers, MultiLayout
    /// boxes and virtual inputs: the same rule as the render thread's onAirVideo), 2 = preview.
    func tally(of input: InputSource) -> Int {
        if liveOnME1(input.id) || mixingIn(input.id) || (ME2Tally.mode != .off && (liveOnME2(input.id) || (me2Mixing && input.id == me2?.previewID))) { return 1 }
        if input.id == previewID { return 2 }
        return 0
    }

    /// A ME 1 stinger is playing and has not reached its cut.
    var stingerBeforeCut: Bool {
        var before = false
        withState { before = $0.mes[0].stinger.map { sg in !sg.cutDone } ?? false }
        return before
    }

    /// 3.0.2: this input is coming in right now (AUTO, or the T-bar between its ends): people see it already. A stinger covers it until its cut.
    private func mixingIn(_ id: UUID) -> Bool {
        guard transitioning, stingerActive == nil, let p = previewID else { return false }
        return id == p || (TallyRule.unified && layerSources(of: p).contains { $0.id == id })
    }

    /// ME 2's own tally of an input (ME 2 window cells, API `me2Tally`, MIDI LEDs): 1 = on ME 2 Program or an ME 2 /
    /// Master overlay, 2 = ME 2 Preview, 0 = neither (and always 0 while ME 2 is off).
    func me2Tally(of id: UUID) -> Int {
        guard let m = me2 else { return 0 }
        if id == m.programID || id == below[1] || (0..<MEPanel.overlayCount).contains(where: { m.overlayOn[$0] && m.overlayIDs[$0] == id && !waits(.me2, $0) })
            || (0..<MasterState.overlayCount).contains(where: { master.overlayOn[$0] && master.overlayIDs[$0] == id && !waits(.master, $0) })
            || goingOut.contains(where: { $0.key.bank != .me1 && $0.value == id }) { return 1 }
        return id == m.previewID ? (me2Mixing ? 1 : 2) : 0
    }

    /// ME 2's Preview is coming in right now. Not during its stinger, as on ME 1 (`mixingIn`).
    private var me2Mixing: Bool { me2?.transitioning == true && me2StingerRestoreLoop == nil }

    /// Live only on ME 2 while its tally colour is yellow (X-Touch, monitors and MultiView show yellow; the rest red).
    func tallyIsME2(_ input: InputSource) -> Bool {
        ME2Tally.mode == .yellow && !liveOnME1(input.id) && !mixingIn(input.id) && liveOnME2(input.id)
    }

    private func liveOnME1(_ id: UUID) -> Bool {
        if TallyRule.unified { return Self.live(id, roots: me1Roots + goingOut.filter { $0.key.bank != .me2 }.map(\.value) + [below[0]]) { self.layerSources(of: $0) } }
        // 2.6.0 rule (default): Program and overlays that are on, plus the Master Overlays (on every ME)
        return id == programID || id == below[0] || goingOut.contains { $0.key.bank != .me2 && $0.value == id }
            || (0..<SwitcherEngine.overlayCount).contains { overlayOn[$0] && overlayIDs[$0] == id && !waits(.me1, $0) }
            || (0..<MasterState.overlayCount).contains { master.overlayOn[$0] && master.overlayIDs[$0] == id && !waits(.master, $0) }
    }

    private func liveOnME2(_ id: UUID) -> Bool {
        guard let m = me2 else { return false }
        if TallyRule.unified { return Self.live(id, roots: me2Roots + goingOut.filter { $0.key.bank == .me2 }.map(\.value) + [below[1]]) { self.layerSources(of: $0) } }
        return id == m.programID || id == below[1] || goingOut.contains { $0.key.bank == .me2 && $0.value == id }
            || (0..<MEPanel.overlayCount).contains { m.overlayOn[$0] && m.overlayIDs[$0] == id && !waits(.me2, $0) }
    }

    private static func live(_ id: UUID, roots: [UUID?], layers: (UUID?) -> [InputSource]) -> Bool {
        roots.contains(id) || roots.contains { r in layers(r).contains { $0.id == id } }
    }

    /// What is on air on any ME (main thread): ME 1 Program and overlays, ME 2 Program and overlays, Master Overlays.
    private var airRoots: [UUID?] { me1Roots + me2Roots }

    /// ME 1 Program and overlays that are on, plus the Master Overlays (they are on every ME).
    private var me1Roots: [UUID?] {
        var r: [UUID?] = [programID]
        for i in 0..<SwitcherEngine.overlayCount where overlayOn[i] && !waits(.me1, i) { r.append(overlayIDs[i]) }
        for i in 0..<MasterState.overlayCount where master.overlayOn[i] && !waits(.master, i) { r.append(master.overlayIDs[i]) }
        return r
    }

    private var me2Roots: [UUID?] {
        guard let m = me2 else { return [] }
        var r: [UUID?] = [m.programID]
        for i in 0..<MEPanel.overlayCount where m.overlayOn[i] && !waits(.me2, i) { r.append(m.overlayIDs[i]) }
        return r
    }

    private func isLive(_ id: UUID) -> Bool { airRoots.contains(id) }

    /// Inputs shown through visible layers of `id` (recursively, cycle-safe, `id` itself excluded).
    /// Point every virtual input at its original (cheap: `link` returns at once when nothing changed).
    /// Runs on add/remove and every media tick, so a replaced or re-added original is picked up too.
    func linkVirtualInputs() {
        for case let v as VirtualInput in inputs {
            let src = v.sourceID.flatMap { id in inputs.first { $0.id == id && !($0 is VirtualInput) } }
            v.link(src)
        }
    }

    /// vMix CreateVirtualInput: a new input sharing `original`'s picture (no second decoder). It starts as a
    /// copy of the original's settings (position, crop, colour, key, layers), then each can be changed alone.
    @discardableResult
    func createVirtualInput(of original: InputSource) -> InputSource? {
        let root = (original as? VirtualInput)?.source ?? original
        guard !(root is VirtualInput), !root.kind.isAudioOnly else { return nil }
        // vMix: "copies the settings and contents of this input" — position, crop, colour, key, layers …
        var c = root.currentConfig()
        c.id = UUID()
        c.name = Lf("%@ (가상)", root.name)
        c.virtualOf = root.id.uuidString
        c.muted = true                 // sound stays with the original
        c.audioFX.au = []              // and its Audio Units: the same slot ids would share one plugin instance
        c.triggers = []                // the original's triggers would fire twice
        c.backupInputID = nil
        c.multiCorder = false
        addInput(c)
        return inputs.last
    }

    private func layerSources(of id: UUID?) -> [InputSource] {
        guard let root = input(withID: id) else { return [] }
        var seen: Set<UUID> = [root.id], out: [InputSource] = [], stack = [root]
        while let cur = stack.popLast() {
            // a virtual input shows its original's picture: the original's media follows it like a layer
            if let v = cur as? VirtualInput, let src = v.source, !seen.contains(src.id) {
                seen.insert(src.id); out.append(src); stack.append(src)
            }
            // [MultiLayout] its boxes are generated layers (the live scene)
            for l in (cur is MultiLayoutInput ? cur.layersSnapshot : cur.layers) where l.visible {
                guard let cid = l.inputID, !seen.contains(cid), let child = input(withID: cid) else { continue }
                seen.insert(cid); out.append(child); stack.append(child)
            }
        }
        return out
    }

    /// Live directly, or visible inside a layer of something that is live. (Internal: Video Cue's click-to-ready asks.)
    func isOnAir(_ id: UUID) -> Bool {
        if isLive(id) || isBelow(id) { return true }
        let roots = airRoots + below.values.map { $0 }       // also what stays in the picture below a title
        return roots.contains { r in layerSources(of: r).contains { $0.id == id } }
    }

    /// On air, or still in the picture of an overlay on its way out: its text and settings must not change yet.
    func isSeen(_ id: UUID) -> Bool { isOnAir(id) || seenIDs().contains(id) }

    /// 3.0.2, main thread: on air, or in the picture a running output, the full screen output or a display takes directly
    /// (Output 2–4, an input as its source, Preview). MultiViews do not count: they show every input anyway.
    func goesOut(_ id: UUID) -> Bool {
        if isOnAir(id) { return true }
        for s in takenSources() {
            let root: UUID?
            switch s {
            case .input(let i): root = i
            case .preview: root = previewID
            default: root = nil
            }
            guard let root else { continue }
            if root == id || layerSources(of: root).contains(where: { $0.id == id }) { return true }
        }
        return false
    }

    /// Main thread: what the running outputs (Remote Studio too), the full screen output and the displays take directly.
    private func takenSources() -> [BusSource] {
        var taken: [BusSource] = []
        for o in outputs + remoteOutputs where o.running && !o.onlyLook {
            if let s = o.config.source { taken.append(s) }
            else if (2...4).contains(o.config.bus) { taken.append(busSources[o.config.bus - 2]) }
        }
        var screens: [BusSource?] = []
        withState { st in screens = ([st.fullscreenSource] + st.displaySources).map { $0.map(st.resolved) } }
        return taken + screens.compactMap { $0 }
    }

    /// Layer media currently shown on air, so a child already running (e.g. the same loop on every
    /// camera) is not restarted or re-animated when the parent changes.
    @ObservationIgnored private var onAirLayerIDs: Set<UUID> = []

    /// `taken`: titles whose In has started already (`takeTitles`).
    private func layerEnteredAir(_ child: InputSource, taken: Set<UUID> = []) {
        if let t = child as? TitleInput { t.setOffAir(false) }
        guard onAirLayerIDs.insert(child.id).inserted, !isLive(child.id) else { return }
        startTransportIfAuto(child)
        if !taken.contains(child.id) { child.didGoLive() }
    }

    /// Main thread: tell titles whether anything shows them at full rate (outputs, preview, overlays,
    /// layers of those, Output 2–4, MultiCorder ISO, monitor windows). Unused titles redraw tickers at 6 fps.
    private func syncTitleUse() {
        // #153: nothing here to slow down (20 times a second)
        guard !unseenBGInputs.isEmpty || inputs.contains(where: { $0 is TitleInput || $0 is BrowserInput || $0.bgRemovalSnapshot.enabled }) else { return }
        var used: Set<UUID> = []
        func use(_ id: UUID?) {
            guard let id, used.insert(id).inserted else { return }
            for c in layerSources(of: id) { used.insert(c.id) }
        }
        for r in airRoots + leavingOverlays() + [previewID, me2?.previewID] { use(r) }
        var everything = multiCorderOn
        // an output with its own source, Remote Studio, fullscreen and the displays too: an input shown only there is seen
        for s in takenSources() {
            switch s {
            case .input(let id): use(id)
            case .multiview, .multiviewID: everything = true
            default: break
            }
        }
        for id in InputMonitorWindow.openIDs { use(id) }
        // the key of an input in use (Alpha / Fill & Key from another input), and that one's own key
        var more = !everything
        while more {
            more = false
            for i in inputs where used.contains(i.id) {
                let ak = i.alphaKeySnapshot
                if ak.mode == "key", let k = UUID(uuidString: ak.keyInputID), !used.contains(k) { use(k); more = true }
            }
        }
        for case let t as TitleInput in inputs { t.setOffAir(!everything && !used.contains(t.id)) }
        // #82, option (off = 2.6.3): web pages and AI background removal that nobody sees run lighter
        let light = !everything && UserDefaults.standard.bool(forKey: Self.lightUnseenKey)
        for case let b as BrowserInput in inputs { b.setOffAir(light && !used.contains(b.id)) }
        let unseen = light ? Set(inputs.lazy.filter { $0.bgRemovalSnapshot.enabled && !used.contains($0.id) }.map(\.id)) : []
        if unseen != unseenBGInputs {
            unseenBGInputs = unseen
            stateLock.lock(); rsUnseenBG = unseen; stateLock.unlock()
        }
    }
    static let lightUnseenKey = "lightUnseenInputs"
    /// #153: off only with `defaults write … halfRateUnseen -bool NO` (read at launch).
    @ObservationIgnored private let halfUnseen = UserDefaults.standard.object(forKey: "halfRateUnseen") as? Bool ?? true
    /// Main thread copy of `rsUnseenBG` (to write the locked one only when it changes).
    @ObservationIgnored private var unseenBGInputs: Set<UUID> = []
    /// stateLock: inputs with AI background removal that are in no picture anyone sees (render thread reads).
    @ObservationIgnored private var rsUnseenBG: Set<UUID> = []

    /// Main thread, every media tick: catches layers switched on or added while their parent is on air.
    private func syncOnAirLayers() {
        var roots: [UUID?] = airRoots + below.values.map { $0 }
        if transitioning || (tbar > 0.001 && tbar < 0.999) { roots.append(previewID) }
        if me2?.transitioning == true { roots.append(me2?.previewID) }
        var now: Set<UUID> = []
        for r in roots { for c in layerSources(of: r) where !now.contains(c.id) {
            now.insert(c.id)
            layerEnteredAir(c)
        } }
        onAirLayerIDs = now
    }

    private func startTransportIfAuto(_ i: InputSource) {
        guard i.supportsTransport && i.autoPlay else { return }
        if i.duration > 0 && i.position >= i.duration - 0.1 && !i.looping { i.restart() }
        if !i.playing { i.playing = true }
        autoPlayExpect[i.id] = CACurrentMediaTime()
        lastMove[i.id] = (i.position, CACurrentMediaTime() + 1.0)   // 2.5 s for the decoder to start
    }

    // MARK: On-air freeze watchdog
    // A clip that should be moving on air but isn't: (1) Auto Play was requested when it went live but it is
    // paused again 0.5 s later, (2) it is playing but its position hasn't moved for 1.5 s (stuck decoder).
    // Both are recovered automatically, shown in the message bar and kept in the incident recorder.
    // A clip the operator paused, or one that simply reached its end without Loop, is left alone, and so is one whose
    // file has nothing to move: a long still, or a picture that ends before its sound (holdsPicture).
    @ObservationIgnored private var autoPlayExpect: [UUID: CFTimeInterval] = [:]
    @ObservationIgnored private var lastMove: [UUID: (pos: Double, time: CFTimeInterval)] = [:]
    @ObservationIgnored private var freezeFixes: [UUID: CFTimeInterval] = [:]

    private func onAirMedia() -> [InputSource] {
        let roots = airRoots + below.values.map { $0 }
        var seen: Set<UUID> = [], out: [InputSource] = []
        for r in roots {
            guard let i = input(withID: r) else { continue }
            for x in [i] + layerSources(of: i.id) where x.supportsTransport && seen.insert(x.id).inserted { out.append(x) }
        }
        return out
    }

    private func checkOnAirFreeze() {
        let now = CACurrentMediaTime()
        let live = onAirMedia()
        let liveIDs = Set(live.map(\.id))
        autoPlayExpect = autoPlayExpect.filter { liveIDs.contains($0.key) && now - $0.value < 3 }
        lastMove = lastMove.filter { liveIDs.contains($0.key) }
        for i in live {
            // (1) Auto Play didn't take
            if let t = autoPlayExpect[i.id], now - t > 0.5 {
                autoPlayExpect[i.id] = nil
                // paused or ended since then: that was meant (a pause right after the cut, a very short clip)
                if !i.playing, i.pausedAt < t, (freezeFixes[i.id].map { now - $0 > 5 } ?? true) {
                    freezeFixes[i.id] = now
                    i.restart()
                    reportFreeze(i, L("자동 재생이 안 돼서 처음부터 다시 재생"))
                }
            }
            // (2) playing but not moving
            guard i.playing, i.duration > 0 else { lastMove[i.id] = nil; continue }
            let atEnd = !i.looping && i.position >= i.duration - 0.2
            // Slow motion (SetRate < 1) moves the playhead less per second, and the position is only
            // published in 0.05 s steps: scale the window by the rate so 0.25× isn't called frozen (3.0.1).
            let stuckLimit = Self.freezeWindow(rate: i.rate)
            if let m = lastMove[i.id], abs(m.pos - i.position) < 0.001 {
                if !atEnd, now - m.time > stuckLimit, i.holdsPicture {
                    lastMove[i.id] = (i.position, now)       // a still in the file, or its picture ends before its sound
                } else if !atEnd, now - m.time > stuckLimit, (freezeFixes[i.id].map { now - $0 > 5 } ?? true) {
                    freezeFixes[i.id] = now
                    lastMove[i.id] = (i.position, now)
                    i.seek(seconds: i.position)
                    reportFreeze(i, Lf("재생 위치가 %@초 동안 멈춰서 다시 재생", String(format: "%.1f", stuckLimit)))
                }
            } else {
                lastMove[i.id] = (i.position, now)
            }
        }
    }

    /// Seconds without playhead movement before a playing clip counts as frozen: 1.5 s at normal speed,
    /// longer in slow motion (1.5 s ÷ rate: 6 s at 0.25×, 30 s at the 0.05× floor).
    nonisolated static func freezeWindow(rate: Double) -> Double {
        let r = max(0.05, min(4, rate.isFinite && rate > 0 ? rate : 1))
        return r >= 1 ? 1.5 : 1.5 / r
    }

    private func reportFreeze(_ i: InputSource, _ what: String) {
        let msg = Lf("⚠︎ 출력 영상 멈춤 감지: %@. %@ — %@", "\(number(of: i))", i.name, what)
        lastMessage = msg
        blackbox.record(.frameDrop, msg)
    }

    // MARK: Auto Play / Auto Pause / Auto Restart

    /// `standing`: it was in the picture below a title until now (a MultiLayout does not animate in again).
    private func goLive(_ id: UUID?, overlay: Bool = false, triggers: Bool = true, standing: Bool = false) {
        guard let i = input(withID: id) else { return }
        let taken = takenTitles          // a trigger may switch again
        takenTitles = []
        releaseHolds(taken)
        if triggers { fireTriggers(i, overlay ? .overlayIn : .transitionIn) }
        startTransportIfAuto(i)
        if let t = i as? TitleInput { t.setOffAir(false) }   // full rate before the first on-air frame
        if !overlay, HyperDeckEngine.enabled { HyperDeckEngine.shared.goingLive(i.id) }   // linked deck rolls during the mix
        // [MultiLayout] on Program: animate in from what was there (a transition calls this before the swap)
        if !overlay, let ml = i as? MultiLayoutInput, !isBelow(i.id), !standing {       // (AUTO back to it while it is still below a title: it stands there)
            if afterBelow.contains(where: { $0.id == i.id }) { ml.restoreLive() }       // it left a moment ago: that was still to come
            let prev = programID == i.id ? programBefore : programID
            ml.enterAir(from: prev, seconds: layoutAutoSeconds, related: layoutRelatives(of: prev))
        }
        if !me2Air.contains(i.id), !taken.contains(i.id) { i.didGoLive() }      // on ME 2 already: its animation and countdown have started there
        // vMix behaviour: media placed in a layer follows its parent onto Program/overlay.
        for child in layerSources(of: i.id) { layerEnteredAir(child, taken: taken) }
    }

    private func leftLive(_ id: UUID?, overlay: Bool = false) {
        let waits = id.map(isBelow) ?? false        // still below a title that comes in
        // (one that stays there as long as the title does shows its whole scene at once)
        if !waits || id.map(staysBelow) == true, !overlay, let ml = input(withID: id) as? MultiLayoutInput, id != programID { ml.restoreLive() }   // off air: the whole scene again
        if let id = id, let i = input(withID: id) {
            let stillThere = overlay ? (0..<SwitcherEngine.overlayCount).contains { overlayOn[$0] && overlayIDs[$0] == id }
                                     : id == programID
            if !stillThere { fireTriggers(i, overlay ? .overlayOut : .transitionOut) }
        }
        guard let id = id else { return }
        guard waits else { return leftPicture(id) }
        let layers = layerSources(of: id).map(\.id)       // (it may be removed until then)
        whenOut(id, { [weak self] in
            guard let self else { return }
            if !overlay, let ml = self.input(withID: id) as? MultiLayoutInput, id != self.programID { ml.restoreLive() }
            self.leftPicture(id, layers: self.input(withID: id) == nil ? layers : Array(Set(layers).union(self.layerSources(of: id).map(\.id))))
        })
    }
    private func leftPicture(_ id: UUID, layers: [UUID]? = nil) {
        // Layer media leaves with its parent unless it is still on air elsewhere.
        for child in layers?.compactMap({ input(withID: $0) }) ?? layerSources(of: id) where !isOnAir(child.id) {
            onAirLayerIDs.remove(child.id)
            guard child.supportsTransport else { continue }
            if child.autoRestart { child.restart() }
            if child.autoPause { child.playing = false }
        }
        guard !isOnAir(id), let i = input(withID: id), i.supportsTransport else { return }
        if i.autoRestart { i.restart() }
        if i.autoPause { i.playing = false }
    }

    /// Pre-roll file audio before changing the program bus. Previously a CUT started
    /// playback and immediately switched video/audio weights; the mixer could consume
    /// the first decoder blocks while the source was still priming, creating a short
    /// silence or clipped audio at the transition.
    private func whenIncomingAudioIsReady(_ id: UUID?, then action: @escaping () -> Void) {
        pendingSwitchToken = UUID()
        let token = pendingSwitchToken
        guard let id, let input = input(withID: id), input.supportsTransport,
              input.autoPlay, input.hasAudio, input.audioParams.followsVideo else {
            action()
            return
        }
        input.setAudioMixHeld(true)
        goLive(id, triggers: false)            // the switch itself fires them (they ran twice: an overlay went on and off again)
        input.setAudioMixHeld(true)            // again: it may have been restarted just now, after the mixer let it go (SteadySource)
        audioWaitInput = id
        audioWaitToken = token                 // 2.9.6: a CUT / AUTO is waiting for its audio (takeDirect waits too)
        let deadline = CACurrentMediaTime() + 0.30
        let requiredFrames = 4_800 // 100 ms at the mixer's 48 kHz rate
        func poll() {
            guard self.pendingSwitchToken == token else {
                // a second CUT for the same input waits now: the hold is its own (let go, it read "runs already" and cut into silence)
                if self.audioWaitToken == nil || self.audioWaitToken == token || self.audioWaitInput != input.id { input.setAudioMixHeld(false) }
                if self.audioWaitToken == token { self.audioWaitToken = nil }
                return
            }
            // not held any more: its sound runs already, the mixer let it go
            if !input.audioMixHeld || input.audio.available >= requiredFrames || CACurrentMediaTime() >= deadline {
                input.setAudioMixHeld(false)
                if self.audioWaitToken == token { self.audioWaitToken = nil }
                action()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.005, execute: poll)
            }
        }
        DispatchQueue.main.async(execute: poll)
    }

    // MARK: Switching (main thread)

    /// An input set to "never on air" (a clock for the MultiView): refused for Preview, Program and overlays.
    func refusedOffAir(_ id: UUID?) -> Bool {
        guard let i = input(withID: id), i.neverOnAir else { return false }
        lastMessage = Lf("%@: 방송에 내보내지 않는 입력입니다 (MultiView·모니터 전용)", i.name)
        return true
    }

    /// A transition swaps the old Program into Preview. A "never on air" input that was still on Program
    /// (turned on while live) must not land in Preview, where the next take would put it back on air.
    private func dropOffAirPreview(_ id: UUID?) -> Bool {
        guard let i = input(withID: id), i.neverOnAir else { return false }
        withState { if $0.mes[0].previewID == id { $0.mes[0].previewID = nil } }
        return true
    }

    /// "Never on air" on / off. Turned on, the input leaves Preview (ME 1 and ME 2); Program is left alone (that would cut away
    /// live) — the next switch takes it off.
    func setNeverOnAir(_ input: InputSource, _ on: Bool) {
        input.neverOnAir = on
        guard on else { return }
        if case .some(.some(input.id)) = waitingPreview { waitingPreview = nil }
        if previewID == input.id { withState { $0.mes[0].previewID = nil }; previewID = nil; switchEvents.send() }
        if me2?.previewID == input.id { withState { $0.me2 { $0.previewID = nil } }; me2?.previewID = nil; switchEvents.send() }
    }

    func setPreview(_ id: UUID?) {
        if refusedOffAir(id) { return }
        if let t = input(withID: id) as? TitleInput { t.setOffAir(false) }
        if SwitchSafety.previewWaits, previewComingIn {
            waitingPreview = .some(id)
            lastMessage = L("Preview는 지금 전환이 끝나면 바뀝니다")
            return
        }
        waitingPreview = nil
        withState { $0.mes[0].previewID = id }
        previewID = id
        mirrorME2Preview()
        switchEvents.send()
    }

    /// Option "Preview chosen during a transition waits": the choice until ME 1's transition is done (nil = none waits).
    @ObservationIgnored private var waitingPreview: UUID??

    private var me1Mixing: Bool {
        var mixing = false
        withState { mixing = $0.mes[0].mixing }
        return mixing
    }

    /// ME 1's Preview is what goes on air right now: AUTO, T-bar, a stinger before its cut, or a switch that waits for its sound
    /// or for a MultiLayout box to grow.
    private var previewComingIn: Bool { me1Mixing || audioWaitToken != nil || layoutExitToken != nil }

    /// `replacing`: a new AUTO, stinger or T-bar move takes the choice, instead of a switch that has not started yet.
    private func applyWaitingPreview(replacing: Bool = false) {
        if replacing, waitingPreview != nil, !me1Mixing {
            cancelLayoutExit()
            pendingSwitchToken = UUID(); audioWaitToken = nil
        }
        guard let id = waitingPreview, !previewComingIn else { return }
        waitingPreview = nil
        setPreview(id)
    }

    /// Option "CUT and T-bar do nothing when Preview is empty".
    private func refusedEmpty(_ id: UUID?) -> Bool {
        guard SwitchSafety.emptyPreviewStays, input(withID: id) == nil else { return false }
        lastMessage = L("Preview가 비어 있어 전환하지 않음")
        return true
    }

    /// On take: Preview shows an input whose changes wait and that is on air only as an overlay / layer,
    /// not as Program. Then CUT / AUTO update that overlay and Program stays (nothing else to take).
    private func overlayUpdateOnly(_ id: UUID?) -> InputSource? {
        guard !changesDirectLive, let id, id != programID, let i = input(withID: id), i.hasHeld, me1Roots.contains(id) else { return nil }
        return i
    }

    /// CUT on ME 1. `both`: CUT both (ME 2 too, whatever it was doing). With ME 2, the incoming input's
    /// destination decides where it lands (an Only ME 2 input goes to ME 2 and ME 1 stays).
    func cut(both: Bool = false) {
        let incoming: UUID? = waitingPreview ?? previewID
        if refusedEmpty(incoming) { return }
        if !both, let i = overlayUpdateOnly(incoming) { i.applyHeld(); return }
        input(withID: incoming)?.applyHeld()
        let r = both ? SwitchRoute.both(destination(of: incoming)) : route(incoming, from: .me1)
        guard r.me1 else { me2Take(incoming, r, auto: nil); return }
        waitingPreview = nil
        afterLayoutExit(to: incoming) { [weak self] in
            self?.whenIncomingAudioIsReady(incoming) { [weak self] in self?.performCut(to: incoming, route: r) }
        }
    }

    @ObservationIgnored private var layoutExitToken: UUID?

    /// [MultiLayout] Program is a MultiLayout and `incoming` shows in one of its boxes: that box grows to
    /// full screen first (the other boxes go), then `action` switches. A second switch during it goes at once.
    /// AUTO: the MultiLayout's box grows to full screen *during* the transition (same time), CUT: first, then the cut.
    @ObservationIgnored private var layoutAutoSeconds: Double?

    /// Inputs a MultiLayout box may stand in for `id` when going on / off air: its original and the other
    /// virtual copies of it, its visible layers, and the inputs that have it as a visible layer.
    private func layoutRelatives(of id: UUID?) -> Set<UUID> {
        guard let i = input(withID: id) else { return [] }
        let root = (i as? VirtualInput)?.sourceID ?? i.id
        var s: Set<UUID> = [root]
        for x in inputs {
            if (x as? VirtualInput)?.sourceID == root { s.insert(x.id) }
            if x.layers.contains(where: { $0.visible && $0.inputID == i.id }) { s.insert(x.id) }
        }
        for l in i.layers where l.visible { if let c = l.inputID { s.insert(c) } }
        s.remove(i.id)
        return s
    }

    private func afterLayoutExit(to incoming: UUID?, seconds auto: Double? = nil, _ action: @escaping () -> Void) {
        if layoutExitToken != nil { cancelLayoutExit(); action(); return }
        if let auto {
            guard let ml = input(withID: programID) as? MultiLayoutInput, incoming != programID,
                  ml.exitAir(to: incoming, seconds: auto, related: layoutRelatives(of: incoming)) != nil else { action(); return }
            action()
            // the transition may not start after all: never leave the MultiLayout showing only the grown box
            DispatchQueue.main.asyncAfter(deadline: .now() + auto + 0.5) { [weak self, weak ml] in
                guard let self, let ml, self.programID == ml.id, !self.transitioning else { return }
                ml.restoreLive()
            }
            return
        }
        // a title the MultiLayout stays visible under (a lower third): its boxes stay as they are
        if let t = input(withID: incoming) as? TitleInput, t.document.cutIn == .over, t.document.template != .liveCaptions, t.leavesRoom { action(); return }
        guard let ml = input(withID: programID) as? MultiLayoutInput, incoming != programID,
              let d = ml.exitAir(to: incoming, related: layoutRelatives(of: incoming)), d > 0 else { action(); return }
        let token = UUID()
        layoutExitToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in
            guard let self, self.layoutExitToken == token else { return }
            self.layoutExitToken = nil
            action()
            // the switch may still not happen (Preview changed, audio wait replaced): never leave the
            // MultiLayout on Program showing only the grown box
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak ml] in
                guard let self, let ml, self.programID == ml.id, !self.transitioning else { return }
                ml.restoreLive()
            }
        }
    }

    /// Another switch (T-bar, stinger, FTB, a scene take) replaces a pending MultiLayout exit.
    func cancelLayoutExit() {
        guard layoutExitToken != nil else { return }
        layoutExitToken = nil
        (input(withID: programID) as? MultiLayoutInput)?.restoreLive()
    }

    private func performCut(to incoming: UUID?, route r: SwitchRoute) {
        let over = takeTitles(incoming, .cut, byCut: 0)
        let before = seenTitles()
        var newPgm: UUID?, newPvw: UUID?
        withState { s in
            s.mes[0].previewID = incoming
            s.mes[0].cut(over: over)
            newPgm = s.mes[0].programID
            newPvw = s.mes[0].previewID
        }
        let standing = newPgm.map(isBelow) ?? false
        noteBelow()
        cutAway(before)
        if dropOffAirPreview(newPvw) { newPvw = nil }
        if stingerActive != nil { programChangeHandled = true }    // the stinger's cut point must not goLive again
        let old = programID
        programID = newPgm
        previewID = newPvw
        goLive(newPgm, standing: standing)
        leftLive(old)
        transitioning = false
        tbar = 0
        me2Along(r, incoming: incoming, auto: nil)
        switchEvents.send()
    }

    func cutDirect(_ id: UUID) {
        if refusedOffAir(id) { return }
        let r = route(id, from: .me1)
        guard r.me1 else { me2Take(id, r, auto: nil); return }
        afterLayoutExit(to: id) { [weak self] in
            self?.whenIncomingAudioIsReady(id) { [weak self] in self?.performCutDirect(id, route: r) }
        }
    }

    private func performCutDirect(_ id: UUID, route r: SwitchRoute) {
        let over = takeTitles(id, .cut, byCut: 0)
        let before = seenTitles()
        withState { $0.mes[0].cutDirect(id, over: over) }
        let standing = isBelow(id)
        noteBelow()
        cutAway(before)
        if stingerActive != nil { programChangeHandled = true }
        let old = programID
        programID = id
        goLive(id, standing: standing)
        leftLive(old)
        transitioning = false
        tbar = 0
        me2Along(r, incoming: id, auto: nil)
        switchEvents.send()
    }

    /// 2.9.6 (#132): how `takeDirect` brings an input to Program.
    enum DirectTake: Equatable { case cut, transition(TransitionType), stinger(Int) }

    /// 2.9.6 (#132, Replay → Program): put `id` on Program with a cut, a transition or a stinger, without
    /// touching the operator's Preview for good. Transitions run Preview → Program, so Preview shows `id` while
    /// it runs and gets the operator's input back when it is done (unless the operator changed Preview meanwhile).
    /// Falls back to a cut when a transition / stinger / T-bar is already moving, the stinger has no media,
    /// or the input can't go through Preview.
    /// `onAir` runs once, when `id` starts going out: at the stinger's cut point (render thread, the tick
    /// Program switches), when a Mix/Wipe starts (main), or on the cut. The main-thread watcher below is only a
    /// safety net for it. The Replay uses it to start playback from a cued, paused first frame.
    func takeDirect(_ id: UUID, _ how: DirectTake, durationMs: Int, onAir: (() -> Void)? = nil) {
        let fire = OneShot(onAir)
        if refusedOffAir(id) || id == programID { fire.run(); return }
        // The operator's CUT / AUTO is waiting for its input's audio (up to 0.3 s): never cancel it (changing
        // Preview or Program now would). Let it go and finish, then cut to `id` with the notice.
        if audioWaitToken != nil {
            let start = CACurrentMediaTime()
            func poll() {
                let waiting = audioWaitToken != nil || transitioning || stingerActive != nil
                if waiting && CACurrentMediaTime() - start < 15 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: poll)
                    return
                }
                if !refusedOffAir(id), id != programID, input(withID: id) != nil {
                    lastMessage = L("다른 전환이 진행 중이라 컷으로 전환했습니다")
                    cutDirect(id)
                }
                fire.run()
            }
            DispatchQueue.main.async(execute: poll)
            return
        }
        if how == .cut { cutDirect(id); fire.run(); return }
        var busy = false
        withState { busy = $0.mes[0].transitionActive || $0.mes[0].stinger != nil || $0.mes[0].manualT != nil }
        busy = busy || transitioning || stingerActive != nil || tbar > 0.0001 || layoutExitToken != nil
            || directTakeTimer != nil || overlayUpdateOnly(id) != nil
        var noMedia = false
        if case .stinger(let slot) = how {
            noMedia = !stingers.indices.contains(slot - 1) || input(withID: stingers[slot - 1].inputID) == nil
                || stingers[slot - 1].inputID == id
        }
        guard !busy, !noMedia else {
            lastMessage = noMedia ? L("Stinger 미디어가 없어 컷으로 전환했습니다") : L("다른 전환이 진행 중이라 컷으로 전환했습니다")
            cutDirect(id)
            fire.run()
            return
        }
        let keep = previewID, from = programID
        setPreview(id)
        guard previewID == id else { cutDirect(id); fire.run(); return }
        switch how {
        case .cut: break
        case .transition(let type): autoTransition(type, durationMs: durationMs, onStart: { fire.run() })
        case .stinger(let slot):
            stateLock.lock(); stingerCutAction = { fire.run() }; stateLock.unlock()
            stinger(slot)
            if stingerActive == nil {                       // refused: no cut point will come
                stateLock.lock(); stingerCutAction = nil; stateLock.unlock()
            }
        }
        let start = CACurrentMediaTime()
        // Back to the operator's Preview: only while Preview still holds what this take left there
        // (`id` before the swap, the old Program after it); an operator's own Preview pick wins.
        func restore() {
            guard !transitioning, stingerActive == nil, waitingPreview == nil, previewID == id || previewID == from || previewID == nil else { return }
            setPreview(keep.flatMap { input(withID: $0) != nil ? $0 : nil })
        }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                let elapsed = CACurrentMediaTime() - start
                let moving = self.transitioning || self.stingerActive != nil
                var done = false
                if self.previewID != id && self.previewID != from && self.previewID != nil {
                    done = true                                         // the operator picked a Preview: leave it
                } else if self.programID == id && !moving {
                    fire.run(); restore(); done = true                  // taken
                } else if !moving && self.programID == from && elapsed > 1.0 {
                    // the transition never started (Preview changed during the audio wait, stinger refused): cut
                    let cutTo = self.previewID == id
                    restore()
                    if cutTo { self.cutDirect(id) }
                    fire.run()
                    done = true
                } else if !moving && self.programID != from && self.programID != id {
                    fire.run(); restore(); done = true                  // someone else took Program
                } else if elapsed > 40 {
                    fire.run(); restore(); done = true
                } else if self.programID == id {
                    fire.run()                                          // on air (safety net for the callbacks)
                }
                if done { t.invalidate(); self.directTakeTimer = nil }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        directTakeTimer = t
    }
    @ObservationIgnored private var directTakeTimer: Timer?
    /// Main. Set while a CUT / AUTO waits for its incoming audio (`whenIncomingAudioIsReady`).
    @ObservationIgnored private var audioWaitToken: UUID?
    @ObservationIgnored private var audioWaitInput: UUID?      // the input the latest wait is for
    /// stateLock. Run by the render thread on the tick a stinger reaches its cut point (`takeDirect`).
    @ObservationIgnored private var stingerCutAction: (() -> Void)?
    @ObservationIgnored private var stingerCutFired: (() -> Void)?   // render thread only

    /// A closure that runs at most once, from any thread.
    final class OneShot: @unchecked Sendable {
        private let lock = NSLock()
        private var action: (() -> Void)?
        init(_ action: (() -> Void)?) { self.action = action }
        func run() { lock.lock(); let a = action; action = nil; lock.unlock(); a?() }
    }

    func autoTransition(_ type: TransitionType, durationMs: Int, both: Bool = false, onStart: (() -> Void)? = nil) {
        let d = max(0.05, Double(durationMs) / 1000)
        if waitingPreview != nil { applyWaitingPreview(replacing: true) }
        guard stingerActive == nil, let incoming = previewID else { return }
        if let i = overlayUpdateOnly(incoming) { i.animateHeld(seconds: d); return }
        input(withID: incoming)?.animateHeld(seconds: d)         // in the picture already (Program too, ME 2): it slides, no jump
        let r = both ? SwitchRoute.both(destination(of: incoming)) : route(incoming, from: .me1)
        guard r.me1 else { me2Take(incoming, r, auto: (type, durationMs)); return }
        var alreadyTransitioning = false
        withState { alreadyTransitioning = $0.mes[0].transitionActive || $0.mes[0].stinger != nil }
        guard !alreadyTransitioning else { return }
        afterLayoutExit(to: incoming, seconds: d) { [weak self] in
        self?.whenIncomingAudioIsReady(incoming) { [weak self] in
            guard let self, self.previewID == incoming else { return }
            var started = false
            withState { started = $0.mes[0].previewID == incoming && !$0.mes[0].transitionActive && $0.mes[0].stinger == nil }
            guard started else { return }       // it can't start: then no title may start its In either
            started = false
            self.takeTitles(incoming)
            withState { s in
                guard s.mes[0].previewID == incoming else { return }
                started = s.mes[0].startAuto(type, seconds: d, now: CACurrentMediaTime())
            }
            guard started else { self.takenTitles = []; return }
            self.markLeavingTitles()
            self.layoutAutoSeconds = d          // a MultiLayout coming in moves with the transition
            self.transitioning = true
            self.goLive(incoming)
            self.layoutAutoSeconds = nil
            onStart?()
            guard self.transitioning else { return }        // one of its triggers cut meanwhile: that switch took ME 2 along
            self.me2Along(r, incoming: incoming, auto: (type, durationMs))
        }
        }
    }

    func transition(slot: Int) {
        let i = max(1, min(4, slot)) - 1
        autoTransition(transitionSlots[i].type, durationMs: transitionSlots[i].durationMs)
    }

    func quickPlay(_ id: UUID) {
        if id == programID || refusedOffAir(id) { return }
        setPreview(id)
        transition(slot: 1)
    }

    func setTBar(_ value: Double) {
        let v = Float(max(0, min(1, value)))
        // a fader that jitters at rest must not stop an AUTO, a stinger or a switch that waits for its sound
        var idle = MEState.tbarRests(v) && (audioWaitToken != nil || layoutExitToken != nil)
        var moving = false
        withState {
            moving = $0.mes[0].manualT != nil
            idle = $0.mes[0].ignoresTBar(v) || (idle && !moving)
        }
        if idle { return }
        if tbarHeld {       // its input was removed halfway: nothing comes in until the fader has been at an end (or a new drag starts)
            tbarHeld = v >= 0.05 && v < 0.999
            if tbarHeld || v >= 0.999 { tbar = 0; return }
        }
        if v > 0.001, !moving, waitingPreview != nil { applyWaitingPreview(replacing: true) }
        if v > 0.001, !moving, refusedEmpty(previewID) { tbar = 0; return }
        cancelLayoutExit()
        tbar = Double(v)
        var completed = false
        var began = false
        let type = transitionSlots[max(0, min(3, autoSlot))].type
        if me2 != nil, destination(of: previewID) == .me2Only, v > 0.001 {
            lastMessage = L("ME 2 전용 입력: T-bar로 ME 1에 올리지 않음")
            tbar = 0
            return
        }
        if !moving, v > 0.001, v < 0.999 { takeTitles(previewID) }
        let before = seenTitles()
        withState { s in
            if v >= 0.999 {
                if s.mes[0].manualT != nil {
                    let old = s.mes[0].programID
                    s.mes[0].programID = s.mes[0].previewID
                    s.mes[0].previewID = old
                    s.mes[0].under = nil
                    completed = true
                }
                s.mes[0].manualT = nil
                s.mes[0].transitionActive = false
            } else if v <= 0.001 {
                s.mes[0].manualT = nil
                s.mes[0].transitionActive = false
            } else {
                began = s.mes[0].manualT == nil
                s.mes[0].transition = type
                s.mes[0].manualT = v
                s.mes[0].transitionActive = true
            }
        }
        cutAway(before)
        transitioning = v > 0.001 && v < 0.999
        if began { goLive(previewID) }          // its triggers may cut: that ends the mix
        if completed {
            let old = programID
            syncSwitchState()
            input(withID: programID)?.applyHeld()
            leftLive(old)
            tbar = 0
            me2Along(route(programID, from: .me1), incoming: programID, auto: nil)
        }
    }
    @ObservationIgnored private var tbarHeld = false

    // Stingers (1-based)

    func stinger(_ slot: Int) {
        cancelLayoutExit()
        if waitingPreview != nil, stingers.indices.contains(slot - 1), input(withID: stingers[slot - 1].inputID) != nil {
            applyWaitingPreview(replacing: true)
        }
        guard stingers.indices.contains(slot - 1), let sid = stingers[slot - 1].inputID, let s = input(withID: sid), previewID != nil else {
            lastMessage = Lf("Stinger %@: 미디어 입력이 지정되지 않음", "\(slot)")
            return
        }
        let r = route(previewID, from: .me1)
        guard r.me1 else { me2Take(previewID, r, auto: nil); return }        // (waiting changes go on at the cut, under the stinger)
        if me2StingerRestoreLoop?.0 == sid { lastMessage = L("Stinger 입력이 ME 2에서 재생 중"); return }
        // the stinger restarts and then stops its clip: never one the audience watches on ME 2 (as ME 2's stinger checks ME 1)
        var onME2 = false
        withState { onME2 = $0.mes.count > 1 && $0.mes[1].isOnAir(sid) }
        if onME2 { lastMessage = L("Stinger: 이 클립은 ME 2에 나가는 중"); return }
        var ok = false
        withState { st in
            guard st.mes[0].stinger == nil, !st.mes[0].transitionActive else { return }
            let cfg = stingers[slot - 1]
            st.mes[0].stinger = StingerState(slot: slot, id: sid, start: CACurrentMediaTime(), cutMs: cfg.cutPointMs, audio: cfg.audio,
                                      level: powf(10, max(-60, min(0, cfg.levelDB)) / 20), duck: cfg.duckProgram)
            ok = true
        }
        guard ok else { return }
        // A CUT that still waits for its sound (up to 0.3 s) gives way, as it does to AUTO: it went off inside the stinger, which then
        // brought nothing. Its clip runs on.
        if audioWaitToken != nil { pendingSwitchToken = UUID(); audioWaitToken = nil }
        // A looping stinger never reached its end: it stayed on top of Program for 30 s and kept
        // playing afterwards. Play it once, then stop it (2.3.5).
        stingerRestoreLoop = (sid, s.looping)
        if s.looping { s.looping = false }
        s.video.clear()
        s.restart()
        s.playing = true
        stingerActive = slot
        transitioning = true
        takeTitlesAtStingerCut(me: 0)
        if r.me2, let p = me2 { me2Along(r, incoming: previewID, auto: (p.transition.type, p.transition.durationMs)) }
    }

    /// 2.9.4 v2 (Stinger settings › "Play in Preview"): the stinger's clip from the start on Preview, never on air.
    @discardableResult
    func previewStinger(_ slot: Int) -> String? {
        guard stingers.indices.contains(slot - 1), let sid = stingers[slot - 1].inputID, let s = input(withID: sid) else {
            return Lf("Stinger %@: 미디어 입력이 지정되지 않음", "\(slot)")
        }
        guard stingerActive == nil, !isOnAir(sid) else { return L("Stinger 미디어가 지금 방송에 나가고 있어 재생하지 않음") }
        guard !transitioning, tbar <= 0.0001 || tbar >= 0.9999 else { return L("전환 중에는 재생하지 않음") }
        let before = previewID
        setPreview(sid)
        s.restart()
        s.playing = true
        // Preview goes back to what it was when the clip ends (unless the operator changed Preview meanwhile)
        stingerPreviewTimer?.invalidate()
        let start = CACurrentMediaTime()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self, weak s] t in
            MainActor.assumeIsolated {
                guard let self, let s else { t.invalidate(); return }
                let elapsed = CACurrentMediaTime() - start
                let ended = elapsed > 0.5 && (!s.playing || (s.duration > 0 && s.position >= s.duration - 0.05)) || elapsed > 30
                guard ended else { return }
                t.invalidate(); self.stingerPreviewTimer = nil
                if self.previewID == sid, !self.transitioning, !self.isOnAir(sid) {
                    s.playing = false
                    self.setPreview(before)
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        stingerPreviewTimer = t
        return nil
    }
    @ObservationIgnored private var stingerPreviewTimer: Timer?

    @ObservationIgnored private var stingerRestoreLoop: (UUID, Bool)?
    @ObservationIgnored fileprivate var me2StingerRestoreLoop: (UUID, Bool)?
    @ObservationIgnored fileprivate var me2StingerStoppedAt: CFTimeInterval?
    @ObservationIgnored fileprivate var me2StingerCutSynced = false
    @ObservationIgnored private var stingerStoppedAt: CFTimeInterval?
    private func finishStinger() {
        withState { $0.mes[0].stinger = nil }
        stateLock.lock(); let pending = stingerCutAction; stingerCutAction = nil; stateLock.unlock()
        pending?()
        stingerActive = nil
        transitioning = false
        if let (id, loop) = stingerRestoreLoop, let s = input(withID: id) {
            if s.supportsTransport { s.playing = false }
            if s.looping != loop { s.looping = loop }
        }
        stingerRestoreLoop = nil
        stingerStoppedAt = nil
    }

    // Overlay channels (1-based)

    func toggleOverlay(_ channel: Int, _ id: UUID) {
        let c = channel - 1
        guard (0..<SwitcherEngine.overlayCount).contains(c) else { return }
        // Only ME 2 input: the key toggles it on ME 2's overlay (it never goes on ME 1)
        if let p = me2, destination(of: id) == .me2Only, c < MEPanel.overlayCount, p.overlayOn[c], p.overlayIDs[c] == id {
            me2OverlayOut(channel); return
        }
        if overlayOn[c] && overlayIDs[c] == id { overlayOut(channel) } else { overlayIn(channel, id) }
    }

    /// Toggle the input remembered by this channel; changing Preview never reassigns it.
    func toggleOverlayChannel(_ channel: Int) {
        let c = channel - 1
        guard (0..<SwitcherEngine.overlayCount).contains(c), let id = overlayIDs[c], input(withID: id) != nil else { return }
        if overlayOn[c] { overlayOut(channel) } else { overlayIn(channel, id) }
    }

    func overlayIn(_ channel: Int, _ id: UUID) {
        if refusedOffAir(id) { return }
        let c = channel - 1
        guard (0..<SwitcherEngine.overlayCount).contains(c) else { return }
        input(withID: id)?.applyHeld()
        // Only ME 2 input (a commercial): an ME 1 overlay key puts it on ME 2's overlay only
        if me2 != nil, destination(of: id) == .me2Only {
            if channel <= MEPanel.overlayCount { me2OverlayIn(channel, id) }
            else { lastMessage = L("ME 2 전용 입력: ME 1 오버레이에 올리지 않음") }
            return
        }
        let replaced = overlayOn[c] && overlayIDs[c] != id ? overlayIDs[c] : nil
        if waitsForOut(OverlaySlot(bank: .me1, c: c), id, then: { [weak self] in self?.overlayIn(channel, id) }) {
            overlayIDs[c] = id
            overlayOn[c] = true
            overlayOnSince[c] = CACurrentMediaTime()
            if let r = replaced { leftLive(r, overlay: true) }
            switchEvents.send()
            return
        }
        takeTitles(id)
        withState { $0.mes[0].overlayIn(c, id) }
        overlayIDs[c] = id
        overlayOn[c] = true
        overlayOnSince[c] = CACurrentMediaTime()
        goLive(id, overlay: true)
        if let r = replaced { leftLive(r, overlay: true) }
        me2MirrorOverlay(channel, id)
        switchEvents.send()
    }

    /// Right-click on a tile's overlay key: remember `id` on the channel without putting it on air (the channel's own
    /// key, a shortcut or Companion then takes it in). Not while the channel is on air: that would change the picture.
    func assignOverlay(_ channel: Int, _ id: UUID) {
        let c = channel - 1
        guard (0..<SwitcherEngine.overlayCount).contains(c), !overlayOn[c], input(withID: id) != nil else { return }
        overlayIDs[c] = id          // overlayIn puts it in the render state when the channel goes on
        me2MirrorOverlay(channel, id)
        switchEvents.send()
    }

    /// Right-click box menus: is this MultiLayout on air (directly or inside something on air) right now?
    func multiLayoutBoxMenuOnAir(_ id: UUID) -> Bool { isOnAir(id) }

    /// A right-click box menu picked an input. The menu was shown for the MultiLayout on Preview, `shownOnAir` = its
    /// on-air state then. A CUT / AUTO / overlay key while the menu was open (now on Program, or no longer on Preview)
    /// refuses the pick, so a box the operator meant for Preview never changes on air by surprise.
    func chooseMultiLayoutBox(_ m: MultiLayoutInput, _ id: UUID?, box k: Int, shownOnAir: Bool) {
        guard previewID == m.id, isOnAir(m.id) == shownOnAir else {
            lastMessage = L("MultiLayout 상태가 바뀌어 상자를 바꾸지 않았습니다. 다시 선택하세요")
            return
        }
        m.chooseInput(id, box: k)
    }

    func overlayOut(_ channel: Int) {
        let c = channel - 1
        guard (0..<SwitcherEngine.overlayCount).contains(c) else { return }
        let slot = OverlaySlot(bank: .me1, c: c)
        if overlayWaits.removeValue(forKey: slot) != nil {        // it never came in
            overlayOn[c] = false
            switchEvents.send()
            return
        }
        guard overlayOn[c] else { return }        // on its way out already (at once: overlayOffImmediate)
        leaveOverlay(slot)
        overlayOn[c] = false
        leftLive(overlayIDs[c], overlay: true)
        switchEvents.send()
    }

    /// Immediate removal without fade (OverlayInputNOff).
    func overlayOffImmediate(_ channel: Int) {
        let c = channel - 1
        guard (0..<SwitcherEngine.overlayCount).contains(c) else { return }
        let before = seenTitles()
        withState { s in
            s.mes[0].overlays[c].target = 0
            s.mes[0].overlays[c].alpha = 0
            s.mes[0].overlays[c].hold = 0
        }
        cutAway(before)
        let was = overlayOn[c] && overlayWaits[OverlaySlot(bank: .me1, c: c)] == nil
        overlayWaits[OverlaySlot(bank: .me1, c: c)] = nil
        goingOut[OverlaySlot(bank: .me1, c: c)] = nil
        overlayOn[c] = false
        if was { leftLive(overlayIDs[c], overlay: true) }
        switchEvents.send()
    }

    // MARK: Titles on overlays: their In starts before the layer shows, their Out ends before it leaves

    enum OverlayBank { case me1, me2, master }
    struct OverlaySlot: Hashable { var bank: OverlayBank, c: Int }

    /// Titles whose In was started for the switch that is being made (`goLive` must not start it again).
    @ObservationIgnored fileprivate var takenTitles: Set<UUID> = []
    /// The same for a running stinger's cut, per ME.
    @ObservationIgnored fileprivate var stingerTaken: [Int: Set<UUID>] = [:]
    /// Titles whose In began without the main thread (it was busy at the stinger's cut).
    @ObservationIgnored fileprivate var stingerAlone: [Int: TitlesAlone] = [:]
    /// Channels where the next input waits until the title before it is out.
    @ObservationIgnored fileprivate var overlayWaits: [OverlaySlot: UUID] = [:]
    @ObservationIgnored private var titlesOnAir: Set<UUID> = []
    /// Titles playing their Out: still in the picture, so their tally stays red (the overlay key is off already).
    fileprivate var goingOut: [OverlaySlot: UUID] = [:]

    /// ME 1's channel: the key is on, but its input waits until the title before it is out.
    func overlayWaiting(_ channel: Int) -> Bool { waits(.me1, channel - 1) }
    /// Still leaving on another channel than this one (ME 1's or ME 2's).
    func leavesElsewhere(_ id: UUID, overlay channel: Int) -> Bool {
        seenIDs(except: [OverlaySlot(bank: .me1, c: channel - 1), OverlaySlot(bank: .me2, c: channel - 1)]).contains(id)
    }

    fileprivate func waits(_ b: OverlayBank, _ c: Int) -> Bool {
        !overlayWaits.isEmpty && overlayWaits[OverlaySlot(bank: b, c: c)] != nil
    }

    private func editOverlay(_ s: OverlaySlot, _ body: (inout OverlayState, OverlaySettings) -> Void) {
        withState { st in
            switch s.bank {
            case .me1:
                let os = st.mes[0].overlaySettings[s.c]
                body(&st.mes[0].overlays[s.c], os)
            case .me2:
                st.me2 { m in
                    let os = m.overlaySettings[s.c]
                    body(&m.overlays[s.c], os)
                }
            case .master:
                let os = st.master.overlaySettings[s.c]
                body(&st.master.overlays[s.c], os)
            }
        }
    }
    fileprivate func overlayNow(_ s: OverlaySlot) -> OverlayState {
        var o = OverlayState()
        editOverlay(s) { a, _ in o = a }
        return o
    }
    private func overlayLeft(_ s: OverlaySlot) -> Double {
        var left = 0.0
        editOverlay(s) { a, os in left = a.left(os) }
        return left
    }
    /// ms until ME 1's channel is out of the picture (0 = it is, or it is on).
    func overlayLeftMs(_ channel: Int) -> Int {
        guard (1...SwitcherEngine.overlayCount).contains(channel) else { return 0 }
        return Int((overlayLeft(OverlaySlot(bank: .me1, c: channel - 1)) * 1000).rounded(.up))
    }

    /// Overlays that are off but still in the picture (fading, or their title plays its Out).
    private func leavingOverlays() -> [UUID] {
        var ids: [UUID] = []
        withState { s in
            for o in s.mes.flatMap(\.overlays) + s.master.overlays where o.alpha > 0 && o.target == 0 { if let id = o.id { ids.append(id) } }
            for m in s.mes { if let u = m.under { ids.append(u.id) } }
        }
        return ids
    }

    /// Everything in a picture right now, with its layers, as the render thread has it: Program, a Preview that is coming in, overlays
    /// until they are really gone. `except`: not counting these overlays.
    private func seenIDs(except: Set<OverlaySlot> = []) -> Set<UUID> {
        var roots: [UUID?] = []
        withState { s in
            for (k, m) in s.mes.enumerated() {
                roots.append(m.programID)
                if m.transitionActive { roots.append(m.previewID) }
                roots.append(m.under?.id)
                for (c, o) in m.overlays.enumerated() where (o.alpha > 0 || o.target > 0) && !except.contains(OverlaySlot(bank: k == 0 ? .me1 : .me2, c: c)) {
                    roots.append(o.id)
                }
            }
            for (c, o) in s.master.overlays.enumerated() where (o.alpha > 0 || o.target > 0) && !except.contains(OverlaySlot(bank: .master, c: c)) { roots.append(o.id) }
        }
        return withLayers(roots)
    }
    private func withLayers(_ roots: [UUID?]) -> Set<UUID> {
        var ids: Set<UUID> = []
        for r in roots { if let r, ids.insert(r).inserted { for c in layerSources(of: r) { ids.insert(c.id) } } }
        return ids
    }
    /// Inputs a running output, the full screen output or a display takes directly, with their layers.
    private func directIDs() -> Set<UUID> {
        withLayers(takenSources().map { if case .input(let id) = $0 { return id } else { return nil } })
    }
    /// For many titles at once: all that `isSeen` is true for, and what is taken directly.
    func allSeen() -> Set<UUID> { seenIDs().union(withLayers(airRoots)) }
    func allTakenDirectly() -> Set<UUID> { directIDs() }

    /// Before a switch puts `id` into the picture: its title (and those in its layers) starts its In now, so the complete or the last title
    /// is never seen first. A title that is in the picture already stays as it is; one that is leaving comes back from where it is.
    /// A title with the overlay setting off does as in 3.0.4: every new IN plays its In again (`how`: ME 2 never did on one that is on air).
    /// `byCut`: CUT on that ME, so the title's own "when cut" setting counts. Returns until when the picture before stays below it.
    @discardableResult
    fileprivate func takeTitles(_ id: UUID?, _ how: TitleTake = .overlay, alone: Set<UUID> = [], byCut me: Int? = nil) -> CFTimeInterval? {
        takenTitles = []
        guard let i = input(withID: id) else { return nil }
        let titles = ([i] + layerSources(of: i.id)).compactMap { $0 as? TitleInput }
        guard !titles.isEmpty else { return nil }
        var over: CFTimeInterval?
        let seen = seenIDs(), deadline = DispatchTime.now() + 0.04
        let stay = onAirLayerIDs.union((how == .cut ? Array(airRoots.dropFirst()) : airRoots).compactMap { $0 })
        let mixing = transitioning && stingerActive == nil ? withLayers([previewID]) : []       // ME 2 along with ME 1's AUTO
        for t in titles {
            if alone.contains(t.id) { cutTitles[t.id] = nil; takenTitles.insert(t.id); continue }     // its In is running already
            let live = isOnAir(t.id) || mixing.contains(t.id)
            t.setOffAir(false)
            if !live { dataSources.takeHeld(t.id) }
            let fresh: Bool
            if !seen.contains(t.id) { fresh = true }
            else if t.document.outWithOverlay { fresh = !t.comeBack() }
            else if how == .me2 { fresh = !live }
            else { fresh = t === i ? !me2Air.contains(t.id) : !stay.contains(t.id) }
            if fresh {
                var cutIn = TitleCutIn.play
                if let me, t === i, t.document.template != .liveCaptions { cutIn = t.document.cutIn }
                if cutIn == .over, !canStayUnder(me ?? 0, t.id) {        // nothing (or only half a picture) to come in over
                    cutIn = .complete
                    if t.leavesRoom { over = .infinity }        // a full-screen title that is still coming in goes on below it
                }
                t.goLive(until: deadline, complete: cutIn == .complete)
                // (a few frames more: the title's last step is drawn after its time)
                if cutIn == .over { over = t.leavesRoom ? .infinity : CACurrentMediaTime() + min(60, TitleTimeline.covers(t.document)) + 3 * format.frameDuration }
            } else {
                t.stays()
                // it comes in on the other ME already (CUT on both): this one's picture stays as long
                if let me, t === i, t.document.cutIn == .over, canStayUnder(me, t.id) {
                    withState { s in for (k, m) in s.mes.enumerated() where k != me && m.programID == t.id { if let u = m.under { over = u.end } } }
                    if t.leavesRoom { over = .infinity }        // also one that was an overlay a moment ago
                }
            }
            t.setOnAir(true)
            cutTitles[t.id] = nil
            takenTitles.insert(t.id)
        }
        return over
    }
    private func canStayUnder(_ me: Int, _ title: UUID) -> Bool {
        var ok = false
        withState { s in if s.mes.indices.contains(me) { ok = s.mes[me].under.map(\.stays) ?? true && s.mes[me].programID != nil && s.mes[me].programID != title } }
        return ok
    }

    /// The main thread's copy of MEState.under (ME → input): left Program, but still in the picture below a title that comes in over it.
    @ObservationIgnored private var below: [Int: UUID] = [:]
    /// What waits until that input is out of the picture: its pause or restart, its Video Cue, its HyperDeck.
    @ObservationIgnored private var afterBelow: [(id: UUID, ids: Set<UUID>, action: () -> Void)] = []
    private func whenOut(_ id: UUID, _ action: @escaping () -> Void) { afterBelow.append((id, withLayers([id]), action)) }
    @ObservationIgnored private var belowLook = 0
    private func isBelow(_ id: UUID) -> Bool { below.values.contains(id) }
    private func staysBelow(_ id: UUID) -> Bool { var r = false; withState { s in r = s.mes.contains { $0.under?.id == id && $0.under?.stays == true } }; return r }
    /// On the way back into a picture, with layers: mixing in, waiting for its sound, or cut in by a stinger (on the render
    /// thread) before this thread's Program follows. What waits for them is decided when that is over.
    private func comingIn() -> Set<UUID> {
        var p1: UUID?, p2: UUID?
        withState { s in p1 = s.mes[0].programID; if s.mes.count > 1 { p2 = s.mes[1].programID } }
        return withLayers([transitioning && stingerActive == nil ? previewID : nil, me2Mixing ? me2?.previewID : nil,
                           audioWaitToken != nil ? audioWaitInput : nil, p1 != programID ? p1 : nil,
                           me2 != nil && p2 != me2?.programID ? p2 : nil])
    }
    /// After a CUT in the state, before the main thread's Program changes. Nothing to do without such a title.
    private func noteBelow() {
        if readBelow() != nil || !afterBelow.isEmpty { DispatchQueue.main.async { [weak self] in self?.endBelow() } }
    }
    /// Seconds until the next one is out of the picture; nil = there is none.
    private func readBelow() -> Double? {
        var now: [Int: UUID] = [:], next: Double?
        let t = CACurrentMediaTime()
        withState { s in
            for (k, m) in s.mes.enumerated() { if let u = m.under, u.gone > t { now[k] = u.id; next = min(next ?? .infinity, u.gone - t) } }
        }
        if now != below {
            below = now
            if let b = belowBackup, now[0] != b.now { belowBackup = nil }        // switched away from it: nothing goes back by itself
            refreshTileTallies()
            ARFollowEngine.shared.below = now[0]
        }
        return next
    }
    private func endBelow() {
        let before = below, next = readBelow()
        if before != below { switchEvents.send() }
        guard next != nil || !afterBelow.isEmpty else { return }
        let coming = comingIn()
        var ready: [() -> Void] = []
        afterBelow.removeAll { w in
            guard !isBelow(w.id), w.ids.isDisjoint(with: coming) else { return false }
            ready.append(w.action)
            return true
        }
        for action in ready { action() }
        // (looked at every 0.2 s: a transition, a stinger or a removed title can end it sooner)
        guard next != nil || !afterBelow.isEmpty else { return }
        belowLook += 1
        let look = belowLook        // one timer, however many CUTs
        DispatchQueue.main.asyncAfter(deadline: .now() + min(0.2, (next ?? 0.1) + 2 * format.frameDuration)) { [weak self] in if let self, self.belowLook == look { self.endBelow() } }
    }
    enum TitleTake { case cut, overlay, me2 }

    /// A layer or box of `parent` is about to show these inputs: a title that was not in the picture starts its In first.
    private func layersEnter(_ parent: InputSource, _ ids: [UUID]) {
        guard Thread.isMainThread else { return }
        let titles = ids.flatMap { id in [input(withID: id)].compactMap { $0 } + layerSources(of: id) }.compactMap { $0 as? TitleInput }
        guard !titles.isEmpty else { return }
        let seen = seenIDs(), deadline = DispatchTime.now() + 0.04
        guard seen.contains(parent.id) else { return }
        var done: Set<UUID> = []
        for t in titles where !seen.contains(t.id) && !onAirLayerIDs.contains(t.id) && done.insert(t.id).inserted {
            dataSources.takeHeld(t.id)
            t.setOffAir(false)
            t.goLive(until: deadline)
            t.setOnAir(true)
            cutTitles[t.id] = nil
            onAirLayerIDs.insert(t.id)      // syncOnAirLayers must not start it again
        }
    }

    /// After that switch: another overlay these titles were leaving fades out now (their Out was turned round, it can't wait for its end).
    fileprivate func releaseHolds(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        func release(_ o: inout OverlayState) { if o.target == 0, o.hold > 0, let id = o.id, ids.contains(id) { o.hold = 0 } }
        withState { s in
            for k in s.mes.indices { for c in s.mes[k].overlays.indices { release(&s.mes[k].overlays[c]) } }
            for c in s.master.overlays.indices { release(&s.master.overlays[c]) }
        }
    }

    /// The same for the input a stinger brings in: a moment before its cut point, when the clip covers Program.
    /// `work` at `time` (CACurrentMediaTime). asyncAfter may come late by a part of the wait: 49 ms after 1 s, 99 ms after 2 s
    /// (measured), behind the cut; a strict timer came within 0.3 ms.
    private static func strictly(at time: CFTimeInterval, on queue: DispatchQueue, _ work: @escaping () -> Void) {
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        t.schedule(deadline: .now() + max(0, time - CACurrentMediaTime()), leeway: .nanoseconds(0))
        t.setEventHandler { t.cancel(); work() }        // (holds itself until then)
        t.resume()
    }
    fileprivate func takeTitlesAtStingerCut(me k: Int) {
        stingerTaken[k] = nil; stingerAlone[k] = nil
        var sg: StingerState?, next: UUID?
        withState { s in if s.mes.indices.contains(k) { sg = s.mes[k].stinger; next = s.mes[k].previewID } }
        guard let sg else { return }
        markLeavingTitles()
        // The cut is the render thread's. If this thread is busy just then, the finished title stood in the picture until it was free
        // and only then came in: a last look 8 ms before the cut starts the In without it.
        let seen = seenIDs(), alone = TitlesAlone()
        struct Waiting { weak var title: TitleInput?; let ins: Int }
        let titles = ([input(withID: next)].compactMap { $0 } + layerSources(of: next)).compactMap { $0 as? TitleInput }
            .filter { !seen.contains($0.id) }.map { Waiting(title: $0, ins: $0.ins) }
        let cut = sg.start + Double(sg.cutMs) / 1000
        if !titles.isEmpty {
            stingerAlone[k] = alone
            Self.strictly(at: cut - 0.008, on: .global(qos: .userInteractive)) { [weak self] in
                var same = false
                self?.withState { s in
                    if s.mes.indices.contains(k), let now = s.mes[k].stinger { same = now.start == sg.start && !now.cutDone && s.mes[k].previewID == next }
                }
                guard same else { return }
                let deadline = DispatchTime.now() + 0.006
                for w in titles { if let t = w.title, t.goLiveAlone(since: w.ins, until: deadline) { alone.add(t.id) } }
            }
        }
        Self.strictly(at: cut - 0.02, on: .main) { [weak self] in
            guard let self else { return }
            var incoming: UUID?
            self.withState { s in
                if s.mes.indices.contains(k), let now = s.mes[k].stinger, now.start == sg.start, !now.cutDone { incoming = s.mes[k].previewID }
            }
            let gone = alone.ids
            for w in titles { if let t = w.title, gone.contains(t.id) { self.dataSources.takeHeld(t.id); t.wentLiveAlone() } }
            guard let incoming else { return }
            self.takeTitles(incoming, k == 0 ? .cut : .me2, alone: gone)
            self.stingerTaken[k] = self.takenTitles
            self.takenTitles = []
        }
    }

    /// OUT for one overlay. A title with "play Out when its overlay goes out" plays its Out first, unless it is in the picture elsewhere too
    /// (it would leave there as well): then, and for everything else, the channel's effect takes it out as before.
    fileprivate func leaveOverlay(_ s: OverlaySlot) {
        let o = overlayNow(s)
        var out = (seconds: 0.0, clears: false)
        if o.alpha > 0, let id = o.id, let i = input(withID: id) {
            let titles = ([i] + layerSources(of: id)).compactMap { $0 as? TitleInput }
            let elsewhere = titles.isEmpty ? [] : seenIDs(except: [s]).union(directIDs())
            if let t = i as? TitleInput, t.document.outWithOverlay, !elsewhere.contains(id) { out = t.playOut() }
            goingOut[s] = out.seconds > 0 ? id : nil
        }
        editOverlay(s) { a, _ in a.leave(out: out, frameDuration: format.frameDuration) }
        markLeavingTitles()
    }

    /// Titles that are in the picture but on their way out (an overlay going out, the outgoing side of an AUTO, T-bar or stinger, also
    /// as a layer or box of it): what is written from now on waits, so the next name does not show in the mix. A title that stays
    /// somewhere, or stays after all (T-bar back to 0), takes it as a normal live change.
    private func markLeavingTitles() {
        let titles = inputs.compactMap { $0 as? TitleInput }
        guard !titles.isEmpty else { return }
        let seen = seenIDs(), stay = stayingIDs()
        for t in titles where cutTitles[t.id] == nil { if seen.contains(t.id) && !stay.contains(t.id) { t.leaves() } else { t.stays() } }
    }
    private func stayingIDs() -> Set<UUID> {
        var roots: [UUID?] = []
        withState { s in roots = s.mes.flatMap(\.staying) + s.master.overlays.map { $0.target > 0 ? $0.id : nil } }
        return withLayers(roots).union(directIDs())
    }

    /// Titles taken out of the picture at once (CUT), and when: the frame being drawn at that moment may still show them, so their
    /// new text waits two frames more.
    @ObservationIgnored fileprivate var cutTitles: [UUID: CFTimeInterval] = [:]
    /// Around a cut: the titles in the picture before it …
    fileprivate func seenTitles() -> [TitleInput] {
        let titles = inputs.compactMap { $0 as? TitleInput }
        guard !titles.isEmpty else { return [] }
        let seen = seenIDs()
        return titles.filter { seen.contains($0.id) }
    }
    /// … and after it.
    fileprivate func cutAway(_ before: [TitleInput]) {
        guard !before.isEmpty else { return }
        let still = seenIDs().union(directIDs())
        for t in before where !still.contains(t.id) { t.leaves(); cutTitles[t.id] = CACurrentMediaTime() }
        markLeavingTitles()
    }

    /// Another input for a channel whose title has that setting: the title leaves first (its Out, or the channel's fade), then `go` keys the
    /// new one in. False = nothing to wait for (any other input: replaced at once, as before).
    fileprivate func waitsForOut(_ s: OverlaySlot, _ id: UUID, then go: @escaping () -> Void) -> Bool {
        overlayWaits[s] = nil
        let o = overlayNow(s)
        guard o.alpha > 0, let old = o.id, old != id, (input(withID: old) as? TitleInput)?.document.outWithOverlay == true else { return false }
        if o.target > 0 { leaveOverlay(s) }
        let left = overlayLeft(s)
        guard left > 0 else { return false }
        let token = UUID()
        overlayWaits[s] = token
        func check(_ after: Double) {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
                guard let self, self.overlayWaits[s] == token else { return }
                if self.overlayNow(s).alpha > 0 { check(0.01); return }
                self.overlayWaits[s] = nil
                if self.input(withID: id) != nil { go() }
                if self.overlayNow(s).target == 0 { self.showOff(s) }      // refused or removed meanwhile: the key goes off
            }
        }
        check(left)
        return true
    }

    private func showOff(_ s: OverlaySlot) {
        switch s.bank {
        case .me1: overlayOn[s.c] = false
        case .me2: me2?.overlayOn[s.c] = false
        case .master: master.overlayOn[s.c] = false
        }
        switchEvents.send()
    }

    /// Main thread, every media tick: titles that just left every picture are complete again for Preview, and changes that waited for an
    /// overlay to be gone are applied.
    private func syncTitlesOnAir() {
        // (one that is mixing in slides or waits for the end of the T-bar)
        for i in inputs where i.hasHeld && !isAirRoot(i.id) && !mixingIn(i.id) { i.applyHeld() }
        if !goingOut.isEmpty {
            let still = goingOut.filter { s, id in let o = overlayNow(s); return o.id == id && o.alpha > 0 && o.target == 0 }
            if still != goingOut { goingOut = still; switchEvents.send() }
        }
        let titles = inputs.compactMap { $0 as? TitleInput }
        guard !titles.isEmpty else { titlesOnAir = []; return }
        let wait = 2.5 * format.frameDuration, clock = CACurrentMediaTime()
        cutTitles = cutTitles.filter { clock - $0.value < wait }
        let on = seenIDs().union(directIDs()).union(cutTitles.keys)
        for t in titles {
            if !on.contains(t.id), titlesOnAir.contains(t.id) { t.rest() }
            t.setOnAir(on.contains(t.id))
        }
        titlesOnAir = Set(titles.map(\.id)).intersection(on)
        markLeavingTitles()
        dataSources.releaseHeld()
    }

    func overlayAllOff() {
        for ch in 1...SwitcherEngine.overlayCount { overlayOut(ch) }
    }

    func overlayChannels(of id: UUID) -> [Int] {
        (0..<SwitcherEngine.overlayCount).filter { overlayOn[$0] && overlayIDs[$0] == id }.map { $0 + 1 }
    }

    func toggleFTB() {
        cancelLayoutExit()
        var on = false
        withState { on = $0.mes[0].toggleFTB() }
        ftbOn = on
        switchEvents.send()
    }

    /// Recovery: Program (and ME 2's) as it was, at once: the project file can be seconds older than the last switch. Before the
    /// playheads and outputs are restored.
    /// What stays in ME 1's picture below a title, for the crash recovery.
    var belowProgram: UUID? { var id: UUID?; withState { id = $0.mes[0].under.flatMap { $0.stays ? $0.id : nil } }; return id }
    func restoreProgram(me1 id: UUID?, me2 id2: UUID?, below b: UUID? = nil) {
        if let id, id != programID, let i = input(withID: id), !i.neverOnAir {
            pendingSwitchToken = UUID()         // the project's own Program may still wait for its sound
            performCutDirect(id, route: SwitchRoute(me1: true, me2FollowsAfter: me2?.follow ?? false))
        }
        withState { $0.mes[0].under = nil }        // what the project file had on Program is no picture to keep below a title
        if let b, let id, b != id, id == programID, input(withID: id) is TitleInput, let u = input(withID: b), !u.neverOnAir {
            withState { if $0.mes[0].programID == id { $0.mes[0].under = MEState.Under(id: b, end: .infinity) } }
            goLive(b, overlay: true, triggers: false)
            whenOut(b, { [weak self] in self?.leftPicture(b) })
            noteBelow()
        }
        if let id2, me2 != nil, id2 != me2?.programID, let i = input(withID: id2), !i.neverOnAir { applyME2CutDirect(id2) }
        withState { s in
            guard s.mes.count > 1 else { return }
            let u = s.mes[0].under
            s.mes[1].under = s.mes[1].programID == s.mes[0].programID && u.map { self.me2Shows($0.id) } == true ? u : nil
        }
        noteBelow()
        autoPlayExpect.removeAll()          // playing or paused comes from the saved state
    }

    /// Recovery: fade to black as it was, at once (no fade). ME 2 / Master only while ME 2 is on. Returns how many were set.
    @discardableResult
    func restoreFadeToBlack(me1: Bool, me2 me2On: Bool, master masterOn: Bool) -> Int {
        var n = 0
        withState { s in
            if me1 { s.mes[0].ftbTarget = 1; s.mes[0].ftb = 1; n += 1 }
            if s.mes.count > 1 {
                if me2On { s.mes[1].ftbTarget = 1; s.mes[1].ftb = 1; n += 1 }
                if masterOn { s.master.ftbTarget = 1; s.master.ftb = 1; n += 1 }
            }
        }
        if me1 { ftbOn = true }
        if me2 != nil {
            if me2On { me2?.ftbOn = true }
            if masterOn { master.ftbOn = true }
        }
        if n > 0 { switchEvents.send() }
        return n
    }

    private func syncSwitchState() {
        stateLock.lock()
        let p = rs.mes[0].programID
        var v = rs.mes[0].previewID
        stateLock.unlock()
        if dropOffAirPreview(v) { v = nil }
        programID = p
        previewID = v
        switchEvents.send()
    }

    // MARK: Audio helpers

    func setBusVolume(_ bus: Int, _ v: Float) {
        guard (0..<AudioMixer.busCount).contains(bus) else { return }
        busSettings[bus].volume = max(0, min(1, v))
    }

    /// SetVolumeFade: animate an input fader to `target` over `ms`.
    func fadeVolume(_ input: InputSource, to target: Float, ms: Int) {
        volumeFades[input.id] = (input.volume, max(0, min(1, target)), CACurrentMediaTime(), max(0.01, Double(ms) / 1000))
    }

    // MARK: Output buses / fullscreen

    func setBusSource(_ bus: Int, _ src: BusSource) {
        guard (2...4).contains(bus) else { return }
        busSources[bus - 2] = src
    }

    /// An ME 2 monitor appeared (true) or went away (false).
    func setME2Monitored(_ on: Bool) {
        // cleared under the lock, so the render thread can't store a frame after the last monitor went away
        withState { s in
            s.me2Monitors = max(0, s.me2Monitors + (on ? 1 : -1))
            if s.me2Monitors == 0 { me2Slot.clear() }
        }
    }

    func setFullscreenSource(_ src: BusSource?) {
        if src != nil { FirstRunTest.shared.screenOpens() }
        withState { $0.fullscreenSource = src }
    }

    /// Display slots in use by monitor outputs and output windows (main thread).
    @ObservationIgnored private var claimedDisplaySlots = Set<Int>()

    func claimDisplaySlot() -> Int? {
        guard let k = (0..<SwitcherEngine.displaySlotCount).first(where: { !claimedDisplaySlots.contains($0) }) else { return nil }
        claimedDisplaySlots.insert(k)
        return k
    }

    func releaseDisplaySlot(_ k: Int) {
        claimedDisplaySlots.remove(k)
        setDisplaySource(k, nil)
    }

    /// Rotation / mirror of a display slot (monitor or output window); -1 = the fullscreen output.
    func setDisplayOrientation(_ index: Int, _ o: OutputOrientation) {
        if index < 0 { withState { $0.fullscreenOrientation = o }; return }
        guard (0..<SwitcherEngine.displaySlotCount).contains(index) else { return }
        withState { $0.displayOrientations[index] = o }
    }

    /// Render thread: the frame turned for a display (the frame itself when not turned; nil = skip this frame).
    @ObservationIgnored private var displayRotators: [Int: FrameRotator] = [:]
    /// Render thread: some input used the advanced chroma key last frame (its caches still need clearing).
    @ObservationIgnored private var advancedKeyCaches = false
    private func oriented(_ f: CVPixelBuffer, _ o: OutputOrientation, key: Int) -> CVPixelBuffer? {
        // not turned (the usual case): no dictionary write per frame
        guard !o.isIdentity else { if !displayRotators.isEmpty { displayRotators[key] = nil }; return f }
        if displayRotators[key]?.orientation != o { displayRotators[key] = FrameRotator(o) }
        return displayRotators[key]?.apply(f)
    }

    /// A picture on another monitor or in the output window.
    var showsOnScreens: Bool { var on = false; withState { on = $0.fullscreenSource != nil || $0.displaySources.contains { $0 != nil } }; return on }

    func setDisplaySource(_ index: Int, _ src: BusSource?) {
        guard (0..<SwitcherEngine.displaySlotCount).contains(index) else { return }
        if src != nil { FirstRunTest.shared.screenOpens() }
        withState { $0.displaySources[index] = src }
        if src == nil { displaySlots[index].clear() }
    }

    // MARK: Outputs

    func addOutput(_ config: OutputConfig) {
        var config = config
        // NDI / OMT: one sender per name, so a new output gets a free one ("HongMix Program 2" …)
        if config.hasNetName, outputs.contains(where: { $0.config.kind == config.kind && $0.config.sentName == config.sentName }) {
            config.netName = freeNetName(config.netName, kind: config.kind)
        }
        let o = OutputChannel(config: config)
        outputs.append(o)
        watch(o.id, o.objectWillChange, output: true)
        syncRenderLists()
    }

    func addRemoteOutput(_ config: OutputConfig, ownSound: UUID?? = nil, macLink: Bool = false) -> OutputChannel {
        let o = OutputChannel(config: config, ownSound: ownSound, macLink: macLink)
        o.keepsPreview = !macLink
        remoteOutputs.append(o)
        syncRenderLists()
        return o
    }

    /// The Mac link's outputs step aside for a new format; the caller starts them again.
    private func pauseMacOutputs() -> [OutputChannel] {
        let mac = remoteOutputs.filter { $0.macLink && $0.running }
        mac.forEach { stopOutput($0) }
        return mac
    }

    func removeRemoteOutput(_ o: OutputChannel) {
        o.stop()
        remoteOutputs.removeAll { $0.id == o.id }
        syncRenderLists()
    }

    func removeOutput(_ o: OutputChannel) {
        o.stop()
        outputs.removeAll { $0.id == o.id }
        unwatch(o.id)
        syncRenderLists()
    }

    @discardableResult
    func startOutput(_ o: OutputChannel, hevcOnce: Bool = false) -> String? {
        if let m = ndiNameClash(o) { return o.refuse(m) }
        if !o.running { o.codecOnce = hevcOnce ? "hevc" : nil; o.newRun() }
        let r = o.start(format: format)
        switchEvents.send()
        return r
    }

    func stopOutput(_ o: OutputChannel) {
        o.stop()
        switchEvents.send()
    }

    func setOutputs(kind: OutputKind, running on: Bool, hevcOnce: Bool = false, filter: ((OutputChannel) -> Bool)? = nil) {
        // Like vMix: StartRecording with nothing configured records with the default settings.
        if on, kind == .record, filter == nil, !outputs.contains(where: { $0.config.kind == .record }) {
            addOutput(OutputConfig.defaultConfig(kind: .record))
        }
        for o in outputs where o.config.kind == kind && (filter?(o) ?? !o.config.returnFeed) {
            if on && !o.running { if let m = ndiNameClash(o) { _ = o.refuse(m) } else {
                o.codecOnce = hevcOnce && o.config.videoCodec == "h264" ? "hevc" : nil; o.newRun()
                o.start(format: format)
            } }
            if !on && (o.running || o.waitsForDisk) { o.stop() }
        }
        switchEvents.send()
    }

    /// NDI allows one sender per name: a second output with the same NDI name can't start.
    func ndiNameClash(_ o: OutputChannel) -> String? {
        guard o.config.hasNetName,
              let other = outputs.first(where: { $0 !== o && $0.running && $0.config.kind == o.config.kind && $0.config.sentName == o.config.sentName })
        else { return nil }
        return Lf(o.config.kind == .omt ? "OMT 이름 '%@'은(는) '%@' 출력이 이미 쓰고 있습니다. 다른 이름을 고르세요"
                                        : "NDI 이름 '%@'은(는) '%@' 출력이 이미 쓰고 있습니다. 다른 이름을 고르세요",
                  o.config.netName, other.config.name)
    }

    /// "HongMix Program", then "HongMix Program 2", 3 …: the first NDI / OMT name no output of that kind uses yet.
    func freeNetName(_ base: String, kind: OutputKind) -> String {
        let used = Set(outputs.filter { $0.config.kind == kind }.map(\.config.sentName))
        if !used.contains(OutputConfig.sent(base, kind)) { return base }
        var n = 2
        while used.contains(OutputConfig.numbered(base, " \(n)", kind)) { n += 1 }
        return OutputConfig.numbered(base, " \(n)", kind)
    }

    func anyRunning(kind: OutputKind) -> Bool {
        outputs.contains { $0.config.kind == kind && $0.running && !$0.config.returnFeed }
    }

    /// NDI, OMT or DeckLink is on (the External button).
    var anyExternalRunning: Bool { OutputKind.external.contains { anyRunning(kind: $0) } }

    /// Dual path: a copy of a stream output (same encoding) for a second server / line, started with Stream.
    func addBackupPath(of o: OutputChannel) {
        var c = o.config
        c.id = UUID()
        c.name = o.config.name + L(" (보조 경로)")
        c.returnFeed = false
        if c.proto == .srt && c.srtMode == "listener" { c.srtPort += 1 }
        addOutput(c)
        lastMessage = Lf("'%@' 추가 — 주소(서버/호스트)를 두 번째 경로로 바꿔 주세요", c.name)
    }

    /// Return feed: SRT listener (port 9998) with the program at a light bitrate, for the field / presenters.
    @discardableResult
    func addReturnFeed() -> OutputConfig {
        var c = OutputConfig.defaultConfig(kind: .stream)
        c.name = L("리턴 피드")
        c.proto = .srt
        c.srtMode = "listener"
        var port = 9998
        while outputs.contains(where: { $0.config.proto == .srt && $0.config.srtMode == "listener" && $0.config.srtPort == port }) { port += 1 }
        c.srtPort = port
        c.srtLatencyMs = 300
        c.videoKbps = 2500
        c.audioKbps = 128
        c.keyintSeconds = 1
        c.returnFeed = true
        addOutput(c)
        if let o = outputs.last { _ = startOutput(o) }
        lastMessage = Lf("리턴 피드 시작: 현장에서 srt://이 맥의 IP:%@ 로 접속 (콜러)", "\(port)")
        return c
    }

    // MARK: MultiCorder (ISO recording of each flagged input)

    /// Returns what went wrong (nothing to record, or some or all files not opened), nil when every input records.
    /// After a crash (3.0.7): `only` = the inputs that still recorded, `paused` = those that begin paused. Both also when the disk answers late.
    @discardableResult
    func startMultiCorder(codecOnce: String? = nil, only: Set<UUID>? = nil, paused: Set<UUID> = []) -> String? {
        guard !multiCorderOn else { return nil }
        multiCorderCodecOnce = codecOnce
        AVSyncTap.shared.abortMeasure(L("녹화·스트리밍·출력이 켜져 측정을 바로 멈췄습니다."))   // B1
        EncoderTestRun.shared.stopForWork()
        let targets = inputs.filter { $0.multiCorder && only?.contains($0.id) != false }
        isoEnded = only != nil
        isoRunIDs = Set(targets.map(\.id))      // ticks changed during the recording count from the next one
        guard !targets.isEmpty else {
            let none = L("MultiCorder: 녹화할 입력이 없습니다 (입력 설정에서 'MultiCorder 녹화' 체크)")
            lastMessage = none
            return none
        }
        var s = multiCorderSettings
        if let codecOnce { s.videoCodec = codecOnce }
        let folder = (s.folder as NSString).expandingTildeInPath, ids = isoRunIDs, id = multiCorderLate.ask()
        guard SlowDisk.makeFolder(folder, late: { [weak self] in        // it was asleep: starts now, if nothing changed
            guard let self, self.multiCorderLate.take(id), !self.multiCorderOn,
                  Set(self.inputs.filter { $0.multiCorder && only?.contains($0.id) != false }.map(\.id)) == ids else { return }
            _ = self.startMultiCorder(codecOnce: codecOnce, only: only, paused: paused)
        }) != nil else {
            let no = "MultiCorder: " + SlowDisk.noAnswer(folder, startsLate: true)
            lastMessage = no
            return no
        }
        multiCorderLate.cancel()
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = df.string(from: Date())
        var handles: [UUID: OpaquePointer] = [:]
        var boxes: [UUID: Unmanaged<IsoStatusBox>] = [:]
        multiCorderGen += 1
        multiCorderError = nil
        isoFaults = [:]
        var openErrors: [String] = []
        for i in targets {
            guard let (h, box) = openISO(i, s, folder: folder, stamp: stamp) else { openErrors.append(i.name); continue }
            if paused.contains(i.id) { mc_output_pause(h, 1) }
            handles[i.id] = h; boxes[i.id] = box
        }
        stateLock.lock()
        isoOutputs = handles
        isoBoxes = boxes
        rs.isoMasterAudio = s.audioFromMaster
        stateLock.unlock()
        isoRuns = handles.mapValues { _ in ISORun() }
        for id in handles.keys where paused.contains(id) { isoRuns[id]?.pausedSince = Date() }
        multiCorderOn = !handles.isEmpty
        lastMessage = Lf("MultiCorder: %@개 입력 녹화 중 → %@", "\(handles.count)", "\(folder)")
        if !openErrors.isEmpty {
            multiCorderError = Lf("MultiCorder 오류 — %@: %@", openErrors.joined(separator: ", "), L("출력을 시작할 수 없음"))
            lastMessage = multiCorderError!
        }
        switchEvents.send()
        return multiCorderError
    }

    /// 3.0.2, main thread: the inputs whose ISO recording stopped (RecordingStop).
    struct ISOFault { let name: String, text: String, folder: String, hadFile: Bool, n: Int }
    private(set) var isoFaults: [UUID: ISOFault] = [:]
    @ObservationIgnored private var isoFaultCount = 0
    @ObservationIgnored private var isoFolderOnce: [UUID: String] = [:]        // "another folder", until MultiCorder stops

    /// Opens the stopped ISO recordings again, each in a new file. The others go on untouched. One that cannot is shown as stopped.
    private func reopenISO(_ ids: [UUID]) {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss"
        var s = multiCorderSettings
        if let c = multiCorderCodecOnce { s.videoCodec = c }
        for id in ids {
            guard multiCorderOn, let i = input(withID: id) else { continue }
            let folder = ((isoFolderOnce[id] ?? s.folder) as NSString).expandingTildeInPath
            guard SlowDisk.makeFolder(folder, timeout: 1) != nil, let (h, box) = openISO(i, s, folder: folder, stamp: df.string(from: Date())) else {
                if isoFaults[id] == nil {
                    isoFaultCount += 1
                    isoFaults[id] = ISOFault(name: i.name, text: L("출력을 시작할 수 없음"), folder: folder, hadFile: false, n: isoFaultCount)
                    multiCorderError = Lf("MultiCorder 오류 — %@: %@", i.name, L("출력을 시작할 수 없음"))
                    lastMessage = multiCorderError!
                }
                continue
            }
            if isoRuns[id] == nil { isoRuns[id] = ISORun() }
            if isoRuns[id]?.pausedSince != nil { mc_output_pause(h, 1) }      // paused: the new file waits as well
            stateLock.lock()
            let old = isoOutputs.updateValue(h, forKey: id), oldBox = isoBoxes.updateValue(box, forKey: id)
            stateLock.unlock()
            let gate = isoPushLock
            EncoderLoss.closeLater {
                gate.withLock {}   // #151: a tick that copied the old handle finishes its push first
                if let old { EncoderLoss.close(.multiCorder, old, name: "MultiCorder " + (oldBox?.takeUnretainedValue().name ?? "")) }
                oldBox?.release()
            }
        }
    }

    /// "Record to another folder", for this MultiCorder recording only: the stopped ones go on there.
    func multiCorderElsewhere(_ folder: String, _ ids: [UUID]) {
        for id in ids { isoFolderOnce[id] = folder }
        if multiCorderOn { reopenISO(ids) }
    }

    /// One ISO recording (the input's number and name in the file name), not yet fed.
    private func openISO(_ i: InputSource, _ s: MultiCorderSettings, folder: String, stamp: String) -> (OpaquePointer, Unmanaged<IsoStatusBox>)? {
            let (path, ext) = isoFile(for: i, folder: folder, stamp: stamp)
            var cfg = mc_output_config()
            cfg.width = Int32(format.width)
            cfg.height = Int32(format.height)
            cfg.fps_num = Int32(format.fpsNum)
            cfg.fps_den = Int32(format.fpsDen)
            cfg.video_kbps = Int32(s.videoKbps)
            cfg.audio_kbps = 192
            cfg.keyint_frames = Int32(format.fps.rounded())
            cfg.hardware = 1
            cfg.pixelbuffer_input = 1
            cfg.clock_step = 1          // time of day as timecode
            let uPtr = strdup(path), fPtr = strdup(ext == "ts" ? "mpegts" : ext), vPtr = strdup(s.videoCodec)
            cfg.url = UnsafePointer(uPtr)
            cfg.format = UnsafePointer(fPtr)
            cfg.video_codec = UnsafePointer(vPtr)
            let box = Unmanaged.passRetained(IsoStatusBox(engine: self, id: i.id, name: i.name, folder: folder, gen: multiCorderGen))
            let h = mc_output_open(&cfg, { user, state, msg in
                guard let user = user, state == Int32(MC_STATE_ERROR) || state == Int32(MC_STATE_RUNNING) else { return }
                let b = Unmanaged<IsoStatusBox>.fromOpaque(user).takeUnretainedValue()
                let text = msg.map { String(cString: $0) } ?? ""
                DispatchQueue.main.async {
                    if state == Int32(MC_STATE_ERROR) { b.engine?.multiCorderFailed(b, text) } else { b.engine?.multiCorderRuns(b) }
                }
            }, box.toOpaque())
            free(uPtr)
            free(fPtr)
            free(vPtr)
            guard let h else { box.release(); return nil }
            return (h, box)
    }

    /// ISO file path ("<number>_<name>_<stamp>.<ext>") and its extension.
    private func isoFile(for i: InputSource, folder: String, stamp: String) -> (path: String, ext: String) {
        let s = multiCorderSettings
        let safe = i.name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        let ext = s.videoCodec == "prores" ? "mov" : s.container
        return (OutputChannel.freeFile(folder, "\(number(of: i))_\(safe)_\(stamp)", ext), ext)
    }

    /// MultiCorder "New file every": every ISO recording continues in a new file from its next frame
    /// (forced keyframe, same encoder) — no frames or audio lost at the boundary, no late "stopped"
    /// callbacks. One that can't split is opened again alone; the others are not cut for it.
    private func splitMultiCorder(_ due: Set<UUID>) {
        let folder = (multiCorderSettings.folder as NSString).expandingTildeInPath
        stateLock.lock()
        let ids = isoOutputs.keys.filter { due.contains($0) }
        stateLock.unlock()
        // each disk is asked for itself: one that hangs keeps only its own recordings in their files
        let folders = Set(ids.map { isoFolderOnce[$0] ?? folder }), answered = folders.filter { SlowDisk.makeFolder($0, timeout: 1) != nil }
        guard folders.isEmpty || !answered.isEmpty else {      // the files that are open go on; again in 10 s
            for id in due { isoRuns[id]?.fileStarted = CACurrentMediaTime() - Double(multiCorderSettings.splitMinutes) * 60 + 10 }
            lastMessage = "MultiCorder: " + L("다음 녹화 파일을 열 수 없어 현재 파일에 계속 녹화 중")
            return
        }
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = df.string(from: Date())
        var paths: [UUID: String] = [:]
        for id in ids where answered.contains(isoFolderOnce[id] ?? folder) { if let i = input(withID: id) { paths[id] = isoFile(for: i, folder: isoFolderOnce[id] ?? folder, stamp: stamp).path } }
        let waits = Set(ids).subtracting(paths.keys).filter { input(withID: $0) != nil }      // their disk did not answer
        var again = isoFaults.keys.filter { (due.contains($0) || isoRuns[$0] == nil) && !waits.contains($0) }       // 3.0.2: one that stopped gets its new file alone, the others are not cut for it
        stateLock.lock()   // held so stopISO can't close a handle while we use it
        for (id, h) in isoOutputs where due.contains(id) && isoFaults[id] == nil && !waits.contains(id) {
            if let p = paths[id], mc_output_split(h, p) == 0 { continue }
            var st = mc_output_stats()
            mc_output_get_stats(h, &st)
            if st.state != Int32(MC_STATE_CONNECTING) { again.append(id) }      // that one is opening its first file now
        }
        stateLock.unlock()
        for id in due { isoRuns[id]?.fileStarted = CACurrentMediaTime() }
        reopenISO(again)
    }

    // MARK: MultiCorder, one input at a time (3.0.7)

    /// One input's recording. Pauses move both times on, so they count what is recorded.
    struct ISORun {
        var started = Date()
        var fileStarted: CFTimeInterval = CACurrentMediaTime()
        var pausedSince: Date?
    }
    private(set) var isoRuns: [UUID: ISORun] = [:]

    /// Pauses these inputs' recordings (nil = all) or goes on in the same files. Returns how many changed.
    @discardableResult
    func pauseMultiCorder(_ on: Bool, _ ids: [UUID]? = nil) -> Int {
        guard multiCorderOn else { return 0 }
        var n = 0
        for id in ids ?? Array(isoRuns.keys) {
            guard var r = isoRuns[id], (r.pausedSince != nil) != on else { continue }
            stateLock.lock()                // held so stopISO can't close the handle while we use it
            let ok = isoOutputs[id].map { mc_output_pause($0, on ? 1 : 0) == 0 } ?? true
            stateLock.unlock()
            guard ok else { continue }
            if let since = r.pausedSince {
                let away = Date().timeIntervalSince(since)
                r.started.addTimeInterval(away)
                r.fileStarted = min(CACurrentMediaTime(), r.fileStarted + away)
            }
            r.pausedSince = on ? Date() : nil
            isoRuns[id] = r
            n += 1
        }
        if n > 0 {
            AppLog.info("MultiCorder: \(n) " + (on ? "paused" : "go on in the same files"))
            switchEvents.send()
        }
        return n
    }

    /// Ends one input's recording; the others go on. The last one ends MultiCorder.
    func endMultiCorder(_ id: UUID) {
        guard multiCorderOn, isoRuns.removeValue(forKey: id) != nil else { return }
        isoRunIDs.remove(id); isoFolderOnce[id] = nil; isoEnded = true
        stopISO(id)
        if multiCorderFileCount == 0 && isoFaults.isEmpty { stopMultiCorder() } else { switchEvents.send() }
    }

    func stopMultiCorder(closing: DispatchGroup? = nil) {
        multiCorderLate.cancel()
        stateLock.lock()
        let handles = isoOutputs
        let boxes = isoBoxes
        isoOutputs = [:]
        isoBoxes = [:]
        stateLock.unlock()
        multiCorderOn = false
        multiCorderError = nil
        isoFaults = [:]; isoFolderOnce = [:]; isoRuns = [:]
        multiCorderGen += 1
        let gate = isoPushLock
        let close = {
            gate.withLock {}   // #151: a tick that copied these handles before the removal finishes its push first
            for (id, h) in handles {
                EncoderLoss.close(.multiCorder, h, name: "MultiCorder " + (boxes[id]?.takeUnretainedValue().name ?? ""))
            }   // joins the output threads → no more callbacks
            boxes.values.forEach { $0.release() }
        }
        if let closing {        // 3.0.2, quit: each on its own, one that hangs does not hold the others
            for (id, h) in handles {
                let box = boxes[id]
                DispatchQueue.global(qos: .userInitiated).async(group: closing) { gate.withLock {}; EncoderLoss.close(.multiCorder, h, name: "MultiCorder " + (box?.takeUnretainedValue().name ?? "")); box?.release() }
            }
        } else { EncoderLoss.closeLater(close) }
        switchEvents.send()
    }

    fileprivate func multiCorderFailed(_ box: IsoStatusBox, _ text: String) {
        guard multiCorderOn, box.gen == multiCorderGen else { return }   // late message after stop / split
        guard isoBoxes[box.id]?.takeUnretainedValue() === box else { return }      // opened again meanwhile
        isoFaultCount += 1
        isoFaults[box.id] = ISOFault(name: box.name, text: text, folder: box.folder, hadFile: box.ran, n: isoFaultCount)
        multiCorderError = Lf("MultiCorder 오류 — %@: %@", box.name, L(text))
        lastMessage = multiCorderError!
    }
    fileprivate func multiCorderRuns(_ box: IsoStatusBox) {
        box.ran = true
        guard box.gen == multiCorderGen, isoBoxes[box.id]?.takeUnretainedValue() === box, isoFaults.removeValue(forKey: box.id) != nil else { return }
        if isoFaults.isEmpty { multiCorderError = nil }
    }

    // [Recording safety hook] MultiCorder folder + bytes written by its ISO recorders (RecordingSafety).
    var multiCorderFolderPath: String? { multiCorderOn ? ((isoFolderOnce.values.first ?? multiCorderSettings.folder) as NSString).expandingTildeInPath : nil }
    var multiCorderFileCount: Int { stateLock.lock(); defer { stateLock.unlock() }; return isoOutputs.count }
    func multiCorderBytesWritten() -> Int64 {
        stateLock.lock(); defer { stateLock.unlock() }
        return isoOutputs.values.reduce(Int64(0)) { t, h in var st = mc_output_stats(); mc_output_get_stats(h, &st); return t + st.bytes_written }
    }

    private func stopISO(_ id: UUID) {
        stateLock.lock()
        let h = isoOutputs.removeValue(forKey: id)
        let box = isoBoxes.removeValue(forKey: id)
        stateLock.unlock()
        if isoFaults.removeValue(forKey: id) != nil, isoFaults.isEmpty { multiCorderError = nil }     // its input is gone, nothing left to repair
        let gate = isoPushLock
        if let h = h { EncoderLoss.closeLater { gate.withLock {}; EncoderLoss.close(.multiCorder, h, name: "MultiCorder " + (box?.takeUnretainedValue().name ?? "")); box?.release() } } else { box?.release() }
    }

    // MARK: Snapshot

    /// Saves a PNG of the program output (or an input). Returns the file path.
    @discardableResult
    func snapshot(input: InputSource? = nil, path: String? = nil) -> String? {
        guard let pb = input?.currentFrame() ?? programSlot.latest() else { return nil }
        return snapshot(pixelBuffer: pb, path: path)
    }

    /// Test hook (SnapshotMultiView): while on, Output 2 is rendered even with no live output on it, so the
    /// first MultiView can be saved as a PNG without a display or a running NDI / DeckLink output.
    /// SnapshotMultiView test hook state, shared by the API (main) and the render thread — behind a lock (3.0.1).
    final class MVSnapshotBox: @unchecked Sendable {
        private let lock = NSLock()
        private var _force = false
        private var _frame: CVPixelBuffer?
        var force: Bool {
            get { lock.lock(); defer { lock.unlock() }; return _force }
            set { lock.lock(); _force = newValue; if !newValue { _frame = nil }; lock.unlock() }
        }
        var frame: CVPixelBuffer? {
            get { lock.lock(); defer { lock.unlock() }; return _frame }
            set { lock.lock(); _frame = newValue; lock.unlock() }
        }
    }
    @ObservationIgnored let mvSnapshot = MVSnapshotBox()
    var snapshotForceBus2: Bool {
        get { mvSnapshot.force }
        set { mvSnapshot.force = newValue }
    }

    /// PNG of the last rendered first MultiView (needs Output 2 = MultiView and `snapshotForceBus2` on).
    func snapshotMultiView(path: String? = nil) -> String? {
        guard let pb = mvSnapshot.frame else { return nil }   // copied by the render thread (mvLastFrames is render-only)
        return snapshot(pixelBuffer: pb, path: path)
    }

    func snapshot(pixelBuffer pb: CVPixelBuffer, path: String? = nil) -> String? {
        let folder = (("~/Pictures/HongMix") as NSString).expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss_SSS"
        let file = path.map { ($0 as NSString).expandingTildeInPath } ??
            (folder as NSString).appendingPathComponent("Snapshot_\(df.string(from: Date())).png")
        let ci = CIImage(cvPixelBuffer: pb)
        guard let cg = CIContext().createCGImage(ci, from: ci.extent),
              let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: file) as CFURL,
                                                         UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        lastMessage = Lf("스냅샷 저장: %@", "\(file)")
        return file
    }

    // MARK: Main-thread media tick (positions, stinger end, volume fades)

    /// Inputs left for their backup, and the backup on Program now (MixEffects.swift). Any other switch ends it.
    @ObservationIgnored private var failover = FailoverTrail()
    /// Inputs currently without signal (for the bottom-bar warning).
    private(set) var lostInputs: [UUID] = []

    /// Close an input, asking first if it is on air (program / overlay) or recording in the MultiCorder.
    /// Close button: like vMix there is no confirmation — the last closed input can be brought back
    /// with Undo (top bar) instead.
    func requestRemove(_ i: InputSource) {
        if delayInUse(i) { lastMessage = Lf("%@ 닫지 않음: 딜레이 화면이 출력으로 나가는 중입니다. 먼저 출력에서 다른 화면을 고르세요.", i.name); return }
        var cfg = i.currentConfig()
        cfg.audioFX.au = AUHost.shared.withStates(cfg.audioFX.au)       // as they sound now, not as last saved
        lastClosed = (cfg, inputs.firstIndex { $0.id == i.id } ?? inputs.count)
        AUHost.shared.readChanged(cfg.audioFX.au) { [weak self] slot, d in
            guard let self, self.lastClosed?.0.id == cfg.id, let k = self.lastClosed?.0.audioFX.au.firstIndex(where: { $0.id == slot }) else { return }
            self.lastClosed?.0.audioFX.au[k].state = d
        }
        undoTitle = i.name
        removeInput(i)
    }

    /// vMix Undo: restores the most recently closed input (same settings, same place in the input bar).
    func undoClose() {
        guard let (cfg, idx) = lastClosed else { return }
        lastClosed = nil
        undoTitle = nil
        let input = InputSource.make(cfg)
        inputs.insert(input, at: min(idx, inputs.count))
        watch(input.id, input.objectWillChange)
        syncRenderLists()
        input.start()
        if multiCorderOn, isoRunIDs.contains(input.id) { reopenISO([input.id]) }      // closing it ended its recording: it goes on in a new file
        ReplayEngine.shared.updateSounds()
        switchEvents.send()
    }
    @ObservationIgnored private var lastClosed: (InputConfig, Int)?
    private(set) var undoTitle: String?

    private func checkSignals() {
        let now = CACurrentMediaTime()
        for i in inputs where i.isLiveSource {
            switch i.checkSignal(now: now) {
            case 1: signalLost(i)
            case -1: signalBack(i)
            default: break
            }
        }
        let lost = inputs.filter { $0.signalLost }.map { $0.id }
        if lost != lostInputs { lostInputs = lost }
        // back to the original, once nothing else is moving: an AUTO or stinger away from the backup ends the return
        if let id = failover.target, let i = input(withID: id), !i.signalLost, programID == failover.now, !transitioning,
           stingerActive == nil, audioWaitToken == nil, layoutExitToken == nil {
            failover.returned(to: id)
            cutDirect(id)
            lastMessage = Lf("✓ %@ 신호 복구 → 원래 입력으로 복귀", "\(i.name)")
        }
    }

    private func signalLost(_ i: InputSource) {
        let under = programID != i.id && below[0] == i.id        // in the picture, below a title
        let live = programID == i.id || under
        if live || overlayIDs.contains(i.id) {
            // SRT input: the link's state at this moment says why (HongMix / line / sender)
            if let l = srtMonitor.links.first(where: { $0.id == "in:\(i.id)" }) {
                blackbox.record(.signalLost, Lf("%@ 신호 끊김 (온에어)", i.name) + " · " + l.snapshot + " · " + l.verdict,
                                attachment: ("srt.txt", l.historyText))
            } else {
                blackbox.record(.signalLost, Lf("%@ 신호 끊김 (온에어)", i.name)
                                + (i.status.isEmpty ? "" : " · " + i.status))
            }
        }
        if i.lossAlert {
            if !TestSilence.on { NSSound(named: live ? "Sosumi" : "Tink")?.play() }
            lastMessage = Lf("⚠︎ 신호 끊김: %@. %@", "\(number(of: i))", "\(i.name)") + (live ? L(" (온에어!)") : "")
        }
        // failover: the live input lost its signal and has a backup → cut to the backup
        if under, let b = i.backupInputID, let backup = input(withID: b), !backup.signalLost, !backup.neverOnAir, swapBelow(i.id, for: b) {       // the title stays
            belowBackup = (i.id, b)
            lastMessage = Lf("⚠︎ %@ 신호 끊김 → 백업 %@으로 자동 전환", "\(i.name)", "\(backup.name)")
        } else if live, !under, let b = i.backupInputID, let backup = input(withID: b), !backup.signalLost {
            failover.failed(i.id, to: b)
            cutDirect(b)
            // refused (never on air, only ME 2): it says so itself, and nothing goes back later
            guard programID == b || audioWaitToken != nil || layoutExitToken != nil else { failover = FailoverTrail(); return }
            lastMessage = Lf("⚠︎ %@ 신호 끊김 → 백업 %@으로 자동 전환", "\(i.name)", "\(backup.name)")
        } else {
            failover.signal(i.id, good: false)
        }
    }

    private func signalBack(_ i: InputSource) {
        if i.lossAlert { lastMessage = Lf("✓ 신호 복구: %@. %@", "\(number(of: i))", "\(i.name)") }
        if i.autoReturn { failover.signal(i.id, good: true) } else { failover.staysAway(i.id) }
        if let b = belowBackup, b.lost == i.id {
            belowBackup = nil
            if i.autoReturn, swapBelow(b.now, for: i.id) { lastMessage = Lf("✓ %@ 신호 복구 → 원래 입력으로 복귀", "\(i.name)") }
        }
    }
    @ObservationIgnored private var belowBackup: (lost: UUID, now: UUID)?
    /// Another input in the place of the one that stays in the picture below a title on ME 1.
    private func swapBelow(_ old: UUID, for new: UUID) -> Bool {
        var done = false
        withState { s in done = s.mes[0].under.map { $0.id == old && $0.stays } == true && s.mes[0].programID != new }
        guard done, destination(of: new) != .me2Only else { return false }
        done = false
        takeTitles(new)
        withState { s in
            guard let u = s.mes[0].under, u.id == old, u.stays, s.mes[0].programID != new else { return }
            s.mes[0].under?.id = new; done = true
        }
        guard done else { takenTitles = []; return false }
        goLive(new, overlay: true, triggers: false)
        whenOut(new, { [weak self] in self?.leftPicture(new) })
        markLeavingTitles()
        noteBelow()
        switchEvents.send()
        return true
    }

    private func mediaTick() {
        linkVirtualInputs()
        VirtualPTZEngine.shared.tick(self)     // 3.0.0: source / output shapes, people detectors (once a second)
        checkSignals()
        syncOnAirLayers()
        syncTitleUse()
        syncTitlesOnAir()
        checkOnAirFreeze()
        checkME2Return()
        checkME2Stinger()
        for i in inputs where i.supportsTransport { i.pollPosition() }
        for case let f as FFmpegInput in inputs { f.pollNominalRate() }
        if let slot = stingerActive {
            stateLock.lock()
            let st = rs.mes[0].stinger
            stateLock.unlock()
            if let st = st, let s = input(withID: st.id) {
                let elapsed = CACurrentMediaTime() - st.start
                // The decoder reports "finished" while its last ~0.5 s of frames are still queued: wait for the
                // last frame (position) — or 0.6 s after it stopped when the length is unknown (2.3.5).
                if s.playing { stingerStoppedAt = nil } else if stingerStoppedAt == nil { stingerStoppedAt = CACurrentMediaTime() }
                let atEnd = s.duration > 0 && s.position >= s.duration - 0.06
                let stoppedLong = stingerStoppedAt.map { CACurrentMediaTime() - $0 > (s.duration > 0 ? 1.0 : 0.6) } ?? false
                let ended = elapsed > 0.5 && (atEnd || stoppedLong)
                if st.cutDone && !programChangeHandled {
                    programChangeHandled = true
                    let old = programID      // what the stinger took off air (it was previewID: the clip that left never paused)
                    syncSwitchState()
                    // the incoming input was removed: Program stayed, so it does not start again
                    if programID != old || programID == previewID {
                        input(withID: programID)?.applyHeld()
                        takenTitles = (stingerTaken[0] ?? []).union(stingerAlone[0]?.ids ?? [])
                        goLive(programID)
                        leftLive(old)
                    }
                    takenTitles = []; stingerTaken[0] = nil; stingerAlone[0] = nil
                }
                if ended || elapsed > 30 {
                    finishStinger()
                    programChangeHandled = false
                    if !st.cutDone, previewID != nil {
                        let next = waitingPreview       // chosen for afterwards: the stinger still brings its own input
                        waitingPreview = nil
                        cut()
                        waitingPreview = next
                    }
                }
            } else {
                finishStinger()
                programChangeHandled = false
            }
            _ = slot
        }
        if waitingPreview != nil { applyWaitingPreview() }
        // overlay auto close ("Duration" in Overlay settings)
        let nowT = CACurrentMediaTime()
        func over(_ s: OverlaySettings, _ since: CFTimeInterval) -> Bool { s.autoCloseSeconds > 0 && nowT - since >= s.autoCloseSeconds }
        for c in 0..<SwitcherEngine.overlayCount where overlayOn[c] && !waits(.me1, c) && over(overlaySettings[c], overlayOnSince[c]) { overlayOut(c + 1) }
        for c in 0..<MasterState.overlayCount where master.overlayOn[c] && !waits(.master, c) && over(master.overlaySettings[c], masterOnSince[c]) { masterOverlayOut(c + 1) }
        for c in 0..<MEPanel.overlayCount where !waits(.me2, c) && me2.map({ $0.overlayOn[c] && over($0.overlaySettings[c], me2OnSince[c]) }) ?? false { me2OverlayOut(c + 1) }
        // MultiCorder "New file every"
        if multiCorderOn && multiCorderSettings.splitMinutes > 0 {
            let long = Double(multiCorderSettings.splitMinutes) * 60
            let due = isoRuns.filter { $0.value.pausedSince == nil && nowT - $0.value.fileStarted >= long }      // a paused one waits
            if !due.isEmpty { splitMultiCorder(Set(due.keys)) }
        }
        if !volumeFades.isEmpty {
            let now = CACurrentMediaTime()
            for (id, f) in volumeFades {
                guard let i = input(withID: id) else {
                    volumeFades.removeValue(forKey: id)
                    continue
                }
                let p = Float(min(1, (now - f.start) / f.duration))
                i.volume = f.from + (f.to - f.from) * p
                if p >= 1 { volumeFades.removeValue(forKey: id) }
            }
        }
    }
    @ObservationIgnored private var programChangeHandled = false
    @ObservationIgnored private var overlayOnSince: [CFTimeInterval] = Array(repeating: 0, count: overlayCount)
    @ObservationIgnored fileprivate var masterOnSince: [CFTimeInterval] = Array(repeating: 0, count: MasterState.overlayCount)
    @ObservationIgnored fileprivate var me2OnSince: [CFTimeInterval] = Array(repeating: 0, count: MEPanel.overlayCount)
    @ObservationIgnored private var isoRunIDs: Set<UUID> = []
    @ObservationIgnored private var isoEnded = false            // an input's recording was ended on its own
    /// The inputs that still record, nil = all that are ticked (LiveState).
    var multiCorderOnly: [UUID]? { multiCorderOn && isoEnded ? inputs.map(\.id).filter { isoRunIDs.contains($0) } : nil }

    // MARK: Render loop (render thread)

    /// Ask the kernel to treat the render thread like an audio/video real-time thread:
    /// it gets its slice every frame period instead of competing with UI and WebKit.
    static func makeRealtime(frameNs: Double, tb: mach_timebase_info_data_t) {
        func ticks(_ ns: Double) -> UInt32 { UInt32(ns * Double(tb.denom) / Double(tb.numer)) }
        var policy = thread_time_constraint_policy_data_t(
            period: ticks(frameNs),
            computation: ticks(min(frameNs * 0.5, 8_000_000)),
            constraint: ticks(frameNs * 0.9),
            preemptible: 1)
        let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &policy) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_policy_set(pthread_mach_thread_np(pthread_self()), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
            }
        }
    }

    /// stateLock: the recordings' timecode takes the time of day anew at the next tick.
    @ObservationIgnored private var recordClockStale = false

    private func renderLoop() {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        // always real-time: a switcher must never be throttled (the old test switch is ignored)
        UserDefaults.standard.removeObject(forKey: "renderRealtime")
        SwitcherEngine.makeRealtime(frameNs: renderFormat.frameDuration * 1e9, tb: tb)
        func toAbs(_ ns: Double) -> UInt64 { UInt64(ns * Double(tb.denom) / Double(tb.numer)) }
        var start = mach_absolute_time()
        var tick: Int64 = 0
        var prevLateFrames = 0      // 2.9.2: frames the previous tick was late by (counted), 0 = on time
        let frameNs = renderFormat.frameDuration * 1e9
        while true {
            stateLock.lock()
            let keepGoing = running, setClock = recordClockStale
            recordClockStale = false
            stateLock.unlock()
            if !keepGoing { break }
            if setClock || tick == 0 { mc_output_clock(tick, Int32(renderFormat.fpsNum), Int32(renderFormat.fpsDen)) }
            let t0 = CACurrentMediaTime()
            tickMarks.removeAll(keepingCapacity: true)
            mixer?.slowWaits.removeAll(keepingCapacity: true)
            mc_input_note_program_tick(Int64(Double(start) * Double(tb.numer) / Double(tb.denom) + Double(tick) * frameNs), Int64(frameNs))
            VideoSlot.renderTickAt = (Double(start) * Double(tb.numer) / Double(tb.denom) + Double(tick) * frameNs) / 1e9
            VideoSlot.renderTickLate = t0 - VideoSlot.renderTickAt
            mc_replay_slow_note(14, Int64(Double(start) * Double(tb.numer) / Double(tb.denom) + Double(tick) * frameNs))
            mc_stall_begin()
            autoreleasepool { renderTick(tick) }
            mc_stall_end()
            SwitcherEngine.renderFrames &+= 1           // heartbeat for Backstage's frozen check (Recovery.swift)
            while SwitcherEngine.testFreezeRender { usleep(100_000) }    // SnapshotView "freezetest" only
            let t1 = CACurrentMediaTime()
            let ms = (t1 - t0) * 1000
            if ms > frameNs / 1_000_000 * 0.7 { noteStress() }
            if ReplayTrace.on, ms > 8 {          // QC: each part of a slow tick: part number * 1,000,000 + microseconds
                var from = t0
                for (k, m) in (tickMarks + [("end", t1)]).enumerated() { ReplayTrace.note(.slowTick, Int64(k) * 1_000_000 + Int64((m.1 - from) * 1e6)); from = m.1 }
            }
            stateLock.lock()
            renderMsAccum += ms
            renderMsCount += 1
            if ms > renderMsMax {
                // keep a per-section breakdown of the slowest tick of the second (diagnostics)
                // raw marks only (no strings on the render thread); formatted once a second on main
                slowTickMarks.removeAll(keepingCapacity: true)
                slowTickMarks.append(contentsOf: tickMarks)
                slowTickStart = t0; slowTickEnd = t1
                slowTickWaits = mixer?.slowWaits ?? []
            }
            renderMsMax = max(renderMsMax, ms)
            let droppedNow = droppedCount
            stateLock.unlock()
            mc_hang_note_render(UInt64(max(0, droppedNow)))   // 3.0.1: output heartbeat for the hang watchdog / ping-bg
            mvThrottle.add(ms: ms)
            mvTicks += 1
            if mvTicks >= max(1, Int(renderFormat.fps.rounded())) {      // once a second
                let changed = mvThrottle.evaluate(budgetMs: renderFormat.frameDuration * 1000,
                                                  dropped: droppedNow - mvDroppedSeen, active: !mvUsed.isEmpty)
                mvLastFrames = mvLastFrames.filter { mvUsed.contains($0.key) }   // let go of MultiViews no longer shown
                mvUsed.removeAll()
                mvTicks = 0
                mvDroppedSeen = droppedNow
                if changed {
                    let d = mvThrottle.divider
                    let fps = renderFormat.fps / Double(d)
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.multiViewDivider = d
                        self.lastMessage = d == 1 ? L("MultiView 다시 전체 프레임")
                            : Lf("렌더 부하 높음: MultiView %@ fps로 낮춤 (라이브 출력 보호)", CanvasFormat.rateLabel(fps))
                    }
                }
            }
            tick += 1
            let target = start + toAbs(Double(tick) * frameNs)
            let now = mach_absolute_time()
            let frameAbs = toAbs(frameNs)
            let lateness = now > target ? now - target : 0
            // Count an individual missed frame deadline instead of waiting until the render loop
            // is three frames behind. The old threshold hid short recurring PGM/audio stalls.
            if lateness > frameAbs / 2 {
                // 2.9.2: one stall counts once. The ticks right after a stall run back to back to catch up,
                // each late by about one frame less — they only count what they add beyond that.
                let lateFrames = Int(lateness / frameAbs) + 1
                let add = max(0, lateFrames - max(0, prevLateFrames - 1))
                prevLateFrames = lateFrames
                stateLock.lock()
                let sleeping = systemAsleep || CACurrentMediaTime() < ignoreDropsUntil
                if !sleeping { droppedCount += add; droppedRawCount += lateFrames }
                stateLock.unlock()
                if !sleeping && add > 0 { noteStress() }
                if sleeping {                         // resume the clock without counting the gap
                    start = now - toAbs(Double(tick) * frameNs)
                    prevLateFrames = 0
                    continue
                }
                if lateness > toAbs(frameNs * 3) {
                    start = now - toAbs(Double(tick) * frameNs)
                    prevLateFrames = 0
                    continue
                }
            } else {
                prevLateFrames = 0
            }
            mach_wait_until(target)
            mc_stall_woke(target)
        }
    }

    /// Lid closed / system sleep: macOS stops everything (programme, outputs, recording). Not counted as
    /// renderer drops; on wake a warning says how long the Mac slept and the Black Box records it.
    private func watchSystemSleep() {
        let nc = NSWorkspace.shared.notificationCenter
        sleepObservers.append(nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.stateLock.lock(); self.systemAsleep = true; self.stateLock.unlock()
            self.sleepStarted = Date()
            self.sleepByLid = SwitcherEngine.lidClosed()
        })
        sleepObservers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.stateLock.lock()
            self.systemAsleep = false
            self.recordClockStale = true          // the ticks stood still, the time of day did not
            self.ignoreDropsUntil = CACurrentMediaTime() + 5      // devices and displays settle after wake
            self.stateLock.unlock()
            let secs = Int(Date().timeIntervalSince(self.sleepStarted ?? Date()).rounded())
            self.sleepStarted = nil
            let lid = self.sleepByLid
            let msg = lid ? Lf("⚠︎ 맥이 잠자기에 들어갔다 깨어났습니다 (덮개 닫힘) — %@초 동안 방송·녹화가 멈췄습니다", "\(secs)")
                          : Lf("⚠︎ 맥이 잠자기에 들어갔다 깨어났습니다 — %@초 동안 방송·녹화가 멈췄습니다", "\(secs)")
            self.lastMessage = msg
            self.blackbox.record(.systemSleep, msg)
            if !TestSilence.on { NSSound(named: "Funk")?.play() }
        })
    }

    /// MacBook lid closed (IOPMrootDomain AppleClamshellState).
    static func lidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let v = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        return (v as? Bool) ?? false
    }

    private func layer(_ input: InputSource?, mixAlpha: Float = 1) -> LayerInput {
        guard let i = input else { return LayerInput.empty }
        let c = i.composed
        return LayerInput(buffer: c ?? i.video.latestForRender(),
                          params: i.airAdjust.layerParams(premultiplied: c != nil || i.alphaPremultiplied, mixAlpha: mixAlpha))
    }

    /// Overlay channel layer: Picture-in-Picture placement and the in/out effect.
    /// vMix Layers: draws each input that has layers into one frame (base input + up to 10 layers).
    /// Layers use the source's own frame (or its previous composition — nesting works one frame late).
    /// #153: `unseen` = inputs in no picture anyone gets this tick (empty on even ticks). Their effects and layers keep
    /// the last tick's picture, so they run at half rate; the tick that shows one is never in `unseen` with it.
    private func composeLayers(_ ins: [InputSource], fmt: VideoFormat, unseen: Set<UUID> = [], hold: Bool = false) {
        guard let mixer = mixer else { return }
        if !hold { for i in ins where i.heldSource != nil { i.heldSource = nil } }   // set again below by the effects that are on
        let W = CGFloat(fmt.width), H = CGFloat(fmt.height)
        // 0. AI upscaling of low-resolution sources (only for inputs that are on air / in Preview)
        var upscaled: [UUID: CVPixelBuffer] = [:]
        if ins.contains(where: { $0.upscaleSnapshot || $0.upscaler != nil }) {
            let live = liveInputIDs(ins)
            for i in ins {
                // off (or a source with its own alpha): release the model session
                guard i.upscaleSnapshot, !i.alphaPremultiplied else {
                    if i.upscaler != nil { i.upscaler = nil }
                    continue
                }
                // no frame right now (camera reconnecting): keep the loaded model for when it returns
                guard let s = i.video.latest() else { continue }
                let u: Upscaler
                if let existing = i.upscaler { u = existing } else { u = Upscaler(); i.upscaler = u }
                if let o = u.frame(for: s, outW: fmt.width, outH: fmt.height, process: live.contains(i.id)) { upscaled[i.id] = o }
            }
        }
        func source(_ i: InputSource) -> CVPixelBuffer? {
            if hold, let h = i.heldSource, unseen.contains(i.id) {
                _ = i.video.latestForRender()      // its clock goes on every tick, or a cut could start one picture late
                return h
            }
            let f = upscaled[i.id] ?? i.video.latestForRender()
            i.heldSource = hold ? nil : f
            return f
        }
        mixer.beginDeferredWaits()     // B-1: LUT + alpha-key pre-passes commit back to back, one wait below
        // 1. LUT pre-pass (only inputs with a loaded LUT; reused while the source frame is unchanged)
        var lutOut: [UUID: CVPixelBuffer] = [:]
        var lutEdit: [UUID: (out: CVPixelBuffer, premul: Bool)] = [:]
        for i in ins {
            let (air, edit) = i.lutPair
            if let edit, i.alphaKeySnapshot.mode == "auto", let src = source(i) {     // a LUT change waits: Preview gets its own picture
                if edit.shows, let lut = LUTCache.shared.lut(edit.path) {
                    if let o = i.lutEditOut, i.lutEditSrc === src, i.lutEditLUT === lut, i.lutEditLook == edit { lutEdit[i.id] = (o, true) }
                    else if let o = mixer.applyLUT(src, lut: lut, strength: edit.strength, premultiplied: i.alphaPremultiplied) {
                        i.lutEditSrc = src; i.lutEditOut = o; i.lutEditLook = edit; i.lutEditLUT = lut
                        lutEdit[i.id] = (o, true)
                    }
                } else { lutEdit[i.id] = (src, i.alphaPremultiplied) }
            } else if i.lutEditOut != nil { i.lutEditOut = nil; i.lutEditSrc = nil; i.lutEditLUT = nil }
            let path = air.path, strength = air.strength
            guard air.shows, let lut = LUTCache.shared.lut(path), let src = source(i) else {
                if i.lutCacheOut != nil { i.lutCacheOut = nil; i.lutCacheSrc = nil; i.lutCacheLUT = nil }
                continue
            }
            // 2.9.5: compared field by field (a "path|strength" string was built for every LUT input on every frame)
            if let o = i.lutCacheOut, i.lutCacheSrc === src, i.lutCacheLUT === lut, i.lutCachePath == path, i.lutCacheStrength == strength {
                lutOut[i.id] = o
            } else if let o = mixer.applyLUT(src, lut: lut, strength: strength, premultiplied: i.alphaPremultiplied) {
                i.lutCacheSrc = src; i.lutCacheOut = o; i.lutCachePath = path; i.lutCacheStrength = strength; i.lutCacheLUT = lut
                lutOut[i.id] = o
            }
        }
        // 1b. Alpha / Fill & Key pre-pass (opaque, or key taken from another input)
        for i in ins {
            let ak = i.alphaKeySnapshot
            guard ak.mode != "auto", let fill = lutOut[i.id] ?? source(i) else {
                if i.keyCacheOut != nil { i.keyCacheOut = nil; i.keyCacheFill = nil; i.keyCacheKey = nil }
                continue
            }
            let keyID = ak.mode == "key" ? UUID(uuidString: ak.keyInputID) : nil   // parsed once, not a string per input
            let keySrc: InputSource? = keyID.flatMap { k in ins.first { $0.id == k && $0.id != i.id } }
            let keyBuf = keySrc?.video.latestForRender()
            if let o = i.keyCacheOut, i.keyCacheFill === fill, i.keyCacheKey === keyBuf || unseen.contains(i.id), i.keyCacheSettings == ak {
                lutOut[i.id] = o
                continue
            }
            var kp = AlphaKeyParams()
            kp.mode = ak.mode == "opaque" ? 1 : 2
            kp.keyAlpha = ak.keySignal == "alpha" ? 1 : 0
            kp.invert = ak.invert ? 1 : 0
            kp.shaped = ak.shaped ? 1 : 0
            kp.clipLow = ak.clipLow; kp.clipHigh = max(ak.clipLow + 0.001, ak.clipHigh)
            let fillPremul = lutOut[i.id] != nil || i.alphaPremultiplied
            // The fill is this tick's LUT output: its write and this read go through different MTLTexture objects
            // over one IOSurface, which Metal hazard tracking does not order. Wait for the LUT pass first.
            if lutOut[i.id] != nil { mixer.endDeferredWaits(); mixer.beginDeferredWaits() }
            if let o = mixer.applyAlphaKey(fill: fill, fillPremultiplied: fillPremul, key: keyBuf,
                                           keyPremultiplied: keySrc?.alphaPremultiplied ?? false, params: kp) {
                i.keyCacheFill = fill; i.keyCacheKey = keyBuf; i.keyCacheOut = o; i.keyCacheSettings = ak
                lutOut[i.id] = o
            }
        }
        // 1b2. Advanced chroma key: matte, edges and despill at source size; the layer shader's own key stays off.
        // No input uses it (the usual case): skip both passes, no lock per input per frame. One more pass after the
        // last input stops using it clears the caches.
        mixer.endDeferredWaits()       // before anything another thread can see (chromaRaw, composed, Vision)
        let anyAdvancedKey = !lutEdit.isEmpty || ins.contains { $0.usesAdvancedKey }     // a waiting LUT uses the same Preview picture
        if anyAdvancedKey || advancedKeyCaches {
        advancedKeyCaches = anyAdvancedKey
        for i in ins {
            // On take: a waiting change to the advanced key is keyed separately for Preview (the air look stays)
            let pair = i.chromaPair
            let edit = pair.edit, air = pair.air
            let le = lutEdit[i.id]
            if edit != air || le != nil, let src = le?.out ?? lutOut[i.id] ?? source(i) {
                let premul = le?.premul ?? (lutOut[i.id] != nil || i.alphaPremultiplied)
                if let ek = edit {
                    if !(i.chromaEditSettings == ek && i.chromaEditOut != nil && i.chromaEditSrc === src),
                       let o = mixer.applyChromaKey(src, premultiplied: premul, settings: ek, wait: false) {
                        i.chromaEditOut = o; i.chromaEditSettings = ek; i.chromaEditSrc = src
                    }
                    i.chromaEditPremul = true
                } else {
                    i.chromaEditOut = src; i.chromaEditSettings = nil      // edited look has no advanced key
                    i.chromaEditPremul = premul
                }
            } else if i.chromaEditOut != nil {
                i.chromaEditOut = nil; i.chromaEditSettings = nil; i.chromaEditSrc = nil
            }
        }
        for i in ins {
            guard let ck = i.chromaPair.air, let src = lutOut[i.id] ?? source(i) else {
                if i.chromaCacheOut != nil { i.chromaCacheOut = nil; i.chromaCacheSrc = nil; i.chromaCacheSettings = nil; i.chromaRaw = nil }
                continue
            }
            if let o = i.chromaCacheOut, i.chromaCacheSrc === src, i.chromaCacheSettings == ck { lutOut[i.id] = o; continue }
            let premul = lutOut[i.id] != nil || i.alphaPremultiplied
            if let o = mixer.applyChromaKey(src, premultiplied: premul, settings: ck, wait: false) {
                if i.chromaCacheSrc !== src { i.chromaRaw = (src, premul) }
                i.chromaCacheSrc = src; i.chromaCacheOut = o; i.chromaCacheSettings = ck
                lutOut[i.id] = o
            }
        }
        mixer.finishChromaKeys()     // once for all keyed inputs (AI background removal may read the result on the CPU)
        }
        // 1c. AI background removal (Vision runs on its own queue; uses the newest finished frame)
        stateLock.lock(); let bgUnseen = rsUnseenBG; stateLock.unlock()
        for i in ins {
            let bg = i.bgRemovalSnapshot
            guard bg.enabled, let src = lutOut[i.id] ?? source(i) else {
                if i.bgRemover != nil { i.bgRemover = nil }
                continue
            }
            let r: BackgroundRemover
            if let existing = i.bgRemover { r = existing } else { r = BackgroundRemover(); i.bgRemover = r }
            if let o = r.frame(for: src, settings: bg, live: !bgUnseen.contains(i.id)) { lutOut[i.id] = o }
        }
        // upscaled frames are opaque BGRA: they stand in for the source like a LUT result
        for (id, o) in upscaled where lutOut[id] == nil { lutOut[id] = o }
        // 2. layers — unchanged compositions are reused; the rest go to the GPU in one batch
        var jobs: [(InputSource, [ComposeLayer])] = []
        func flush() {
            guard !jobs.isEmpty else { return }
            let outs = mixer.compose(batch: jobs.map(\.1))
            for (k, job) in jobs.enumerated() {
                job.0.composed = outs[k]
                job.0.composeKey = outs[k] == nil ? nil : job.1
            }
            jobs.removeAll()
        }
        for i in ins {
            if i.composed != nil, i.composeKey != nil, unseen.contains(i.id) { continue }   // #153: drawn again next tick
            if let vci = i as? VideoCueInput {   // [Video Cue] its player's two decks, each at its fade level
                let parts = vci.player.layers(width: W, height: H, output: i.id)
                if let k = i.composeKey, i.composed != nil, k.count == parts.count, zip(k, parts).allSatisfy({ $0.same(as: $1) }) { continue }
                jobs.append((i, parts))
                continue
            }
            let ls = i.layersSnapshot.filter { $0.visible && $0.inputID != nil }
            // nested layers: an input waiting in this batch is used as a layer here — compose it first so
            // this frame shows its new composition (not last frame's)
            if !jobs.isEmpty, ls.contains(where: { l in jobs.contains { $0.0.id == l.inputID } }) { flush() }
            let top = i.topOverlayFrame          // [Virtual Set] foreground picture above the layers
            if ls.isEmpty && top == nil {
                let o = lutOut[i.id]
                if i.composed !== o { i.composed = o }
                i.composeKey = nil
                continue
            }
            var parts: [ComposeLayer] = []
            if let base = lutOut[i.id] ?? i.video.latestForRender() {
                var p = LayerParams(); p.premul = (lutOut[i.id] != nil || i.alphaPremultiplied) ? 1 : 0
                parts.append(ComposeLayer(buffer: base, params: p, rect: CGRect(x: 0, y: 0, width: W, height: H)))
            }
            for l in ls {
                guard let src = ins.first(where: { $0.id == l.inputID }), src.id != i.id else { continue }
                let buf = src.composed ?? src.video.latestForRender()
                var p = src.videoAdjust.layerParams(premultiplied: src.composed != nil || src.alphaPremultiplied)
                p.panX = 0; p.panY = 0
                p.cropL = l.cropL; p.cropT = l.cropT; p.cropR = l.cropR; p.cropB = l.cropB
                let rect = CGRect(x: CGFloat(l.x) * W, y: CGFloat(l.y) * H, width: CGFloat(l.w) * W, height: CGFloat(l.h) * H)
                p.zoom = 1; p.zoomX = 1; p.zoomY = 1; p.fitMode = 0
                if let b = buf {
                    // vMix layer rectangle: the cropped part of the source is fitted (Fit) or fills (Fill) the
                    // box, centred — so cropping a camera or trimming a graphic makes it use the whole box.
                    // sampleLayer letterboxes the full source (fx × fy of the box), then zoom / pan.
                    let f = LayerFit.place(sourceAspect: Double(CVPixelBufferGetWidth(b)) / Double(max(1, CVPixelBufferGetHeight(b))),
                                           boxAspect: Double(rect.width / max(1, rect.height)),
                                           cropL: Double(l.cropL), cropT: Double(l.cropT), cropR: Double(l.cropR), cropB: Double(l.cropB),
                                           fill: l.fill, fillPanX: Double(l.fillPanX), fillPanY: Double(l.fillPanY))
                    p.zoom = Float(f.zoom); p.panX = Float(f.panX); p.panY = Float(f.panY)
                }
                p.mixAlpha = max(0, min(1, l.opacity))
                let bc = HexColor.parse(l.borderColor) ?? (1, 1, 1, 1)
                parts.append(ComposeLayer(buffer: buf, params: p, rect: rect, border: Float(l.border),
                                          borderColor: (Float(bc.0), Float(bc.1), Float(bc.2)),
                                          rotation: Float(l.rotation * .pi / 180), radius: Float(l.radius)))
            }
            if let top {                         // [Virtual Set] foreground (desk), full frame, premultiplied
                var p = LayerParams(); p.premul = 1
                parts.append(ComposeLayer(buffer: top, params: p, rect: CGRect(x: 0, y: 0, width: W, height: H)))
            }
            if let k = i.composeKey, i.composed != nil, k.count == parts.count,
               zip(k, parts).allSatisfy({ $0.same(as: $1) }) {
                continue
            }
            jobs.append((i, parts))
        }
        flush()
    }

    /// #153: inputs in no picture anyone gets this tick: not in an ME, the Master overlays, an output, Output 2-4, fullscreen,
    /// a display, MultiCorder or Replay, nor a layer, box or original of one that is. Taken from the same state the tick
    /// draws from, so the first picture of a cut is never an old one. A MultiView going out shows them all: none.
    private func unseenInputs(_ ins: [InputSource], st: RenderState, outs: [OutputChannel], recorded: [UUID]) -> Set<UUID> {
        var stack = recorded
        for m in st.mes { stack += m.visibleIDs() }
        stack += st.master.visibleIDs()
        var shown: [BusSource] = snapshotForceBus2 ? [st.busSources[0]] : []
        for o in outs where o.hasHandle {        // Output 2-4 only while something sends it
            let r = o.routing
            if let s = r.source { shown.append(st.resolved(s)) } else if (2...4).contains(r.bus) { shown.append(st.busSources[r.bus - 2]) }
        }
        if let s = st.fullscreenSource { shown.append(st.resolved(s)) }
        for case let s? in st.displaySources { shown.append(st.resolved(s)) }
        for s in shown {
            switch s {
            case .input(let id): stack.append(id)
            case .multiview, .multiviewID: return []
            default: break
            }
        }
        var left: [UUID: InputSource] = [:]
        for i in ins { left[i.id] = i }
        while let id = stack.popLast() {
            guard let i = left.removeValue(forKey: id) else { continue }
            for l in i.layersSnapshot { if let c = l.inputID { stack.append(c) } }
            if let v = i as? VirtualInput, let o = v.originalID { stack.append(o) }
        }
        return Set(left.keys)
    }

    /// Inputs whose picture can be seen right now: Program, Preview, overlays, stinger and their layers.
    private func liveInputIDs(_ ins: [InputSource]) -> Set<UUID> {
        stateLock.lock()
        var ids: Set<UUID> = []
        for m in rs.mes { ids.formUnion(m.visibleIDs()) }
        ids.formUnion(rs.master.visibleIDs())
        stateLock.unlock()
        for i in ins where ids.contains(i.id) {
            for l in i.layersSnapshot where l.visible { if let id = l.inputID { ids.insert(id) } }
            if let v = i as? VirtualInput, let o = v.originalID { ids.insert(o) }
        }
        return ids
    }

    /// `program` / `preview` / `mix` (the transition's progress, nil when none runs): this tick's own state, for AR follow.
    private func overlayLayer(_ input: InputSource?, alpha: Float, settings os: OverlaySettings,
                              program: UUID? = nil, preview: UUID? = nil, mix: Float? = nil) -> LayerInput {
        var l = layer(input, mixAlpha: alpha)
        guard let input else { return l }
        let e = alpha * alpha * (3 - 2 * alpha)
        // AR follow (off unless set up: nil at once): the graphic sits next to an object in its camera, shown
        // only by as much as that camera is on Program
        let ar = ARFollowEngine.shared.shift(graphic: input.id, program: program, preview: preview, mix: mix, at: CACurrentMediaTime())
        if let f = ar {
            l.params.panX += Float(f.dx * 2)
            l.params.panY -= Float(f.dy * 2)
        } else if os.pip {
            l.params.zoom *= os.pipZoom
            l.params.panX += os.pipX
            l.params.panY += os.pipY
        }
        switch os.effect {
        case .cut, .fade:
            break
        case .zoom:
            l.params.zoom *= max(0.01, e)
            l.params.mixAlpha = min(1, alpha * 2)
        case .slide:
            l.params.panX += (1 - e) * 2
            l.params.mixAlpha = 1
        }
        if let f = ar { l.params.mixAlpha *= Float(f.alpha) }   // after the effect: zoom / slide set their own alpha
        return l
    }

    /// `air`: the look on air (an output showing this input); otherwise the newest (Preview, MultiView).
    private func fullTile(_ input: InputSource?, rect: CGRect, air: Bool = false) -> TileSpec {
        let a = air ? input?.airAdjust : input?.videoAdjust
        // On take: the waiting advanced key or LUT — only when the keyed camera is the whole picture (no layers, AI background
        // removal or virtual-set foreground, which `chromaEditOut` doesn't have); otherwise Preview keeps them
        if !air, let i = input, let e = i.chromaEditOut, !i.layersSnapshot.contains(where: { $0.visible && $0.inputID != nil }),
           !i.bgRemovalSnapshot.enabled, i.topOverlayFrame == nil {
            return TileSpec(buffer: e, params: a?.layerParams(premultiplied: i.chromaEditPremul) ?? LayerParams(), rect: rect)
        }
        let c = input?.composed
        return TileSpec(buffer: c ?? input?.video.latestForRender(),
                        params: a?.layerParams(premultiplied: c != nil || (input?.alphaPremultiplied ?? false)) ?? LayerParams(),
                        rect: rect)
    }

    /// Audio follow video weights for one ME plus the Master Overlays. A MultiLayout on air brings in the
    /// sound of the inputs in its boxes (an input that was on Program keeps its audio when the switch goes to
    /// a MultiLayout showing it); a virtual input brings in its original's audio (after the boxes: a box may
    /// show one).
    private func audioWeights(_ me: [UUID: Float], master: MasterState, ins: [InputSource]) -> [UUID: Float] {
        var weights = me
        for (id, w) in master.airWeights() { weights[id] = max(weights[id] ?? 0, w) }
        for case let m as MultiLayoutInput in ins {
            guard let w = weights[m.id], w > 0 else { continue }
            for b in m.boxAudio { weights[b.input] = max(weights[b.input] ?? 0, w * b.amount) }
        }
        for case let v as VirtualInput in ins {
            if let w = weights[v.id], w > 0, let o = v.originalID { weights[o] = max(weights[o] ?? 0, w) }
        }
        return weights
    }

    /// The GPU layers of one ME: [0] Program, [1] Preview while a transition runs, [2…9] overlays, [10] stinger.
    private func meLayers(_ m: MEState, master: MasterState, t: Float, find: (UUID?) -> InputSource?) -> [LayerInput] {
        var layers = [LayerInput](repeating: LayerInput.empty, count: MetalMixer.layerCount)
        let arProgram = m.under.flatMap { $0.stays ? $0.id : nil } ?? m.programID        // the camera below a title is still the picture
        layers[0] = layer(find(m.programID))
        layers[1] = m.transitionActive ? layer(find(m.previewID)) : LayerInput.empty
        for (i, o) in m.overlays.enumerated() where o.alpha > 0 {
            layers[2 + i] = overlayLayer(find(o.id), alpha: o.alpha, settings: m.overlaySettings[i],
                                         program: arProgram, preview: m.previewID, mix: m.transitionActive && m.previewID != arProgram ? t : nil)
        }
        if let sg = m.stinger { layers[10] = layer(find(sg.id)) }
        for (i, o) in master.overlays.enumerated() where o.alpha > 0 {
            layers[11 + i] = overlayLayer(find(o.id), alpha: o.alpha, settings: master.overlaySettings[i])
        }
        return layers
    }

    private func renderTick(_ tick: Int64) {
        VideoSlot.renderTickID &+= 1      // inputFrameSync: one pick decision per tick
        ReplayTrace.note(.pick, tick)
        let fmt = renderFormat
        let now = CACurrentMediaTime()
        // 1. Snapshot + advance animated state
        stateLock.lock()
        var stingerCut = false
        let (t, completed) = rs.mes[0].advance(now: now, frameDuration: fmt.frameDuration, stingerCut: &stingerCut)
        if stingerCut {
            stingerCutFired = stingerCutAction
            stingerCutAction = nil
        }
        var t2: Float = 0, completed2 = false
        if rs.mes.count > 1 { (t2, completed2) = rs.mes[1].advance(now: now, frameDuration: fmt.frameDuration) }
        rs.master.advance(frameDuration: fmt.frameDuration)
        let st = rs
        audioMixer.setVideoPick(CACurrentMediaTime(), tickSeconds: fmt.frameDuration)   // 2.8.9 lip sync: frames are picked after this
        let ins = renderInputs
        let outs = renderOutputs
        let isos = isoOutputs
        stateLock.unlock()
        if let f = stingerCutFired { stingerCutFired = nil; f() }   // 2.9.6 (#132): replay starts at the cut tick
        // option "one tally rule" (off by default): worked out outside the state lock, and only when a MultiView
        // or the NDI tally (every 5th tick) needs it
        let unifiedTally = TallyRule.unified
        lazy var onAir: Set<UUID> = unifiedTally ? Self.onAirVideo(ins) { st.isOnAirME1($0) } : []
        // live on ME 2 (counted by the ME 2 tally setting; empty without ME 2 or with it off)
        let me2Tally = ME2Tally.mode
        lazy var onME2: Set<UUID> = st.mes.count < 2 || me2Tally == .off ? []
            : (unifiedTally ? Self.onAirVideo(ins) { st.mes[1].isOnAir($0) } : Self.directlyLive(st.mes[1]))

        if completed2 {
            DispatchQueue.main.async { self.syncME2() }
        }
        if completed {
            DispatchQueue.main.async {
                let old = self.programID
                self.syncSwitchState()
                self.leftLive(old)
                self.transitioning = false
                self.tbar = 0
                if self.waitingPreview != nil { self.applyWaitingPreview() }
            }
        }

        func find(_ id: UUID?) -> InputSource? {
            guard let id = id else { return nil }
            return ins.first { $0.id == id }
        }
        let pgm = find(st.mes[0].programID)
        let pvw = find(st.mes[0].previewID)
        let avs = AVSyncTap.shared.tickState()     // A/V sync measure (B1): nil = idle; dropped if REC/STREAM… started
            .flatMap { AVSyncTap.shared.renderGuard($0, outs: outs, isoRecording: !isos.isEmpty) }
        let clockLead = ownAudioClock ? (tickTaps?.lead(at: CACurrentMediaTime()) ?? 0) : 0
        if let avs, let rx = avs.rx { AVSyncTap.shared.captureVideo(avs, find(rx)?.video.latestForRender(), audioLead: clockLead) }

        // Track what the program renderer actually consumed. Input arrival statistics alone
        // cannot tell a fresh frame from a repeated stale frame during a presentation hitch.
        pgm?.video.markProgramFrameUse()
        if st.mes[0].transitionActive { pvw?.video.markProgramFrameUse() }
        // the picture before a CUT, below a title that comes in over it (nil = none: nothing changes)
        func below(_ m: MEState) -> LayerInput? {
            guard let u = m.under, let i = find(u.id) else { return nil }
            var l = layer(i)
            l.params.alpha *= u.alpha(now)
            return l
        }
        if let u = st.mes[0].under { find(u.id)?.video.markProgramFrameUse() }
        for overlay in st.mes[0].overlays where overlay.alpha > 0 { find(overlay.id)?.video.markProgramFrameUse() }
        if let stinger = st.mes[0].stinger { find(stinger.id)?.video.markProgramFrameUse() }
        for overlay in st.master.overlays where overlay.alpha > 0 { find(overlay.id)?.video.markProgramFrameUse() }
        // 3.0.6: and what else goes out keeps its last pictures for a late tick (good for half a second: every 8th tick is enough)
        if tick & 7 == 0 {
            var direct: [UUID] = []
            for o in outs where o.hasHandle && (2...4).contains(o.routing.bus) { if case .input(let id) = st.busSources[o.routing.bus - 2] { direct.append(id) } }
            let now = CACurrentMediaTime()
            for id in Self.onAirVideo(ins, { st.isOnAir($0) || direct.contains($0) }) { find(id)?.video.markOnAir(now) }
        }

        // 3.0.2: the Replay cameras are picked now, with Program, not when Replay records them later in the tick
        // …and so are the inputs MultiCorder records and the ones an output sends directly: they were picked at the end of the
        // tick, so a picture arriving meanwhile was in the file a tick early (one skip and one repeat), though not on Program
        if !ReplayEngine.qcTimerOnly {
            var direct = Set(isos.keys)
            for o in outs where o.hasHandle { if case .input(let id)? = o.routing.source { direct.insert(id) } }
            if ReplayEngine.shared.wantsFrames { direct.subtract(ReplayEngine.shared.renderCameraIDs) }
            for id in direct { find(id)?.video.pinForTick() }
        }
        if ReplayEngine.shared.wantsFrames {
            let cams = ReplayEngine.shared.renderCameraIDs
            for (k, id) in cams.enumerated() {
                guard let slot = find(id)?.video else { continue }
                if k == 0 { ReplayTrace.note(.camStart, Int64(slot.frameCount)) }
                if !ReplayEngine.qcTimerOnly { slot.pinForTick() }
            }
        }
        // …and the decks themselves: an output or monitor that shows a deck directly is drawn after the player was woken,
        // and would now and then catch the next picture a tick early
        if !ReplayEngine.qcTimerOnly { for i in ins where i.kind == .replay { (i as? ReplayInput)?.showUpcomingIfDue(); i.video.pinForTick() } }
        // #153: at 50 / 60 fps, effects of unseen inputs run on every other tick (tiles and monitor windows draw at 30 or less)
        let hold = halfUnseen && tick & 1 == 1 && fmt.fpsNum >= fmt.fpsDen * 47
        let unseen = hold ? unseenInputs(ins, st: st, outs: outs, recorded: Array(isos.keys) + ReplayEngine.shared.renderCameraIDs) : []
        composeLayers(ins, fmt: fmt, unseen: unseen, hold: hold)
        tickMarks.append(("state", CACurrentMediaTime()))
        // 2. Program (Output 1), and ME 2 in the same GPU pass when something shows it this frame
        var layers = meLayers(st.mes[0], master: st.master, t: t, find: find)
        if avs?.testToPGM == true, let tsig = avs?.test { for i in layers.indices { layers[i] = i == 0 ? layer(tsig) : LayerInput.empty } }
        let code = st.mes[0].transitionActive && avs?.testToPGM != true ? st.mes[0].transition.shaderCode : 0
        let under = avs?.testToPGM == true ? nil : below(st.mes[0])
        let liveOuts = outs.filter { $0.hasHandle }
        // outputs with a directly chosen source don't need their bus rendered (3.0.0: built once per frame)
        var neededBuses = Set(liveOuts.filter { $0.routing.source == nil }.map { $0.routing.bus })
        if snapshotForceBus2 { neededBuses.insert(2) }   // SnapshotMultiView test hook
        var me2Job: MetalMixer.MixJob?
        if st.mes.count > 1 {
            let me2 = BusSource.me(2)
            let neededBusSources = neededBuses
                .compactMap { (2...4).contains($0) ? st.busSources[$0 - 2] : nil }
            let shown = liveOuts.contains { $0.routing.source == me2 } || neededBusSources.contains(me2)
                || st.fullscreenSource.map { st.resolved($0) } == me2 || st.displaySources.contains { $0.map { st.resolved($0) } == me2 }
                || st.me2Monitors > 0
                || st.multiViews.contains { $0.shows(.me2) }
            if shown {
                let m = st.mes[1]
                me2Job = MetalMixer.MixJob(layers: meLayers(m, master: st.master, t: t2, find: find), t: t2,
                                           transition: m.transitionActive ? m.transition.shaderCode : 0,
                                           ftb: m.ftb, masterFtb: st.master.ftb, under: below(m))
            }
        }
        // 2.9.5: one GPU wait for Program, Preview, buses 2–4, fullscreen and displays. The mixer chains its
        // passes on the GPU (MetalMixer.gpuOrder); nothing these passes return reaches another thread (slots,
        // A/V tap, rotators, MultiView scopes) before `publishRendered()`, which waits once and then stores.
        let gpuDefer = !SwitcherEngine.legacyGPUWaits
        if gpuDefer { mixer?.beginDeferredWaits() }
        pendingStores.removeAll(keepingCapacity: true)
        func publish(_ slot: VideoSlot, _ f: CVPixelBuffer) {
            if gpuDefer { pendingStores.append((slot, f)) } else { slot.store(f) }
        }
        /// A step that hands a frame to the CPU or another thread mid-stage: everything before it is finished first.
        func finishGPU() { if gpuDefer { mixer?.endDeferredWaits(); mixer?.beginDeferredWaits() } }
        let program: CVPixelBuffer?, me2Frame: CVPixelBuffer?
        if let me2Job {
            let programJob = MetalMixer.MixJob(layers: layers, t: t, transition: code, ftb: st.mes[0].ftb, masterFtb: st.master.ftb, under: under)
            (program, me2Frame) = mixer?.render(programJob, me2Job) ?? (nil, nil)
        } else {
            // ME 2 off (or not shown): exactly the one-ME pass as before
            program = mixer?.render(layers: layers, t: t, transition: code, ftb: st.mes[0].ftb, masterFtb: st.master.ftb, under: under)
            me2Frame = nil
        }
        if let f = me2Frame, st.me2Monitors > 0 {
            // re-checked under the lock: the last ME 2 monitor may have closed (and cleared the slot) meanwhile
            stateLock.lock()
            let monitors = rs.me2Monitors
            stateLock.unlock()
            if monitors > 0 { publish(me2Slot, f) }
        }
        if let avs, avs.rxPGM { finishGPU(); AVSyncTap.shared.captureVideo(avs, program, audioLead: clockLead) }
        if let program = program {
            publish(programSlot, program)
            publish(busSlots[0], program)
        }
        if tick % 300 == 0 { mixer?.flushCache() }

        tickMarks.append(("program", CACurrentMediaTime()))
        // 3. Output 2–4 (only when something uses them)
        var busFrames: [Int: CVPixelBuffer] = [:]
        if let p = program { busFrames[1] = p }
        let full = CGRect(x: 0, y: 0, width: fmt.width, height: fmt.height)
        var sourceCache: [BusSource: CVPixelBuffer] = [:]
        func frame(for src: BusSource) -> CVPixelBuffer? {
            // an aux: that output's source (one level: an output never follows an output)
            if case .output(let n) = src {
                guard (2...4).contains(n), case let s = st.busSources[n - 2], s != src, !s.isOutput else { return nil }
                return frame(for: s)
            }
            if let f = sourceCache[src] { return f }
            var f: CVPixelBuffer?
            switch src {
            case .program:
                f = program
            case .clean:
                var clean = layers
                for i in 2..<MetalMixer.layerCount { clean[i] = LayerInput.empty }
                f = mixer?.render(layers: clean, t: t, transition: code, ftb: 0, under: under)
            case .programWithout(let m):
                // Program with some overlay channels left off (stinger and transition kept)
                var cl = layers
                var hides = false     // a left-off overlay that is showing now: only then a composite of its own
                for i in 0..<8 where m & UInt8(1 << i) != 0 {
                    if cl[2 + i].buffer != nil { hides = true }
                    cl[2 + i] = LayerInput.empty
                }
                f = (m == 0 || !hides) ? program : mixer?.render(layers: cl, t: t, transition: code, ftb: st.mes[0].ftb, masterFtb: st.master.ftb, under: under)
            case .overlaysAlpha, .overlaysAlphaStraight:
                var al = layers
                al[0] = LayerInput.empty; al[1] = LayerInput.empty; al[10] = LayerInput.empty   // A, B and the stinger (10)
                f = mixer?.render(layers: al, t: 0, transition: 0, ftb: st.mes[0].ftb, masterFtb: st.master.ftb, alphaOut: src == .overlaysAlpha ? 1 : 2)
            case .me(let n):
                // ME 1 is the program; ME 2 is drawn only here, so only when something shows it
                if n <= 1 { f = program }
                else if n == 2, let pre = me2Frame { f = pre }
                else if st.mes.indices.contains(n - 1) {
                    let m = st.mes[n - 1]
                    f = mixer?.render(layers: meLayers(m, master: st.master, t: t2, find: find), t: t2,
                                      transition: m.transitionActive ? m.transition.shaderCode : 0,
                                      ftb: m.ftb, masterFtb: st.master.ftb, under: below(m))
                } else {
                    // that ME is off: black, never the fallback to ME 1's program (a stray ME 2 off from a
                    // Stream Deck must not put the hall picture on the stream)
                    f = mixer?.render(layers: [LayerInput](repeating: .empty, count: MetalMixer.layerCount), t: 0, transition: 0, ftb: 0)
                }
            case .output:
                f = nil      // resolved above
            case .preview:
                f = mixer?.renderTiles([fullTile(pvw, rect: full)])
            case .input(let id):
                f = mixer?.renderTiles([fullTile(find(id), rect: full, air: true)])
            case .talent:
                f = nil
            case .multiview, .multiviewID:
                mvUsed.insert(src)
                // under load: repeat the last MultiView frame on skipped ticks (see MultiViewThrottle)
                // each MultiView on its own frame (offset by its index), so throttling spreads the work
                let k: Int = { if case .multiviewID(let id) = src { return st.multiViews.firstIndex { $0.id == id } ?? 0 }; return 0 }()
                if !mvThrottle.renders(tick: tick &+ Int64(k)), let last = mvLastFrames[src] {
                    f = last
                } else {
                    var mv = st.multiViews[0]
                    if case .multiviewID(let id) = src, let m = st.multiViews.first(where: { $0.id == id }) { mv = m }
                    finishGPU()      // MultiView scopes / meters may read Program on the CPU
                    f = renderMultiView(mv, ins: ins, st: st, onAir: unifiedTally ? onAir : nil, onME2: onME2, me2Yellow: me2Tally == .yellow, program: program, me2: me2Frame, pvw: pvw, fmt: fmt)
                    mvLastFrames[src] = f
                    if src == .multiview, mvSnapshot.force { mvSnapshot.frame = f }   // SnapshotMultiView hook only
                }
            }
            if let f = f { sourceCache[src] = f }
            return f
        }
        // Full-frame renders of single inputs (replay cameras, MultiCorder ISO) for this tick: one GPU pass for
        // all that are missing, shared between replay and ISO, reusing an output's .input(id) frame.
        var fullCache: [UUID: CVPixelBuffer] = [:]
        func fullFrames(_ ids: [UUID]) -> [UUID: CVPixelBuffer] {
            var missing: [UUID] = []
            for id in ids where fullCache[id] == nil {
                if let f = sourceCache[.input(id)] { fullCache[id] = f }
                else if find(id) != nil, !missing.contains(id) { missing.append(id) }   // a removed input: no frame
            }
            if !missing.isEmpty, let mixer = mixer {
                let r = mixer.renderTiles(batch: missing.map { [fullTile(find($0), rect: full)] })
                for (k, id) in missing.enumerated() { if let f = r[k] { fullCache[id] = f } }
            }
            var out: [UUID: CVPixelBuffer] = [:]
            for id in ids { if let f = fullCache[id] { out[id] = f } }
            return out
        }
        // Preview monitor: the preview input composed with its Position settings (shares the .preview bus frame)
        // Only when the preview input is actually repositioned/cropped/keyed — otherwise the monitor shows the
        // input directly (saves a full GPU pass + wait every frame).
        let composePreview = pvw.map { !$0.videoAdjust.isIdentityPlacement } ?? false
        previewComposed = composePreview
        if composePreview, let f = frame(for: .preview) { publish(previewSlot, f) }
        for b in 2...4 where neededBuses.contains(b) {
            if let f = frame(for: st.busSources[b - 2]) {
                busFrames[b] = f
                publish(busSlots[b - 1], f)
            }
        }
        // a turned display (VideoToolbox rotation reads the frame outside Metal): finish the GPU work first
        if let fsrc = st.fullscreenSource, let f = frame(for: fsrc) {
            if !st.fullscreenOrientation.isIdentity { finishGPU() }
            if let o = oriented(f, st.fullscreenOrientation, key: -1) { publish(fullscreenSlot, o) }
        }
        for (k, dsrc) in st.displaySources.enumerated() {
            if let dsrc = dsrc, let f = frame(for: dsrc) {
                if !st.displayOrientations[k].isIdentity { finishGPU() }
                if let o = oriented(f, st.displayOrientations[k], key: k) { publish(displaySlots[k], o) }
            }
        }
        // the one wait, then the frames go out (slots now; outputs, replay and ISO below see finished frames)
        if gpuDefer {
            mixer?.endDeferredWaits()
            for (slot, f) in pendingStores { slot.store(f) }
            pendingStores.removeAll(keepingCapacity: true)
        }

        tickMarks.append(("buses", CACurrentMediaTime()))
        // Tally (NDI sources)
        if tick % 5 == 0 {
            for i in ins {
                let onPgm: Bool
                if unifiedTally { onPgm = onAir.contains(i.id) } else {          // 2.6.0 rule
                    let onOverlay = st.mes[0].overlays.contains { $0.id == i.id && $0.alpha > 0 } || st.master.isOnAir(i.id)
                    onPgm = i.id == st.mes[0].programID || i.id == st.mes[0].under?.id || (st.mes[0].transitionActive && i.id == st.mes[0].previewID) || onOverlay
                }
                i.setTally(program: onPgm || onME2.contains(i.id), preview: st.mes.contains { $0.previewID == i.id })   // NDI has no yellow
            }
        }

        // 4. Audio
        // Master: what ME 1 and the Master Overlays show. ME 2's bus (when chosen): what ME 2 shows.
        let weights = audioWeights(st.mes[0].airWeights(t: t), master: st.master, ins: ins)
        var me2Audio: (bus: Int, weights: [UUID: Float])?
        if st.mes.count > 1, let b = st.me2AudioBus {
            me2Audio = (b, audioWeights(st.mes[1].airWeights(t: t2), master: st.master, ins: ins))
        }
        audioAccumulator += AudioMixer.rate * fmt.fpsDen
        let frames = audioAccumulator / fmt.fpsNum
        audioAccumulator -= frames * fmt.fpsNum
        tickMarks.append(("tally", CACurrentMediaTime()))
        if ins.contains(where: { $0.kind == .telestrator }) { TelePlayer.shared.tick() }      // only a signal: it draws on its own queue
        var delays = delayMap(ins, st)
        if delays != nil { noteDelays(&delays!, liveOuts, st) }
        var replayAudioIDs = ReplayEngine.shared.tickAudioIDs().union(delays?.delayInputs ?? [])
        for o in liveOuts { if case .some(.some(let id)) = o.ownSound { replayAudioIDs.insert(id) } }
        let n: Int
        if ownAudioClock {
            // 2.9.5 audioOwnClock: the audio clock thread mixes (audioBlock); here only the newest state goes to
            // it, and replay / ISO / the A/V analysis take this tick's `frames` from the rings it fills.
            minusScratch.removeAll(keepingCapacity: true)
            for o in liveOuts {
                let r = o.routing
                if let id = r.minus { minusScratch[id] = r.minus2 ?? id }
            }
            let cueIns = ins.compactMap { $0 as? VideoCueInput }
            let isoIDs = avs.map { Set(isos.keys).union(replayAudioIDs).union($0.isoIDs) } ?? Set(isos.keys).union(replayAudioIDs)
            let snap = ClockSnapshot(
                ins: avs?.test.map { ins + [$0 as InputSource] } ?? ins, weights: weights, me2: me2Audio, isoIDs: isoIDs, minus: minusScratch,
                outs: liveOuts, ftb: st.mes[0].ftb, me2Ftb: st.mes.count > 1 ? st.mes[1].ftb : 0, masterFtb: st.master.ftb, avs: avs,
                cuePumps: VideoCueEngine.players.map { p in (p, cueIns.filter { $0.player === p }.map { (output: $0.id, ring: $0.audio) }) },
                playerRing: ins.first { $0 is AudioPlayerInput }?.audio, delays: delays, buses: st.busSources)
            let tapIDs = isoIDs
            let wantPost = !isos.isEmpty && st.isoMasterAudio
            stateLock.lock()
            clockSnap = snap
            if clockTaps == nil || clockTaps!.ids != tapIDs || clockTaps!.hasPost != wantPost {
                clockTaps = ClockTaps(ids: tapIDs, post: wantPost, from: clockTaps)    // only when the set changes
            }
            let taps = clockTaps!
            stateLock.unlock()
            n = taps.take(frames: frames)
            if let avs { AVSyncTap.shared.recordAnalysed(avs, src: avs.rxPGM ? UnsafePointer(taps.masterPreOut) : avs.rx.flatMap { taps.isoOut($0) }, frames: n) }
            tickMarks.append(("audio", CACurrentMediaTime()))
            if ReplayEngine.shared.wantsFrames {
                let replayFrames = fullFrames(ReplayEngine.shared.renderCameraIDs)
                ReplayEngine.shared.renderHook(tick: tick, air: { c in ins.contains { ($0 as? ReplayInput)?.channel == c && st.isOnAir($0.id) } }, audio: UnsafePointer(taps.masterPreOut), frames: n,
                                               sourceAudio: { id in taps.isoOut(id) }) { id in
                    replayFrames[id]
                }
            } else { ReplayEngine.shared.fileHook() }
            tickTaps = taps
        } else {
            let cueIns = ins.compactMap { $0 as? VideoCueInput }
            for p in VideoCueEngine.players {   // also with no output: the decks never back up
                p.pumpAudio(into: cueIns.filter { $0.player === p }.map { (output: $0.id, ring: $0.audio) }, frames: frames)
            }
            // 2.9.6: one Audio Player input gets the sound (a second one from an old project stays silent: no doubling)
            AudioPlayerEngine.shared.pumpAudio(into: ins.first { $0 is AudioPlayerInput }?.audio, frames: frames)
            minusScratch.removeAll(keepingCapacity: true)
            for o in liveOuts {
                let r = o.routing
                if let id = r.minus { minusScratch[id] = r.minus2 ?? id }
            }
            n = audioMixer.mix(inputs: avs?.test.map { ins + [$0 as InputSource] } ?? ins, weights: weights, me2: me2Audio, frames: frames,
                                   isoIDs: avs.map { Set(isos.keys).union(replayAudioIDs).union($0.isoIDs) } ?? Set(isos.keys).union(replayAudioIDs),
                                    minus: minusScratch)
            if let avs { AVSyncTap.shared.afterMix(avs, mixer: audioMixer, frames: n) }
            tickMarks.append(("audio", CACurrentMediaTime()))
            captions.feed(UnsafePointer(audioMixer.bus(captions.feedBus)), frames: n)
            // Instant replay: record the selected cameras (program format) + master audio, feed live angles
            if ReplayEngine.shared.wantsFrames {
                // every replay camera in one GPU pass (one wait, not one per camera), reusing frames already drawn
                if ReplayTrace.on, let s = ReplayEngine.shared.renderCameraIDs.first.flatMap({ find($0)?.video }) { ReplayTrace.note(.camHook, Int64(s.frameCount)) }
                let replayFrames = fullFrames(ReplayEngine.shared.renderCameraIDs)
                ReplayEngine.shared.renderHook(tick: tick, air: { c in ins.contains { ($0 as? ReplayInput)?.channel == c && st.isOnAir($0.id) } }, audio: UnsafePointer(audioMixer.bus(0)), frames: n,
                                               sourceAudio: { [audioMixer] id in audioMixer.iso(id) }) { id in
                    replayFrames[id]
                }
            } else { ReplayEngine.shared.fileHook() }
            fadeBusesToBlack(frames: n, me1: st.mes[0].ftb, me2: st.mes.count > 1 ? st.mes[1].ftb : 0,
                             me2Bus: me2Audio?.bus, master: st.master.ftb)
        }

        // 5. Outputs
        for o in liveOuts {
            if let avs, let tsig = AVSyncTap.shared.override(avs, o) {   // A/V sync measure: flash + beep on this output only
                if let f = tsig.video.latest() { push(frame: f, to: o, fmt: fmt, tick: tick) }
                if !ownAudioClock, let p = audioMixer.iso(tsig.id) { o.pushAudio(p, frames: n) }
                continue
            }
            let r = o.routing
            // a directly chosen source: rendered once per frame (cached by source) and shared between outputs
            // shows a Delay channel, or did: nothing live instead, picture or sound. One that cannot be drawn is black, never Program.
            let shows = Self.delayPicture(r.source, bus: r.bus, buses: st.busSources)
            let late = delays?.sound(shows, output: o.id)
            let f: CVPixelBuffer?
            if (late != nil && !shows.fromProgram) || delays?.outputs.contains(o.id) == true {
                let src = r.source ?? ((2...4).contains(r.bus) ? st.busSources[r.bus - 2] : .program)
                f = late == .gone ? delayBlackFrame(fmt)        // a camera under a removed Delay layer is live
                    : (r.source == nil ? busFrames[r.bus] : nil) ?? frame(for: src) ?? delayBlackFrame(fmt)
            } else {
                f = r.source.flatMap { frame(for: $0) } ?? busFrames[r.bus] ?? program
            }
            if let f {
                push(frame: f, to: o, fmt: fmt, tick: tick)
            }
            if ownAudioClock {
                // the audio clock pushes this output's sound
            } else if let late, r.audioBus == 0 || late == .gone {
                // every track of a recording gets the delayed sound: the buses are live, and its picture is not
                let p = delayFeed(late, shows, ins: ins, ftb: (st.mes[0].ftb, st.mes.count > 1 ? st.mes[1].ftb : 0, st.master.ftb), frames: n,
                                  scratch: delayScratchRender, output: o.id)
                renderExtra.removeAll(keepingCapacity: true)
                for _ in r.extra { renderExtra.append(p) }
                o.pushAudio(p, extra: renderExtra, frames: n)
                renderExtra.removeAll(keepingCapacity: true)
            } else if let own = o.ownSound {
                if let id = own, let p = audioMixer.iso(id) { o.pushAudio(p, frames: n) }
            } else if let id = r.minus, let p = audioMixer.minus(id) {
                o.pushAudio(UnsafePointer(p), frames: n)
            } else if r.extra.isEmpty {
                o.pushAudio(UnsafePointer(audioMixer.bus(r.audioBus)), frames: n)
            } else {
                renderExtra.removeAll(keepingCapacity: true)      // 2.9.5: no new array per tick
                for b in r.extra { renderExtra.append(UnsafePointer(audioMixer.bus(b))) }
                o.pushAudio(UnsafePointer(audioMixer.bus(r.audioBus)), extra: renderExtra, frames: n)
                renderExtra.removeAll(keepingCapacity: true)
            }
        }

        // 6. MultiCorder ISO recordings: all ISO frames in one GPU pass (one wait instead of one per ISO);
        // an input already rendered full-frame this tick for an output or monitor is reused.
        if !isos.isEmpty {
            let list = Array(isos)
            let isoFrames = fullFrames(list.map(\.key))
            // #151 (PR #156): `isos` is this tick's copy; a stop / reopen may have removed (and be closing) a handle since.
            // The GPU wait above stays outside any lock; stateLock is held only for the copy, not during the pushes.
            isoPushLock.lock(); defer { isoPushLock.unlock() }
            stateLock.lock(); let open = isoOutputs; stateLock.unlock()
            for (id, h) in list where open[id] == h {
                guard let f = isoFrames[id] else { continue }
                mc_output_push_pixelbuffer(h, Unmanaged.passUnretained(f).toOpaque(), tick)
                // Master is live: a picture with a Delay in it gets the Delay's own sound, as on an output
                if st.isoMasterAudio, let late = delays?.sound(.input(id), output: id) {
                    var p: UnsafePointer<Float>?
                    if case .one(let d) = late { p = ownAudioClock ? tickTaps?.isoOut(d) : audioMixer.iso(d) }
                    mc_output_push_audio(h, p ?? Self.silence, Int32(n))
                } else if let taps = ownAudioClock ? tickTaps : nil {
                    if st.isoMasterAudio, let p = taps.masterPostOut { mc_output_push_audio(h, UnsafePointer(p), Int32(n)) }
                    else if !st.isoMasterAudio, let a = taps.isoOut(id) { mc_output_push_audio(h, a, Int32(n)) }
                } else if st.isoMasterAudio {
                    mc_output_push_audio(h, UnsafePointer(audioMixer.bus(0)), Int32(n))
                } else {     // no sound yet: silence, or its first sound lands at the start of the file, far ahead of its picture
                    mc_output_push_audio(h, audioMixer.iso(id) ?? Self.silence, Int32(n))
                }
            }
        }
    }

    private func push(frame f: CVPixelBuffer, to o: OutputChannel, fmt: VideoFormat, tick: Int64) {
        o.pushVideo(f, width: fmt.width, height: fmt.height, tick: tick)
    }

    /// Render thread: inputs whose picture is on air now — what any ME or the Master Overlays show
    /// (RenderState.isOnAir), plus what those show through layers, MultiLayout boxes and virtual inputs.
    /// The same rule as the main thread's isOnAir, so NDI tally, MultiView borders and the API agree.
    private static func onAirVideo(_ ins: [InputSource], _ isOnAir: (UUID) -> Bool) -> Set<UUID> {
        var stack = ins.map(\.id).filter(isOnAir)
        var seen = Set<UUID>()
        while let id = stack.popLast() {
            guard seen.insert(id).inserted, let i = ins.first(where: { $0.id == id }) else { continue }
            if let v = i as? VirtualInput, let o = v.originalID { stack.append(o) }
            for l in i.layersSnapshot where l.visible { if let c = l.inputID { stack.append(c) } }
        }
        return seen
    }

    /// 2.6.0 rule: what one ME shows directly (Program, the incoming side of a transition, visible overlays).
    private static func directlyLive(_ m: MEState) -> Set<UUID> {
        var ids: Set<UUID> = []
        if let p = m.programID { ids.insert(p) }
        if m.transitionActive, let p = m.previewID { ids.insert(p) }
        if let u = m.under { ids.insert(u.id) }
        for o in m.overlays where o.alpha > 0 { if let id = o.id { ids.insert(id) } }
        return ids
    }

    private func renderMultiView(_ mv: MultiViewConfig, ins: [InputSource], st: RenderState, onAir: Set<UUID>?, onME2: Set<UUID>, me2Yellow: Bool,
                                 program: CVPixelBuffer?,
                                 me2: CVPixelBuffer?, pvw: InputSource?, fmt: VideoFormat) -> CVPixelBuffer? {
        let rects = mv.layout.rects(width: CGFloat(fmt.width), height: CGFloat(fmt.height))
        let green: (Float, Float, Float) = (0.16, 0.72, 0.24)
        let red: (Float, Float, Float) = (0.86, 0.16, 0.16)
        let yellow: (Float, Float, Float) = (0.95, 0.75, 0.10)
        let gray: (Float, Float, Float) = (0.25, 0.25, 0.28)
        let bw = Float(max(2, fmt.height / 270))
        var tiles: [TileSpec] = []
        let targets = mv.cellTargets(inputIDs: ins.map(\.id))
        func tally(_ i: InputSource) -> (Float, Float, Float) {
            guard mv.showTally else { return gray }
            let live = onAir.map { $0.contains(i.id) }        // nil = 2.6.0 rule: Program and visible overlays
                ?? (i.id == st.mes[0].programID || i.id == st.mes[0].under?.id || st.mes[0].overlays.contains { $0.id == i.id && $0.alpha > 0 }
                    || st.master.isOnAir(i.id))
            if live { return red }
            if onME2.contains(i.id) { return me2Yellow ? yellow : red }
            return st.mes.contains { $0.previewID == i.id } ? green : gray
        }
        let below = mv.showLabels && mv.labelsBelow
        let labelH = MultiViewConfig.labelBarHeight(frameHeight: CGFloat(fmt.height))
        // only looked for while a test signal exists (a counter read: nothing per frame otherwise)
        let testOnAir = TestSignalInput.live > 0
            && (st.mes[0].programID.map { pid in ins.contains { $0.id == pid && $0 is TestSignalInput } } ?? false)
        let testWarning = testOnAir ? "⚠ " + L("테스트 신호").uppercased() : ""
        // 2.8.7: a level meter on a cell's right edge — solid tiles (no buffer, all border), green / yellow / red
        func solid(_ rect: CGRect, _ c: (Float, Float, Float)) {
            guard rect.width >= 1, rect.height >= 1 else { return }
            tiles.append(TileSpec(buffer: nil, params: LayerParams(), rect: rect, borderColor: c,
                                  borderWidth: Float(max(rect.width, rect.height))))
        }
        func meterBar(x: CGFloat, bottom: CGFloat, w: CGFloat, h: CGFloat, level: Float) {
            let f = MultiViewExtras.fraction(level: level)
            let y0 = MultiViewExtras.yellowAt, r0 = MultiViewExtras.redAt
            solid(CGRect(x: x, y: bottom - h * CGFloat(min(f, y0)), width: w, height: h * CGFloat(min(f, y0))), (0.16, 0.78, 0.3))
            if f > y0 { solid(CGRect(x: x, y: bottom - h * CGFloat(min(f, r0)), width: w, height: h * CGFloat(min(f, r0) - y0)), (0.95, 0.8, 0.15)) }
            if f > r0 { solid(CGRect(x: x, y: bottom - h * CGFloat(f), width: w, height: h * CGFloat(f - r0)), (0.92, 0.2, 0.2)) }
        }
        func edgeMeter(_ r: CGRect, _ lv: (Float, Float), labelOnPicture: Bool) {
            let inset = CGFloat(bw) + 4
            let w = max(3, (r.width * 0.014).rounded())
            // stops above a label on the picture (labels are drawn last and would cover its green part)
            let h = r.height - 2 * inset - (labelOnPicture ? labelH : 0)
            guard h > 8 else { return }
            let x = r.maxX - inset - 2 * w - 1
            let bottom = r.minY + inset + h
            solid(CGRect(x: x - 2, y: r.minY + inset - 2, width: 2 * w + 5, height: h + 4), (0.05, 0.05, 0.05))
            meterBar(x: x, bottom: bottom, w: w, h: h, level: lv.0)
            meterBar(x: x + w + 1, bottom: bottom, w: w, h: h, level: lv.1)
        }
        // 3.0.8: Replay's decks and cameras with the time of day of their picture
        var replayMarks: ReplayPictureMarks?
        func replayCell(_ idx: Int, _ target: String, _ m: ReplayPictureMarks, _ r: CGRect) {
            var t: TileSpec
            var frame = m.head
            if target.hasPrefix("deck") {
                let c = target == "deckB" ? 1 : 0
                t = TileSpec(buffer: ReplayEngine.shared.deckSlots[c].latest(), params: LayerParams(), rect: r)
                t.borderColor = c == 0 ? red : (0.15, 0.39, 0.92)
                t.label = ReplayCombined.deckLabel(c, m.decks[c])
                frame = m.decks[c].frame
            } else {
                let k = max(0, min(3, (Int(target.suffix(1)) ?? 1) - 1))
                t = fullTile(m.cams[k].flatMap { id in ins.first { $0.id == id } }, rect: r)
                t.borderColor = gray
                t.label = "CAM \(k + 1)" + (m.recording && m.cams[k] != nil ? "  ● REC" : "")
                if m.cams[k] == nil { frame = -1 }
            }
            if let own = mv.customLabel(idx) { t.label = own }
            t.labelBelow = below
            t.labelCentered = mv.centerLabels
            t.borderWidth = bw
            if !mv.labelShown(idx) { t.label = nil }
            tiles.append(t)
            if frame >= 0, let at = ReplayEngine.shared.wallTime(frame) {
                tiles += ReplayCombined.shared.clock(ReplayClock.day(at, fps: ReplayEngine.shared.frameRate), in: r, inset: CGFloat(bw) + 4)
            }
        }
        for (idx, cell) in rects.enumerated() {
            var t: TileSpec
            let r = below ? MultiViewConfig.labelBelowRects(cell: cell, labelHeight: labelH).picture : cell
            if let sp = mv.special(idx) {   // 2.8.7: scope / audio meters (the slot is .empty)
                let ex = MultiViewExtras.shared
                switch sp.kind {
                case .scope:
                    t = TileSpec(buffer: ex.scopeFrame(target: sp.target, scope: sp.scope, engine: self), params: LayerParams(), rect: r)
                    let k = sp.target == "program" || sp.target == "preview" ? nil
                        : UUID(uuidString: sp.target).flatMap { id in ins.firstIndex { $0.id == id } }
                    let name = k.map { ins[$0].nameSnapshot } ?? ""
                    if let c = scopeLabels[sp], c.k == k, c.name == name {
                        t.label = c.label
                    } else {
                        let what = sp.target == "program" ? "PROGRAM" : sp.target == "preview" ? "PREVIEW"
                            : k.map { "\($0 + 1)  \(ins[$0].nameSnapshot)" } ?? "—"
                        let label = sp.scopeName + "  " + what
                        if scopeLabels.count > 64 { scopeLabels.removeAll() }
                        scopeLabels[sp] = (k, name, label)
                        t.label = label
                    }
                case .audio:
                    t = TileSpec(buffer: ex.audioPanel(engine: self), params: LayerParams(), rect: r)
                    t.label = "AUDIO"
                case .replay:
                    let m = replayMarks ?? ReplayEngine.shared.pictureMarks(drawn: true)
                    replayMarks = m
                    replayCell(idx, sp.target, m, r)
                    continue
                }
                t.borderColor = gray
                if let own = mv.customLabel(idx) { t.label = own }
                t.labelBelow = below
                t.labelCentered = mv.centerLabels
                t.borderWidth = bw
                if !mv.labelShown(idx) { t.label = nil }
                tiles.append(t)
                continue
            }
            switch targets[idx] {
            case .preview:
                t = fullTile(pvw, rect: r)
                t.borderColor = mv.showTally ? green : gray
            case .program:
                t = TileSpec(buffer: program, params: LayerParams(), rect: r)
                t.borderColor = mv.showTally ? red : gray
            case .input(let id):
                guard let k = ins.firstIndex(where: { $0.id == id }) else {
                    t = TileSpec(buffer: nil, params: LayerParams(), rect: r); t.borderColor = gray; break
                }
                let i = ins[k]
                t = fullTile(i, rect: r)
                t.borderColor = tally(i)
                t.label = MultiViewConfig.defaultLabel(.input(id), number: k + 1, name: i.nameSnapshot)
            case .talent:
                t = TileSpec(buffer: TalentFrames.shared.latest, params: LayerParams(), rect: r)
                t.borderColor = gray
            case .me2:
                t = TileSpec(buffer: st.mes.count > 1 ? me2 : nil, params: LayerParams(), rect: r)
                t.borderColor = mv.showTally ? red : gray
            case .me2Preview:
                let id = st.mes.count > 1 ? st.mes[1].previewID : nil
                t = fullTile(id.flatMap { pid in ins.first { $0.id == pid } }, rect: r)
                t.borderColor = mv.showTally ? green : gray
            case .empty, .auto:   // .auto never comes out of cellTargets
                t = TileSpec(buffer: nil, params: LayerParams(), rect: r)
                t.borderColor = gray
            }
            if t.label == nil {
                let pvwName = targets[idx] == .preview ? pvw?.nameSnapshot : nil
                t.label = MultiViewConfig.defaultLabel(targets[idx], number: nil, name: pvwName, simple: mv.simpleLabels)
            }
            if let own = mv.customLabel(idx) { t.label = own }
            // Video Call input: the guest on it, and LIVE while their sound stays open
            if case .input(let gid) = targets[idx], let extra = GuestCallEngine.tileLabel(gid) {
                t.label = (t.label.map { $0 + " · " } ?? "") + extra.name
                t.labelLive = extra.live
            }
            t.labelBelow = below
            t.labelCentered = mv.centerLabels
            t.borderWidth = bw
            if !mv.labelShown(idx) { t.label = nil }
            // a test signal on air: say so on the Program cell and on its own cell, labels on or off (2.8.8)
            if testOnAir {
                switch targets[idx] {
                case .program: t.label = testWarning; t.labelLive = true
                case .input(let id) where id == st.mes[0].programID: t.label = testWarning; t.labelLive = true
                default: break
                }
            }
            tiles.append(t)
            if !mv.meterCells.isEmpty, mv.meterShown(idx) {
                let onPic = t.label != nil && !below
                switch targets[idx] {
                case .input(let id): edgeMeter(r, audioMixer.meter(for: id), labelOnPicture: onPic)
                case .preview: if let p = pvw { edgeMeter(r, audioMixer.meter(for: p.id), labelOnPicture: onPic) }
                case .program: edgeMeter(r, audioMixer.master, labelOnPicture: onPic)
                default: break
                }
            }
        }
        if mv.layout == .replay, let m = replayMarks, m.code, let c = ReplayCombined.shared.code(m, width: fmt.width, height: fmt.height) { tiles.append(c) }
        return mixer?.renderTiles(tiles, view: mv.id)
    }

    private func publishStats() {
        stateLock.lock()
        let avg = renderMsCount > 0 ? renderMsAccum / Double(renderMsCount) : 0
        let peak = renderMsMax
        renderMsAccum = 0
        renderMsCount = 0
        renderMsMax = 0
        let dropped = droppedCount
        droppedRawTicks = droppedRawCount
        let marks = slowTickMarks, mStart = slowTickStart, mEnd = slowTickEnd, waits = slowTickWaits
        stateLock.unlock()
        slowTickReport = Self.formatTickMarks(marks, start: mStart, end: mEnd)
            + waits.map { String(format: "; GPU: began after %.1f, worked %.1f, noticed after %.1f", $0.queue * 1000, $0.gpu * 1000, $0.wake * 1000) }.joined()
        // light smoothing so the number is readable (vMix shows a similar averaged figure)
        renderMs = renderMs == 0 ? avg : renderMs * 0.6 + avg * 0.4
        renderMsPeak = peak
        uiStallMs = max(0, uiMaxGap)
        uiMaxGap = 0
        SystemHealth.shared.engine = self
        SystemHealth.shared.feed(stallMs: uiStallMs)
        MonitorRenderer.publishDrawStats()
        if dropped > droppedTicks {
            if dropTimes.last.map({ Date().timeIntervalSince($0.t) > 5 }) ?? true {      // where the slowest picture of this second spent its time
                AppLog.info("Program dropped \(dropped - droppedTicks) picture(s); slowest \(String(format: "%.1f", peak)) ms: \(slowTickReport)")
            }
            dropTimes.append((Date(), dropped - droppedTicks))
            dropTimes.removeAll { $0.t < Date().addingTimeInterval(-600) }
        }
        droppedTicks = dropped
        for o in outputs + remoteOutputs { o.refreshStats() }   // Remote Studio's SEND bitrate too
        recordingSafety.update(self)   // [Recording safety hook]
        stateLock.lock(); let isoOpen = isoOutputs; stateLock.unlock()       // closed only after this thread took them out: asked without the lock
        let isoNow = isoOpen.map { (id, h) -> (UUID, OpaquePointer, mc_output_stats) in
            var st = mc_output_stats(); mc_output_get_stats(h, &st)
            return (id, h, st)
        }
        for (id, h, st) in isoNow { EncoderLoss.note(.multiCorder, output: h, name: "MultiCorder " + (input(withID: id)?.name ?? ""), stats: st) }
        FrameLossNotice.shared.update(self)
        RecordingStop.shared.update(self)
        EncodeWarning.shared.refresh()
        StatusLight.shared.update(self)     // 3.0.7: after the two above, it reads them
        // 2-minute health history for the Statistics graphs
        var rtt = 0.0, loss = 0.0
        for case let f as FFmpegInput in inputs {
            if let s = f.srtStats() { rtt = max(rtt, s.rttMs); loss = max(loss, s.lossPercent) }
        }
        for o in outputs where o.running {
            if let s = o.srtStats() { rtt = max(rtt, s.rttMs); loss = max(loss, s.lossPercent) }
        }
        let kbps = outputs.filter { $0.running && $0.config.kind == .stream }.reduce(0) { $0 + $1.lastKbps }
        stats.history.append(HealthHistory.Sample(time: Date(), renderAvgMs: avg, renderMaxMs: peak,
                                                  droppedFrames: max(0, dropped - lastDroppedForHistory),
                                                  streamKbps: kbps, srtRttMs: rtt, srtLossPct: loss,
                                                  uiStallMs: uiStallMs, lostInputs: lostInputs.count))
        lastDroppedForHistory = dropped
        if audioOutputSub == nil {
            // bus routes / headphones that lost their device (or came back) → message bar
            audioOutputSub = audioMixer.$outputStatus.removeDuplicates().receive(on: DispatchQueue.main)
                .sink { [weak self] s in if !s.isEmpty { self?.lastMessage = s } }
        }
        let top = childChanges.sorted { $0.value > $1.value }.prefix(3)
            .map { "\(self.input(withID: $0.key)?.name ?? "out")=\($0.value)" }.joined(separator: ",")
        uiUpdateReport = "\(engineChangeCount) [\(top)]"
        engineChangeCount = 0
        childChanges.removeAll()
        // vMix Alert "LOW VOLUME": master below −50 dBFS for 5 s while something is on air
        let m = audioMixer.master
        // only matters while something actually goes out (stream / record / external)
        let goingOut = outputs.contains { $0.running } || multiCorderOn
        if goingOut && max(m.0, m.1) < 0.00316 && programID != nil { quietSeconds += 1 } else { quietSeconds = 0 }
        let low = quietSeconds >= 5
        if low != lowVolumeAlert { lowVolumeAlert = low }
        scheduler.tick(self)
        rundown.tick(self)
        monitorTick(droppedTotal: dropped)
        stats.tick &+= 1
    }
    @ObservationIgnored private var lastDroppedForHistory = 0

    /// Once a second: SRT link history, blackbox, recording disk estimate.
    private func monitorTick(droppedTotal: Int) {
        srtMonitor.sample(self, blackbox: blackbox)
        let onAir = outputs.contains { $0.running } || multiCorderOn
        if onAir { blackbox.tick(program: programSlot.latest()) }
        if onAir && droppedTotal > lastDropForBlackbox {
            blackbox.record(.frameDrop, Lf("렌더러 프레임 드롭 %@개", "\(droppedTotal - lastDropForBlackbox)"))
        }
        lastDropForBlackbox = droppedTotal
        // 2.9.6: continuing problems are conditions: one incident while they last (and repeats within 5 min),
        // a summary when they end (was a new incident folder every 10 s)
        var active: [String: (kind: Blackbox.Kind, detail: String, attachment: (String, String)?)] = [:]
        if onAir && lowVolumeAlert { active["silence"] = (.silence, L("Master 무음 5초 이상"), nil) }
        for o in outputs where o.running && o.health == .failing {
            active["out:\(o.id)"] = (.outputError, Lf("%@: %@", o.config.name, o.firstMessageLine),
                                     o.message.contains("\n") ? ("output.txt", o.message) : nil)
        }
        blackbox.conditionsTick(active)
        // recording time left
        let recs = outputs.filter { $0.running && $0.config.kind == .record }
        if recs.isEmpty && !multiCorderOn || RecordingStop.shared.rec {      // 3.0.2: no time left to show while nothing records
            if !recordRemaining.isEmpty { recordRemaining = "" }
        } else {
            // 3.0.2: the first disk to be full, the same figure as the Record window and the warning
            if let secs = recordingSafety.lowestRemainingSeconds {
                let t = secs >= 3600 ? String(format: L("녹화 %.1f시간 남음"), secs / 3600) : String(format: L("녹화 %.0f분 남음"), secs / 60)
                if t != recordRemaining { recordRemaining = t }
            } else if !recordRemaining.isEmpty { recordRemaining = "" }
        }
    }
    @ObservationIgnored private var tickMarks: [(String, CFTimeInterval)] = []
    @ObservationIgnored private var audioClock: AudioBlockClock?                     // main
    /// Set before the render thread starts and cleared after it ended: constant while it runs.
    @ObservationIgnored private var ownAudioClock = false
    @ObservationIgnored private var clockSnap: ClockSnapshot?                         // stateLock
    @ObservationIgnored private var clockTaps: ClockTaps?                             // stateLock
    @ObservationIgnored private var tickTaps: ClockTaps?                              // render thread
    /// 2.9.5: slot stores held back until the tick's single GPU wait (render thread).
    @ObservationIgnored private var pendingStores: [(VideoSlot, CVPixelBuffer)] = { var a: [(VideoSlot, CVPixelBuffer)] = []; a.reserveCapacity(16); return a }()
    /// Option (Settings > Engine, off): one GPU wait per frame. Off = the 2.9.4 path (a wait after every pass), which
    /// kept NDI loopback audio steadier in the 2.9.5 soak A/B. `legacyGPUWaits` still forces the old path. Read at launch.
    static let singleGPUWaitKey = "singleGPUWait"
    static let legacyGPUWaits = !UserDefaults.standard.bool(forKey: singleGPUWaitKey)
        || UserDefaults.standard.bool(forKey: "legacyGPUWaits")                         // render thread
    @ObservationIgnored private var slowTickMarks: [(String, CFTimeInterval)] = { var a: [(String, CFTimeInterval)] = []; a.reserveCapacity(16); return a }()   // stateLock
    @ObservationIgnored private var slowTickStart: CFTimeInterval = 0   // stateLock
    @ObservationIgnored private var slowTickWaits: [(queue: Double, gpu: Double, wake: Double)] = []   // stateLock
    @ObservationIgnored private var slowTickEnd: CFTimeInterval = 0     // stateLock
    private static func formatTickMarks(_ marks: [(String, CFTimeInterval)], start: CFTimeInterval, end: CFTimeInterval) -> String {
        guard end > start else { return "" }
        var prev = start, parts: [String] = []
        for (n, t) in marks { parts.append(String(format: "%@ %.1f", n, (t - prev) * 1000)); prev = t }
        parts.append(String(format: "rest %.1f", (end - prev) * 1000))
        return parts.joined(separator: ", ")
    }
    @ObservationIgnored private(set) var slowTickReport = ""                        // main
    @ObservationIgnored private var quietSeconds = 0
    /// Shown on the Output monitor only (never in recordings/streams), like vMix Alerts.
    private(set) var lowVolumeAlert = false

    // MARK: Project files

    func makeProject() -> ProjectFile {
        // Audio Unit plugins: what was set in their own windows lives in the units — copy it into the slots
        let configs = inputs.map { i -> InputConfig in
            var c = i.currentConfig()
            if !c.audioFX.au.isEmpty { c.audioFX.au = AUHost.shared.withStates(c.audioFX.au) }
            return c
        }
        let saved = ProjectOutputs.split(outputs.map { $0.config })
        var p = ProjectFile(formatID: format.id,
                            inputs: configs,
                            outputs: saved.plain,
                            programIndex: inputs.firstIndex { $0.id == programID },
                            previewIndex: inputs.firstIndex { $0.id == previewID },
                            transitions: transitionSlots,
                            masterVolume: masterVolume)
        p.addedOutputs = saved.added
        p.interlaced = scanInterlaced ? true : nil
        p.busSettings = busSettings.map { var b = $0; if !b.fx.au.isEmpty { b.fx.au = AUHost.shared.withStates(b.fx.au) }; return b }
        p.ducking = ducking
        p.replay = ReplayEngine.shared.settings
        p.videoCue = VideoCueEngine.shared.list
        p.guestRoom = GuestCallEngine.shared.room
        p.intercom = IntercomEngine.shared.docToSave
        let vcLists = VideoCueEngine.shared.allLists
        p.videoCueLists = vcLists.count > 1 ? vcLists : nil      // one list: as before (older builds read videoCue)
        p.videoCueShown = vcLists.count > 1 ? VideoCueEngine.shared.shown : nil
        p.videoCuePlayers = VideoCuePlayerFile.save(VideoCueEngine.players.dropFirst().map { ($0.allLists, $0.shown, !$0.outputs.isEmpty) })
        let ap = AudioPlayerEngine.shared.doc
        p.audioPlayer = ap == AudioPlayerDoc() ? nil : ap       // unused: not written (older builds ignore it anyway)
        p.macroPanel = MacroPanel.shared.saved
        let pr = PrompterEngine.shared.doc
        p.prompter = pr          // always: profile settings (and the view links' ids) survive with an empty script
        p.busSources = busSources.map(\.forOlderBuilds)
        if busSources.contains(where: { if case .me = $0 { return true }; return false }) { p.busSourcesME = busSources }
        p.delayOnMixes = delayOnMixes == DelayOption.mixesDefault ? nil : delayOnMixes
        p.multiViews = multiViews
        p.stingers = stingers
        p.multiCorder = multiCorderSettings
        p.overlaySettings = overlaySettings
        p.titleDesk = TitleDeskEngine.shared.saved(inputs: inputs)
        p.dataSources = dataSources.configs
        p.dataBindings = dataSources.bindings
        p.schedule = scheduler.actions
        p.rundown = rundown.items
        p.me2 = me2
        p.master = master
        p.bottomLayout = bottomLayout.forSaving(mixerPoppedOut: ModulesLayout.on && AudioMixerWindow.open > 0)
        p.name = projectName.isEmpty ? nil : projectName
        return p
    }

    /// 3.0.1: counts project loads — a non-modal question answered later acts only if the project is still the same.
    private(set) var projectGeneration = 0

    /// 3.0.2: what opening another project or quitting would stop. The MultiCorder counts too, also when it runs alone.
    /// 3.0.8: and the pictures that go to the other Mac (Mac link): they may be on air there.
    var anyOutputRuns: Bool { outputs.contains { $0.running } || multiCorderOn || remoteOutputs.contains { $0.running && $0.macLink && !$0.onlyLook } }
    /// Pictures that go to guests or the other Mac; not the small one that only its Video Cue window shows.
    var remoteSends: Bool { remoteOutputs.contains { $0.running && !$0.onlyLook } }
    /// 3.0.2: also a picture on a monitor / LED wall or Remote Studio: quitting asks then too.
    var anythingGoesOut: Bool { anyOutputRuns || remoteSends || FullscreenOutput.shared.isShowing || DisplayMap.shared.showingCount > 0 }

    func load(project: ProjectFile) {
        projectGeneration &+= 1
        EncodeWarning.shared.drop()
        AVSyncTap.shared.abortMeasure(L("프로젝트를 열어 측정을 멈췄습니다."))   // B1: never carry a test signal over
        snapshotForceBus2 = false          // SnapshotMultiView test hook never carries over
        // Load Chromium before ANYTHING of the project starts a decoder: dlopen runs CEF's static initialisers,
        // which hook malloc, and a decoder thread freeing memory at that moment crashed in them (EXC_BREAKPOINT in
        // CEF, ~1 launch in 12 with a browser input). The Video Cue lists below start their background / deck
        // decoders, so this must come first (2.6.0 had it after them).
        // 2.9.5: mc_web_init only starts a Chromium loaded at launch (never loads it now); otherwise WebKit is used
        if Thread.isMainThread, ChromiumLoad.loaded, project.inputs.contains(where: { $0.kind == .browser && !$0.browserUseWebKit }) {
            _ = mc_web_init()
        }
        for o in outputs { o.stop() }
        stopMultiCorder()
        outputs.removeAll()
        let old = inputs
        // #154: what removeInput does for one input. Their windows showed a stopped source, the tables kept the old ids.
        for i in old { InputMonitorWindow.close(i.id); ARFollowWindow.close(i.id) }
        inputs.removeAll()
        childSubscriptions.removeAll()
        outputWatchIDs.removeAll(); tileTallies.removeAll(); freezeFixes.removeAll()
        syncRenderLists()
        // the monitors, Display outputs and windows stay open: they go on with the new project (they froze on the old picture)
        withState { s in
            var n = RenderState()
            n.fullscreenSource = s.fullscreenSource; n.fullscreenOrientation = s.fullscreenOrientation
            n.displaySources = s.displaySources; n.displayOrientations = s.displayOrientations
            n.me2Monitors = s.me2Monitors
            s = n
        }
        programChangeHandled = false
        // a transition, stinger or waiting switch of the old project must not go on in the new one
        transitioning = false; tbar = 0; tbarHeld = false
        stateLock.lock(); stingerCutAction = nil; stateLock.unlock()
        directTakeTimer?.invalidate(); directTakeTimer = nil
        stingerPreviewTimer?.invalidate(); stingerPreviewTimer = nil
        layoutExitToken = nil; pendingSwitchToken = UUID(); audioWaitToken = nil; waitingPreview = nil
        stingerRestoreLoop = nil; stingerStoppedAt = nil; me2StingerRestoreLoop = nil; me2StingerStoppedAt = nil
        failover = FailoverTrail(); me2Air = []
        takenTitles = []; stingerTaken = [:]; overlayWaits = [:]; stingerAlone = [:]; titlesOnAir = []; goingOut = [:]; cutTitles = [:]; below = [:]; afterBelow = []; belowBackup = nil; ARFollowEngine.shared.below = nil
        volumeFades.removeAll()
        lastClosed = nil; undoTitle = nil       // Undo would bring an input of the old project back
        programID = nil
        previewID = nil
        overlayIDs = Array(repeating: nil, count: SwitcherEngine.overlayCount)
        overlayOn = Array(repeating: false, count: SwitcherEngine.overlayCount)
        ftbOn = false
        me2 = nil
        master = MasterPanel()
        stingerActive = nil
        old.forEach { $0.willStop() }
        // files: per disk. One on a network disk that hangs must not keep the others open (their ports are needed again now).
        let files = old.filter { $0 is FFmpegInput && $0.kind == .media }, rest = old.filter { !($0 is FFmpegInput && $0.kind == .media) }
        for f in files { VolumeQueues.closes.async(f.config.url) { f.stop() } }
        DispatchQueue.global(qos: .userInitiated).async { rest.forEach { $0.stop() } }
        AUHost.shared.projectWillLoad()     // [Audio Units] the file's plugin settings, not the last session's
        // Remote Studio outputs survive a project load; a running one would block the format change,
        // so stop them around it and send again in the new format.
        let newFormat = VideoFormat.preset(id: project.formatID)
        let resend = newFormat == format && (project.interlaced ?? false) == interlaced ? [OutputChannel]() : remoteOutputs.filter { $0.running }
        resend.forEach { stopOutput($0) }
        _ = setFormat(newFormat)
        _ = setInterlaced(project.interlaced ?? false)
        if resend.map({ startOutput($0) }).contains(where: { $0 != nil }) {   // start every one, then report
            lastMessage = L("원격 스튜디오 송출을 다시 시작하지 못했습니다. 원격 스튜디오 창에서 다시 연결하세요")
        }
        if let t = project.transitions, t.count == 4 { transitionSlots = t }
        // a file without buses (old) gets a new project's: names, mutes and plugins of the last project must not stay
        var buses = [BusSettings](repeating: BusSettings(), count: AudioMixer.busCount)
        for (k, b) in (project.busSettings ?? []).prefix(buses.count).enumerated() { buses[k] = b }
        busSettings = buses
        ducking = project.ducking ?? DuckSettings()
        ReplayEngine.shared.loadProject(project.replay)       // its cameras: projectInputsReady below
        VideoCueEngine.shared.load(project.videoCue ?? VideoCueList(), lists: project.videoCueLists, shown: project.videoCueShown ?? 0)
        MacroPanel.shared.load(project.macroPanel, modules: project.bottomLayout?.modules ?? [], engine: self)
        AudioPlayerEngine.shared.load(project.audioPlayer)       // stopped: nothing plays on load
        let more = project.videoCuePlayers ?? []
        // players the file doesn't have (made in the last project) start empty
        // … and so do players only an input names (each player gets its backdrop from load)
        let named = project.inputs.filter { $0.kind == .videoCue }.map(\.cuePlayer).max() ?? 1
        for n in stride(from: 2, through: max(VideoCueEngine.players.count, more.count + 1, named), by: 1) {
            let f = more.indices.contains(n - 2) ? more[n - 2] : VideoCuePlayerFile(lists: [VideoCueList()], shown: 0)
            let k = min(max(0, f.shown), max(0, f.lists.count - 1))
            VideoCueEngine.player(n).load(f.lists.indices.contains(k) ? f.lists[k] : VideoCueList(), lists: f.lists, shown: k)
        }
        GuestCallEngine.shared.load(project.guestRoom)
        IntercomEngine.shared.load(project.intercom)
        PrompterEngine.shared.load(project.prompter)        // opens paused at the start
        masterVolume = project.masterVolume ?? masterVolume
        // 2.9.4: four stingers; an older project's single one stays Stinger 1
        var st = project.stingers ?? []
        if st.count > Self.stingerCount { st = Array(st.prefix(Self.stingerCount)) }
        while st.count < Self.stingerCount { st.append(StingerConfig()) }
        stingers = st
        // 3.0.2: a file without them: the settings of that time, not those of the project open before
        var mc = project.multiCorder ?? .before302
        mc.folder = DefaultsMigration.modernize(mc.folder)
        multiCorderSettings = mc
        // a file without them (New Project): the defaults, as the render state was just reset to — else the panel
        // kept the last project's PIP while the output showed full screen
        var migrated = [OverlaySettings](repeating: OverlaySettings(), count: SwitcherEngine.overlayCount)
        for (i, setting) in (project.overlaySettings ?? []).prefix(SwitcherEngine.overlayCount).enumerated() { migrated[i] = setting }
        overlaySettings = migrated
        dataSources.load(project.dataSources ?? [], project.dataBindings ?? [])
        TitleDeskEngine.shared.load(project.titleDesk, inputs: inputs)
        TitleDeskEngine.shared.attach(self)
        scheduler.load(project.schedule ?? [])
        rundown.load(project.rundown ?? [])
        bottomLayout = project.bottomLayout ?? .standard      // before modules: just the mixer
        projectName = project.name ?? ""
        // Older sessions left every previously selected file decoding after it went off-air.
        // Migrate media sources to pause-on-leave so background clips do not consume decoder,
        // audio-mix, and memory bandwidth while the operator is working with another source.
        let loadedInputs = project.inputs.map { source -> InputConfig in
            var source = source
            if project.version < 4 && source.kind == .media { source.autoPause = true }
            return source
        }
        for var c in loadedInputs {
            if let n = AppLanguage.localizedDefaultName(c.name, kind: c.kind, template: c.title?.template) { c.name = n }   // 3.0.1: default names follow the language
            let input = InputSource.make(c)
            inputs.append(input)
            watch(input.id, input.objectWillChange)
            input.start()
        }
        ReplayEngine.shared.projectInputsReady()
        // NDI / OMT: one sender per name. A saved project with the same name on two outputs still opens;
        // the later ones are renamed "Name (2)", "Name (3)" … (logged), so each can start.
        var netNames: [OutputKind: Set<String>] = [:]
        for var c in ProjectOutputs.merge(project.outputs, project.addedOutputs) {
            if c.hasNetName {
                var used = netNames[c.kind] ?? []
                if used.contains(c.sentName) {
                    let old = c.netName
                    var n = 2
                    while used.contains(OutputConfig.numbered(old, " (\(n))", c.kind)) { n += 1 }
                    c.netName = OutputConfig.numbered(old, " (\(n))", c.kind)
                    AppLog.info("Output \(c.name): \(c.kind.rawValue) name '\(old)' already used by another output, renamed to '\(c.netName)'")
                }
                used.insert(c.sentName)
                netNames[c.kind] = used
            }
            let o = OutputChannel(config: c)
            outputs.append(o)
            watch(o.id, o.objectWillChange, output: true)
        }
        if let bs = project.busSourcesME ?? project.busSources, bs.count == 3 { busSources = bs } else { busSources = [.preview, .multiview, .clean] }
        delayOnMixes = project.delayOnMixes ?? DelayOption.mixesDefault
        multiViews = (project.multiViews?.isEmpty == false) ? project.multiViews! : [.standard()]
        // a source that is not in the file: saved while an output was held black (removeInput). It stays black and silent.
        let there = Set(inputs.map(\.id))
        for s in outputs.compactMap(\.config.source) + busSources {
            if case .input(let id) = s, !there.contains(id) { withState { $0.delayInputs.insert(id) } }
        }
        // the same for a virtual copy of an input that is gone: a black picture, so no live sound with it
        for o in outputs {
            let s = o.config.source ?? ((2...4).contains(o.config.bus) ? busSources[o.config.bus - 2] : .program)
            if case .input(let id) = s, let lost = (inputs.first { $0.id == id } as? VirtualInput)?.originalID, !there.contains(lost) {
                withState { $0.delayInputs.insert(lost); $0.delayOutputs.insert(o.id) }
            }
        }
        syncRenderLists()
        if let pi = project.programIndex, inputs.indices.contains(pi) { cutDirect(inputs[pi].id) }
        if let vi = project.previewIndex, inputs.indices.contains(vi) { setPreview(inputs[vi].id) }
        restoreME2(project.me2, master: project.master)
    }
}

// MARK: ME 2 and Master Overlays (main thread)

extension SwitcherEngine {
    /// Switches the second ME on (starting with ME 1's Program and Preview) or off.
    func setME2Enabled(_ on: Bool) {
        guard on != (me2 != nil) else { return }
        if on {
            var p = MEPanel()
            p.programID = programID
            p.previewID = previewID
            // overlay 1–4 start set up like ME 1's (off)
            for c in 0..<MEPanel.overlayCount where destination(of: overlayIDs[c]) != .me1Only {
                p.overlayIDs[c] = overlayIDs[c]
                p.overlaySettings[c] = overlaySettings[c]
            }
            installME2(p)
        } else {
            // Master Overlays and Master FTB belong to ME 2: they fade out with it (no frozen PIP, no black left over)
            for c in 0..<MasterState.overlayCount where master.overlayOn[c] { masterOverlayOut(c + 1) }
            withState { s in
                s.mes = [s.mes[0]]
                s.me2AudioBus = nil       // the bus's own sends ramp back in (AudioMixer parks them at 0)
                s.master.ftbTarget = 0
            }
            master.ftbOn = false
            me2 = nil
        }
        refreshME2Air()
        switchEvents.send()
    }

    private func installME2(_ p: MEPanel) {
        withState { s in
            var m = MEState()
            m.programID = p.programID
            m.previewID = p.previewID
            for (i, o) in p.overlaySettings.prefix(MEPanel.overlayCount).enumerated() { m.overlaySettings[i] = o }
            for (i, id) in p.overlayIDs.prefix(MEPanel.overlayCount).enumerated() {
                m.overlays[i].id = id
                m.overlays[i].target = p.overlayOn[i] ? 1 : 0
                m.overlays[i].alpha = m.overlays[i].target
            }
            m.ftbTarget = p.ftbOn ? 1 : 0
            m.ftb = m.ftbTarget
            if let u = s.mes[0].under, u.stays, m.programID == s.mes[0].programID, me2Shows(u.id) { m.under = u }       // the same title, over the same picture
            s.mes = [s.mes[0], m]
            s.me2AudioBus = p.audioBus
        }
        me2 = p
        noteBelow()
        refreshME2Air()
    }

    /// Project load: ME 2 and the Master Overlays come back with their inputs, overlays and FTB off.
    fileprivate func restoreME2(_ saved: MEPanel?, master saved2: MasterPanel?) {
        func known(_ id: UUID?) -> UUID? { id.flatMap { input(withID: $0) != nil ? $0 : nil } }
        if var p = saved {
            p.programID = known(p.programID)
            p.previewID = known(p.previewID)
            p.overlayIDs = p.overlayIDs.map(known)
            p.overlayOn = p.overlayOn.map { _ in false }
            p.ftbOn = false
            p.transitioning = false
            installME2(p)
        }
        if var m = saved2 {
            m.overlayIDs = m.overlayIDs.map(known)
            m.overlayOn = m.overlayOn.map { _ in false }
            m.ftbOn = false
            master = m
            withState { s in
                for i in 0..<MasterState.overlayCount where i < m.overlaySettings.count { s.master.overlaySettings[i] = m.overlaySettings[i] }
                for i in 0..<MasterState.overlayCount where i < m.overlayIDs.count { s.master.overlays[i].id = m.overlayIDs[i] }
            }
        }
    }

    /// Copies ME 2's Program/Preview back from the render state (after a CUT or a finished transition).
    func syncME2() {
        guard me2 != nil else { return }
        var pgm: UUID?, pvw: UUID?, running = false
        withState { s in
            guard s.mes.count > 1 else { return }
            pgm = s.mes[1].programID
            pvw = s.mes[1].previewID
            running = s.mes[1].transitionActive || s.mes[1].stinger != nil
        }
        me2?.programID = pgm
        me2?.previewID = pvw
        me2?.transitioning = running
        refreshME2Air()
        mirrorME2Preview()
        switchEvents.send()
    }

    private func me2Shows(_ id: UUID) -> Bool { destination(of: id) != .me1Only }
    func destination(of id: UUID?) -> InputDestination { input(withID: id)?.destination ?? .normal }

    /// Where a switch of `id` on `side` lands. Without ME 2 everything stays on ME 1.
    fileprivate func route(_ id: UUID?, from side: MESide) -> SwitchRoute {
        guard let p = me2 else { return SwitchRoute(me1: side == .me1) }
        return SwitchRoute.decide(destination(of: id), from: side, me2Follows: p.follow)
    }

    /// ME 2 comes along after ME 1 switched (same input, same transition), then follows or not.
    fileprivate func me2Along(_ r: SwitchRoute, incoming: UUID?, auto: (TransitionType, Int)?) {
        guard me2 != nil else { return }
        if r.me2, let id = incoming {
            if let a = auto { applyME2Preview(id); applyME2Auto(a.0, durationMs: a.1) } else { applyME2CutDirect(id) }
        }
        me2?.follow = r.me2FollowsAfter
        mirrorME2Preview()
    }

    /// A switch that ME 1 does not take (Only ME 2 input, or refused): ME 2 alone.
    fileprivate func me2Take(_ id: UUID?, _ r: SwitchRoute, auto: (TransitionType, Int)?) {
        if r.refused { lastMessage = L("ME 1 전용 입력: ME 2에 올리지 않음"); return }
        guard me2 != nil, r.me2, let id else { return }
        if auto == nil { input(withID: id)?.applyHeld() }
        if let a = auto { applyME2Preview(id); applyME2Auto(a.0, durationMs: a.1) } else { applyME2CutDirect(id) }
        me2?.follow = r.me2FollowsAfter
        switchEvents.send()
    }

    /// While following, ME 2's Preview is ME 1's Preview (not an Only ME 1 input, not during a transition).
    fileprivate func mirrorME2Preview() {
        guard let p = me2, p.follow, !p.transitioning, p.previewID != previewID,
              destination(of: previewID) != .me1Only else { return }
        applyME2Preview(previewID)
    }

    /// Only ME 2 clip with "back after the end": when it ends on ME 2, ME 2 follows ME 1 again.
    fileprivate func checkME2Return() {
        guard let p = me2, !p.follow, !p.transitioning, let id = p.programID, let i = input(withID: id),
              i.destination == .me2Only, i.returnAfterEnd, i.supportsTransport, !i.looping, i.duration > 0,
              i.position >= (i.markOut > 0 ? min(i.markOut, i.duration) : i.duration) - 0.15 else { return }
        me2Follow()
    }

    /// Video Cue: GO on a cue with an ME puts the Video Cue input (the first one showing the cue) there.
    /// The input takes the cue's destination, so later switches route it the same way.
    fileprivate func videoCueStarted(_ cue: VideoCue, player: VideoCueEngine) {
        guard let d = InputDestination(rawValue: cue.me) else { return }
        let vcs = player.outputs
        guard let vc = vcs.first(where: { cue.shows(on: $0.id) }) ?? vcs.first else { return }
        vc.destination = d
        if d == .me2Only {
            if me2 != nil, me2?.programID != vc.id { me2CutDirect(vc.id) }
            return
        }
        let me2Done = me2 == nil || d != .both || me2?.programID == vc.id
        if programID == vc.id && me2Done { return }
        cutDirect(vc.id)
    }

    /// An "ME 2 only" cue ended: ME 2 follows ME 1 again (unless the next cue plays on ME 2 too).
    fileprivate func videoCueEnded(_ cue: VideoCue, next: VideoCue?, player: VideoCueEngine) {
        guard cue.me == InputDestination.me2Only.rawValue, next?.me != cue.me, let p = me2, !p.follow,
              (input(withID: p.programID) as? VideoCueInput)?.player === player else { return }
        me2Follow()
    }

    /// "Follow ME 1": ME 2 takes ME 1's Program with its own AUTO and copies ME 1 from then on.
    func me2Follow() {
        guard let p = me2 else { return }
        me2?.follow = true
        if programID != p.programID, destination(of: programID) != .me1Only, let pgm = programID {
            var under: MEState.Under?
            withState { under = $0.mes[0].under }
            if let u = under, u.stays, me2Shows(u.id) {         // a title over the picture that stays below it: both, at once
                applyME2CutDirect(pgm)
                withState { $0.me2 { if $0.programID == pgm { $0.under = u } } }
                noteBelow()
                refreshME2Air()
            } else {
                applyME2Preview(pgm)
                applyME2Auto()
            }
        }
        mirrorME2Preview()
        switchEvents.send()
    }

    /// ME 2 on its own: it stops copying ME 1.
    func me2Own() {
        guard me2 != nil else { return }
        me2?.follow = false
        switchEvents.send()
    }

    // Operator actions on ME 2: they take ME 2 off "follow" (an input on Always both switches both MEs)

    func me2SetPreview(_ id: UUID?) {
        guard me2 != nil, !refusedOffAir(id) else { return }
        if route(id, from: .me2).refused { lastMessage = L("ME 1 전용 입력: ME 2에 올리지 않음"); return }
        me2?.follow = false
        applyME2Preview(id)
    }

    /// CUT on ME 2: Preview and Program swap at once.
    func me2Cut() {
        guard let p = me2 else { return }
        if refusedEmpty(p.previewID) { return }
        let r = route(p.previewID, from: .me2)
        if r.refused { lastMessage = L("ME 1 전용 입력: ME 2에 올리지 않음"); return }
        if r.me1, let id = p.previewID { setPreview(id); cut(both: true); return }
        me2?.follow = false
        input(withID: p.previewID)?.applyHeld()
        applyME2Cut()
    }

    /// Puts `id` straight on ME 2's Program (Preview stays).
    func me2CutDirect(_ id: UUID) {
        guard me2 != nil, !refusedOffAir(id) else { return }
        let r = route(id, from: .me2)
        if r.refused { lastMessage = L("ME 1 전용 입력: ME 2에 올리지 않음"); return }
        if r.me1 { cutDirect(id); return }
        me2?.follow = false
        input(withID: id)?.applyHeld()
        applyME2CutDirect(id)
    }

    /// AUTO on ME 2 with its own transition (or the one given).
    func me2Auto(_ type: TransitionType? = nil, durationMs: Int? = nil) {
        guard let p = me2, let id = p.previewID else { return }
        let r = route(id, from: .me2)
        if r.refused { lastMessage = L("ME 1 전용 입력: ME 2에 올리지 않음"); return }
        if r.me1 {
            setPreview(id)
            autoTransition(type ?? p.transition.type, durationMs: durationMs ?? p.transition.durationMs, both: true)
            return
        }
        me2?.follow = false
        input(withID: id)?.animateHeld(seconds: max(0.05, Double(durationMs ?? p.transition.durationMs) / 1000))
        applyME2Auto(type, durationMs: durationMs)
    }

    /// The stinger ME 2 uses: its own, or ME 1's Stinger 1.
    var me2StingerConfig: StingerConfig {
        if let s = me2?.stinger, s.inputID != nil { return s }
        return stingers[0]
    }

    /// STINGER on ME 2: its stinger clip plays over ME 2 and swaps Preview and Program at the cut point.
    /// An Always both input runs ME 1's stinger (ME 2 comes along); the clip can't play on both MEs at once.
    func me2Stinger() {
        guard let p = me2 else { return }
        let cfg = me2StingerConfig
        guard let sid = cfg.inputID, let s = input(withID: sid), let pvw = p.previewID else {
            lastMessage = L("ME 2 Stinger: 미디어 입력이 지정되지 않음"); return
        }
        let r = route(pvw, from: .me2)
        if r.refused { lastMessage = L("ME 1 전용 입력: ME 2에 올리지 않음"); return }
        if r.me1 { setPreview(pvw); stinger(1); return }
        if stingerActive != nil && stingers[0].inputID == sid { lastMessage = L("Stinger 입력이 ME 1에서 재생 중"); return }
        // the stinger restarts and then stops its clip: never one the hall is watching on ME 1 / a Master Overlay
        var onAirElsewhere = false
        withState { onAirElsewhere = $0.mes[0].isOnAir(sid) || $0.master.isOnAir(sid) }
        if onAirElsewhere { lastMessage = L("ME 2 Stinger: 이 클립은 ME 1에 나가는 중"); return }
        var ok = false
        withState { st in
            st.me2 { m in
                guard m.stinger == nil, !m.transitionActive else { return }
                m.stinger = StingerState(slot: 1, id: sid, start: CACurrentMediaTime(), cutMs: cfg.cutPointMs)
                ok = true
            }
        }
        guard ok else { return }
        me2?.follow = false
        // played once, as on ME 1 (a looping clip would stay on top)
        me2StingerRestoreLoop = (sid, s.looping)
        if s.looping { s.looping = false }
        s.video.clear()
        s.restart()
        s.playing = true
        me2StingerCutSynced = false
        me2StingerStoppedAt = nil
        me2?.transitioning = true
        takeTitlesAtStingerCut(me: 1)
        switchEvents.send()
    }

    func setME2Stinger(_ c: StingerConfig) { me2?.stinger = c }

    /// Main-thread tick: ME 2's Program follows the stinger's cut, and the stinger ends with its clip (as on ME 1).
    fileprivate func checkME2Stinger() {
        guard me2StingerRestoreLoop != nil else { return }
        var st: StingerState?
        withState { s in if s.mes.count > 1 { st = s.mes[1].stinger } }
        guard let st, let s = input(withID: st.id) else { finishME2Stinger(); return }
        let elapsed = CACurrentMediaTime() - st.start
        // Same end rule as ME 1's stinger in the monitor tick (upstream code, 2.3.5: the decoder says "finished"
        // while its last ~0.5 s is still queued). A change there belongs here too.
        if s.playing { me2StingerStoppedAt = nil } else if me2StingerStoppedAt == nil { me2StingerStoppedAt = CACurrentMediaTime() }
        let atEnd = s.duration > 0 && s.position >= s.duration - 0.06
        let stoppedLong = me2StingerStoppedAt.map { CACurrentMediaTime() - $0 > (s.duration > 0 ? 1.0 : 0.6) } ?? false
        if st.cutDone && !me2StingerCutSynced {
            me2StingerCutSynced = true
            takenTitles = (stingerTaken[1] ?? []).union(stingerAlone[1]?.ids ?? [])
            syncME2()
            takenTitles = []; stingerTaken[1] = nil; stingerAlone[1] = nil
            input(withID: me2?.programID)?.applyHeld()
        }
        if (elapsed > 0.5 && (atEnd || stoppedLong)) || elapsed > 30 {
            finishME2Stinger()
            if !st.cutDone, me2?.previewID != nil { applyME2Cut() }
        }
    }

    fileprivate func finishME2Stinger() {
        withState { $0.me2 { $0.stinger = nil } }
        if let (id, loop) = me2StingerRestoreLoop, let s = input(withID: id) {
            if s.supportsTransport && stingerActive == nil { s.playing = false }
            if s.looping != loop { s.looping = loop }
        }
        me2StingerRestoreLoop = nil
        me2StingerStoppedAt = nil
        syncME2()
    }

    /// CUT both / AUTO both: ME 1's Preview on both MEs (an Only ME 1/2 input still stays off the other).
    func cutBoth() { cut(both: true) }
    func autoBoth() {
        let slot = transitionSlots[max(0, min(3, autoSlot))]
        autoTransition(slot.type, durationMs: slot.durationMs, both: true)
    }

    // ME 2 state changes without routing (used by the above and by "follow")

    fileprivate func applyME2Preview(_ id: UUID?) {
        guard me2 != nil else { return }
        withState { $0.me2 { $0.previewID = id } }
        me2?.previewID = id
        switchEvents.send()
    }

    fileprivate func applyME2Cut() {
        guard let p = me2 else { return }
        let over = takeTitles(p.previewID, .me2, byCut: 1)
        let before = seenTitles()
        withState { $0.me2 { $0.cut(over: over) } }
        noteBelow()
        cutAway(before)
        syncME2()
    }

    fileprivate func applyME2CutDirect(_ id: UUID) {
        guard me2 != nil else { return }
        let over = takeTitles(id, .me2, byCut: 1)
        let before = seenTitles()
        withState { $0.me2 { $0.cutDirect(id, over: over) } }
        noteBelow()
        cutAway(before)
        syncME2()
    }

    fileprivate func applyME2Auto(_ type: TransitionType? = nil, durationMs: Int? = nil) {
        guard let p = me2, p.previewID != nil else { return }
        let d = max(0.05, Double(durationMs ?? p.transition.durationMs) / 1000)
        var started = false
        withState { $0.me2 { started = !$0.transitionActive && $0.stinger == nil && $0.previewID != nil } }
        guard started else { return }           // one is running: a title in it must not start over
        takeTitles(p.previewID, .me2)
        withState { $0.me2 { started = $0.startAuto(type ?? p.transition.type, seconds: d, now: CACurrentMediaTime()) } }
        if started { markLeavingTitles(); me2?.transitioning = true; refreshME2Air() } else { takenTitles = [] }
    }

    /// Media on ME 2: Auto Play when it goes on air there, Auto Restart / pause only when it is off every ME.
    fileprivate func refreshME2Air() {
        var now: Set<UUID> = []
        if let m = me2 {
            if let p = m.programID { now.insert(p) }
            if me2Mixing, let v = m.previewID { now.insert(v) }      // a stinger covers it until its cut, as on ME 1
            for i in 0..<MEPanel.overlayCount where m.overlayOn[i] && !waits(.me2, i) { if let id = m.overlayIDs[i] { now.insert(id) } }
        }
        let taken = takenTitles
        releaseHolds(taken)
        defer { takenTitles = [] }
        for id in now.subtracting(me2Air) {
            guard let i = input(withID: id) else { continue }
            if liveOnME1(id) || mixingIn(id) || onAirLayerIDs.contains(id) {       // ME 1 started its animation and countdown
                if let t = i as? TitleInput { t.setOffAir(false) }
                startTransportIfAuto(i)
            } else {
                takenTitles = taken
                goLive(id, overlay: true, triggers: false)
            }
        }
        let gone = me2Air.subtracting(now)
        me2Air = now
        for id in gone where isBelow(id) || !isOnAir(id) {
            let left = { [weak self] in
                guard let self, !self.isOnAir(id), let i = self.input(withID: id), i.supportsTransport else { return }
                if i.autoRestart { i.restart() }
                if i.autoPause { i.playing = false }
            }
            if isBelow(id) { whenOut(id, left) } else { left() }
        }
    }

    func setME2Transition(_ t: TransitionSlot) { me2?.transition = t }

    /// Bus (1…7 = A…G) for ME 2's audio follow video; nil = none (ME 2 has no sound of its own).
    func setME2AudioBus(_ bus: Int?) {
        guard me2 != nil else { return }
        let b = bus.flatMap { (1..<AudioMixer.busCount).contains($0) ? $0 : nil }
        me2?.audioBus = b
        withState { $0.me2AudioBus = b }
    }
    func setME2Name(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { me2?.name = n }
    }

    func setME2OverlaySettings(_ channel: Int, _ o: OverlaySettings) {
        let c = channel - 1
        guard me2 != nil, (0..<MEPanel.overlayCount).contains(c) else { return }
        me2?.overlaySettings[c] = o
        withState { $0.me2 { $0.overlaySettings[c] = o } }
    }

    /// Overlay 1–4 are set up the same on both MEs: the input ME 1 puts on a channel (and its effect / PIP)
    /// becomes ME 2's input for that channel too, but on/off stays per ME — ME 2's key turns it on there.
    /// Not while ME 2 shows something else on that channel, and never for an Only ME 1 input.
    /// (Master Overlays are the ones that go on and off on both MEs.)
    fileprivate func me2MirrorOverlay(_ channel: Int, _ id: UUID) {
        let c = channel - 1
        guard let p = me2, (0..<MEPanel.overlayCount).contains(c), !p.overlayOn[c],
              destination(of: id) != .me1Only else { return }
        let os = overlaySettings[c]
        me2?.overlaySettings[c] = os
        me2?.overlayIDs[c] = id
        // still fading out there: that graphic leaves as it is, me2OverlayIn hands over the new one
        withState { $0.me2 { m in
            guard m.overlays[c].alpha == 0 else { return }
            m.overlaySettings[c] = os
            m.overlays[c].id = id
        } }
    }

    func me2OverlayIn(_ channel: Int, _ id: UUID) {
        if refusedOffAir(id) { return }
        let c = channel - 1
        guard let p = me2, (0..<MEPanel.overlayCount).contains(c), input(withID: id) != nil else { return }
        input(withID: id)?.applyHeld()
        if waitsForOut(OverlaySlot(bank: .me2, c: c), id, then: { [weak self] in self?.me2OverlayIn(channel, id) }) {
            me2?.overlayIDs[c] = id
            me2?.overlayOn[c] = true
            me2OnSince[c] = CACurrentMediaTime()
            refreshME2Air()
            switchEvents.send()
            return
        }
        takeTitles(id, .me2)
        withState { $0.me2 { $0.overlaySettings[c] = p.overlaySettings[c]; $0.overlayIn(c, id) } }
        me2?.overlayIDs[c] = id
        me2?.overlayOn[c] = true
        me2OnSince[c] = CACurrentMediaTime()
        refreshME2Air()
        switchEvents.send()
    }

    func me2OverlayOut(_ channel: Int) {
        let c = channel - 1
        guard let p = me2, (0..<MEPanel.overlayCount).contains(c) else { return }
        let slot = OverlaySlot(bank: .me2, c: c)
        if overlayWaits.removeValue(forKey: slot) == nil {
            guard p.overlayOn[c] else { return }
            leaveOverlay(slot)
        }
        me2?.overlayOn[c] = false
        refreshME2Air()
        switchEvents.send()
    }

    /// Overlay button on ME 2: on with `id` (or the channel's last input), off when it already shows it.
    func me2ToggleOverlay(_ channel: Int, _ id: UUID?) {
        let c = channel - 1
        guard let p = me2, (0..<MEPanel.overlayCount).contains(c) else { return }
        let target = id ?? p.overlayIDs[c]
        if p.overlayOn[c] && (id == nil || p.overlayIDs[c] == id) { me2OverlayOut(channel) }
        else if let t = target, input(withID: t) != nil { me2OverlayIn(channel, t) }
    }

    func me2ToggleFTB() {
        guard me2 != nil else { return }
        var on = false
        withState { $0.me2 { on = $0.toggleFTB() } }
        me2?.ftbOn = on
        switchEvents.send()
    }

    // Master Overlays (1-based) and Master FTB

    func masterOverlayIn(_ channel: Int, _ id: UUID) {
        guard me2 != nil else { return }      // Master is part of ME 2: nothing while ME 2 is off
        if refusedOffAir(id) { return }
        let c = channel - 1
        guard (0..<MasterState.overlayCount).contains(c), input(withID: id) != nil else { return }
        input(withID: id)?.applyHeld()
        let replaced = master.overlayOn[c] && master.overlayIDs[c] != id ? master.overlayIDs[c] : nil
        if waitsForOut(OverlaySlot(bank: .master, c: c), id, then: { [weak self] in self?.masterOverlayIn(channel, id) }) {
            master.overlayIDs[c] = id
            master.overlayOn[c] = true
            masterOnSince[c] = CACurrentMediaTime()
            if let r = replaced { leftLive(r, overlay: true) }
            switchEvents.send()
            return
        }
        takeTitles(id)
        withState { s in
            if s.master.overlays[c].id != id { s.master.overlays[c].alpha = 0 }
            s.master.overlays[c].id = id
            s.master.overlays[c].target = 1
            s.master.overlays[c].hold = 0
        }
        master.overlayIDs[c] = id
        master.overlayOn[c] = true
        masterOnSince[c] = CACurrentMediaTime()
        goLive(id, overlay: true)
        if let r = replaced { leftLive(r, overlay: true) }
        switchEvents.send()
    }

    func masterOverlayOut(_ channel: Int) {
        let c = channel - 1
        guard (0..<MasterState.overlayCount).contains(c) else { return }
        let slot = OverlaySlot(bank: .master, c: c)
        if overlayWaits.removeValue(forKey: slot) != nil {
            master.overlayOn[c] = false
            switchEvents.send()
            return
        }
        guard master.overlayOn[c] else { return }
        leaveOverlay(slot)
        master.overlayOn[c] = false
        leftLive(master.overlayIDs[c], overlay: true)
        switchEvents.send()
    }

    /// Master Overlay button: on with `id` (or the channel's last input), off when it already shows it.
    func toggleMasterOverlay(_ channel: Int, _ id: UUID?) {
        guard me2 != nil else { return }
        let c = channel - 1
        guard (0..<MasterState.overlayCount).contains(c) else { return }
        let target = id ?? master.overlayIDs[c]
        if master.overlayOn[c] && (id == nil || master.overlayIDs[c] == id) { masterOverlayOut(channel) }
        else if let t = target, input(withID: t) != nil { masterOverlayIn(channel, t) }
    }

    func setMasterOverlaySettings(_ channel: Int, _ o: OverlaySettings) {
        let c = channel - 1
        guard (0..<MasterState.overlayCount).contains(c) else { return }
        master.overlaySettings[c] = o
        withState { $0.master.overlaySettings[c] = o }
    }

    func toggleMasterFTB() {
        guard me2 != nil else { return }      // a stray key / Stream Deck press must not black out Program
        var on = false
        withState { s in
            s.master.ftbTarget = s.master.ftbTarget > 0 ? 0 : 1
            on = s.master.ftbTarget > 0
        }
        master.ftbOn = on
        switchEvents.send()
    }
}

struct ProjectFile: Codable {
    var version = 4
    var formatID: String
    /// 2.8.9: interlaced output (nil/absent = progressive; older builds ignore it and run progressive)
    var interlaced: Bool? = nil
    var inputs: [InputConfig]
    @KnownKinds var outputs: [OutputConfig]
    /// Outputs of kinds added after 3.0.6 (OMT), with their places; older builds ignore this (ProjectOutputs.swift).
    var addedOutputs: [PlacedOutput<OutputConfig>]? = nil
    var programIndex: Int?
    var previewIndex: Int?
    var transitions: [TransitionSlot]?
    var masterVolume: Float?
    var busSettings: [BusSettings]? = nil
    var busSources: [BusSource]? = nil
    /// 2.9.6: Output 2–4 sources including ME 2 (only when one carries ME 2; `busSources` then has Program there).
    var busSourcesME: [BusSource]? = nil
    var multiViews: [MultiViewConfig]? = nil
    var stingers: [StingerConfig]? = nil
    var multiCorder: MultiCorderSettings? = nil
    var overlaySettings: [OverlaySettings]? = nil
    /// Title Desk: title groups and cards (TitleDesk.swift); nil = not used.
    var titleDesk: TitleDeskDoc? = nil
    var dataSources: [DataSourceConfig]? = nil
    var dataBindings: [DataBinding]? = nil
    var schedule: [ScheduledAction]? = nil
    var rundown: [RundownItem]? = nil
    var ducking: DuckSettings? = nil
    var replay: ReplaySettings? = nil
    var videoCue: VideoCueList? = nil
    var guestRoom: GuestRoom? = nil
    var intercom: IntercomDoc? = nil         // 3.0.7: only once it was used
    var me2: MEPanel? = nil
    var master: MasterPanel? = nil
    /// Video Cue playlists (only with more than one; `videoCue` is the shown one, for older builds).
    var videoCueLists: [VideoCueList]? = nil
    var videoCueShown: Int? = nil
    /// Video Cue players 2, 3, … (player 1 is `videoCue` / `videoCueLists`); nil = only player 1.
    var videoCuePlayers: [VideoCuePlayerFile]? = nil
    /// Audio Player tracks and settings (AudioPlayerLogic.swift); nil = not used.
    var audioPlayer: AudioPlayerDoc? = nil
    /// Macro Panel pages and keys (MacroPanelModel.swift); nil = not used.
    var macroPanel: MacroPanelDoc? = nil
    /// Teleprompter script, speed and display profiles (PrompterLogic.swift); nil = not used.
    var prompter: PrompterDoc? = nil
    /// Module columns + mixer width (nil = none, automatic mixer).
    var bottomLayout: BottomLayout? = nil
    /// Project name from the New Project window (nil = none); the suggested file name at Save.
    var name: String? = nil
    /// Outputs on Master send only the Delay's sound while a Delay is in Program, ME 2 or Preview (nil = the default, DelayOption).
    var delayOnMixes: Bool? = nil

    static var autosaveURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("HongMix", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("last-session.bmix")
    }
}

/// Status-callback context for one MultiCorder ISO recording (retained while its output is open).
final class IsoStatusBox {
    weak var engine: SwitcherEngine?
    let id: UUID
    let name: String, folder: String
    let gen: Int
    var ran = false         // main thread: it has recorded
    init(engine: SwitcherEngine, id: UUID, name: String, folder: String, gen: Int) {
        self.engine = engine
        self.id = id
        self.name = name
        self.folder = folder
        self.gen = gen
    }
}

/// PR #63 as an option (Settings › General › On-air safety), off by default: one "on air" rule for every tally —
/// layers, MultiLayout boxes and virtual-input originals of what is on air light red too, and the MultiView
/// border of the incoming source turns red during a transition. Off = the 2.6.0 rules.
/// Tally for an input that is live only on ME 2 (with ME 2 on): red like ME 1 (default), yellow where the
/// device can show it (X-Touch, input monitors, MultiView; NDI, MIDI LEDs, web tally and the API show red), or none.
enum ME2Tally: String, CaseIterable {
    case red, yellow, off
    static let key = "me2Tally"
    /// Read by the render thread every tick: set at launch and by the setting.
    nonisolated(unsafe) static var mode = ME2Tally(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .red
    static func set(_ m: ME2Tally) { UserDefaults.standard.set(m.rawValue, forKey: key); mode = m }
}

/// Switching options for operators (Settings › General › On-air safety). `previewWaitsDefault` / `emptyStaysDefault` decide
/// what an untouched setting does: false = as in 3.0.4 and before. The two questions are on until switched off.
enum SwitchSafety {
    /// Keyboard shortcuts that start or stop a recording or stream or go to black ask first (AirKeyConfirm).
    static let asksAirKeysDefault = true
    static let asksAirKeysKey = "askBeforeAirKeys"
    static var asksAirKeys: Bool { UserDefaults.standard.object(forKey: asksAirKeysKey) as? Bool ?? asksAirKeysDefault }
    static let asksDelaySourceDefault = true
    static let asksDelaySourceKey = "askBeforeDelaySourceChange"
    static var asksDelaySource: Bool { UserDefaults.standard.object(forKey: asksDelaySourceKey) as? Bool ?? asksDelaySourceDefault }
    static let previewWaitsDefault = false
    static let emptyStaysDefault = false
    static let previewWaitsKey = "previewWaitsForTransition"
    static let emptyStaysKey = "emptyPreviewStays"
    static var previewWaits: Bool { UserDefaults.standard.object(forKey: previewWaitsKey) as? Bool ?? previewWaitsDefault }
    static var emptyPreviewStays: Bool { UserDefaults.standard.object(forKey: emptyStaysKey) as? Bool ?? emptyStaysDefault }
}

enum TallyRule {
    static let key = "tallyOneRule"
    /// Read by the render thread every tick: a plain flag, set at launch and by the setting.
    nonisolated(unsafe) static var unified = UserDefaults.standard.bool(forKey: key)
    static func set(_ on: Bool) { UserDefaults.standard.set(on, forKey: key); unified = on }
}

/// 2.9.5 test runs (stress, soak, scroll benchmark): `defaults … stressSilent` true while a test harness runs
/// keeps HongMix's own alert sounds (signal-loss Tink/Sosumi, the wake-from-sleep Funk, the Video Cue refusal
/// beep) quiet on the operator's Mac. The banners and the log stay. The harness sets the key and deletes it
/// again; nothing in the app sets it, so normal use always plays the sounds. Read at each alert.
enum TestSilence {
    static var on: Bool { UserDefaults.standard.bool(forKey: "stressSilent") }
}
