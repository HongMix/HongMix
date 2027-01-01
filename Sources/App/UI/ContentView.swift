import SwiftUI
import CoreVideo
import AppKit

/// Colours follow vMix conventions for Preview/Program. Overlay channels have their own
/// control-surface colors; these are UI indicators and never tint the broadcast picture.
/// Settings › General › "Hardware look": raised keys, aluminium relief, hardware mixer strips and the
/// designed transition column. Off = the clean flat look HongMix had before. Cached like AppSkin.
enum AppLook {
    static let key = "appLookHardware"
    private static var cached: Bool?
    static var hardware: Bool {
        if let c = cached { return c }
        let v = UserDefaults.standard.object(forKey: key) as? Bool ?? true
        cached = v
        return v
    }
    static func sync(_ v: Bool) { if cached != v { cached = v } }

    /// Hardware look option: brushed-metal grain on the window backgrounds (off by default).
    static let textureKey = "appLookMetalTexture"
    private static var cachedTexture: Bool?
    static var metalTexture: Bool {
        if let c = cachedTexture { return c }
        let v = UserDefaults.standard.bool(forKey: textureKey)
        cachedTexture = v
        return v
    }
    static func syncTexture(_ v: Bool) { if cachedTexture != v { cachedTexture = v } }

    /// Black & White skin option: tally colour only in the Preview / Program title bar (tinted, with a line
    /// under it); the monitor keeps a quiet neutral outline, so nothing around the picture pulls the eye.
    /// Off by default (the full-colour tally outline, as before); on = tinted title bar.
    static let tallyHeaderKey = "appLookTallyHeader"
    private static var cachedTallyHeader: Bool?
    static var tallyHeader: Bool {
        if let c = cachedTallyHeader { return c }
        let v = UserDefaults.standard.object(forKey: tallyHeaderKey) as? Bool ?? false
        cachedTallyHeader = v
        return v
    }
    static func syncTallyHeader(_ v: Bool) { if cachedTallyHeader != v { cachedTallyHeader = v } }

    /// Compact look option: top bar on the window background (no band of its own), the hardware look's audio
    /// strips at the clean look's sizes, transition tabs as one segmented row. Off by default (as before).
    static let compactKey = "appLookCompact"
    private static var cachedCompact: Bool?
    static var compact: Bool {
        if let c = cachedCompact { return c }
        let v = UserDefaults.standard.bool(forKey: compactKey)
        cachedCompact = v
        return v
    }
    static func syncCompact(_ v: Bool) { if cachedCompact != v { cachedCompact = v } }
}

enum AppSkin: String, CaseIterable, Identifiable {
    case mono, classic
    var id: String { rawValue }
    var title: String { self == .mono ? "Black & White" : L("기본") }
    static let defaultsKey = "appSkin"
    /// Cached: Theme colours read this many times per redraw. Refreshed when the skin changes.
    private static var cached: AppSkin?
    static var current: AppSkin {
        if let c = cached { return c }
        migrate()
        let c = AppSkin(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "mono") ?? .mono
        cached = c
        return c
    }
    static func reload() { cached = nil }
    /// Called from the app body with the stored value, before any window rebuilds.
    static func sync(_ raw: String) {
        let s = AppSkin(rawValue: raw) ?? .mono
        if cached != s { cached = s }
    }
    static var isMono: Bool { current == .mono }

    /// 1.4.2: Monochrome becomes the default look once; a skin picked afterwards is kept.
    private static var migrated = false
    private static func migrate() {
        guard !migrated else { return }
        migrated = true
        let d = UserDefaults.standard
        if d.integer(forKey: "appSkinRev") < 2 {
            d.set(AppSkin.mono.rawValue, forKey: defaultsKey)
            d.set(2, forKey: "appSkinRev")
        }
    }
}

enum Theme {
    // Monochrome follows broadcast tally: Program red, Preview green. Other skins keep vMix colours.
    static var program: Color { AppSkin.isMono ? Color(red: 1.0, green: 0.23, blue: 0.19) : Color(red: 0.20, green: 0.66, blue: 0.22) }
    static var preview: Color { AppSkin.isMono ? Color(red: 0.19, green: 0.82, blue: 0.35) : Color(red: 0.93, green: 0.52, blue: 0.10) }
    static let overlay = Color(red: 0.42, green: 0.80, blue: 0.36)
    static func overlayChannel(_ channel: Int) -> Color {
        // Deliberately avoid Program green so on-air tally stays unambiguous.
        let palette: [Color] = [
            Color(red: 0.88, green: 0.40, blue: 0.10), // 1 amber
            Color(red: 0.16, green: 0.48, blue: 0.88), // 2 blue
            Color(red: 0.60, green: 0.34, blue: 0.82), // 3 violet
            Color(red: 0.08, green: 0.62, blue: 0.72), // 4 cyan
            Color(red: 0.82, green: 0.30, blue: 0.55), // 5 magenta
            Color(red: 0.70, green: 0.55, blue: 0.08), // 6 yellow/ochre
            Color(red: 0.12, green: 0.58, blue: 0.46), // 7 teal
            AppSkin.isMono ? Color(red: 0.45, green: 0.50, blue: 0.62)   // 8 slate (Program is red)
                           : Color(red: 0.82, green: 0.24, blue: 0.25)   // 8 red
        ]
        return palette[max(0, min(palette.count - 1, channel - 1))]
    }
    static let live = Color(red: 0.86, green: 0.16, blue: 0.16)
    // Hardware look on Black & White: a touch of grey (anodised panel) instead of near-black; the clean look keeps its values.
    static var window: Color {
        switch AppSkin.current {
        case .mono: return Color(white: AppLook.hardware ? 0.095 : 0.043)
        case .classic: return Color(red: 0.13, green: 0.14, blue: 0.16)
        }
    }
    static var panel: Color {
        switch AppSkin.current {
        case .mono: return Color(white: AppLook.hardware ? 0.135 : 0.082)
        case .classic: return Color(red: 0.18, green: 0.19, blue: 0.21)
        }
    }
    static var panelDark: Color {
        switch AppSkin.current {
        case .mono: return Color(white: AppLook.hardware ? 0.105 : 0.06)
        case .classic: return Color(red: 0.10, green: 0.11, blue: 0.12)
        }
    }
    static var button: Color {
        switch AppSkin.current {
        case .mono: return Color(white: AppLook.hardware ? 0.17 : 0.135)
        case .classic: return Color(red: 0.27, green: 0.28, blue: 0.31)
        }
    }
    static let buttonText = Color(white: 0.92)
    /// Selected / active state. Monochrome uses a light grey instead of blue.
    static var accent: Color { AppSkin.isMono ? Color(white: 0.36) : Color(red: 0.20, green: 0.50, blue: 0.85) }
    /// Monochrome primary action (CUT): white fill, black text.
    static let primaryFill = Color(white: 0.96)
    /// HongMix orange (the logo): AUTO, the selected transition, the T-bar.
    static let brand = Color(red: 1.0, green: 0.48, blue: 0.18)
    /// Quick Play blue.
    static let quickPlay = Color(red: 0.17, green: 0.20, blue: 0.42)
    static let hairline = Color.white.opacity(0.08)
    /// Corner radius: Monochrome uses softer Apple-style corners.
    static var radius: CGFloat { AppSkin.isMono ? 6 : 3 }
}

/// Floating chrome (top bar, bottom bar, monitor labels). Monochrome: Liquid Glass on macOS 26+,
/// vibrancy material before that. Other skins: their flat panel colour.
/// The top bar's own band; the compact look leaves the bar on the window background.
struct TopBarBand: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if AppLook.compact { content } else { content.hmGlass(cornerRadius: 15) }
    }
}

struct HMGlass: ViewModifier {
    var cornerRadius: CGFloat
    var fallback: Color

    func body(content: Content) -> some View {
        if AppSkin.isMono {
            if #available(macOS 26.0, *) {
                content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                content
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
            }
        } else {
            content.background(fallback)
        }
    }
}

/// Very subtle brushed-aluminium relief on top of a button's own colour: a faint sheen at the top, a
/// slightly darker bottom and a fine light top edge — so the flat buttons read as physical keys.
struct HMBevel<S: InsettableShape>: ViewModifier {
    var shape: S

    @ViewBuilder func body(content: Content) -> some View {
        if !AppLook.hardware {
            content
        } else {
        content
            .overlay(shape.fill(LinearGradient(stops: [
                .init(color: .white.opacity(0.11), location: 0),
                .init(color: .white.opacity(0.03), location: 0.48),
                .init(color: .black.opacity(0.02), location: 0.52),
                .init(color: .black.opacity(0.13), location: 1),
            ], startPoint: .top, endPoint: .bottom)).allowsHitTesting(false))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.04), .black.opacity(0.28)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
                .allowsHitTesting(false))
            .hwDrop(shape, opacity: 0.55, y: 1.2)   // raised key
        }
    }
}

