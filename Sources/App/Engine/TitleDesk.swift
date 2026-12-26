import Foundation
import CoreGraphics

// Title Desk: the operator's titles on one screen. 2.9.6 (승훈): one section per **title input** of the project
// (no user-made categories). A section's cards are that input's pages: the same design with other text, or one card
// per data row. Each section keys on one overlay channel (a downstream key); text edited in the desk stays in the
// card until TAKE. Pure model + rules (tests/titledesk); the engine glue is TitleDeskEngine, the window TitleDeskWindow.
// Based on PR #126 by otiumvisuals.

/// One page of a title input: the text for its fields (field id → text).
struct TitleDeskCard: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var title: UUID      // always the section's title input (kept on the card for the engine's lookups)
    var titleName = ""   // the title input's name when saved: an imported desk finds its titles by it
    var values: [String: String] = [:]
    /// Data cards: the row of the section's data source (0 = first row after the header); nil = an ordinary card.
    var row: Int?
    /// Data cards: linked fields typed by hand (their text wins over the data).
    var typed: Set<String> = []
    /// Taken out by itself at the next cut on Program (default for AR sections).
    var outOnCut = false
    /// Seconds on air, then out by itself (0 = until OUT).
    var holdSeconds = 0.0

    init(name: String, title: UUID, values: [String: String] = [:]) {
        self.name = name; self.title = title; self.values = values
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        title = (try? c.decode(UUID.self, forKey: .title)) ?? UUID()
        titleName = (try? c.decode(String.self, forKey: .titleName)) ?? ""
        values = (try? c.decode([String: String].self, forKey: .values)) ?? [:]
        row = try? c.decode(Int.self, forKey: .row)
        typed = (try? c.decode(Set<String>.self, forKey: .typed)) ?? []
        outOnCut = (try? c.decode(Bool.self, forKey: .outOnCut)) ?? false
        holdSeconds = max(0, (try? c.decode(Double.self, forKey: .holdSeconds)) ?? 0)
    }
}

/// AR (experimental, a property of the title input): its pages follow a person / horse / car in a camera.
/// camera nil = whatever is on Program at TAKE.
struct TitleDeskAR: Codable, Equatable {
    var camera: UUID?
    var anchor = "above"          // ARAnchor raw value
    var gap = 0.02

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        camera = try? c.decode(UUID.self, forKey: .camera)
        anchor = (try? c.decode(String.self, forKey: .anchor)) ?? "above"
        gap = (try? c.decode(Double.self, forKey: .gap)) ?? 0.02
    }
}

/// A title field filled from a data column (by its header name, so a re-ordered sheet still fits).
struct TitleDeskColumn: Codable, Equatable {
    var field: String
    var column: String
}

/// A section's data link: a Data Source (by name) and which column fills which field.
struct TitleDeskData: Codable, Equatable {
    var source: String
    var columns: [TitleDeskColumn] = []
}

/// One title input on the desk: its pages and the overlay channel (1…8) they go on.
struct TitleDeskGroup: Codable, Equatable, Identifiable {
    var id = UUID()
    var title: UUID
    var titleName = ""
    var overlay: Int = 1
    var cards: [TitleDeskCard] = []
    var data: TitleDeskData?
    /// On/off button (a scoreboard, a logo bug): each card switches itself in and out, NEXT is not used.
    var toggle = false
    /// Experimental: AR follow for this title input.
    var ar: TitleDeskAR?

    init(title: UUID, titleName: String = "", overlay: Int = 1, cards: [TitleDeskCard] = []) {
        self.title = title; self.titleName = titleName; self.overlay = overlay; self.cards = cards
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        title = (try? c.decode(UUID.self, forKey: .title)) ?? UUID()
        titleName = (try? c.decode(String.self, forKey: .titleName)) ?? ""
        let o = (try? c.decode(Int.self, forKey: .overlay)) ?? 1
        overlay = (1...8).contains(o) ? o : 1
        cards = (try? c.decode([TitleDeskCard].self, forKey: .cards)) ?? []
        data = try? c.decode(TitleDeskData.self, forKey: .data)
        toggle = (try? c.decode(Bool.self, forKey: .toggle)) ?? false
        ar = try? c.decode(TitleDeskAR.self, forKey: .ar)
    }

    func card(after id: UUID) -> UUID? {
        guard let k = cards.firstIndex(where: { $0.id == id }), k + 1 < cards.count else { return nil }
        return cards[k + 1].id
    }

    func card(before id: UUID) -> UUID? {
        guard let k = cards.firstIndex(where: { $0.id == id }), k > 0 else { return nil }
        return cards[k - 1].id
    }
}

/// The whole desk: saved in the project, and exported / imported as a `.hmrundown` file.
struct TitleDeskDoc: Codable, Equatable {
    var groups: [TitleDeskGroup] = []

