import Foundation

// Teleprompter: the script, one playback state for every view, display profiles and the control pairing.
// No UI or app types here, so tests/prompter compiles it alone.
//
// Every view (the native inputs, the operator preview, browsers) is synced on a place in the TEXT: a block and a
// character in it. Each view lays the text out for its own width and puts that character on its reading line,
// so a phone and a 4K glass show the same words even when the lines break differently. Never a pixel offset.

struct PrompterBlock: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var text: String
}

struct PrompterScript: Codable, Equatable {
    var blocks: [PrompterBlock] = [] { didSet { charsPerWord = Self.average(blocks) } }
    /// Average characters per word (with its space): turns words per minute into characters per second. Kept
    /// here, not counted on each read: playback reads it 60 times a second per view.
    private(set) var charsPerWord = 6.0
    /// The block for text before the first heading of a paste (translated by the app).
    static var openingName = "Opening"

    init(blocks: [PrompterBlock] = []) { self.blocks = blocks; charsPerWord = Self.average(blocks) }
    private enum CodingKeys: String, CodingKey { case blocks }
    init(from decoder: Decoder) throws {
        blocks = (try? decoder.container(keyedBy: CodingKeys.self).decode([PrompterBlock].self, forKey: .blocks)) ?? []
        charsPerWord = Self.average(blocks)
    }
    private static func average(_ blocks: [PrompterBlock]) -> Double {
        let chars = blocks.reduce(0) { $0 + $1.text.utf16.count }
        let words = blocks.reduce(0) { $0 + $1.text.split(whereSeparator: { $0.isWhitespace }).count }
        return words == 0 ? 6 : Double(chars) / Double(words)
    }

