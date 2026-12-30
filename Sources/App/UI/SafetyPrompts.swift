import AppKit
import Combine

/// Asks before an input is closed from its tile ✕ or the tile menu (GitHub #5: inputs lost by accident).
/// "Don't ask again" turns it off; Settings › General › "Ask before closing an input" turns it back on.
/// Undo still restores the last closed input. API / Companion `RemoveInput` never asks.
enum InputCloseConfirm {
    static let key = "confirmInputClose"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static func alert(_ name: String) -> NSAlert {
        let a = NSAlert()
        a.messageText = Lf("입력 '%@'을(를) 닫을까요?", name)
        a.informativeText = L("닫은 입력은 위쪽 Undo로 되돌릴 수 있습니다.")
        a.addButton(withTitle: L("닫기")).hasDestructiveAction = true
        a.addButton(withTitle: L("취소"))
        a.showsSuppressionButton = true
        a.suppressionButton?.title = L("다시 묻지 않기")
        return a
    }

    /// `returnCancels`: a delete from a tool window (Video Cue output): Return = Cancel, and on air it asks even with
    /// "don't ask again".
    static func close(_ input: InputSource, engine: SwitcherEngine, returnCancels: Bool = false) {
        // 3.0.0: a source used by Virtual PTZ inputs always asks (they go black without it)
        let users = VirtualPTZEngine.users(of: input, in: engine)
        if ShowLock.shared.on {         // 3.0.7: held, and what it costs is said there too
            let id = input.id
            var info: [String] = []
            if engine.isOnAir(id) { info.append(L("지금 방송에 나가고 있습니다. 닫으면 검은 화면이 됩니다.")) }
            if users > 0 { info.append(Lf("가상 PTZ 입력 %@개가 이 입력의 화면을 씁니다. 닫으면 그 입력들은 검게 나옵니다.", "\(users)")) }
            return ShowLock.shared.ask(Lf("입력 닫기: %@", input.name), detail: info.joined(separator: "\n")) { if let i = engine.input(withID: id) { engine.requestRemove(i) } }
        }
        let onAir = returnCancels && engine.isOnAir(input.id)
        guard enabled || users > 0 || onAir else { engine.requestRemove(input); return }
        let a = alert(input.name)
        if onAir { a.informativeText = L("지금 방송에 나가고 있습니다. 닫으면 검은 화면이 됩니다.") + "\n" + a.informativeText }
        if returnCancels { LossConfirm.returnCancels(a) }
        if users > 0 {
            a.informativeText = Lf("가상 PTZ 입력 %@개가 이 입력의 화면을 씁니다. 닫으면 그 입력들은 검게 나옵니다.", "\(users)")
                + "\n" + a.informativeText
        }
        let done: (NSApplication.ModalResponse) -> Void = { r in
            guard r == .alertFirstButtonReturn else { return }
            if a.suppressionButton?.state == .on { UserDefaults.standard.set(false, forKey: key) }
            engine.requestRemove(input)
        }
        if let w = NSApp.keyWindow ?? FullscreenOutput.switcherWindow ?? NSApp.mainWindow, w.attachedSheet == nil {
            a.beginSheetModal(for: w, completionHandler: done)
        } else {
            NonModalAlert.show(a, focus: NSApp.isActive, done: done)    // 2.9.6: never a modal loop
        }
    }
}

/// Delete / disconnect that loses something or takes it off air: Return (and Esc) = Cancel; floating, never modal.
enum LossConfirm {
    /// Buttons: [0] does it, [1] cancels.
    static func alert(_ title: String, _ info: String, _ button: String) -> NSAlert {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = title
        a.informativeText = info
        a.addButton(withTitle: button)
        a.addButton(withTitle: L("취소"))
        returnCancels(a)
        return a
    }

    static func returnCancels(_ a: NSAlert) {
        a.layout()                              // layout() may hand Return back to the first button
        a.buttons[0].keyEquivalent = ""
        a.buttons[0].hasDestructiveAction = true
        a.buttons[1].keyEquivalent = "\r"
    }

    /// `go` runs on the yes; it looks the thing up again by id (the answer may come late).
    static func ask(_ title: String, _ info: String, _ button: String, go: @escaping () -> Void) {
        if ShowLock.shared.on { return ShowLock.shared.ask(button, detail: title + "\n" + info, go) }      // 3.0.7
        NonModalAlert.show(alert(title, info, button), id: "lossConfirm", replace: true, focus: true) { r in
            if r == .alertFirstButtonReturn { go() }
        }
    }
}

