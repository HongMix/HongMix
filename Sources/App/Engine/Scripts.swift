import Foundation

/// Named scripts (vMix Web Scripting format, see ScriptLogic) started by ScriptStart from a shortcut, MIDI,
/// Companion, a trigger, the rundown, the API or the Scripts window. Global like the shortcuts (not per project).
struct UserScript: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var text = ""
}

final class ScriptManager: ObservableObject {
    static let shared = ScriptManager()
    @Published var items: [UserScript] = [] { didSet { save() } }
    /// Running scripts: id → the line now running (main thread).
    @Published private(set) var running: [UUID: Int] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]

    private init() {
        if let d = UserDefaults.standard.data(forKey: "userScripts"),
           let s = try? JSONDecoder().decode([UserScript].self, from: d) { items = s }
    }
    private func save() {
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
                    if let err = APIProcessor.perform(fn, q, e) { e.lastMessage = Lf("스크립트 %@, %@행: %@", name, "\(line)", err) }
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
