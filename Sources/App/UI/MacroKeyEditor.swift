import SwiftUI
import AppKit

/// Right side of the Macro Panel while editing, with no key chosen: the page and its grid, and ready-made keys.
struct MacroPageEditor: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var panel = MacroPanel.shared
    let page: MacroPage
    @ViewState private var note = ""

    private static let sizes = [(3, 2), (4, 2), (5, 3), (8, 2), (8, 4), (10, 5)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MacroSection(L("페이지")) {
                TextField(L("이름"), text: bind("pagename", \.name)).textFieldStyle(.roundedBorder)
                HStack(spacing: 6) {
                    Button { move(-1) } label: { Image(systemName: "arrow.left") }.disabled(index == 0).help(L("왼쪽으로")).accessibilityLabel(L("왼쪽으로"))
                    Button { move(1) } label: { Image(systemName: "arrow.right") }.disabled(index >= panel.doc.pages.count - 1).help(L("오른쪽으로")).accessibilityLabel(L("오른쪽으로"))
                    Spacer()
                    Button(L("페이지 삭제"), role: .destructive) { remove() }.disabled(panel.doc.pages.count < 2)
                }
                .buttonStyle(HardwareKey(height: 24))
            }
            MacroSection(L("버튼 수")) {
                Stepper(value: bind("grid", \.columns), in: MacroPanelLimits.columns) { Text(Lf("가로 %@", "\(page.columns)")).monospacedDigit() }
                Stepper(value: bind("grid", \.rows), in: MacroPanelLimits.rows) { Text(Lf("세로 %@", "\(page.rows)")).monospacedDigit() }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 4)], spacing: 4) {
                    ForEach(Array(Self.sizes.enumerated()), id: \.offset) { _, s in
                        Button("\(s.0) × \(s.1)") { panel.editPage(page.id, "gridpreset") { $0.columns = s.0; $0.rows = s.1 } }
                            .buttonStyle(HardwareKey(lit: page.columns == s.0 && page.rows == s.1 ? BC.amber : nil, height: 24))
                    }
                }
                if page.hiddenKeys > 0 {
                    Text(Lf("버튼 %@개가 이 크기 밖에 있습니다. 판을 키우면 다시 나타납니다.", "\(page.hiddenKeys)"))
                        .font(.caption).foregroundColor(BC.amber).fixedSize(horizontal: false, vertical: true)
                }
            }
            MacroSection(L("디자인")) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6) {
                    ForEach(MacroTheme.allCases) { MacroThemeTile(theme: $0) }
                }
                Text(L("모든 페이지에 적용됩니다. 버튼의 색과 텍스트는 그대로입니다.")).font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            MacroSection(L("준비된 버튼 추가")) {
                Text(L("빈 자리에 놓입니다. 나중에 자유롭게 바꿀 수 있습니다.")).font(.caption).foregroundColor(.secondary)
                ForEach(MacroStarter.allCases) { s in
                    Button { add(s) } label: { Text(s.title).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(HardwareKey())
                }
                if !note.isEmpty { Text(note).font(.caption).foregroundColor(BC.amber).fixedSize(horizontal: false, vertical: true) }
            }
            Text(L("버튼을 클릭하면 편집하고, 끌면 자리를 바꿉니다. 오른쪽 클릭으로 복사·붙여넣기 할 수 있습니다."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var index: Int { panel.doc.pages.firstIndex { $0.id == page.id } ?? 0 }
    private func bind<T>(_ what: String, _ k: WritableKeyPath<MacroPage, T>) -> Binding<T> {
        Binding(get: { page[keyPath: k] }, set: { v in panel.editPage(page.id, what) { $0[keyPath: k] = v } })
    }
    private func move(_ d: Int) {
        let i = index
        panel.edit("movepage\(i)") { if $0.pages.indices.contains(i + d) { $0.pages.swapAt(i, i + d) } }
    }
    private func remove() { panel.edit("removepage") { d in d.pages.removeAll { $0.id == page.id } } }
    private func add(_ s: MacroStarter) {
        let keys = s.keys(engine)
        var left = 0
        panel.editPage(page.id, "starter\(s.rawValue)\(page.positions.count)") { left = $0.fill(keys) }
        note = keys.isEmpty ? L("아직 입력이 없습니다.") : left > 0 ? Lf("버튼 %@개는 자리가 없어 넣지 못했습니다. 판을 키우거나 페이지를 추가하세요.", "\(left)") : ""
    }
}

/// One theme to choose: an idle key, a coloured key and a lit key, drawn like the real ones.
private struct MacroThemeTile: View {
    @ObservedObject private var panel = MacroPanel.shared
    let theme: MacroTheme

    private var name: String {
        switch theme {
        case .hongmix: "HongMix"
        case .switcher: "Switcher"
        case .lcd: "LCD"
        case .line: L("라인")
        case .contrast: L("고대비")
        case .daylight: L("밝은 곳")
        }
    }
    private var hint: String {
        switch theme {
        case .hongmix: L("HongMix의 다른 버튼과 같은 모양")
        case .switcher: L("스위처 패널처럼: 켜질 때까지 어둡고, 켜지면 밝게 빛남")
        case .lcd: L("Stream Deck처럼: 유리 아래의 작은 화면")
        case .line: L("어두운 부조정실용: 켜질 때까지 색은 선으로만")
        case .contrast: L("멀리서도 읽히는 큰 글자, 켜지면 흰 테두리 (색을 구별하지 않아도 보임)")
        case .daylight: L("야외나 밝은 방을 위한 밝은 버튼")
        }
    }
    private static let samples: [MacroFace] = {
        var live = MacroKey("ON", color: MacroLamp.live.rawValue)
        live.lamp = false
        var lit = MacroFace(live, [:]); lit.lit = true
        return [MacroFace(MacroKey("1"), [:]), MacroFace(MacroKey("2", color: "#1F56C4"), [:]), lit]
    }()

    var body: some View {
        let on = panel.doc.theme == theme
        Button { panel.edit("theme") { $0.theme = theme } } label: {
            VStack(spacing: 6) {
                HStack(spacing: 5) { ForEach(Array(Self.samples.enumerated()), id: \.offset) { MacroKeyView(face: $1, theme: theme, side: 40) } }
                Text(name).font(.system(size: 11, weight: .semibold)).foregroundColor(on ? BC.amber : .primary).lineLimit(1)
            }
            .padding(.vertical, 8).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.25)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? BC.amber : BC.line, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(hint)
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityHint(hint)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

struct MacroSection<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder _ content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bcPanel()
    }
}

// MARK: - one key

struct MacroKeyEditor: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var panel = MacroPanel.shared
    let page: MacroPage
    let pos: MacroPos
    @ViewState private var phase = MacroPanel.Phase.press

    private var key: MacroKey { page[pos] ?? MacroKey() }
    private func change(_ what: String, _ f: (inout MacroKey) -> Void) {
        panel.editPage(page.id, what + pos.string) { p in var k = p[pos] ?? MacroKey(); f(&k); p[pos] = k }
    }
    private func bind<T>(_ what: String, _ k: WritableKeyPath<MacroKey, T>) -> Binding<T> {
        Binding(get: { key[keyPath: k] }, set: { v in change(what) { $0[keyPath: k] = v } })
    }

    static let colors = ["", "#2A2A2E", "#8E1616", "#D21F1F", "#C4570C", "#E0A010", "#1E7A34", "#0E7C86", "#1F56C4", "#6A35B8", "#B8327A", "#E8E8E8"]
    static let symbols = ["", "play.fill", "pause.fill", "stop.fill", "record.circle", "backward.fill", "forward.fill", "gobackward", "repeat",
                          "video.fill", "camera.fill", "mic.fill", "mic.slash.fill", "speaker.wave.2.fill", "speaker.slash.fill", "music.note",
                          "textformat", "person.fill", "person.2.fill", "timer", "clock", "star.fill", "flag.fill", "bell.fill", "bolt.fill",
                          "lightbulb.fill", "rectangle.on.rectangle", "square.grid.2x2.fill", "dot.radiowaves.left.and.right", "arrow.up",
                          "arrow.down", "arrow.left", "arrow.right", "plus.magnifyingglass", "minus.magnifyingglass", "folder.fill",
                          "house.fill", "exclamationmark.triangle.fill", "hand.raised.fill", "checkmark", "xmark"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(Lf("버튼 %@", "\(number)")).font(.system(size: 13, weight: .bold))
                Spacer()
                Button(L("버튼 비우기")) { panel.editPage(page.id, "clear") { $0[pos] = nil } }.disabled(page[pos] == nil)
                Button { panel.selected = nil } label: { Image(systemName: "xmark") }.accessibilityLabel(L("닫기"))
            }
            .buttonStyle(HardwareKey(height: 24))
            look
            steps
            lamps
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var number: Int { (page.positions.firstIndex(of: pos) ?? 0) + 1 }

    private var look: some View {
        MacroSection(L("모양")) {
            TextField(L("텍스트"), text: bind("text", \.text), axis: .vertical).lineLimit(2...4).textFieldStyle(.roundedBorder)
            HStack {
                MacroDataMenu { t in change("data") { $0.text += ($0.text.isEmpty || $0.text.hasSuffix("\n") ? "" : " ") + t } }
                Spacer()
                Picker(L("글자 크기"), selection: bind("size", \.size)) {
                    Text(L("자동")).tag(0)
                    ForEach([12, 16, 20, 26, 34, 44], id: \.self) { Text("\($0)").tag($0) }
                }
                .fixedSize()
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
                ForEach(Self.colors, id: \.self) { c in
                    Button { change("color") { $0.color = c } } label: {
                        RoundedRectangle(cornerRadius: 4).fill(MacroColor.color(c) ?? ReplayKey.neutral).frame(height: 22)
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(key.color == c ? BC.amber : BC.line, lineWidth: key.color == c ? 2 : 1))
                    }
                    .buttonStyle(.plain).accessibilityLabel(c.isEmpty ? L("기본 색") : c)
                }
            }
            HStack {
                ColorPicker(L("버튼 색"), selection: hex("color", \.color, .gray), supportsOpacity: false)
                Spacer()
                ColorPicker(L("글자 색"), selection: hex("textcolor", \.textColor, .white), supportsOpacity: false)
                if !key.textColor.isEmpty {
                    Button { change("textcolor0") { $0.textColor = "" } } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(.borderless).help(L("자동"))
                }
            }
            .font(.system(size: 11))
            HStack {
                Menu {
                    ForEach(Self.symbols, id: \.self) { s in
                        Button { change("symbol") { $0.symbol = s } } label: {
                            if s.isEmpty { Text(L("없음")) } else { Label(s.replacingOccurrences(of: ".fill", with: "").replacingOccurrences(of: ".", with: " "), systemImage: s) }
                        }
                    }
                } label: { if key.symbol.isEmpty { Text(L("아이콘")) } else { Label(L("아이콘"), systemImage: key.symbol) } }
                    .fixedSize()
                Spacer()
                Button(key.image == nil ? L("그림…") : L("그림 바꾸기…")) { pickImage() }
                if key.image != nil { Button { change("image0") { $0.image = nil } } label: { Image(systemName: "xmark") }.accessibilityLabel(L("그림 지우기")) }
            }
        }
    }

    private func hex(_ what: String, _ k: WritableKeyPath<MacroKey, String>, _ none: Color) -> Binding<Color> {
        Binding(get: { MacroColor.color(key[keyPath: k]) ?? none }, set: { c in change(what) { $0[keyPath: k] = MacroColor.hex(c) } })
    }
    private func pickImage() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.begin { r in
            guard r == .OK, let u = p.url else { return }
            MacroImages.small(u) { d in if let d { change("image") { $0.image = d } } else { engine.lastMessage = L("이 그림을 열 수 없습니다") } }
        }
    }

    // MARK: what it does

    private var path: WritableKeyPath<MacroKey, [MacroAction]> { phase == .press ? \.press : phase == .hold ? \.hold : \.release }
    private func tab(_ p: MacroPanel.Phase, _ t: String, _ n: Int) -> (MacroPanel.Phase, String) { (p, n > 0 ? "\(t) (\(n))" : t) }

    private var steps: some View {
        MacroSection(L("버튼 동작")) {
            KeyPicker(selection: $phase, items: [tab(.press, L("누를 때"), key.press.count), tab(.hold, L("길게 누를 때"), key.hold.count),
                                                 tab(.release, L("손 뗄 때"), key.release.count)])
            if phase == .hold {
                Text(L("0.5초 누르고 있으면 실행됩니다. 녹화 정지처럼 실수로 누르면 안 되는 동작에 좋습니다.")).font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if phase == .release {
                Text(L("버튼에서 손을 뗄 때 실행됩니다. 예: 누를 때 = PTZ 이동, 손 뗄 때 = 정지.")).font(.caption).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let list = key[keyPath: path]
            ForEach(Array(list.enumerated()), id: \.element.id) { i, a in
                MacroStepEditor(index: i, count: list.count, action: a, doc: panel.doc) { what, new in
                    change("step\(a.id)\(what)") { if $0[keyPath: path].indices.contains(i) { $0[keyPath: path][i] = new } }
                } move: { d in
                    change("move\(i)") { if $0[keyPath: path].indices.contains(i + d) { $0[keyPath: path].swapAt(i, i + d) } }
                } remove: {
                    change("remove\(a.id)") { $0[keyPath: path].removeAll { $0.id == a.id } }
                }
            }
            MacroFunctionButton(title: L("동작 추가…")) { f in change("add\(list.count)") { $0[keyPath: path].append(MacroAction(f)) } }
        }
    }

    // MARK: when it lights up

    private var lamps: some View {
        MacroSection(L("불빛")) {
            Toggle(L("첫 동작에 따라 자동으로 켜짐"), isOn: bind("lamp", \.lamp))
                .help(L("예: 입력이 Program이면 빨강, Preview면 초록, 녹화 중이면 빨강"))
            ForEach(Array(key.rules.enumerated()), id: \.element.id) { i, r in
                MacroRuleEditor(rule: r) { new in change("rule\(r.id)") { if $0.rules.indices.contains(i) { $0.rules[i] = new } } }
                    remove: { change("ruleremove") { $0.rules.removeAll { $0.id == r.id } } }
            }
            MacroConditionMenu(title: L("조건 추가…")) { r in change("ruleadd\(key.rules.count)") { $0.rules.append(r) } }
            if key.rules.count > 1 { Text(L("맨 위에서부터 처음 맞는 조건이 보입니다.")).font(.caption).foregroundColor(.secondary) }
        }
    }
}

// MARK: - steps

private struct MacroStepEditor: View {
    @Environment(SwitcherEngine.self) var engine
    let index: Int, count: Int
    let action: MacroAction
    let doc: MacroPanelDoc
    let change: (String, MacroAction) -> Void
    let move: (Int) -> Void
    let remove: () -> Void

    private var info: MacroFunction? { MacroFunctions.byName[action.function.lowercased()] }
    private func set(_ what: String, _ f: (inout MacroAction) -> Void) { var a = action; f(&a); change(what, a) }
    private func arg(_ n: String) -> Binding<String> {
        Binding(get: { action.args[n.lowercased()] ?? "" }, set: { v in set(n) { $0.args[n.lowercased()] = v.isEmpty ? nil : v } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("\(index + 1)").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundColor(.secondary)
                MacroFunctionButton(title: action.function) { f in
                    // the same kind of parameters stay (another transition for the same input)
                    let keep = Set((MacroFunctions.byName[f.lowercased()]?.args ?? []).map { $0.name.lowercased() })
                    set("fn") { $0.function = f; $0.args = $0.args.filter { keep.contains($0.key) } }
                }
                Spacer(minLength: 0)
                if index > 0 { icon("chevron.up", L("위로")) { move(-1) } }
                if index < count - 1 { icon("chevron.down", L("아래로")) { move(1) } }
                icon("trash", L("삭제"), remove)
            }
            if let t = info.map({ AppLanguage.current == .ko ? $0.ko : $0.en }), !t.isEmpty {
                Text(t).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(t)
            }
            ForEach(info?.args ?? [], id: \.name) { field($0) }
            HStack {
                Text(L("먼저 기다리기")).font(.system(size: 11))
                Spacer()
                TextField("0", value: Binding(get: { action.wait }, set: { v in set("wait") { $0.wait = MacroPanelLimits.wait(v) } }), format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 70).accessibilityLabel(L("먼저 기다리기"))
                Text("ms").font(.system(size: 11)).foregroundColor(.secondary)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.22)))
    }

    private func icon(_ s: String, _ t: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: s).font(.system(size: 10, weight: .bold)).frame(width: 18, height: 18) }
            .buttonStyle(.borderless).help(t).accessibilityLabel(t)
    }

    @ViewBuilder private func field(_ a: MacroFunction.Arg) -> some View {
        let label = a.name + (a.optional ? "" : " *")
        if a.type == "input" {
            let v = action.args[a.name.lowercased()] ?? ""
            let found = APIProcessor.resolveInput(v, engine) ?? MacroPanel.only(action.inputName, engine)
            Picker(label, selection: Binding(get: { found?.id.uuidString ?? v }, set: { id in
                set(a.name) {
                    $0.args[a.name.lowercased()] = id.isEmpty ? nil : id
                    $0.inputName = UUID(uuidString: id).flatMap { engine.input(withID: $0) }?.name ?? ""
                }
            })) {
                Text(a.optional ? L("없음") : L("선택…")).tag("")
                if found == nil, !v.isEmpty { Text(Lf("없어진 입력: %@", action.inputName)).tag(v) }
                ForEach(engine.inputs) { i in Text("\(engine.number(of: i)). \(i.name)").tag(i.id.uuidString) }
            }
            .font(.system(size: 11))
        } else if action.function.lowercased() == "macropage" {
            let v = action.args[a.name.lowercased()] ?? "", to = ["next", "previous"].contains(v) ? nil : doc.page(v, from: nil)
            Picker(L("페이지"), selection: Binding(get: { to?.id.uuidString ?? v }, set: { arg(a.name).wrappedValue = $0 })) {
                Text(L("선택…")).tag("")
                Text(L("다음")).tag("next")
                Text(L("이전")).tag("previous")
                ForEach(Array(doc.pages.enumerated()), id: \.element.id) { i, p in Text(p.name.isEmpty ? "\(i + 1)" : p.name).tag(p.id.uuidString) }
                if to == nil, !["", "next", "previous"].contains(v) { Text(UUID(uuidString: v) == nil ? v : L("없어진 페이지")).tag(v) }
            }
            .font(.system(size: 11))
        } else if !a.values.isEmpty {
            let v = action.args[a.name.lowercased()] ?? ""
            Picker(label, selection: arg(a.name)) {
                Text(a.optional ? L("없음") : L("선택…")).tag("")
                ForEach(a.values, id: \.self) { Text($0).tag($0) }
                if !v.isEmpty, !a.values.contains(v) { Text(v).tag(v) }
            }
            .font(.system(size: 11))
        } else {
            HStack {
                Text(label).font(.system(size: 11)).frame(width: 90, alignment: .leading)
                TextField(a.format, text: arg(a.name)).textFieldStyle(.roundedBorder)
                if a.type == "file" {
                    Button("…") {
                        let p = NSOpenPanel(); p.canChooseDirectories = true
                        p.begin { r in if r == .OK, let u = p.url { set(a.name) { $0.args[a.name.lowercased()] = u.path } } }
                    }
                    .accessibilityLabel(L("파일 선택"))
                }
            }
        }
    }
}

