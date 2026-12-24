import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Tools › Macro Panel: a field of square keys like a Stream Deck. "Edit" turns pressing off and opens the editor on
/// the right; the module column in the main window shows the same pages, for pressing only.
struct MacroPanelWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var panel = MacroPanel.shared

    var body: some View {
        let page = panel.page(in: MacroPanel.windowPanel)
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    MacroPageTabs(name: MacroPanel.windowPanel)
                    if panel.editing {
                        Button { addPage(like: page) } label: { Image(systemName: "plus").frame(height: 16) }
                            .buttonStyle(HardwareKey(height: 24)).help(L("페이지 추가")).accessibilityLabel(L("페이지 추가"))
                            .disabled(panel.doc.pages.count >= MacroPanelLimits.pages)
                    }
                    Spacer(minLength: 8)
                    if !panel.running.isEmpty {
                        Button(L("모두 정지")) { panel.stopAll() }.buttonStyle(HardwareKey(lit: BC.amber, height: 24))
                            .help(L("기다리는 매크로 단계를 모두 멈춥니다"))
                    }
                    if panel.editing {
                        Button { panel.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(height: 16) }
                            .buttonStyle(HardwareKey(height: 24)).disabled(!panel.canUndo).help(L("실행 취소")).accessibilityLabel(L("실행 취소"))
                    }
                    Button(panel.editing ? L("완료") : L("편집")) {
                        panel.editing.toggle()
                        if !panel.editing { panel.selected = nil }
                    }
                    .buttonStyle(HardwareKey(lit: panel.editing ? BC.amber : nil, height: 24))
                    .help(L("편집 중에는 버튼을 눌러도 실행되지 않습니다"))
                    MacroPanelMenu(page: page)
                }
                .padding(10)
                if page.isEmpty && !panel.editing {
                    MacroEmptyHint { panel.editing = true }
                } else {
                    MacroGrid(name: MacroPanel.windowPanel, page: page, editing: panel.editing)
                        .padding(.horizontal, 14).padding(.bottom, 14)
                }
            }
            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
            if panel.editing {
                Divider()
                ScrollView {
                    Group {
                        if let pos = panel.selected, page.contains(pos) {
                            MacroKeyEditor(page: page, pos: pos).id("\(page.id)\(pos.string)")
                        } else {
                            MacroPageEditor(page: page).id(page.id)
                        }
                    }
                    .padding(12)
                }
                .frame(width: 372)
                .background(Theme.panelDark)
            }
        }
        .frame(minWidth: panel.editing ? 720 : 320, minHeight: 260)
        .background(BrushedMetal(base: AppLook.hardware ? Theme.window : Color(white: 0.08)))
        .toolWindow("macros")
    }

    private func addPage(like p: MacroPage) {
        let new = MacroPage(name: panel.doc.newPageName, columns: p.columns, rows: p.rows)
        panel.edit("addpage") { $0.pages.append(new) }
        panel.show(new.id, in: MacroPanel.windowPanel)
    }
}

/// The module column: pages and keys, no editing (nothing moves by accident live).
struct MacroPanelModule: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var panel = MacroPanel.shared
    let module: ModuleConfig

    private var name: String { module.id.uuidString }

    var body: some View {
        let page = panel.page(in: name)
        VStack(spacing: 6) {
            if panel.doc.pages.count > 1 { MacroPageTabs(name: name) }
            if page.isEmpty {
                MacroEmptyHint { edit(page, nil) }
            } else {
                MacroGrid(name: name, page: page, editing: false) { edit(page, $0) }
            }
        }
        .padding(8)
        .onAppear { if let id = module.options["page"].flatMap(UUID.init(uuidString:)) { panel.show(id, in: name) } }
        .onChange(of: page.id) { _, id in engine.bottomLayout.update(module.id) { $0.options["page"] = id.uuidString } }
    }

    private func edit(_ page: MacroPage, _ pos: MacroPos?) {
        panel.show(page.id, in: MacroPanel.windowPanel)
        panel.editing = true
        panel.selected = pos
        openWindow(id: "macros")
    }
}

private struct MacroEmptyHint: View {
    let edit: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.grid.3x3").font(.system(size: 28)).foregroundColor(.secondary)
            Text(L("아직 버튼이 없습니다. ‘편집’에서 직접 만들거나 준비된 버튼을 추가하세요."))
                .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
            Button(L("편집"), action: edit).buttonStyle(HardwareKey())
        }
        .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MacroPageTabs: View {
    @ObservedObject private var panel = MacroPanel.shared
    let name: String
    var body: some View {
        let now = panel.page(in: name).id
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(panel.doc.pages.enumerated()), id: \.element.id) { i, p in
                    Button(p.name.isEmpty ? "\(i + 1)" : p.name) { panel.show(p.id, in: name) }
                        .buttonStyle(HardwareKey(lit: p.id == now ? BC.amber : nil, height: 24)).lineLimit(1)
                }
            }
        }
    }
}

