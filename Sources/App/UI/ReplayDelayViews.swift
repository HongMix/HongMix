import SwiftUI
import AppKit

// 3.0.2 Replay › Simple Delay (idea: Doug, PokerGO). A channel in Simple Delay mode plays Replay's own recording
// at "now − N": incoming (the live source) and going-out (the delayed picture) side by side, the distance from
// live, the delay value, Hold / −10 s / +10 s / LIVE / Lock and Mark In / Out. The Monitor tab shows both channels.
// The incoming picture is the source's current frame (the same one the source boxes show): no extra decode.

/// KO / EN text for labels whose Korean already means something else in the string table (시간 = "Time").
private func koEn(_ ko: String, _ en: String) -> String { AppLanguage.current == .en ? en : ko }

enum ReplayDelayUnits {
    static let seconds: [Double] = [1, 60, 3600]
    static var names: [String] { [koEn("초", "Seconds"), koEn("분", "Minutes"), koEn("시간", "Hours")] }

    /// The value as typed in that unit (no trailing ".0"; at most two decimals).
    static func text(_ seconds: Double, unit: Int) -> String {
        let v = seconds / Self.seconds[max(0, min(2, unit))]
        let r = (v * 100).rounded() / 100
        return r == r.rounded() ? "\(Int(r))" : String(format: r * 10 == (r * 10).rounded() ? "%.1f" : "%.2f", r)
    }

    /// Seconds from a typed value ("10", "2.5", "1,5"); nil = not a number.
    static func parse(_ text: String, unit: Int) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let v = Double(t), v.isFinite, v >= 0 else { return nil }
        return v * Self.seconds[max(0, min(2, unit))]
    }
}

/// [Replay | Simple Delay] on each deck.
struct ReplayModePicker: View {
    @ObservedObject var replay = ReplayEngine.shared
    let channel: Int
    let locked: Bool
    var body: some View {
        Picker("", selection: Binding(get: { replay.settings.delayMode[channel] },
                                      set: { replay.setDelayMode(channel, $0) })) {
            Text(L("리플레이")).tag(false)
            Text(L("딜레이")).tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .disabled(locked)     // Lock holds the mode too
        .help(L("리플레이 · 장면 찾기, 느린 재생\n딜레이 · 정한 시간만큼 늦게 내보내기"))
    }
}

/// One picture with its title, burnt-in TC and a stereo meter; a red frame while it is on air.
private struct DelayPictureView: View {
    let title: String
    let burn: String
    let onAir: Bool
    let fps: Int
    let frame: () -> CVPixelBuffer?
    let level: () -> (Float, Float)
    var width: CGFloat = 320            // the picture's width (16:9); the pair works it out from the room it gets

    static let titleHeight: CGFloat = 16, meterWidth: CGFloat = 16      // title row + spacing, meter + spacing

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10, weight: .bold)).foregroundColor(onAir ? Theme.program : .secondary)
                .lineLimit(1).truncationMode(.tail)
            HStack(spacing: 4) {
                ZStack(alignment: .bottomLeading) {
                    Color.black
                    MonitorView(fps: fps, source: frame)
                    Text(burn).font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .lineLimit(1).minimumScaleFactor(0.45)
                        .foregroundColor(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.65)))
                        .padding(5)
                }
                .frame(width: width, height: width * 9 / 16)
                .clipped()
                .overlay(RoundedRectangle(cornerRadius: 3)
                    .stroke(onAir ? Theme.program : Color.white.opacity(0.12), lineWidth: onAir ? 3 : 1))
                TimelineView(.periodic(from: .now, by: 1.0 / 15)) { _ in
                    let (l, r) = level()
                    HStack(spacing: 2) { VerticalMeter(level: l); VerticalMeter(level: r) }
                        .overlay(MeterSegments())
                }
                .frame(width: 12, height: width * 9 / 16)
                .clipShape(RoundedRectangle(cornerRadius: 2))
            }
        }
    }
}

