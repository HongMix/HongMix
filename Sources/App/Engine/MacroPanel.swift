import AppKit
import Combine

/// Runs the Macro Panel: the pages of the open project, pressing keys (window, module column, API / Companion), and
/// what every visible key shows. The live state is read 5× a second and right after a switch, only while a panel is on
/// screen. Main thread.
final class MacroPanel: ObservableObject {
    static let shared = MacroPanel()
    static let defaultsKey = "macroPanelDefault"
    /// The panel in the window; module columns use their module's id.
    static let windowPanel = "window"

    @Published private(set) var doc = MacroPanelDoc.blank()
    /// Which page each panel shows.
    @Published private(set) var shown: [String: UUID] = [:]
    /// What the keys on the visible pages show now (only published when something changed).
    @Published private(set) var faces: [UUID: [MacroPos: MacroFace]] = [:]
    /// Keys whose steps are running, and keys whose last step failed (a warning sign, for a few seconds).
    @Published private(set) var running: Set<Place> = []
    @Published private(set) var failed: [Place: String] = [:]
    /// The key open in the editor (window), also set by "Edit…" in a module column.
    @Published var editing = false
    @Published var selected: MacroPos? = nil
    @Published private(set) var canUndo = false
    @Published var copied: MacroKey? = nil

    struct Place: Hashable { var page: UUID; var pos: MacroPos }

    weak var engine: SwitcherEngine?
    private var visible: [String: Int] = [:]          // panel → views showing it
    private var timer: Timer?
    private var switchSub: AnyCancellable?
    /// A key's waiting steps. Release steps wait for the press steps still to come: a tap shorter than a step's wait must
    /// not stop the camera first and start it after.
    private struct Run: Hashable { var place: Place; var release: Bool }
    private var tasks: [Run: Task<Void, Never>] = [:]
    private var starts: [Double] = []                 // uptimes of the last second (a macro that presses itself)
    private var trips = 0                             // times the loop protection stopped everything
    /// Keys held down now: one per panel (the mouse), and per key for MacroPanelOn. The key as it was when pressed, so
    /// its release steps still run (a PTZ stop) when it is changed or deleted meanwhile.
    private var held: [String: (place: Place, key: MacroKey, panel: String?, holding: DispatchWorkItem?)] = [:]
    private var undoStack: [MacroPanelDoc] = []
    private var lastEdit: (what: String, at: Double) = ("", 0)

    // MARK: project

    /// `modules` = the project's columns, which keep the page they show.
    func load(_ d: MacroPanelDoc?, modules: [ModuleConfig], engine e: SwitcherEngine) {
        stopAll()
        for h in held.values { h.holding?.cancel() }
        held = [:]
        engine = e
        doc = d ?? .blank()
        shown = Dictionary(modules.filter { $0.kind == .macros }.compactMap { m in m.options["page"].flatMap(UUID.init(uuidString:)).map { (m.id.uuidString, $0) } },
                           uniquingKeysWith: { a, _ in a })
        failed = [:]; selected = nil; undoStack = []; canUndo = false; lastEdit = ("", 0)
        refresh()
    }
    var saved: MacroPanelDoc? { doc.isBlank ? nil : doc }

