import SwiftUI
import AppKit

/// Tool window (bottom bar › PTZ): pan/tilt/zoom/focus/presets for one PTZ camera, with keyboard control
/// while the window is in front — WASD move, Q/E zoom in/out, Z/X focus near/far, F auto focus,
/// 1–9 select a PTZ camera (shown as live pictures on top), U I O / J K L / M , . recall presets 1–9,
/// Tab next camera, Shift = fast. Releasing a key stops; leaving the window stops everything.
struct PTZControlWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @AppStorage("ptzControlInput") private var selectedID = ""
    @AppStorage("ptzControlFollowPreview") private var followPreview = true
    /// Control surface look (joystick rim, zoom fader, knobs): an option, off = the look PTZ Control had before.
    @AppStorage(PTZSurfaceLook.key) private var hardwareLook = false

    /// Live inputs (where a PTZ camera can be), configured ones first.
    private var cameras: [InputSource] {
        let live = engine.inputs.filter { $0.isLiveSource }
        return live.filter { $0.config.ptz != nil || $0.kind == .ndi } + live.filter { $0.config.ptz == nil && $0.kind != .ndi }
    }

    /// Inputs with a PTZ camera connected (VISCA address set, or NDI) — the numbered live pictures, max 9.
    private var ptzCameras: [InputSource] {
        Array(engine.inputs.filter { i in
            if let c = i.config.ptz { return c.transport == .ndi || !c.host.isEmpty }
            return i.kind == .ndi
        }.prefix(9))
    }

    /// 3.0.1 (#138): Virtual PTZ inputs, operated here with the same joystick (set up in Tools › Virtual PTZ).
    private var virtuals: [VirtualInput] { VirtualPTZEngine.shared.inputs(engine) }

    private var current: InputSource? {
        cameras.first { $0.id.uuidString == selectedID } ?? virtuals.first { $0.id.uuidString == selectedID }
            ?? ptzCameras.first ?? cameras.first ?? virtuals.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("PTZ Control").font(.headline)
                Spacer()
                Picker("", selection: Binding(get: { current?.id.uuidString ?? "" }, set: { selectedID = $0 })) {
                    if cameras.isEmpty && virtuals.isEmpty { Text(L("PTZ로 쓸 수 있는 입력 없음")).tag("") }
                    ForEach(cameras) { i in Text("\(engine.number(of: i)) \(i.name)").tag(i.id.uuidString) }
                    if !virtuals.isEmpty {
                        Divider()
                        Section(L("가상 PTZ")) {
                            ForEach(virtuals) { v in Text("\(engine.number(of: v)) \(v.name)").tag(v.id.uuidString) }
                        }
                    }
                }
                .labelsHidden()
                .frame(width: 240)
                Toggle(L("Preview 따라가기"), isOn: $followPreview)
                Toggle(L("컨트롤 서피스 모양"), isOn: $hardwareLook)
                    .help(L("조이스틱 테두리·줌 페이더·노브로 보여 줍니다 (메인 창 PTZ 모듈의 조이스틱도 같은 모양)"))
            }
            if !ptzCameras.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 8)], spacing: 8) {
                    ForEach(Array(ptzCameras.enumerated()), id: \.element.id) { k, i in
                        cameraTile(i, number: k + 1)
                    }
                }
            }
            if let v = current as? VirtualInput, v.ptz != nil {
                ScrollView(.vertical) {
                    VirtualPTZControlBody(input: v, nextCamera: { nextCamera() }, selectCamera: { selectCamera($0) }).id(v.id).frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else if let input = current {
                // scrolls when the window is shorter than the controls (a 1280×800 screen fits the window)
                ScrollView(.vertical) {
                    PTZControlBody(ptz: PTZManager.shared.controller(for: input), inputName: input.name,
                                   nextCamera: { nextCamera() }, selectCamera: { selectCamera($0) })
                        .id(input.id)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                Text(L("Camera·NDI·SRT·캡처카드 입력을 추가한 뒤, 입력 ⚙ › PTZ에서 카메라를 연결하세요."))
                    .foregroundColor(.secondary)
                Spacer()
            }
        }
        .padding(16)
        // content sits at the top (no empty band above the title when the window is taller than the content)
        .frame(minWidth: 680, maxWidth: .infinity, minHeight: (ptzCameras.isEmpty ? 420 : 560) + (AppLook.hardware ? 200 : 0), maxHeight: .infinity,
               alignment: .topLeading)
        .background { if hardwareLook { BrushedMetal(base: Theme.window) } }   // off: no background, as before
        .onAppear { PTZManager.shared.attach(engine: engine) }
        .onChange(of: engine.previewID) { _, id in
            guard followPreview, let id, let i = engine.input(withID: id), i.isLiveSource || VirtualPTZEngine.isVPTZ(i) else { return }
            selectedID = id.uuidString
        }
    }

    /// Live picture of a PTZ camera input: number = its 1–9 key, red/green border = Program/Preview.
    private func cameraTile(_ i: InputSource, number: Int) -> some View {
        let selected = current?.id == i.id
        let code = engine.tally(of: i)
        let tally: Color? = code == 1 ? .red : (code == 2 ? .green : nil)
        return ZStack(alignment: .topLeading) {
            MonitorView(fps: 15) { i.monitorFrame() }
                .aspectRatio(16 / 9, contentMode: .fit)
                .background(Color.black)
                .overlay(PTZTrackOverlay(ptz: PTZManager.shared.controller(for: i), clickable: selected))
            HStack(spacing: 4) {
                Text("\(number)").font(.system(size: 11, weight: .bold)).padding(.horizontal, 5)
                    .background(RoundedRectangle(cornerRadius: 3).fill(selected ? Color.accentColor : Color.black.opacity(0.7)))
                Text(i.name).font(.system(size: 11)).lineLimit(1)
                    .padding(.horizontal, 4).background(Color.black.opacity(0.55))
            }
            .foregroundColor(.white)
            .padding(5)
        }
        .overlay(RoundedRectangle(cornerRadius: 4)
            .stroke(selected ? Color.accentColor : (tally ?? Color.secondary.opacity(0.35)), lineWidth: selected || tally != nil ? 2 : 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .onTapGesture { selectedID = i.id.uuidString }
        .help(Lf("%@번 키로 선택", "\(number)"))
    }

    /// 1–9 keys: the numbered PTZ camera.
    private func selectCamera(_ n: Int) {
        let list = ptzCameras
        guard list.indices.contains(n - 1) else { return }
        selectedID = list[n - 1].id.uuidString
    }

    private func nextCamera() {
        let list = ptzCameras.isEmpty ? cameras : ptzCameras
        guard !list.isEmpty else { return }
        let k = list.firstIndex { $0.id.uuidString == (current?.id.uuidString ?? "") } ?? -1
        selectedID = list[(k + 1) % list.count].id.uuidString
    }
}

private struct PTZControlBody: View {
    @ObservedObject var ptz: PTZController
    let inputName: String
    let nextCamera: () -> Void
    let selectCamera: (Int) -> Void
    @ViewState private var newName = ""
    @StateObject private var keys = PTZKeyboard()
    @AppStorage(PTZSurfaceLook.key) private var hardwareLook = false

    var body: some View {
        Group {
            if hardwareLook { hardware } else { plain }
        }
        .background(PTZKeyCatcher(keys: keys))
        .contentShape(Rectangle())
        .onTapGesture { NSApp.keyWindow?.makeFirstResponder(nil) }
        .onAppear { keys.bind(ptz: ptz, nextCamera: nextCamera, selectCamera: selectCamera) }
        .onDisappear { keys.stopAll() }
    }

    /// Hardware look: a control surface — joystick + Home, zoom fader, speed / smooth / focus knobs, preset keys.
    private var hardware: some View {
        VStack(alignment: .leading, spacing: 14) {
            status
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 8) {
                    PTZJoystick(ptz: ptz).frame(width: 210, height: 210)
                    PTZHWLabel(L("팬 / 틸트"))
                }
                .frame(maxWidth: .infinity)
                divider
                VStack(spacing: 8) {
                    PTZHWLabel(L("줌"))
                    PTZZoomFader(ptz: ptz).frame(width: 60, height: 200)
                }
                .padding(.horizontal, 22)
                divider
                VStack(spacing: 10) {
                    HStack(alignment: .top, spacing: 18) {
                        knob(L("속도"), "\(Int(ptz.config.panTiltSpeed * 100))%") {
                            PTZValueKnob(value: $ptz.config.panTiltSpeed, range: 0.05...1)
                        }
                        knob(L("부드럽게"), ptz.config.smoothTime > 0 ? String(format: "%.1f s", ptz.config.smoothTime) : L("끔")) {
                            PTZValueKnob(value: Binding(get: { ptz.config.smoothTime },
                                                        set: { ptz.config.smoothTime = ($0 * 10).rounded() / 10 }), range: 0...2)
                        }
                    }
                    HStack(alignment: .center, spacing: 18) {
                        knob(L("포커스"), L("돌린 채 유지")) { PTZFocusKnob(ptz: ptz) }
                        Button(L("자동")) { ptz.focusAuto() }.buttonStyle(HWKeyStyle()).frame(width: 64)
                    }
                }
                .padding(.leading, 22)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.18)))
            HStack(spacing: 8) {
                Button(L("홈")) { ptz.home() }.buttonStyle(HWKeyStyle())
                PTZTrackButton(ptz: ptz)
                Spacer()
            }
            HStack(spacing: 8) {
                PTZHWLabel(L("프리셋")).frame(width: 80, alignment: .leading)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ptz.config.presets) { p in
                            Button { ptz.recallPreset(p.number) } label: {
                                VStack(spacing: 1) {
                                    Text("\(p.number)").font(.system(size: 18, weight: .bold))
                                    if !p.name.isEmpty { Text(p.displayName).font(.system(size: 9)).lineLimit(1) }
                                }
                                .frame(width: 58, height: 40)
                            }
                            .buttonStyle(HWKeyStyle(fill: ptz.activePreset == p.number ? Theme.quickPlay : ReplayKey.neutral))
                            .help(PTZKeyboard.presetKeyLabel(p.number).map { Lf("%@ 키", $0) } ?? "")
                            .contextMenu {
                                Button(L("현재 위치로 다시 저장")) { ptz.storePreset(p.number, name: p.name) }
                                Button(L("삭제"), role: .destructive) { ptz.deletePreset(p.number) }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
                .frame(height: 52)   // a horizontal ScrollView doesn't take its content's height
                Divider().frame(height: 36)
                TextField("", text: $newName, prompt: Text(L("이름 (선택)"))).labelsHidden().frame(width: 110)
                Button {
                    _ = ptz.saveNewPreset(name: newName.isEmpty ? nil : newName)
                    newName = ""
                } label: {
                    Text(L("저장").uppercased()).font(.system(size: 13, weight: .bold)).foregroundColor(.orange)
                        .frame(width: 74, height: 40)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.orange, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .help(L("현재 위치를 새 프리셋으로 저장 · 프리셋 우클릭 = 다시 저장·삭제"))
            }
            Text(L("이 창이 앞에 있을 때만 키가 동작합니다 · 키를 떼면 멈춤 · 창을 벗어나면 모든 움직임 정지"))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    private var divider: some View { Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1, height: 230) }

    private func knob<C: View>(_ title: String, _ value: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 6) {
            PTZHWLabel(title)
            content()
            Text(value).font(.caption2.monospacedDigit()).foregroundColor(.secondary)
        }
        .frame(width: 84)
    }

    private var status: some View {
        HStack(spacing: 6) {
            Circle().fill(ptz.isConnected ? Color.green : (ptz.cameraError != nil ? Color.orange : Color.secondary))
                .frame(width: 8, height: 8)
            Text(ptz.statusText).font(.caption)
            if ptz.config.transport != .ndi && ptz.config.host.isEmpty {
                Text(L("· 입력 ⚙ › PTZ에서 카메라 IP를 넣으세요")).font(.caption).foregroundColor(.orange)
            }
            Spacer()
            Button(L("연결하기")) { ptz.reconnect() }
        }
    }

    private var plain: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Circle().fill(ptz.isConnected ? Color.green : (ptz.cameraError != nil ? Color.orange : Color.secondary))
                    .frame(width: 8, height: 8)
                Text(ptz.statusText).font(.caption)
                if ptz.config.transport != .ndi && ptz.config.host.isEmpty {
                    Text(L("· 입력 ⚙ › PTZ에서 카메라 IP를 넣으세요")).font(.caption).foregroundColor(.orange)
                }
                Spacer()
                Button(L("연결하기")) { ptz.reconnect() }
            }
            HStack(alignment: .top, spacing: 26) {
                VStack(spacing: 6) {
                    PTZJoystick(ptz: ptz).frame(width: 170, height: 170)
                    Text(L("팬 / 틸트 · W A S D · Shift = 빠르게")).font(.caption).foregroundColor(.secondary)
                }
                VStack(alignment: .leading, spacing: 14) {
                    row(L("줌"), hint: L("Q 인 · E 아웃")) { PTZZoomRocker(ptz: ptz).frame(width: 260, height: 28) }
                    row(L("포커스"), hint: L("Z 가까이 · X 멀리 · F 자동")) {
                        HStack {
                            HoldButton(title: L("◀ 가까이"), press: { ptz.focusNear() }, release: { ptz.focusStop() })
                            Button(L("자동")) { ptz.focusAuto() }
                            HoldButton(title: L("멀리 ▶"), press: { ptz.focusFar() }, release: { ptz.focusStop() })
                        }
                    }
                    row(L("속도"), hint: "\(Int(ptz.config.panTiltSpeed * 100))%") {
                        Slider(value: $ptz.config.panTiltSpeed, in: 0.05...1).labelsHidden().frame(width: 260)
                    }
                    row(L("부드럽게 시작·정지"), hint: ptz.config.smoothTime > 0 ? String(format: "%.1f s", ptz.config.smoothTime) : L("끔")) {
                        Slider(value: $ptz.config.smoothTime, in: 0...2, step: 0.1).labelsHidden().frame(width: 260)
                    }
                    HStack {
                        Button(L("홈")) { ptz.home() }
                        PTZTrackButton(ptz: ptz)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("프리셋")).fontWeight(.semibold)
                    Spacer()
                    Text(L("U I O · J K L · M , . = 프리셋 1~9")).font(.caption).foregroundColor(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(ptz.config.presets) { p in
                            Button((PTZKeyboard.presetKeyLabel(p.number).map { "[\($0)] " } ?? "") + "\(p.number) \(p.displayName)") { ptz.recallPreset(p.number) }
                                .buttonStyle(.borderedProminent)
                                .tint(ptz.activePreset == p.number ? .accentColor : .gray)
                                .contextMenu {
                                    Button(L("현재 위치로 다시 저장")) { ptz.storePreset(p.number, name: p.name) }
                                    Button(L("삭제"), role: .destructive) { ptz.deletePreset(p.number) }
                                }
                        }
                    }
                }
                HStack {
                    TextField("", text: $newName, prompt: Text(L("새 프리셋 이름"))).labelsHidden().frame(width: 200)
                    Button(L("+ 현재 위치 저장")) {
                        _ = ptz.saveNewPreset(name: newName.isEmpty ? nil : newName)
                        newName = ""
                    }
                }
            }
            Text(L("이 창이 앞에 있을 때만 키가 동작합니다 · 키를 떼면 멈춤 · 창을 벗어나면 모든 움직임 정지"))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    private func row<C: View>(_ title: String, hint: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(hint).font(.caption).foregroundColor(.secondary)
            }
            .frame(width: 260)
            content()
        }
    }
}

