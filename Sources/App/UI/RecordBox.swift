import SwiftUI

// 3.0.7 (승훈): a press on REC while something records opens this box right above the button.

/// Pause, go on or end: one recording (three buttons), or several (a list: normal ones, then MultiCorder's), as it is now.
struct RecordBox: View {
    @Environment(SwitcherEngine.self) var engine
    /// Starts the normal recordings while only MultiCorder records.
    let start: () -> Void
    let close: () -> Void

    private static var pauseWord: String { L("일시정지") }
    private static var resumeWord: String { L("재개") }
    static let red = Color(red: 1, green: 0.42, blue: 0.38), orange = Color(red: 0.98, green: 0.78, blue: 0.46), green = Color(red: 0.24, green: 0.62, blue: 0.36)

    var body: some View {
        Ticker(every: 1) { ctx in
            let rows = engine.recordRows
            Group {
                if rows.isEmpty { Text(L("녹화가 끝났습니다")).foregroundColor(Color(white: 0.72)).frame(width: 290, alignment: .leading) }     // as wide as one recording: the box doesn't shrink while it closes
                else if rows.count > 1 { list(rows, ctx.date) }
                else { single(rows[0], ctx.date) }
            }
            .padding(14)
            .onChange(of: rows.isEmpty) { _, none in if none { close() } }
        }
        .font(.system(size: 13))
        .foregroundColor(Theme.buttonText)
        .background(Color(red: 0.14, green: 0.153, blue: 0.17).scaleEffect(1.5))      // the arrow too
        .environment(\.colorScheme, .dark)
    }

    // MARK: one recording

    private func single(_ r: RecordRow, _ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(r.pausedSince == nil ? L("녹화 중입니다. 어떻게 할까요?") : L("녹화가 일시정지 상태입니다")).font(.system(size: 15, weight: .semibold))
            HStack(spacing: 6) {
                Text(r.iso ? "MultiCorder · " + r.name : r.name).lineLimit(1).truncationMode(.middle)
                state(r, now).fixedSize()
            }
            .font(.system(size: 12))
            Text(L("스트리밍과 리플레이는 계속됩니다")).font(.system(size: 12)).foregroundColor(Color(white: 0.72)).padding(.bottom, 4)
            if r.pausedSince == nil {
                wide(L("일시정지"), BlinkingLabel.orange) { close(); pause([r]) }
            } else {
                wide(L("녹화 재개"), Self.green) { engine.pauseRecordings(false, [r]); close() }
            }
            wide(L("녹화 끝내기"), Theme.live) { close(); end(r) }
            wide(r.pausedSince == nil ? L("계속 녹화") : L("일시정지 유지"), Theme.button, close)
            startNormal([r])
        }
        .frame(width: 290)
    }

    private func wide(_ t: String, _ color: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Text(t).font(.system(size: 13, weight: .semibold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(height: 34).background(color)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)).hmBevel(cornerRadius: Theme.radius)
        }
        .buttonStyle(.plain)
    }

    // MARK: several

    @ViewBuilder private func list(_ rows: [RecordRow], _ now: Date) -> some View {
        let files = rows.filter { !$0.iso }, isos = rows.filter(\.iso), resting = rows.filter { $0.pausedSince != nil }.count
        VStack(alignment: .leading, spacing: 10) {
            if !files.isEmpty || canStart(rows) { section(L("일반 녹화"), files, now) }
            if !isos.isEmpty { section(L("입력별 녹화 (MultiCorder)"), isos, now) }
            Divider()
            HStack(spacing: 10) {
                Text(resting == 0 ? L("스트리밍과 리플레이는 계속됩니다") : resting == rows.count ? L("모두 일시정지했습니다") : Lf("%@개 녹화 중 · %@개 일시정지", "\(rows.count - resting)", "\(resting)"))
                    .font(.system(size: 12)).foregroundColor(resting == 0 ? Color(white: 0.72) : Self.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                small(L("닫기"), Theme.button, close)
            }
        }
        .frame(width: 400)
    }

    private func section(_ title: String, _ rows: [RecordRow], _ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                Spacer(minLength: 8)
                if rows.contains(where: { $0.pausedSince == nil }) {
                    small(L("모두 일시정지"), BlinkingLabel.orange) { pause(rows.filter { $0.pausedSince == nil }) }
                } else if !rows.isEmpty {
                    small(L("모두 재개"), Self.green) { engine.pauseRecordings(false, rows) }
                }
            }
            if rows.isEmpty { startNormal(engine.recordRows) }
            // more inputs than fit: the list scrolls, the buttons above stay
            if rows.count > 7 { ScrollView { lines(rows, now) }.frame(height: 6.5 * 45) } else { lines(rows, now) }
        }
    }

    private func lines(_ rows: [RecordRow], _ now: Date) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { r in
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name).lineLimit(1).truncationMode(.middle).help(r.name)
                        state(r, now).font(.system(size: 11)).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if r.pausedSince == nil { small(Self.pauseWord, Theme.button) { pause([r]) } }
                    else { small(Self.resumeWord, Self.green) { engine.pauseRecordings(false, [r]) } }
                    small(L("끝내기"), Theme.button) { end(r) }
                }
                .frame(height: 45)
                .overlay(alignment: .top) { Theme.hairline.frame(height: 1) }
            }
        }
    }

    private func small(_ t: String, _ color: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Text(t).font(.system(size: 12, weight: .semibold)).foregroundColor(.white).lineLimit(1).fixedSize()
                .padding(.horizontal, 10).frame(minWidth: 58).frame(height: 28).background(color)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)).hmBevel(cornerRadius: Theme.radius)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func state(_ r: RecordRow, _ now: Date) -> some View {
        if let p = r.pausedSince { Text(L("일시정지됨") + " " + RecordRow.rest(p, now)).monospacedDigit().foregroundColor(Self.orange) }
        else if r.since == nil { Text(L("⚠ REC 멈춤")).foregroundColor(Self.red) }
        else { Text("● " + L("녹화 중") + " " + RecordRow.clock(r.since, now)).monospacedDigit().foregroundColor(Self.red) }
    }

    // MARK: what the buttons do

    private func canStart(_ rows: [RecordRow]) -> Bool {
        !rows.contains { !$0.iso } && engine.outputs.contains { $0.config.kind == .record && !$0.config.returnFeed }
    }
    @ViewBuilder private func startNormal(_ rows: [RecordRow]) -> some View {
        if canStart(rows) { wide(L("일반 녹화도 시작"), Theme.button) { close(); start() } }
    }
    /// Held 2 seconds while the show lock is on; going on again never is.
    private func pause(_ rows: [RecordRow]) {
        let go = { [engine] in engine.pauseRecordings(true, engine.recordRows.filter { r in rows.contains { $0.id == r.id } }) }
        ShowLock.run(L("녹화 일시정지"), go)
    }
    /// Asks once more (locked: the 2 seconds are that question).
    private func end(_ r: RecordRow) {
        let go = { [engine] in if let now = engine.recordRows.first(where: { $0.id == r.id }) { engine.endRecording(now) } }
        LossConfirm.ask(Lf("%@ 녹화를 끝낼까요?", r.name), L("끝내면 이 녹화 파일이 닫힙니다. 다른 녹화는 계속됩니다."), L("녹화 끝내기"), go: go)
    }
}
