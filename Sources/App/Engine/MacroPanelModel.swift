import Foundation

/// Macro Panel: a field of square keys (like a Stream Deck) inside HongMix. Pure logic, no UI: the keys and pages the
/// project saves, live text ({program}, {time} …), when a key lights up, and the function list for the editor.
/// tests/macros compiles this file alone; MacroPanel.swift runs the keys.

/// One step: an API function with its parameters, `wait` ms after the step before it.
struct MacroAction: Codable, Equatable, Identifiable {
    var id = UUID()
    var function = ""
    /// Lowercase parameter → value. "input" holds the input's key (UUID), so moving or renaming inputs changes nothing.
    var args: [String: String] = [:]
    /// The input's name when it was chosen: finds it again in another project (or after it was removed and re-added).
    var inputName = ""
    var wait = 0

    init(_ function: String = "", _ args: [String: String] = [:], inputName: String = "", wait: Int = 0) {
        self.function = function; self.args = args; self.inputName = inputName; self.wait = wait
    }
    private enum K: String, CodingKey { case id, function, args, inputName, wait }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        function = try c.decode(String.self, forKey: .function)
        args = (try? c.decode([String: String].self, forKey: .args)) ?? [:]
        inputName = (try? c.decode(String.self, forKey: .inputName)) ?? ""
        wait = MacroPanelLimits.wait((try? c.decode(Int.self, forKey: .wait)) ?? 0)
    }
}

/// "When this value is … the key turns this colour." `path` is a path in /api/state, as in the Companion module.
struct MacroRule: Codable, Equatable, Identifiable {
    enum Op: String, Codable, CaseIterable { case on, off, eq, ne, gt, lt }
    var id = UUID()
    var path = "recording"
    var op = Op.on
    var value = ""
    var color = "#D21F1F"
    /// Shown instead of the key's own text while the rule holds; empty = keep the text.
    var text = ""
    /// The input's name when it was chosen, for a path that names one (as in a step).
    var inputName = ""

    init() {}
    private enum K: String, CodingKey { case id, path, op, value, color, text, inputName }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        path = try c.decode(String.self, forKey: .path)
        op = try c.decode(Op.self, forKey: .op)
        value = (try? c.decode(String.self, forKey: .value)) ?? ""
        color = (try? c.decode(String.self, forKey: .color)) ?? "#D21F1F"
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        inputName = (try? c.decode(String.self, forKey: .inputName)) ?? ""
    }
    /// "input:<key>.tally" → the key.
    var inputRef: String? {
        guard path.hasPrefix("input:"), let dot = path.lastIndex(of: ".") else { return nil }
        return String(path[path.index(path.startIndex, offsetBy: 6)..<dot])
    }
}

/// One this build can't read (damaged, or from a newer version) doesn't lose the rest.
private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from d: Decoder) throws { value = try? T(from: d) }
}

struct MacroKey: Codable, Equatable {
    var text = ""
    /// Points on a 100-point key; 0 = as large as fits.
    var size = 0
    var color = ""           // "" = the neutral key
    var textColor = ""       // "" = white, or black on a light key
    var symbol = ""          // SF Symbol
    var image: Data? = nil   // a small PNG (the editor scales it down)
    var press: [MacroAction] = []
    /// Held for half a second. With hold steps, a short press runs `press` when the key is let go.
    var hold: [MacroAction] = []
    var release: [MacroAction] = []
    /// Light up by itself for what the first step does (tally, recording, overlay …).
    var lamp = true
    var rules: [MacroRule] = []

    init() {}
    init(_ text: String, color: String = "", symbol: String = "", _ press: [MacroAction] = []) {
        self.text = text; self.color = color; self.symbol = symbol; self.press = press
    }
    private enum K: String, CodingKey { case text, size, color, textColor, symbol, image, press, hold, release, lamp, rules }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        size = min(60, max(0, (try? c.decode(Int.self, forKey: .size)) ?? 0))
        color = (try? c.decode(String.self, forKey: .color)) ?? ""
        textColor = (try? c.decode(String.self, forKey: .textColor)) ?? ""
        symbol = (try? c.decode(String.self, forKey: .symbol)) ?? ""
        image = try? c.decode(Data.self, forKey: .image)
        press = ((try? c.decode([Lossy<MacroAction>].self, forKey: .press)) ?? []).compactMap(\.value)
        hold = ((try? c.decode([Lossy<MacroAction>].self, forKey: .hold)) ?? []).compactMap(\.value)
        release = ((try? c.decode([Lossy<MacroAction>].self, forKey: .release)) ?? []).compactMap(\.value)
        lamp = (try? c.decode(Bool.self, forKey: .lamp)) ?? true
        rules = ((try? c.decode([Lossy<MacroRule>].self, forKey: .rules)) ?? []).compactMap(\.value)
    }
    var isEmpty: Bool { self == MacroKey() }
    mutating func updateSteps(_ f: (inout MacroAction) -> Void) {
        for i in press.indices { f(&press[i]) }
        for i in hold.indices { f(&hold[i]) }
        for i in release.indices { f(&release[i]) }
    }
}