/// Button that acts while held (focus near/far).
struct HoldButton: View {
    let title: String
    let press: () -> Void
    let release: () -> Void
    @ViewState private var down = false

    var body: some View {
        Text(title)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 5).fill(down ? Color.accentColor.opacity(0.6) : Color.secondary.opacity(0.2)))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !down { down = true; press() } }
                .onEnded { _ in letGo() })
            // the release can be missed (window gone or left while held): the lens must not run on
            .onDisappear { letGo() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in letGo() }
    }

    private func letGo() {
        guard down else { return }
        down = false
        release()
    }
}

/// Keyboard state → PTZ commands. Keys are matched by physical key code, so they also work with a
/// Korean (or any) input source active.
final class PTZKeyboard: ObservableObject {
    private weak var ptz: (any PTZDrive)?
    private var nextCamera: (() -> Void)?
    private var selectCamera: ((Int) -> Void)?
    private var held = Set<UInt16>()
    private var shift = false
    private var keepAlive: Timer?
    /// Axes the keyboard is currently driving — stops are sent only for these (no stop spam on idle axes).
    private var panTiltActive = false
    private var zoomActive = false

    static let w: UInt16 = 13, a: UInt16 = 0, s: UInt16 = 1, d: UInt16 = 2
    static let q: UInt16 = 12, e: UInt16 = 14, z: UInt16 = 6, x: UInt16 = 7, f: UInt16 = 3, tab: UInt16 = 48
    /// 1–9 (number row): select camera 1–9.
    static let digits: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
    /// Right-hand 3×3 block → presets 1–9: U I O / J K L / M , .
    static let presetKeys: [UInt16: Int] = [32: 1, 34: 2, 31: 3, 38: 4, 40: 5, 37: 6, 46: 7, 43: 8, 47: 9]
    static let handled: Set<UInt16> = Set([w, a, s, d, q, e, z, x, f, tab]).union(digits.keys).union(presetKeys.keys)

