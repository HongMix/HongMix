import Foundation
import Combine
import CoreGraphics
import CoreVideo
import QuartzCore

/// Title Desk on the live engine (main thread). One section per title input; the cards keep their own text and TAKE
/// writes it into the title input and keys it on the section's overlay. On air is read from the engine every time:
/// it is the only truth. Based on PR #126 by otiumvisuals.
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
    private(set) var taken: [Int: (card: UUID, camera: UUID?)] = [:]
    /// The title the desk put up, per overlay (its card may be deleted meanwhile). For ALL OUT.
    private var put: [Int: UUID] = [:]
    func recovered(_ overlays: [Int: UUID]) { put = TitleDeskPlan.recovered(overlays, groups: doc.groups) }
    /// AR: the object the operator clicked in the PREVIEW (picture 0…1, top left); nil = the biggest person.
    @Published var arPick: CGRect?
    /// Digits typed in the desk (page number), ↩ makes that card NEXT.
    @Published var typedNumber = ""
    /// On-air time: when a card with "show for N s" goes out by itself (per overlay; the token ignores old timers).
    private(set) var holdUntil: [Int: (card: UUID, until: Date, token: UUID)] = [:]
    private var cutWatch: AnyCancellable?
    private var lastProgram: UUID?
    /// The desk window's undo history (set when a step is registered): emptied when another project loads.
    weak var deskUndo: UndoManager?
    private var syncedTitles: [UUID] = []

    static var ar: TitleDeskARHost? { TitleDeskARLink.host }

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
                let g = self.doc.groups[at.group], card = g.cards[at.card]
                // only while it is still on its overlay (not taken out or replaced meanwhile)
                guard e.overlayOn[o - 1], e.overlayIDs[o - 1] == card.title,
                      TitleDeskPlan.outOnCut(card, ar: g.ar != nil && Self.ar != nil, followed: t.camera, from: before, to: now) else { continue }
                self.out(o, e)
            }
        }
    }

    /// One section per title input of the project (cheap when nothing changed: compares the input ids).
    func sync(_ e: SwitcherEngine, force: Bool = false) {
        let titles = e.inputs.compactMap { $0 as? TitleInput }
        let ids = titles.map(\.id)
        let names = titles.map(\.name)
        guard force || ids != syncedTitles || zip(doc.groups, names).contains(where: { $0.titleName != $1 }) || doc.groups.count != ids.count else { return }
        syncedTitles = ids
        let busy = Set((0..<SwitcherEngine.overlayCount).filter { e.overlayIDs[$0] != nil }.map { $0 + 1 })
        let d = TitleDeskPlan.synced(doc, titles: titles.map { TitleDeskTitle(id: $0.id, name: $0.name, texts: Self.texts($0)) },
                                     inputs: Set(e.inputs.map(\.id)), busy: busy)
        if d != doc { doc = d }
        if next.flatMap({ find($0) }) == nil { next = doc.groups.first?.cards.first?.id }
    }

    /// The camera an AR section follows: its own, or whatever is on Program.
    func arCamera(group g: Int, _ e: SwitcherEngine) -> InputSource? {
        guard Self.ar != nil, doc.groups.indices.contains(g), let ar = doc.groups[g].ar else { return nil }
        return e.input(withID: ar.camera ?? e.programID)
    }

    func find(_ card: UUID) -> (group: Int, card: Int)? {
        for g in doc.groups.indices {
            if let c = doc.groups[g].cards.firstIndex(where: { $0.id == card }) { return (g, c) }
        }
        return nil
    }

    /// The section's data source (nil = no data link, or the source is gone).
    func source(group g: Int, _ e: SwitcherEngine) -> DataSource? {
        guard doc.groups.indices.contains(g), let d = doc.groups[g].data else { return nil }
        return e.dataSources.source(named: d.source)
    }

    /// The card as it goes on air: data cards with the text of their row now.
    func effective(_ card: TitleDeskCard, group g: Int, _ e: SwitcherEngine) -> TitleDeskCard {
        guard card.row != nil, doc.groups.indices.contains(g) else { return card }
        let src = source(group: g, e), o = doc.groups[g].overlay, ch = channel(o, e)
        var c = card, now: [String: String]?
        if TitleDeskPlan.rowMissing(card, rows: src?.rows), taken[o]?.card == card.id, ch.on, ch.input == card.title {
            now = (e.input(withID: card.title) as? TitleInput).map(Self.texts)
        }
        c.values = TitleDeskPlan.resolved(card, data: doc.groups[g].data, headers: src?.headers ?? [], rows: src?.rows, current: now)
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
        setRow(r + d, e)
    }

    /// The NEXT data card shows row `r` (clamped).
    func setRow(_ r: Int, _ e: SwitcherEngine) {
        guard let id = next, let at = find(id), doc.groups[at.group].cards[at.card].row != nil else { return }
        let count = source(group: at.group, e)?.rows.count ?? 0
        guard count > 0 else { return }
        doc.groups[at.group].cards[at.card].row = max(0, min(count - 1, r))
        doc.groups[at.group].cards[at.card].typed = []
    }

    /// A card for every row of the section's data, after the cards it has.
    func addCardsFromData(group g: Int, _ e: SwitcherEngine) {
        guard let d = doc.groups.indices.contains(g) ? doc.groups[g].data : nil, let src = source(group: g, e) else { return }
        let made = TitleDeskPlan.cardsFromData(d, title: doc.groups[g].title, titleName: doc.groups[g].titleName,
                                               headers: src.headers, rows: src.rows)
        doc.groups[g].cards += made
        if next == nil { next = made.first?.id }
    }

    /// A card by its page number ("12") or its name (case-insensitive; the first one when names repeat).
    func card(named n: String) -> UUID? {
        let s = n.trimmingCharacters(in: .whitespaces)
        if let k = apiInt(s) { return TitleDeskPlan.card(number: k, in: doc) }
        return doc.groups.lazy.flatMap(\.cards).first { $0.name.caseInsensitiveCompare(s) == .orderedSame }?.id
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

    /// On air, but its text was edited since TAKE (UPDATE / TAKE puts the new text on air).
    func isChanged(_ card: TitleDeskCard, effective eff: TitleDeskCard, onAir: Bool, _ e: SwitcherEngine) -> Bool {
        guard onAir, let t = e.input(withID: card.title) as? TitleInput else { return false }
        return !TitleDeskPlan.isOnAir(eff, channel: TitleDeskChannel(input: t.id, on: true), current: Self.texts(t))
    }

    /// ms until channel `o` is out of the picture (0 = it is).
    private func fadeLeftMs(_ o: Int, _ e: SwitcherEngine) -> Int {
        guard !e.overlayOn[o - 1] else { return 0 }
        return e.overlayLeftMs(o)           // as the picture has it: a title's own Out counts too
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

    /// An on/off card: in if it isn't on air, out if it is. NEXT stays where it is. Returns why it refused.
    @discardableResult
    func toggle(_ id: UUID, _ e: SwitcherEngine) -> String? {
        guard let at = find(id) else { return nil }
        if isOnAir(doc.groups[at.group].cards[at.card], group: at.group, e) { out(doc.groups[at.group].overlay, e); return nil }
        return take(id, e, advance: false)
    }

    /// TAKE the NEXT card (or `id`). Then NEXT moves on to the following card of its section.
    /// Returns why it refused (also shown on screen), for the API.
    @discardableResult
    func take(_ id: UUID? = nil, _ e: SwitcherEngine, advance: Bool = true) -> String? {
        guard let id = id ?? next, let at = find(id) else { return "No card" }
        func refuse(_ why: String) -> String { e.lastMessage = why; return why }
        let group = doc.groups[at.group], card = effective(group.cards[at.card], group: at.group, e)
        guard let t = e.input(withID: card.title) as? TitleInput else {
            return refuse(L("H 타이틀 데스크: 이 카드의 타이틀 입력이 없습니다"))
        }
        if TitleDeskPlan.rowMissing(group.cards[at.card], rows: source(group: at.group, e)?.rows) {
            return refuse(L("H 타이틀 데스크: 이 카드의 데이터 행이 없어 TAKE하지 않았습니다"))
        }
        let ch = channel(group.overlay, e)
        // the text is written into the input: refuse if that input is also on air somewhere else
        let elsewhere = onAirElsewhere(t.id, overlay: group.overlay, e)
        var refused: String?
        switch TitleDeskPlan.take(card, channel: ch, current: Self.texts(t)) {
        case .nothing:
            break
        case .writeAndIn:
            guard !elsewhere || TitleDeskPlan.isOnAir(card, channel: TitleDeskChannel(input: t.id, on: true), current: Self.texts(t)) else {
                return refuse(L("H 타이틀 데스크: 이 타이틀이 다른 곳에서 방송 중이라 글자를 바꾸지 않았습니다"))
            }
            // still fading out (an OUT, a timer, an earlier TAKE): writing now would change the fading title
            let left = fadeLeftMs(group.overlay, e)
            if left > 0 { queue(card.id, pick: arPick, group.overlay, afterMs: left, e) }
            else if let why = keyIn(card, group: at.group, pick: arPick, overlay: group.overlay, t, e) { refused = why }
        case .outThenIn:
            if elsewhere {
                return refuse(L("H 타이틀 데스크: 이 타이틀이 다른 곳에서 방송 중이라 글자를 바꾸지 않았습니다"))
            }
            e.overlayOut(group.overlay)
            queue(card.id, pick: arPick, group.overlay, afterMs: fadeLeftMs(group.overlay, e), e)
        }
        if advance, !group.toggle, let n = doc.groups[at.group].card(after: id) { next = n }
        return refused
    }

    /// The title's picture is on air other than through the desk's own channel (and ME 2's copy of it): Program of
    /// either ME, another overlay, a Master overlay, or a layer / MultiLayout box of one of those.
    private func onAirElsewhere(_ id: UUID, overlay: Int, _ e: SwitcherEngine) -> Bool {
        if e.leavesElsewhere(id, overlay: overlay) { return true }
        let own = overlay - 1
        var stack = [e.programID, e.me2?.programID].compactMap { $0 }
        for i in 0..<SwitcherEngine.overlayCount where i != own && e.overlayOn[i] { stack += [e.overlayIDs[i]].compactMap { $0 } }
        if let m = e.me2 {
            for i in 0..<MEPanel.overlayCount where m.overlayOn[i] && !(i == own && m.overlayIDs[i] == id) {
                stack += [m.overlayIDs[i]].compactMap { $0 }
            }
        }
        for i in 0..<MasterState.overlayCount where e.master.overlayOn[i] { stack += [e.master.overlayIDs[i]].compactMap { $0 } }
        var seen: Set<UUID> = []
        while let cur = stack.popLast() {
            if cur == id { return true }
            guard seen.insert(cur).inserted, let i = e.input(withID: cur) else { continue }
            if let source = (i as? VirtualInput)?.source { stack.append(source.id) }
            stack += (i is MultiLayoutInput ? i.layersSnapshot : i.layers).compactMap { $0.visible ? $0.inputID : nil }
        }
        return false
    }

    /// UPDATE: the NEXT card is the one on air and was edited: write the new text live (no out / in).
    @discardableResult
    func update(_ e: SwitcherEngine) -> Bool {
        guard let id = next, let at = find(id) else { return false }
        let g = doc.groups[at.group], card = effective(g.cards[at.card], group: at.group, e)
        guard isOnAir(g.cards[at.card], effective: card, group: at.group, e),
              let t = e.input(withID: card.title) as? TitleInput else {
            e.lastMessage = L("H 타이틀 데스크: UPDATE는 방송 중인 카드에만 됩니다")
            return false
        }
        write(card, into: t, e)
        return true
    }

    private func finishTake(_ overlay: Int, _ e: SwitcherEngine) {
        let left = fadeLeftMs(overlay, e)   // an earlier timer, and the channel went out again since: wait on
        if left > 0, let p = pending[overlay] { queue(p.card, pick: p.pick, overlay, afterMs: left, e); return }
        guard let p = pending.removeValue(forKey: overlay), let at = find(p.card) else { return }
        if TitleDeskPlan.rowMissing(doc.groups[at.group].cards[at.card], rows: source(group: at.group, e)?.rows) {      // gone while it waited
            e.lastMessage = L("H 타이틀 데스크: 이 카드의 데이터 행이 없어 TAKE하지 않았습니다"); return
        }
        let card = effective(doc.groups[at.group].cards[at.card], group: at.group, e)   // the data as it is now
        // someone keyed the channel in meanwhile (a Stream Deck, the main window): leave it alone
        guard !e.overlayOn[overlay - 1], let t = e.input(withID: card.title) as? TitleInput else { return }
        // while it waited the operator may have put that title on Program or another overlay: don't rewrite live text
        let tid: UUID = t.id
        if onAirElsewhere(tid, overlay: overlay, e) {
            e.lastMessage = L("H 타이틀 데스크: 그 타이틀이 이미 다른 곳에 나가고 있어 TAKE하지 않았습니다"); return
        }
        keyIn(card, group: at.group, pick: p.pick, overlay: overlay, t, e)
    }

    /// Write the card's text and key it in. AR (experimental): first find the object in the camera (now, it moves)
    /// and start following it; nothing found = no TAKE (a title floating nowhere is worse than none).
    @discardableResult
    private func keyIn(_ card: TitleDeskCard, group g: Int, pick: CGRect?, overlay: Int, _ t: TitleInput, _ e: SwitcherEngine) -> String? {
        guard let host = Self.ar, doc.groups[g].ar != nil else {
            pending[overlay] = nil
            Self.ar?.stop(graphic: t.id)   // the title may have followed an earlier AR page
            write(card, into: t, e)
            e.overlayIn(overlay, t.id)
            taken[overlay] = (card.id, nil); put[overlay] = t.id
            startHold(card, overlay, e)
            return nil
        }
        guard let cam = arCamera(group: g, e), cam.id != t.id, let pb = cam.video.latest() else {
            let why = L("H 타이틀 데스크 AR: 카메라 화면이 없습니다")
            e.lastMessage = why
            return why
        }
        let ar = doc.groups[g].ar ?? TitleDeskAR()
        pending[overlay] = (card.id, pick)   // while the camera is searched: OUT or a newer TAKE cancels this one
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak e, weak t, weak cam] in
            let f = host.find(pb)
            DispatchQueue.main.async {
                guard let self, let e, let t, let cam, self.pending[overlay]?.card == card.id else { return }
                self.pending[overlay] = nil
                guard let box = TitleDeskPlan.arTarget(picked: pick, people: f.people, other: f.other, again: host.again) else {
                    e.lastMessage = L("H 타이틀 데스크 AR: 카메라에서 따라갈 대상을 찾지 못해 TAKE하지 않았습니다")
                    return
                }
                guard !e.overlayOn[overlay - 1] else { return }   // keyed meanwhile by someone else
                guard host.follow(graphic: t, camera: cam, box: box, anchor: ar.anchor, gap: ar.gap) else {
                    e.lastMessage = L("H 타이틀 데스크 AR: 동시에 따라갈 수 있는 수를 넘었습니다")
                    return
                }
                self.write(card, into: t, e)
                e.overlayIn(overlay, t.id)
                self.taken[overlay] = (card.id, cam.id); self.put[overlay] = t.id
                self.startHold(card, overlay, e)
            }
        }
        return nil   // AR: a refusal after the camera search only shows on screen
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

    /// OUT: key out the overlay of the NEXT card's section (or `overlay`). A second OUT while it fades: cut.
    func out(_ overlay: Int? = nil, _ e: SwitcherEngine) {
        guard let o = overlay ?? next.flatMap({ find($0) }).map({ doc.groups[$0.group].overlay }),
              (1...SwitcherEngine.overlayCount).contains(o) else { return }
        pending[o] = nil
        taken[o] = nil; put[o] = nil
        holdUntil[o] = nil
        let title = e.overlayIDs[o - 1]
        if !e.overlayOn[o - 1], fadeLeftMs(o, e) > 0 { e.overlayOffImmediate(o) }
        e.overlayOut(o)
        // AR: stop following once the fade is over (stopping now would jump the title back while it fades)
        guard let title, let host = Self.ar, host.isFollowing(title) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(fadeLeftMs(o, e) + 40)) { [weak e] in
            guard let e, !(e.overlayOn[o - 1] && e.overlayIDs[o - 1] == title) else { return }
            host.stop(graphic: title)
        }
    }

    /// Option (⋯ menu, off): ALL OUT leaves what the desk did not put up.
    static let allOutMineKey = "titleDeskAllOutMine"

    /// All the desk's overlays out.
    func allOut(_ e: SwitcherEngine) {
        let r = TitleDeskPlan.allOut(overlays: Set(doc.groups.map(\.overlay)), mineOnly: UserDefaults.standard.bool(forKey: Self.allOutMineKey),
                                     put: put, channel: { channel($0, e) })
        for o in r.out { out(o, e) }
        for o in r.stays { pending[o] = nil }
        if !r.stays.isEmpty {
            e.lastMessage = Lf("데스크에서 올리지 않아 그대로 둔 오버레이: %@", r.stays.map(String.init).joined(separator: ", "))
        }
    }

    /// NEXT / PREV: the following / previous card, on into the next / previous section.
    func select(next forward: Bool) {
        let all = doc.groups.flatMap(\.cards).map(\.id)
        guard let id = next, let k = all.firstIndex(of: id) else { next = all.first; return }
        let n = forward ? k + 1 : k - 1
        if all.indices.contains(n) { next = all[n] }
    }

    private func write(_ card: TitleDeskCard, into t: TitleInput, _ e: SwitcherEngine) {
        var d = t.document
        for i in d.fields.indices where d.fields[i].kind == .text && d.fields[i].mode == .plain {
            if let v = card.values[d.fields[i].id] { d.fields[i].text = v }
        }
        if d != t.document { t.writeLive(d) }
        e.dataSources.deskWrote(t.id)       // before the In: a plate that kept this name goes empty
    }

    /// A new title input from the library (a built-in design or a ★ template): it gets its own section.
    /// Added like Add Input does; it is not keyed anywhere.
    func addTitle(_ design: TitleDocument, name: String, _ e: SwitcherEngine) {
        var c = InputConfig(kind: .title, name: TitleDeskPlan.uniqueName(name, taken: e.inputs.map(\.name)))
        c.title = design
        e.addInput(c)
        sync(e, force: true)
        if let g = doc.groups.first(where: { $0.title == c.id }) { next = g.cards.first?.id }
    }

    /// A new page for section `group`: a copy of `from` (or the title's text now).
    func addCard(group: Int, from: UUID? = nil, _ e: SwitcherEngine) {
        guard doc.groups.indices.contains(group) else { return }
        let g = doc.groups[group]
        var c: TitleDeskCard
        if let from, let k = g.cards.firstIndex(where: { $0.id == from }) {
            c = effective(g.cards[k], group: group, e); c.id = UUID(); c.row = nil; c.typed = []
            doc.groups[group].cards.insert(c, at: k + 1)
        } else {
            let t = e.input(withID: g.title) as? TitleInput
            c = TitleDeskCard(name: g.titleName, title: g.title, values: t.map(Self.texts) ?? [:])
            c.titleName = g.titleName
            doc.groups[group].cards.append(c)
        }
        next = c.id
    }

    func load(_ d: TitleDeskDoc?, inputs: [InputSource]) {
        deskUndo?.removeAllActions(withTarget: self)   // ⌘Z must not bring back the old project's cards
        doc = d ?? TitleDeskDoc()
        syncedTitles = []
        pending = [:]
        taken = [:]; put = [:]
        next = doc.groups.first?.cards.first?.id
    }

    /// For saving: nil while the desk was never used (no sections), so old projects stay as they were.
    func saved(inputs: [InputSource]) -> TitleDeskDoc? {
        doc.groups.isEmpty ? nil : doc
    }
}