/// A place in the grid, from 0; saved as "column,row".
struct MacroPos: Hashable {
    var column: Int, row: Int
    init(_ column: Int, _ row: Int) { self.column = column; self.row = row }
    init?(_ s: String) {
        let p = s.split(separator: ",").compactMap { Int($0) }
        guard p.count == 2, p[0] >= 0, p[1] >= 0 else { return nil }
        self.init(p[0], p[1])
    }
    var string: String { "\(column),\(row)" }
}

enum MacroPanelLimits {
    static let columns = 1...16, rows = 1...10, pages = 50
    static func clamp(_ v: Int, _ r: ClosedRange<Int>) -> Int { min(r.upperBound, max(r.lowerBound, v)) }
    static func wait(_ ms: Int) -> Int { min(3_600_000, max(0, ms)) }
}

struct MacroPage: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = ""
    var columns = 5
    var rows = 3
    /// By place, so a smaller grid only hides the keys outside it; making it larger brings them back.
    private var keys: [String: MacroKey] = [:]

    init(name: String = "", columns: Int = 5, rows: Int = 3) {
        self.name = name
        self.columns = MacroPanelLimits.clamp(columns, MacroPanelLimits.columns)
        self.rows = MacroPanelLimits.clamp(rows, MacroPanelLimits.rows)
    }
    private enum K: String, CodingKey { case id, name, columns, rows, keys }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        self.init(name: (try? c.decode(String.self, forKey: .name)) ?? "",
                  columns: (try? c.decode(Int.self, forKey: .columns)) ?? 5, rows: (try? c.decode(Int.self, forKey: .rows)) ?? 3)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        for (k, v) in (try? c.decode([String: Lossy<MacroKey>].self, forKey: .keys)) ?? [:] {
            if let p = MacroPos(k), let key = v.value { keys[p.string] = key }
        }
    }

    subscript(_ p: MacroPos) -> MacroKey? {
        get { keys[p.string] }
        set { keys[p.string] = newValue.flatMap { $0.isEmpty ? nil : $0 } }
    }
    func contains(_ p: MacroPos) -> Bool { (0..<columns).contains(p.column) && (0..<rows).contains(p.row) }
    /// Reading order: left to right, top to bottom.
    var positions: [MacroPos] { (0..<rows).flatMap { r in (0..<columns).map { MacroPos($0, r) } } }
    var isEmpty: Bool { keys.isEmpty }
    var hiddenKeys: Int { keys.keys.filter { MacroPos($0).map { !contains($0) } ?? false }.count }
    /// Key 1, 2, 3 … in reading order.
    func position(number n: Int) -> MacroPos? { positions.indices.contains(n - 1) ? positions[n - 1] : nil }

    mutating func swap(_ a: MacroPos, _ b: MacroPos) {
        let k = self[a]; self[a] = self[b]; self[b] = k
    }
    /// Puts keys on the empty places; returns how many did not fit.
    mutating func fill(_ new: [MacroKey]) -> Int {
        var rest = new[...]
        for p in positions where self[p] == nil { if let k = rest.popFirst() { self[p] = k } else { break } }
        return rest.count
    }
    mutating func updateSteps(_ f: (inout MacroAction) -> Void) { for k in keys.keys { keys[k]!.updateSteps(f) } }
}

/// What the project saves (`macroPanel`).
struct MacroPanelDoc: Codable, Equatable {
    var pages: [MacroPage]
    var theme = MacroTheme.hongmix