    static func presetKeyLabel(_ n: Int) -> String? {
        ["U", "I", "O", "J", "K", "L", "M", ",", "."].indices.contains(n - 1) ? ["U", "I", "O", "J", "K", "L", "M", ",", "."][n - 1] : nil
    }

    func bind(ptz: any PTZDrive, nextCamera: @escaping () -> Void, selectCamera: @escaping (Int) -> Void) {
        stopAll()
        self.ptz = ptz
        self.nextCamera = nextCamera
        self.selectCamera = selectCamera
    }

    /// Returns true when the key was used (the event is then swallowed).
    func keyDown(_ code: UInt16, isRepeat: Bool, shift: Bool) -> Bool {
        guard Self.handled.contains(code) else { return false }
        self.shift = shift
        if isRepeat { return true }   // held keys are tracked, OS auto-repeat is ignored
        if let n = Self.presetKeys[code] { ptz?.recallPreset(n); return true }
        if let n = Self.digits[code] { stopAll(); selectCamera?(n); return true }
        switch code {
        case Self.f: (ptz as? PTZController)?.focusAuto()
        case Self.tab: stopAll(); nextCamera?()
        case Self.z: held.insert(code); (ptz as? PTZController)?.focusNear()
        case Self.x: held.insert(code); (ptz as? PTZController)?.focusFar()
        default: held.insert(code); apply()
        }
        return true
    }