/// 2.9.6: the same relief as HMBevel on a rounded rectangle, from two images drawn once per corner radius (the
/// SwiftUI shapes themselves, rendered by ImageRenderer) and stretched like a 9-slice: one image layer each instead
/// of four gradient shapes per key (~2,800 shapes for 40 tiles). `defaults write … bevelFaces -bool false` = shapes.
struct HMBevelFace: ViewModifier {
    var cornerRadius: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if !AppLook.hardware {
            content
        } else if BevelFaces.enabled, let f = BevelFaces.images(cornerRadius) {
            let c = cornerRadius + 1
            content
                .overlay(Image(nsImage: f.face).resizable(capInsets: EdgeInsets(top: c, leading: c, bottom: c, trailing: c))
                    .allowsHitTesting(false))
                .background(alignment: .top) {
                    Image(nsImage: f.drop).resizable(capInsets: EdgeInsets(top: c, leading: c, bottom: c + BevelFaces.dropPad, trailing: c))
                        .padding(.bottom, -BevelFaces.dropPad).allowsHitTesting(false)
                }
        } else {
            content.modifier(HMBevel(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
        }
    }
}

@MainActor enum BevelFaces {
    static let enabled = UserDefaults.standard.object(forKey: "bevelFaces") as? Bool ?? true
    /// Drawn at this size; the middle stretches (the gradient's middle is nearly flat, so it reads the same).
    static let height: CGFloat = 22
    static let dropPad: CGFloat = 2
    private static var cache: [Int: (face: NSImage, drop: NSImage)] = [:]
    static func images(_ r: CGFloat) -> (face: NSImage, drop: NSImage)? {
        let key = Int((r * 100).rounded())
        if let c = cache[key] { return c }
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        let w = 2 * (r + 1) + 6
        let face = ZStack {
            shape.fill(LinearGradient(stops: [
                .init(color: .white.opacity(0.11), location: 0),
                .init(color: .white.opacity(0.03), location: 0.48),
                .init(color: .black.opacity(0.02), location: 0.52),
                .init(color: .black.opacity(0.13), location: 1),
            ], startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.04), .black.opacity(0.28)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
        }.frame(width: w, height: height)
        // HWDrop(opacity: 0.55, y: 1.2): two plain fills under the key, offset down
        let drop = ZStack {
            shape.fill(Color.black.opacity(0.55 * 0.45)).offset(y: 1.2 + 0.5)
            shape.fill(Color.black.opacity(0.55 * 0.75)).offset(y: 1.2 * 0.6)
        }.frame(width: w, height: height).frame(height: height + dropPad, alignment: .top)
        func render<V: View>(_ v: V) -> NSImage? {
            let ir = ImageRenderer(content: v)
            ir.scale = max(2, NSScreen.screens.map(\.backingScaleFactor).max() ?? 2)
            return ir.nsImage
        }
        guard let f = render(face), let d = render(drop) else { return nil }
        cache[key] = (f, d)
        return (f, d)
    }
}

/// Raised-key drop shadow for the hardware look, drawn as two plain offset fills under the shape.
/// SwiftUI's `.shadow` is rendered off-screen on every redraw: ~100 of them (tile keys, mixer strips)
/// kept the GPU so busy in 2.3.7 that Program frames were dropped on every cut, fade and at launch.
struct HWDrop<S: Shape>: ViewModifier {
    let shape: S
    var opacity: Double
    var y: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        content.background(ZStack {
            shape.fill(Color.black.opacity(opacity * 0.45)).offset(y: y + 0.5)
            shape.fill(Color.black.opacity(opacity * 0.75)).offset(y: y * 0.6)
        }.allowsHitTesting(false))
    }
}

extension View {
    func hwDrop<S: Shape>(_ shape: S, opacity: Double, y: CGFloat) -> some View { modifier(HWDrop(shape: shape, opacity: opacity, y: y)) }
    func hmBevel(cornerRadius: CGFloat) -> some View { modifier(HMBevelFace(cornerRadius: cornerRadius)) }
    func hmBevel<S: InsettableShape>(_ shape: S) -> some View { modifier(HMBevel(shape: shape)) }

    func hmGlass(cornerRadius: CGFloat = 14, fallback: Color = Theme.panelDark) -> some View {
        modifier(HMGlass(cornerRadius: cornerRadius, fallback: fallback))
    }
}

struct SheetRequest: Identifiable {
    enum Mode { case source, properties, title, captions }
    let id = UUID()
    var kind: InputKind
    var editing: InputSource?
    var mode: Mode = .source
    var tab: Int = 0
}

/// The sheet a SheetRequest opens (main window and the detached audio mixer window).
struct SheetRequestView: View {
    @Environment(SwitcherEngine.self) var engine
    let req: SheetRequest
    @Binding var sheet: SheetRequest?

    var body: some View {
        switch req.mode {
        case .source:
            InputEditorSheet(kind: req.kind, editing: req.editing)
        case .properties:
            if let input = req.editing {
                InputPropertiesSheet(input: input, initialTab: req.tab, onChangeSource: {
                    sheet = SheetRequest(kind: input.kind, editing: input)
                })
            }
        case .title:
            if let t = req.editing as? TitleInput { TitleEditorSheet(title: t) }
        case .captions:
            CaptionsSheet(captions: engine.captions)
        }
    }
}

/// Window "Audio Mixer": the mixer on its own (e.g. on a second screen). While it is open the docked
/// mixer in the main window is hidden; closing the window docks it again.
struct AudioMixerWindow: View {
    /// Open mixer windows (a language/skin/look change rebuilds the window: new onAppear can come first)
    static var open = 0
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var sheet: SheetRequest? = nil
    @AppStorage("audioInputStripsCollapsed") private var collapsed = false
    /// 3.0.8 Mac link: this window can operate the main Mac's mixer. The mixer in the main window is always this Mac's.
    @ObservedObject private var link = MacLink.shared
    @Environment(\.toolSnapshot) private var picture       // SnapshotView: must not undock the mixer of the main window

    var body: some View {
        let remote = link.isRemote(.mixer)
        // 2.9.6: the share button sits in its own bar under the strips (it floated over the right strip's S/→/⚙)
        VStack(spacing: 0) {
            MacLinkBar(tool: .mixer, title: "Audio Mixer")
            if remote {
                MainMacMixer(mirror: .shared, trouble: link.trouble(.mixer), sheet: $sheet, collapsed: $collapsed)
            } else {
                AudioMixerPanel(sheet: $sheet, inputStripsCollapsed: $collapsed)
                HStack { Spacer(); MixerLinkButton() }
                    .padding(.horizontal, 8).padding(.vertical, 4)
            }
        }
            .frame(minWidth: 320, minHeight: 360)
            .background(BrushedMetal(base: Theme.window))
            .onAppear { if picture { return }; AudioMixerWindow.open += 1; engine.mixerVisible = remote }
            .onDisappear {
                if picture { return }
                AudioMixerWindow.open -= 1
                if AudioMixerWindow.open <= 0 { AudioMixerWindow.open = 0; engine.mixerVisible = true }
            }
            .onChange(of: remote) { _, on in
                sheet = nil                     // it belongs to the other Mac's input
                if picture { return }
                engine.mixerVisible = on        // the window shows another Mac: this Mac's mixer is docked again
            }
            .sheet(item: $sheet) { req in
                SheetRequestView(req: req, sheet: $sheet).environment(engine)
                    .environment(\.mixerMirror, req.editing is MixerMirrorInput ? MixerMirror.shared : nil)
            }
    }
}

/// The Audio Mixer window while it operates the main Mac: the same strips on MixerMirror. Without a connection the last state stays, dimmed.
private struct MainMacMixer: View {
    let mirror: MixerMirror
    let trouble: String?
    @Binding var sheet: SheetRequest?
    @Binding var collapsed: Bool

    var body: some View {
        let on = trouble == nil && mirror.up
        VStack(spacing: 0) {
            if mirror.ready {
                AudioMixerPanel(sheet: $sheet, inputStripsCollapsed: $collapsed)
                    .environment(\.mixerMirror, mirror)
                    .disabled(!on).opacity(on ? 1 : 0.45)
            } else {
                Spacer()
                Text(trouble ?? L("메인 맥의 믹서를 불러오는 중…")).foregroundColor(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 12)
                Spacer()
            }
            if let p = mirror.problem {
                Text(p).font(.system(size: 11)).foregroundColor(.orange).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 6)
            }
        }
    }
}

/// Whether the audio mixer is docked in the main window (see SwitcherEngine.mixerVisible).
final class MixerDock: ObservableObject {
    static let shared = MixerDock()
    @Published var visible = true
}

/// Main window, laid out like a classic software switcher:
///   [ Preview | Transitions | Output ]
///   [ Inputs ......................  | Audio mixer ]
///   [ Add Input | Record | External | Stream | Fullscreen ......... status ]
struct ContentView: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.openWindow) private var openWindow
    @ViewState private var sheet: SheetRequest? = nil
    @ViewState private var outputsSheet: OutputKind? = nil

    /// API OpenWindow (HongMix extension): lets the control API open a window by id.
    static var apiShowProperties: ((InputSource, Int) -> Void)?
    static var apiOpenWindow: ((String) -> Void)?
    var body: some View {
        let _ = UIDebug.on ? Self._printChanges() : ()
        VStack(spacing: 0) {
            TopBar()
            ControlFocusBanner()
            SystemHealthBanner()
            RecoveryBanner()
            GeometryReader { geo in
                HeldSize(size: geo.size) { MainArea(size: $0, sheet: $sheet).equatable() }
            }

            ME2Strip()
            BottomBar(sheet: $sheet, outputsSheet: $outputsSheet)
        }
        .background(
            BrushedMetal(base: Theme.window)
        )
        .onAppear {
            let open = openWindow
            ContentView.apiOpenWindow = { open(id: $0) }
            // API ShowInputProperties: the same Input Settings sheet as the tile's gear › Properties…
            ContentView.apiShowProperties = { [sheet = $sheet] input, tab in
                sheet.wrappedValue = SheetRequest(kind: input.kind, editing: input, mode: .properties, tab: tab)
            }
        }
        .sheet(item: $sheet) { req in SheetRequestView(req: req, sheet: $sheet).environment(engine) }
        .sheet(item: $outputsSheet) { kind in
            OutputsSheet(focusKind: kind)
                .environment(engine)
        }
        .background(KeyboardShortcuts())
        .encodeWarningHost()        // 3.0.2
    }
}

