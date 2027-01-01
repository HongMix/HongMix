import SwiftUI

/// 3.0.2: the space Replay leaves free on the disk, and what it means in time (Replay settings › Storage).
struct ReplayKeepRows: View {
    @ReplayDesk var replay
    var inline = false          // QC picture of the menu's items

    static func title(_ gb: Int) -> String { gb == 30 ? "30 GB (" + L("권장") + ")" : "\(gb) GB" }

    /// Replay's folder, also from the warning about a disk that is too full.
    static func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        if p.runModal() == .OK, let u = p.url { ReplayEngine.shared.settings.folder = u.path }
    }

    var body: some View {
        if inline {
            choice.pickerStyle(.inline)
        } else {
            choice.pickerStyle(.menu)
            TimelineView(.periodic(from: .now, by: 1)) { _ in detail(replay.storagePlan()) }
        }
    }

    private var choice: some View {
        Picker(L("디스크에 남겨 둘 공간"), selection: $replay.settings.keepGB) {
            ForEach(ReplaySettings.keepChoices, id: \.self) { Text(Self.title($0)).tag($0) }
        }
    }

    @ViewBuilder private func detail(_ plan: ReplayEngine.StoragePlan?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let p = plan {
                if p.short {
                    line(Self.mixed(L("남은 공간 %@"), gb(p.total)))
                    warn(L("이번에는 5 GB만 남깁니다"), Lf("남은 공간이 %@뿐입니다.", gb(p.total)), replay.remote ? nil : L("다른 폴더 선택…"), Self.chooseFolder)
                } else if replay.settings.keepGB < 30 {
                    line(times(p, full: false))
                    warn(L("긴 방송에는 부족할 수 있습니다"), L("30 GB 이상을 권장합니다."), L("30 GB로 바꾸기")) { replay.settings.keepGB = 30 }
                } else {
                    bar(p)
                    line(times(p, full: true))
                    if p.rewind < 600 {
                        warn(L("되돌려 볼 수 있는 시간이 짧습니다"), L("공간을 비우거나 다른 폴더를 고르세요."), replay.remote ? nil : L("다른 폴더 선택…"), Self.chooseFolder)
                    }
                }
            } else {
                line(Text(L("남은 공간 확인 중…")))
            }
            if !replay.settings.autoDelete && replay.settings.maxGB <= 0 {
                line(Text(L("자동 지우기가 꺼져 있어, 이만큼만 남으면 리플레이 녹화를 멈춥니다 (딜레이를 쓰는 동안은 계속 녹화).")))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ t: Text) -> some View {
        t.font(.callout).foregroundColor(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
    }

    /// What happens first, the reason under it, and the button that puts it right beside it.
    private func warn(_ title: String, _ why: String, _ button: String?, _ act: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.title3).foregroundColor(.orange).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.semibold)).foregroundColor(.orange)
                Text(why).font(.callout).foregroundColor(.primary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let button { Button(button, action: act).fixedSize() }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.13)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.5)))
    }

    /// The sentence with its figures set in the main text colour.
    private static func mixed(_ format: String, _ value: String) -> Text {
        let parts = format.components(separatedBy: "%@")
        guard parts.count == 2 else { return Text(format) }
        return Text(parts[0]) + Text(value).bold().foregroundColor(.primary) + Text(parts[1])
    }

    private func times(_ p: ReplayEngine.StoragePlan, full: Bool) -> Text {
        var t = Self.mixed(L("되돌려 보기 %@"), Self.about(p.rewind)) + Text(" · ")
        if let rec = p.record {
            t = t + Self.mixed(full ? L("리플레이가 다 차도 방송 녹화 %@ 더 가능") : L("방송 녹화 %@ 더 가능"), Self.about(rec))
        } else {
            t = t + Text(L("방송 녹화는 이 디스크에 저장하지 않습니다"))
        }
        return replay.sizeIsGuess ? t + Text(" · " + L("화면에 따라 다름")) : t
    }

    static func about(_ s: Double) -> String { s < 60 ? L("1분 미만") : Lf("약 %@", RecordDisk.durationText(s)) }

    private func bar(_ p: ReplayEngine.StoragePlan) -> some View {
        GeometryReader { g in
            let w = g.size.width, all = Double(max(1, p.total))
            HStack(spacing: 0) {
                part(Lf("리플레이 %@", gb(p.replay)), gb(p.replay), w * Double(p.replay) / all) { Color(red: 0.18, green: 0.43, blue: 0.88) }
                part(Lf("비어 있음 %@", gb(p.other)), gb(p.other), w * Double(p.other) / all) { Color(white: 0.22) }
                part(Lf("남겨 둠 %@", gb(p.keep)), gb(p.keep), w * Double(p.keep) / all) { Hatch() }
            }
        }
        .frame(height: 22)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Lf("리플레이 %@", gb(p.replay)) + ", " + Lf("남겨 둠 %@", gb(p.keep)))
    }

    private func gb(_ b: Int64) -> String { "\(Int((Double(b) / 1e9).rounded())) GB" }

    private func part<C: View>(_ long: String, _ short: String, _ w: Double, @ViewBuilder _ back: () -> C) -> some View {
        ZStack {
            back()
            ViewThatFits(in: .horizontal) {
                Text(long).fixedSize()
                Text(short).fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            .font(.system(size: 11, weight: .semibold)).foregroundColor(.white)
            .frame(width: max(0, w - 8))
        }
        .frame(width: max(0, w))
        .clipped()
    }

    /// Grey stripes: space nobody writes to. (Green means Preview in HongMix.)
    private struct Hatch: View {
        var body: some View {
            Canvas { c, size in
                c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.29)))
                var p = Path()
                var x = -size.height
                while x < size.width {
                    p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += 12
                }
                c.stroke(p, with: .color(Color(white: 0.35)), lineWidth: 4.5)
            }
        }
    }
}

/// A folder of the main Mac: typed, because this Mac's folder window shows only its own.
struct ReplayMainFolder: View {
    let path: String
    let set: (String) -> Void
    @ViewState private var text = ""
    var body: some View {
        HStack {
            TextField("", text: $text, prompt: Text("~/Movies/HongMix/Replay")).textFieldStyle(.roundedBorder).labelsHidden().onSubmit(apply)
                .help(L("메인 맥의 폴더 경로"))
            Button(L("적용"), action: apply).disabled(text == path || !(text.isEmpty || ReplayCmd.isFolder(text)))
        }
        .onAppear { text = path }
        .onChange(of: path) { _, v in text = v }
    }
    private func apply() { if text != path, text.isEmpty || ReplayCmd.isFolder(text) { set(text) } }
}
