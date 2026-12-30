import Foundation
import AppKit

/// Named scripts (vMix Web Scripting format, see ScriptLogic) started by ScriptStart from a shortcut, MIDI,
/// Companion, a trigger, the rundown, the API or the Scripts window. Global like the shortcuts (not per project).
struct UserScript: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var text = ""
}

final class ScriptManager: ObservableObject {
    static let shared = ScriptManager()
    /// Saved 0.5 s after the last change (the editor changes it on every keystroke), and when HongMix quits.
    @Published var items: [UserScript] = [] { didSet { scheduleSave() } }
    /// Running scripts: id → the line now running (main thread).
    @Published private(set) var running: [UUID: Int] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]
    /// Starts in the last second (uptime): runaway chains (A starts B starts A, a trigger on Cut starting a
    /// script that cuts, Sleep 1 loops) are stopped instead of hammering the switcher.
    private var recent: [(id: UUID, at: Double)] = []
    private var pendingSave: DispatchWorkItem?

    private init() {
        if let d = UserDefaults.standard.data(forKey: "userScripts"),
           let s = try? JSONDecoder().decode([UserScript].self, from: d) { items = s }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.flushSave()
        }
    }
    private func scheduleSave() {
        pendingSave?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flushSave() }
        pendingSave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
    func flushSave() {
        guard let w = pendingSave else { return }
        w.cancel(); pendingSave = nil
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: "userScripts") }
    }

    func script(named name: String) -> UserScript? {
        items.first { $0.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(name.trimmingCharacters(in: .whitespaces)) == .orderedSame }
    }

    /// Main thread. Starts (or restarts) a script; an error when it can't run.
    func start(_ s: UserScript, engine e: SwitcherEngine) -> String? {
        let p = ScriptLogic.parse(s.text)
        if let bad = p.errors.first { return "line \(bad.line): \(bad.message)" }
        let loops = p.steps.contains {
            if case .call(let q, _) = $0 { return ScriptLogic.function(of: q)?.lowercased() == "scriptstart"
                && APIProcessor.parseQuery(q)["value"].flatMap { script(named: $0)?.id } == s.id }
            return false
        }
        let sleeps = p.steps.contains { if case .sleep(let ms, _) = $0 { return ms > 0 }; return false }
        if loops && !sleeps { return "starts itself without a Sleep (would never stop)" }
        let now = ProcessInfo.processInfo.systemUptime
        recent.removeAll { now - $0.at > 1 }
        if recent.count >= 20 || recent.filter({ $0.id == s.id }).count >= 10 {
            stop(s.id)
            let msg = Lf("스크립트 %@: 1초에 너무 자주 시작되어 멈췄습니다 (반복 실행 방지)", s.name)
            e.lastMessage = msg
            return msg
        }
        recent.append((s.id, now))
        stop(s.id)
        let id = s.id, name = s.name
        tasks[id] = Task { @MainActor [weak self] in
            for step in p.steps {
                if Task.isCancelled { return }
                switch step {
                case .sleep(let ms, let line):
                    self?.running[id] = line
                    try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
                case .call(let query, let line):
                    self?.running[id] = line
                    var q = APIProcessor.parseQuery(query)
                    let fn = q.removeValue(forKey: "function") ?? ""
                    if let err = APIProcessor.performStored(fn, q, e) { e.lastMessage = Lf("스크립트 %@, %@행: %@", name, "\(line)", err) }
                }
            }
            if !Task.isCancelled { self?.running[id] = nil; self?.tasks[id] = nil }
        }
        running[id] = p.steps.isEmpty ? nil : 0
        return nil
    }

    func stop(_ id: UUID) { tasks.removeValue(forKey: id)?.cancel(); running[id] = nil }
    func stopAll() { for id in Array(tasks.keys) { stop(id) } }

    /// ScriptStart / ScriptStop / ScriptStopAll (Value = the script's name).
    func api(_ fn: String, _ value: String, _ e: SwitcherEngine) -> String? {
        switch fn {
        case "scriptstopall": stopAll(); return nil
        case "scriptstart", "scriptstop":
            guard let s = script(named: value) else { return "No script named \"\(value)\"" }
            if fn == "scriptstop" { stop(s.id); return nil }
            return start(s, engine: e)
        default: return "Unknown function"
        }
    }
}
