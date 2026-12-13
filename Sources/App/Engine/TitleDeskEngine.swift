import Foundation
import Combine
import CoreGraphics
import QuartzCore

/// Title Desk on the live engine (main thread). The desk's cards keep their own text; TAKE writes it into the title
/// input and keys it on the group's overlay. On air is read from the engine every time: it is the only truth.
final class TitleDeskEngine: ObservableObject {
    static let shared = TitleDeskEngine()

    @Published var doc = TitleDeskDoc()
    /// The card TAKE puts on air next (green in the desk).
    @Published var next: UUID?
    /// A take waiting for the overlay to finish keying out, or (AR) for the camera to be searched: per channel, the
    /// card and the object the operator picked. Only the newest one keys in; OUT clears it.
    private var pending: [Int: (card: UUID, pick: CGRect?)] = [:]
    /// Channels with a key-in timer running (one per channel).
    private var timed: Set<Int> = []
    /// What the desk keyed in, per overlay: the card and (AR) the camera it follows. For "out on the next cut".
    private var taken: [Int: (card: UUID, camera: UUID?)] = [:]
    /// AR: the object the operator clicked in the PREVIEW (picture 0…1, top left); nil = the biggest person.
    @Published var arPick: CGRect?
    /// On-air time: when a card with "show for N s" goes out by itself (per overlay; the token ignores old timers).
    private(set) var holdUntil: [Int: (card: UUID, until: Date, token: UUID)] = [:]
    private var cutWatch: AnyCancellable?
    private var lastProgram: UUID?

    /// Watches Program for "out on the next cut" (once).
    func attach(_ e: SwitcherEngine) {
        guard cutWatch == nil else { return }
        lastProgram = e.programID
        cutWatch = e.programIDSubject.receive(on: DispatchQueue.main).sink { [weak self, weak e] now in
            guard let self, let e else { return }
            let before = self.lastProgram
            self.lastProgram = now
            for (o, t) in self.taken {
                guard let at = self.find(t.card) else { continue }
                let card = self.doc.groups[at.group].cards[at.card]
                // only while it is still on its overlay (not taken out or replaced meanwhile)
                guard e.overlayOn[o - 1], e.overlayIDs[o - 1] == card.title,
                      TitleDeskPlan.outOnCut(card, followed: t.camera, from: before, to: now) else { continue }
                self.out(o, e)
            }
        }
    }

    /// The camera an AR card follows: its own, or whatever is on Program.
    func arCamera(_ card: TitleDeskCard, _ e: SwitcherEngine) -> InputSource? {
        guard let ar = card.ar else { return nil }
        return e.input(withID: ar.camera ?? e.programID)
    }

    func find(_ card: UUID) -> (group: Int, card: Int)? {
        for g in doc.groups.indices {
            if let c = doc.groups[g].cards.firstIndex(where: { $0.id == card }) { return (g, c) }
        }
        return nil
    }

    /// The group's data source (nil = no data link, or the source is gone).
    func source(group g: Int, _ e: SwitcherEngine) -> DataSource? {
        guard doc.groups.indices.contains(g), let d = doc.groups[g].data else { return nil }
        return e.dataSources.source(named: d.source)
    }

    /// The card as it goes on air: data cards with the text of their row now.
    func effective(_ card: TitleDeskCard, group g: Int, _ e: SwitcherEngine) -> TitleDeskCard {
        guard card.row != nil, let src = source(group: g, e) else { return card }
        var c = card
        c.values = TitleDeskPlan.resolved(card, data: doc.groups[g].data, headers: src.headers, rows: src.rows)
        return c
    }

    /// Linked fields that are empty in the data (warning before TAKE).
    func emptyFields(_ card: TitleDeskCard, group g: Int, _ e: SwitcherEngine) -> [String] {
        guard card.row != nil, doc.groups.indices.contains(g) else { return [] }
        let src = source(group: g, e)
        return TitleDeskPlan.emptyFields(card, data: doc.groups[g].data, headers: src?.headers ?? [], rows: src?.rows ?? [])
    }

    /// ←/→: the NEXT data card shows the previous / next row (hand-typed text is for one row: it is dropped).
    func stepRow(_ d: Int, _ e: SwitcherEngine) {
        guard let id = next, let at = find(id), let r = doc.groups[at.group].cards[at.card].row else { return }
        let count = source(group: at.group, e)?.rows.count ?? 0
        guard count > 0 else { return }
        doc.groups[at.group].cards[at.card].row = max(0, min(count - 1, r + d))
        doc.groups[at.group].cards[at.card].typed = []
    }

