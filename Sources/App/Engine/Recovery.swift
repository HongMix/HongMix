import Foundation
import AppKit

/// Auto recovery (2.8.4, Settings › General › Crash safety net, needs Backstage).
///  • HongMix writes what is live (live-state.json) and a heartbeat (heartbeat.json, from a background thread).
///  • Backstage restarts HongMix when it crashed (as before) or froze — main thread and picture both stopped
///    (HangJudge) — and passes `--recovered`.
///  • The restarted HongMix brings back outputs, overlays and playheads (RecoveryModel) with a banner that can cancel.
/// A normal quit marks the state clean, so nothing is ever brought back after Quit.
enum RecoveryFiles {
    static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("HongMix")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var liveURL: URL { dir.appendingPathComponent("live-state.json") }
    static var heartbeatURL: URL { dir.appendingPathComponent("heartbeat.json") }

    static func readLive() -> LiveState? {
        guard let d = try? Data(contentsOf: liveURL) else { return nil }
        return try? JSONDecoder().decode(LiveState.self, from: d)
    }

    static func readHeartbeat() -> Heartbeat? {
        guard let d = try? Data(contentsOf: heartbeatURL) else { return nil }
        return try? JSONDecoder().decode(Heartbeat.self, from: d)
    }
}

/// HongMix side: heartbeat and live state, while Backstage is on.
final class RecoveryWriter {
    static let shared = RecoveryWriter()

    private weak var engine: SwitcherEngine?
    private let lock = NSLock()
    private var mainBeat: Double = Date().timeIntervalSince1970
    // high priority: a heartbeat starved on a busy Mac must not look like a frozen HongMix
    private var beatQueue = DispatchQueue(label: "hongmix.recovery.heartbeat", qos: .userInteractive)
    private var beatTimer: DispatchSourceTimer?
    private var mainTimer: Timer?
    private var stateTimer: Timer?
    private var lastState: LiveState?
    private let ioQueue = DispatchQueue(label: "hongmix.recovery.state", qos: .utility)

    /// Main thread: after launch and whenever the crash safety net settings change.
    func sync(engine: SwitcherEngine) {
        self.engine = engine
        let on = Backstage.enabled
        if on && beatTimer == nil { startHeartbeat() }
        if !on && beatTimer != nil { stopHeartbeat() }
        let live = on && RecoverySettings.resume
        if live && stateTimer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.writeState() }
            RunLoop.main.add(t, forMode: .common)
            stateTimer = t
            writeState()
        }
        if !live, let t = stateTimer {
            t.invalidate()
            stateTimer = nil
            lastState = nil
            try? FileManager.default.removeItem(at: RecoveryFiles.liveURL)
        }
    }

    private func startHeartbeat() {
        let m = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.lock.lock(); self.mainBeat = Date().timeIntervalSince1970; self.lock.unlock()
        }
        RunLoop.main.add(m, forMode: .common)      // also while a menu is open or a window is dragged
        mainTimer = m
        let t = DispatchSource.makeTimerSource(queue: beatQueue)
        t.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(100))
        let pid = getpid()
        let enc = JSONEncoder()
        let url = RecoveryFiles.heartbeatURL
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock(); let main = self.mainBeat; self.lock.unlock()
            let b = Heartbeat(pid: pid, wrote: Date().timeIntervalSince1970, main: main, render: SwitcherEngine.renderFrames)
            if let d = try? enc.encode(b) { try? d.write(to: url, options: .atomic) }
        }
        t.resume()
        beatTimer = t
    }

    private func stopHeartbeat() {
        beatTimer?.cancel()
        beatTimer = nil
        mainTimer?.invalidate()
        mainTimer = nil
        try? FileManager.default.removeItem(at: RecoveryFiles.heartbeatURL)
    }

    /// What is live now (main thread).
    static func capture(_ e: SwitcherEngine) -> LiveState {
        var s = LiveState()
        s.pid = getpid()
        s.outputs = e.outputs.filter { $0.running }.map(\.id)
        s.multiCorder = e.multiCorderOn
        s.multiCorderOnly = e.multiCorderOnly
        s.paused = e.recordRows.filter { $0.pausedSince != nil }.map(\.id)
        s.replay = ReplayEngine.shared.recording
        for c in 0..<SwitcherEngine.overlayCount where e.overlayOn[c] {
            if let id = e.overlayIDs[c] { s.overlays[c + 1] = id }
        }
        s.ftb = e.ftbOn
        s.program = e.programID
        s.below = e.belowProgram
        s.me2Program = e.me2?.programID
        if let m = e.me2 {
            for c in 0..<MEPanel.overlayCount where m.overlayOn[c] { if let id = m.overlayIDs[c] { s.me2Overlays[c + 1] = id } }
            s.me2FTB = m.ftbOn
            for c in 0..<MasterState.overlayCount where e.master.overlayOn[c] {
                if let id = e.master.overlayIDs[c] { s.masterOverlays[c + 1] = id }
            }
            s.masterFTB = e.master.ftbOn
        }
        for i in e.inputs where i.duration > 0 {
            s.media[i.id] = LiveState.Media(playing: i.playing, position: i.position)
        }
        return s
    }

    private func writeState() {
        guard let e = engine, !RecoveryModel.shared.restoring else { return }   // keep the old state until restored
        let s = Self.capture(e)
        // playheads move all the time: write those every 5 s, a change of what is live at once
        if let last = lastState, last.sameLive(as: s), Int(Date().timeIntervalSince1970) % 5 != 0 { return }
        lastState = s
        ioQueue.async {
            if let d = try? JSONEncoder().encode(s) { try? d.write(to: RecoveryFiles.liveURL, options: .atomic) }
        }
    }

    /// Every quit path, before outputs close: no more heartbeat, so a long shutdown (recordings finishing) is never
    /// taken for a freeze.
    func quitting() {
        stopHeartbeat()
    }

    /// Normal quit: nothing to bring back. Synchronous (the process ends right after).
    func markClean() {
        stateTimer?.invalidate(); stateTimer = nil
        ioQueue.sync {}
        var s = RecoveryFiles.readLive() ?? LiveState()
        s.pid = getpid()
        s.clean = true
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: RecoveryFiles.liveURL, options: .atomic) }
        stopHeartbeat()
    }
}

