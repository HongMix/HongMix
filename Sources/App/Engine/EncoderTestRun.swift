import Foundation
import IOKit.ps
import SwiftUI

/// 3.0.2 Encoder Test in the app: runs only when asked, while nothing is recorded, sent out or kept for Replay, and gives way at once
/// to whatever is started meanwhile. The result belongs to one Mac and one way of measuring; under another macOS it stays in use until it
/// was taken again. FirstRunTest starts it by itself.
final class EncoderTestRun: ObservableObject {
    static let shared = EncoderTestRun()
    struct Saved: Codable { var model: String, system: String, app: String, date: Date, speeds: EncoderSpeeds, chip: String? = nil, method: Int? = nil }
    @Published private(set) var running = false
    @Published private(set) var secondsLeft = 0
    @Published private(set) var note: String?
    @Published private(set) var saved: Saved?
    private var test: EncoderTest?, finished: DispatchSemaphore?
    static let seconds = 40.0
    private static let key = "encoderTest"
    private static func sys(_ name: String) -> String {
        var b = [CChar](repeating: 0, count: 128), n = b.count
        return sysctlbyname(name, &b, &n, nil, 0) == 0 ? String(cString: b) : ""
    }
    static let model = sys("hw.model"), chip = sys("machdep.cpu.brand_string")
    static let system = ProcessInfo.processInfo.operatingSystemVersionString

    private init() {
        saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        checkEngines()
    }
    /// The app shares encoders out itself only where the test found what it goes by: two engines, filled by the number of pixels.
    private func checkEngines() {
        let chip = Int(mc_output_video_engines())
        var found: Int32 = 0
        if let s = speeds {
            // left to macOS only where it was measured to go by something else: with all encoders on one engine, half of the pictures were lost
            found = s.byPixels == false ? -1 : s.byPixels == true && s.engines == 2 && !olderSystem ? 1 : 0        // another macOS may go by something else
            if s.engines != chip || found < 0 { AppLog.info("Video engines: \(chip) by the chip's name, \(s.engines) found, by pixels \(s.byPixels.map { "\($0)" } ?? "unknown"): " + (found < 0 ? "macOS shares them out" : "shared out as before")) }
        }
        mc_output_engines_checked(found)
        EncodeLoad.placed = mc_output_places_encoders() != 0
    }

    /// Only a result of this Mac.
    var speeds: EncoderSpeeds? { saved.flatMap { $0.model == Self.model && ($0.chip ?? Self.chip) == Self.chip ? $0.speeds : nil } }
    /// Measured before macOS was updated: still the best there is.
    var olderSystem: Bool { speeds != nil && saved?.system != Self.system }
    var outdated: Bool { saved != nil && speeds == nil }

    func busy(_ e: SwitcherEngine) -> Bool { e.anyOutputRuns || e.remoteOutputs.contains { $0.running } || ReplayEngine.shared.recording }

