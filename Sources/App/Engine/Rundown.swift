import Foundation

/// One API call inside a rundown step (same functions as the vMix API / shortcuts / scheduler).
struct RundownAction: Codable, Identifiable, Equatable {
    var id = UUID()
    var function = "Cut"
    var input = ""        // input key, number or title
    var value = ""
    var extra = ""        // more query parameters, e.g. "Duration=1000"

    var query: [String: String] {
        var q = APIProcessor.parseQuery(extra)
        if !input.isEmpty { q["input"] = input }
        if !value.isEmpty { q["value"] = value }
        return q
    }
}

/// One line of the show's running order: what happens when you press NEXT, and how long it should last.
struct RundownItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = ""
    var notes = ""
    var durationSec = 60            // planned length (0 = open-ended)
    var autoNext = false            // advance automatically when the planned length is over
    var actions: [RundownAction] = []
}

/// Rundown (cue sheet) player: NEXT runs the next item's actions in order and times every item.
final class Rundown: ObservableObject {
    @Published var items: [RundownItem] = []
    @Published private(set) var current = -1              // -1 = not started
    @Published private(set) var itemStarted: Date? = nil
    @Published private(set) var showStarted: Date? = nil
    @Published private(set) var log: [String] = []

    func load(_ i: [RundownItem]) { items = i; current = -1; itemStarted = nil; showStarted = nil }

    var plannedTotal: Int { items.reduce(0) { $0 + $1.durationSec } }

    /// Planned start offset of item i (seconds from the top of the show).
    func plannedStart(_ i: Int) -> Int { items.prefix(i).reduce(0) { $0 + $1.durationSec } }

    /// 2.9.3: an item whose actions move the rundown (RundownNext / RundownGo …) called go() inside go()
    /// without end — stack overflow, the app quits on air. 2.9.4: such a move is no longer dropped (a last item
    /// that jumps back to item 1 works again): it runs right after this item, at most 8 chained moves per press.
    private var going = false
    private var pendingMove: Int?

    func go(_ index: Int, _ engine: SwitcherEngine) { go(index, engine, chain: 0) }

    private func go(_ index: Int, _ engine: SwitcherEngine, chain: Int) {
        guard items.indices.contains(index) else { return }
        if going {
            pendingMove = index           // the last move asked for wins
            return
        }
        going = true
        defer { going = false }
        current = index
        let now = Date()
        itemStarted = now
        if showStarted == nil { showStarted = now }
        var errs: [String] = []
        let item = items[index]          // the actions may edit the list
        // 2.9.4: the actions run with this Mac's rights — the operator made them here. NEXT from Companion on
        // another device ran them as a remote call, and actions using files outside the media folders failed on air.
        APIProcessor.asLocal {
            for a in item.actions {
                if let e = APIProcessor.performStored(a.function, a.query, engine) { errs.append("\(a.function): \(e)") }
            }
        }
        if let next = pendingMove {
            pendingMove = nil
            if chain < 8 {
                DispatchQueue.main.async { [weak self] in self?.go(next, engine, chain: chain + 1) }
            } else {
                errs.append(L("런다운 이동이 8번 이어져 멈췄습니다 (항목끼리 서로 이동하는지 확인하세요)"))
            }
        }
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        log.insert("\(f.string(from: now))  \(index + 1). \(item.title)" + (errs.isEmpty ? "" : "  ⚠︎ " + errs.joined(separator: ", ")), at: 0)
        if log.count > 100 { log.removeLast(log.count - 100) }
        if !errs.isEmpty { engine.lastMessage = Lf("런다운 %@: %@", "\(index + 1)", errs.joined(separator: ", ")) }
    }

    func next(_ e: SwitcherEngine) { go(current + 1, e) }
    func previous(_ e: SwitcherEngine) { if current > 0 { go(current - 1, e) } }
    func reset() { current = -1; itemStarted = nil; showStarted = nil }

    /// Called every second (main thread): auto-advance.
    func tick(_ e: SwitcherEngine) {
        guard items.indices.contains(current), let s = itemStarted else { return }
        let it = items[current]
        if it.autoNext && it.durationSec > 0 && Date().timeIntervalSince(s) >= Double(it.durationSec) && current + 1 < items.count {
            next(e)
        }
    }

    /// Actions that reproduce what is on air right now (Program input + active overlays).
    static func captureActions(_ e: SwitcherEngine) -> [RundownAction] {
        var a: [RundownAction] = [RundownAction(function: "OverlayInputAllOff")]
        if let p = e.programID { a.append(RundownAction(function: "Fade", input: p.uuidString, extra: "Duration=500")) }
        for k in 0..<e.overlayIDs.count where e.overlayOn[k] {
            if let id = e.overlayIDs[k] { a.append(RundownAction(function: "OverlayInput\(k + 1)In", input: id.uuidString)) }
        }
        return a
    }
}
