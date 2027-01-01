import SwiftUI
import AppKit

/// CAM 1–4 colours (replay window, clip angles, input-tile R chips).
enum ReplayColors {
    static let cams: [Color] = [
        Color(red: 0.23, green: 0.51, blue: 0.97),   // CAM 1 blue
        Color(red: 0.85, green: 0.54, blue: 0.17),   // CAM 2 orange
        Color(red: 0.56, green: 0.36, blue: 0.85),   // CAM 3 purple
        Color(red: 0.16, green: 0.62, blue: 0.56),   // CAM 4 teal
    ]
    static let deck: [Color] = [Theme.preview, Color(red: 0.23, green: 0.51, blue: 0.97)]
    static let clock = Color(red: 1.0, green: 0.84, blue: 0.04)
    static func cam(_ k: Int) -> Color { cams[max(0, min(cams.count - 1, k))] }
}

/// Instant Replay controller (Window id "replay"): recording, A/B decks, CAM 1–4 sources, transport, clips.
/// Re-renders only its own content when the replay's fast state (deck positions, status) changes.
struct ReplayLive<Content: View>: View {
    @ObservedObject var live = ReplayEngine.shared.live
    @ViewBuilder let content: (ReplayLiveState) -> Content
    var body: some View { content(live) }
}

struct ReplayView: View {
    @ObservedObject private var link = MacLink.shared
    var body: some View {
        // another Mac: the window is made anew, so no text, selection or half-typed value goes from one to the other
        VStack(spacing: 0) {
            MacLinkBar(tool: .replay, title: "Replay")
            ReplayWindow(showSettings: $showSettings).id(link.isRemote(.replay))
        }
        // out here: its first question switches the Mac, and it stays open
        .sheet(isPresented: $showSettings) { ReplaySettingsSheet().id(link.isRemote(.replay)).environment(engine) }
    }
    @Environment(SwitcherEngine.self) private var engine
    @ViewState private var showSettings = false
    static let delayMinSize = ReplayWindow.delayMinSize
    static var qcMessage: String? { get { ReplayWindow.qcMessage } set { ReplayWindow.qcMessage = newValue } }
    static let monitorTabKey = ReplayWindow.monitorTabKey
}

struct ReplayWindow: View {
    static let delayMinSize = NSSize(width: 1360, height: 820)   // height as 3.0.1
    @Environment(SwitcherEngine.self) var engine
    @ReplayDesk var replay
    @Binding var showSettings: Bool
    @ViewState private var message: String? = ReplayWindow.qcMessage
    static var qcMessage: String?       // QC picture: what a press on Clip TAKE answered
    @ViewState private var exportSelection: Set<UUID> = []
    @ViewState private var exportEvents: [ReplayEvent] = []
    @AppStorage(ReplayWindow.monitorTabKey) private var monitorTab = false   // 3.0.2: [A·B | Monitor], remembered
    static let monitorTabKey = "replayMonitorTab"

    var body: some View {
        let delays = replay.settings.delayMode
        GeometryReader { g in
        VStack(spacing: 10) {
            header
            viewTabs
            if monitorTab {
                ReplayMonitorTab()
                    .layoutPriority(1)
            } else {
                decks(delays)
                    .layoutPriority(1)      // decks get the height first; the clip list must not squeeze them
            }
            ReplayLowerArea(exportSelection: $exportSelection, exportEvents: $exportEvents)
                .frame(minHeight: ReplayLowerArea.minHeight(g.size.height, width: g.size.width), maxHeight: .infinity)
            controls
        }
        .frame(width: g.size.width, height: g.size.height, alignment: .top)
        }
        .disabled(!replay.ready).opacity(replay.ready ? 1 : 0.45)
        .padding(12)
        .background(BrushedMetal(base: AppLook.hardware ? Theme.window : Color(white: 0.08)))
        // 3.0.2: a Simple Delay deck shows incoming and going-out side by side (1.6 : 1): a wider minimum,
        // still inside a 13" MacBook's default screen (1440 × 900 / 1470 × 956 points, menu bar and Dock)
        .frame(minWidth: delays.contains(true) ? Self.delayMinSize.width : 1200, minHeight: delays.contains(true) ? Self.delayMinSize.height : 820)
        .sheet(isPresented: Binding(get: { !exportEvents.isEmpty }, set: { if !$0 { exportEvents = [] } })) {
            ReplayExportSheet(events: exportEvents, fps: replay.frameRate)
        }
        .onAppear { replay.opened(engine) }
        .onDisappear { replay.closed() }
        .background(cameraKeys)
        .encodeWarningHost()
    }

    /// 3.0.2: [Decks A·B | Monitor].
    private var viewTabs: some View {
        HStack(spacing: 4) {
            ForEach([(false, L("덱 A·B")), (true, L("모니터"))], id: \.0) { tag, title in
                Button { monitorTab = tag } label: {
                    Text(title).font(.system(size: 12, weight: .bold)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).frame(height: 24)
                        .replayKey(monitorTab == tag ? Theme.accent : ReplayKey.neutral)
                }
                .buttonStyle(.plain)
            }
            Text(L("모니터: 두 채널의 들어오는·나가는 영상과 딜레이 조작을 한눈에")).font(.caption).foregroundColor(.secondary)
                .lineLimit(1).padding(.leading, 6)
            Spacer()
        }
    }