/// Everything between the top bar and the bottom bar, for one size. A view of its own that is only made again for a new
/// size: while the window is being resized the steps between (HeldSize) then cost nothing here.
struct MainArea: View, Equatable {
    static func == (a: MainArea, b: MainArea) -> Bool { a.size == b.size }
    let size: CGSize
    @Binding var sheet: SheetRequest?
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.openWindow) private var openWindow
    /// vMix: drag the dividing line to give the inputs more (or fewer) rows (monitorFraction)
    @ObservedObject private var mixerDock = MixerDock.shared
    @AppStorage(ModulesLayout.key) private var modulesOn = false
    @AppStorage("monitorFraction") private var monitorFraction = 0.58
    @AppStorage("audioInputStripsCollapsed") private var audioInputStripsCollapsed = false
    @AppStorage("inputDockLeft") private var inputDockLeft = false
    @AppStorage(AppSkin.defaultsKey) private var appSkin = AppSkin.mono.rawValue
    @ViewState private var dragStartFraction: Double? = nil

    var body: some View {
        let activeAudioInputs = engine.inputs.filter { $0.hasAudio && $0.audioFX.visibleInMixer }
        let lay = SwitcherLayout(size: size, mixerVisible: modulesOn ? engine.layoutMixerVisible : mixerDock.visible,
                               strips: 1 + engine.visibleBuses.count + (audioInputStripsCollapsed ? 0 : activeAudioInputs.count),
                               inputStripsCollapsed: audioInputStripsCollapsed,
                               topFraction: monitorFraction)
        // 2.9.6 (R4): the input/mixer row gets exactly the height that is left. With maxHeight .infinity the
        // mixer's own minimum height made the row taller than the window: the tile scroll view ran on under
        // the bottom bar, so its last row could never scroll into view.
        let bottomH = max(0, size.height - (lay.topHeight + SwitcherLayout.gap * 2) - 7)
        VStack(spacing: 0) {
            // Preview | transitions | Output — height follows the 16:9 monitors so nothing hangs below them
            HStack(alignment: .top, spacing: SwitcherLayout.gap) {
                let pvw = engine.input(withID: engine.previewID)
                let hasPvw = pvw != nil
                let pslot = engine.previewSlot
                let eng = engine
                // vMix Preview shows the input as it will appear (Position/crop applied)
                MonitorPane(title: "Preview", color: Theme.preview, input: pvw,
                            editLayers: { pvw.map { [EditableLayer(input: $0, label: $0.name)] } ?? [] }) {
                    // read by the display thread: composed frame when repositioned, else the input itself
                    hasPvw ? (eng.previewComposed ? pslot.latest() : pvw?.currentFrame()) : nil
                }
                .frame(width: lay.monitorWidth)
                TransitionColumn()
                    .frame(width: SwitcherLayout.transitionWidth, height: lay.topHeight)
                    .padding(.horizontal, SwitcherLayout.transitionInset)
                MonitorPane(title: "Output", color: Theme.program, input: engine.input(withID: engine.programID),
                            editLayers: { engine.outputEditLayers() }) {
                    engine.programSlot.latest()
                }
                .frame(width: lay.monitorWidth)
            }
            .frame(width: size.width, height: lay.topHeight + SwitcherLayout.gap * 2)

            // draggable divider (monitors ↕ inputs)
            ZStack {
                Rectangle().fill(Color.black).frame(height: 1)
                Capsule().fill(Color.white.opacity(0.18)).frame(width: 40, height: 3)
            }
            .frame(height: 7)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    let start = dragStartFraction ?? min(monitorFraction, Double(lay.topHeight / max(1, size.height)))
                    if dragStartFraction == nil { dragStartFraction = start }
                    monitorFraction = min(0.8, max(0.2, start + Double(g.translation.height / max(1, size.height))))
                }
                .onEnded { _ in dragStartFraction = nil })
            .help(L("드래그해서 입력 영역 크기 조절"))

            if modulesOn {
            // Inputs | module columns | audio mixer, with draggable dividers (ModuleDock.swift)
            BottomRow(sheet: $sheet, audioInputStripsCollapsed: $audioInputStripsCollapsed,
                      autoMixerWidth: lay.mixerWidth, inputDockLeft: inputDockLeft)
                .frame(width: size.width, height: bottomH)
                .clipped()
            } else {
            // Inputs (fill the rest) | Audio mixer docked right, same height
            HStack(spacing: 0) {
                InputGrid(sheet: $sheet)
                    .frame(maxWidth: inputDockLeft ? nil : .infinity, maxHeight: .infinity, alignment: .topLeading)
                if inputDockLeft { Spacer(minLength: 0) }
                if mixerDock.visible {
                    Rectangle().fill(Color.black).frame(width: 1)
                    AudioMixerPanel(sheet: $sheet, inputStripsCollapsed: $audioInputStripsCollapsed,
                                    onPopOut: { openWindow(id: "audiomixer") })
                        .frame(width: lay.mixerWidth)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: size.width, height: bottomH)
            .clipped()
            }
        }
    }
}

/// 3.0.7: while the window is being resized its edge and the two bars follow every step, what is between them about
/// 20 times a second. One layout of it takes longer than a picture of the display lasts, so doing it on every step made the
/// window itself move in jerks.
private struct HeldSize<Content: View>: View {
    let size: CGSize
    @ViewBuilder let content: (CGSize) -> Content
    @ViewState private var hold = HeldWindowSize()
    @ViewState private var again = 0

    var body: some View {
        let _ = again
        let s = hold.now(size) { again += 1 }
        content(s).frame(width: s.width, height: s.height)
            .frame(width: size.width, height: size.height, alignment: .topLeading).clipped()
    }
}
/// Which size is laid out now. The last one is always applied: a held size leaves a timer behind.
private final class HeldWindowSize {
    var size = CGSize.zero, seen = CGSize.zero, applied = 0.0, changed = 0.0, timer: Timer?
    static let every = 0.05
    func now(_ s: CGSize, _ later: @escaping () -> Void) -> CGSize {
        let t = CACurrentMediaTime(), resizing = t - changed < 0.2
        if s != seen { seen = s; changed = t }
        guard s != size else { return s }
        guard resizing, t - applied < Self.every else {
            timer?.invalidate(); timer = nil
            size = s; applied = t
            return s
        }
        if timer == nil {
            let w = Timer(timeInterval: max(0.001, Self.every - (t - applied)), repeats: false) { [weak self] _ in self?.timer = nil; later() }
            RunLoop.main.add(w, forMode: .common); timer = w
        }
        return size
    }
}
/// Main-window geometry: monitors keep 16:9, the transition column matches their height,
/// and the audio mixer gets just enough width for its strips (max ~45% of the window).
struct SwitcherLayout {
    static let gap: CGFloat = 6
    static let transitionWidth: CGFloat = 168
    /// Extra room on each side of the transition column, so its keys don't crowd the monitors.
    static let transitionInset: CGFloat = 8
    static let header: CGFloat = 22
    static let transport: CGFloat = 26      // vMix video controls row under each monitor
    static var stripWidth: CGFloat { AppLook.hardware && !AppLook.compact ? 92 : 72 }
    /// Smallest height the TransitionColumn's fixed controls need (header gap, Quick Play, Cut,
    /// 4 transition rows, Stinger, Overlay 1–8, T-bar min 56, FTB + spacing). Below this the
    /// column overflowed its frame and its top/bottom buttons were pushed outside.
    static let transitionMinHeight: CGFloat = 414

    let monitorWidth: CGFloat
    let topHeight: CGFloat
    let mixerWidth: CGFloat

    init(size: CGSize, mixerVisible: Bool, strips: Int, inputStripsCollapsed: Bool = false,
         topFraction: Double = 0.58) {
        let maxTop = max(200, size.height * CGFloat(topFraction))
        var mw = max(200, (size.width - Self.transitionWidth - Self.transitionInset * 2 - Self.gap * 4) / 2)
        var h = mw * 9 / 16 + Self.header + Self.transport
        if h > maxTop {                       // short window: shrink monitors, keep aspect
            h = maxTop
            mw = (h - Self.header - Self.transport) * 16 / 9
        }
        monitorWidth = mw
        topHeight = max(h, Self.transitionMinHeight)
        let want = CGFloat(strips) * Self.stripWidth + 12
        // wide enough for the mixer header's title + buttons (it overflowed and pushed the
        // collapse chevron off-screen at 120 / 300)
        let minimumMixerWidth: CGFloat = inputStripsCollapsed ? 250 : 340
        mixerWidth = mixerVisible ? min(max(minimumMixerWidth, want + (inputStripsCollapsed ? 36 : 0)), size.width * 0.45) : 0
    }
}

extension OutputKind: Identifiable {
    var id: String { rawValue }
}

// MARK: - Top status bar

struct TopBar: View {
    @Environment(SwitcherEngine.self) var engine

    var body: some View {
        HStack(spacing: 14) {
            Text("HongMix")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(Theme.buttonText)
            // 3.0.1: New Project as a small button (no shortcut); it always asks first while there is anything to lose
            Button { ProjectIO.newProject(engine) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.badge.plus")
                    Text(L("새로 만들기")).lineLimit(1).fixedSize()
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Theme.buttonText)
                .padding(.horizontal, 8).frame(height: 20)
                .background(Theme.button)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .hmBevel(cornerRadius: Theme.radius)
            }
            .buttonStyle(.plain)
            .help(L("새 프로젝트: 지금 세팅을 지우기 전에 묻습니다"))
            Text("v" + AppInfo.version)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundColor(.secondary)
                .help(Lf("HongMix 버전 %@ (빌드 %@)", AppInfo.version, AppInfo.build))
            Text(engine.formatLabel)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .background(OpenWindowCapture())      // 3.0.1: lets Turn On Features / API open tool windows
            TopBarUpdateBadge()
            if let t = engine.undoTitle {
                Button { engine.undoClose() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward")
                        Text(L("실행 취소"))
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8).frame(height: 20)
                    .background(Theme.button)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .hmBevel(cornerRadius: Theme.radius)
                }
                .buttonStyle(.plain)
                .help(Lf("방금 닫은 입력 되살리기: %@", "\(t)"))
            }
            DemoChip()      // 3.0.1: only while a demo project is open
            Spacer().layoutPriority(-2)     // 3.0.2: gives way first, then the frame loss chip; nothing else does
            if !engine.lostInputs.isEmpty {
                Text(Lf("⚠︎ 신호 끊김 %@", "\(engine.lostInputs.count)"))
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .background(Theme.live)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            }
            if !engine.recordRemaining.isEmpty {
                Text(engine.recordRemaining)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(engine.recordRemaining.contains(L("분")) ? .orange : .secondary)
                    .help(L("녹화 폴더 디스크에 남은 녹화 가능 시간 (현재 비트레이트 기준)"))
            }
            DelayStatusChips()
            ShowSafetyTop().layoutPriority(-1)          // 3.0.7: status light and show lock
            RecordingStopChip().layoutPriority(-1)      // 3.0.2: nothing at all while everything records
            FrameLossChipSlot().layoutPriority(-1)      // 3.0.2: nothing at all until pictures are lost
            if StatsChipsHost.enabled { StatsChipsHost(engine: engine) } else { EngineStatsChips(stats: engine.stats) }
            if AppSkin.isMono && engine.anyRunning(kind: .stream) {
                OnAirChip()
            }
            if engine.ftbOn {
                Text("FTB")
                    .font(.system(size: 11, weight: .heavy))
                    .padding(.horizontal, 6)
                    .background(Theme.live)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            }
            FocusChip()
            LockedSettingsButton {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.plain)
            .help(L("설정 열기"))
        }
        .padding(.horizontal, AppSkin.isMono ? 14 : 10)
        .frame(height: AppSkin.isMono ? 30 : 26)
        .modifier(TopBarBand())
        .padding(.horizontal, AppSkin.isMono ? 8 : 0)
        .padding(.vertical, AppSkin.isMono ? 5 : 0)
    }
}

