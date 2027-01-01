import AppKit
import SwiftUI

/// Pictures and clips between the two Macs, for the Mac Link window. Sub Mac: which cameras it gets and how its Replay goes back.
/// Main Mac: what each sub Mac gets. Nothing at all without a link.
struct MacMediaSection: View {
    @ObservedObject private var link = MacLink.shared
    @ObservedObject private var host = MacMedia.shared.host
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if link.hasMain { MacMediaCameras(); MacMediaBack() }
            ForEach(host.clients, id: \.here.client) { MacMediaClient(client: $0) }
            if !host.clients.isEmpty || !host.shelf.items.isEmpty { MacMediaMainOptions() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func quality(_ q: MacMediaQuality) -> String { q == .high ? L("높은 화질") : (q == .normal ? L("보통 화질") : L("낮은 화질")) }
    static func way(_ v: MacVia, _ q: MacMediaQuality) -> String { v == .omt ? "OMT · " + quality(q) : "NDI" }
}

private struct MacMediaCard<C: View>: View {
    let title: String
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 9) { content }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        }
    }
}
private func small(_ t: String, _ c: Color = .secondary) -> some View { Text(t).font(.callout).foregroundColor(c).fixedSize(horizontal: false, vertical: true) }

// MARK: sub Mac

private struct MacMediaCameras: View {
    @ObservedObject private var media = MacMedia.shared
    @ObservedObject private var sub = MacMedia.shared.sub
    @ObservedObject private var link = MacLink.shared

    var body: some View {
        MacMediaCard(title: Lf("%@의 카메라 받기", link.mainName.isEmpty ? L("메인 맥") : link.mainName)) {
            if let m = sub.main {
                if sub.via == nil { small(noWay(media.prefs.via), .orange) }
                if m.cameras.isEmpty { small(L("메인 맥에 카메라 입력이 없습니다")) }
                ForEach(m.cameras) { row($0, m) }
                if !m.cameras.isEmpty {
                    Divider()
                    choices
                    total(m)
                    small(L("체크한 카메라만 옵니다. 이 맥의 입력에 자동으로 생기고, 체크를 끄면 보내기를 멈춥니다. 입력은 남습니다."))
                }
            } else { small(L("메인 맥에 연결되면 카메라 목록이 나옵니다")) }
        }
        .disabled(!sub.up).opacity(sub.up ? 1 : 0.55)
    }

    private func noWay(_ v: MacViaChoice) -> String {
        v == .auto ? L("보낼 방법이 없습니다. 두 맥에 OMT나 NDI를 설치하고 HongMix를 다시 여세요")
            : Lf("두 맥에 %@가 모두 있어야 합니다. 방법을 자동으로 바꾸거나 설치하세요", v == .omt ? "OMT" : "NDI")
    }

