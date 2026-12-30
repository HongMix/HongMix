import AppKit

// 3.0.7 (승훈): recordings that rest and go on in the same file: the normal ones and each MultiCorder input. Not Replay.
// The pause itself is made in mc_output.c (mc_output_pause).

/// One recording that runs, as the box above REC lists it.
struct RecordRow: Identifiable, Equatable {
    let id: UUID, name: String
    let iso: Bool                   // MultiCorder's recording of one input
    let since: Date?                // moved on by its pauses: now - since = recorded time; nil = it has stopped by itself
    let pausedSince: Date?
    static func clock(_ since: Date?, _ now: Date) -> String {
        let t = since.map { max(0, Int(now.timeIntervalSince($0))) } ?? 0
        return String(format: "%02d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
    }
    /// 05:12, with hours only when there are some.
    static func rest(_ since: Date, _ now: Date) -> String {
        let t = max(0, Int(now.timeIntervalSince(since)))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%02d:%02d", t / 60, t % 60)
    }
}

extension SwitcherEngine {
    /// Main thread: everything that records or is paused, in the order of the settings and of the inputs.
    var recordRows: [RecordRow] {
        let now = Date()
        var r = outputs.filter { $0.config.kind == .record && $0.running && !$0.config.returnFeed }
            .map { RecordRow(id: $0.id, name: $0.config.name, iso: false, since: $0.liveSince, pausedSince: $0.pausedSince) }
        guard multiCorderOn else { return r }
        for i in inputs {
            guard let run = isoRuns[i.id] else { continue }
            let since = run.pausedSince.map { run.started.addingTimeInterval(now.timeIntervalSince($0)) } ?? run.started
            r.append(RecordRow(id: i.id, name: i.name, iso: true, since: isoFaults[i.id] == nil ? since : nil, pausedSince: run.pausedSince))
        }
        return r
    }

    /// Pauses these recordings, or goes on with them in the same files. Those that are that way already stay.
    func pauseRecordings(_ on: Bool, _ rows: [RecordRow]) {
        var n = pauseMultiCorder(on, rows.filter(\.iso).map(\.id))
        for r in rows where !r.iso { if outputs.first(where: { $0.id == r.id })?.setPaused(on) == true { n += 1 } }
        guard n > 0 else { return }
        if !on, !recordRows.contains(where: { $0.pausedSince != nil }) { NonModalAlert.dismiss(PauseReminder.id) }      // answered
        let m = recordingSafety.pauseMinutes
        lastMessage = !on ? L("같은 파일에 이어서 녹화합니다") : L("녹화를 일시정지했습니다") + (m > 0 ? " · " + Lf("%@분이 지나면 알려 줍니다", "\(m)") : "")
        switchEvents.send()
    }

    /// Ends one recording; the others go on.
    func endRecording(_ r: RecordRow) {
        if r.iso { endMultiCorder(r.id) }
        else if let o = outputs.first(where: { $0.id == r.id }), o.running { stopOutput(o) }
    }
}

/// "Still paused": once per pause, after the minutes set in Recording safety. Never takes the keyboard from the switcher.
enum PauseReminder {
    static let id = "recordPaused"
    static func alert(_ rows: [RecordRow], minutes: Int) -> NSAlert {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = Lf("녹화가 %@분째 일시정지 상태입니다", "\(minutes)")
        a.informativeText = rows.prefix(6).map(\.name).joined(separator: ", ") + (rows.count > 6 ? Lf(" 외 %@개", "\(rows.count - 6)") : "")
            + "\n" + L("일시정지 동안의 영상과 오디오는 파일에 녹화되지 않습니다.")
        a.addButton(withTitle: L("녹화 재개"))
        a.addButton(withTitle: L("일시정지 유지"))
        a.layout()                      // no key answers it by accident; Esc = goes on resting
        a.buttons[0].keyEquivalent = ""
        a.buttons[1].keyEquivalent = "\r"
        return a
    }
    static func show(_ rows: [RecordRow], minutes: Int, engine: SwitcherEngine) {
        engine.lastMessage = Lf("녹화가 %@분째 일시정지 상태입니다", "\(minutes)")
        let ids = Set(rows.map(\.id))
        NonModalAlert.show(alert(rows, minutes: minutes), id: id, replace: true) { [weak engine] r in
            guard r == .alertFirstButtonReturn, let engine else { return }
            engine.pauseRecordings(false, engine.recordRows.filter { ids.contains($0.id) && $0.pausedSince != nil })
        }
    }
}