/// Incoming | going out, for a channel in Simple Delay mode.
struct ReplayDelayPair: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var replay = ReplayEngine.shared
    let channel: Int
    let ui: ReplayChannelUI

    private var source: InputSource? {
        replay.settings.slots.indices.contains(ui.camera) ? replay.settings.slots[ui.camera].flatMap { engine.input(withID: $0) } : nil
    }
    private var output: InputSource? { engine.inputs.first { ($0 as? ReplayInput)?.channel == channel } }

    var body: some View {
        let tag = replay.delayAirTag(channel), onAir = tag != nil
        let src = source, out = output
        let mixer = engine.audioMixer
        let behind = ReplayText.duration(Double(ui.distance) / max(1, replay.frameRate))
        // 3.0.2: the two pictures share the width, and get smaller when the window is short (never drawn over the
        // controls below): width = min(half the row, what the height allows)
        GeometryReader { g in
            let w = Self.pictureWidth(rowWidth: g.size.width, height: g.size.height)
            HStack(alignment: .top, spacing: 8) {
            DelayPictureView(title: Lf("들어오는 영상 · CAM %@ (실시간)", "\(ui.camera + 1)"),
                         burn: ui.head >= 0 ? "\(replay.timecode(ui.head)) · \(replay.recordedClockTimecode(ui.head))" : "—",
                         onAir: false, fps: 15,
                         frame: { src?.currentFrame() },
                         level: { src.flatMap { mixer.meter(for: $0.id) } ?? (0, 0) }, width: w)
            DelayPictureView(title: Lf("나가는 영상 · %@ 전", behind) + (tag.map { " · " + $0 } ?? ""),
                         burn: "\(replay.timecode(ui.position)) · \(replay.recordedClockTimecode(ui.position))",
                         onAir: onAir, fps: 30,
                         frame: { replay.deckSlots[channel].latest() },
                         level: { out.flatMap { mixer.meter(for: $0.id) } ?? (0, 0) }, width: w)
            }
            .onAppear { rowWidth = g.size.width }
            .onChange(of: g.size.width) { _, v in rowWidth = v }
        }
        // a question under the pictures: in a window at its minimum size they give up some height for it
        .frame(minHeight: replay.delayPending[channel] == nil ? 90 : 66, idealHeight: Self.fullHeight(rowWidth), maxHeight: Self.fullHeight(rowWidth))
    }

    @ViewState private var rowWidth: CGFloat = 900

    /// Each picture's width: half the row (minus the meters), or less when the height doesn't allow it.
    static func pictureWidth(rowWidth: CGFloat, height: CGFloat) -> CGFloat {
        let byWidth = (rowWidth - 8) / 2 - DelayPictureView.meterWidth
        let byHeight = (height - DelayPictureView.titleHeight) * 16 / 9
        return max(80, min(byWidth, byHeight))
    }
    /// The pair's height when the width decides (a tall window): no empty band under the pictures.
    static func fullHeight(_ rowWidth: CGFloat) -> CGFloat {
        ((rowWidth - 8) / 2 - DelayPictureView.meterWidth) * 9 / 16 + DelayPictureView.titleHeight
    }
}

/// Distance from live (big), with the channel's state badge.
struct ReplayDelayDistance: View {
    @ObservedObject var replay = ReplayEngine.shared
    let ui: ReplayChannelUI
    var body: some View {
        HStack(spacing: 8) {
            Text(L("실시간과의 거리")).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary).fixedSize()
            Text(replay.elapsedTimecode(frames: ui.distance))
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .foregroundColor(ui.target == 0 && !ui.held ? Theme.program : .orange)
                .lineLimit(1).fixedSize()
            Spacer(minLength: 4)
            if ui.late.any {
                let n = "\(ui.late.pictures)", s = "\(ui.late.sound)"
                ViewThatFits(in: .horizontal) {
                    Label(Lf("멈춘 화면 %@ · 빠진 소리 %@", n, s), systemImage: "exclamationmark.triangle.fill").fixedSize()
                    Label("\(n) · \(s)", systemImage: "exclamationmark.triangle.fill").fixedSize()
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundColor(.orange)
                .help(Lf("이 딜레이에서 다음 화면이 제때 오지 않은 횟수: %@ (가장 길게 %@프레임) · 소리가 빠진 프레임: %@ · 앱을 켠 뒤부터 셉니다", n, "\(ui.late.longest)", s))
            }
            if ui.held {
                Text(L("멈춤 — 딜레이가 늘어나는 중")).font(.system(size: 10, weight: .semibold)).foregroundColor(.yellow).lineLimit(1)
            } else if ui.building {
                Text(Lf("딜레이 쌓는 중 → %@", ReplayText.duration(Double(ui.target) / max(1, replay.frameRate))))
                    .font(.system(size: 10, weight: .semibold)).foregroundColor(.yellow).lineLimit(1)
            }
        }
        .padding(.horizontal, 8).frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.65)))
    }
}