    static func blank() -> MacroPanelDoc { MacroPanelDoc(pages: [MacroPage(name: "1")]) }
    init(pages: [MacroPage]) { self.pages = pages }
    private enum K: String, CodingKey { case pages, theme }
    /// Never throws: a damaged panel must not keep the whole project from opening.
    init(from d: Decoder) throws {
        let c = try? d.container(keyedBy: K.self)
        pages = Array(((try? c?.decode([Lossy<MacroPage>].self, forKey: .pages)) ?? []).compactMap(\.value).prefix(MacroPanelLimits.pages))
        theme = (try? c?.decode(MacroTheme.self, forKey: .theme)) ?? .hongmix
        if pages.isEmpty { pages = [MacroPage(name: "1")] }
        var seen = Set<UUID>()
        for i in pages.indices where !seen.insert(pages[i].id).inserted { pages[i].id = UUID() }
    }
    /// Nothing made yet: the project file stays as it was.
    var isBlank: Bool { hasNoKeys && theme == .hongmix }
    var hasNoKeys: Bool { pages.count == 1 && pages[0].isEmpty }

    /// A new page's name: the next number no page has (page keys find a page by its name).
    var newPageName: String {
        var n = pages.count + 1
        while pages.contains(where: { $0.name == "\(n)" }) { n += 1 }
        return "\(n)"
    }

    /// "page/key" from outside. A number is the page's place (from the left) before it is a name: pages called "2" and
    /// "3" are left after page 1 is deleted, and 2/1 must stay the second page.
    func key(at v: String) -> (page: MacroPage, pos: MacroPos)? {
        guard let cut = v.lastIndex(of: "/"), let n = Int(v[v.index(after: cut)...].trimmingCharacters(in: .whitespaces)) else { return nil }
        let left = v[..<cut].trimmingCharacters(in: .whitespaces)
        guard let p = Int(left).flatMap({ pages.indices.contains($0 - 1) ? pages[$0 - 1] : nil }) ?? page(left, from: nil),
              let pos = p.position(number: n), p[pos] != nil else { return nil }
        return (p, pos)
    }

    /// Page by its id (page keys: a rename changes nothing), number ("2"), name, "next" or "previous" (from `current`, wrapping round).
    func page(_ v: String, from current: UUID?) -> MacroPage? {
        let s = v.trimmingCharacters(in: .whitespaces), at = pages.firstIndex { $0.id == current } ?? 0
        switch s.lowercased() {
        case "next": return pages[(at + 1) % pages.count]
        case "previous": return pages[(at + pages.count - 1) % pages.count]
        default: break
        }
        if let id = UUID(uuidString: s) { return pages.first { $0.id == id } }
        if let p = pages.first(where: { $0.name.caseInsensitiveCompare(s) == .orderedSame && !s.isEmpty }) { return p }
        return Int(s).flatMap { pages.indices.contains($0 - 1) ? pages[$0 - 1] : nil }
    }
}

// MARK: - live values

/// Values from the state document (/api/state). Path parts: a field, a 0-based index, or `input:<key or number>`.
enum MacroState {
    static func value(_ state: [String: Any], _ path: String) -> Any? {
        var cur: Any? = state
        for part in path.split(separator: ".") {
            if let d = cur as? [String: Any] {
                if part.hasPrefix("input:") {
                    cur = input(state, String(part.dropFirst(6)))
                } else { cur = d[String(part)] }
            } else if let a = cur as? [Any], let i = Int(part), a.indices.contains(i) { cur = a[i] } else { return nil }
        }
        return cur
    }

    static func input(_ state: [String: Any], _ ref: String) -> [String: Any]? {
        let ins = state["inputs"] as? [[String: Any]] ?? []
        if let n = Int(ref) { return ins.first { $0["number"] as? Int == n } }
        return ins.first { ($0["key"] as? String)?.caseInsensitiveCompare(ref) == .orderedSame }
    }

    static func text(_ v: Any?) -> String {
        switch v {
        case let s as String: return s
        case let b as Bool where v is Bool && CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID(): return b ? "On" : "Off"
        case let i as Int: return String(i)
        case let d as Double: return d.isFinite ? (d == d.rounded() && abs(d) < 1e9 ? String(Int(d)) : String(format: "%.1f", d)) : ""
        default: return ""
        }
    }

    static func isOn(_ v: Any?) -> Bool {
        if let n = v as? NSNumber { return n.doubleValue != 0 }
        if let s = v as? String { return !["", "0", "false", "off"].contains(s.lowercased()) }
        if let a = v as? [Any] { return !a.isEmpty }
        return false
    }

