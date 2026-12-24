import CoreGraphics
import Foundation

/// 3.0.2: the Encoding Test by itself. On a Mac without a result the Pre-show Check opens with a welcome, measures (it can't be closed
/// meanwhile) and goes on to the check. A result taken on battery, hot, under another macOS or in an older way stays in use and is
/// taken again once, quietly, while the Mac is on power and nobody is at it. Anything that goes out comes first (stopForWork).
final class FirstRunTest: ObservableObject {
    static let shared = FirstRunTest()
    enum Phase: String { case welcome, measuring }
    enum Plan: String { case nothing, first, quiet }
    /// What the Pre-show Check shows instead of the check.
    @Published private(set) var phase: Phase?
    /// The check that follows ends with "Get Started".
    @Published private(set) var justDone = false
    /// Started from here and not by a button: also gives way to a picture on another monitor.
    private(set) var byItself = false
    private weak var engine: SwitcherEngine?
    private var idle: Timer?, round = 0, pendingAgain: String?

    private static let failedKey = "encoderTestFailed", againKey = "encoderTestAgain"
    private static var d: UserDefaults { .standard }
    /// HONGMIX_QC_FIRSTRUN: off = never (other tests must not be disturbed), nowindow = all of it, the window stays off the screen.
    private static let qc = ProcessInfo.processInfo.environment["HONGMIX_QC_FIRSTRUN"] ?? ""
    /// "nowindow:<seconds>": as if the test had got stuck after that long;
    /// ":wait" behind it: measures only after the welcome, to compare.
    static var showsWindow: Bool { !qc.hasPrefix("nowindow") }
    static let welcome = 5.0
    private static let waits = qc.hasSuffix(":wait")
    private static let most = qc.split(separator: ":").dropFirst().first.flatMap { Double($0) } ?? 90.0

    /// `failed`: how often it went through without an answer; twice is enough.
    static func plan(has: Bool, failed: Int, again: Bool) -> Plan { has ? (again ? .quiet : .nothing) : failed < 2 ? .first : .nothing }
    /// Why the kept result should be taken again; nil = it is fine, or that was tried already.
    private var again: String? {
        guard let s = EncoderTestRun.shared.saved, EncoderTestRun.shared.speeds != nil else { return nil }
        let v = s.speeds
        guard v.battery || v.lowPower || v.hot || s.system != EncoderTestRun.system || (s.method ?? 1) != EncoderTest.method else { return nil }
        let why = Self.mark(s)
        return Self.d.string(forKey: Self.againKey) == why ? nil : why
    }
    private static func mark(_ s: EncoderTestRun.Saved) -> String { "\(Int(s.date.timeIntervalSince1970)) \(EncoderTest.method) \(EncoderTestRun.system)" }
    var planNow: Plan { Self.plan(has: EncoderTestRun.shared.speeds != nil, failed: Self.d.integer(forKey: Self.failedKey), again: again != nil) }

    /// Something goes out, or a picture is on a monitor or in an output window.
    private func outputs(_ e: SwitcherEngine) -> Bool {
        EncoderTestRun.shared.busy(e) || e.showsOnScreens || OutputWindows.shared.openCount > 0
    }