    /// A card for every row of the group's data, after the cards it has.
    func addCardsFromData(group g: Int, title: TitleInput, _ e: SwitcherEngine) {
        guard let d = doc.groups.indices.contains(g) ? doc.groups[g].data : nil, let src = source(group: g, e) else { return }
        let made = TitleDeskPlan.cardsFromData(d, title: title.id, titleName: title.name, headers: src.headers, rows: src.rows)
        doc.groups[g].cards += made
        if next == nil { next = made.first?.id }
    }

    /// A card by its name (case-insensitive; the first one when names repeat).
    func card(named n: String) -> UUID? {
        doc.groups.lazy.flatMap(\.cards).first { $0.name.caseInsensitiveCompare(n.trimmingCharacters(in: .whitespaces)) == .orderedSame }?.id
    }

    func channel(_ overlay: Int, _ e: SwitcherEngine) -> TitleDeskChannel {
        let c = overlay - 1
        guard (0..<SwitcherEngine.overlayCount).contains(c) else { return TitleDeskChannel(input: nil, on: false) }
        return TitleDeskChannel(input: e.overlayIDs[c], on: e.overlayOn[c])
    }

    /// The title's editable text fields now (field id → text).
    static func texts(_ t: TitleInput) -> [String: String] {
        var out: [String: String] = [:]
        for f in t.document.fields where f.kind == .text && f.mode == .plain { out[f.id] = f.text }
        return out
    }

    /// On air: the desk keyed this card and its title is still on the channel; otherwise (keyed elsewhere, after a
    /// restart) the title on the channel shows the card's text. Editing a card on air keeps it on air.
    func isOnAir(_ card: TitleDeskCard, group g: Int, _ e: SwitcherEngine) -> Bool {
        isOnAir(card, effective: nil, group: g, e)
    }

    /// `effective`: the card with its data row already resolved (the desk's card list passes it: saves a lookup).
    func isOnAir(_ card: TitleDeskCard, effective eff: TitleDeskCard?, group g: Int, _ e: SwitcherEngine) -> Bool {
        guard doc.groups.indices.contains(g), let t = e.input(withID: card.title) as? TitleInput else { return false }
        let o = doc.groups[g].overlay, ch = channel(o, e)
        if let k = taken[o], ch.on, ch.input == card.title { return k.card == card.id }
        return TitleDeskPlan.isOnAir(eff ?? effective(card, group: g, e), channel: ch, current: Self.texts(t))
    }

    /// ms until channel `o` has faded out (0 = not fading).
    private func fadeLeftMs(_ o: Int, _ e: SwitcherEngine) -> Int {
        let c = o - 1
        guard !e.overlayOn[c], e.overlayOutAt[c] > 0 else { return 0 }
        let left = fadeMs(o, e) - Int((CACurrentMediaTime() - e.overlayOutAt[c]) * 1000)
        return max(0, left)
    }

    private func fadeMs(_ o: Int, _ e: SwitcherEngine) -> Int {
        e.overlaySettings[o - 1].effect == .cut ? 0 : e.overlaySettings[o - 1].durationMs
    }