// MARK: AR bridge

/// What the desk needs from AR follow (PR #125). The desk builds and runs without it: AR options stay hidden
/// while `TitleDeskARLink.host` is nil. The AR follow code provides a host (TitleDeskARFollow.swift).
protocol TitleDeskARHost: AnyObject {
    /// People and other subjects in a camera frame (0…1, top left). Called off the main thread.
    func find(_ frame: CVPixelBuffer) -> (people: [CGRect], other: [CGRect])
    /// The object the operator picked earlier, found again in `boxes` (it moved).
    func again(_ last: CGRect, in boxes: [CGRect]) -> CGRect?
    /// The box under a click.
    func pick(at p: CGPoint, in boxes: [CGRect]) -> CGRect?
    /// Start following (main thread). False: too many follows at once.
    func follow(graphic: InputSource, camera: InputSource, box: CGRect, anchor: String, gap: Double) -> Bool
    func stop(graphic: UUID)
    func isFollowing(_ graphic: UUID) -> Bool
    /// PREVIEW: how far the staged title moves to sit next to `box` (`content`: its visible part, with the
    /// input's zoom / pan).
    func previewShift(content: CGRect, zoomX: CGFloat, zoomY: CGFloat, panX: CGFloat, panY: CGFloat,
                      box: CGRect, anchor: String, gap: Double) -> CGVector
}

enum TitleDeskARLink {
    /// The AR follow host, or nil when this build has no AR follow.
    static let host: TitleDeskARHost? = titleDeskARHost(0)
}

/// No AR follow in this build. TitleDeskARFollow.swift (with the AR follow code) adds
/// `titleDeskARHost(_: Int)`, which Swift prefers over this one for the literal 0.
func titleDeskARHost(_ any: Any) -> TitleDeskARHost? { nil }