    func holds(_ code: UInt16) -> Bool { held.contains(code) }

    func keyUp(_ code: UInt16) -> Bool {
        guard Self.handled.contains(code) else { return false }
        guard held.remove(code) != nil else { return true }
        if code == Self.z || code == Self.x { (ptz as? PTZController)?.focusStop() } else { apply() }
        return true
    }

    func shiftChanged(_ on: Bool) {
        guard shift != on else { return }
        shift = on
        apply()
    }

    /// Recompute pan/tilt and zoom from the held keys; keep the camera's dead-man fed while moving.
    private func apply() {
        guard let ptz else { return }
        let k = shift ? 1.0 : 0.6
        let pan = Double((held.contains(Self.d) ? 1 : 0) - (held.contains(Self.a) ? 1 : 0)) * k
        let tilt = Double((held.contains(Self.w) ? 1 : 0) - (held.contains(Self.s) ? 1 : 0)) * k
        let zoom = Double((held.contains(Self.q) ? 1 : 0) - (held.contains(Self.e) ? 1 : 0)) * k
        if pan == 0 && tilt == 0 {
            if panTiltActive { ptz.stopMove(); panTiltActive = false }
        } else { ptz.move(panSpeed: pan, tiltSpeed: tilt); panTiltActive = true }
        if zoom == 0 {
            if zoomActive { ptz.zoomStop(); zoomActive = false }
        } else { ptz.zoom(zoom); zoomActive = true }
        let moving = pan != 0 || tilt != 0 || zoom != 0
        if moving && keepAlive == nil {
            keepAlive = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.apply() }
        } else if !moving {
            keepAlive?.invalidate()
            keepAlive = nil
        }
    }

    func stopAll() {
        let hadFocus = held.contains(Self.z) || held.contains(Self.x)
        held.removeAll()
        keepAlive?.invalidate()
        keepAlive = nil
        if panTiltActive { ptz?.stopMove() }
        if zoomActive { ptz?.zoomStop() }
        panTiltActive = false
        zoomActive = false
        if hadFocus { (ptz as? PTZController)?.focusStop() }
    }
}

