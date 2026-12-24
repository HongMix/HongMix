import SwiftUI

/// 3.0.2: "What can this Mac run at once?" The numbers come from the Encoding Test; nothing is started or changed here.
struct EncodingPlan: Equatable {
    var streams = 1, record = 1, cameras = 0, replay = 0
    var streamCodec = "h264", recordCodec = "h264", cameraCodec = "hevc", replayCodec = "hevc"
    var uhd = false, fps = 60000.0 / 1001

    static let streamCodecs = ["h264", "hevc"]
    static var fileCodecs: [String] { streamCodecs + (ReplayCaps.proResHardware ? ["prores"] : []) }
    static var replayCodecs: [String] { ["hevc", "h264"] + (ReplayCaps.proResHardware ? ["prores_proxy", "prores_lt"] : []) }
    static let rates: [Double] = [60, 60000.0 / 1001, 50, 30, 30000.0 / 1001, 25]
    static let most = (streams: 8, record: 1, cameras: 12, replay: 4)

    static func name(_ codec: String) -> String {
        switch codec {
        case "h264": return "H.264"
        case "hevc": return "HEVC"
        case "prores_lt": return "ProRes 422 LT"
        case "prores_proxy": return "ProRes 422 Proxy"
        default: return "ProRes 422"
        }
    }

    init() {}
    /// What the project is set up for.
    init(_ e: SwitcherEngine) {
        let s = e.outputs.filter { $0.config.kind == .stream }, r = e.outputs.filter { $0.config.kind == .record }
        streams = min(Self.most.streams, s.count); record = min(1, r.count)
        cameras = min(Self.most.cameras, e.inputs.filter(\.multiCorder).count)
        replay = ReplayEngine.shared.settings.assignedCount
        if streams + record + cameras + replay == 0 { streams = 1; record = 1 }
        streamCodec = Self.pick(s.first?.config.videoCodec, Self.streamCodecs)
        recordCodec = Self.pick(r.first?.config.videoCodec, Self.fileCodecs)
        cameraCodec = Self.pick(e.multiCorderSettings.videoCodec, Self.fileCodecs)
        replayCodec = Self.pick(ReplayEngine.shared.settings.codec, Self.replayCodecs)
        uhd = e.format.width * e.format.height > 1920 * 1080
        fps = Self.rates.min { abs($0 - e.format.fps) < abs($1 - e.format.fps) }!
    }
    private static func pick(_ c: String?, _ list: [String]) -> String { c.flatMap { list.contains($0) ? $0 : nil } ?? list[0] }

    var jobs: [EncodeLoad.Job] {
        let hd = Int(EncodeLoad.hd), files = uhd ? Int(EncodeLoad.uhd) : hd       // Replay records 1080p at most; streams go out in HD
        func n(_ count: Int, _ codec: String, _ px: Int, intra: Bool = false) -> [EncodeLoad.Job] { Array(repeating: .init(codec: codec, pixels: px, fps: fps, intra: intra), count: max(0, count)) }
        return n(streams, streamCodec, hd) + n(record, recordCodec, files) + n(cameras, cameraCodec, files) + n(replay, replayCodec, hd, intra: true)
    }
    func load(_ s: EncoderSpeeds) -> Double { jobs.isEmpty ? 0 : EncodeLoad.estimate(jobs, on: s) ?? 0 }
    var hasProRes: Bool { jobs.contains { $0.codec.hasPrefix("prores") } }

    /// How many more of one kind still lose nothing.
    private func room(_ k: WritableKeyPath<EncodingPlan, Int>, _ top: Int, _ s: EncoderSpeeds) -> Int {
        var p = self, n = 0
        while p[keyPath: k] < top { p[keyPath: k] += 1; if p.load(s) > EncodeLoad.tight { break }; n += 1 }
        return n
    }
    /// What to leave out, the least important first: camera recordings, Replay cameras, streams after the first. One kind alone if that will do.
    /// The first stream and the Program recording only when nothing else is left.
    private func less(_ s: EncoderSpeeds) -> [String]? {
        typealias Kind = (key: WritableKeyPath<EncodingPlan, Int>, keep: Int, name: (Int) -> String)
        let order: [Kind] = [
            (\.cameras, 0, { $0 == 1 ? L("카메라 녹화 1개 줄이기") : Lf("카메라 녹화 %@개 줄이기", "\($0)") }),
            (\.replay, 0, { $0 == 1 ? L("리플레이 카메라 1대 줄이기") : Lf("리플레이 카메라 %@대 줄이기", "\($0)") }),
            (\.streams, 1, { $0 == 1 ? L("송출 1개 줄이기") : Lf("송출 %@개 줄이기", "\($0)") })]
        func cut(_ p: inout EncodingPlan, _ k: Kind) -> (n: Int, done: Bool) {
            var n = 0
            while p[keyPath: k.key] > k.keep { p[keyPath: k.key] -= 1; n += 1; if p.load(s) <= EncodeLoad.tight { return (n, true) } }
            return (n, false)
        }
        for k in order { var p = self; let c = cut(&p, k); if c.done { return [k.name(c.n)] } }
        var p = self, all: [String] = []
        for k in order { let c = cut(&p, k); if c.n > 0 { all.append(k.name(c.n)) }; if c.done { return all } }
        return nil
    }
    func advice(_ s: EncoderSpeeds) -> String {
        if jobs.isEmpty { return "" }
        if load(s) <= EncodeLoad.tight {
            let c = room(\.cameras, Self.most.cameras, s), t = room(\.streams, Self.most.streams, s)
            let more = [c > 0 ? (c == 1 ? L("카메라 녹화 1개") : Lf("카메라 녹화 %@개", "\(c)")) : nil, t > 0 ? (t == 1 ? L("송출 1개") : Lf("송출 %@개", "\(t)")) : nil].compactMap { $0 }
            return more.isEmpty ? L("안정 범위를 지키려면 더 켜지 마세요.")
                : Lf("안정 범위 안에서 더 켤 수 있는 것: %@", more.count == 2 ? Lf("%@ 또는 %@", more[0], more[1]) : more[0])
        }
        return less(s).map { Lf("안정 범위로 맞추려면: %@", $0.joined(separator: " · ")) } ?? L("개수를 줄이거나 다른 코덱을 골라 보세요.")
    }
}

