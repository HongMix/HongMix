import Foundation

/// One scheduled API call ("at 19:00 on weekdays: StartStreaming"). Any vMix-style function works,
/// so a schedule can cut, start/stop streaming or recording, play a clip, bring in an overlay, etc.
struct ScheduledAction: Codable, Identifiable, Equatable {
    var id = UUID()
    var enabled = true
    var name = ""
    var hour = 9, minute = 0, second = 0
    var weekdays: [Int] = []          // Calendar weekday 1 = Sun … 7 = Sat; empty = every day
    var date: Date? = nil             // set = one-shot on that day (disables itself after firing)
    var function = "StartStreaming"
    var input = ""                    // input key, number or title ("" = none)
    var value = ""
    var extra = ""                    // more query parameters, e.g. "Duration=1000&SelectedName=Title.Text"
    var lastFired: Date? = nil

    var timeText: String { String(format: "%02d:%02d:%02d", hour, minute, second) }

    /// Next time this fires after `now` (nil = disabled / one-shot already passed).
    func nextFire(after now: Date, calendar cal: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        if let d = date {
            var c = cal.dateComponents([.year, .month, .day], from: d)
            c.hour = hour; c.minute = minute; c.second = second
            guard let t = cal.date(from: c), t > now else { return nil }
            return t
        }
        for dayOffset in 0..<8 {
            guard let day = cal.date(byAdding: .day, value: dayOffset, to: now) else { continue }
            var c = cal.dateComponents([.year, .month, .day], from: day)
            c.hour = hour; c.minute = minute; c.second = second
            guard let t = cal.date(from: c), t > now else { continue }
            if weekdays.isEmpty || weekdays.contains(cal.component(.weekday, from: t)) { return t }
        }
        return nil
    }

    #if !SCHEDULER_STANDALONE_TEST
    var query: [String: String] {
        var q = APIProcessor.parseQuery(extra)
        if !input.isEmpty { q["input"] = input }
        if !value.isEmpty { q["value"] = value }
        return q
    }
    #endif
}

/// Runs scheduled actions on the main thread. Checked once per second; an action fires when its time
/// falls inside the last check window, so it fires exactly once even if a tick is late (and never
/// "catches up" on schedules missed while the app was closed).
final class Scheduler: ObservableObject {
    @Published var actions: [ScheduledAction] = []
    @Published private(set) var log: [String] = []      // newest first, last 50
    private var lastCheck = Date()

    func load(_ a: [ScheduledAction]) {
        actions = a
        lastCheck = Date()
    }

    #if !SCHEDULER_STANDALONE_TEST
    func tick(_ engine: SwitcherEngine, now: Date = Date()) {
        tick(now: now, perform: { APIProcessor.performStored($0.function, $0.query, engine) },
             report: { engine.lastMessage = $0 })
    }

    func runNow(_ id: UUID, _ engine: SwitcherEngine) {
        run(id, now: Date(), manual: true, perform: { APIProcessor.performStored($0.function, $0.query, engine) },
            report: { engine.lastMessage = $0 })
    }
    #endif

    /// 2.9.2: walks the actions by id, not by index — an action can add or remove schedules itself
    /// (ScheduleRemove), and writing back to an index that no longer exists crashed the app.
    func tick(now: Date, perform: (ScheduledAction) -> String?, report: (String) -> Void) {
        defer { lastCheck = now }
        // clock jumped (sleep/wake, manual change): don't fire a backlog
        guard now > lastCheck, now.timeIntervalSince(lastCheck) < 30 else { return }
        for id in actions.map(\.id) {
            guard let a = actions.first(where: { $0.id == id }),
                  let t = a.nextFire(after: lastCheck), t <= now else { continue }
            // the Mac clock was set back a little: it ran at this time already. (Not after a big change: a clock that was a
            // day or a year ahead must not silence the schedule until then.)
            if let last = a.lastFired, t <= last, last.timeIntervalSince(t) < 3600 { continue }
            run(id, now: now, manual: false, perform: perform, report: report)
        }
    }

    private func run(_ id: UUID, now: Date, manual: Bool,
                     perform: (ScheduledAction) -> String?, report: (String) -> Void) {
        guard let a = actions.first(where: { $0.id == id }) else { return }
        let err = perform(a)
        if let idx = actions.firstIndex(where: { $0.id == id }) {     // gone if the action removed itself
            actions[idx].lastFired = now
            if a.date != nil && !manual { actions[idx].enabled = false }
        }
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        let label = a.name.isEmpty ? a.function : "\(a.name) (\(a.function))"
        log.insert("\(f.string(from: now))  \(manual ? "수동 " : "")\(label)" + (err.map { Lf(" — 오류: %@", "\($0)") } ?? " ✓"), at: 0)
        if log.count > 50 { log.removeLast(log.count - 50) }
        report(err == nil ? Lf("⏰ 스케줄 실행: %@", "\(label)") : Lf("⚠︎ 스케줄 실패: %@ — %@", "\(label)", "\(err!)"))
    }

    var nextUp: (ScheduledAction, Date)? {
        let now = Date()
        return actions.compactMap { a in a.nextFire(after: now).map { (a, $0) } }.min { $0.1 < $1.1 }
    }
}