/// Installs a local key monitor while its window is key; stops everything when the window loses focus.
struct PTZKeyCatcher: NSViewRepresentable {
    let keys: PTZKeyboard

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.keys = keys
        v.tool = context.environment.viewerTool
        return v
    }

    func updateNSView(_ v: CatcherView, context: Context) { v.keys = keys; v.tool = context.environment.viewerTool }

    final class CatcherView: NSView {
        var keys: PTZKeyboard?
        var tool: ToolKind?
        private var monitor: Any?
        private var resign: NSObjectProtocol?

        // The catcher holds keyboard focus so the preset-name field never grabs it when the window opens
        // (typing hotkeys into a text field — with a Korean input source they even turn into Hangul).
        override var acceptsFirstResponder: Bool { true }
        override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            teardown()
            guard let w = window else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let w = self.window else { return }
                if !(w.firstResponder is NSText) || w.firstResponder === w { w.makeFirstResponder(self) }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] ev in
                guard let self, let keys = self.keys, ev.window === self.window, w.isKeyWindow else { return ev }
                // before the two checks below: a key let go in a text field or with Command down must still stop
                let typing = w.firstResponder is NSText
                let gate = PTZKeyGate.of(keyUp: ev.type == .keyUp, held: ev.type == .keyUp && keys.holds(ev.keyCode),
                                         flagsChanged: ev.type == .flagsChanged,
                                         modified: !ev.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                                         typing: typing)
                if gate == .release { _ = keys.keyUp(ev.keyCode); return typing ? ev : nil }
                if gate == .stop { keys.stopAll(); return ev }
                // typing in a text field (preset name) keeps its keys; Esc / Return leave the field
                if typing {
                    if ev.type == .keyDown && (ev.keyCode == 53 || ev.keyCode == 36) { w.makeFirstResponder(self); return ev.keyCode == 53 ? nil : ev }
                    return ev
                }
                if gate == .pass { return ev }
                // ToolViewer: another tool was clicked last (a key still held is released as usual)
                if ev.type == .keyDown && !ToolKeys.shared.allows(self.tool) { return ev }
                if ev.type == .keyDown && ShortcutManager.shared.claim(ev) != nil { return ev }   // the operator's shortcut
                switch ev.type {
                case .keyDown: return keys.keyDown(ev.keyCode, isRepeat: ev.isARepeat, shift: ev.modifierFlags.contains(.shift)) ? nil : ev
                case .keyUp: return keys.keyUp(ev.keyCode) ? nil : ev
                case .flagsChanged: keys.shiftChanged(ev.modifierFlags.contains(.shift)); return ev
                default: return ev
                }
            }
            resign = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: w,
                                                            queue: .main) { [weak self] _ in self?.keys?.stopAll() }
        }

        private func teardown() {
            if let m = monitor { NSEvent.removeMonitor(m) }
            monitor = nil
            if let r = resign { NotificationCenter.default.removeObserver(r) }
            resign = nil
        }

        override func removeFromSuperview() {
            keys?.stopAll()
            teardown()
            super.removeFromSuperview()
        }

        deinit { teardown() }
    }
}