    func start(_ e: SwitcherEngine) {
        guard !running else { return }
        guard !busy(e) else { note = L("녹화·송출·출력·리플레이를 모두 끈 뒤에 할 수 있습니다."); return }
        guard SideScreen.shared.pixels == 0 else { note = L("아이패드 화면(Sidecar) 연결을 끊은 뒤에 할 수 있습니다. 연결된 채로 재면 결과가 틀립니다."); return }
        let t = EncoderTest(), done = DispatchSemaphore(value: 0), from = Date()
        test = t; finished = done; note = nil; running = true; secondsLeft = Int(Self.seconds)
        t.progress = { step in
            let left = max(1, Int((Self.seconds * (1 - step.done)).rounded()))
            DispatchQueue.main.async { [weak self] in if self?.test === t { self?.secondsLeft = left } }
        }
        AppLog.info("Encoder Test: started")
        Thread.detachNewThread {
            mc_output_side_free()
            var r = t.measure(); done.signal()
            r?.battery = Self.onBattery; r?.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            r?.hot = [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
            let result = r
            DispatchQueue.main.async { [weak self] in
                guard let self, self.test === t else { return }
                self.test = nil; self.finished = nil; self.running = false
                guard let r = result, !t.isCancelled else {
                    AppLog.info("Encoder Test: " + (t.isCancelled ? "cancelled" : "no result"))
                    if !t.isCancelled { self.note = L("이 맥에서는 잴 수 없었습니다.") }
                    else if SideScreen.shared.pixels > 0 { self.note = L("아이패드 화면(Sidecar) 연결을 끊은 뒤에 할 수 있습니다. 연결된 채로 재면 결과가 틀립니다.") }
                    FirstRunTest.shared.finished(ok: false, cancelled: t.isCancelled)
                    return
                }
                self.keep(Saved(model: Self.model, system: Self.system, app: AppInfo.version, date: Date(), speeds: r, chip: Self.chip, method: EncoderTest.method))
                FirstRunTest.shared.finished(ok: true, cancelled: false)
                AppLog.info(String(format: "Encoder Test: done in %.0f s, ", Date().timeIntervalSince(from)) + Self.counts(r, fps: 60000.0 / 1001).map { "\($0.name) \($0.most)" }.joined(separator: ", "))
            }
        }
    }
    func keep(_ s: Saved?) {
        saved = s
        if let d = s.flatMap({ try? JSONEncoder().encode($0) }) { UserDefaults.standard.set(d, forKey: Self.key) } else { UserDefaults.standard.removeObject(forKey: Self.key) }
        checkEngines()
    }
    func cancel() { test?.cancel() }
    static var onBattery: Bool { IOPSGetProvidingPowerSourceType(IOPSCopyPowerSourcesInfo()?.takeRetainedValue())?.takeUnretainedValue() as String? == kIOPMBatteryPowerKey }

    /// Something really starts: it comes first. Waits until the test has let go of the encoders, half a second at most.
    func stopForWork() {
        guard let t = test else { return }
        let from = Date()
        t.cancel()
        _ = finished?.wait(timeout: .now() + 0.5)
        test = nil; finished = nil; running = false
        note = L("다른 작업을 먼저 켜서 테스트를 멈췄습니다.")
        AppLog.info(String(format: "Encoder Test: stopped, something else was started (waited %.0f ms)", Date().timeIntervalSince(from) * 1000))
        FirstRunTest.shared.stopped()
    }

    /// `safe`: within the range that loses nothing (85 %); `most`: up to 100 %, with little to spare.
    static func counts(_ s: EncoderSpeeds, fps: Double) -> [(name: String, text: String, most: Int, safe: Int)] {
        [("hevc", EncodeLoad.hd, "HD HEVC", "HD HEVC %@개"), ("h264", EncodeLoad.hd, "HD H.264", "HD H.264 %@개"),
         ("hevc", EncodeLoad.uhd, "4K HEVC", "4K HEVC %@개"), ("h264", EncodeLoad.uhd, "4K H.264", "4K H.264 %@개")]        // ProRes: no number, the disk gives out long before its engines
            .filter { s.kinds[$0.1 > EncodeLoad.hd ? $0.0 + "@4k" : $0.0] != nil }
            .map { k in
                let n = EncodeLoad.most(k.0, pixels: k.1, fps: fps, on: s), safe = EncodeLoad.most(k.0, pixels: k.1, fps: fps, on: s, within: EncodeLoad.tight)
                return (k.2, Lf(k.3, "\(safe > 0 ? safe : n)") + (safe > 0 ? "" : " " + L("(여유 적음)")), n, safe)
            }
    }
    /// What to send to us: the Mac's kind and the numbers, never a name, serial number, address or path.
    func report(fps: Double) -> String {
        guard let s = saved else { return "" }
        var t = ["HongMix Encoding Test", "Mac: \(s.model), \(Self.chip), \(ProcessInfo.processInfo.physicalMemory >> 30) GB", "macOS: \(s.system)", "HongMix: \(s.app)"]
        var rates: [Double] = []
        for x in [fps, 60000.0 / 1001, 50, 30000.0 / 1001, 25] where !rates.contains(where: { abs($0 - x) < 0.01 }) { rates.append(x) }
        for f in rates {
            t.append(String(format: "%.2f fps: ", f) + Self.counts(s.speeds, fps: f).map { "\($0.name) \($0.safe) (most \($0.most))" }.joined(separator: ", "))
        }
        t.append("Engines: \(s.speeds.engines), by the chip's name \(mc_output_video_engines()), shared out by pixels: \(s.speeds.byPixels.map { $0 ? "yes" : "no" } ?? "not known")")
        t += s.speeds.kinds.sorted { $0.key < $1.key }.map { String(format: "%@: %.0f pictures/s per engine, %.0f alone", $0.key, $0.value.engine, $0.value.single) }
        let how = [s.speeds.battery ? "on battery" : "", s.speeds.lowPower ? "low power mode" : "", s.speeds.hot ? "hot" : ""].filter { !$0.isEmpty }
        if !how.isEmpty { t.append("Measured " + how.joined(separator: ", ")) }
        return t.joined(separator: "\n")
    }
}

/// One line: not tested, testing, the result, or macOS has changed. Beside the load bars in the settings.
struct EncoderTestRow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var run = EncoderTestRun.shared
    @ViewState private var copied = false
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                if run.running {
                    Text(L("인코딩 테스트 중입니다")).font(.system(size: 12, weight: .semibold))
                    ProgressView(value: min(1, max(0, 1 - Double(run.secondsLeft) / EncoderTestRun.seconds))).controlSize(.small)
                    line(Lf("약 %@초 남았습니다. 녹화나 송출을 켜면 바로 멈춥니다.", "\(run.secondsLeft)"))
                } else if let s = run.speeds {
                    Text(Lf("안전 권장: %@까지", EncoderTestRun.counts(s, fps: engine.format.fps).map(\.text).joined(separator: " · ")))
                        .font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    line(L("한 종류만 켰을 때입니다. 더 켤 수도 있지만 프레임이 빠질 수 있습니다."))
                    if run.olderSystem { line(L("macOS가 바뀌기 전에 잰 값입니다. 맥을 쓰지 않을 때 자동으로 한 번 다시 잽니다.")) }
                    if s.battery || s.lowPower || s.hot { line(L("배터리나 저전력 모드로, 또는 맥이 뜨거울 때 잰 결과라 실제보다 적을 수 있습니다."), .orange) }
                } else {
                    Text(L("인코딩 테스트")).font(.system(size: 12, weight: .semibold))
                    line(run.outdated ? L("다른 맥에서 잰 값이라 다시 재야 합니다. 약 40초 걸립니다.") : L("아직 안 했습니다. 이 맥이 녹화를 몇 개까지 버티는지 약 40초 동안 잽니다."))
                }
                if let n = run.note, !run.running { line(n, .orange) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if run.running {
                Button(L("취소")) { run.cancel() }
            } else if run.speeds != nil {
                Button(copied ? L("복사됨") : L("결과 복사")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(run.report(fps: engine.format.fps), forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                }
                Button(L("다시 테스트")) { run.start(engine) }
            } else {
                Button(L("테스트 시작")) { run.start(engine) }.buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(white: 0.21)))
    }
    private func line(_ t: String, _ c: Color = .secondary) -> some View {
        Text(t).font(.system(size: 11)).foregroundColor(c).fixedSize(horizontal: false, vertical: true)
    }
}

/// "Turns on Replay: how much is used then", before it is switched on.
struct ReplayLoadLine: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var run = EncoderTestRun.shared
    var body: some View {
        if !ReplayEngine.shared.recording, ReplayEngine.shared.settings.assignedCount > 0 {
            if run.speeds == nil { text(L("켜면 압축 사용량: 인코딩 테스트를 하면 여기에 표시됩니다"), .secondary) }
            else if let l = engine.encodeLoad(adding: .replay) {
                text(Lf("켜면 예상 압축 사용량 %@", EncodeLoadMeter.percent(l)) + " · " + EncodeLoadMeter.says(l),
                     l > EncodeLoad.tight ? .orange : .secondary)
            }
        }
    }
    private func text(_ t: String, _ c: Color) -> some View { Text(t).font(.system(size: 11)).foregroundColor(c).fixedSize(horizontal: false, vertical: true) }
}