    private func row(_ c: MacCamera, _ m: MacMediaState) -> some View {
        let on = media.prefs.cameras.contains(c.id)
        let sent = m.sending.contains { $0.cameraID == c.id }
        let input = on && sent ? sub.input(for: c.id) : nil
        let live = input.map { media.engine?.goesOut($0.id) == true } ?? false
        return HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { on }, set: { v in
                if v { if !on, media.prefs.cameras.count < MacMediaHere.most { media.prefs.cameras.append(c.id) } } else { media.prefs.cameras.removeAll { $0 == c.id } }
            })) { Text("\(c.number). \(c.name)").lineLimit(1).truncationMode(.middle) }
                .toggleStyle(.checkbox).disabled(!on && sub.via(c.id) == nil || live)
                .help(live ? L("지금 방송에 나가는 카메라라서 끌 수 없습니다") : "")
            Spacer(minLength: 8)
            if !on { small(L("안 보냄")) }
            else if let why = m.failed[MacStream.camera(c.id)] { small(why, .orange).lineLimit(2) }
            else if let input, let e = media.engine { small(Lf("입력 %@", "\(e.number(of: input))") + (sub.via(c.id).map { " · " + MacMediaSection.way($0, media.prefs.quality) } ?? "")) }
            else if sent {
                if media.prefs.made.contains(MacStream.camera(c.id)) { Button(L("입력에 다시 추가")) { sub.addInput(for: c.id) }.controlSize(.small).fixedSize() }
                else { small(L("네트워크에서 찾는 중…")) }
            } else if sub.via(c.id) == nil { small(noWay(sub.choice(c.id)), .orange).lineLimit(2) }
            else { small(L("기다리는 중…")) }
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L("보내는 방법"), selection: media.careful(\.via)) {
                Text(L("자동 (OMT 먼저)")).tag(MacViaChoice.auto); Text("OMT").tag(MacViaChoice.omt); Text("NDI").tag(MacViaChoice.ndi)
            }.fixedSize()
            Picker(L("화질"), selection: media.careful(\.quality)) { ForEach(MacMediaQuality.allCases, id: \.self) { Text(MacMediaSection.quality($0)).tag($0) } }
                .fixedSize().disabled(sub.via == .ndi)
                .help(L("NDI는 화질이 하나입니다"))
        }
    }

    private func total(_ m: MacMediaState) -> some View {
        let rate = { (v: MacVia?) in media.prefs.quality.megabits(v ?? .omt, height: m.height, fps: m.fps) }
        let each = rate(sub.via), all = m.cameras.filter { media.prefs.cameras.contains($0.id) }.map { rate(sub.via($0.id)) }.reduce(0, +)
        let speed = media.linkMegabits
        let share = speed.map { Double(all) / max(1, $0) }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(L("네트워크")).foregroundColor(.secondary)
                Spacer(minLength: 8)
                Text(Lf("약 %@ Mbps", "\(all)")).bold().monospacedDigit()
                if let speed, let share { Text(Lf("연결 %@의 %@%%", Self.speed(speed), "\(Int((share * 100).rounded()))")).foregroundColor(share > 0.7 ? .orange : .secondary) }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            small(Lf("카메라 한 대에 약 %@ Mbps (%@)", "\(each)", "\(m.height)p\(Int(m.fps.rounded()))"))
            if let share, share > 0.7 { small(L("네트워크가 부족할 수 있습니다. 카메라를 줄이거나 화질을 낮추세요"), .orange) }
        }
    }
    private static func speed(_ m: Double) -> String { m >= 1000 ? String(format: m.truncatingRemainder(dividingBy: 1000) == 0 ? "%.0f Gbps" : "%.1f Gbps", m / 1000) : String(format: "%.0f Mbps", m) }
}

private struct MacMediaBack: View {
    @ObservedObject private var media = MacMedia.shared
    @ObservedObject private var sub = MacMedia.shared.sub

    @ObservedObject private var link = MacLink.shared
    private var back: ReplayMacSetup.Back { ReplayMacHooks.setup.back }
    private var title: String {
        switch back {
        case .live: return L("재생 영상을 바로")
        case .copy: return L("클립 파일을 복사")
        case .folder: return L("공유 폴더")
        }
    }