/// Track: the camera follows the person nearest the middle; pressed again (or joystick / preset / Home) stops it.
struct PTZTrackButton: View {
    @ObservedObject var ptz: PTZController
    var body: some View {
        let on = ptz.tracking != nil
        let unavailable = on ? nil : ptz.trackUnavailable
        Button { if on { ptz.stopTracking() } else { ptz.startTracking() } } label: {
            Label(L("추적"), systemImage: on ? "person.fill.viewfinder" : "person.crop.rectangle")
        }
        .tint(on ? .accentColor : nil)
        .buttonStyle(.bordered)
        .disabled(unavailable != nil)
        .help(on ? L("추적 중: 다시 누르거나 조이스틱·프리셋·홈으로 멈춥니다")
                 : unavailable ?? L("가운데에 가장 가까운 사람을 따라갑니다 (화면 안에서는 자유롭게 움직여도 됩니다)"))
        Picker("", selection: $ptz.config.trackShot) {
            ForEach(PTZShot.allCases, id: \.rawValue) { Text(Self.name($0)).tag($0.rawValue) }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
        .help(L("추적할 때 이 크기로 사람을 잡습니다"))
        Toggle(L("줌 따라가기"), isOn: $ptz.config.trackZoom)
            .toggleStyle(.checkbox)
            .help(L("켜면 사람이 가까이 오거나 멀어질 때 줌으로 크기를 맞춥니다. 끄면 추적은 줌을 건드리지 않습니다."))
        Toggle(L("팬 고정"), isOn: $ptz.config.trackPanLock)
            .toggleStyle(.checkbox)
            .help(L("추적이 좌우로 움직이지 않고 위아래로만 따라갑니다"))
        Toggle(L("틸트 고정"), isOn: $ptz.config.trackTiltLock)
            .toggleStyle(.checkbox)
            .help(L("추적이 위아래로 움직이지 않고 좌우로만 따라갑니다"))
        Button { sizes = true } label: { Image(systemName: "slider.horizontal.3") }
            .buttonStyle(.borderless)
            .help(L("세 가지 크기 조정"))
            .popover(isPresented: $sizes, arrowEdge: .bottom) { PTZShotSizes(ptz: ptz).padding(14) }
    }

    @ViewState private var sizes = false

    static func name(_ s: PTZShot) -> String {
        switch s {
        case .close: return L("클로즈업")
        case .waist: return L("허리까지")
        case .full: return L("전신")
        }
    }
}

/// How tight each of the three shots is: wider … tighter (× the standard size, 0.6…1.6).
struct PTZShotSizes: View {
    @ObservedObject var ptz: PTZController
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("크기 조정")).font(.headline)
            ForEach(PTZShot.allCases, id: \.rawValue) { shot in
                HStack {
                    Text(PTZTrackButton.name(shot)).frame(width: 80, alignment: .leading)
                    Text(L("넓게")).font(.caption).foregroundColor(.secondary)
                    Slider(value: Binding(get: { ptz.config.trackTightness[shot.rawValue] ?? 1 },
                                          set: { ptz.config.trackTightness[shot.rawValue] = abs($0 - 1) < 0.03 ? nil : $0 }),
                           in: 0.6...1.6).frame(width: 180)
                    Text(L("좁게")).font(.caption).foregroundColor(.secondary)
                }
            }
            Button(L("기본값")) { ptz.config.trackTightness = [:] }
                .disabled(ptz.config.trackTightness.isEmpty)
        }
    }
}