/// "● ON AIR 00:41:07" — time since the first stream output went live. When every running stream has lost its
/// connection (the platform ended it, network gone, reconnecting) it turns orange: "● NOT CONNECTED 00:41:07".
struct OnAirChip: View {
    @Environment(SwitcherEngine.self) var engine
    @AppStorage("onAirShowsConnection") private var showsConnection = false   // off = red ON AIR as before

    var body: some View {
        Ticker(every: 1) { ctx in
            let streams = engine.outputs.filter { $0.config.kind == .stream && $0.running }
            let connected = !showsConnection || streams.contains { $0.state == Int32(MC_STATE_RUNNING) }
            let since = streams.compactMap { $0.liveSince }.min()
            let t = since.map { Int(ctx.date.timeIntervalSince($0)) } ?? 0
            let label = connected ? "ON AIR" : L("연결 안 됨").uppercased()
            let color = connected ? Color(red: 1, green: 0.42, blue: 0.38) : Color.orange
            Text(String(format: "● %@ %02d:%02d:%02d", label, t / 3600, (t / 60) % 60, t % 60))
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundColor(color)
                .padding(.horizontal, 9).frame(height: 20)
                .background(Capsule().fill((connected ? Theme.program : Color.orange).opacity(0.18)))
                .help(connected ? "" : L("송출 연결 안 됨 — 다시 연결하는 중 (설정에서 상태 확인)"))
        }
    }
}

/// FPS / Render / Max / Drop — redrawn once a second without touching the rest of the window.
struct EngineStatsChips: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var stats: EngineStats

    var body: some View {
        let budget = engine.format.frameDuration * 1000
        HStack(spacing: 14) {
            StatusChip(label: "FPS", value: CanvasFormat.rateLabel(engine.format.fps))
            StatusChip(label: "Render", value: String(format: "%.1f ms", engine.renderMs),
                       warn: engine.renderMs > budget * 0.8)
                .help(String(format: L("1초 평균 %.1f ms · 최대 %.1f ms (프레임 예산 %.1f ms)"),
                             engine.renderMs, engine.renderMsPeak, budget))
            StatusChip(label: "Max", value: String(format: "%.1f ms", engine.renderMsPeak),
                       warn: engine.renderMsPeak > budget)
            StatusChip(label: "Drop", value: "\(engine.droppedTicks)", warn: engine.droppedTicks > 0)
                .onTapGesture { engine.resetDrops() }
                .help(L("렌더러가 늦어 건너뛴 프레임 수 (앱 시작 이후 누적). 클릭하면 0으로."))
            SystemLoadChips()
            SystemLagChip()
        }
    }
}

/// 2.9.6 (on by default; `defaults write <bundle id> statsChipsIsolated -bool false` = as before, read at launch): the
/// FPS / Render / CPU chips in their own NSHostingView. Their once-a-second ObservableObject publish then updates only
/// that small view graph; in the main window's graph it flushed a transaction that re-placed the whole input
/// LazyVGrid (measureBackwards over the tiles) during a scroll — the largest main-thread cost in a 2.9.6 profile.
struct StatsChipsHost: NSViewRepresentable {
    static let enabled = UserDefaults.standard.object(forKey: "statsChipsIsolated") as? Bool ?? true
    let engine: SwitcherEngine

    func makeNSView(context: Context) -> NSHostingView<AnyView> {
        let v = NSHostingView(rootView: AnyView(EngineStatsChips(stats: engine.stats).environment(engine)))
        v.sizingOptions = [.intrinsicContentSize]
        v.setContentHuggingPriority(.required, for: .horizontal)
        v.setContentHuggingPriority(.required, for: .vertical)
        return v
    }

    func updateNSView(_ v: NSHostingView<AnyView>, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSHostingView<AnyView>, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }
}

/// Whole-Mac CPU · GPU · RAM next to the render figures (SystemLoad).
struct SystemLoadChips: View {
    @ObservedObject var load = SystemLoad.shared

    var body: some View {
        let gb = 1_073_741_824.0
        HStack(spacing: 14) {
            StatusChip(label: "CPU", value: String(format: "%.0f%%", load.cpu), warn: load.cpu > 80)
                .help(L("맥 전체 CPU 사용률"))
            if let g = load.gpu {
                StatusChip(label: "GPU", value: String(format: "%.0f%%", g), warn: g > 85)
                    .help(L("맥 전체 GPU 사용률"))
            }
            StatusChip(label: "RAM", value: String(format: "%.1f/%.0f GB", load.ramUsed / gb, load.ramTotal / gb),
                       warn: load.pressure >= 2 || load.ramUsed / max(1, load.ramTotal) > 0.9, critical: load.pressure >= 4)
                .help(Lf("맥 전체 사용 메모리 · HongMix %@ GB", String(format: "%.1f", load.appRAM / gb))
                      + (load.pressure >= 2 ? "\n" + L("맥의 메모리가 부족합니다. 프레임이 빠질 수 있으니 다른 앱을 닫거나 입력을 줄이세요.") : ""))
        }
    }
}

struct StatusChip: View {
    let label: String
    let value: String
    var warn = false
    var critical = false

    var body: some View {
        HStack(spacing: 4) {
            Text(label).foregroundColor(.secondary)
            Text(value).foregroundColor(critical ? .red : warn ? .orange : Theme.buttonText)
        }
        .font(.system(size: 11).monospacedDigit())
    }
}

// MARK: - Monitors

struct MonitorPane: View {
    @Environment(SwitcherEngine.self) var engine
    let title: String
    let color: Color
    let input: InputSource?
    var editLayers: () -> [EditableLayer] = { [] }
    let source: () -> CVPixelBuffer?
    @AppStorage("previewSafeAreas") private var safeAreas = false
    @AppStorage("previewReframeGuide") private var reframeGuide = false

    private var browser: BrowserInput? { input as? BrowserInput }

    /// The buttons at the right of the title bar. `icons`: a narrow monitor shows them without words.
    private func controls(mono: Bool, icons: Bool) -> some View {
        HStack(spacing: 6) {
            if let b = browser, !engine.positionEdit {
                // the Web Browser input's own pages only: Back in a Remote Guest input would leave the call
                if b.config.kind == .browser {
                    BrowserNavButtons(browser: b, live: engine.isOnAir(b.id), height: mono ? 18 : 16)
                }
                BrowserBadge(browser: b, iconOnly: icons)
            }
            if title == "Preview" {
                Button { safeAreas.toggle() } label: {
                    Image(systemName: "rectangle.dashed")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6).frame(height: 16)
                        .background(safeAreas ? Color.white.opacity(0.9) : Color.black.opacity(0.3))
                        .foregroundColor(safeAreas ? .black : .white)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(L("Safe Areas — 90% 액션 세이프 / 80% 타이틀 세이프 / 중앙 표시"))
            }
            if title == "Preview" {
                // Changes direct live (white) or on the next take (yellow), and the key for waiting changes
                let direct = engine.changesDirectLive
                Button { engine.changesDirectLive.toggle() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: direct ? "bolt.fill" : "hourglass")
                        if !icons { Text(direct ? L("바로 송출") : L("전환 시 송출")) }
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6).frame(height: 16)
                    .background(direct ? Color.black.opacity(0.3) : Color.yellow.opacity(0.9))
                    .foregroundColor(direct ? .white : .black)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(direct ? L("바로 송출") : L("전환 시 송출"))
                .help(L("켜짐: 방송 중인 입력의 위치·크롭·색 변경이 바로 나갑니다. 꺼짐: 프리뷰에만 보이고 다음 전환(CUT/AUTO)이나 '변경 사항 송출'로 나갑니다"))
                let held = engine.heldChangeCount
                if held > 0 {
                    Button { engine.applyHeldChanges() } label: {
                        Text(Lf("변경 사항 송출 (%@)", "\(held)"))
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6).frame(height: 16)
                            .background(Color.yellow).foregroundColor(.black)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(L("기다리는 변경 사항을 지금 방송에 내보냅니다 (화면 전환 없이)"))
                }
            }
            Button { engine.positionEdit.toggle() } label: {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    if !icons { Text(L("위치")) }
                }
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 6).frame(height: 16)
                .background(engine.positionEdit ? Color.yellow.opacity(0.9) : Color.black.opacity(0.3))
                .foregroundColor(engine.positionEdit ? .black : .white)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("위치"))
            .help(L("위치 편집: 모니터에서 입력·자막·이미지를 드래그해 옮기고 모서리로 크기 조절 (Input Settings › Position 값이 바뀝니다)"))
        }
    }

    var body: some View {
        let mono = AppSkin.isMono
        let headerTally = mono && AppLook.tallyHeader
        let radius: CGFloat = mono ? (AppLook.hardware ? 4 : 10) : 0
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if mono {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(title == "Output" ? "PROGRAM" : title.uppercased())
                        .font(.system(size: 11, weight: .bold)).tracking(0.6).fixedSize()
                    Text(input.map { "· \($0.name)" } ?? "")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color(white: 0.6))
                        .lineLimit(1)
                } else {
                    Text(title)
                        .font(.system(size: 12, weight: .bold)).fixedSize()
                    Text(input?.name ?? "")
                        .font(.system(size: 12))
                        .lineLimit(1)
                }
                if let i = input {
                    InputFormatLabel(slot: i.video, size: 10)
                    MonitorLossChip(input: i)
                }
                Spacer(minLength: 0)
                // 3.0.2: whole words or icons only, never cut words; a long input name gives way first
                ViewThatFits(in: .horizontal) {
                    controls(mono: mono, icons: false).fixedSize()
                    controls(mono: mono, icons: true).fixedSize()
                }
                .layoutPriority(1)
            }
            .foregroundColor(.white)
            .padding(.horizontal, mono ? 10 : 8)
            .frame(height: mono ? 26 : 22)
            .background(mono ? Theme.panelDark : color)
            .overlay(headerTally ? TallyHeaderTint(color: color, live: title == "Output").allowsHitTesting(false) : nil)
            .overlay(alignment: .bottom) {
                if headerTally { Rectangle().fill(color).frame(height: 2).allowsHitTesting(false) }
            }
            ZStack {
                MonitorView(fps: 60, countDraws: title == "Output", source: source)
                if title == "Preview" && safeAreas {
                    SafeAreaGuides().allowsHitTesting(false)
                }
                if title == "Preview" && reframeGuide, let o = engine.outputs.first(where: { $0.isReframed }) {
                    ReframeGuide(output: o).allowsHitTesting(false)
                }
                if title == "Output" {
                    OutputAlerts()
                }
                if engine.positionEdit {
                    PositionEditLayer(layers: editLayers())
                } else if title == "Preview", let m = input as? MultiLayoutInput {
                    MultiLayoutPreviewBoxMenu(ml: m)
                } else if let b = browser {
                    BrowserInteractionLayer(browser: b, sourceSize: {
                        // both monitors draw the composed 16:9 frame
                        guard let pb = source() else { return nil }
                        return CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
                    })
                }
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .background(Color.black)
            TransportBar(input: input)
        }
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        // tally at full strength: it is the on-air cue — or, with the title-bar option, only in the bar
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .stroke(headerTally ? Color.white.opacity(0.12) : color, lineWidth: headerTally ? 1 : (mono ? 1.5 : 2)))
        .frame(maxWidth: .infinity)
    }
}