/// Hold · −10 s · +10 s · LIVE · Lock.
struct ReplayDelayTransport: View {
    @ObservedObject var replay = ReplayEngine.shared
    let channel: Int
    let ui: ReplayChannelUI
    var compact = false

    private func key(_ title: String, _ fill: Color = ReplayKey.neutral, help: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Text(title).font(.system(size: 12, weight: .bold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 10).frame(minWidth: 52, minHeight: 26)
                .replayKey(fill)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    var body: some View {
        HStack(spacing: 6) {
            key(ui.held ? L("▶ 이어서") : L("⏸ 멈춤"), ui.held ? Color.yellow.opacity(0.45) : ReplayKey.neutral,
                help: L("멈춤: 화면을 멈추고 딜레이를 늘립니다 · 이어서: 멈춘 곳부터 다시 재생")) { replay.delayHold(channel) }
                .disabled(!replay.recording)
            key(koEn("−10초", "−10 s"), help: L("딜레이 10초 줄이기 (앞으로 건너뜀)")) { replay.delayNudge(channel, seconds: -10) }
                .disabled(!replay.recording)
            key(koEn("+10초", "+10 s"), help: L("딜레이 10초 늘리기 (녹화가 남아 있는 만큼)")) { replay.delayNudge(channel, seconds: 10) }
                .disabled(!replay.recording)
            key("LIVE", Theme.program.opacity(0.55), help: L("딜레이 없이 실시간으로 (출력에 나가는 중이면 먼저 묻습니다)")) {
                replay.delayLive(channel)
            }
            .disabled(!replay.recording || (ui.target == 0 && !ui.held))
            // the Monitor tab too: an icon alone read as a dead button
            key(ui.locked ? L("🔒 잠김") : L("🔒 잠금"), ui.locked ? Color.orange.opacity(0.55) : ReplayKey.neutral,
                help: L("잠금: 딜레이 값·멈춤·LIVE 를 실수로 바꾸지 않게 막습니다")) { replay.setDelayLocked(channel, !ui.locked) }
                .disabled(!UIRules.delayKeyEnabled(isLockKey: true, recording: replay.recording, locked: ui.locked))
        }
    }
}

/// Value · unit · Apply · "max …". `apply` gets seconds.
struct ReplayDelayValueRow: View {
    @ObservedObject var replay = ReplayEngine.shared
    let title: String
    @Binding var text: String
    @Binding var unit: Int
    let disabled: Bool
    let apply: (Double) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 11, weight: .bold)).lineLimit(1).fixedSize()
            TextField("", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
                .onSubmit(submit)
            Picker("", selection: $unit) {
                ForEach(0..<3, id: \.self) { Text(ReplayDelayUnits.names[$0]).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Button(L("적용"), action: submit)
                .disabled(disabled || ReplayDelayUnits.parse(text, unit: unit) == nil)
            ReplayLive { live in
                Text(live.status.delayMax.map { Lf("최대 %@", ReplayText.duration($0)) } ?? " ")
                    .font(.system(size: 10).monospacedDigit()).foregroundColor(.secondary)
                    .lineLimit(1).fixedSize()
                    .help(L("딜레이 최대 = 리플레이 버퍼가 지금 보관할 수 있는 시간 (남은 공간 − 여유, 최대 용량) − 90초"))
            }
            Spacer(minLength: 0)
        }
        .disabled(disabled)
    }

    private func submit() {
        if let s = ReplayDelayUnits.parse(text, unit: unit) { apply(s) }
    }
}

/// The channel's question, in the window (never a modal dialog): change on air, LIVE on air, too long.
struct ReplayDelayPendingBox: View {
    @ObservedObject var replay = ReplayEngine.shared
    let channel: Int