    /// The operator's draft applied on a script that may have changed elsewhere (the browser) since the draft
    /// started from `base`: blocks the operator changed, added or deleted win; the others keep their current
    /// version (a block deleted elsewhere stays deleted); blocks added elsewhere stay, at the end.
    static func merge(draft: PrompterScript, base: PrompterScript, current: PrompterScript) -> PrompterScript {
        let was = Dictionary(base.blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Dictionary(current.blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [PrompterBlock] = []
        for d in draft.blocks {
            if was[d.id] == d { if let c = now[d.id] { out.append(c) } }   // untouched here: the current version
            else { out.append(d) }                                          // changed or new here
        }
        let have = Set(out.map(\.id))
        out += current.blocks.filter { was[$0.id] == nil && !have.contains($0.id) }
        return PrompterScript(blocks: out)
    }

    /// Blocks the operator AND somebody else changed since the draft started from `base`, in different ways (a
    /// delete counts as a change). `merge` would silently take the draft's; these are asked about first.
    static func conflicts(draft: PrompterScript, base: PrompterScript, current: PrompterScript) -> [PrompterConflict] {
        let was = Dictionary(base.blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let mine = Dictionary(draft.blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Dictionary(current.blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = draft.blocks.map(\.id) + base.blocks.map(\.id).filter { mine[$0] == nil }
        return ids.compactMap { id in
            guard let w = was[id], mine[id] != w, now[id] != w, mine[id] != now[id] else { return nil }
            return PrompterConflict(id: id, mine: mine[id], theirs: now[id])
        }
    }

    enum Choice { case mine, theirs, both }

    /// The operator's answer to one conflict, written into draft and base so that `merge` then does it.
    static func resolve(_ c: PrompterConflict, _ choice: Choice, draft: inout PrompterScript, base: inout PrompterScript, mineSuffix: String) {
        // the main Mac's text is now seen: it becomes the base
        if let i = base.index(of: c.id) {
            if let t = c.theirs { base.blocks[i] = t } else { base.blocks.remove(at: i) }
        }
        func takeTheirs() {
            let i = draft.index(of: c.id)
            guard let t = c.theirs else { if let i { draft.blocks.remove(at: i) }; return }
            if let i { draft.blocks[i] = t } else { draft.blocks.append(t) }
        }
        switch choice {
        case .mine: break
        case .theirs: takeTheirs()
        case .both:
            guard let t = c.theirs, var m = c.mine else {       // only one text is left: keep that one
                if c.mine == nil { takeTheirs() }
                return
            }
            m.id = UUID(); m.name += mineSuffix
            if let i = draft.index(of: c.id) { draft.blocks[i] = t; draft.blocks.insert(m, at: i + 1) }
        }
    }

    var totalChars: Int { blocks.reduce(0) { $0 + $1.text.utf16.count } }

    func index(of id: UUID) -> Int? { blocks.firstIndex { $0.id == id } }

    /// Characters before the start of block `i`.
    func start(of i: Int) -> Int { blocks.prefix(i).reduce(0) { $0 + $1.text.utf16.count } }

    /// A place as characters from the start of the script.
    func global(_ p: PrompterPos) -> Double {
        guard let i = index(of: p.block) else { return 0 }
        return Double(start(of: i)) + min(max(0, p.char), Double(blocks[i].text.utf16.count))
    }

    /// Characters from the start → a place (clamped to the script). nil for an empty script.
    func pos(global g: Double) -> PrompterPos? {
        guard !blocks.isEmpty else { return nil }
        var rest = max(0, g)
        for (k, b) in blocks.enumerated() {
            let n = Double(b.text.utf16.count)
            // a place exactly at a block's end belongs to the next block's start (its first word on the line)
            if rest < n || k == blocks.count - 1 { return PrompterPos(block: b.id, char: min(rest, n)) }
            rest -= n
        }
        return nil
    }

    /// A pasted script: a line "# Name" starts a block; text before the first heading becomes "Opening".
    static func parse(_ text: String) -> PrompterScript {
        var blocks: [PrompterBlock] = []
        var name: String? = nil, lines: [String] = []
        func flush() {
            let t = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if name != nil || !t.isEmpty { blocks.append(PrompterBlock(name: name ?? Self.openingName, text: t)) }
            lines = []
        }
        for l in text.components(separatedBy: .newlines) {
            if l.hasPrefix("#") {
                flush()
                name = String(l.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
            } else { lines.append(l) }
        }
        flush()
        return PrompterScript(blocks: blocks)
    }

    /// Blocks with the same name as one in `old` keep its id (first unused match), so an edit of the whole
    /// script keeps the reading place in its block even when blocks are added, removed or moved.
    func keepingIDs(of old: PrompterScript) -> PrompterScript {
        var s = self, used = Set<UUID>()
        for k in s.blocks.indices {
            if let o = old.blocks.first(where: { $0.name == s.blocks[k].name && !used.contains($0.id) }) {
                s.blocks[k].id = o.id; used.insert(o.id)
            }
        }
        return s
    }

    /// The whole script as text with "# Name" headings (parse reads it back).
    var text: String { blocks.map { "# \($0.name)\n\($0.text)" }.joined(separator: "\n\n") }

    func replacing(_ id: UUID, text: String) -> PrompterScript {
        var s = self
        if let i = index(of: id) { s.blocks[i].text = text }
        return s
    }
}

struct PrompterConflict: Codable, Equatable {
    var id: UUID
    var mine: PrompterBlock?        // nil: deleted here
    var theirs: PrompterBlock?      // nil: deleted on the main Mac
}

struct PrompterPos: Codable, Equatable {
    var block: UUID
    var char: Double
}

/// The one playback state (owned by HongMix on the control Mac). `anchor` is the place at time `since`;
/// while playing the place moves on at the speed, so nothing has to tick to keep it.
struct PrompterPlayback: Equatable {
    var anchor: PrompterPos?
    var since: Double = 0
    var wpm: Double = 140
    private(set) var playing = false
    private(set) var black = false

    static let wpmRange: ClosedRange<Double> = 40...400

    /// The main Mac's state, `since` already on this Mac's clock (3.0.8 Mac link).
    init(anchor: PrompterPos?, since: Double, wpm: Double, playing: Bool, black: Bool) {
        self.anchor = anchor; self.since = since; self.wpm = wpm; self.playing = playing; self.black = black
    }

    init(script: PrompterScript) {
        anchor = script.blocks.first.map { PrompterPos(block: $0.id, char: 0) }
    }

    func cps(_ s: PrompterScript) -> Double { wpm / 60 * s.charsPerWord }

    /// Where the reading line is at time `t`.
    func pos(_ s: PrompterScript, at t: Double) -> PrompterPos {
        guard let a = anchor, s.index(of: a.block) != nil else {
            return s.pos(global: 0) ?? PrompterPos(block: UUID(), char: 0)
        }
        let g = s.global(a) + (playing ? cps(s) * max(0, t - since) : 0)
        return s.pos(global: g) ?? a
    }

    /// Fix the place at `t` (before anything that changes speed, state or script).
    private mutating func settle(_ s: PrompterScript, at t: Double) {
        anchor = pos(s, at: t); since = t
    }

    mutating func play(at t: Double) {
        guard !playing else { return }
        since = t; playing = true; black = false
    }
    mutating func pause(_ s: PrompterScript, at t: Double) {
        guard playing else { return }
        settle(s, at: t); playing = false
    }
    mutating func toggle(_ s: PrompterScript, at t: Double) { playing ? pause(s, at: t) : play(at: t) }

    mutating func setWPM(_ w: Double, _ s: PrompterScript, at t: Double) {
        settle(s, at: t)
        wpm = min(max(w, Self.wpmRange.lowerBound), Self.wpmRange.upperBound)
    }

    mutating func jump(to block: UUID, _ s: PrompterScript, at t: Double) {
        guard s.index(of: block) != nil else { return }
        anchor = PrompterPos(block: block, char: 0); since = t
    }
    mutating func nextBlock(_ s: PrompterScript, at t: Double) {
        guard let i = s.index(of: pos(s, at: t).block), i + 1 < s.blocks.count else { return }
        jump(to: s.blocks[i + 1].id, s, at: t)
    }
    /// The start of this block; at (or just past) its start: the block before.
    mutating func previousBlock(_ s: PrompterScript, at t: Double) {
        let p = pos(s, at: t)
        guard let i = s.index(of: p.block) else { return }
        jump(to: s.blocks[p.char > 20 || i == 0 ? i : i - 1].id, s, at: t)
    }
    /// Manual scrolling and "one line back": by characters (the layout knows how many make a line).
    mutating func scroll(by chars: Double, _ s: PrompterScript, at t: Double) {
        let g = s.global(pos(s, at: t)) + chars
        anchor = s.pos(global: min(max(0, g), Double(s.totalChars))) ?? anchor; since = t
    }
    mutating func back(chars: Double, _ s: PrompterScript, at t: Double) { scroll(by: -abs(chars), s, at: t) }

    /// Black hides the picture on the outputs (the operator still sees the place) and pauses; off again: paused.
    mutating func setBlack(_ on: Bool, _ s: PrompterScript, at t: Double) {
        if on { pause(s, at: t) }
        black = on
    }

    /// The script changed from `old` to `new` (an applied edit): the same words stay on the reading line.
    /// A change after the line, or in another block, moves nothing; text added or removed before the line in the
    /// same block shifts the place by that much; a deleted block → the start of the block that followed it.
    mutating func apply(from old: PrompterScript, to new: PrompterScript, at t: Double) {
        let p = pos(old, at: t)
        since = t
        guard let oi = old.index(of: p.block) else { anchor = new.pos(global: 0); return }
        guard let ni = new.index(of: p.block) else {
            // the block being read is gone: the next block that still exists, else the start
            // the next block that still exists; else the block now at the same place in the order
            let next = old.blocks[(oi + 1)...].first { new.index(of: $0.id) != nil }
            let same = new.blocks.isEmpty ? nil : new.blocks[min(oi, new.blocks.count - 1)]
            anchor = (next ?? same).map { PrompterPos(block: $0.id, char: 0) }
            return
        }
        let a = Array(old.blocks[oi].text.utf16), b = Array(new.blocks[ni].text.utf16)
        var prefix = 0
        while prefix < min(a.count, b.count) && a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < min(a.count, b.count) - prefix && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        var c = p.char
        if c <= Double(prefix) {
            // the change is after the line: nothing moves
        } else if c >= Double(a.count - suffix) {
            c += Double(b.count - a.count)              // the change is before the line: the same words keep it
        } else {
            c = Double(prefix)                          // the line was inside the changed text: its start
        }
        anchor = PrompterPos(block: p.block, char: min(max(0, c), Double(b.count)))
    }

    /// What views get: the place now, the speed in characters per second and the states.
    func wire(_ s: PrompterScript, version: Int, now: Double) -> PrompterWire {
        let p = pos(s, at: now)
        return PrompterWire(v: version, b: p.block.uuidString, c: p.char, cps: cps(s), p: playing, k: black, wpm: wpm)
    }
}

/// The state sent to the browser views (JSON): script version, block, character, characters per second,
/// playing, black. A view moves on by itself at `cps` while `p` and corrects at every update.
struct PrompterWire: Codable, Equatable {
    var v: Int
    var b: String
    var c: Double
    var cps: Double
    var p: Bool
    var k: Bool
    var wpm: Double
}

/// Titles between the lines: a line that is only "[…]" (e.g. "[Instart Video (2:31)]") is a cue for the
/// presenter, drawn in the profile's title colour. Shown as "▶…" with the brackets replaced one for one, so
/// every view keeps the same character positions (sync is by character). Offsets are UTF-16.
enum PrompterCue {
    static func ranges(_ text: String) -> [Range<Int>] {
        var out: [Range<Int>] = [], start = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let n = line.utf16.count
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.count >= 2, t.hasPrefix("["), t.hasSuffix("]") { out.append(start..<(start + n)) }
            start += n + 1
        }
        return out
    }

    static func display(_ text: String) -> String {
        var u = Array(text.utf16)
        for r in ranges(text) {
            guard let o = r.first(where: { u[$0] == 0x5B }), let c = r.last(where: { u[$0] == 0x5D }) else { continue }
            u[o] = 0x25B6; u[c] = 0x20          // "[" → "▶", "]" → " "
        }
        return String(utf16CodeUnits: u, count: u.count)
    }
}

/// How one view shows the script (the glass, the control preview, a tablet). Saved with the production.
struct PrompterProfile: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var mirrorH = false
    var mirrorV = false
    /// Shift of the whole picture (fraction of the width / height), scale and rotation (degrees).
    var x = 0.0
    var y = 0.0
    var scale = 1.0
    var rotation = 0.0
    /// Text size as a fraction of the picture height, line spacing (× the size), text width (fraction of the
    /// width) and the margin above and below (fraction of the height).
    var fontSize = 0.075
    var lineSpacing = 1.3
    var width = 0.8
    var margin = 0.05
    var fg = "#FFFFFF"
    var bg = "#000000"
    /// Title lines "[…]" (PrompterCue)
    var cueColor = "#FFD60A"
    /// Browser views: the picture's width / height (letterboxed, so a browser shows the same lines as the
    /// screens); 0 = fill the browser window.
    var aspect = 16.0 / 9.0
    /// Where the reading line is (fraction of the height from the top), and whether it shows as a line / side marks.
    var readLine = 0.33
    var showLine = false
    var showMarks = true
    /// LEFT / RIGHT test picture for setting up the glass.
    var testPattern = false

    init(name: String, mirrorH: Bool = false) { self.name = name; self.mirrorH = mirrorH }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PrompterProfile(name: "")
        id = c.pv(.id, d.id); name = c.pv(.name, d.name)
        mirrorH = c.pv(.mirrorH, d.mirrorH); mirrorV = c.pv(.mirrorV, d.mirrorV)
        x = c.pv(.x, d.x); y = c.pv(.y, d.y); scale = c.pv(.scale, d.scale); rotation = c.pv(.rotation, d.rotation)
        fontSize = c.pv(.fontSize, d.fontSize); lineSpacing = c.pv(.lineSpacing, d.lineSpacing)
        width = c.pv(.width, d.width); margin = c.pv(.margin, d.margin)
        fg = c.pv(.fg, d.fg); bg = c.pv(.bg, d.bg); cueColor = c.pv(.cueColor, d.cueColor); aspect = c.pv(.aspect, d.aspect)
        readLine = c.pv(.readLine, d.readLine); showLine = c.pv(.showLine, d.showLine); showMarks = c.pv(.showMarks, d.showMarks)
        testPattern = c.pv(.testPattern, d.testPattern)
    }

    /// A new production's profiles: the mirrored glass and the straight control view.
    /// Names of the two standard profiles (translated by the app; this file has no L()).
    static var names = (glass: "Glass", control: "Control")
    static var standard: [PrompterProfile] { [PrompterProfile(name: names.glass, mirrorH: true), PrompterProfile(name: names.control)] }
}

/// The teleprompter part of a production file. Opening it: paused at the start.
struct PrompterDoc: Codable, Equatable {
    var script = PrompterScript()
    var wpm: Double = 140
    var profiles: [PrompterProfile] = PrompterProfile.standard

    init(script: PrompterScript = PrompterScript(), wpm: Double = 140) { self.script = script; self.wpm = wpm }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        script = c.pv(.script, PrompterScript())
        wpm = c.pv(.wpm, 140)
        profiles = c.pv(.profiles, PrompterProfile.standard)
        if profiles.isEmpty { profiles = PrompterProfile.standard }
    }
}

/// Control from a browser: an 8-digit PIN shown in HongMix pairs one browser; one controller at a time
/// (a new pairing replaces it); the operator in HongMix takes over at once. Wrong PINs: 5 a minute per device,
/// and `totalTries` a minute from all devices together (after 3.0.2).
struct PrompterPairing {
    private(set) var pin: String
    private(set) var session: String?
    /// Wrong tries per client (its IP): another device on the LAN must not lock the operator's tablet out.
    private var fails: [String: [Double]] = [:]

    init(pin: String = PrompterPairing.newPin()) { self.pin = pin }

    static let digits = 8, totalTries = 60
    static func newPin() -> String { String(format: "%08d", Int.random(in: 0...99_999_999)) }
    /// "12345678" → "1234 5678", easier to read out and type.
    static func shown(_ pin: String) -> String { pin.count == digits ? pin.prefix(4) + " " + pin.suffix(4) : pin }

    private var paired: Set<String> = []        // devices that paired before (this launch)
    /// Too many wrong PINs (as of the last try): this device has to wait for the rest of the minute.
    func waits(_ client: String) -> Bool {
        if fails[client, default: []].count >= 5 { return true }
        return !paired.contains(client) && client != "127.0.0.1" && client != "::1"
            && fails.values.reduce(0, { $0 + $1.count }) >= Self.totalTries
    }

    /// The session key for the browser, or nil (wrong PIN, or too many wrong ones from `client` in the last minute).
    mutating func pair(pin tried: String, now: Double, client: String = "") -> String? {
        fails = fails.compactMapValues { t in let r = t.filter { now - $0 < 60 }; return r.isEmpty ? nil : r }
        // five wrong in the last minute from this client: no PIN is tried for the rest of it. All clients together: 60,
        // so many addresses don't help (8 digits at 60 a minute: 0.1 % in a whole day). The PIN is not changed on
        // wrong tries: one device could keep changing it forever.
        // This Mac and a device that paired before are not held up by what others try.
        if waits(client) { return nil }
        let tried = tried.filter { $0 != " " && $0 != "-" }         // typed as it is shown: "1234 5678"
        guard TalentAccess.keyMatches(tried, token: pin) else {
            fails[client, default: []].append(now)
            return nil
        }
        let s = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        session = s
        fails[client] = nil
        if paired.count >= 64 { paired.removeAll() }
        paired.insert(client)
        rotate()        // used up: nobody takes the control over with the PIN that was on screen
        return s
    }

    func allows(_ s: String?) -> Bool { session.map { TalentAccess.keyMatches(s, token: $0) } ?? false }

    /// The operator takes the control back: the browser's session ends and the PIN changes.
    mutating func takeOver() { session = nil; rotate() }
    private mutating func rotate() {
        var p = Self.newPin()
        while p == pin { p = Self.newPin() }
        pin = p
    }
}

extension KeyedDecodingContainer {
    fileprivate func pv<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }
}