/// MultiLayout on Preview: right-click a box in the picture → another input for that box.
struct MultiLayoutPreviewBoxMenu: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var ml: MultiLayoutInput   // held boxes and box inputs change without the Preview input changing
    /// The box under the pointer: only changes when the pointer crosses into another box (re-renders the menu then).
    @ViewState private var hoverBox: Int? = nil
    /// The pointer itself, written on every move without re-rendering; the menu re-picks from it when the
    /// MultiLayout changes (a scene take under a still pointer must not leave the old box in the menu).
    @ViewState private var pointer = PointerRef()

    final class PointerRef { var at: CGPoint?; var size: CGSize = .zero }

    /// The box under `pointer` now. nil when the MultiLayout itself is moved / cropped / mirrored on Preview (its
    /// boxes are not where the scene says): then the menu lists every box by number instead of guessing.
    private func pick() -> Int? {
        guard let p = pointer.at, ml.adjust.isIdentityPlacement else { return nil }
        let s = ml.multiLayout
        return MLPick.box(s.scenes.indices.contains(s.scene) ? s.scenes[s.scene] : nil,
                          x: Double(p.x), y: Double(p.y), viewW: Double(pointer.size.width), viewH: Double(pointer.size.height),
                          frameW: Double(engine.format.width), frameH: Double(engine.format.height))
    }

    var body: some View {
        _ = hoverBox                      // re-render when the pointer moves into another box
        let k = pick()
        let shownOnAir = engine.multiLayoutBoxMenuOnAir(ml.id)
        return GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                .overlay(alignment: .topLeading) {
                    if !ml.heldBoxes.isEmpty {
                        Text(Lf("대기: %@", ml.heldBoxes.boxes.map { Lf("상자 %@ → %@", "\($0 + 1)", name(ml.wantedInput(box: $0))) }.joined(separator: ", ")))
                            .font(.system(size: 10, weight: .heavy)).foregroundColor(.black)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.yellow, in: RoundedRectangle(cornerRadius: 3))
                            .padding(6)
                            .allowsHitTesting(false)
                    }
                }
                .onContinuousHover { phase in
                    if case .active(let p) = phase { pointer.at = p; pointer.size = geo.size } else { pointer.at = nil }
                    let now = pick()
                    if now != hoverBox { hoverBox = now }
                }
                .contextMenu {
                    if let k {
                        Text(Lf("상자 %@", "\(k + 1)"))
                        choices(k, shownOnAir)
                    } else {
                        ForEach(0..<MLScene.boxCount, id: \.self) { k in
                            Menu(Lf("상자 %@ — %@", "\(k + 1)", name(ml.wantedInput(box: k)))) { choices(k, shownOnAir) }
                        }
                    }
                }
        }
    }

    private func name(_ id: UUID?) -> String { id.flatMap { engine.input(withID: $0)?.name } ?? L("비어 있음") }

    @ViewBuilder private func choices(_ k: Int, _ shownOnAir: Bool) -> some View {
        let cur = ml.wantedInput(box: k)
        Button((cur == nil ? "✓ " : "") + L("비어 있음")) { engine.chooseMultiLayoutBox(ml, nil, box: k, shownOnAir: shownOnAir) }
            .disabled(cur != nil && !ml.multiLayout.canEmpty(box: k))
        Divider()
        ForEach(engine.inputs.filter { $0.id != ml.id && !$0.kind.isAudioOnly }, id: \.id) { i in
            Button((cur == i.id ? "✓ " : "") + i.name) { engine.chooseMultiLayoutBox(ml, i.id, box: k, shownOnAir: shownOnAir) }
        }
    }
}

/// Tally tint of a monitor title bar (Black & White skin, colour-in-the-title-bar option). Red reads much
/// darker than green at the same opacity, so Program gets a stronger tint to look as strong as Preview.
/// Hardware look: the same light-top / dark-bottom sheen as the keys, so the bar reads as a lit panel.
struct TallyHeaderTint: View {
    let color: Color
    let live: Bool