/// Option (Settings › General › On-air safety, on by default): a keyboard shortcut that starts or stops a recording or a
/// stream, stops NDI / DeckLink or goes to black, asks first. Only keys come here: the API, Companion, MIDI, X-Touch, macros and buttons don't.
enum AirKeyConfirm {
    static let id = "airKey"
    private static var asked = ""

    /// `go` runs at once when there is nothing to ask, else after the yes. The alert is a floating window without a modal
    /// loop, and takes the keyboard only while HongMix is the active app.
    static func run(_ function: String, _ q: [String: String], _ e: SwitcherEngine, go: @escaping () -> Void) {
        let fn = function.lowercased()
        func want() -> AirKey.Ask? { AirKey.ask(fn, mix: q["mix"] ?? "") { state(fn, $0, q, e) } }
        // 3.0.7: locked: a key that stops something is held on the screen; going to black and starting stay as they are
        if ShowLock.shared.on, let a = want(), a.stops, a.what != .black, a.what != .me2Black, a.what != .allBlack {
            let gen = e.projectGeneration
            return ShowLock.shared.ask(text(a).2) { if e.projectGeneration == gen, want() == a { go() } }
        }
        if ShowLock.shared.on, let what = heldOnlyByLock(fn, q, e) {
            let gen = e.projectGeneration
            return ShowLock.shared.ask(what) { if e.projectGeneration == gen, heldOnlyByLock(fn, q, e) == what { go() } }
        }
        guard SwitchSafety.asksAirKeys, let ask = want() else { return go() }
        // the same key again while its question is open: the question comes forward, no answer. Another key: its question takes the place, the first is off
        let press = ([fn] + q.sorted { $0.key < $1.key }.map { $0.key + "=" + $0.value }).joined(separator: "&")
        if press == asked, let open = NonModalAlert.showing(id) {
            if NSApp.isActive { open.window.makeKeyAndOrderFront(nil) } else { open.window.orderFront(nil) }
            return
        }
        asked = press
        let (title, info, button) = text(ask), gen = e.projectGeneration
        NonModalAlert.show(LossConfirm.alert(title, info, button), id: id, replace: true, focus: NSApp.isActive) { r in
            guard r == .alertFirstButtonReturn else { return }
            // answered late: a toggle must not do the opposite of what was asked
            guard e.projectGeneration == gen, want() == ask else { e.lastMessage = L("묻는 사이에 상태가 바뀌어 단축키를 실행하지 않았습니다"); return }
            go()
        }
    }

    /// 3.0.7: keys that never ask by themselves, but take something away that the show lock keeps. nil = nothing would stop.
    private static func heldOnlyByLock(_ fn: String, _ q: [String: String], _ e: SwitcherEngine) -> String? {
        switch fn {
        case "fullscreen", "fullscreenoff": return FullscreenOutput.shared.isShowing ? L("디스플레이 출력 끄기") : nil
        case "remotestudiodisconnect", "remotestudiotoggle": return e.remoteStudioConnected(q["value"] ?? "") ? L("연결 끊기") : nil
        case "pauserecording", "pauseresumerecording": return e.recordRows.contains { !$0.iso && $0.pausedSince == nil } ? L("녹화 일시정지") : nil
        case "pausemulticorder", "pauseresumemulticorder": return e.recordRows.contains { $0.iso && $0.pausedSince == nil } ? L("녹화 일시정지") : nil
        case "removeinput": return APIProcessor.resolveInput(q["input"], e).map { Lf("입력 닫기: %@", $0.name) }
        default: return nil
        }
    }