/// The function list, read once from the bundled docs/api/functions.json.
enum MacroFunctions {
    static let all: [MacroFunction] = {
        let list = Bundle.main.url(forResource: "functions", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.map(MacroFunction.load) ?? []
        return list.isEmpty ? ShortcutManager.commonFunctions.map { MacroFunction(name: $0, category: "", en: "", ko: "", args: []) } : list
    }()
    static let byName = Dictionary(all.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
    static let categories = Array(Set(all.map(\.category))).sorted()
    /// First in the list: what a show needs most.
    static let favourites = ["Cut", "Fade", "PreviewInput", "CutDirect", "FadeToBlack", "OverlayInput1", "OverlayInput1Out", "StartStopRecording",
                             "StartStopStreaming", "PlayPause", "Audio", "VideoCueGo", "VideoCueNext", "ReplayMarkInOut", "ReplayPlayLastEventToOutput",
                             "MultiLayoutScene", "TalentStartPause", "SetText", "ScriptStart", "MacroPage"].compactMap { byName[$0.lowercased()] }

    static func find(_ s: String, _ category: String) -> [MacroFunction] {
        let words = s.lowercased().split(separator: " ")
        if words.isEmpty { return category.isEmpty ? favourites : all.filter { $0.category == category } }
        let hits = all.filter { f in
            let t = "\(f.name) \(f.en) \(f.ko)".lowercased()
            return (category.isEmpty || f.category == category) && words.allSatisfy { t.contains($0) }
        }
        // names first, then descriptions
        return hits.filter { $0.name.lowercased().contains(words[0]) } + hits.filter { !$0.name.lowercased().contains(words[0]) }
    }
}

private struct MacroFunctionButton: View {
    let title: String
    let pick: (String) -> Void
    @ViewState private var open = false
    var body: some View {
        Button { open = true } label: { Text(title.isEmpty ? L("선택…") : title).lineLimit(1) }
            .buttonStyle(HardwareKey(height: 24))
            .popover(isPresented: $open, arrowEdge: .leading) { MacroFunctionPicker { pick($0); open = false } }
    }
}

struct MacroFunctionPicker: View {
    let pick: (String) -> Void
    @ViewState private var search = ""
    @ViewState private var category = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                TextField(L("검색 (예: 오버레이, 녹화, replay)"), text: $search).textFieldStyle(.roundedBorder).focused($focused)
                Picker("", selection: $category) {
                    Text(L("전체")).tag("")
                    ForEach(MacroFunctions.categories, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().frame(width: 130)
            }
            let list = MacroFunctions.find(search, category)
            if search.isEmpty && category.isEmpty {
                Text(L("자주 쓰는 동작. 모든 동작은 검색하거나 분류를 고르세요.")).font(.caption).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(list) { f in
                        Button { pick(f.name) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(f.name).font(.system(size: 12, weight: .semibold))
                                Text(AppLanguage.current == .ko ? f.ko : f.en).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.04)))
                    }
                    if list.isEmpty { Text(L("찾은 동작이 없습니다")).font(.caption).foregroundColor(.secondary).padding(8) }
                }
            }
        }
        .padding(10)
        .frame(width: 420, height: 420)
        .onAppear { focused = true }
    }
}