    static func holds(_ r: MacroRule, _ state: [String: Any]) -> Bool {
        let v = value(state, r.path)
        guard v != nil else { return false }        // unknown path or a removed input: never lit
        switch r.op {
        case .on: return isOn(v)
        case .off: return !isOn(v)
        case .eq, .ne:
            let want = r.value.trimmingCharacters(in: .whitespaces).lowercased()
            let same: Bool
            if let a = (v as? NSNumber)?.doubleValue, let b = Double(want.replacingOccurrences(of: ",", with: ".")) { same = abs(a - b) < 1e-9 }
            else if ["true", "false", "on", "off"].contains(want), v is NSNumber { same = isOn(v) == (want == "true" || want == "on") }
            else { same = text(v).lowercased() == want }
            return same == (r.op == .eq)
        case .gt, .lt:
            guard let a = (v as? NSNumber)?.doubleValue ?? Double(text(v)),
                  let b = Double(r.value.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) else { return false }
            return r.op == .gt ? a > b : a < b
        }
    }

    /// 75 → "1:15", 3675 → "1:01:15".
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(min(seconds, 3.6e6))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Live text on a key: "{program}", "{left}", "{title:Score/Home}" …
enum MacroText {
    /// `own` = the key of the input the key works on; `lookup` answers title fields and data columns (they are not in the state).
    static func expand(_ s: String, _ state: [String: Any], own: String?, now: Date = Date(),
                       lookup: (_ kind: String, _ what: String) -> String? = { _, _ in nil }) -> String {
        guard s.contains("{") else { return s }
        var out = "", rest = s[...]
        while let a = rest.firstIndex(of: "{"), let b = rest[a...].firstIndex(of: "}") {
            out += rest[..<a]
            let token = String(rest[rest.index(after: a)..<b])
            out += value(token, state, own: own, now: now, lookup: lookup) ?? "–"
            rest = rest[rest.index(after: b)...]
        }
        return out + rest
    }

    static func value(_ token: String, _ state: [String: Any], own: String?, now: Date,
                      lookup: (String, String) -> String?) -> String? {
        func name(_ field: String) -> String? {
            MacroState.input(state, String(state[field] as? Int ?? 0))?["name"] as? String
        }
        func cue(_ f: String) -> Any? { MacroState.value(state, "videoCue.\(f)") }
        let mine = own.flatMap { MacroState.input(state, $0) }
        switch token.lowercased() {
        case "time": return time(now, "HH:mm:ss")
        case "clock": return time(now, "HH:mm")
        case "date": return time(now, "dd-MM")
        case "program": return name("program")
        case "preview": return name("preview")
        case "rec": return MacroState.clock(state["recordingSeconds"] as? Double ?? 0)
        case "stream": return MacroState.clock(state["streamingSeconds"] as? Double ?? 0)
        case "input": return mine?["name"] as? String
        case "volume": return mine.map { MacroState.text($0["volume"]) }
        case "left":
            guard let d = mine?["duration"] as? Double, let p = mine?["position"] as? Double, d > 0 else { return nil }
            return MacroState.clock(max(0, d - p))
        case "cue": return (cue("liveName") as? String).flatMap { $0.isEmpty ? nil : $0 }
        case "nextcue": return (cue("nextName") as? String).flatMap { $0.isEmpty ? nil : $0 }
        case "cueleft": return (cue("remaining") as? Double).flatMap { $0 >= 0 ? MacroState.clock($0) : nil }
        case "talent": return MacroState.value(state, "talent.timerText") as? String
        default: break
        }
        for kind in ["title:", "data:"] where token.lowercased().hasPrefix(kind) {
            return lookup(String(kind.dropLast()), String(token.dropFirst(kind.count)))
        }
        return MacroState.value(state, token).map { MacroState.text($0) }
    }

    private static let formatters: [String: DateFormatter] = Dictionary(uniqueKeysWithValues: ["HH:mm:ss", "HH:mm", "dd-MM"].map {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = $0; return ($0, f)
    })
    private static func time(_ d: Date, _ f: String) -> String { formatters[f]!.string(from: d) }
}

// MARK: - the key's own lamp

enum MacroLamp: String {
    case live = "#D21F1F", ready = "#1E9E3C", on = "#E08A10"

