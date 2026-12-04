import Foundation
import Combine

/// Game clocks of scoreboard titles (Scoreboard module, API ScoreboardClock), one per title input: counts down from
/// a length or up, and writes its time into the title's "Clock.Text" field (when it has one) while it runs.
/// Not saved: the scores live in the title's own fields, the clock starts fresh with the project. Main thread.
final class ScoreboardClocks: ObservableObject {
    static let shared = ScoreboardClocks()
    @Published private(set) var clocks: [UUID: TalentTimer] = [:]
    weak var engine: SwitcherEngine?
    private var tick: Timer?

    static let fieldID = "Clock.Text"

    func clock(_ input: UUID) -> TalentTimer {
        clocks[input] ?? { var t = TalentTimer(); t.duration = 10 * 60; return t }()
    }

    func text(_ input: UUID, at now: Date = Date()) -> String {
        let c = clock(input)
        return TalentTimer.format(c.countUp ? c.elapsed(at: now) : max(0, c.remaining(at: now)))
    }

    func change(_ input: UUID, _ f: (inout TalentTimer) -> Void) {
        var c = clock(input)
        f(&c)
        clocks[input] = c
        write(input)
        let running = clocks.values.contains { $0.running }
        if running, tick == nil {
            // .common: keeps running while a menu is open or a fader / divider is dragged
            let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.writeRunning() }
            RunLoop.main.add(t, forMode: .common)
            tick = t
        } else if !running {
            tick?.invalidate(); tick = nil
        }
    }

    func startStop(_ input: UUID) { change(input) { $0.running ? $0.pause(at: Date()) : $0.start(at: Date()) } }
    func reset(_ input: UUID) { change(input) { $0.reset() } }
    func set(_ input: UUID, seconds: Double) { change(input) { $0.reset(); $0.duration = max(0, seconds) } }
    func setCountUp(_ input: UUID, _ up: Bool) { change(input) { $0.countUp = up } }

    private func writeRunning() {
        for (id, c) in clocks where c.running { write(id) }
        // a countdown that reached 0 stops there
        for (id, c) in clocks where c.running && !c.countUp && c.remaining(at: Date()) <= 0 { change(id) { $0.pause(at: Date()) } }
    }

    private func write(_ input: UUID) {
        guard let t = engine?.input(withID: input) as? TitleInput,
              let i = t.document.fields.firstIndex(where: { $0.id == Self.fieldID }) else { return }
        let s = text(input)
        if t.document.fields[i].text != s { t.document.fields[i].text = s }
    }

    // MARK: Scores (title fields)

    static func field(_ t: TitleInput, _ id: String) -> String {
        t.document.fields.first { $0.id == id }?.text ?? ""
    }

    static func setField(_ t: TitleInput, _ id: String, _ text: String) {
        guard let i = t.document.fields.firstIndex(where: { $0.id == id }), t.document.fields[i].text != text else { return }
        t.document.fields[i].text = text
    }

    static func add(_ t: TitleInput, _ id: String, _ d: Int) { setField(t, id, ScoreMath.add(field(t, id), d)) }

    /// Scores 0, period 1, clock back to its length.
    func resetAll(_ t: TitleInput) {
        Self.setField(t, "ScoreA.Text", "0")
        Self.setField(t, "ScoreB.Text", "0")
        Self.setField(t, "Period.Text", "1")
        reset(t.id)
    }
}