// MARK: - live values

/// "Insert live value": puts a {…} in the key's text.
private struct MacroDataMenu: View {
    @Environment(SwitcherEngine.self) var engine
    let insert: (String) -> Void
    var body: some View {
        Menu(L("실시간 값 넣기")) {
            item(L("시각"), "{time}"); item(L("시각 (초 없이)"), "{clock}")
            Divider()
            item(L("Program 입력"), "{program}"); item(L("Preview 입력"), "{preview}")
            item(L("녹화 시간"), "{rec}"); item(L("송출 시간"), "{stream}")
            Menu(L("이 버튼의 입력")) { item(L("이름"), "{input}"); item(L("남은 시간"), "{left}"); item(L("음량"), "{volume}") }
            Menu("Video Cue") { item(L("재생 중인 큐"), "{cue}"); item(L("다음 큐"), "{nextcue}"); item(L("남은 시간"), "{cueleft}") }
            item(L("Talent 타이머"), "{talent}")
            let titles = engine.inputs.compactMap { $0 as? TitleInput }
            if !titles.isEmpty {
                Menu(L("타이틀 텍스트")) {
                    ForEach(titles) { t in
                        Menu(t.name) { ForEach(t.document.fields.filter { $0.kind == .text }, id: \.id) { f in item(f.id, "{title:\(t.name)/\(f.id)}") } }
                    }
                }
            }
            let sources = engine.dataSources.sources.filter { !$0.headers.isEmpty }
            if !sources.isEmpty {
                Menu(L("데이터 소스")) {
                    ForEach(sources) { s in Menu(s.config.name) { ForEach(Array(s.headers.enumerated()), id: \.offset) { _, h in item(h, "{data:\(s.config.name)/\(h)}") } } }
                }
            }
        }
        .fixedSize()
    }
    private func item(_ t: String, _ token: String) -> some View { Button(t) { insert(token) } }
}