    private static func state(_ fn: String, _ what: AirKey.What, _ q: [String: String], _ e: SwitcherEngine) -> (on: Bool, idle: Bool) {
        let value = q["value"] ?? ""
        switch what {
        case .record:
            let all = e.outputs.filter { $0.config.kind == .record }
            return (e.anyRunning(kind: .record), all.isEmpty || all.contains { !$0.config.returnFeed && !$0.running })
        case .stream:
            let wanted: (OutputChannel) -> Bool = fn.contains("srt") ? APIProcessor.srtFilter(value)
                : APIProcessor.streamFilter(value) ?? { !$0.config.returnFeed }
            let all = e.outputs.filter { $0.config.kind == .stream && wanted($0) }
            return (all.contains { $0.running }, all.contains { !$0.running })
        case .multiCorder: return (e.multiCorderOn, !e.multiCorderOn && e.inputs.contains { $0.multiCorder })
        case .replay:
            let r = ReplayEngine.shared
            return (r.recording && r.lockedDelay == nil, !r.recording)      // locked: it refuses, nothing to ask
        case .hyperDeck:
            let h = HyperDeckEngine.shared
            let decks = (fn.hasSuffix("all") ? h.devices : [h.pick(q["device"], input: APIProcessor.resolveInput(q["input"], e)?.id)].compactMap { $0 })
                .filter { $0.enabled && $0.connected }
            return (decks.contains { $0.recording }, decks.contains { !$0.recording })
        case .external: return (e.anyExternalRunning, false)
        case .black: return (e.ftbOn, true)
        case .me2Black: return (e.me2?.ftbOn == true, e.me2 != nil)
        case .allBlack: return (e.master.ftbOn, e.me2 != nil)
        }
    }

    private static func text(_ a: AirKey.Ask) -> (String, String, String) {
        let nothing = L("키보드 단축키를 눌렀습니다. 취소하면 아무것도 바뀌지 않습니다.")
        switch (a.what, a.stops) {
        case (.record, true): return (L("녹화가 진행 중입니다. 정말 멈출까요?"), L("멈추면 지금까지 녹화한 파일이 닫힙니다."), L("녹화 멈추기"))
        case (.record, false): return (L("녹화를 시작할까요?"), nothing, L("녹화 시작"))
        case (.stream, true): return (L("스트림이 방송 중입니다. 정말 멈출까요?"), L("멈추면 시청자에게 방송이 끊깁니다."), L("스트림 멈추기"))
        case (.stream, false): return (L("송출을 시작할까요?"), nothing, L("송출 시작"))
        case (.multiCorder, true): return (L("MultiCorder가 녹화 중입니다. 정말 멈출까요?"), L("멈추면 입력별 녹화 파일이 모두 닫힙니다."), L("녹화 멈추기"))
        case (.multiCorder, false): return (L("MultiCorder 녹화를 시작할까요?"), nothing, L("녹화 시작"))
        case (.replay, true):
            let r = ReplayEngine.shared
            if (0..<2).contains(where: { r.isDelay($0) && r.delayOnAir($0) }) {
                return (L("딜레이가 출력에 나가는 중입니다. 리플레이 녹화를 멈출까요?"), L("딜레이 화면이 그 자리에서 멈춥니다. 아직 안 나간 장면은 나오지 않습니다."), L("녹화 멈추기"))
            }
            return (L("리플레이 녹화를 멈출까요?"), L("멈춘 뒤의 장면은 리플레이에 담기지 않습니다."), L("녹화 멈추기"))
        case (.replay, false): return (L("리플레이 녹화를 시작할까요?"), nothing, L("녹화 시작"))
        case (.hyperDeck, true): return (L("HyperDeck 녹화를 멈출까요?"), L("멈추면 덱이 지금 녹화하는 파일이 닫힙니다."), L("녹화 멈추기"))
        case (.hyperDeck, false): return (L("HyperDeck 녹화를 시작할까요?"), nothing, L("녹화 시작"))
        case (.external, _): return (L("EXTERNAL 출력을 멈출까요?"), L("NDI·OMT·DeckLink로 나가는 화면이 끊깁니다."), L("EXTERNAL 멈추기"))
        case (.black, _): return (L("Program을 검은 화면으로 바꿀까요? (FTB)"), nothing, L("검은 화면으로"))
        case (.me2Black, _): return (L("ME 2를 검은 화면으로 바꿀까요? (FTB)"), nothing, L("검은 화면으로"))
        case (.allBlack, _): return (L("ME 1, ME 2와 Master Overlay를 모두 검은 화면으로 바꿀까요?"), nothing, L("검은 화면으로"))
        }
    }
}

/// Option (Settings › General › On-air safety, on by default): what goes out shows a Delay, and the source picked for it does
/// not. The windows ask through this; the API and Companion never do.
enum DelaySourceConfirm {
    /// `running`: it goes out now. `go` makes the change, at once when there is nothing to ask. `kept`: a menu shows the old choice again.
    static func pick(_ name: String, running: Bool, from old: BusSource, to new: BusSource, engine: SwitcherEngine,
                     kept: @escaping () -> Void = {}, go: @escaping () -> Void) {
        ask(name, leaves: running && engine.leavesDelay(old, new), to: new, engine: engine, kept: kept, go: go)
    }