    /// How the key lights by itself for its first step; nil = not lit (or nothing to show).
    static func of(_ a: MacroAction, _ state: [String: Any]) -> MacroLamp? {
        let fn = a.function.lowercased()
        let input = a.args["input"].flatMap { MacroState.input(state, $0) }
        let number = input?["number"] as? Int
        func on(_ path: String) -> Bool { MacroState.isOn(MacroState.value(state, path)) }
        func tally() -> MacroLamp? {
            guard let number else { return nil }
            if state["program"] as? Int == number { return .live }
            return state["preview"] as? Int == number ? .ready : nil
        }
        switch fn {
        case "previewinput", "cutdirect", "activeinput", "quickplay", "cut", "fade", "merge", "wipe", "slide", "fly", "crosszoom", "zoom",
             "stinger1", "stinger2", "stinger3", "stinger4", "transition1", "transition2", "transition3", "transition4": return tally()
        case "fadetoblack", "ftb": return on("ftb") ? .live : nil
        case "startstoprecording", "startrecording": return on("recording") ? .live : nil
        case "startstopstreaming", "startstreaming": return on("streaming") ? (on("streamConnected") ? .live : .on) : nil
        case "startstopexternal", "startexternal": return on("external") ? .live : nil
        case "startstopmulticorder", "startmulticorder": return on("multiCorder") ? .live : nil
        case "fullscreen": return on("fullscreen") ? .on : nil
        case "replaystartrecording", "replaystartstoprecording": return on("replayRecording") ? .live : nil
        case "audio", "audioon": return input.map { !MacroState.isOn($0["muted"]) } == true ? .ready : nil
        case "audiooff": return input.map { MacroState.isOn($0["muted"]) } == true ? .live : nil
        case "play", "playpause": return input.map { MacroState.isOn($0["playing"]) } == true ? .ready : nil
        case "ptztrackstart", "ptztracktoggle": return input.map { MacroState.isOn($0["ptzTracking"]) } == true ? .on : nil
        case "videocuego":
            let p = Int(a.args["player"] ?? "") ?? 1
            let players = state["videoCuePlayers"] as? [[String: Any]] ?? []
            return players.contains { $0["player"] as? Int == p && ($0["live"] as? Int ?? 0) > 0 } ? .live : nil
        case "talentstart", "talentstartpause": return on("talent.running") ? .ready : nil
        case "talentblackout", "talentblackouton": return on("talent.blackout") ? .on : nil
        case "me2on", "me2onoff": return on("me2.on") ? .on : nil
        case "masterfadetoblack": return on("master.ftb") ? .live : nil
        case "scriptstart":
            let names = state["scriptsRunning"] as? [String] ?? []
            return names.contains { $0.caseInsensitiveCompare(a.args["value"] ?? "") == .orderedSame } ? .on : nil
        case "multilayoutscene":
            guard let v = a.args["value"], !v.isEmpty else { return nil }
            let all = state["multiLayouts"] as? [[String: Any]] ?? []
            guard let m = number.map({ n in all.first { $0["input"] as? Int == n } }) ?? all.first else { return nil }
            return (m["scene"] as? Int).map(String.init) == v || (m["sceneName"] as? String)?.caseInsensitiveCompare(v) == .orderedSame ? .on : nil
        default: break
        }
        // OverlayInput1–8, …In, …Zoom: on with this input (…Out / …Off: on with anything)
        if fn.hasPrefix("overlayinput"), let ch = fn.dropFirst(12).first.flatMap({ Int(String($0)) }) {
            let o = (state["overlays"] as? [[String: Any]])?.first { $0["channel"] as? Int == ch }
            guard let o, MacroState.isOn(o["on"]) else { return nil }
            return number == nil || o["input"] as? Int == number ? .live : nil
        }
        return nil
    }
}

/// What a key shows now.
struct MacroFace: Equatable {
    var text = "", color = "", textColor = "", symbol = "", image: Data? = nil, size = 0, lit = false

    init(_ k: MacroKey, _ state: [String: Any], now: Date = Date(), lookup: (String, String) -> String? = { _, _ in nil }) {
        let own = (k.press + k.hold).lazy.compactMap { $0.args["input"] }.first { !$0.isEmpty }
        var source = k.text
        color = k.color; textColor = k.textColor; symbol = k.symbol; image = k.image; size = k.size
        if let r = k.rules.first(where: { MacroState.holds($0, state) }) {      // own rules first: the first that holds
            color = r.color; lit = true
            if !r.text.isEmpty { source = r.text }
        } else if k.lamp, let l = k.press.first.flatMap({ MacroLamp.of($0, state) }) {
            color = l.rawValue; lit = true
        }
        if lit { textColor = "" }                                               // readable on the lamp's colour
        text = MacroText.expand(source, state, own: own, now: now, lookup: lookup)
    }
}

// MARK: - functions for the editor

/// The API function list (docs/api/functions.json, bundled): what the editor offers, with each function's parameters.
struct MacroFunction: Identifiable, Equatable {
    struct Arg: Equatable { var name: String; var type: String; var optional: Bool; var values: [String]; var format: String }
    var name: String, category: String, en: String, ko: String, args: [Arg]
    var id: String { name }