private struct MacroConditionMenu: View {
    @Environment(SwitcherEngine.self) var engine
    let title: String
    let pick: (MacroRule) -> Void

    var body: some View {
        Menu(title) {
            item(L("녹화 중"), "recording"); item(L("송출 중"), "streaming"); item("FTB", "ftb", color: "#D21F1F")
            item(L("리플레이 녹화 중"), "replayRecording")
            Menu(L("입력이 Program에")) { inputs("tally", .eq, "1", "#D21F1F") }
            Menu(L("입력이 Preview에")) { inputs("tally", .eq, "2", "#1E9E3C") }
            Menu(L("입력 소리 꺼짐")) { inputs("muted", .on, "", "#D21F1F") }
            Menu(L("입력 재생 중")) { inputs("playing", .on, "", "#1E9E3C") }
            Menu(L("입력 신호 없음")) { inputs("signalLost", .on, "", "#E08A10") }
            Menu(L("오버레이 켜짐")) { ForEach(0..<SwitcherEngine.overlayCount, id: \.self) { item("\($0 + 1)", "overlays.\($0).on") } }
            item(L("Video Cue 남은 시간 < 10초"), "videoCue.remaining", .lt, "10", color: "#E08A10")
            item(L("Talent 타이머 작동 중"), "talent.running", color: "#1E9E3C")
            Divider()
            item(L("다른 값… (/api/state)"), "outputs.0.running")
        }
        .fixedSize()
    }
    @ViewBuilder private func inputs(_ field: String, _ op: MacroRule.Op, _ v: String, _ color: String) -> some View {
        ForEach(engine.inputs) { i in item("\(engine.number(of: i)). \(i.name)", "input:\(i.id.uuidString).\(field)", op, v, color: color, name: i.name) }
    }
    private func item(_ t: String, _ path: String, _ op: MacroRule.Op = .on, _ v: String = "", color: String = "#D21F1F", name: String = "") -> some View {
        Button(t) { var r = MacroRule(); r.path = path; r.inputName = name; r.op = op; r.value = v; r.color = color; pick(r) }
    }
}