private struct MacroPanelMenu: View {
    @ObservedObject private var panel = MacroPanel.shared
    let page: MacroPage
    @ViewState private var error: String? = nil
    @AppStorage(MacroPanel.remoteKey) private var remotePress = false      // off: a key's steps have this Mac's rights

    var body: some View {
        Menu {
            Button(L("페이지 불러오기…")) { load() }
            Button(L("내보내기…")) { save() }.disabled(panel.doc.isBlank)
            Divider()
            Button(L("이 버튼판을 새 프로젝트의 기본으로")) { panel.saveAsDefault() }
            Divider()
            Toggle(L("다른 기기에서 누르기 허용"), isOn: $remotePress)
        } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(L("매크로 패널 메뉴"))
            .alert(L("매크로 패널"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(L("확인")) {}
            } message: { Text(error ?? "") }
    }

    private func save() {
        let p = NSSavePanel()
        p.nameFieldStringValue = "Macro Panel.json"
        p.allowedContentTypes = [.json]
        p.begin { r in
            guard r == .OK, let u = p.url else { return }
            do { try panel.export(to: u) } catch { self.error = error.localizedDescription }
        }
    }
    private func load() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        p.begin { r in
            guard r == .OK, let u = p.url else { return }
            let before = panel.doc.hasNoKeys ? 0 : panel.doc.pages.count
            panel.importPages(from: u) { e in
                if e != nil { error = L("이 파일은 매크로 패널 파일이 아닙니다") }
                else if before > 0, panel.doc.pages.count == MacroPanelLimits.pages { error = Lf("페이지는 %@개까지입니다. 나머지는 넣지 않았습니다.", "\(MacroPanelLimits.pages)") }
            }
        }
    }
}

// MARK: - the keys

enum MacroColor {
    static func color(_ hex: String) -> Color? { HexColor.parse(hex).map { Color(red: $0.0, green: $0.1, blue: $0.2) } }
    static func color(_ c: MacroRGB) -> Color { Color(red: c.r, green: c.g, blue: c.b) }
    static func hex(_ c: Color) -> String {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return "" }
        return String(format: "#%02X%02X%02X", Int((n.redComponent * 255).rounded()), Int((n.greenComponent * 255).rounded()), Int((n.blueComponent * 255).rounded()))
    }
}

/// The square keys, as large as fit, with one mouse area over all of them.
struct MacroGrid: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var panel = MacroPanel.shared
    let name: String
    let page: MacroPage
    let editing: Bool
    var edit: ((MacroPos) -> Void)? = nil
    @ViewState private var down: MacroPos? = nil
    @ViewState private var drop: MacroPos? = nil

    var body: some View {
        GeometryReader { g in
            let m = MacroGridSize(g.size, page.columns, page.rows)
            let faces = panel.faces[page.id] ?? [:]
            ZStack(alignment: .topLeading) {
                ForEach(page.positions, id: \.self) { p in
                    let place = MacroPanel.Place(page: page.id, pos: p), r = m.rect(p)
                    MacroKeyView(face: page[p] == nil ? nil : faces[p] ?? MacroFace(page[p]!, [:]), theme: panel.doc.theme, side: m.side,
                                 pressed: down == p && !editing, running: panel.running.contains(place), failed: panel.failed[place],
                                 outline: !editing ? nil : drop == p ? BC.ok : panel.selected == p ? BC.amber : nil, editing: editing)
                        .frame(width: m.side, height: m.side)
                        .offset(x: r.minX, y: r.minY)
                        .accessibilityAction { press(place) }
                        .accessibilityAction(named: Text(L("길게 누르기"))) { press(place, .hold) }
                }
                MacroMouse(size: m, editing: editing, down: { p in
                    if editing { panel.selected = p } else { down = p; panel.down(.init(page: page.id, pos: p), source: name, panel: name) }
                }, up: {
                    down = nil
                    panel.up(source: name)
                }, drag: { drop = $0 }, dropped: { a, b in
                    drop = nil
                    guard let b else { return }
                    panel.editPage(page.id, "move") { $0.swap(a, b) }
                    panel.selected = b
                }, menu: menu)
                    .frame(width: g.size.width, height: g.size.height)
                    .accessibilityHidden(true)
            }
        }
        .onAppear { panel.appeared(name, engine: engine) }
        .onDisappear { panel.disappeared(name); panel.up(source: name) }      // a PTZ key held down must still stop
    }

    private func press(_ place: MacroPanel.Place, _ phase: MacroPanel.Phase = .press) {
        if editing { panel.selected = place.pos; return }
        panel.run(place, phase, panel: name)
        panel.run(place, .release, panel: name)
    }

    private func menu(_ p: MacroPos) -> [(String, () -> Void)] {
        guard editing else { return edit.map { e in [(L("이 버튼 편집…"), { e(p) })] } ?? [(L("이 버튼 편집…"), { panel.editing = true; panel.selected = p })] }
        panel.selected = p
        var out: [(String, () -> Void)] = []
        if let k = page[p] {
            out.append((L("복사"), { panel.copied = k }))
            out.append((L("버튼 비우기"), { panel.editPage(page.id, "clear") { $0[p] = nil } }))
        }
        if let k = panel.copied { out.append((L("붙여넣기"), { panel.editPage(page.id, "paste") { $0[p] = k } })) }
        return out
    }
}