    var body: some View {
        if let p = replay.delayPending[channel] {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: icon(p)).foregroundColor(color(p))
                Text(text(p)).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                switch p {
                case .change(let s):
                    Button(L("바꾸기")) { replay.applyDelay(channel, seconds: s, confirmed: true) }
                    Button(L("취소")) { replay.delayPending[channel] = nil }
                case .live:
                    Button("LIVE") { replay.delayLive(channel, confirmed: true) }
                    Button(L("취소")) { replay.delayPending[channel] = nil }
                case .mode(let on):
                    Button(on ? L("딜레이로") : L("리플레이로")) { replay.setDelayMode(channel, on, confirmed: true) }
                    Button(L("취소")) { replay.delayPending[channel] = nil }
                case .tooBig(_, _, _, let mx):
                    if mx >= ReplayEngine.delayMinSeconds {
                        Button(Lf("%@ 적용", ReplayText.duration(mx))) { replay.applyDelay(channel, seconds: mx.rounded(.down)) }
                    }
                    Button(L("닫기")) { replay.delayPending[channel] = nil }
                }
            }
            .controlSize(.small)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 4).fill(color(p).opacity(0.15)))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(color(p).opacity(0.6), lineWidth: 1))
        }
    }

    private func icon(_ p: ReplayDelayPending) -> String {
        if case .tooBig = p { return "externaldrive.badge.exclamationmark" }
        return "dot.radiowaves.left.and.right"
    }
    private func color(_ p: ReplayDelayPending) -> Color {
        if case .tooBig = p { return .orange }
        return Theme.program
    }
    private func text(_ p: ReplayDelayPending) -> String {
        switch p {
        case .change(let s):
            return Lf("이 채널은 지금 출력에 나가는 중입니다. 딜레이를 바꾸면 화면이 건너뜁니다 (새 딜레이 %@).", ReplayText.duration(s))
        case .live:
            return L("이 채널은 지금 출력에 나가는 중입니다. LIVE 로 바꾸면 딜레이 구간을 건너뛰고 실시간 화면이 나갑니다.")
        case .mode(let on):
            return on ? L("이 채널은 지금 출력에 나가는 중입니다. 딜레이로 바꾸면 화면이 딜레이 시점으로 건너뜁니다.")
                      : L("이 채널은 지금 출력에 나가는 중입니다. 리플레이로 바꾸면 딜레이 없이 실시간 화면이 나갑니다.")
        case .tooBig(_, _, let usable, let mx) where mx < ReplayEngine.delayMinSeconds:
            return Lf("지금 리플레이 디스크에 딜레이를 담을 공간이 없습니다 (보관 가능 %@). 공간을 비우거나 리플레이 설정 › 저장 위치를 바꾸세요.",
                      OutputConfig.bytesText(usable))
        case .tooBig(let s, let need, let usable, let mx):
            return Lf("리플레이 버퍼에 담을 수 없습니다 — %@ 딜레이에 %@ 필요, 지금 보관 가능 %@. 최대 딜레이는 %@입니다 (리플레이 설정 › 저장 위치).",
                      ReplayText.duration(s), OutputConfig.bytesText(need), OutputConfig.bytesText(usable), ReplayText.duration(mx))
        }
    }
}