    var body: some View {
        MacMediaCard(title: L("이 맥의 리플레이를 메인 맥으로")) {
            Toggle(L("메인 맥으로 보내기"), isOn: media.careful(\.sendBack, pictures: false)).toggleStyle(.checkbox)
            if link.isRemote(.replay) { small(L("지금 리플레이 창은 메인 맥을 조작합니다. 이 맥의 리플레이로 바꾸면 보냅니다.")) }
            else if media.prefs.sendBack {
                small(Lf("보내는 방식: %@ (리플레이 설정에서 바꿉니다)", title))
                detail
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch back {
        case .live where media.prefs.sdi:
            wire
            small(L("외부 출력에 DeckLink 출력을 추가하고 소스로 Replay A나 Replay B를 고르세요. 메인 맥에는 캡처 카드로 들어갑니다."))
        case .live:
            wire
            if let e = sub.deckError { small(e, .orange) }
            else if sub.up, sub.main != nil, sub.via == nil { small(L("보낼 방법이 없습니다. 두 맥에 OMT나 NDI를 설치하고 HongMix를 다시 여세요"), .orange) }
            else if sub.deckStreams.isEmpty { small(L("메인 맥에 연결되면 보냅니다")) }
            else { small(L("덱 A와 B를 보내는 중입니다. 메인 맥에 Sub Replay A, Sub Replay B 입력이 생깁니다.")) }
        case .copy:
            small(L("새 클립마다 녹화한 화질 그대로 메인 맥에 복사합니다. 연결이 끊기면 다시 연결된 뒤 이어서 보냅니다."))
            clips
        case .folder:
            HStack(spacing: 8) {
                let f = ReplayMacHooks.setup.folder
                Text(f.isEmpty ? L("폴더를 고르지 않음") : (f as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Button(L("확인하기")) { sub.checkFolder() }.controlSize(.small).fixedSize().disabled(f.isEmpty || !sub.up || sub.folder == .checking)
            }
            switch sub.folder {
            case .unknown: small(L("두 맥이 같은 폴더를 보는지 확인한 뒤 보냅니다"))
            case .checking: small(L("메인 맥에서 폴더 확인 중…"))
            case .ok(let p): small(Lf("두 맥이 같은 폴더를 봅니다. 메인 맥: %@", p), .green)
            case .failed(let t): small(t, .orange)
            }
            clips
        }
    }

    private var wire: some View {
        Picker(L("연결"), selection: media.careful(\.sdi, pictures: false)) { Text("OMT · NDI").tag(false); Text("SDI").tag(true) }.fixedSize()
    }

    @ViewBuilder private var clips: some View {
        let waiting = sub.queue.clips.filter { $0.step != .done && $0.step != .failed }, bad = sub.queue.clips.filter { $0.step == .failed }
        let done = sub.queue.clips.filter { $0.step == .done }.count
        if !sub.queue.clips.isEmpty { small(Lf("보냄 %@개 · 남음 %@개", "\(done)", "\(waiting.count)")) }
        if let c = waiting.first(where: { $0.step == .sending }) {
            HStack(spacing: 8) { Text(MacClipText.title(c)).lineLimit(1); ProgressView(value: c.progress).frame(maxWidth: 160); Text("\(Int(c.progress * 100))%").monospacedDigit().fixedSize() }.font(.callout)
        }
        ForEach(bad.suffix(5)) { c in
            HStack(spacing: 8) {
                Text(MacClipText.title(c)).lineLimit(1).truncationMode(.tail)
                Text(MacClipText.why(c.why ?? .send, c.note)).foregroundColor(.orange).lineLimit(2)
                Spacer(minLength: 4)
                Button(L("다시")) { sub.again(c.id) }.controlSize(.small).fixedSize()
            }.font(.callout)
        }
        ForEach(sub.queue.clips.filter { sub.outdated.contains($0.id) }.suffix(5)) { c in
            HStack(spacing: 8) {
                Text(MacClipText.title(c)).lineLimit(1).truncationMode(.tail)
                Text(L("메인 맥의 클립은 고치기 전 IN·OUT·앵글입니다")).foregroundColor(.orange).lineLimit(2)
                Spacer(minLength: 4)
                Button(L("다시")) { sub.again(c.id) }.controlSize(.small).fixedSize()
            }.font(.callout)
        }
    }
}

// MARK: main Mac

private struct MacMediaClient: View {
    @ObservedObject private var host = MacMedia.shared.host
    let client: MacMediaBook.Client
    var body: some View {
        MacMediaCard(title: Lf("%@에 카메라 보내기", client.here.name)) {
            if host.state.cameras.isEmpty { small(L("이 맥에 카메라 입력이 없습니다")) }
            ForEach(host.state.cameras) { c in
                let on = client.asked[c.id] ?? client.here.cameras.contains(c.id)
                let s = host.state.sending.first { $0.cameraID == c.id }
                HStack(spacing: 8) {
                    Toggle(isOn: Binding(get: { on }, set: { host.set(camera: c.id, for: client.here.client, $0) })) { Text("\(c.number). \(c.name)").lineLimit(1).truncationMode(.middle) }.toggleStyle(.checkbox)
                        .disabled(on && client.here.airs?.contains(c.id) == true).help(on && client.here.airs?.contains(c.id) == true ? L("지금 방송에 나가는 카메라라서 끌 수 없습니다") : "")
                    Spacer(minLength: 8)
                    if on, let why = host.state.failed[MacStream.camera(c.id)] { small(why, .orange).lineLimit(2) }
                    else { small(!on ? L("안 보냄") : (s.map { MacMediaSection.way($0.via, $0.quality) } ?? L("기다리는 중…"))) }
                }
            }
            if client.here.picture {
                Divider()
                small(host.state.pictureProblem ? L("리플레이 화면을 만들 수 없습니다") : L("리플레이 화면을 한 장으로 보내는 중입니다"), host.state.pictureProblem ? .orange : .secondary)
            }
        }
    }
}

struct MacMediaMainOptions: View {
    @ObservedObject private var host = MacMedia.shared.host
    @ObservedObject private var media = MacMedia.shared
    static func choose() -> String? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        return p.runModal() == .OK ? p.url?.path : nil
    }
    var body: some View {
        MacMediaCard(title: L("서브 맥의 클립")) {
            ForEach(host.shelf.items.filter { if case .failed = $0.shown { return true } else { return false } }.suffix(5)) { i in
                HStack(spacing: 8) {
                    Text(MacClipText.title(i.clip)).lineLimit(1).truncationMode(.tail)
                    Text(MacClipText.why(i.clip.why ?? .send, i.clip.note)).foregroundColor(.orange).lineLimit(2)
                    Spacer(minLength: 4)
                    if i.clip.why != .gone { Button(L("다시")) { host.again(i.id) }.controlSize(.small).fixedSize().disabled(!i.here) }
                    Button(L("목록에서 빼기")) { host.hide(i.id) }.controlSize(.small).fixedSize()
                }.font(.callout)
            }
            Toggle(L("받은 클립을 Video Cue의 'Replays' 목록에 자동으로 추가"), isOn: $media.prefs.toCue).toggleStyle(.checkbox)
            HStack(spacing: 8) {
                small(Lf("저장 위치: %@", (MacMediaHost.clipFolder as NSString).abbreviatingWithTildeInPath))
                Spacer(minLength: 8)
                Button(L("Finder에서 보기")) {
                    DispatchQueue.global(qos: .userInitiated).async {
                        try? FileManager.default.createDirectory(atPath: MacMediaHost.clipFolder, withIntermediateDirectories: true)
                        DispatchQueue.main.async { NSWorkspace.shared.open(URL(fileURLWithPath: MacMediaHost.clipFolder)) }
                    }
                }.controlSize(.small).fixedSize()
            }
            HStack(spacing: 8) {
                small(media.prefs.mainFolder.isEmpty ? L("공유 폴더: 자동으로 찾기") : Lf("공유 폴더: %@", (media.prefs.mainFolder as NSString).abbreviatingWithTildeInPath))
                Spacer(minLength: 8)
                if !media.prefs.mainFolder.isEmpty { Button(L("자동으로 찾기")) { media.prefs.mainFolder = "" }.controlSize(.small).fixedSize() }
                Button(L("폴더 선택…")) { if let p = Self.choose() { media.prefs.mainFolder = p } }.controlSize(.small).fixedSize()
            }
        }
    }
}

private extension MacMedia {
    /// A choice that may interrupt a picture on air: asked first.
    func careful<T: Equatable>(_ k: WritableKeyPath<MacMediaPrefs, T>, pictures: Bool = true) -> Binding<T> {
        Binding(get: { self.prefs[keyPath: k] }, set: { v in
            guard v != self.prefs[keyPath: k] else { return }
            self.sub.careful(pictures: pictures, { self.prefs[keyPath: k] = v }, no: { self.objectWillChange.send() })
        })
    }
}