struct MacroGridSize: Equatable {
    let side: CGFloat, gap: CGFloat, x: CGFloat, y: CGFloat, columns: Int, rows: Int
    init(_ s: CGSize, _ columns: Int, _ rows: Int) {
        let c = CGFloat(columns), r = CGFloat(rows), k: CGFloat = 0.1        // gap = 10 % of a key
        side = max(8, min(s.width / (c + (c - 1) * k), s.height / (r + (r - 1) * k), 220).rounded(.down))
        gap = side * k
        x = max(0, (s.width - side * c - gap * (c - 1)) / 2)
        y = max(0, (s.height - side * r - gap * (r - 1)) / 2)
        self.columns = columns; self.rows = rows
    }
    func rect(_ p: MacroPos) -> CGRect {
        CGRect(x: x + CGFloat(p.column) * (side + gap), y: y + CGFloat(p.row) * (side + gap), width: side, height: side)
    }
    func key(at q: CGPoint) -> MacroPos? {
        guard q.x >= x, q.y >= y else { return nil }
        let p = MacroPos(Int((q.x - x) / (side + gap)), Int((q.y - y) / (side + gap)))
        return p.column < columns && p.row < rows && rect(p).contains(q) ? p : nil
    }
}

/// The mouse over the keys, as an AppKit view: press and release reach the key exactly, also in a window that is not in front.
private struct MacroMouse: NSViewRepresentable {
    let size: MacroGridSize
    let editing: Bool
    let down: (MacroPos) -> Void, up: () -> Void
    let drag: (MacroPos?) -> Void, dropped: (MacroPos, MacroPos?) -> Void
    let menu: (MacroPos) -> [(String, () -> Void)]

    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ v: Pad, context: Context) { v.m = self }

    final class Pad: NSView {
        var m: MacroMouse?
        private var start: (pos: MacroPos, at: NSPoint)?
        private var dragging = false
        private var actions: [() -> Void] = []

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        private func key(_ e: NSEvent) -> MacroPos? { m?.size.key(at: convert(e.locationInWindow, from: nil)) }

        override func mouseDown(with e: NSEvent) {
            if e.modifierFlags.contains(.control) { if let n = menu(for: e) { NSMenu.popUpContextMenu(n, with: e, for: self) }; return }
            guard let p = key(e) else { return }
            start = (p, e.locationInWindow); dragging = false
            m?.down(p)
        }
        override func mouseDragged(with e: NSEvent) {
            guard let s = start, m?.editing == true else { return }
            if hypot(e.locationInWindow.x - s.at.x, e.locationInWindow.y - s.at.y) > 6 { dragging = true }
            if dragging { let p = key(e); m?.drag(p == s.pos ? nil : p) }
        }
        override func mouseUp(with e: NSEvent) {
            guard let s = start else { return }
            start = nil
            if dragging { let p = key(e); m?.dropped(s.pos, p == s.pos ? nil : p) }
            dragging = false
            m?.up()
        }
        override func menu(for e: NSEvent) -> NSMenu? {
            guard let p = key(e), let items = m?.menu(p), !items.isEmpty else { return nil }
            let n = NSMenu()
            actions = items.map(\.1)
            for (i, it) in items.enumerated() {
                let mi = NSMenuItem(title: it.0, action: #selector(pick(_:)), keyEquivalent: "")
                mi.target = self; mi.tag = i
                n.addItem(mi)
            }
            return n
        }
        @objc private func pick(_ s: NSMenuItem) { if actions.indices.contains(s.tag) { actions[s.tag]() } }
    }
}

