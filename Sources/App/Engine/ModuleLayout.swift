import Foundation

/// Modules: compact control columns between the inputs and the audio mixer in the main window (Video Cue,
/// Talent Cue, scoreboard, replay, PTZ). The layout is saved in the project; "make this my default" stores it for
/// new projects. Pure (no UI), so tests/modules runs it standalone.

enum ModuleKind: String, Codable, CaseIterable, Identifiable {
    case audioMixer, videoCue, talentCue, scoreboard, replay, ptz, prompter, audioPlayer, macros
    var id: String { rawValue }

    var title: String {
        switch self {
        case .audioMixer: return "Audio Mixer"
        case .videoCue: return "Video Cue"
        case .talentCue: return "Talent Cue"
        case .scoreboard: return "Scoreboard"
        case .replay: return "Replay"
        case .ptz: return "PTZ"
        case .prompter: return "Teleprompter"
        case .audioPlayer: return "Audio Player"
        case .macros: return "Macro Panel"
        }
    }

    var symbol: String {
        switch self {
        case .audioMixer: return "slider.vertical.3"
        case .videoCue: return "play.rectangle.on.rectangle"
        case .talentCue: return "text.bubble"
        case .scoreboard: return "sportscourt"
        case .replay: return "gobackward"
        case .ptz: return "video.circle"
        case .prompter: return "text.alignleft"
        case .audioPlayer: return "music.note.list"
        case .macros: return "square.grid.3x3.fill"
        }
    }

    /// These can be added more than once (two matches, two cameras, two macro pages).
    var allowsSeveral: Bool { self == .scoreboard || self == .ptz || self == .macros }

    /// Narrowest width the module still works at, and its width when added.
    var minWidth: Double {
        switch self {
        case .audioMixer: return 250
        case .videoCue: return 250
        case .talentCue: return 240
        case .scoreboard: return 250
        case .replay: return 300
        case .ptz: return 220
        case .prompter: return 240
        case .audioPlayer: return 250
        case .macros: return 180
        }
    }

    var defaultWidth: Double {
        switch self {
        case .audioMixer: return 360
        case .videoCue: return 320
        case .talentCue: return 300
        case .scoreboard: return 320
        case .replay: return 380
        case .ptz: return 260
        case .prompter: return 300
        case .audioPlayer: return 300
        case .macros: return 340
        }
    }

    /// Built so far (the others follow; the menu shows only these).
    var available: Bool { true }
}

struct ModuleConfig: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: ModuleKind
    var width: Double
    /// The input a module controls (scoreboard: its title; PTZ: its camera). nil = choose / follow Preview.
    var target: UUID? = nil
    /// Audio mixer: just wide enough for its strips (until its divider is dragged; double-click returns to this).
    var auto = false
    /// Module settings (scoreboard: "steps" = "1" or "1,2,3").
    var options: [String: String] = [:]

    init(kind: ModuleKind) {
        self.kind = kind
        width = kind.defaultWidth
        auto = kind == .audioMixer
    }

    private enum K: String, CodingKey { case id, kind, width, target, auto, options }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        kind = try c.decode(ModuleKind.self, forKey: .kind)       // an unknown kind (newer build) drops the module
        width = max(kind.minWidth, (try? c.decode(Double.self, forKey: .width)) ?? kind.defaultWidth)
        target = try? c.decode(UUID.self, forKey: .target)
        auto = (try? c.decode(Bool.self, forKey: .auto)) ?? false
        options = (try? c.decode([String: String].self, forKey: .options)) ?? [:]
    }
}

/// The modules layout is opt-in (Settings › General), off by default: the main window then stays exactly as before
/// (inputs | docked audio mixer, MixerDock).
enum ModulesLayout {
    static let key = "modulesLayout"
    static var on: Bool { UserDefaults.standard.bool(forKey: key) }
}

/// The bottom row: module columns left to right after the inputs. The audio mixer is one of them (on by default).
struct BottomLayout: Codable, Equatable {
    var modules: [ModuleConfig] = []
    /// Where a closed once-only module was (not saved): it comes back there, at its width.
    private var closed: [ModuleKind: (index: Int, config: ModuleConfig)] = [:]

    static func == (a: BottomLayout, b: BottomLayout) -> Bool { a.modules == b.modules }

    /// New projects and projects from before modules: just the audio mixer, as before.
    static var standard: BottomLayout { var l = BottomLayout(); l.add(.audioMixer); return l }

    private enum K: String, CodingKey { case v, modules, mixerWidth }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        // modules one by one, so one this build doesn't know doesn't lose the rest
        var list = try? c.nestedUnkeyedContainer(forKey: .modules)
        var out: [ModuleConfig] = []
        while var l = list, !l.isAtEnd {
            if let m = try? l.decode(ModuleConfig.self) { out.append(m) } else { _ = try? l.decode(Skip.self) }
            list = l
        }
        modules = out
        // first format (30-11-2026, before the mixer was a module): the mixer sat after the modules
        if (try? c.decode(Int.self, forKey: .v)) == nil, !modules.contains(where: { $0.kind == .audioMixer }) {
            var m = ModuleConfig(kind: .audioMixer)
            if let w = try? c.decode(Double.self, forKey: .mixerWidth) { m.width = max(m.kind.minWidth, w); m.auto = false }
            modules.append(m)
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(2, forKey: .v)
        try c.encode(modules, forKey: .modules)
    }
    private struct Skip: Decodable {}

    var mixer: ModuleConfig? { modules.first { $0.kind == .audioMixer } }