/// After Backstage restarted HongMix: brings back what was live, shown in a banner that can cancel it.
final class RecoveryModel: ObservableObject {
    static let shared = RecoveryModel()

    enum Phase: Equatable { case idle, restoring, done(String), failed(String) }
    @Published private(set) var phase: Phase = .idle
    private(set) var pending: LiveState?
    private var started: [UUID] = []
    private var startedMultiCorder = false
    private var startedReplay = false
    private var cancelled = false
    /// seconds to let inputs reconnect before outputs start again
    var settle: TimeInterval = 2

    var restoring: Bool { phase == .restoring }

    /// applicationWillFinishLaunching, before the main window appears and a new state is written.
    func loadPending() {
        // the dead HongMix's heartbeat must not be judged as ours while we start
        try? FileManager.default.removeItem(at: RecoveryFiles.heartbeatURL)
        guard CommandLine.arguments.contains(RecoverySettings.relaunchedFlag), RecoverySettings.resume,
              let s = RecoveryFiles.readLive(), !s.clean, s.pid != getpid(), s.hasLive else { return }
        if s.pid > 0 && kill(s.pid, 0) == 0 { return }          // that HongMix still runs: never two on air
        pending = s
        phase = .restoring
        AppLog.info("Recovery: restarted after a crash or freeze — bringing back \(s.outputs.count) outputs, \(s.overlays.count) overlays")
    }

    /// After the launch screen (AfterLaunch).
    func resume(_ engine: SwitcherEngine) {
        guard let s = pending else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + settle) { [weak self, weak engine] in
            guard let self, let engine, !self.cancelled else { return }
            self.apply(s, engine)
        }
    }

    private func apply(_ s: LiveState, _ e: SwitcherEngine) {
        var parts: [String] = []
        var failed: [String] = []
        e.restoreProgram(me1: s.program, me2: s.me2Program, below: s.below)
        for (id, m) in s.media {
            guard let i = e.input(withID: id) else { continue }
            if m.position > 0.5 { i.seek(seconds: m.position) }
            i.playing = m.playing
        }
        var n = 0
        for (ch, id) in s.overlays.sorted(by: { $0.key < $1.key }) where e.input(withID: id) != nil {
            e.overlayIn(ch, id)
            n += 1
        }
        TitleDeskEngine.shared.recovered(s.overlays)
        // ME 2 (back on from the project) and the Master: overlays as they were
        if e.me2 != nil {
            for (ch, id) in s.me2Overlays.sorted(by: { $0.key < $1.key }) where e.input(withID: id) != nil {
                e.me2OverlayIn(ch, id)
                n += 1
            }
            for (ch, id) in s.masterOverlays.sorted(by: { $0.key < $1.key }) where e.input(withID: id) != nil {
                e.masterOverlayIn(ch, id)
                n += 1
            }
        }
        if n > 0 { parts.append(Lf("오버레이 %@개", "\(n)")) }
        // fade to black at once (no fade-in of live picture before the outputs start)
        let blacks = e.restoreFadeToBlack(me1: s.ftb, me2: s.me2FTB, master: s.masterFTB)
        if blacks > 0 { parts.append("FTB") }
        for id in s.outputs {
            guard let o = e.outputs.first(where: { $0.id == id }) else { continue }
            if o.running { continue }
            if let err = e.startOutput(o) {
                failed.append("\(o.config.name): \(err)")
                o.pausesLate = o.waitsForDisk && s.paused.contains(id)
            } else {
                if s.paused.contains(id) { o.setPaused(true) }      // 3.0.7: it was paused: the new file waits as well
                started.append(id)
                parts.append(o.config.name)
            }
        }
        if s.multiCorder && !e.multiCorderOn {
            if let err = e.startMultiCorder(only: s.multiCorderOnly.map(Set.init), paused: Set(s.paused)) { failed.append(err) }
            startedMultiCorder = e.multiCorderOn
            if e.multiCorderOn { parts.append("MultiCorder") }
        }
        // 2.9.3: instant replay recording comes back too (it was left off after a crash)
        if s.replay && !ReplayEngine.shared.recording {
            if let err = ReplayEngine.shared.startRecording() { failed.append("Replay: \(err)") }
            else { startedReplay = true; parts.append("Replay") }
        }
        pending = nil
        let text = parts.isEmpty ? L("되살릴 출력이 없습니다") : parts.joined(separator: " · ")
        AppLog.info("Recovery: restored \(text)" + (failed.isEmpty ? "" : " — failed: \(failed.joined(separator: "; "))"))
        show(text, failed)
        // the recorders open their files after this: one that could not is said here too, not "restored"
        let shown = phase
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak e] in
            guard let self, let e, self.phase == shown else { return }
            var late = failed
            for id in self.started { if let o = e.outputs.first(where: { $0.id == id }), let f = o.fault { late.append("\(o.config.name): \(f)") } }
            if self.startedMultiCorder, let f = e.multiCorderError, !late.contains(f) { late.append(f) }
            if late != failed {
                AppLog.info("Recovery: failed after the start: \(late.joined(separator: "; "))")
                self.show(text, late)
            }
        }
    }

    private func show(_ text: String, _ failed: [String]) {
        let p: Phase = failed.isEmpty ? .done(text) : .failed(text + " — " + failed.joined(separator: ", "))
        phase = p
        DispatchQueue.main.asyncAfter(deadline: .now() + (failed.isEmpty ? 12 : 60)) { [weak self] in
            if self?.phase == p { self?.phase = .idle }
        }
    }

    /// Banner: Cancel. Before the restore: nothing starts. After: the outputs it started stop again.
    func cancel(_ engine: SwitcherEngine) {
        cancelled = true
        pending = nil
        for id in started {
            if let o = engine.outputs.first(where: { $0.id == id }), o.running { engine.stopOutput(o) }
        }
        // also those that only wait for their disk
        for o in engine.outputs where o.waitsForDisk { engine.stopOutput(o) }
        if startedMultiCorder || !engine.multiCorderOn { engine.stopMultiCorder() }
        if startedReplay || !ReplayEngine.shared.recording { ReplayEngine.shared.stopRecording() }
        startedReplay = false
        started = []
        startedMultiCorder = false
        AppLog.info("Recovery: cancelled by the operator")
        phase = .idle
    }

    func dismiss() { if !restoring { phase = .idle } }

    /// Screenshots.
    func preview(_ p: Phase) { phase = p }
}