/// One line in the Pre-show Check that opens the test.
struct EncodingTestButton: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var run = EncoderTestRun.shared
    @ViewState private var open = false
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("인코딩 테스트")).font(.system(size: 13, weight: .semibold))
                Text(run.running ? L("재고 있습니다…") : run.speeds != nil ? result(run.speeds!) + L("눌러서 개수를 골라 보세요")
                     : run.outdated ? L("다른 맥에서 잰 값이라 다시 재야 합니다. 약 40초 걸립니다.") : L("송출, 녹화, 리플레이를 몇 개까지 돌릴 수 있는지 봅니다"))
                    .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(L("열기")) { open = true }.accessibilityLabel(L("인코딩 테스트 열기"))
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.21)))
        .sheet(isPresented: $open) { EncodingTestSheet(plan: EncodingPlan(engine)) { open = false }.environment(engine) }
    }
    /// "1080p59.94 HEVC: up to 8 · "
    private func result(_ s: EncoderSpeeds) -> String {
        let f = engine.format, uhd = f.width * f.height > 1920 * 1080
        let n = EncodeLoad.most("hevc", pixels: uhd ? EncodeLoad.uhd : EncodeLoad.hd, fps: f.fps, on: s, within: EncodeLoad.tight)
        return n > 0 ? Lf("%@ HEVC %@개까지", f.name, "\(n)") + " · " : ""
    }
}