    /// A and B side by side; a Simple Delay deck gets 1.6 parts against a Replay deck's 1.
    private func decks(_ delays: [Bool]) -> some View {
        let wa: CGFloat = delays[0] && !delays[1] ? 1.6 : 1
        let wb: CGFloat = delays[1] && !delays[0] ? 1.6 : 1
        // split the width the row is offered now (no stored width: a remembered one kept the row wide after the
        // window got narrower)
        return ReplayDeckRow(parts: [wa, wb], spacing: 10) {
            channelPanel(0)
            channelPanel(1)
        }
    }

    /// Keys 1–4 = angle of the selected deck(s).
    private var cameraKeys: some View {
        ZStack {
            ForEach(0..<ReplaySettings.maxCameras, id: \.self) { k in
                Button("") { if !TypingKeys.toField(), replay.ready, replay.canShow(k) { replay.pressCamera(k, on: nil) } }
                    .toolShortcut(KeyEquivalent(Character("\(k + 1)")))
            }
        }
        .opacity(0).frame(width: 0, height: 0)
    }

    // MARK: Header: record + status

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("HONGMIX REPLAY").font(.system(size: 15, weight: .black, design: .rounded))
                Text(L("4-feed ISO · 프레임 정밀 TC")).font(.system(size: 9, weight: .medium)).foregroundColor(.secondary)
            }
            .fixedSize()
            Divider().frame(height: 34)
            Button {
                let key = NSApp.currentEvent.map { $0.type == .keyDown && $0.modifierFlags.contains(.command) } ?? false
                replay.pressRecord(key: key) { message = $0 }
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(replay.recording ? Color.red : Color(white: 0.5)).frame(width: 10, height: 10)
                    Text(replay.recording ? "REC" : L("녹화 시작")).font(.system(size: 12, weight: .heavy))
                }
                .padding(.horizontal, 12).frame(height: 28)
                .replayKey(replay.recording ? Theme.live.opacity(0.35) : ReplayKey.neutral, radius: 5)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .encodeWarning(at: .replay, radius: 5)
            ReplayNow { live in
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusLine(live.status)).font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)   // 2.9.6: wraps, never cut (U10)
                    Text(diskLine(live.status)).font(.system(size: 10).monospacedDigit()).foregroundColor(.secondary).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minWidth: 160, alignment: .leading)
                .layoutPriority(1)
                .help(statusLine(live.status) + "\n" + diskLine(live.status))
            }
            Spacer()
            ReplayNow { _ in
                timecodeReadout(label: "REC TC", value: replay.recordTimecode(), color: replay.recording ? .red : .secondary,
                                sub: replay.recording ? "REC" : " ", subColor: .red)
                timecodeReadout(label: L("SELECTED · TC / 녹화 시각"), value: replay.selectedTimecode(), color: Theme.preview,
                                sub: replay.selectedClock(), subColor: ReplayColors.clock)
                    .help(L("선택한 덱 위치의 TC와 그 장면이 실제로 녹화된 시각"))
            }
            // 2.9.5: at most 25 redraws a second (was the frame rate: 60 SwiftUI updates a second at 59.94 for a
            // readout no one reads frame by frame); the frame field still shows the right frame at each redraw
            TimelineView(.periodic(from: .now, by: 1.0 / min(25, max(1, engine.format.fps)))) { context in
                timecodeReadout(label: "SYSTEM TC", value: replay.systemTimecode(context.date), color: .green,
                                sub: "REC START  \(replay.recordingStartText())", subColor: .secondary)
            }
            if let m = message ?? replay.note {
                Text(m).font(.caption).foregroundColor(.orange).lineLimit(2)
                    .frame(maxWidth: 220, alignment: .leading).help(m)
            }
            let deckSel = replay.selected == [0, 1] ? 2 : (replay.selected.first ?? 0)
            HStack(spacing: 4) {
                ForEach([(0, "A"), (1, "B"), (2, "A+B")], id: \.0) { tag, title in
                    Button { replay.selected = tag == 2 ? [0, 1] : [tag] } label: {
                        Text(title).font(.system(size: 12, weight: .bold))
                            .frame(width: 44, height: 26)
                            .replayKey(deckSel == tag ? Theme.accent : ReplayKey.neutral)
                    }
                    .buttonStyle(.plain)
                }
            }
            .fixedSize()
            .help(L("전송 버튼이 움직일 채널"))
            Button { replay.openSettings { showSettings = true } } label: {
                Image(systemName: "gearshape").font(.system(size: 13, weight: .semibold))
                    .frame(width: 32, height: 26)
                    .replayKey(ReplayKey.neutral)
            }
            .buttonStyle(.plain)
            .help(L("리플레이 설정 — 소스, 녹화 형식, 슬로모션, 저장 위치"))
        }
    }

    /// The three timecode blocks: same size, square corners (label · big TC · second line).
    private func timecodeReadout(label: String, value: String, color: Color, sub: String, subColor: Color) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label).font(.system(size: 8, weight: .bold)).foregroundColor(color).lineLimit(1)
            Text(value).font(.system(size: 17, weight: .semibold, design: .monospaced)).foregroundColor(.white)
            Text(sub).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundColor(subColor)
                .lineLimit(1).minimumScaleFactor(0.7)      // "REC START  오전 10:37:25" is wider than the box
        }
        .padding(.horizontal, 9)
        .frame(width: 172, height: 56, alignment: .trailing)
        .background(Rectangle().fill(Color.black.opacity(0.75)))
        .overlay(Rectangle().strokeBorder(color.opacity(0.5), lineWidth: 1))
    }

    private func statusLine(_ s: ReplayStatus) -> String {
        let cams = replay.recording ? s.cameras : replay.settings.assignedCount
        let buf = Int(s.bufferedSeconds)
        return String(format: "%@ · %@ · %@ %02d:%02d:%02d", replay.recording ? L("녹화 중") : L("정지됨"), Lf("카메라 %@대", "\(cams)"),
                      L("버퍼"), buf / 3600, (buf / 60) % 60, buf % 60)
    }

    private func diskLine(_ s: ReplayStatus) -> String {
        let est = replay.estimate(cameras: max(1, replay.recording ? s.cameras : replay.settings.assignedCount))
        return Lf("사용 %@ · 남은 공간 %@ · 약 %@시간 · %@ ×%@%@",
                  OutputConfig.bytesText(s.bytes), OutputConfig.bytesText(est.free), String(format: "%.1f", est.hours),
                  replay.settings.codecLabel, "\(max(1, replay.settings.assignedCount))",
                  replay.settings.autoDelete ? L(" · 가득 차면 오래된 것부터 삭제") : "")
    }

    // MARK: Decks

    private func badge(_ text: String, _ color: Color, dark: Bool = false) -> some View {
        Text(text).font(.system(size: 10, weight: .heavy)).foregroundColor(dark ? .black : .white)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 3).fill(color))
    }

    private func channelPanel(_ c: Int) -> some View {
        ReplayNow { live in self.channelPanelBody(c, live.channels[c]) }
    }

    private func channelPanelBody(_ c: Int, _ ui: ReplayChannelUI) -> some View {
        let sel = replay.selected.contains(c)
        let deckColor = ReplayColors.deck[c]
        if ui.delay { return AnyView(delayPanelBody(c, ui)) }
        return AnyView(VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(c == 0 ? "DECK A" : "DECK B").font(.system(size: 13, weight: .heavy))
                ReplayModePicker(channel: c, locked: ui.delay && ui.locked)
                badge(ui.live ? "LIVE" : (ui.playing ? "PLAY" : "PAUSE"), ui.live ? Theme.program : (ui.playing ? Theme.live : Color.gray))
                if let x = ui.clip { badge(x.title, Theme.accent).truncationMode(.tail).help(clipHelp(x)) }
                else { badge("CAM \(ui.camera + 1)", ReplayColors.cam(ui.camera), dark: ui.camera == 1) }
                if !ui.smoothing.isEmpty {
                    badge(ui.smoothing, ui.smoothing.hasPrefix("AI") ? Color(red: 0.55, green: 0.3, blue: 0.9) : Color(white: 0.35))
                        .help(L("슬로모션 보간: AI = AI 렌더 프레임, AI RT = 실시간 AI, BLEND = GPU 블렌딩"))
                }
                if let n = ui.eventNumber { Text(String(format: "EVT %04d", n)).font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundColor(.secondary) }
                Spacer()
                Text(ui.live ? "" : ui.clip != nil ? String(format: "%@%.0f%%", ui.reverse ? "◀ " : "", ui.speed * 100)
                     : String(format: "%@%.0f%% · -%.1fs", ui.reverse ? "◀ " : "", ui.speed * 100, ui.behindLive))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                Button(L("LIVE")) { replay.pressLive([c]) }.disabled(ui.live).controlSize(.small)
            }
            .lineLimit(1)
            ReplayDelayPendingBox(channel: c)          // 3.0.2 review: switching to Simple Delay on air asks first
            ZStack(alignment: .bottomLeading) {
                Color.black
                if replay.remote { ReplayRemoteCell(cell: .deck(c), fps: 30) } else { MonitorView(fps: 30) { ReplayEngine.shared.deckSlots[c].latest() } }
                ReplayOwnLabel(inRemote: replay.remote) {
                    Text(burnText(ui)).font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundColor(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.65)))
                        .padding(6)
                }
                if ui.clip?.lost == true {
                    Text(L("클립 파일을 읽을 수 없음 — 마지막 화면 유지 중")).font(.system(size: 12, weight: .bold)).foregroundColor(.orange)
                        .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.8)
                        .padding(6).background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.75)))
                        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if !ui.attached && c == 0 {
                    Text(L("TAKE(프로그램 송출)용 Replay A 입력 없음 — 입력 추가 › Instant Replay"))
                        .font(.system(size: 9)).foregroundColor(.secondary)
                        .lineLimit(2).minimumScaleFactor(0.8)
                        .padding(4).background(Color.black.opacity(0.6))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipped()
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(sel ? deckColor : Color.clear, lineWidth: 2))
            .onTapGesture { replay.selected = [c] }
            ReplayCamButtons(channel: c, ui: ui)        // 3.0.2: this deck's angle in one click
            let bounds = ui.clip.map { 0...Double(max(1, $0.last)) } ?? replay.timelineBounds()
            VStack(spacing: 2) {
                HStack {
                    Text(ui.clip != nil ? "IN" : replay.timecode(Int64(bounds.lowerBound))).foregroundColor(.secondary)
                    Spacer()
                    Text(ui.clip?.dayTime(0) ?? replay.recordedClockTimecode(Int64(bounds.lowerBound))).foregroundColor(.secondary)
                    Text("→")
                    Text(ui.clip.map { $0.dayTime($0.last) } ?? replay.recordedClockTimecode(Int64(bounds.upperBound))).foregroundColor(.secondary)
                    Spacer()
                    if ui.clip != nil { Text("OUT").foregroundColor(.secondary) } else { Text("LIVE").foregroundColor(Theme.program) }
                }
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.7)
                ReplaySlider(value: Binding(get: { min(bounds.upperBound, max(bounds.lowerBound, Double(ui.position))) },
                                            set: { replay.seekTimeline($0, channel: c) }), range: bounds,
                             tint: ui.live ? Theme.program : deckColor)
            }
            .help(L("녹화된 범위 (TC · 녹화 시각) — 드래그하여 원하는 시점으로 이동"))
            HStack(spacing: 10) {
                Text("PLAY TC").font(.system(size: 8, weight: .bold)).foregroundColor(.secondary)
                Text(ui.clip?.timecode(ui.position) ?? replay.timecode(ui.position)).font(.system(size: 14, weight: .semibold, design: .monospaced))
                Text(L("녹화 시각")).font(.system(size: 8, weight: .bold)).foregroundColor(.secondary)
                Text(ui.clip?.dayTime(ui.position) ?? replay.recordedClockTimecode(ui.position)).font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundColor(ReplayColors.clock)
                Spacer()
                Text(ui.live ? "LIVE" : ui.clip.map { "OUT − " + String(format: "%.2fs", Double($0.last - ui.position) / $0.rate) } ?? String(format: "LIVE − %.2fs", ui.behindLive))
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundColor(ui.live ? Theme.program : .orange)
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            .padding(.horizontal, 7).frame(height: 25)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.65)))
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.12))))
    }

    /// 3.0.2: a deck in Simple Delay mode.
    private func delayPanelBody(_ c: Int, _ ui: ReplayChannelUI) -> some View {
        let sel = replay.selected.contains(c)
        let tag = replay.delayAirTag(c), onAir = tag != nil
        let state: (String, Color) = !replay.recording ? (L("녹화 꺼짐"), Color.gray)
            : ui.held ? (L("멈춤"), Color.yellow.opacity(0.8))
            : ui.target == 0 ? ("LIVE", Theme.program)
            : ui.building ? (L("딜레이 쌓는 중"), Color.orange)
            : (L("딜레이 중"), Theme.live)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(c == 0 ? "DECK A" : "DECK B").font(.system(size: 13, weight: .heavy))
                ReplayModePicker(channel: c, locked: ui.delay && ui.locked)
                badge(state.0 + (tag.map { " · " + $0 } ?? ""), onAir && state.1 != Theme.program ? Theme.program : state.1,
                      dark: ui.held && !onAir)
                badge("CAM \(ui.camera + 1)", ReplayColors.cam(ui.camera), dark: ui.camera == 1)
                if ui.locked { badge(L("잠김"), Color.orange, dark: true) }
                Spacer()
                if !ui.attached {
                    Text(Lf("Replay %@ 입력 없음 — 입력 추가 › Instant Replay", c == 0 ? "A" : "B"))
                        .font(.system(size: 9)).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .lineLimit(1)
            ReplayNow { live in
                ReplayDelayDeck(channel: c, ui: ui, warning: live.status.delayWarning, message: $message)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.12)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(sel ? ReplayColors.deck[c] : Color.clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture { replay.selected = [c] }
    }

    private func clipHelp(_ x: ReplayDeckClip) -> String {
        ([x.title, x.mac] + ["CAM \(x.camera + 1)"]).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func burnText(_ ui: ReplayChannelUI) -> String {
        if let x = ui.clip { return "\(x.title) · \(x.timecode(ui.position)) · \(x.dayTime(ui.position))" }
        let clock = replay.recordedClockTimecode(ui.position)
        return ui.live ? "CAM \(ui.camera + 1) · LIVE · \(clock)" : "CAM \(ui.camera + 1) · \(replay.timecode(ui.position)) · \(clock)"
    }

    // MARK: Transport

    /// Transport, marks and LIVE: one row, or two in a window too narrow for it.
    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                transport
                Divider().frame(height: 24)
                marks
                Spacer(minLength: 0)
                liveKey
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack { transport; Spacer(minLength: 0); liveKey }
                marks
            }
        }
    }

    private var transport: some View {
        ReplayNow { live in self.transportBody(live.channels).disabled(replay.transportOff).opacity(replay.transportOff ? 0.4 : 1) }
    }

    private var liveKey: some View {
        Button { replay.pressLive(nil) } label: {
            Text(L("LIVE (선택 채널)")).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                .padding(.horizontal, 12).frame(height: 28)
                .replayKey(ReplayKey.neutral)
        }
        .buttonStyle(.plain).fixedSize()
    }

    private func transportBody(_ channels: [ReplayChannelUI]) -> some View {
        HStack(spacing: 6) {
            tbtn("backward.end.fill", L("5초 뒤로")) { replay.step(seconds: -5) }
            tbtn("backward.frame.fill", L("1프레임 뒤로")) { if !TypingKeys.toField() { replay.step(frames: -1) } }
                .toolShortcut(.leftArrow)
            let playing = replay.selected.contains { channels[$0].playing }
            tbtn(playing ? "pause.fill" : "play.fill", L("재생 / 일시정지 (Space)"), wide: true) { if !TypingKeys.toField() { replay.pressPlay() } }
                .toolShortcut(.space)
            tbtn("forward.frame.fill", L("1프레임 앞으로")) { if !TypingKeys.toField() { replay.step(frames: 1) } }
                .toolShortcut(.rightArrow)
            tbtn("forward.end.fill", L("5초 앞으로")) { replay.step(seconds: 5) }
            Divider().frame(height: 24)
            let cur = channels[replay.selected.min() ?? 0]
            ForEach([0.25, 0.5, 0.75, 1.0, 2.0], id: \.self) { v in
                Button { replay.pressSpeed(v) } label: {
                    Text(String(format: "%.0f%%", v * 100)).font(.system(size: 11, weight: .bold).monospacedDigit())
                        .frame(width: 46, height: 26)
                        .replayKey(abs(cur.speed - v) < 0.001 ? Theme.accent : ReplayKey.neutral, radius: 3)
                }
                .buttonStyle(.plain)
            }
            ReplaySlider(value: Binding(get: { cur.speed }, set: { replay.pressSpeed($0) }), range: 0.05...2)
                .frame(width: 140)
            Button { replay.pressReverse(!cur.reverse) } label: {
                Text(L("역재생")).font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 28)
                    .replayKey(cur.reverse ? Theme.accent : ReplayKey.neutral)
            }
            .buttonStyle(.plain).fixedSize()
        }
    }

    private func tbtn(_ sym: String, _ help: String, wide: Bool = false, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Image(systemName: sym).font(.system(size: 13, weight: .semibold))
                .frame(width: wide ? 56 : 36, height: 28)
                .replayKey(ReplayKey.neutral)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: Marks

    private var marks: some View {
        HStack(spacing: 8) {
            mbtn(replay.pendingIn != nil ? "IN UPDATE" : "SET IN", Theme.preview) { if !TypingKeys.toField() { replay.pressIn(channel: nil) } }
                .toolShortcut("i")
            mbtn("SET OUT / SAVE CLIP", Theme.preview) { if !TypingKeys.toField() { replay.pressOut(channel: nil) { if replay.remote { message = $0 } } } }
                .toolShortcut("o")
            VStack(alignment: .leading, spacing: 1) {
                if let i = replay.pendingIn {
                    (Text("IN  \(replay.timecode(i)) · ") + Text(replay.recordedClockTimecode(i)).foregroundColor(ReplayColors.clock))
                } else {
                    Text("IN  --:--:--:--")
                }
                if replay.pendingIn == nil { Text("DUR --:--:--:--") } else { ReplayNow { _ in Text("DUR \(replay.pendingDuration() ?? "--:--:--:--")") } }
            }
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundColor(replay.pendingIn == nil ? .secondary : Theme.preview)
            .padding(.horizontal, 8).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.7)))
            ForEach([5.0, 10.0, 20.0], id: \.self) { s in
                mbtn(String(format: "QUICK %.0fs", s), Theme.button) { replay.pressQuick(seconds: s) }
                    .help(Lf("지난 %@초를 이벤트로 저장", String(format: "%.0f", s)))
            }
            Divider().frame(height: 24)
            mbtn(L("▶ 마지막 클립"), Theme.button) { replay.pressLastClip() }
            mbtn(L("클립 TAKE"), Theme.live) { replay.pressTake { message = $0 } }
                .help(L("마지막 이벤트를 Replay A로 재생하면서 프로그램에 올리고, 끝나면 원래 화면으로 돌아갑니다"))
        }
    }

    private func mbtn(_ title: String, _ color: Color, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Text(title).font(.system(size: 11, weight: .heavy))
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 10).frame(height: 28)
                .replayKey(color == Theme.button ? ReplayKey.neutral : color.opacity(0.85))
        }
        .buttonStyle(.plain)
    }
}