    init(groups: [TitleDeskGroup] = []) { self.groups = groups }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        groups = (try? c.decode([TitleDeskGroup].self, forKey: .groups)) ?? []
    }
}

/// What an overlay channel shows now (from the engine, the only truth about on air).
struct TitleDeskChannel: Equatable {
    var input: UUID?
    var on: Bool
}

/// A title input of the project, as the desk needs it.
struct TitleDeskTitle: Equatable {
    var id: UUID
    var name: String
    var texts: [String: String]
}

enum TitleDeskPlan {
    enum Take: Equatable {
        case nothing      // already on air as it is
        case writeAndIn   // channel off: write the text, key in
        case outThenIn    // something is on air there: key it out first, then write and key in
    }

    /// TAKE `card` on `channel`. `current`: the title input's field texts now. Text is never changed while on air.
    static func take(_ card: TitleDeskCard, channel: TitleDeskChannel, current: [String: String]) -> Take {
        guard channel.on else { return .writeAndIn }
        return isOnAir(card, channel: channel, current: current) ? .nothing : .outThenIn
    }

    /// The card is on air: its title is keyed on the channel and shows the card's text.
    static func isOnAir(_ card: TitleDeskCard, channel: TitleDeskChannel, current: [String: String]) -> Bool {
        channel.on && channel.input == card.title && card.values.allSatisfy { current[$0.key] == $0.value }
    }

    /// The title's field texts with the card's text written in (fields the title doesn't have are skipped).
    static func merged(_ values: [String: String], into doc: [String: String]) -> [String: String] {
        var out = doc
        for (k, v) in values where doc[k] != nil { out[k] = v }
        return out
    }

    /// The first overlay (1…8) that no other section uses and that has nothing assigned in the engine
    /// (`busy`); else the first no section uses; else 1.
    static func freeOverlay(used: Set<Int>, busy: Set<Int>, count: Int = 8) -> Int {
        (1...count).first { !used.contains($0) && !busy.contains($0) } ?? (1...count).first { !used.contains($0) } ?? 1
    }

    /// The desk in step with the project's title inputs: one section per title input, in input order. A section
    /// is found by id, else (an imported desk) by name. A new section gets the first free overlay and one card with
    /// the title's text now. Sections of titles that are gone are dropped. AR cameras that are gone follow Program.
    static func synced(_ desk: TitleDeskDoc, titles: [TitleDeskTitle], inputs: Set<UUID>, busy: Set<Int>) -> TitleDeskDoc {
        var left = desk.groups
        var out: [TitleDeskGroup] = []
        let here = Set(titles.map(\.id))
        for t in titles {
            var g: TitleDeskGroup
            // by id; else (an imported desk) a section whose title isn't in this project, by the title's name
            let byName = left.firstIndex { !here.contains($0.title) && !$0.titleName.isEmpty && $0.titleName == t.name }
            if let k = left.firstIndex(where: { $0.title == t.id }) ?? byName {
                g = left.remove(at: k)
            } else {
                let used = Set((out + left).map(\.overlay))
                g = TitleDeskGroup(title: t.id, titleName: t.name, overlay: freeOverlay(used: used, busy: busy))
                var c = TitleDeskCard(name: t.name, title: t.id, values: t.texts)
                c.titleName = t.name
                g.cards = [c]
            }
            g.title = t.id
            g.titleName = t.name
            for c in g.cards.indices { g.cards[c].title = t.id; g.cards[c].titleName = t.name }
            if let cam = g.ar?.camera, !inputs.contains(cam) { g.ar?.camera = nil }
            out.append(g)
        }
        return TitleDeskDoc(groups: out)
    }

    /// ALL OUT: the overlays it takes out, and those it leaves on air. `mineOnly`: only titles the desk put up (`put`: per overlay); what
    /// someone else keyed there (a logo from the main window) stays. Off (as before): every overlay a section uses.
    static func allOut(overlays: Set<Int>, mineOnly: Bool, put: [Int: UUID], channel: (Int) -> TitleDeskChannel) -> (out: [Int], stays: [Int]) {
        let stays = !mineOnly ? [] : overlays.filter { o in
            let ch = channel(o)
            return ch.on && (ch.input == nil || ch.input != put[o])
        }.sorted()
        return (overlays.subtracting(stays).sorted(), stays)
    }

    /// After a crash nobody knows who keyed what: an overlay that shows a title of the desk's own section for it counts as put up by the desk.
    static func recovered(_ overlays: [Int: UUID], groups: [TitleDeskGroup]) -> [Int: UUID] {
        overlays.filter { o, id in groups.contains { $0.overlay == o && ($0.title == id || $0.cards.contains { $0.title == id }) } }
    }