extension ReplayEngine {
    /// The Stop recording / Delete all buttons. A locked Delay refuses (the text to show); one that goes out asks first,
    /// because its picture would freeze. The API does not ask.
    func clickStopRecording() -> String? {
        askFreeze(L("딜레이가 출력에 나가는 중입니다. 리플레이 녹화를 멈출까요?"),
                  L("딜레이 화면이 그 자리에서 멈춥니다. 아직 안 나간 장면은 나오지 않습니다."), L("녹화 멈추기")) { $0.stopRecording() }
    }
    func clickClearAll() -> String? {
        askFreeze(L("딜레이가 출력에 나가는 중입니다. 녹화를 모두 삭제할까요?"),
                  L("아직 안 나간 장면도 지워지고 딜레이가 처음부터 다시 쌓입니다. 그동안 화면이 멈춥니다."), L("모두 삭제")) { $0.clearAll() }
    }
    /// The button in Replay settings: off air it asks too while there is footage or an event to lose.
    func askClearAll() -> String? {
        let onAir = (0..<2).contains { isDelay($0) && delayOnAir($0) }
        guard !onAir, lockedDelay == nil, UIRules.clearAllLoses(hasStore: hasStore, events: events.count) else { return clickClearAll() }
        let gen = engine?.projectGeneration
        LossConfirm.ask(L("녹화된 영상과 이벤트를 모두 삭제할까요?"),
                        Lf("녹화된 영상과 이벤트 %@개가 지워지고 되돌릴 수 없습니다.", "\(events.count)"), L("모두 삭제")) { [weak self] in
            // answered late: another project is open: nothing happens; on air or locked meanwhile: its own question
            guard let self, self.engine?.projectGeneration == gen else { return }
            _ = self.clickClearAll()
        }
        return nil
    }

    private func askFreeze(_ title: String, _ info: String, _ button: String, _ go: @escaping (ReplayEngine) -> Void) -> String? {
        if let t = lockedText { return t }
        guard (0..<2).contains(where: { isDelay($0) && delayOnAir($0) }) else { go(self); return nil }
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = title
        a.informativeText = info
        let yes = a.addButton(withTitle: button), cancel = a.addButton(withTitle: L("취소"))
        yes.keyEquivalent = ""
        cancel.keyEquivalent = "\r"          // Return = Cancel
        yes.hasDestructiveAction = true
        let gen = engine?.projectGeneration
        NonModalAlert.show(a, id: "replayFreeze", replace: true, focus: true) { [weak self] r in
            // answered late: locked meanwhile, or another project is open: nothing happens
            guard r == .alertFirstButtonReturn, let self, self.engine?.projectGeneration == gen, self.lockedDelay == nil else { return }
            go(self)
        }
        return nil
    }
    private var lockedText: String? {
        lockedDelay.map { Lf("딜레이 %@ 잠김. 먼저 잠금을 푸세요.", $0 == 0 ? "A" : "B") }
    }
}

/// Replay recording is off: Simple Delay reads that recording.
struct ReplayDelayNeedsRecording: View {
    @ObservedObject var replay = ReplayEngine.shared
    @Binding var message: String?
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "record.circle").font(.system(size: 26)).foregroundColor(.secondary)
            Text(L("리플레이 녹화가 꺼져 있습니다. 딜레이는 리플레이 녹화(CAM 1–4)를 '지금 − N'에서 읽어 내보냅니다."))
                .font(.system(size: 12)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button(L("리플레이 녹화 시작")) {
                guard let e = replay.engine else { return }
                e.clickStartReplay(at: .replayDelay) { message = $0 }
            }
            .controlSize(.large)
            .encodeWarning(at: .replayDelay, radius: 6)
            if replay.settings.assignedCount == 0 {
                Text(L("먼저 아래 REPLAY SOURCES 에서 CAM 소스를 고르세요.")).font(.caption).foregroundColor(.orange)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 120)      // 3.0.2 audit: fits the 1360 × 820 minimum with two decks
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.5)))
    }
}