/// Input tile chip: which replay CAM (R1–R4) this input records as; click to change. Option "tidy tiles"
/// (off by default): nothing while the input records for no CAM; it is then assigned in the ⚙ menu › Replay source.
struct ReplaySlotChip: View {
    static let tidyKey = "tileTidyReplayProps"
    @ObservedObject var replay = ReplayEngine.shared
    @Environment(SwitcherEngine.self) var engine
    @AppStorage(ReplaySlotChip.tidyKey) private var tidy = false
    let input: InputSource

    var body: some View {
        let slot = replay.slot(of: input.id)
        if slot != nil || !tidy {
        Menu {
            Text(L("리플레이 소스"))
            ReplaySlotMenuItems(input: input)
        } label: {
            Text(slot.map { "R\($0 + 1)" } ?? "R")
                .font(.system(size: 9, weight: .heavy))
                .foregroundColor(slot == 1 ? .black : (slot == nil ? .secondary : .white))
                .padding(.horizontal, 4).frame(height: 15)
                .background(RoundedRectangle(cornerRadius: 3).fill(slot.map { ReplayColors.cam($0) } ?? Theme.button.opacity(0.6)))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(slot.map { Lf("리플레이 CAM %@ 로 녹화 중 — 클릭해서 변경", "\($0 + 1)") } ?? L("리플레이 소스로 지정 (CAM 1–4)"))
        }
    }
}

/// None / CAM 1–4 for an input: in its R chip and in the input's ⚙ menu (where an input is first assigned).
struct ReplaySlotMenuItems: View {
    @ObservedObject var replay = ReplayEngine.shared
    @Environment(SwitcherEngine.self) var engine
    let input: InputSource