private struct MacroRuleEditor: View {
    @Environment(SwitcherEngine.self) var engine
    let rule: MacroRule
    let change: (MacroRule) -> Void
    let remove: () -> Void

    private func bind<T>(_ k: WritableKeyPath<MacroRule, T>) -> Binding<T> {
        Binding(get: { rule[keyPath: k] }, set: { v in var r = rule; r[keyPath: k] = v; change(r) })
    }
    /// "input:<key>.tally" → "Cam 1 · tally"; nil = show the path itself.
    private var inputLabel: String? {
        guard let ref = rule.inputRef, let dot = rule.path.lastIndex(of: ".") else { return nil }
        return "\((APIProcessor.resolveInput(ref, engine) ?? MacroPanel.only(rule.inputName, engine))?.name ?? L("없어진 입력")) · \(rule.path[rule.path.index(after: dot)...])"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ColorPicker("", selection: Binding(get: { MacroColor.color(rule.color) ?? .red }, set: { c in var r = rule; r.color = MacroColor.hex(c); change(r) }),
                            supportsOpacity: false).labelsHidden().accessibilityLabel(L("버튼 색"))
                if let t = inputLabel { Text(t).font(.system(size: 11)).lineLimit(1) }
                else { TextField("recording", text: bind(\.path)).textFieldStyle(.roundedBorder).font(BC.mono(11)) }
                Spacer(minLength: 0)
                Button(action: remove) { Image(systemName: "trash").font(.system(size: 10, weight: .bold)) }.buttonStyle(.borderless).accessibilityLabel(L("삭제"))
            }
            HStack(spacing: 6) {
                Picker("", selection: bind(\.op)) {
                    Text(L("켜짐")).tag(MacroRule.Op.on); Text(L("꺼짐")).tag(MacroRule.Op.off)
                    Text("=").tag(MacroRule.Op.eq); Text("≠").tag(MacroRule.Op.ne); Text(">").tag(MacroRule.Op.gt); Text("<").tag(MacroRule.Op.lt)
                }
                .labelsHidden().frame(width: 74)
                if rule.op != .on && rule.op != .off { TextField(L("값"), text: bind(\.value)).textFieldStyle(.roundedBorder).frame(width: 60) }
                TextField(L("다른 텍스트 (선택)"), text: bind(\.text)).textFieldStyle(.roundedBorder)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.22)))
    }
}