/// On the camera's picture (never on air): the outline of the person followed, and a badge while lost. While
/// tracking, a click on someone in the selected camera's picture follows them instead (other tiles: the click
/// selects the camera, as always).
struct PTZTrackOverlay: View {
    @ObservedObject var ptz: PTZController
    var clickable: Bool
    var body: some View {
        GeometryReader { g in
            if ptz.tracking != nil && clickable {
                Color.clear.contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { v in
                        ptz.trackPerson(at: CGPoint(x: v.location.x / g.size.width, y: v.location.y / g.size.height))
                    })
                    .help(L("추적 중: 따라갈 사람을 클릭하세요"))
            }
            if let t = ptz.tracking {
                if !t.lost { PTZTrackOutlineBox(outline: ptz.trackOutline, size: g.size) }
                Text(t.lost ? L("사람을 놓침, 기다리는 중...") : !t.found ? L("사람 찾는 중...") : L("추적 중"))
                    .font(.system(size: 11, weight: .semibold)).foregroundColor(.black)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 3).fill(t.lost ? Color.orange : Color.yellow))
                    .position(x: g.size.width / 2, y: g.size.height - 14)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The yellow outline, the only view redrawn per analysed frame (~10× a second).
private struct PTZTrackOutlineBox: View {
    @ObservedObject var outline: PTZTrackOutline
    let size: CGSize
    var body: some View {
        if let b = outline.box {
            Rectangle().stroke(Color.yellow, lineWidth: 2)
                .frame(width: b.width * size.width, height: b.height * size.height)
                .position(x: b.midX * size.width, y: b.midY * size.height)
                .allowsHitTesting(false)
        }
    }
}