/// Backstage side: frozen check and its report.
final class FreezeWatch {
    private var judge = HangJudge(limit: 10)
    private var reported = false
    private var killing = false
    private var uiOnlyLogged = false

    /// Backstage's 0.5 s tick. `canRestart`: the relaunch budget still allows a restart (never kill without one).
    func check(pid: Int32, canRestart: Bool) {
        if killing { return }
        guard RecoverySettings.hang, pid > 0 else { judge = HangJudge(limit: TimeInterval(RecoverySettings.hangSeconds)); return }
        judge.limit = TimeInterval(RecoverySettings.hangSeconds)
        let v = judge.check(now: Date().timeIntervalSince1970, beat: RecoveryFiles.readHeartbeat(), alive: kill(pid, 0) == 0, watched: pid)
        switch v {
        case .ok:
            uiOnlyLogged = false
        case .uiOnly:
            if !uiOnlyLogged { AppLog.info("Backstage: HongMix's window is not responding but the picture still runs — left alone") }
            uiOnlyLogged = true
        case .frozen:
            guard canRestart else {
                if !uiOnlyLogged { AppLog.error("Backstage: HongMix looks frozen, but the restart limit is used up — left running") }
                uiOnlyLogged = true
                return
            }
            killing = true
            let before = RecoveryFiles.readHeartbeat()
            AppLog.error("Backstage: HongMix frozen (no window, no picture for \(RecoverySettings.hangSeconds) s) — restarting")
            let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let folder = (Blackbox.folder as NSString).appendingPathComponent("\(df.string(from: Date()))_frozen")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                // where it was stuck, for the bug report (1 s, cut off after 3 s: the show matters more than the
                // report), then end it — Backstage's exit watch restarts it
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
                p.arguments = ["\(pid)", "1", "-file", (folder as NSString).appendingPathComponent("sample.txt")]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                if (try? p.run()) != nil {
                    let deadline = Date().addingTimeInterval(3)
                    while p.isRunning && Date() < deadline { usleep(100_000) }
                    if p.isRunning { p.terminate() }
                }
                // moved again while we sampled (it was only slow): leave it running
                let after = RecoveryFiles.readHeartbeat()
                if let a = after, let b = before, a.pid == pid, a.render != b.render || a.main > b.main + 0.5 {
                    AppLog.info("Backstage: HongMix recovered by itself — not restarted")
                } else {
                    kill(pid, SIGKILL)
                }
                DispatchQueue.main.async { self?.killing = false; self?.judge = HangJudge(limit: TimeInterval(RecoverySettings.hangSeconds)) }
            }
        }
    }
}