    var body: some View {
        ZStack {
            color.opacity(live ? 0.36 : 0.22)
            if AppLook.hardware {
                LinearGradient(stops: [
                    .init(color: .white.opacity(0.14), location: 0),
                    .init(color: .white.opacity(0.04), location: 0.48),
                    .init(color: .black.opacity(0.02), location: 0.52),
                    .init(color: .black.opacity(0.18), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                VStack(spacing: 0) {
                    Rectangle().fill(Color.white.opacity(0.16)).frame(height: 0.75)   // top edge highlight
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

struct MonitorLossChip: View {
    @ObservedObject var input: InputSource
    var body: some View {
        if input.signalLost { SignalLostBadge(input: input, big: true).padding(-4) }
    }
}

/// 3.0.2: Back, Forward and Refresh for the web page on that monitor. Only in HongMix's window, never in the picture.
struct BrowserNavButtons: View {
    @ObservedObject var browser: BrowserInput
    let live: Bool          // on air (Program, an overlay, a MultiLayout …): the picture changes at once
    let height: CGFloat

    var body: some View {
        HStack(spacing: 2) {
            // dimmed without a page to go to, but never locked: some pages report their history late
            button("chevron.left", L("뒤로"), on: browser.canGoBack) { browser.goBack() }
            button("chevron.right", L("앞으로"), on: browser.canGoForward) { browser.goForward() }
            button("arrow.clockwise", L("새로 고침"), on: true) { browser.reload() }
        }
        .fixedSize()
    }

    private func button(_ symbol: String, _ name: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.white.opacity(on ? 1 : 0.35))
                .frame(width: 24, height: height)
                .background(Color.black.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .help(live ? Lf("%@ (방송 화면이 바로 바뀝니다)", name) : name)
    }
}

/// Shows that the browser in this monitor takes mouse/keyboard, and whether it currently has the keyboard.
struct BrowserBadge: View {
    @ObservedObject var browser: BrowserInput
    var iconOnly = false

    var body: some View {
        if browser.mouseEnabled {
            HStack(spacing: 4) {
                Image(systemName: browser.keyboardFocused ? "keyboard.fill" : "cursorarrow.click")
                if !iconOnly { Text(browser.keyboardFocused ? L("키보드 입력 중 · Esc 해제") : L("클릭해서 조작")).lineLimit(1) }
            }
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(browser.keyboardFocused ? Color.orange : Color.black.opacity(0.35))
            .clipShape(Capsule())
            .help(L("모니터에서 웹 페이지를 바로 마우스/키보드로 조작합니다. Esc 또는 다른 곳을 클릭하면 스위처 단축키로 돌아갑니다."))
        }
    }
}

// MARK: - Bottom bar

struct BottomBar: View {
    @AppStorage(GuestCallEngine.enabledKey) private var remoteGuests = false   // Settings › Remote Guests
    @ObservedObject private var mixerDock = MixerDock.shared
    @AppStorage(ModulesLayout.key) private var modulesOn = false
    @AppStorage(BarTools.key) private var barTools = ""
    @AppStorage(BarTools.pinKey) private var barPins = ""
    @AppStorage(HyperDeckEngine.enabledKey) private var hyperdeckOn = false     // a pinned HyperDeck / Videohub follows its feature
    @AppStorage(VideohubEngine.enabledKey) private var videohubOn = false
    @AppStorage(BarTools.onKey) private var barToolsOn = false   // option, off: tools stay in ⋯ Tools only (2.9.5)
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.openWindow) private var openWindow
    @Binding var sheet: SheetRequest?
    @Binding var outputsSheet: OutputKind?

    private func pinnedTools(_ tools: [BarTools.Tool], iconOnly: Bool) -> some View {
        HStack(spacing: 6) { BarToolButtons(tools: tools, iconOnly: iconOnly) }
    }

    private func pinnedMenu(_ tools: [BarTools.Tool]) -> some View {
        Menu {
            ForEach(tools) { t in Button { openWindow(id: t.id) } label: { Label(t.title, systemImage: t.symbol) } }
            Divider()
            Menu(L("바에서 제거")) {
                ForEach(tools) { t in Button(t.title) { BarTools.remove(t.id) } }
            }
        } label: {
            Image(systemName: "pin").font(.system(size: 11, weight: .semibold)).foregroundColor(.white)
                .frame(width: 30, height: 30)
                .background(Theme.button)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .hmBevel(cornerRadius: Theme.radius)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(L("바에 둔 도구"))
    }

    /// Opens a tool from ⋯ Tools; with "Show used tools" on it gets a bar button from then on.
    private func openTool(_ id: String) {
        openWindow(id: id)
        BarTools.use(id)
    }
    @ViewState private var utilitySheet: UtilitySheet?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private enum UtilitySheet: String, Identifiable {
        case overlay, scheduler, captions, preflight, monitoring, multiCorder, allOutputs
        var id: String { rawValue }
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                openWindow(id: "statistics")
            } label: {
                Image(systemName: "chart.bar.xaxis")
                    .foregroundColor(.white)
                    .frame(width: 30, height: 30)
                    .background(Theme.button)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .hmBevel(cornerRadius: Theme.radius)
            }
            .buttonStyle(.plain)
            .help(L("Statistics — 별도 모니터링 창 열기 (다른 디스플레이·데스크톱으로 이동 가능)"))
            Button {
                sheet = SheetRequest(kind: .media, editing: nil)
            } label: {
                Text("Add Input")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(Theme.button)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .hmBevel(cornerRadius: Theme.radius)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("i", modifiers: [.command])
            .help(L("입력 추가 (⌘I)"))

            OutputBarButton(title: "Record", kind: .record, outputsSheet: $outputsSheet).overlay(FrameLossBorder(button: .record)).encodeWarning(at: .record)
            OutputBarButton(title: "External", kind: .ndi, alsoKinds: [.omt, .decklink], outputsSheet: $outputsSheet)
            OutputBarButton(title: "Stream", kind: .stream, outputsSheet: $outputsSheet).overlay(FrameLossBorder(button: .stream)).encodeWarning(at: .stream)
            FullscreenBarButton()
            ToolBarWindowButton(title: "Replay", symbol: "gobackward", windowID: "replay",
                                help: L("Instant Replay — 녹화 · 마크 · 슬로모션 재생"))
                .overlay(FrameLossBorder(button: .replay))
            ToolBarWindowButton(title: "Scopes", symbol: "waveform.path.ecg", windowID: "scopes",
                                help: L("스코프 — 파형 · 벡터스코프 · 히스토그램"))
            // 2.9.5 (승훈): PTZ, Talent Cue, Video Cue, MultiLayouts, Remote Guests moved into Tools
            ToolBarWindowButton(title: "MultiView", symbol: "rectangle.split.3x3", windowID: "multiview",
                                help: L("MultiView — 레이아웃 · 칸마다 화면 선택 · 여러 개 만들어 모니터에 보내기"))
            let _ = (remoteGuests, hyperdeckOn, videohubOn)
            let pinned = BarTools.tools(pins: barPins, used: barTools, usedOn: barToolsOn)
            if !pinned.isEmpty {
                // 3.0.2 (#147): names when they fit, else icons only (the name in the tooltip): never past the window
                ViewThatFits(in: .horizontal) {
                    pinnedTools(pinned, iconOnly: false)
                    pinnedTools(pinned, iconOnly: true)
                    pinnedMenu(pinned)          // the narrowest window: one button with the list
                }
            }
            ShowSafetyBar()
            Spacer()
            // 2.9.6 (승훈): Audio Mixer toggle and ⋯ Tools sit at the right end of the bar
            Button {
                engine.mixerVisible.toggle()
            } label: {
                Image(systemName: "slider.vertical.3")
                    .foregroundColor(.white)
                    .frame(width: 30, height: 30)
                    .background((modulesOn ? engine.layoutMixerVisible : mixerDock.visible) ? Theme.accent : Theme.button)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .hmBevel(cornerRadius: Theme.radius)
            }
            .buttonStyle(.plain)
            .help(L("Audio Mixer 보이기/숨기기"))

            Menu {
                Button(engine.multiCorderOn ? L("MultiCorder 녹화 중지") : L("MultiCorder 시작")) {
                    if engine.multiCorderOn { OutputBarButton.confirmStopMultiCorder { engine.stopMultiCorder() } } else { engine.clickStartMultiCorder() }
                }
                Button(L("MultiCorder 설정…")) { ShowLock.run(L("설정 열기")) { utilitySheet = .multiCorder } }
                Button(L("모든 출력 보기…")) { ShowLock.run(L("설정 열기")) { utilitySheet = .allOutputs } }
                Divider()
                Button("PTZ") { openTool("ptz") }
                Button("Camera Control (CCU)") { openTool("ccu") }
                Button("Talent Cue") { openTool("talentcue") }
                Button(L("인터컴")) { openTool("intercom") }
                Button(L("맥 연결…")) { openTool("maclink") }
                Button("Video Cue") { openTool("videocue") }
                Button(L("H 타이틀 데스크")) { openTool("titledesk") }
                Button("MultiLayouts") { openTool("multilayouts") }
                if remoteGuests { Button("Remote Guests") { openTool("videocall") } }
                Toggle(L("사용한 도구를 아래 바에 표시"), isOn: $barToolsOn)
                Divider()
                ShowSafetyMenu()        // 3.0.7
                Divider()
                ToolWindowToggles()     // 2.9.4 v2: AUX / audio matrix / colour match / Stinger (✓ = open)
                Divider()
                Button(L("Overlay 설정…")) { utilitySheet = .overlay }
                Button(L("Rundown / 큐시트")) { openWindow(id: "rundown") }
                Button(L("스케줄러…")) { utilitySheet = .scheduler }
                Button(L("자막…")) { utilitySheet = .captions }
                Button(L("송출 전 점검…")) { utilitySheet = .preflight }
                Button(L("A/V 싱크 측정…")) { openWindow(id: "avsync") }
                Button(L("상황판 / 블랙박스…")) { utilitySheet = .monitoring }
                Divider()
                Button(L("스냅샷 저장")) { engine.snapshot() }
            } label: {
                Label(L("도구"), systemImage: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Theme.button)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .hmBevel(cornerRadius: Theme.radius)
            }
            // 2.9.6: button-style menu with a plain button draws our own label (a borderless menu drew it its own
            // way: no background and an empty black square, U2/R2)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .overlay(FrameLossBorder(button: .tools))       // MultiCorder is in this menu
            .encodeWarning(at: .tools, radius: Theme.radius)
            .help(L("도구: MultiCorder, 모든 출력, Overlay, 큐시트, 스케줄, 자막, 상황판, 스냅샷"))

            // 2.9.5 (승훈): no orange status text in the bar; Statistics moved to the far left
        }
        .padding(.horizontal, AppSkin.isMono ? 10 : 8)
        .padding(.vertical, 5)
        .hmGlass(cornerRadius: 22)
        .padding(.horizontal, AppSkin.isMono ? 8 : 0)
        .padding(.bottom, AppSkin.isMono ? 6 : 0)
        .sheet(item: $utilitySheet) { destination in
            switch destination {
            case .overlay: OverlaySettingsSheet().environment(engine)
            case .scheduler: SchedulerSheet(scheduler: engine.scheduler).environment(engine)
            case .captions: CaptionsSheet(captions: engine.captions).environment(engine)
            case .preflight: PreflightSheet().environment(engine)
            case .monitoring: MonitoringSheet(srt: engine.srtMonitor, box: engine.blackbox).environment(engine)
            case .multiCorder: MultiCorderSheet().environment(engine)
            case .allOutputs: OutputsSheet().environment(engine)
            }
        }
    }
}

/// "Record ⚙" style toggle: main part starts/stops, gear opens settings.
struct OutputBarButton: View {
    @ObservedObject private var stop = RecordingStop.shared
    private var stopped: Bool { kind == .record && stop.rec }
    private let stopRed = Color(red: 1, green: 0.42, blue: 0.38)

    static func confirmStopMultiCorder(_ go: @escaping () -> Void) {
        if ShowLock.shared.on { return ShowLock.shared.ask(L("MultiCorder 녹화 중지"), go) }
        LossConfirm.ask(L("MultiCorder가 녹화 중입니다. 정말 멈출까요?"), L("멈추면 입력별 녹화 파일이 모두 닫힙니다."), L("녹화 멈추기"), go: go)
    }

    /// "The stream is live — stop it?" Cancel is the default (Return / Esc).
    static func confirmStopStream(_ go: @escaping () -> Void) {
        if ShowLock.shared.on { return ShowLock.shared.ask(L("스트림 멈추기"), go) }
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = L("스트림이 방송 중입니다. 정말 멈출까요?")
        a.informativeText = L("멈추면 시청자에게 방송이 끊깁니다.")
        let stop = a.addButton(withTitle: L("스트림 멈추기"))
        let cancel = a.addButton(withTitle: L("취소"))
        stop.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
        stop.hasDestructiveAction = true
        NonModalAlert.show(a, id: "stopStream", focus: true) { r in if r == .alertFirstButtonReturn { go() } }
    }

    @Environment(SwitcherEngine.self) var engine
    let title: String
    let kind: OutputKind
    var alsoKinds: [OutputKind] = []
    @Binding var outputsSheet: OutputKind?

    private var kinds: [OutputKind] { [kind] + alsoKinds }
    @ViewState private var preflight = false
    @ViewState private var streamMonitor = false
    @ViewState private var recordBox = false
    @ViewState private var recordBoxClosed: TimeInterval = 0

    /// The box closed while the mouse button of this very press was down. A press without a mouse (keyboard, VoiceOver) never did that.
    private var pressClosedBox: Bool {
        guard NSApp.currentEvent?.type == .leftMouseUp else { return false }
        let down = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
        return ProcessInfo.processInfo.systemUptime - recordBoxClosed <= down + 0.05
    }

    private func startRecording() { engine.clickStart(kinds: kinds, at: .record) }
    /// "6" while everything records, "4 · 2 paused"; "" = one recording.
    private func recordCount(_ rows: [RecordRow]) -> String {
        let resting = rows.filter { $0.pausedSince != nil }.count
        guard rows.count > 1 else { return "" }
        return resting == 0 ? Lf("%@개", "\(rows.count)") : Lf("%@개 · %@개 일시정지", "\(rows.count - resting)", "\(resting)")
    }

    /// Monochrome: capsule with live status — "● REC 00:12:31 · 30.0 Mb/s".
    @ViewBuilder private func monoLabel(on: Bool, error: Bool, rows: [RecordRow]) -> some View {
        let short: String = kind == .record ? "REC" : (kind == .stream ? "STREAM" : title.uppercased())
        let running = engine.outputs.filter { kinds.contains($0.config.kind) && $0.running }
        if !on {
            // idle: no 1 s timer
            Text(short).foregroundColor(.white)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1).fixedSize()        // never wraps ("STREA/M") when the bar gets crowded
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(Color.white.opacity(0.07))
        } else {
        Ticker(every: 1) { ctx in
            HStack(spacing: 7) {
                if stopped {
                    Text(L("⚠ REC 멈춤")).foregroundColor(stopRed)
                } else if on {
                    let diskWarn = kind == .record && (engine.recordingSafety.diskWarning || rows.contains { $0.pausedSince != nil })
                    let count = recordCount(rows)
                    let name: String = count.isEmpty ? "● " + short : "● " + short + " " + count
                    Text(name).foregroundColor(error || diskWarn ? .orange : Color(red: 1, green: 0.42, blue: 0.38))
                        .fixedSize().layoutPriority(2)      // 2.9.6: "● REC" always shows (R1)
                    let since = (kind == .record ? rows.filter { $0.pausedSince == nil }.compactMap(\.since) : running.compactMap { $0.liveSince }).min()
                    let t = since.map { Int(ctx.date.timeIntervalSince($0)) } ?? 0
                    let mbps = running.map { $0.lastKbps }.reduce(0, +) / 1000
                    // REC also shows the disk time left ("· 38 min left"), orange once below the warning threshold
                    let left = kind == .record ? engine.recordingSafety.lowestRemainingSeconds.flatMap { $0 < 24 * 3600 ? $0 : nil } : nil
                    Text(String(format: "%02d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60) +
                         (left != nil ? " · " + RecordingSafety.remainingText(left) : (mbps > 0 ? String(format: " · %.1f Mb/s", mbps) : "")))
                        .foregroundColor(diskWarn ? .orange : Color(white: 0.72))
                        .monospacedDigit()
                        .fixedSize()            // 2.9.6: never "00:03:19 · 0.0…" (the bar's spacer gives way)
                } else {
                    Text(short).foregroundColor(.white)
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)   // 2.9.6: the pill keeps its width; the bar's spacer gives way
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(stopped ? .clear : on ? Theme.program.opacity(error ? 0.10 : 0.16) : Color.white.opacity(0.07))
        }
        }
    }

    var body: some View {
        let configured = engine.outputs.contains { kinds.contains($0.config.kind) }
        let rows = kind == .record ? engine.recordRows : []         // 3.0.7: MultiCorder's too
        let on = kinds.contains { engine.anyRunning(kind: $0) } || !rows.isEmpty
        let allPaused = !rows.isEmpty && rows.allSatisfy { $0.pausedSince != nil }, somePaused = rows.contains { $0.pausedSince != nil }
        // nothing records any more, it only says so: a press ends that without a question, as before
        let dead = on && stopped && !rows.contains(where: \.iso) && engine.outputs.allSatisfy({ $0.config.kind != .record || !$0.running || $0.config.returnFeed || $0.fault != nil })
        let error = engine.outputs.contains { kinds.contains($0.config.kind) && $0.running && $0.state == Int32(MC_STATE_ERROR) }
        // stream: running but not connected (failed / reconnecting) → blinking orange instead of red
        let disconnected = kind == .stream && engine.outputs.contains {
            kinds.contains($0.config.kind) && $0.running && $0.state != Int32(MC_STATE_RUNNING)
        }
        // 3.0.6: connected, but the internet is slower than the bitrate: the same orange, other words
        let wasLive = disconnected && engine.outputs.contains { $0.config.kind == .stream && $0.running && $0.state != Int32(MC_STATE_RUNNING) && $0.wasConnected }
        let slowLine = kind == .stream && !disconnected && engine.outputs.contains { $0.config.kind == .stream && $0.running && $0.lineSlow }
        let warn: Bool = error || somePaused || (kind == .record && engine.recordingSafety.diskWarning)
        let edge: Bool = disconnected || slowLine || somePaused
        HStack(spacing: 0) {
            Button {
                if !configured && rows.isEmpty {
                    outputsSheet = kind
                } else if !on && kind == .stream && engine.preflight().contains(where: { $0.level != .ok && !($0.group == "mac" && MacAppearance.shown) }) {
                    MacAppearance.shown = true
                    preflight = true          // something needs a look before going live
                } else if dead {
                    for k in kinds { engine.setOutputs(kind: k, running: false) }      // 3.0.2: nothing records: nothing to ask about
                } else if on && kind == .record {
                    // 3.0.7: one that is paused goes on at once; else the box above the button asks (a click never ends a recording by accident)
                    if recordBox { recordBox = false }
                    else if pressClosedBox { }          // it closes itself as the mouse goes down: this press meant that
                    else if rows.count == 1 && allPaused { engine.pauseRecordings(false, rows) }
                    else { recordBox = true }
                } else if on && kind == .stream {
                    // the same for a live stream: the audience would lose the broadcast
                    Self.confirmStopStream { for k in kinds { engine.setOutputs(kind: k, running: false) } }
                } else {
                    if on { ShowLock.run(L("External 출력 멈추기")) { for k in kinds { engine.setOutputs(kind: k, running: false) } } }
                    else { engine.clickStart(kinds: kinds, at: kind == .record ? .record : .stream) }
                }
            } label: {
                if disconnected || slowLine {
                    BlinkingLabel(text: AppSkin.isMono ? "● STREAM" : title, note: slowLine ? L("인터넷 느림") : wasLive ? L("끊김") : L("연결 안 됨"), mono: AppSkin.isMono)
                } else if allPaused && !stopped {
                    let since = rows.compactMap(\.pausedSince).min() ?? Date()
                    if rows.count == 1 {
                        BlinkingLabel(text: L("일시정지됨"), note: L("눌러서 녹화 재개"), mono: AppSkin.isMono, clock: { RecordRow.rest(since, $0) })
                    } else {
                        BlinkingLabel(text: Lf("%@개 모두 일시정지", "\(rows.count)"), note: "", mono: AppSkin.isMono, clock: { RecordRow.rest(since, $0) })
                    }
                } else if AppSkin.isMono {
                    monoLabel(on: on, error: error, rows: rows)
                } else {
                    let count = recordCount(rows)
                    let name: String = on && stopped ? L("⚠ REC 멈춤") : count.isEmpty ? title : title + " " + count
                    Text(name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(on && stopped ? stopRed : .white)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(on && stopped ? .clear : on ? (warn ? Color.orange : Theme.live) : Theme.button)
                }
            }
            .buttonStyle(.plain)
            .modifier(LockCover(active: kind == .record ? dead : on, what: kind == .record ? L("녹화 멈추기") : kind == .stream ? L("스트림 멈추기") : L("External 출력 멈추기")) {
                for k in kinds { engine.setOutputs(kind: k, running: false) }
            })
            .popover(isPresented: $recordBox, arrowEdge: .top) {
                RecordBox(start: startRecording, close: { recordBox = false }).environment(engine)
            }
            .onChange(of: recordBox) { _, open in if !open { recordBoxClosed = ProcessInfo.processInfo.systemUptime } }
            Button {
                ShowLock.run(L("설정 열기")) { outputsSheet = kind }
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.8))
                    .frame(width: AppSkin.isMono ? 28 : 22, height: 30)
                    .background(AppSkin.isMono ? Color.white.opacity(0.06) : Theme.button.opacity(0.8))
            }
            .buttonStyle(.plain)
            .help(Lf("%@ 설정", "\(title)"))
            if kind == .stream {
                Button { streamMonitor = true } label: {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.8))
                        .frame(width: AppSkin.isMono ? 28 : 22, height: 30)
                        .background(AppSkin.isMono ? Color.white.opacity(0.06) : Theme.button.opacity(0.8))
                }
                .buttonStyle(.plain)
                .help(L("송출 모니터"))
                .popover(isPresented: $streamMonitor, arrowEdge: .top) { StreamMonitorView().environment(engine) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: AppSkin.isMono ? 15 : 3, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppSkin.isMono ? 15 : 3, style: .continuous)
            .stroke(on && stopped ? stopRed : AppSkin.isMono ? (edge ? BlinkingLabel.orange : on ? Theme.program.opacity(0.55) : Color.white.opacity(0.10)) : .clear, lineWidth: 1))
        .help(disconnected ? L("송출 연결 안 됨 — 다시 연결하는 중 (설정에서 상태 확인)") : slowLine ? L("인터넷이 이 스트림의 비트레이트보다 느립니다 — 받는 쪽 화면이 깨질 수 있습니다") : "")
        .sheet(isPresented: $preflight) {
            PreflightSheet(proceedTitle: L("그래도 송출 시작"), onProceed: {
                engine.clickStart(kinds: kinds, at: kind == .record ? .record : .stream)
            })
            .environment(engine)
        }
    }
}

struct FullscreenBarButton: View {
    @ObservedObject private var displayOutput = FullscreenOutput.shared   // display output state (not via engine refresh)
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var showSettings = false

    var body: some View {
        let output = FullscreenOutput.shared
        let on = output.isShowing
        let mono = AppSkin.isMono
        HStack(spacing: 0) {
            Button {
                let go = { output.toggle(engine: engine); displayOutput.objectWillChange.send() }
                if on { ShowLock.run(L("디스플레이 출력 끄기")) { if output.isShowing { go() } } } else { go() }
            } label: {
                HStack(spacing: 6) {
                    if mono && on { Text("●").foregroundColor(Color(red: 1, green: 0.42, blue: 0.38)) }
                    Text(mono ? "DISPLAY" : "Display")
                    if mono && on {
                        Text(output.source.label).foregroundColor(Color(white: 0.72)).lineLimit(1)
                    }
                    let extra = DisplayMap.shared.showingCount + OutputWindows.shared.openCount
                    if extra > 0 {
                        Text("+\(extra)")
                            .foregroundColor(Color(white: 0.85))
                            .help(Lf("모니터별 출력 %@개 켜짐", "\(extra)"))
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(mono ? (on ? Theme.program.opacity(0.16) : Color.white.opacity(0.07)) : (on ? Theme.live : Theme.button))
            }
            .buttonStyle(.plain)
            .help(L("디스플레이 출력 켜기/끄기"))
            Button { ShowLock.run(L("설정 열기")) { showSettings.toggle() } } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.8))
                    .frame(width: mono ? 28 : 22, height: 30)
                    .background(mono ? Color.white.opacity(0.06) : Theme.button.opacity(0.8))
            }
            .buttonStyle(.plain)
            .help(L("디스플레이 출력 설정"))
            .popover(isPresented: $showSettings, arrowEdge: .top) {
                DisplaySettingsPanel().environment(engine)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: mono ? 15 : Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: mono ? 15 : Theme.radius, style: .continuous)
            .stroke(mono ? (on ? Theme.program.opacity(0.55) : Color.white.opacity(0.10)) : .clear, lineWidth: 1))
    }
}

/// Bottom-bar shortcut to a tool window (Instant Replay, Scopes).
struct ToolBarWindowButton: View {
    @Environment(\.openWindow) private var openWindow
    let title: String
    let symbol: String
    let windowID: String
    let help: String
    var iconOnly = false        // 3.0.2 (#147): a narrow bar shows pinned tools as icons
    var marked = false          // a tool the operator put there: blue edge

    var body: some View {
        let mono = AppSkin.isMono
        Button { openWindow(id: windowID) } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                if !iconOnly { Text(title).font(.system(size: 12, weight: .semibold)) }
            }
            .lineLimit(1).fixedSize()
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(mono ? Color.white.opacity(0.07) : Theme.button)
            .clipShape(RoundedRectangle(cornerRadius: mono ? 15 : Theme.radius, style: .continuous))
            .hmBevel(cornerRadius: mono ? 15 : Theme.radius)
            .overlay(RoundedRectangle(cornerRadius: mono ? 15 : Theme.radius, style: .continuous)
                .strokeBorder(marked ? Color.accentColor : (mono ? Color.white.opacity(0.10) : .clear), lineWidth: marked ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct MultiCorderSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text(L("MultiCorder — 입력별 ISO 녹화")).font(.headline).padding()
            Form {
                Section(L("저장")) {
                    HStack {
                        TextField(L("폴더"), text: Bindable(engine).multiCorderSettings.folder)
                        Button(L("선택…")) {
                            let p = NSOpenPanel()
                            p.canChooseDirectories = true
                            p.canChooseFiles = false
                            p.canCreateDirectories = true
                            if p.runModal() == .OK, let u = p.url { engine.multiCorderSettings.folder = u.path }
                        }
                    }
                    Picker(L("코덱"), selection: Bindable(engine).multiCorderSettings.videoCodec) {
                        Text("H.264").tag("h264")
                        Text("HEVC").tag("hevc")
                        Text("ProRes 422").tag("prores")
                    }
                    Picker(L("컨테이너"), selection: engine.multiCorderSettings.videoCodec == "prores" ? .constant("mov") : Bindable(engine).multiCorderSettings.container) {
                        Text("MOV").tag("mov")
                        Text("MP4").tag("mp4")
                        Text("MPEG-TS").tag("ts")
                    }
                    .disabled(engine.multiCorderSettings.videoCodec == "prores")
                    NumberField(L("비트레이트"), value: Bindable(engine).multiCorderSettings.videoKbps, in: 2000...150000, unit: "kbps", step: 2000)
                    DiskTestRow(folder: engine.multiCorderSettings.folder)
                }
                Section { EncodeLoadSection() }
                Section(L("녹화할 입력")) {
                    ForEach(engine.inputs) { i in
                        MultiCorderInputRow(input: i, number: engine.number(of: i))
                    }
                    if let note = engine.isoDelayNote {
                        Text(note).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .formStyle(.grouped)
            .textFieldStyle(.roundedBorder)
            .disabled(engine.multiCorderOn)
            HStack {
                Text(engine.multiCorderOn ? L("녹화 중에는 설정을 바꿀 수 없습니다") : L("시작·중지: 아래 바의 도구(⋯) 메뉴 › MultiCorder 시작"))
                    .font(.caption).foregroundColor(engine.multiCorderOn ? .orange : .secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L("닫기")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 520, height: 560)
    }
}

struct MultiCorderInputRow: View {
    @ObservedObject var input: InputSource
    let number: Int

    var body: some View {
        Toggle("\(number). \(input.name)", isOn: $input.multiCorder)
    }
}

/// Hidden buttons that provide keyboard shortcuts.
struct KeyboardShortcuts: View {
    @Environment(SwitcherEngine.self) var engine

    /// 3.0.2: a key held down repeats: Space flipped Program back and forth.
    private func once(_ run: () -> Void) {
        if TypingKeys.toField() { return }      // 3.0.5: a field has the cursor: Space / Return are typed there, no cut
        if let ev = NSApp.currentEvent, ev.type == .keyDown, ev.isARepeat { return }
        run()
    }

    var body: some View {
        ZStack {
            Button("Cut") { once { engine.cut() } }.keyboardShortcut(.space, modifiers: [])
            Button("Quick Play") { once { engine.transition(slot: 1) } }.keyboardShortcut(.return, modifiers: [])
            Button("FTB") { once { AirKeyConfirm.run("FadeToBlack", [:], engine) { engine.toggleFTB() } } }.keyboardShortcut("b", modifiers: [.command, .shift])
            ForEach(1..<5) { n in
                Button("Transition \(n)") { once { engine.transition(slot: n) } }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: [.option])
            }
            ForEach(1..<5) { n in    // 2.9.4: Stinger 1–4 (⌥1–4 are the transitions; ⇧ changes the digit)
                Button("Stinger \(n)") { once { engine.stinger(n) } }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: [.control, .option])
            }
            ForEach(1..<10) { n in
                Button("Preview \(n)") {
                    if TypingKeys.toField() { return }      // a digit typed into a field
                    if engine.inputs.count >= n { engine.setPreview(engine.inputs[n - 1].id) }
                }
                .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: [])
                Button("Cut \(n)") {
                    if engine.inputs.count >= n { engine.cutDirect(engine.inputs[n - 1].id) }
                }
                .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: [.command])
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
        .onAppear { TypingKeys.install(windowID: ShortcutManager.windowID) }
    }
}


/// Action-safe (90 %) and title-safe (80 %) guides with a centre cross (vMix Safe Areas).
struct SafeAreaGuides: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                Rectangle().stroke(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .frame(width: w * 0.9, height: h * 0.9).offset(x: w * 0.05, y: h * 0.05)
                Rectangle().stroke(Color.yellow.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .frame(width: w * 0.8, height: h * 0.8).offset(x: w * 0.1, y: h * 0.1)
                Rectangle().fill(Color.white.opacity(0.6)).frame(width: 20, height: 1).offset(x: w / 2 - 10, y: h / 2)
                Rectangle().fill(Color.white.opacity(0.6)).frame(width: 1, height: 20).offset(x: w / 2, y: h / 2 - 10)
            }
        }
    }
}

/// vMix-style alerts drawn on the Output monitor only (not in recordings or streams): one at a time.
struct OutputAlerts: View {
    @Environment(SwitcherEngine.self) var engine
    var body: some View {
        let text: String? = engine.ftbOn ? "FADE TO BLACK" : (engine.lowVolumeAlert ? "LOW VOLUME" : nil)
        if let t = text {
            VStack {
                Spacer()
                Text(t)
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .background(Theme.live.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .padding(.bottom, 12)
            }
            .allowsHitTesting(false)
        }
    }
}


/// Top bar: broadcast delay of running outputs + the DUMP button.
struct DelayStatusChips: View {
    @Environment(SwitcherEngine.self) var engine

    var body: some View {
        ForEach(engine.outputs.filter { $0.running && $0.runOrStored.delaySeconds > 0 }) { o in
            DelayChip(output: o)
        }
    }
}

private struct DelayChip: View {
    @ObservedObject var output: OutputChannel
    @ViewState private var confirm = false

    private var delayText: String {
        let ms = output.delayBufferedMs
        let held = ms >= 60_000 ? String(format: "%d:%02d", ms / 60_000, (ms / 1000) % 60) : String(format: "%.1fs", Double(ms) / 1000)
        let disk = output.delayOnDisk ? " · DISK " + OutputConfig.bytesText(output.delayDiskBytes) : ""
        return "DELAY \(output.config.name) · \(held)\(disk)"
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(output.delayDumped ? L("DELAY 해제됨 (실시간)") : delayText)
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .lineLimit(1).truncationMode(.middle)
                .foregroundColor(.white)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(output.delayDumped ? Color.gray : Color.purple.opacity(0.8))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            if !output.delayDumped {
                Button(L("DUMP")) { confirm = true }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8).padding(.vertical, 1)
                    .background(Theme.live)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .hmBevel(cornerRadius: Theme.radius)
                    .help(L("딜레이 중인 구간을 버리고 바로 실시간으로 내보냅니다 (아직 안 나간 장면이 시청자에게 가지 않음)"))
                    .confirmationDialog(L("딜레이 구간을 버릴까요?"), isPresented: $confirm) {
                        Button(L("DUMP — 지금 실시간으로"), role: .destructive) { output.dumpDelay() }
                    }
            }
        }
    }
}

/// STREAM button while a stream is on but not connected: orange, blinking once a second.
struct BlinkingLabel: View {
    static let orange = Color(red: 0.96, green: 0.52, blue: 0.04)
    let text: String
    let note: String
    let mono: Bool
    var clock: ((Date) -> String)? = nil        // a running time after the text

    var body: some View {
        Ticker(every: 0.5) { ctx in
            let lit = Int(ctx.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            HStack(spacing: 6) {
                Text(text)
                if let clock { Text(clock(ctx.date)).monospacedDigit() }
                if !note.isEmpty { Text(note).font(.system(size: 10, weight: .semibold)) }
            }
            .fixedSize(horizontal: clock != nil, vertical: false)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(lit ? .white : Self.orange)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(lit ? Self.orange : Self.orange.opacity(0.18))
        }
    }
}

/// Audio Mixer window: share the mixer with a sound engineer (browser link with its own key).
private struct MixerLinkButton: View {
    @Environment(SwitcherEngine.self) var engine
    @ViewState private var open = false
    @ViewState private var token = AudioMixerRemote.token
    @ViewState private var remoteOn = APIAccess.enabled

    private var link: String {
        let host = APIAccess.mode == "local" ? "localhost" : (HTTPAPIServer.localIPAddress() ?? "localhost")
        return "http://\(host):8088/mixer?key=\(token)"
    }

    var body: some View {
        Button { open.toggle() } label: { Label(L("링크 공유"), systemImage: "link") }
            .cueKey()
            .help(L("음향 담당자에게 브라우저 링크로 오디오 믹서만 공유"))
            .popover(isPresented: $open) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("오디오 믹서 링크")).font(.headline)
                    Text(L("같은 네트워크의 휴대폰, 태블릿, 노트북에서 엽니다. 오디오 믹서만 조작할 수 있습니다."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !remoteOn {
                        Text(L("원격 제어가 꺼져 있어 링크가 열리지 않습니다.")).font(.caption).foregroundColor(.orange)
                        Button(L("원격 제어 켜기")) {
                            APIAccess.enableForLinks()
                            engine.applyRemoteControl()
                            remoteOn = APIAccess.enabled
                        }
                        LinkButtonNote()
                    } else {
                        Text(link).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        HStack {
                            Button(L("복사")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(link, forType: .string)
                            }
                            Button(L("열기")) { if let u = URL(string: link) { NSWorkspace.shared.open(u) } }
                            Button(L("새 링크")) { token = AudioMixerRemote.newToken() }
                                .help(L("새 링크를 만들면 예전 링크는 더 이상 작동하지 않습니다"))
                        }
                    }
                }
                .padding(14).frame(width: 380)
            }
    }
}