    static func load(_ data: Data) -> [MacroFunction] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list.flatMap { f -> [MacroFunction] in
            guard let name = f["name"] as? String, f["scope"] as? String == "all", f["section"] as? String != "Test hooks" else { return [] }
            let args = (f["args"] as? [[String: Any]] ?? []).map { a in
                Arg(name: a["name"] as? String ?? "Value", type: a["type"] as? String ?? "text", optional: a["optional"] as? Bool ?? false,
                    values: (a["values"] as? [Any] ?? []).map { "\($0)" }, format: a["format"] as? String ?? "")
            }
            let offered = MacroFunction.offered(name, args)
            return names(name).map {
                MacroFunction(name: $0, category: f["category"] as? String ?? "", en: f["en"] as? String ?? "", ko: f["ko"] as? String ?? "", args: offered)
            }
        }
    }

    /// The fields the editor offers. Read as written, a few entries of the list would send the wrong thing: "Channel=A|B" is
    /// listed as a Value (HongMix then took the channel selected in Replay, so a key for B moved A), and some lists hold a
    /// word that stands for something ("N", "path"). The Companion module does the same (functions.js).
    static func offered(_ name: String, _ args: [Arg]) -> [Arg] {
        func text(_ n: String, _ format: String, optional: Bool = false) -> Arg { Arg(name: n, type: "text", optional: optional, values: [], format: format) }
        let input = args.first { $0.type == "input" }
        switch name {
        case "PluginOff", "PluginOnOff":
            return [Arg(name: "Input", type: "input", optional: true, values: [], format: ""), text("Value", "[bus,]denoise|gate|eq|comp")]
        case "AddInput": return [text("Value", "Type|path")]
        case "SetTablePage": return (input.map { [$0] } ?? []) + [text("SelectedName", "table", optional: true), text("Value", "1, 2, … | Next | Previous")]
        case "GuestCallReturnVideo": return [text("Value", "program | preview | 1, 2, …")]
        case "ReplaySetSource":
            return [Arg(name: "Input", type: "input", optional: true, values: [], format: ""),
                    Arg(name: "Value", type: "enum", optional: false, values: ["1", "2", "3", "4"], format: "")]
        case "ReplayExportEvent": return [text("Selection", "1, 2, …"), text("Value", "horizontal | vertical | square", optional: true)]
        case "ScheduleAdd": return [text("Value", "HH:MM[:SS],Function[,Input[,Value]]"), text("SelectedName", "name", optional: true)]
        default: break
        }
        return args.map { a in
            guard a.format.hasPrefix("Channel=") else { return a }
            return Arg(name: "Channel", type: "enum", optional: false, values: a.format.dropFirst(8).split(separator: "|").map(String.init), format: "")
        }
    }
    /// A Replay Delay function that works on one channel: a key must name it. The API's default, the channel selected in
    /// Replay, is one the operator does not see on the key, and LIVE on the wrong table goes on air at once.
    static func needsChannel(_ function: String) -> Bool {
        let f = function.trimmingCharacters(in: .whitespaces).lowercased()
        return f.hasPrefix("replaydelay") && f != "replaydelayboth"
    }

    /// "OverlayInput1–8In" → 8 names, "Bus[A–G]Audio" → 7, "{Fade,Wipe}" → 2.
    static func names(_ s: String) -> [String] {
        func each(_ r: Range<String.Index>, _ v: [String]) -> [String] {
            v.flatMap { names(String(s[..<r.lowerBound]) + $0 + String(s[r.upperBound...])) }
        }
        if let r = s.range(of: #"\{[^{}]*\}"#, options: .regularExpression) {
            return each(r, s[r].dropFirst().dropLast().split(separator: ",", omittingEmptySubsequences: false).map(String.init))
        }
        if let r = s.range(of: #"\[[A-Z]–[A-Z]\]"#, options: .regularExpression) {
            let u = s[r].unicodeScalars.filter { ("A"..."Z").contains($0) }.map(\.value)
            return each(r, (u[0]...max(u[0], u[1])).map { String(UnicodeScalar(UInt8($0))) })
        }
        if let r = s.range(of: #"\d–\d"#, options: .regularExpression) {
            let d = s[r].compactMap { $0.wholeNumberValue }
            return each(r, (d[0]...max(d[0], d[1])).map(String.init))
        }
        return [s]
    }
}