    /// "Use in new projects". The keys find their inputs by name there.
    static func savedDefault(_ d: UserDefaults = .standard) -> MacroPanelDoc? {
        d.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(MacroPanelDoc.self, from: $0) }
    }
    func saveAsDefault() {
        if doc.isBlank { UserDefaults.standard.removeObject(forKey: Self.defaultsKey) }
        else if let d = try? JSONEncoder().encode(doc) { UserDefaults.standard.set(d, forKey: Self.defaultsKey) }
    }

    func export(to url: URL) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(doc).write(to: url, options: .atomic)
    }
    /// Adds the file's pages after the ones here (nothing is replaced).
    func importPages(from url: URL) throws {
        let file = try JSONDecoder().decode(MacroPanelDoc.self, from: Data(contentsOf: url))
        var new = file.pages
        guard new.contains(where: { !$0.isEmpty }) else { throw CocoaError(.fileReadCorruptFile) }
        let ids = Dictionary(uniqueKeysWithValues: new.map { ($0.id.uuidString, UUID()) })
        for i in new.indices {                      // new ids; page keys in the file follow their page
            new[i].id = ids[new[i].id.uuidString]!
            new[i].updateSteps { s in
                if s.function.lowercased() == "macropage", let id = ids[s.args["value"] ?? ""] { s.args["value"] = id.uuidString }
            }
        }
        edit("import") { d in
            if d.hasNoKeys { d.pages = new; d.theme = file.theme } else { d.pages = Array((d.pages + new).prefix(MacroPanelLimits.pages)) }
        }
        if let first = new.first, doc.pages.contains(where: { $0.id == first.id }) { show(first.id, in: Self.windowPanel) }
    }

    // MARK: editing

    /// Every change to the keys goes through here: one undo step per change, or per run of typing (`what` the same).
    func edit(_ what: String, _ change: (inout MacroPanelDoc) -> Void) {
        var d = doc
        change(&d)
        guard d != doc else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if what != lastEdit.what || now - lastEdit.at > 1.5 {
            undoStack.append(doc)
            if undoStack.count > 40 { undoStack.removeFirst() }
        }
        lastEdit = (what, now)
        doc = d
        canUndo = true
        refresh()
    }
    func undo() {
        guard let d = undoStack.popLast() else { return }
        doc = d; lastEdit = ("", 0); canUndo = !undoStack.isEmpty
        refresh()
    }
    func editPage(_ id: UUID, _ what: String, _ change: (inout MacroPage) -> Void) {
        edit(what) { d in if let i = d.pages.firstIndex(where: { $0.id == id }) { change(&d.pages[i]) } }
    }

    // MARK: pages

    func page(in panel: String) -> MacroPage { doc.pages.first { $0.id == shown[panel] } ?? doc.pages[0] }
    func show(_ page: UUID, in panel: String) {
        guard doc.pages.contains(where: { $0.id == page }), shown[panel] != page else { return }
        shown[panel] = page
        if panel == Self.windowPanel { selected = nil }
        refresh()
    }

    /// Panels on screen: live values are read only while there is one.
    func appeared(_ panel: String, engine e: SwitcherEngine) {
        engine = e
        visible[panel, default: 0] += 1
        if timer == nil {
            let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.refresh() }
            t.tolerance = 0.02
            RunLoop.main.add(t, forMode: .common)
            timer = t
            switchSub = e.switchEvents.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }
        }
        refresh()
    }
    func disappeared(_ panel: String) {
        visible[panel, default: 1] -= 1
        if visible[panel]! <= 0 { visible[panel] = nil }
        if visible.isEmpty { timer?.invalidate(); timer = nil; switchSub = nil }
    }

    // MARK: what the keys show

    private func refresh() {
        guard let e = engine, !visible.isEmpty else { return }
        let state = APIState.state(e), now = Date()
        var new: [UUID: [MacroPos: MacroFace]] = [:]
        for panel in visible.keys {
            let p = page(in: panel)
            if new[p.id] == nil { new[p.id] = faces(of: p, state, now, e) }
        }
        if new != faces { faces = new }
    }

    private func faces(of p: MacroPage, _ state: [String: Any], _ now: Date, _ e: SwitcherEngine) -> [MacroPos: MacroFace] {
        var out: [MacroPos: MacroFace] = [:]
        for pos in p.positions {
            guard var k = p[pos] else { continue }
            k.updateSteps { s in if s.args["input"] != nil, let i = Self.input(s, e) { s.args["input"] = i.id.uuidString } }
            out[pos] = MacroFace(k, state, now: now) { Self.lookup($0, $1, e) }
        }
        return out
    }

    /// The input a step works on: by its key, or by name (an imported page, an input removed and added again).
    private static func input(_ s: MacroAction, _ e: SwitcherEngine) -> InputSource? {
        APIProcessor.resolveInput(s.args["input"] ?? "", e) ?? (s.inputName.isEmpty ? nil : e.inputs.first { $0.name == s.inputName })
    }

    /// {title:Input/Field} and {data:Source/Column}.
    private static func lookup(_ kind: String, _ what: String, _ e: SwitcherEngine) -> String? {
        let p = what.split(separator: "/", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard p.count == 2 else { return nil }
        if kind == "title" {
            guard let t = APIProcessor.resolveInput(p[0], e) as? TitleInput else { return nil }
            return t.document.fields.first { $0.id.caseInsensitiveCompare(p[1]) == .orderedSame }.map(t.displayText)
        }
        guard let s = e.dataSources.sources.first(where: { $0.config.name.caseInsensitiveCompare(p[0]) == .orderedSame }),
              let c = s.headers.firstIndex(where: { $0.caseInsensitiveCompare(p[1]) == .orderedSame }) else { return nil }
        return s.value(column: c)
    }

    // MARK: pressing

    enum Phase { case press, hold, release }

    /// Runs a key's steps; the ones without a wait run before this returns. An error text when a step failed at once.
    @discardableResult
    func run(_ place: Place, _ phase: Phase, panel: String?, key: MacroKey? = nil) -> String? {
        guard let e = engine, let k = key ?? self.key(place) else { return "Empty key" }
        if phase != .release {                      // letting go is never refused: it may stop a camera
            let now = ProcessInfo.processInfo.systemUptime
            starts.removeAll { now - $0 > 1 }
            guard starts.count < 40 else {          // a key that presses itself, two that press each other
                trips += 1
                stopAll()
                return fail(place, L("매크로가 너무 자주 시작되어 멈췄습니다 (반복 실행 방지)"))
            }
            starts.append(now)
        }
        let steps = phase == .press ? k.press : phase == .hold ? k.hold : k.release
        guard !steps.isEmpty else { return nil }
        if phase != .release { stop(place) }        // pressed again: starts over
        failed[place] = nil
        if phase == .release, let pressing = tasks[Run(place: place, release: false)] {
            later(Run(place: place, release: true), steps, panel, e, after: pressing)
            return nil
        }
        var firstError: String?
        let before = trips
        for (i, s) in steps.enumerated() {
            if s.wait > 0 {
                later(Run(place: place, release: phase == .release), Array(steps[i...]), panel, e)
                break
            }
            if let err = step(s, panel, e) { firstError = firstError ?? fail(place, err) }
            if trips != before { break }            // the loop's other rounds must not finish their steps on air
        }
        refresh()
        return firstError
    }

    private func key(_ place: Place) -> MacroKey? { doc.pages.first { $0.id == place.page }?[place.pos] }

    /// A key goes down and later up, by `source` (a panel's mouse, or a button elsewhere). With hold steps a short press
    /// runs `press` when it is let go.
    @discardableResult
    func down(_ place: Place, source: String, panel: String?) -> String? {
        up(source: source)
        guard let k = key(place) else { return nil }
        guard !k.hold.isEmpty else {
            held[source] = (place, k, panel, nil)
            return run(place, .press, panel: panel)
        }
        let w = DispatchWorkItem { [weak self] in
            self?.held[source]?.holding = nil
            self?.run(place, .hold, panel: panel, key: k)
        }
        held[source] = (place, k, panel, w)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
        return nil
    }
    @discardableResult
    func up(source: String) -> String? {
        guard let h = held.removeValue(forKey: source) else { return nil }
        var err: String?
        if let w = h.holding { w.cancel(); err = run(h.place, .press, panel: h.panel, key: h.key) }
        let r = run(h.place, .release, panel: h.panel, key: h.key)
        return err ?? r
    }

    /// The steps from the first one that waits.
    private func later(_ run: Run, _ steps: [MacroAction], _ panel: String?, _ e: SwitcherEngine, after: Task<Void, Never>? = nil) {
        let place = run.place
        tasks[run]?.cancel()
        running.insert(place)
        tasks[run] = Task { @MainActor [weak self, weak e] in
            await after?.value
            for s in steps {
                if s.wait > 0 { try? await Task.sleep(for: .milliseconds(s.wait)) }
                guard !Task.isCancelled, let self, let e else { return }
                if let err = self.step(s, panel, e) { self.fail(place, err) }
                if Task.isCancelled { return }      // the step stopped or restarted this key
            }
            self?.ended(run)
        }
    }

    private func step(_ s: MacroAction, _ panel: String?, _ e: SwitcherEngine) -> String? {
        var q = s.args.filter { !$0.value.isEmpty }
        if let ref = q["input"] {
            // an input that is gone must not turn "cut to camera 3" into "cut to whatever is in Preview"
            guard let i = Self.input(s, e) else {
                return Lf("입력 '%@'이(가) 없습니다", s.inputName.isEmpty ? ref : s.inputName)
            }
            q["input"] = i.id.uuidString
        }
        if s.function.lowercased() == "macropage", let panel {      // a page key turns the panel it is on
            guard let p = doc.page(q["value"] ?? "", from: page(in: panel).id) else { return Lf("페이지 '%@'이(가) 없습니다", q["value"] ?? "") }
            show(p.id, in: panel)
            return nil
        }
        // made on this Mac, so it runs with this Mac's rights (also when Companion presses it), like a rundown item
        return APIProcessor.asLocal { APIProcessor.perform(s.function, q, e) }
    }

    @discardableResult
    private func fail(_ place: Place, _ msg: String) -> String {
        failed[place] = msg
        engine?.lastMessage = Lf("매크로: %@", msg)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in if self?.failed[place] == msg { self?.failed[place] = nil } }
        return msg
    }

    private func ended(_ run: Run) {
        tasks[run] = nil
        if !tasks.keys.contains(where: { $0.place == run.place }) { running.remove(run.place) }
    }
    func stop(_ place: Place) {
        for release in [false, true] { tasks.removeValue(forKey: Run(place: place, release: release))?.cancel() }
        running.remove(place)
    }
    func stopAll() {
        for t in tasks.values { t.cancel() }
        tasks = [:]; running = []
    }

    /// Macro… functions. A key is "page/key" (page = number or name, key = number in reading order) or the key's text.
    func api(_ fn: String, _ value: String, _ e: SwitcherEngine) -> String? {
        engine = e
        switch fn {
        case "macropress", "macrohold":
            guard let place = place(value) else { return "No macro key \"\(value)\" (Value = page/key, e.g. 1/5, or the key's text)" }
            let before = trips
            let err = run(place, fn == "macrohold" ? .hold : .press, panel: nil)
            if trips != before { return err }
            let r = run(place, .release, panel: nil)
            return err ?? r
        case "macropanelon", "macropaneloff":           // a button elsewhere goes down / up
            let source = "api " + value.trimmingCharacters(in: .whitespaces).lowercased()
            if fn == "macropaneloff" { return up(source: source) }
            guard let place = place(value) else { return "No macro key \"\(value)\" (Value = page/key, e.g. 1/5, or the key's text)" }
            return down(place, source: source, panel: nil)
        case "macropage":
            guard let p = doc.page(value, from: page(in: Self.windowPanel).id) else { return "No macro page \"\(value)\"" }
            for panel in Set(visible.keys).union([Self.windowPanel]) { show(p.id, in: panel) }
            return nil
        case "macrostopall": stopAll(); return nil
        default: return "Unknown function"
        }
    }

    func place(_ v: String) -> Place? {
        let s = v.trimmingCharacters(in: .whitespaces)
        if let k = doc.key(at: s) { return Place(page: k.page.id, pos: k.pos) }
        for p in doc.pages {
            if let pos = p.positions.first(where: { p[$0].map { !$0.text.isEmpty && $0.text.caseInsensitiveCompare(s) == .orderedSame } ?? false }) {
                return Place(page: p.id, pos: pos)
            }
        }
        return nil
    }
}