    /// Page numbers: 1, 2, 3… across the desk in section order (what the operator types to jump to a card).
    static func numbers(_ desk: TitleDeskDoc) -> [UUID: Int] {
        var n = 0, out: [UUID: Int] = [:]
        for g in desk.groups { for c in g.cards { n += 1; out[c.id] = n } }
        return out
    }

    /// The card with page number `n` (1-based), or nil.
    static func card(number n: Int, in desk: TitleDeskDoc) -> UUID? {
        guard n > 0 else { return nil }
        var k = 0
        for g in desk.groups { for c in g.cards { k += 1; if k == n { return c.id } } }
        return nil
    }

    /// A name no input has yet: "Lower Third", "Lower Third 2", …
    static func uniqueName(_ base: String, taken: [String]) -> String {
        let b = base.trimmingCharacters(in: .whitespaces).isEmpty ? "Title" : base.trimmingCharacters(in: .whitespaces)
        let used = Set(taken)
        guard used.contains(b) else { return b }
        var n = 2
        while used.contains("\(b) \(n)") { n += 1 }
        return "\(b) \(n)"
    }

    /// A data card whose row (or whole source, `rows` nil) is gone: TAKE would show the previous card's text.
    static func rowMissing(_ card: TitleDeskCard, rows: [[String]]?) -> Bool {
        guard let r = card.row else { return false }
        return !(rows?.indices.contains(r) ?? false)
    }

    /// The text a card shows: its own values, with the linked fields from its data row (unless typed by hand).
    /// A missing row, column or cell leaves the card's own text: never another row's text.
    static func resolved(_ card: TitleDeskCard, data: TitleDeskData?, headers: [String], rows: [[String]]) -> [String: String] {
        var v = card.values
        guard let data, let r = card.row, rows.indices.contains(r) else { return v }
        for c in data.columns where !card.typed.contains(c.field) {
            if let k = headers.firstIndex(of: c.column), rows[r].indices.contains(k) { v[c.field] = rows[r][k] }
        }
        return v
    }

    /// The same for a card that is on air, `current` = the texts there: when its row or the whole source (`rows` nil) is gone, UPDATE
    /// leaves what the row had put there. (The card's own text may be from long ago.)
    static func resolved(_ card: TitleDeskCard, data: TitleDeskData?, headers: [String], rows: [[String]]?, current: [String: String]?) -> [String: String] {
        guard let current, rowMissing(card, rows: rows) else { return resolved(card, data: data, headers: headers, rows: rows ?? []) }
        var v = card.values
        for c in data?.columns ?? [] where !card.typed.contains(c.field) { if let t = current[c.field] { v[c.field] = t } }
        return v
    }

    /// Linked fields with nothing to show (empty cell, missing column or row), sorted. Typed fields don't count.
    static func emptyFields(_ card: TitleDeskCard, data: TitleDeskData?, headers: [String], rows: [[String]]) -> [String] {
        guard let data, let r = card.row else { return [] }
        return data.columns.filter { c in
            guard !card.typed.contains(c.field) else { return false }
            guard rows.indices.contains(r), let k = headers.firstIndex(of: c.column), rows[r].indices.contains(k) else { return true }
            return rows[r][k].trimmingCharacters(in: .whitespaces).isEmpty
        }.map(\.field).sorted()
    }

    /// A card for every data row, named after its first linked column.
    static func cardsFromData(_ data: TitleDeskData, title: UUID, titleName: String, headers: [String], rows: [[String]]) -> [TitleDeskCard] {
        rows.indices.map { r in
            var c = TitleDeskCard(name: "", title: title)
            c.titleName = titleName
            c.row = r
            if let first = data.columns.first, let k = headers.firstIndex(of: first.column), rows[r].indices.contains(k) { c.name = rows[r][k] }
            if c.name.isEmpty { c.name = "#\(r + 1)" }
            return c
        }
    }

    /// Who an AR page follows: the operator's pick found again (`again`: it moves), else the biggest person, else
    /// the biggest other subject. Nil: nothing found, no TAKE.
    static func arTarget(picked: CGRect?, people: [CGRect], other: [CGRect],
                         again: (CGRect, [CGRect]) -> CGRect?) -> CGRect? {
        if let p = picked, let a = again(p, people + other) { return a }
        let area = { (a: CGRect, b: CGRect) in a.width * a.height < b.width * b.height }
        return people.max(by: area) ?? other.max(by: area)
    }

    /// Does the cut from `from` to `to` take this on-air card out? AR pages go when Program leaves the camera they
    /// follow (they may be taken while that camera is still on Preview); other cards go on any cut.
    static func outOnCut(_ card: TitleDeskCard, ar: Bool, followed: UUID?, from: UUID?, to: UUID?) -> Bool {
        guard card.outOnCut, from != to else { return false }
        if ar, let cam = followed { return from == cam }
        return true
    }
}