struct EncodingTestSheet: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject private var run = EncoderTestRun.shared
    @ViewState private var plan: EncodingPlan
    private let close: () -> Void
    init(plan: EncodingPlan, close: @escaping () -> Void) { _plan = ViewState(wrappedValue: plan); self.close = close }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("인코딩 테스트")).font(.title2.bold())
                if run.speeds != nil && !run.running { line(L("개수를 고르면 잰 성능으로 미리 계산합니다. 실제로 켜지는 않습니다.")) }
            }
            if run.running { measuring } else if let s = run.speeds { result(s); rows; notes(s) } else { new }
            if let n = run.note, !run.running {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    Text(n).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout).foregroundColor(.orange)
            }
            buttons
        }
        .padding(20)
        .frame(width: 600)
        .preferredColorScheme(.dark)
    }

    private func line(_ t: String) -> some View { Text(t).font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }

    // MARK: before and during

    private var new: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(run.outdated ? L("다른 맥에서 잰 값이라 다시 재야 합니다. 약 40초 걸립니다.") : L("먼저 이 맥의 인코딩 성능을 잽니다. 약 40초 걸립니다."))
                .fixedSize(horizontal: false, vertical: true)
            line(L("송출이나 녹화를 하지 않을 때 해 주세요."))
        }
        .padding(.vertical, 14)
    }
    private var measuring: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("재고 있습니다…"))
            ProgressView(value: min(1, max(0, 1 - Double(run.secondsLeft) / EncoderTestRun.seconds)))
            line(Lf("약 %@초 남았습니다. 녹화나 송출을 켜면 바로 멈춥니다.", "\(run.secondsLeft)"))
        }
        .padding(.vertical, 14)
    }

    // MARK: the answer

    private func result(_ s: EncoderSpeeds) -> some View {
        let l = plan.load(s), over = l > EncodeLoad.limit, tight = l > EncodeLoad.tight
        let light = over ? Color(red: 1, green: 0.54, blue: 0.5) : tight ? Color(red: 0.94, green: 0.73, blue: 0.34) : Color(red: 0.55, green: 0.72, blue: 1)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(EncodeLoadMeter.percent(l)).font(.system(size: 32, weight: .bold)).monospacedDigit()
                if plan.jobs.isEmpty {
                    Text(L("하나 이상 고르세요")).font(.headline)
                } else {
                    Label(EncodeLoadMeter.says(l), systemImage: over ? "xmark.octagon" : tight ? "exclamationmark.triangle" : "checkmark.circle").font(.headline)
                }
            }
            .foregroundColor(plan.jobs.isEmpty ? .secondary : light)
            bar(l)
            Text(plan.advice(s).isEmpty ? " " : plan.advice(s)).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.09)))
        .accessibilityElement(children: .combine)
    }

    /// 0 to 120 %, with the two limits marked and named.
    private func bar(_ l: Double) -> some View {
        GeometryReader { g in
            let w = g.size.width, a = w * EncodeLoad.tight / 1.2, b = w * EncodeLoad.limit / 1.2
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.25)).frame(height: 16)
                Rectangle().fill(EncodeLoadMeter.color(l)).frame(width: w * min(1.2, l) / 1.2, height: 16)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                ForEach([a, b], id: \.self) { Rectangle().fill(Color.white.opacity(0.8)).frame(width: 2, height: 16).offset(x: $0 - 1) }
                Text(L("안정 85%")).fixedSize().frame(width: a - 4, alignment: .trailing).offset(y: 19)
                Text(L("한계 100%")).fixedSize().offset(x: b + 4, y: 19)
            }
            .font(.caption).foregroundColor(.secondary)
        }
        .frame(height: 34)
        .accessibilityHidden(true)
    }

    // MARK: what to run

    private var rows: some View {
        VStack(spacing: 0) {
            count(L("송출"), "HD", $plan.streams, EncodingPlan.most.streams, $plan.streamCodec, EncodingPlan.streamCodecs)
            count(L("프로그램 녹화"), size, $plan.record, EncodingPlan.most.record, $plan.recordCodec, EncodingPlan.fileCodecs)
            count(L("카메라 따로 녹화"), size, $plan.cameras, EncodingPlan.most.cameras, $plan.cameraCodec, EncodingPlan.fileCodecs)
            count(L("리플레이 카메라"), L("최대 4대") + " · HD", $plan.replay, EncodingPlan.most.replay, $plan.replayCodec, EncodingPlan.replayCodecs)
            row(L("녹화 크기")) {
                Picker(L("녹화 크기"), selection: $plan.uhd) { Text(verbatim: "HD").tag(false); Text(verbatim: "4K").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            row(L("프레임 속도")) {
                Picker(L("프레임 속도"), selection: $plan.fps) {
                    ForEach(EncodingPlan.rates, id: \.self) { r in Text(verbatim: r.rounded() == r ? "\(Int(r))" : String(format: "%.2f", r)).tag(r) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }
    }
    private var size: String { plan.uhd ? "4K" : "HD" }

    private func row<C: View>(_ title: String, _ note: String = "", @ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).fontWeight(.semibold)
                    if !note.isEmpty { Text(note).font(.caption).foregroundColor(.secondary) }
                }
                Spacer(minLength: 8)
                c()
            }
            .frame(minHeight: 40)
            Divider()
        }
    }
    private func count(_ title: String, _ note: String, _ n: Binding<Int>, _ top: Int, _ codec: Binding<String>, _ codecs: [String]) -> some View {
        row(title, note) {
            Picker(title, selection: codec) { ForEach(codecs, id: \.self) { Text(verbatim: EncodingPlan.name($0)).tag($0) } }
                .pickerStyle(.menu).labelsHidden().frame(width: 160)
            Text("\(n.wrappedValue)").font(.title3.bold()).monospacedDigit().frame(width: 28, alignment: .trailing)
            Stepper(title, value: n, in: 0...top).labelsHidden()
        }
    }

    private func notes(_ s: EncoderSpeeds) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if plan.hasProRes { line(L("ProRes는 파일이 커서 디스크 공간도 꼭 확인하세요.")) }
            if run.olderSystem { line(L("macOS가 바뀌기 전에 잰 값입니다. 맥을 쓰지 않을 때 자동으로 한 번 다시 잽니다.")) }
            if s.battery || s.lowPower || s.hot { line(L("배터리나 저전력 모드로, 또는 맥이 뜨거울 때 잰 결과라 실제보다 적을 수 있습니다.")) }
            (Text(L("인코딩만 계산합니다.")).bold().foregroundColor(.primary) + Text(" ") + Text(L("디스크 공간과 업로드 속도는 시작 전 점검에서 확인하세요.")))
                .font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: buttons

    @ViewBuilder private var buttons: some View {
        HStack {
            if run.running {
                Spacer()
                Button(L("취소")) { run.cancel() }.keyboardShortcut(.cancelAction)
            } else if run.speeds != nil {
                Button(L("다시 테스트")) { run.start(engine) }
                Spacer()
                Button(L("완료"), action: close).keyboardShortcut(.defaultAction)
                    .background(Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true))     // Esc too
            } else {
                Spacer()
                Button(L("닫기"), action: close).keyboardShortcut(.cancelAction)
                Button(L("테스트 시작")) { run.start(engine) }.keyboardShortcut(.defaultAction)
            }
        }
    }
}