    /// Key `card` in once the channel has faded out (after `ms`); a later TAKE in the meantime replaces it.
    private func queue(_ card: UUID, pick: CGRect?, _ o: Int, afterMs ms: Int, _ e: SwitcherEngine) {
        pending[o] = (card, pick)
        guard timed.insert(o).inserted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms + 40)) { [weak self, weak e] in
            guard let self, let e else { return }
            self.timed.remove(o)
            self.finishTake(o, e)
        }
    }

    /// TAKE the NEXT card (or `id`). Then NEXT moves on to the following card of its group.
    /// An on/off card: in if it isn't on air, out if it is. NEXT stays where it is.
    func toggle(_ id: UUID, _ e: SwitcherEngine) {
        guard let at = find(id) else { return }
        if isOnAir(doc.groups[at.group].cards[at.card], group: at.group, e) { out(doc.groups[at.group].overlay, e) }
        else { take(id, e, advance: false) }
    }

    func take(_ id: UUID? = nil, _ e: SwitcherEngine, advance: Bool = true) {
        guard let id = id ?? next, let at = find(id) else { return }
        let group = doc.groups[at.group], card = effective(group.cards[at.card], group: at.group, e)
        guard let t = e.input(withID: card.title) as? TitleInput else {
            e.lastMessage = L("Title Desk: 이 카드의 타이틀 입력이 없습니다")
            return
        }
        if TitleDeskPlan.rowMissing(group.cards[at.card], rows: source(group: at.group, e)?.rows) {
            e.lastMessage = L("Title Desk: 이 카드의 데이터 행이 없어 TAKE하지 않았습니다")
            return
        }
        let ch = channel(group.overlay, e)
        // the text is written into the input: refuse if that input is also on air somewhere else (Program, another overlay)
        let elsewhere = e.programID == t.id || (0..<SwitcherEngine.overlayCount).contains {
            $0 != group.overlay - 1 && e.overlayOn[$0] && e.overlayIDs[$0] == t.id
        }
        switch TitleDeskPlan.take(card, channel: ch, current: Self.texts(t)) {
        case .nothing:
            break
        case .writeAndIn:
            guard !elsewhere || TitleDeskPlan.isOnAir(card, channel: TitleDeskChannel(input: t.id, on: true), current: Self.texts(t)) else {
                e.lastMessage = L("Title Desk: 이 타이틀이 다른 곳에서 방송 중이라 글자를 바꾸지 않았습니다")
                return
            }
            // still fading out (an OUT, a timer, an earlier TAKE): writing now would change the fading title
            let left = fadeLeftMs(group.overlay, e)
            if left > 0 { queue(card.id, pick: arPick, group.overlay, afterMs: left, e) }
            else { keyIn(card, pick: arPick, overlay: group.overlay, t, e) }
        case .outThenIn:
            if elsewhere {
                e.lastMessage = L("Title Desk: 이 타이틀이 다른 곳에서 방송 중이라 글자를 바꾸지 않았습니다")
                return
            }
            e.overlayOut(group.overlay)
            queue(card.id, pick: arPick, group.overlay, afterMs: fadeMs(group.overlay, e), e)
        }
        if advance, !group.toggle, let n = doc.groups[at.group].card(after: id) { next = n }
    }

    private func finishTake(_ overlay: Int, _ e: SwitcherEngine) {
        let left = fadeLeftMs(overlay, e)   // an earlier timer, and the channel went out again since: wait on
        if left > 0, let p = pending[overlay] { queue(p.card, pick: p.pick, overlay, afterMs: left, e); return }
        guard let p = pending.removeValue(forKey: overlay), let at = find(p.card) else { return }
        let card = effective(doc.groups[at.group].cards[at.card], group: at.group, e)   // the data as it is now
        // someone keyed the channel in meanwhile (a Stream Deck, the main window): leave it alone
        guard !e.overlayOn[overlay - 1], let t = e.input(withID: card.title) as? TitleInput else { return }
        keyIn(card, pick: p.pick, overlay: overlay, t, e)
    }

    /// Write the card's text and key it in. AR: first find the object in the camera (now, it moves) and start
    /// following it; nothing found = no TAKE (a title floating nowhere is worse than none).
    private func keyIn(_ card: TitleDeskCard, pick: CGRect?, overlay: Int, _ t: TitleInput, _ e: SwitcherEngine) {
        guard card.ar != nil else {
            pending[overlay] = nil
            ARFollowEngine.shared.stop(graphic: t.id)   // the title may have followed an earlier AR card
            write(card, into: t)
            e.overlayIn(overlay, t.id)
            taken[overlay] = (card.id, nil)
            startHold(card, overlay, e)
            return
        }
        guard let cam = arCamera(card, e), cam.id != t.id, let pb = cam.video.latest() else {
            e.lastMessage = L("Title Desk AR: 카메라 화면이 없습니다")
            return
        }
        let picked = pick
        pending[overlay] = (card.id, pick)   // while the camera is searched: OUT or a newer TAKE cancels this one
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak e, weak t, weak cam] in
            let f = ARFinder.find(pb)
            DispatchQueue.main.async {
                guard let self, let e, let t, let cam, self.pending[overlay]?.card == card.id else { return }
                self.pending[overlay] = nil
                guard let box = TitleDeskPlan.arTarget(picked: picked, people: f.people, other: f.other) else {
                    e.lastMessage = L("Title Desk AR: 카메라에서 따라갈 대상을 찾지 못해 TAKE하지 않았습니다")
                    return
                }
                guard !e.overlayOn[overlay - 1] else { return }   // keyed meanwhile by someone else
                let ar = card.ar ?? TitleDeskAR()
                let s = ARFollowSettings(camera: cam.id, anchor: ARAnchor(rawValue: ar.anchor) ?? .above, gap: CGFloat(ar.gap))
                guard ARFollowEngine.shared.follow(graphic: t, camera: cam, box: box, settings: s) else {
                    e.lastMessage = L("Title Desk AR: 동시에 따라갈 수 있는 수를 넘었습니다")
                    return
                }
                self.write(card, into: t)
                e.overlayIn(overlay, t.id)
                self.taken[overlay] = (card.id, cam.id)
                self.startHold(card, overlay, e)
            }
        }
    }

    /// "Show for N s": out by itself after the time, if this card is still what the overlay shows.
    private func startHold(_ card: TitleDeskCard, _ overlay: Int, _ e: SwitcherEngine) {
        guard card.holdSeconds > 0 else { holdUntil[overlay] = nil; return }
        let token = UUID()
        holdUntil[overlay] = (card.id, Date().addingTimeInterval(card.holdSeconds), token)
        DispatchQueue.main.asyncAfter(deadline: .now() + card.holdSeconds) { [weak self, weak e] in
            guard let self, let e, self.holdUntil[overlay]?.token == token else { return }
            self.holdUntil[overlay] = nil
            guard e.overlayOn[overlay - 1], e.overlayIDs[overlay - 1] == card.title else { return }
            self.out(overlay, e)
        }
    }

    /// OUT: key out the overlay of the NEXT card's group (or `overlay`).
    func out(_ overlay: Int? = nil, _ e: SwitcherEngine) {
        guard let o = overlay ?? next.flatMap({ find($0) }).map({ doc.groups[$0.group].overlay }) else { return }
        pending[o] = nil
        taken[o] = nil
        holdUntil[o] = nil
        let title = e.overlayIDs[o - 1]
        // a second OUT while it fades: gone at once
        if !e.overlayOn[o - 1], fadeLeftMs(o, e) > 0 { e.overlayOffImmediate(o) }
        e.overlayOut(o)
        // AR: stop following once the fade is over (stopping now would jump the title back while it fades)
        guard let title, ARFollowEngine.shared.follows[title] != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(fadeMs(o, e) + 40)) { [weak e] in
            guard let e, !(e.overlayOn[o - 1] && e.overlayIDs[o - 1] == title) else { return }
            ARFollowEngine.shared.stop(graphic: title)
        }
    }

    /// All the desk's overlays out.
    func allOut(_ e: SwitcherEngine) {
        for o in Set(doc.groups.map(\.overlay)) { out(o, e) }
    }

    func select(next forward: Bool) {
        guard let id = next, let at = find(id) else { next = doc.groups.first?.cards.first?.id; return }
        let g = doc.groups[at.group]
        if let n = forward ? g.card(after: id) : g.card(before: id) { next = n }
    }

    private func write(_ card: TitleDeskCard, into t: TitleInput) {
        var d = t.document
        for i in d.fields.indices where d.fields[i].kind == .text && d.fields[i].mode == .plain {
            if let v = card.values[d.fields[i].id] { d.fields[i].text = v }
        }
        if d != t.document { t.document = d }
    }

    /// A new title input from the library (a built-in design or a ★ template) and a card for it in `group`.
    /// Added like Add Input does; it is not keyed anywhere.
    func addTitle(_ design: TitleDocument, name: String, group: Int, _ e: SwitcherEngine) {
        guard doc.groups.indices.contains(group) else { return }
        var c = InputConfig(kind: .title, name: TitleDeskPlan.uniqueName(name, taken: e.inputs.map(\.name)))
        c.title = design
        e.addInput(c)
        if let t = e.input(withID: c.id) as? TitleInput { addCard(group: group, title: t) }
    }

    /// A new card for `title`, filled with the title's text now.
    func addCard(group: Int, title: TitleInput) {
        guard doc.groups.indices.contains(group) else { return }
        var c = TitleDeskCard(name: title.name, title: title.id, values: Self.texts(title))
        c.titleName = title.name
        doc.groups[group].cards.append(c)
        next = c.id
    }

    func load(_ d: TitleDeskDoc?, inputs: [InputSource]) {
        doc = TitleDeskPlan.relinked(d ?? TitleDeskDoc(), inputs: inputs.map { ($0.id, $0.name) })
        pending = [:]
        taken = [:]
        next = doc.groups.first?.cards.first?.id
    }

    /// For saving: each card remembers its title's current name (re-linking after an import).
    func saved(inputs: [InputSource]) -> TitleDeskDoc? {
        guard !doc.groups.isEmpty else { return nil }
        var d = doc
        for g in d.groups.indices {
            for c in d.groups[g].cards.indices {
                if let i = inputs.first(where: { $0.id == d.groups[g].cards[c].title }) { d.groups[g].cards[c].titleName = i.name }
            }
        }
        return d
    }
}