struct MacroKeyView: View {
    let face: MacroFace?
    let theme: MacroTheme
    let side: CGFloat
    var pressed = false, running = false
    var failed: String? = nil
    var outline: Color? = nil
    var editing = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * theme.radius, style: .continuous)
        let look = face.map { theme.look(color: $0.color, textColor: $0.textColor, lit: $0.lit) }
        ZStack {
            if let f = face, let look {
                shape.fill(MacroColor.color(look.fill))
                if look.glow > 0 {
                    shape.fill(RadialGradient(colors: [.white.opacity(look.glow), .clear], center: .center, startRadius: 0, endRadius: side * 0.62))
                }
                if let d = f.image, !f.lit || f.symbol.isEmpty, let img = MacroImages.image(d) {
                    Image(nsImage: img).resizable().scaledToFill().frame(width: side, height: side).clipShape(shape).opacity(f.lit ? 0.45 : 1)
                }
                MacroRelief(theme: theme, shape: shape)
                if let line = look.line {
                    VStack { Spacer(minLength: 0); Rectangle().fill(MacroColor.color(line)).frame(height: max(2, side * 0.075)) }.clipShape(shape)
                }
                label(f, MacroColor.color(look.ink)).padding(.bottom, look.line == nil ? 0 : side * 0.06)
            } else {
                shape.fill(Color.black.opacity(0.28))
                if editing { Image(systemName: "plus").font(.system(size: side * 0.18)).foregroundColor(Color.white.opacity(0.18)) }
            }
        }
        .frame(width: side, height: side)
        .overlay { shape.strokeBorder(look.map { MacroColor.color($0.edge) } ?? Color.black.opacity(0.5), lineWidth: max(1, side * (look?.frame ?? 0))) }
        .overlay { if let outline { shape.strokeBorder(outline, lineWidth: 3) } }
        .overlay(alignment: .topTrailing) {
            if failed != nil {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: max(10, side * 0.2))).foregroundColor(BC.warn).padding(side * 0.07)
            } else if running {
                Circle().fill(BC.amber).frame(width: side * 0.1, height: side * 0.1).padding(side * 0.09)
            }
        }
        .scaleEffect(pressed ? 0.94 : 1)
        .brightness(pressed ? 0.08 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(face.map { $0.text.isEmpty ? L("버튼") : $0.text } ?? L("빈 버튼"))
        .accessibilityValue(failed ?? "")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private func label(_ f: MacroFace, _ ink: Color) -> some View {
        let auto = (f.symbol.isEmpty ? 24 : 17) * theme.textScale
        VStack(spacing: side * 0.04) {
            if !f.symbol.isEmpty {
                Image(systemName: f.symbol).font(.system(size: side * (f.text.isEmpty ? 0.42 : 0.28), weight: .semibold))
            }
            if !f.text.isEmpty {
                Text(f.text).font(.system(size: side * (f.size > 0 ? Double(f.size) : auto) / 100, weight: theme == .contrast ? .heavy : theme == .line ? .semibold : .bold).monospacedDigit())
                    .multilineTextAlignment(.center).lineLimit(f.symbol.isEmpty ? 4 : 2).minimumScaleFactor(0.45)
            }
        }
        .foregroundColor(ink)
        .padding(side * 0.07)
    }
}

/// The key's surface, under its text. Not hmBevel: its picture is made for small keys and shows a band across a large one.
private struct MacroRelief: View {
    let theme: MacroTheme
    let shape: RoundedRectangle
    var body: some View {
        switch theme {
        case .hongmix: if AppLook.hardware { cap(0.13, 0.16, 0.28) }
        case .switcher: cap(0.10, 0.24, 0.22)
        case .daylight: cap(0.35, 0.07, 0.7)
        case .lcd:              // the glass
            shape.fill(LinearGradient(stops: [.init(color: .white.opacity(0.16), location: 0), .init(color: .white.opacity(0.05), location: 0.42),
                                              .init(color: .clear, location: 0.43)], startPoint: .topLeading, endPoint: .bottomTrailing))
        case .line, .contrast: EmptyView()
        }
    }
    @ViewBuilder private func cap(_ top: Double, _ bottom: Double, _ rim: Double) -> some View {
        shape.fill(LinearGradient(stops: [.init(color: .white.opacity(top), location: 0), .init(color: .white.opacity(0.02), location: 0.45),
                                          .init(color: .black.opacity(bottom), location: 1)], startPoint: .top, endPoint: .bottom))
        shape.inset(by: 1).strokeBorder(LinearGradient(colors: [.white.opacity(rim), .clear], startPoint: .top, endPoint: .center))
    }
}

/// Decoded key pictures (the project holds small PNGs), and making one from a file.
enum MacroImages {
    private static let cache = NSCache<NSData, NSImage>()
    static func image(_ d: Data) -> NSImage? {
        if let i = cache.object(forKey: d as NSData) { return i }
        guard let i = NSImage(data: d) else { return nil }
        cache.setObject(i, forKey: d as NSData)
        return i
    }
    /// At most 192 pixels, as PNG. Off the main thread (the file may be on a slow disk).
    static func small(_ url: URL, done: @escaping @MainActor (Data?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let o = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                     kCGImageSourceThumbnailMaxPixelSize: 192] as CFDictionary
            let png = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, o) }
                .flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
            DispatchQueue.main.async { done(png) }
        }
    }
}
