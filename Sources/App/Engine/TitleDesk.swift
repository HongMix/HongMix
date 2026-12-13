import Foundation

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
    }
}

/// A kind of title (names, standings…) and the overlay channel (1…8) its cards go on.
struct TitleDeskGroup: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var overlay: Int = 1
    var cards: [TitleDeskCard] = []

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
        }
        return d
    }
}