    /// `leaves`: asked only while the option is on.
    static func ask(_ name: String, leaves: @autoclosure () -> Bool, to new: BusSource, engine: SwitcherEngine,
                    kept: @escaping () -> Void = {}, go: @escaping () -> Void) {
        guard SwitchSafety.asksDelaySource, leaves() else { return go() }
        LossConfirm.ask(Lf("'%@'의 딜레이 화면을 바꿀까요?", name),
                        L("지금 딜레이가 나가고 있습니다. 고른 소스에는 딜레이가 없어서 라이브 화면이 바로 나갈 수 있습니다."), L("그래도 바꾸기")) {
            guard engine.hasSource(new) else { engine.lastMessage = L("고른 소스가 없어져서 바꾸지 않았습니다"); return }     // closed while the question was open
            go()
        }
        DispatchQueue.main.async(execute: kept)
    }

    /// Output 2-4.
    static func pick(bus: Int, _ new: BusSource, engine: SwitcherEngine) {
        pick("Output \(bus)", running: engine.busGoesOut(bus), from: .output(bus), to: new, engine: engine) { engine.setBusSource(bus, new) }
    }
}

extension OutputChannel {
    /// The source chosen in a window; asks first where the option wants it.
    func pick(_ source: BusSource?, bus: Int, engine: SwitcherEngine, then: @escaping () -> Void = {}) {
        func picture(_ s: BusSource?, _ b: Int) -> BusSource { s ?? ((2...4).contains(b) ? .output(b) : .program) }
        DelaySourceConfirm.pick(config.name, running: running, from: picture(config.source, config.bus), to: picture(source, bus), engine: engine,
                                kept: { [weak self] in self?.objectWillChange.send() }) { [weak self] in
            guard let self else { return }
            var c = self.config             // both at once: the bus alone would be on air for a moment
            c.bus = bus; c.source = source
            self.config = c
            then()
        }
    }
}

/// After a crash, the next launch says so and shows the crash report, so it can be attached to a
/// GitHub issue (GitHub #6 came without one). Only HongMix's own reports newer than the previous launch
/// count — a helper (web engine) crash, a force-quit or a power cut shows nothing.
enum CrashNotice {
    static let lastLaunchKey = "lastLaunchTime"

    static func checkOnLaunch() {
        let d = UserDefaults.standard
        let last = d.double(forKey: lastLaunchKey)
        d.set(Date().timeIntervalSince1970, forKey: lastLaunchKey)
        guard last > 0, let report = newestReport(after: last) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { show(report) }     // after the launch screen
    }

    /// 2.9.6: non-modal. `runModal()` inside this main-queue block held the main queue until someone
    /// clicked, so the control API / Companion / web remote and every `DispatchQueue.main.async` (status,
    /// tally, meters) stopped 8 s after a relaunch following a crash — exactly when the show is being saved.
    /// Now the alert is an ordinary floating window (NonModalAlert); its buttons close it.
    static func show(_ report: String) {
        NonModalAlert.show(alert((report as NSString).lastPathComponent), id: "crashNotice", replace: true) { r in
            if r == .alertFirstButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: report)]) }
        }
    }

    static func alert(_ file: String) -> NSAlert {
        let a = NSAlert()
        a.messageText = L("HongMix가 지난번에 예기치 않게 종료되었습니다")
        a.informativeText = Lf("충돌 보고서가 저장되어 있습니다. GitHub 이슈에 이 파일을 첨부해 주시면 원인을 찾는 데 큰 도움이 됩니다.\n\n%@", file)
        a.addButton(withTitle: L("보고서 보기"))
        a.addButton(withTitle: L("닫기"))
        return a
    }

    /// Newest `HongMix-….ips` / `.crash` in ~/Library/Logs/DiagnosticReports modified after `time`.
    static func newestReport(after time: Double) -> String? {
        let dir = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/DiagnosticReports")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return nil }
        let fm = FileManager.default
        return names
            .filter { $0.hasPrefix("HongMix-") && ($0.hasSuffix(".ips") || $0.hasSuffix(".crash")) }
            .map { (dir as NSString).appendingPathComponent($0) }
            .compactMap { p -> (String, Double)? in
                guard let m = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date else { return nil }
                return (p, m.timeIntervalSince1970)
            }
            .filter { $0.1 > time }
            .max { $0.1 < $1.1 }?.0
    }
}