// MARK: - ready-made keys

/// "Add ready-made keys": ordinary keys, to change afterwards.
enum MacroStarter: String, CaseIterable, Identifiable {
    case switching, inputsPreview, inputsProgram, output, overlays, videoCue, replay, talent, info
    var id: String { rawValue }

    var title: String {
        switch self {
        case .switching: return L("전환 (Cut · Fade · FTB)")
        case .inputsPreview: return L("입력 → Preview")
        case .inputsProgram: return L("입력 → Program (바로 Cut)")
        case .output: return L("녹화 · 송출")
        case .overlays: return L("오버레이 1–4 끄기")
        case .videoCue: return "Video Cue"
        case .replay: return "Replay"
        case .talent: return "Talent Cue"
        case .info: return L("정보 (시계 · Program · Preview)")
        }
    }

    func keys(_ e: SwitcherEngine) -> [MacroKey] {
        func k(_ t: String, _ f: String, _ a: [String: String] = [:], _ sym: String = "", _ c: String = "") -> MacroKey {
            MacroKey(t, color: c, symbol: sym, [MacroAction(f, a)])
        }
        func inputs(_ f: String) -> [MacroKey] {
            e.inputs.map { MacroKey("{input}", [MacroAction(f, ["input": $0.id.uuidString], inputName: $0.name)]) }
        }
        switch self {
        case .switching: return [k("CUT", "Cut"), k("FADE", "Fade"), k("FTB", "FadeToBlack")]
        case .inputsPreview: return inputs("PreviewInput")
        case .inputsProgram: return inputs("CutDirect")
        case .output: return [k("REC\n{rec}", "StartStopRecording", [:], "record.circle"),
                              k("STREAM\n{stream}", "StartStopStreaming", [:], "dot.radiowaves.left.and.right")]
        case .overlays: return (1...4).map { k("OVL \($0)", "OverlayInput\($0)Out") }
        case .videoCue: return [k("GO\n{cueleft}", "VideoCueGo", [:], "play.fill"), k("STOP", "VideoCueStop", [:], "stop.fill"),
                                k("{nextcue}", "VideoCuePrevious", [:], "chevron.up"), k("{nextcue}", "VideoCueNext", [:], "chevron.down")]
        case .replay: return [k("REC", "ReplayStartStopRecording", [:], "record.circle"), k("5 s", "ReplayMarkInOut", ["value": "5"], "gobackward.5"),
                              k("10 s", "ReplayMarkInOut", ["value": "10"], "gobackward.10"), k("REPLAY", "ReplayPlayLastEventToOutput", [:], "play.rectangle")]
        case .talent: return [k("{talent}", "TalentStartPause", [:], "timer"), k("+1 min", "TalentAddTime", ["value": "60"]),
                              k("-1 min", "TalentAddTime", ["value": "-60"]), k("RESET", "TalentReset", [:], "arrow.counterclockwise")]
        case .info: return [MacroKey("{time}", symbol: "clock"), MacroKey("PGM\n{program}", color: "#5A1414"), MacroKey("PVW\n{preview}", color: "#14471F")]
        }
    }
}