/// The deck body of a channel in Simple Delay mode (the header with DECK A/B and the mode picker stays ReplayView's).
struct ReplayDelayDeck: View {
    @ObservedObject var replay = ReplayEngine.shared
    let channel: Int
    let ui: ReplayChannelUI
    let warning: String?
    @Binding var message: String?
    @ViewState private var text = ""
    @ViewState private var unit = 1
    @ViewState private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !replay.recording {
                ReplayDelayNeedsRecording(message: $message)
            } else {
                ReplayDelayPair(channel: channel, ui: ui)
                ReplayCamButtons(channel: channel, ui: ui)
                ReplayDelayDistance(ui: ui)
            }
            ReplayDelayValueRow(title: L("딜레이 시간"), text: $text, unit: $unit, disabled: ui.locked) { s in
                replay.settings.delayUnits[channel] = unit
                replay.applyDelay(channel, seconds: s)
            }
            HStack(spacing: 10) {
                ReplayDelayTransport(channel: channel, ui: ui)
                Spacer(minLength: 4)
            }
            HStack(spacing: 6) {
                Button("Mark In") { replay.markIn(channel: channel) }
                Button("Mark Out") { message = replay.markOut(channel: channel) }
                Text(L("딜레이 화면 위치에 클립 표시 → 아래 이벤트로")).font(.system(size: 10)).foregroundColor(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .controlSize(.small)
            .disabled(!replay.recording)
            ReplayDelayPendingBox(channel: channel)
            if let w = warning {
                Label(w, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11)).foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear(perform: load)
        .onChange(of: ui.target) { _, _ in if !loaded { load() } else { syncFromApplied() } }
    }

    private func load() {
        loaded = true
        unit = replay.settings.delayUnits[channel]
        text = ReplayDelayUnits.text(replay.settings.delaySeconds[channel], unit: unit)
    }

    /// Hold / nudge / LIVE / the API changed the delay: the field shows what is applied.
    private func syncFromApplied() {
        guard ui.target > 0 else { return }
        let s = Double(ui.target) / max(1, replay.frameRate)
        unit = replay.settings.delayUnits[channel]
        text = ReplayDelayUnits.text(s, unit: unit)
    }
}

/// Monitor tab: both channels' incoming and going-out at a glance, and one delay for both.
struct ReplayMonitorTab: View {
    @ObservedObject var replay = ReplayEngine.shared
    @ViewState private var text = "10"
    @ViewState private var note: String?        // why Replay recording did not start
    @ViewState private var skipped = [false, false]   // channels "the same delay" left alone because they are locked
    @ViewState private var unit = 1
    @ViewState private var loaded = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(0..<2, id: \.self) { c in
                    ReplayLive { live in row(c, live.channels[c]) }
                }
            }
            ReplayLive { live in                // the note below makes room for it, and for a question
                if let w = live.status.delayWarning {
                    Label(w, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            ReplayDelayValueRow(title: L("두 채널에 같은 딜레이 적용"), text: $text, unit: $unit,
                                disabled: !replay.settings.delayMode.contains(true) || !replay.recording) { s in
                for c in 0..<2 where replay.settings.delayMode[c] { replay.settings.delayUnits[c] = unit }
                let r = replay.applyDelayBoth(seconds: s)
                skipped = r.map { $0 == .locked }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.12)))
            ReplayLive { live in                // gone once the channel is unlocked
                let names = UIRules.skippedLocked((0..<2).map { skipped[$0] && live.channels[$0].locked })
                if !names.isEmpty {
                    Label(Lf("채널 %@는 잠겨 있어 바꾸지 않았습니다.", names), systemImage: "lock.fill")
                        .font(.system(size: 11)).foregroundColor(.orange).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            ReplayLive { live in
                if live.status.delayWarning == nil && !replay.delayPending.contains(where: { $0 != nil }) {
                    Text(L("리플레이 모드인 채널은 여기서 \"리플레이 중\"으로 표시됩니다. 딜레이 값·멈춤·LIVE 는 채널마다 따로입니다."))
                        .font(.caption).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            let c = replay.settings.delayMode[0] || !replay.settings.delayMode[1] ? 0 : 1
            unit = replay.settings.delayUnits[c]
            text = ReplayDelayUnits.text(replay.settings.delaySeconds[c], unit: unit)
        }
    }

    @ViewBuilder private func row(_ c: Int, _ ui: ReplayChannelUI) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(c == 0 ? L("채널 A") : L("채널 B")).font(.system(size: 13, weight: .heavy))
                Text("· CAM \(ui.camera + 1) · " + (ui.delay ? L("딜레이") : L("리플레이")))
                    .font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                Spacer()
                ReplayModePicker(channel: c, locked: ui.delay && ui.locked)
            }
            .lineLimit(1)
            if !ui.delay {
                ReplayDelayPendingBox(channel: c)
                Text(L("리플레이 중")).font(.system(size: 15, weight: .semibold)).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.5)))
                ReplayCamButtons(channel: c, ui: ui)
            } else if !replay.recording {
                ReplayDelayPendingBox(channel: c)
                ReplayDelayNeedsRecording(message: $note)
                if ui.locked { ReplayDelayTransport(channel: c, ui: ui, compact: true) }     // to unlock while nothing records
                if let note { Label(note, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true) }
            } else {
                ReplayDelayPair(channel: c, ui: ui)
                ReplayCamButtons(channel: c, ui: ui)
                ReplayDelayDistance(ui: ui)
                ReplayDelayTransport(channel: c, ui: ui, compact: true)
                ReplayDelayPendingBox(channel: c)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.12)))
    }
}


