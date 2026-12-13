import Foundation
import CoreGraphics

// Title Desk: the operator's rundown of titles, grouped by kind (names, standings, programme…). Each group keys its
// cards on one overlay channel (a downstream key). Text edited in the desk stays in the card until TAKE.
// Pure model + rules (tests/titledesk); the engine glue is TitleDeskEngine, the window TitleDeskWindow.

/// One title ready to go: which title input, and the text for its fields (field id → text).
struct TitleDeskCard: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var title: UUID
    var titleName = ""   // the title input's name when saved: an imported desk finds its titles by it
    var values: [String: String] = [:]
    /// Data cards: the row of the group's data source (0 = first row after the header); nil = an ordinary card.
    var row: Int?
    /// Data cards: linked fields typed by hand (their text wins over the data).
    var typed: Set<String> = []
    /// AR: the title follows a person / horse / car in a camera.
    var ar: TitleDeskAR?
    /// Taken out by itself at the next cut on Program (default for AR cards).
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
        ar = try? c.decode(TitleDeskAR.self, forKey: .ar)
        outOnCut = (try? c.decode(Bool.self, forKey: .outOnCut)) ?? (ar != nil)
        holdSeconds = max(0, (try? c.decode(Double.self, forKey: .holdSeconds)) ?? 0)
    }
}

/// An AR card: which camera (nil = whatever is on Program at TAKE) and on which side of the object the title sits.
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

/// A group's data link: a Data Source (by name) and which column fills which field.
struct TitleDeskData: Codable, Equatable {
    var source: String
    var columns: [TitleDeskColumn] = []
}

/// A kind of title (names, standings…) and the overlay channel (1…8) its cards go on.
struct TitleDeskGroup: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var overlay: Int = 1
    var cards: [TitleDeskCard] = []
    var data: TitleDeskData?
    /// On/off buttons (a scoreboard, a logo bug): each card switches itself in and out, NEXT is not used.
    var toggle = false

    init(name: String, overlay: Int = 1, cards: [TitleDeskCard] = []) {
        self.name = name; self.overlay = overlay; self.cards = cards
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        let o = (try? c.decode(Int.self, forKey: .overlay)) ?? 1
        overlay = (1...8).contains(o) ? o : 1
        cards = (try? c.decode([TitleDeskCard].self, forKey: .cards)) ?? []
        data = try? c.decode(TitleDeskData.self, forKey: .data)
        toggle = (try? c.decode(Bool.self, forKey: .toggle)) ?? false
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

    /// After an import: cards whose title id isn't in this project are linked to the title with the same name.
    static func relinked(_ desk: TitleDeskDoc, inputs: [(id: UUID, name: String)]) -> TitleDeskDoc {
        var d = desk
        let ids = Set(inputs.map(\.id))
        for g in d.groups.indices {
            for c in d.groups[g].cards.indices where !ids.contains(d.groups[g].cards[c].title) {
                if let m = inputs.first(where: { $0.name == d.groups[g].cards[c].titleName }) { d.groups[g].cards[c].title = m.id }
            }
            for c in d.groups[g].cards.indices {   // a camera from another project: follow whatever is on Program
                if let cam = d.groups[g].cards[c].ar?.camera, !ids.contains(cam) { d.groups[g].cards[c].ar?.camera = nil }
            }
        }
        return d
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

    /// Who an AR card follows: the operator's pick found again (it moves), else the biggest person, else the
    /// biggest other subject. Nil: nothing found, no TAKE.
    static func arTarget(picked: CGRect?, people: [CGRect], other: [CGRect]) -> CGRect? {
        if let p = picked, let again = ARPick.again(p, in: people + other) { return again }
        let area = { (a: CGRect, b: CGRect) in a.width * a.height < b.width * b.height }
        return people.max(by: area) ?? other.max(by: area)
    }

    /// Does the cut from `from` to `to` take this on-air card out? AR cards go when Program leaves the camera they
    /// follow (they may be taken while that camera is still on Preview); other cards go on any cut.
    static func outOnCut(_ card: TitleDeskCard, followed: UUID?, from: UUID?, to: UUID?) -> Bool {
        guard card.outOnCut, from != to else { return false }
        if card.ar != nil, let cam = followed { return from == cam }
        return true
    }
}