    /// When the Pre-show Check is due. true = it opens here, with the welcome.
    func launched(_ e: SwitcherEngine) -> Bool {
        guard Self.qc != "off" else { return false }
        engine = e
        let p = planNow, now = !outputs(e) && RecoveryModel.shared.pending == nil
        AppLog.info("Encoder Test at launch: \(p.rawValue)" + (now ? "" : ", something is running: not now"))
        if p == .quiet { waitForIdle() }
        guard p == .first, now, !EncoderTestRun.shared.running else { return false }
        phase = .welcome; round += 1
        let n = round
        StartupCheckWindow.show(engine: e)
        // it measures behind the welcome already
        after(Self.waits ? Self.welcome : 0.5, n) { [weak self] in
            guard let self, let e = self.engine else { return }
            guard !self.outputs(e) else { return self.end() }
            self.byItself = true
            EncoderTestRun.shared.start(e)
            guard EncoderTestRun.shared.running else { self.byItself = false; return self.end() }
            // never shut in: whatever happens to the test, the check follows
            self.after(Self.most, n) { [weak self] in
                guard let self else { return }
                AppLog.error("Encoder Test: no answer in time, going on without it")
                self.failed(); self.end()
                EncoderTestRun.shared.cancel()
            }
        }
        after(Self.welcome + 0.1, n) { [weak self] in self?.phase = .measuring }
        return true
    }
    /// "I need to go live now": no test, no check, straight to the switcher; measured at the next launch.
    func skip() {
        AppLog.info("Encoder Test: the operator has to go live")
        end()
        EncoderTestRun.shared.cancel()
        StartupCheckWindow.close()
    }
    private func after(_ s: Double, _ n: Int, _ f: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in if self?.round == n { f() } }
    }
    private func failed() { Self.d.set(Self.d.integer(forKey: Self.failedKey) + 1, forKey: Self.failedKey) }
    private func end() {
        guard phase != nil else { return }
        phase = nil; byItself = false; justDone = true; round += 1
        if let engine { StartupCheckWindow.introDone(engine) }
    }
    func closed() { justDone = false }

    // Called by EncoderTestRun (main thread)
    func finished(ok: Bool, cancelled: Bool) {
        byItself = false
        let why = pendingAgain; pendingAgain = nil
        if ok {
            Self.d.removeObject(forKey: Self.failedKey)
            // also when this one was taken on battery or hot again: one more try and no more
            if why != nil, let s = EncoderTestRun.shared.saved { Self.d.set(Self.mark(s), forKey: Self.againKey) }
        } else if !cancelled, phase != nil { failed() }
        end()
    }
    /// Something real was started: the check shows at once; measured at the next launch.
    func stopped() { byItself = false; pendingAgain = nil; end() }
    /// A picture opens on a monitor while it measures by itself.
    func screenOpens() { if byItself { EncoderTestRun.shared.stopForWork() } }

    // MARK: again, quietly

    private func waitForIdle() {
        guard idle == nil else { return }
        idle = Timer.scheduledTimer(withTimeInterval: Self.qc.isEmpty ? 60 : 2, repeats: true) { [weak self] _ in self?.lookForIdle() }
    }
    private func lookForIdle() {
        guard let e = engine, let why = again else { idle?.invalidate(); idle = nil; return }
        let p = ProcessInfo.processInfo
        guard phase == nil, !EncoderTestRun.shared.running, !outputs(e), !EncoderTestRun.onBattery, !p.isLowPowerModeEnabled,
              p.thermalState == .nominal || p.thermalState == .fair,
              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) > (Self.qc.isEmpty ? 300 : 5) else { return }
        byItself = true
        EncoderTestRun.shared.start(e)
        guard EncoderTestRun.shared.running else { byItself = false; return }
        AppLog.info("Encoder Test: again while nothing is going on")
        pendingAgain = why
    }

    /// QC hook and pictures.
    func test(_ v: String) -> String {
        if v.hasPrefix("phase=") { phase = Phase(rawValue: String(v.dropFirst(6))) }
        if v == "close" { StartupCheckWindow.close() }
        if v == "skip" { skip() }
        let r = EncoderTestRun.shared
        return "phase \(phase?.rawValue ?? "-") plan \(planNow.rawValue) running \(r.running) byItself \(byItself) has \(r.speeds != nil) failed \(Self.d.integer(forKey: Self.failedKey)) again \(again != nil) date \(r.saved.map { "\(Int($0.date.timeIntervalSince1970))" } ?? "-") window \(StartupCheckWindow.canClose.map { $0 ? "closable" : "fixed" } ?? "none")"
    }
}