    var body: some View {
        let slot = replay.slot(of: input.id)
        Button((slot == nil ? "✓ " : "") + L("없음 (녹화 안 함)")) { if let s = slot { replay.setSource(s, nil) } }
        ForEach(0..<ReplaySettings.maxCameras, id: \.self) { k in
            let cur = replay.settings.slots[k].flatMap { engine.input(withID: $0) }
            Button((slot == k ? "✓ " : "") + "CAM \(k + 1)" + (cur != nil && slot != k ? " — \(cur!.name)" : (cur == nil ? L(" — (비어 있음)") : ""))) {
                replay.setSource(k, input.id)
            }
        }
        Divider()
        Text(L("이미 쓰는 CAM 을 고르면 그 자리를 바꿈"))
    }
}

/// Replay settings: sources, recording format, slow motion, folder, disk limit.
struct ReplaySettingsSheet: View {
    @ReplayDesk var replay
    @Environment(\.dismiss) private var dismiss
    @ViewState private var clearNote: String? = nil

    /// Cut / Mix / Wipe / Stinger 1–4 and, for Mix and Wipe, the duration. A stinger without media says so (it cuts).
    private func takeRow(_ title: String, _ take: Binding<ReplayTake>, _ ms: Binding<Int>) -> some View {
        HStack {
            Picker(title, selection: take) {
                ForEach(ReplayTake.allCases) { t in
                    if let slot = t.stingerSlot, !replay.hasStinger(slot) {
                        Text(t.label + " (" + L("미디어 없음") + ")").foregroundColor(.secondary).tag(t)
                    } else {
                        Text(t.label).tag(t)
                    }
                }
            }
            if take.wrappedValue.hasDuration {
                Stepper(value: ms, in: 100...5000, step: 100) {
                    Text(String(format: "%.1fs", Double(ms.wrappedValue) / 1000)).monospacedDigit()
                }
                .fixedSize()
            }
        }
    }

