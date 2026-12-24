import AppKit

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

    static func close(_ input: InputSource, engine: SwitcherEngine) {
        // 3.0.0: a source used by Virtual PTZ inputs always asks (they go black without it)
        let users = VirtualPTZEngine.users(of: input, in: engine)
        guard enabled || users > 0 else { engine.requestRemove(input); return }
        let a = alert(input.name)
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
        // 3.0.1: the focused button answers Space — make it the Return button (the caller's safe choice, e.g. Cancel),
        // never the first (risky) one: an operator's Space-to-cut must not press [Continue]
        if let safe = a.buttons.first(where: { $0.keyEquivalent == "\r" }) {
            w.initialFirstResponder = safe; w.makeFirstResponder(safe)
        }
        if focus { w.makeKeyAndOrderFront(nil) } else { w.orderFront(nil) }
    }
}