    /// What goes into the project file. A mixer popped out into its own window is not in `modules` while the
    /// window is open, but it belongs in the row: saved without it, the mixer was gone on the next launch.
    func forSaving(mixerPoppedOut: Bool) -> BottomLayout {
        guard mixerPoppedOut, mixer == nil else { return self }
        var l = self
        l.add(.audioMixer)          // back at the place it was popped out from
        return l
    }

    mutating func toggle(_ k: ModuleKind) {
        if let m = modules.last(where: { $0.kind == k }) { remove(m.id) } else { add(k) }
    }

    mutating func update(_ id: UUID, _ change: (inout ModuleConfig) -> Void) {
        if let i = modules.firstIndex(where: { $0.id == id }) { change(&modules[i]) }
    }

    func canAdd(_ k: ModuleKind) -> Bool { k.allowsSeveral || !modules.contains { $0.kind == k } }

    mutating func add(_ k: ModuleKind) {
        guard canAdd(k) else { return }
        if let back = closed.removeValue(forKey: k) {
            modules.insert(back.config, at: min(back.index, modules.count))
        } else {
            modules.append(ModuleConfig(kind: k))
        }
    }

    mutating func remove(_ id: UUID) {
        guard let i = modules.firstIndex(where: { $0.id == id }) else { return }
        let m = modules.remove(at: i)
        if !m.kind.allowsSeveral { closed[m.kind] = (i, m) }
    }

    /// Moves a module one place left (-1) or right (+1).
    mutating func move(_ id: UUID, by d: Int) {
        guard let i = modules.firstIndex(where: { $0.id == id }) else { return }
        let j = i + d
        guard modules.indices.contains(j) else { return }
        modules.swapAt(i, j)
    }

    // MARK: Default for new projects (UserDefaults)

    static let defaultsKey = "moduleDefaultLayout"

    static func savedDefault(_ d: UserDefaults = .standard) -> BottomLayout {
        guard let data = d.data(forKey: defaultsKey), var l = try? JSONDecoder().decode(BottomLayout.self, from: data) else {
            return .standard
        }
        l.modules = l.modules.map { var m = $0; m.target = nil; m.id = UUID(); return m }   // targets belong to a project
        return l
    }

    func saveAsDefault(_ d: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Self.defaultsKey) }
    }
}

/// Widths of the bottom row. The inputs take what is left; when that falls below their minimum, the modules
/// shrink (towards their minimum, evenly), then the ones that shrink last (the audio mixer), and what still doesn't
/// fit scrolls sideways (contentWidth > total).
struct BottomRowWidths: Equatable {
    var inputs: Double
    var modules: [Double]
    var contentWidth: Double

    static let divider = 7.0

    struct Column { var want: Double; var min: Double; var last = false }

    static func solve(total: Double, inputsMin: Double, modules: [Column], inputsFixed: Double? = nil) -> BottomRowWidths {
        let dividers = Double(modules.count) * divider
        var mods = modules.map { max($0.min, $0.want) }
        let inputsWant = inputsFixed ?? inputsMin
        func rest() -> Double { total - dividers - mods.reduce(0, +) }

        var short = inputsWant - rest()
        for lastRound in [false, true] where short > 0.001 {
            // these columns give up room, evenly, each down to its minimum
            var room = modules.indices.map { modules[$0].last == lastRound ? mods[$0] - modules[$0].min : 0 }
            while short > 0.001, room.contains(where: { $0 > 0.001 }) {
                let open = room.indices.filter { room[$0] > 0.001 }
                let share = short / Double(open.count)
                for i in open {
                    let take = min(share, room[i])
                    mods[i] -= take; room[i] -= take; short -= take
                }
            }
        }
        // inputs: everything left (a fixed width when docked left, the rest becomes empty room)
        let left = rest()
        let inputs = inputsFixed.map { min(max($0, inputsMin), max(inputsMin, left)) } ?? max(inputsMin, left)
        let content = inputs + mods.reduce(0, +) + dividers
        return BottomRowWidths(inputs: inputs, modules: mods, contentWidth: max(total, content))
    }
}

/// Scoreboard module arithmetic (pure): scores and periods are whole numbers in title text fields.
enum ScoreMath {
    /// "7" + 3 → "10"; never below 0; text that is not a number counts as 0.
    static func add(_ text: String, _ d: Int) -> String {
        let v = Int(text.trimmingCharacters(in: .whitespaces)) ?? 0
        let (s, over) = v.addingReportingOverflow(d)       // a huge API value can't trap
        return String(over ? (d > 0 ? Int.max : 0) : max(0, s))
    }

    /// "1,2,3" → [1, 2, 3]; empty or nonsense → [1]. At most 4 buttons.
    static func steps(_ s: String?) -> [Int] {
        let v = (s ?? "").split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { $0 > 0 }
        return v.isEmpty ? [1] : Array(v.prefix(4))
    }

    /// "10:00" / "10" (minutes) / "1:30:00" → seconds; nil when not a time.
    static func seconds(_ s: String) -> Double? {
        let p = s.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard !p.isEmpty, p.allSatisfy({ $0 != nil && $0! >= 0 && $0! < 100_000 }) else { return nil }
        let n = p.map { $0! }
        switch n.count {
        case 1: return Double(n[0] * 60)
        case 2: return Double(n[0] * 60 + n[1])
        case 3: return Double(n[0] * 3600 + n[1] * 60 + n[2])
        default: return nil
        }
    }
}