    private var formatTag: Binding<String> {
        Binding(get: {
                    let st = replay.settings
                    return st.isProRes ? st.codec : (st.isHEVC ? "hevc:\(st.hevcQuality)" : "h264:\(st.quality)")
                },
                set: { v in
                    if v.hasPrefix("h264:"), let q = Int(v.dropFirst(5)) {
                        replay.settings.codec = "h264"; replay.settings.quality = q
                    } else if v.hasPrefix("hevc:"), let q = Int(v.dropFirst(5)) {
                        replay.settings.codec = "hevc"; replay.settings.hevcQuality = q
                    } else {
                        replay.settings.codec = v
                    }
                })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("리플레이 설정")).font(.headline)
            if replay.remote, let n = replay.note { Text(n).font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true) }
            Form {
                ReplayMacSetupRows()
                Section(L("리플레이 소스 (CAM 1–4) — 빈 칸은 녹화하지 않음")) {
                    ForEach(0..<ReplaySettings.maxCameras, id: \.self) { k in
                        Picker("CAM \(k + 1)", selection: Binding(
                            get: { replay.source(replay.settings.slots[k])?.id.uuidString ?? "" },
                            set: { replay.setSource(k, UUID(uuidString: $0)) })) {
                            Text(L("없음")).tag("")
                            ForEach(replay.sources) { i in
                                Text(i.title).tag(i.id.uuidString)
                            }
                        }
                    }
                    Text(L("녹화 중에도 바꿀 수 있습니다 — 바꾼 CAM 만 새 소스로 이어서 녹화 (TC 유지)."))
                        .font(.caption).foregroundColor(.secondary)
                }
                Section(L("녹화 형식")) {
                    Picker(L("형식 (카메라당)"), selection: formatTag) {
                        Text(L("HEVC Intra · 표준 ≈42 Mbps (권장)")).tag("hevc:65")
                        Text(L("HEVC Intra · 고화질 ≈59 Mbps")).tag("hevc:72")
                        Text(L("HEVC Intra · 최고 ≈85 Mbps")).tag("hevc:80")
                        Text(L("H.264 Intra · 100 Mbps (호환)")).tag("h264:100000")
                        Text(L("H.264 Intra · 60 Mbps (호환)")).tag("h264:60000")
                        Text(L("ProRes 422 Proxy (하드웨어)")).tag("prores_proxy")
                        Text(L("ProRes 422 LT (하드웨어)")).tag("prores_lt")
                    }
                    if replay.settings.isProRes {
                        if replay.proRes {
                            Text(Lf("✓ 이 맥(%@)은 ProRes 하드웨어 엔진으로 녹화합니다. 탐색·역재생이 가볍고 화질이 좋지만 용량이 큽니다.", replay.chip))
                                .font(.caption).foregroundColor(.secondary)
                        } else {
                            Text(Lf("⚠︎ 이 맥(%@)에는 ProRes 하드웨어 엔진이 없어 CPU로 인코딩합니다 — 4캠에는 H.264 를 권장합니다.", replay.chip))
                                .font(.caption).foregroundColor(.orange)
                        }
                    }
                    if !replay.remote { EncodeLoadSection() } else if let l = ReplayMirror.shared.load {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(L("메인 맥의 압축 사용량")).font(.system(size: 12, weight: .semibold))
                            EncodeLoadMeter(load: l)
                            Text(EncodeLoadMeter.percent(l) + " · " + EncodeLoadMeter.says(l)).font(.caption).foregroundColor(.secondary)
                        }
                    }
                    // free space is measured in the background: redraw every second, and say "checking"
                    // instead of "0KB" until the first measurement is in
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let cams = "\(max(1, replay.settings.assignedCount))"
                        let est = replay.estimate(cameras: max(1, replay.settings.assignedCount))
                        Text((est.free > 0
                             ? Lf("카메라 %@대 · 시간당 %@ · 남은 공간 %@ → 약 %@시간 녹화 가능",
                                  cams, OutputConfig.bytesText(est.perHour),
                                  OutputConfig.bytesText(est.free), String(format: "%.1f", est.hours))
                             : Lf("카메라 %@대 · 시간당 %@ · 남은 공간 확인 중…", cams, OutputConfig.bytesText(est.perHour))) + (replay.sizeIsGuess ? " · " + L("화면에 따라 다름") : ""))
                            .font(.caption).monospacedDigit().foregroundColor(.secondary)
                    }
                    let size = replay.programSize
                    if size.scaled {      // 3.0.2: program larger than 1080p
                        Text(Lf("리플레이는 최대 1080p로 녹화합니다. 지금 프로그램(%@)은 줄여서 녹화하고, 리플레이와 딜레이는 다시 키워서 내보냅니다. 여러 카메라를 동시에 4K로 녹화하면 맥의 비디오 인코더가 안정적으로 따라가지 못하기 때문입니다.", "\(size.w)×\(size.h)"))
                            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(L("형식을 바꾸면 다음 녹화 시작 때 새 세션으로 시작합니다."))
                        .font(.caption).foregroundColor(.secondary)
                }
                Section(L("슬로모션")) {
                    Toggle(L("AI 프레임 보간 (클립 저장 시 자동, 빠른 맥은 실시간)"), isOn: $replay.settings.aiSlow)
                    Text(L("GPU를 많이 씁니다. 송출 프레임이 밀리면 자동으로 GPU 블렌딩으로 바꾸고, 클립 AI 작업도 잠시 멈춥니다. 방송 중 끊김이 보이면 꺼 두세요."))
                        .font(.caption).foregroundColor(.secondary)
                    Toggle(L("GPU 블렌딩 (AI 준비 전·AI 미지원 맥에서 즉시 부드럽게)"), isOn: $replay.settings.smoothSlow)
                    if !replay.aiInfo.isEmpty {
                        Text(replay.aiInfo).font(.caption).foregroundColor(.secondary)
                    }
                }
                Section(L("저장 위치")) {
                    HStack {
                        if replay.remote { ReplayMainFolder(path: replay.settings.folder) { replay.settings.folder = $0 } } else {
                            Text(replay.settings.folderPath).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button(L("폴더 선택…")) { ReplayKeepRows.chooseFolder() }
                        }
                    }
                    HStack {
                        Text(L("최대 용량"))
                        TextField("", value: $replay.settings.maxGB, format: .number).frame(width: 70)
                        Text(L("GB (0 = 디스크 남은 공간까지)")).foregroundColor(.secondary)
                    }
                    ReplayKeepRows()
                    Toggle(L("가득 차면 가장 오래된 영상부터 지우고 계속 녹화"), isOn: $replay.settings.autoDelete)
                    // 3.0.2: the longest Simple Delay = what this buffer keeps now
                    ReplayNow { live in
                        LabeledContent(L("딜레이 최대")) {
                            Text(live.status.delayMax.map { ReplayText.duration($0) } ?? "—").monospacedDigit()
                        }
                    }
                    Text(L("딜레이 중에는 아직 내보내지 않은 딜레이 구간을 지우지 않습니다 — 그보다 오래된 영상만 지웁니다."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Section(L("재생 오디오")) {
                    Picker(L("재생 오디오"), selection: $replay.settings.audioFollowsCamera) {
                        Text(L("화면에 나오는 CAM 의 소스 오디오")).tag(true)
                        Text(L("프로그램(마스터) 오디오")).tag(false)
                    }
                    Text(L("CAM 마다 그 입력의 오디오(페이더 전)를 따로 녹화합니다. 오디오가 없는 소스는 무음, 그 CAM 오디오가 없는 구간은 프로그램 오디오로 재생합니다."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Section(L("재생 설정")) {
                    Toggle(L("REPLAY → 프로그램: 이벤트가 끝나면 원래 화면으로 돌아가기"), isOn: $replay.settings.autoReturn)
                    // 2.9.6 (#132, otiumvisuals): the switch used going in and on the automatic return (default: cut)
                    takeRow(L("REPLAY → 프로그램: 들어갈 때"), $replay.settings.inTransition, $replay.settings.inDurationMs)
                    takeRow(L("돌아올 때"), $replay.settings.outTransition, $replay.settings.outDurationMs)
                        .disabled(!replay.settings.autoReturn)
                    Toggle(L("새 클립을 자동으로 Video Cue 'Replays' 목록에 추가"), isOn: $replay.settings.toVideoCue)
                    Stepper(value: $replay.settings.videoCuePlayer, in: 1...replay.cuePlayers) {
                        Text(Lf("Video Cue 플레이어 %@", "\(replay.settings.videoCuePlayer)"))
                    }
                    HStack {
                        Text(L("프리롤"))
                        Slider(value: $replay.settings.preRoll, in: 0...5, step: 0.5).frame(width: 160)
                        Text(String(format: "%.1fs", replay.settings.preRoll)).monospacedDigit()
                    }
                }
                Section(L("딜레이")) {
                    Toggle(L("라이브 소리 섞임 막기 (Program에 딜레이가 나갈 때)"),
                           isOn: Binding(get: { replay.delayOnMixes }, set: { replay.delayOnMixes = $0 }))
                    Text(L("Program에 30분 전 딜레이 화면이 나가는데 Master에 켜 둔 마이크가 지금 소리로 섞여 나가는 실수를 막습니다. 켜면 딜레이가 보이는 동안 Master 대신 딜레이의 소리만 나갑니다. Master로 하는 라이브 해설과 음악도 나가지 않습니다. 라이브 소리를 버스로 나눠 Master에서 빼 두었거나, 출력에서 딜레이 채널을 직접 골랐다면 필요 없습니다. ME 2와 Preview를 Master 소리로 내보내는 출력도 같습니다. 기본은 꺼짐입니다."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    Toggle(L("딜레이 출력의 소리가 믹서의 음소거·페이더를 따르기"),
                           isOn: Binding(get: { replay.delayFollowsStrip }, set: { replay.delayFollowsStrip = $0 }))
                    Text(L("딜레이 입력을 직접 고른 출력에 적용됩니다. 끄면(기본) 믹서에서 리플레이 채널을 음소거해도 그 출력의 소리는 그대로 나갑니다."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    Button(L("녹화된 영상과 이벤트 모두 삭제"), role: .destructive) { replay.pressClear { clearNote = $0 } }
                    if let clearNote { Text(clearNote).font(.caption).foregroundColor(.orange) }
                    Text(L("영상은 프레임마다 독립 압축(인트라)으로 저장되어 슬로모션·역재생·프레임 이동이 정확합니다."))
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .formStyle(.grouped).disabled(!replay.ready)
            HStack { Spacer(); Button(L("닫기")) { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(16)
        .frame(width: 600, height: Self.height)
    }
    /// 720 in the app; the 3.0.0 release-shot hook ("replaysettings-tall") draws the whole form once.
    static var height: CGFloat = 720
}


/// Replay window keys: in the hardware look dark raised keys (same as the switcher), else the flat buttons.
enum ReplayKey {
    static var neutral: Color { AppLook.hardware ? HWLook.key : Theme.button }
}

extension View {
    /// Key face: fill + (hardware look) aluminium relief.
    func replayKey(_ fill: Color, radius: CGFloat = 4) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .hmBevel(cornerRadius: radius)
    }
}

/// A hardware-look key as a button style (Talent Cue window). Static fills only: no shadow or blur passes.
struct HWKeyStyle: ButtonStyle {
    var fill: Color = ReplayKey.neutral
    func makeBody(configuration: Configuration) -> some View { Face(label: configuration.label, fill: fill, pressed: configuration.isPressed) }

    private struct Face<Label: View>: View {
        @Environment(\.isEnabled) private var enabled
        let label: Label, fill: Color, pressed: Bool
        var body: some View {
            label.font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                .padding(.horizontal, 10).frame(minHeight: 24)
                .replayKey(fill)
                .opacity(!enabled ? 0.4 : pressed ? 0.75 : 1)
        }
    }
}

extension View {
    /// Hardware look: a raised key in `fill`; otherwise the system button as before (prominent, tinted `cleanTint`).
    @ViewBuilder func cueKey(_ fill: Color? = nil, prominent: Bool = false, cleanTint: Color? = nil) -> some View {
        if AppLook.hardware { buttonStyle(HWKeyStyle(fill: fill ?? ReplayKey.neutral)) }
        else if prominent { buttonStyle(.borderedProminent).tint(cleanTint) }
        else { self }
    }
}

/// Speed / scrub slider: the hardware groove in the hardware look, else the system slider.
struct ReplaySlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var tint: Color = Theme.accent

    var body: some View {
        if AppLook.hardware {
            GrooveSlider(value: $value, range: range).frame(height: 20)
        } else {
            Slider(value: $value, in: range).tint(tint)
        }
    }
}


/// 3.0.2: two decks side by side, the offered width split by `parts` (1.6 : 1 for a Simple Delay deck next to a
/// Replay deck), top-aligned; as tall as the taller deck.
struct ReplayDeckRow: Layout {
    let parts: [CGFloat]
    let spacing: CGFloat

    private func widths(_ total: CGFloat, _ n: Int) -> [CGFloat] {
        let p = (0..<n).map { $0 < parts.count ? parts[$0] : 1 }
        let room = max(0, total - spacing * CGFloat(max(0, n - 1)))
        let sum = max(0.001, p.reduce(0, +))
        return p.map { room * $0 / sum }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let total = proposal.width, total.isFinite else {
            // ideal: each deck's ideal width
            let s = subviews.map { $0.sizeThatFits(.unspecified) }
            return CGSize(width: s.map(\.width).reduce(0, +) + spacing * CGFloat(max(0, s.count - 1)),
                          height: s.map(\.height).max() ?? 0)
        }
        let ws = widths(total, subviews.count)
        let h = zip(subviews, ws).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: proposal.height)).height }.max() ?? 0
        return CGSize(width: total, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (v, w) in zip(subviews, widths(bounds.width, subviews.count)) {
            v.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                    proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w + spacing
        }
    }
}