/// 3.0.2: CAM 1–4 of one channel, right under its picture (Deck A·B and Monitor tabs). One click = that channel's
/// angle (the delayed picture in Simple Delay), the same engine path as [A]/[B] + REPLAY SOURCES + keys 1–4.
/// The source name big, CAM n small; the active camera filled in its colour; an empty camera dimmed and off.
struct ReplayCamButtons: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var replay = ReplayEngine.shared
    let channel: Int
    let ui: ReplayChannelUI
    @ViewState private var qcToken = UUID()   // QC frames: which row on screen set a button's frame

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<ReplaySettings.maxCameras, id: \.self) { k in
                let input = replay.settings.slots[k].flatMap { engine.input(withID: $0) }
                let on = ui.camera == k, color = ReplayColors.cam(k)
                let name = input?.name ?? L("비어 있음")
                Button { replay.setCamera(k, channels: [channel]) } label: {
                    VStack(spacing: 1) {
                        Text(name).font(.system(size: 12, weight: .bold))
                            .lineLimit(1).truncationMode(.tail)
                        Text("CAM \(k + 1)").font(.system(size: 9, weight: .semibold))
                            .opacity(on ? 0.85 : 0.6)
                    }
                    .foregroundColor(on ? (k == 1 ? .black : .white) : .primary)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(RoundedRectangle(cornerRadius: 5).fill(on ? color : Color(white: 0.19)))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(color.opacity(on ? 1 : 0.7), lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name), CAM \(k + 1)")
                .accessibilityAddTraits(on ? .isSelected : [])
                .disabled(input == nil || (ui.delay && ui.locked))
                .opacity(input == nil ? 0.35 : 1)
                .help(input == nil ? Lf("CAM %@: 비어 있음", "\(k + 1)")
                      : Lf("%@ (CAM %@) — 채널 %@ 앵글로", name, "\(k + 1)", channel == 0 ? "A" : "B"))
                // QC (TestReplayCamFrames): where each button is, so a test can click it like a mouse would
                // (a mode switch swaps the deck: the new row may report before the old row's onDisappear runs,
                // so a row only clears the frame it set itself)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { r in
                    ReplayCamButtons.frames["\(channel == 0 ? "A" : "B")\(k + 1)"] = (qcToken, r)
                }
                .onDisappear {
                    let key = "\(channel == 0 ? "A" : "B")\(k + 1)"
                    if ReplayCamButtons.frames[key]?.token == qcToken { ReplayCamButtons.frames[key] = nil }
                }
            }
        }
    }

    /// Main thread: the buttons on screen now (window coordinates, top-left), "A1" … "B4". Read by a test hook only.
    static var frames: [String: (token: UUID, rect: CGRect)] = [:]
}