/// 2.9.6: an alert that never holds the main queue. `NSAlert.runModal()` spins a modal loop; called from a
/// `DispatchQueue.main` block (asyncAfter, a background job's completion, an API call) it keeps that block
/// running, so the serial main queue — HTTP/TCP API, Companion, web remote, tally, status — stops until
/// someone clicks. This shows the alert as an ordinary floating window instead and calls `done` with the
/// same response `runModal()` would have returned. It works while another modal panel is up (worksWhenModal).
enum NonModalAlert {
    private static var open: [ObjectIdentifier: (alert: NSAlert, target: Target, id: String?)] = [:]

    /// Esc on a floating alert is its safe answer: the Return button where that is not the first one (Cancel on the risky
    /// questions), or the only button. AppKit gives Esc to a button only by its key, and Cancel's key is Return here.
    private static var escMonitor: Any?
    private static func watchEsc() {
        guard escMonitor == nil else { return }
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { ev in
            guard ev.keyCode == 53, ev.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  let w = ev.window, let a = open[ObjectIdentifier(w)]?.alert,
                  let safe = a.buttons.count == 1 ? a.buttons.first : a.buttons.dropFirst().first(where: { $0.keyEquivalent == "\r" })
            else { return ev }
            if !ev.isARepeat { safe.performClick(nil) }
            return nil
        }
    }

    private final class Target: NSObject {
        let done: (NSApplication.ModalResponse) -> Void
        init(_ done: @escaping (NSApplication.ModalResponse) -> Void) { self.done = done }
        @objc func press(_ sender: NSButton) {
            guard let w = sender.window else { return }
            w.orderOut(nil)
            let key = open.first { $0.value.alert.window === w }?.key
            if let key { open[key] = nil }
            done(NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + sender.tag))
        }
    }

    /// The alert with this id, if one is showing.
    static func showing(_ id: String) -> NSAlert? { open.values.first { $0.id == id }?.alert }

    /// Takes it away unanswered.
    static func dismiss(_ id: String) {
        guard let o = open.first(where: { $0.value.id == id }) else { return }
        o.value.alert.window.orderOut(nil)
        open[o.key] = nil
    }

    /// Shows `a` floating, without a modal loop. `focus`: make it key (the operator just acted, so Return /
    /// Esc answer it); otherwise it is only ordered front and never takes focus from the switcher.
    /// `id`: one alert per id — a second call brings the first forward (or replaces it with `replace`).
    static func show(_ a: NSAlert, id: String? = nil, replace: Bool = false, focus: Bool = false,
                     done: @escaping (NSApplication.ModalResponse) -> Void = { _ in }) {
        if let id, let old = open.first(where: { $0.value.id == id }) {
            guard replace else {
                if focus { old.value.alert.window.makeKeyAndOrderFront(nil) } else { old.value.alert.window.orderFront(nil) }
                return
            }
            old.value.alert.window.orderOut(nil)
            open[old.key] = nil
        }
        if a.buttons.isEmpty { a.addButton(withTitle: L("닫기")) }
        let t = Target(done)
        for (i, b) in a.buttons.enumerated() {
            b.tag = i
            b.target = t
            b.action = #selector(Target.press(_:))
        }
        let keys = a.buttons.map(\.keyEquivalent)      // 3.0.1: layout() may give Return back to the first button —
        a.layout()                                     // keep the caller's choice (Return = Cancel on the risky questions)
        for (b, k) in zip(a.buttons, keys) { b.keyEquivalent = k }
        let w = a.window
        if let id { w.identifier = NSUserInterfaceItemIdentifier(id) }
        w.level = .floating
        (w as? NSPanel)?.worksWhenModal = true
        w.center()
        open[ObjectIdentifier(w)] = (a, t, id)
        watchEsc()
        // 3.0.1: the focused button answers Space — make it the Return button (the caller's safe choice, e.g. Cancel),
        // never the first (risky) one: an operator's Space-to-cut must not press [Continue]
        if let safe = a.buttons.first(where: { $0.keyEquivalent == "\r" }) {
            w.initialFirstResponder = safe; w.makeFirstResponder(safe)
        }
        if focus { w.makeKeyAndOrderFront(nil) } else { w.orderFront(nil) }
    }
}
