import SwiftUI

extension MacTool {
    var title: String {
        switch self {
        case .replay: return "Replay"
        case .mixer: return "Audio Mixer"
        case .prompter: return "Teleprompter"
        case .talent: return "Talent Cue"
        case .videoCue: return "Video Cue"
        case .clips: return "Clip Studio"
        case .media: return "Media"
        }
    }
    var about: String {
        switch self {
        case .replay: return L("녹화, IN·OUT, 앵글, 속도, 클립")
        case .mixer: return L("채널, 버스, FX, Master까지 전부")
        case .prompter: return L("대본, 속도, 글자, 출력 프로필까지 전부")
        case .talent: return L("출연자 화면 메시지")
        case .videoCue: return L("영상 재생 목록")
        case .clips: return L("녹화 중인 파일 열기, 항목을 Video Cue로 보내기")
        case .media: return ""
        }
    }
}

/// Tools › Mac Link: joins two Macs with a PIN. The same window on both.
struct MacLinkWindow: View {
    /// What it shows; made up for pictures (UISnapshots).
    struct Face {
        var role = MacLink.Role.off
        var host = LinkHost.Snapshot()
        var client = LinkClient.Snapshot()
        var remote: Set<MacTool> = []
        var pin = ""
    }
    static let size = NSSize(width: 640, height: 700)
    var made: Face?
    @ObservedObject private var link = MacLink.shared
    @ViewState private var pin = ""
    @ViewState private var address = ""
    @ViewState private var chosen: String?             // found main Mac
    @ViewState private var chosenSub: String?
    @ViewState private var myAddress: String?
    @ViewState private var asked: Ask?
    @FocusState private var typing: Bool

    private struct Ask { var title: String, text: String, button: String, go: () -> Void }
    private static let green = Color(red: 0.13, green: 0.5, blue: 0.29), greenLight = Color(red: 0.29, green: 0.76, blue: 0.43)

    private var f: Face {
        made ?? Face(role: link.role, host: link.host, client: link.client, remote: Set(MacTool.windows.filter { link.isRemote($0) }), pin: pin)
    }

    var body: some View {
        let f = f
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 2) {
                    part(L("사용 안 함"), .off, f)
                    part(L("이 맥이 메인"), .main, f)
                    part(L("이 맥이 서브"), .sub, f)
                }
                .padding(3).background(RoundedRectangle(cornerRadius: 9).fill(Theme.button))
                switch f.role {
                case .off: off
                case .main: main(f)
                case .sub: if f.client.main != nil && !f.client.pairing { subLinked(f) } else { subPairing(f) }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 560, minHeight: 420)
        .background(Theme.window).foregroundColor(Theme.buttonText)
        .confirmationDialog(asked?.title ?? "", isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked) { a in
            Button(a.button, role: .destructive, action: a.go)
            Button(L("취소"), role: .cancel) {}
        } message: { Text($0.text) }
        .onAppear { myAddress = HTTPAPIServer.localIPAddress() }
        .onChange(of: link.host.port) { _, _ in myAddress = HTTPAPIServer.localIPAddress() }
        .onChange(of: link.client.refusal) { _, r in if r == .pin || r == .usedPin || r == .noPin { pin = ""; typing = true } }
        .onChange(of: link.connected) { _, up in if up { pin = ""; address = "" } }
    }

    // MARK: which Mac

    private func part(_ t: String, _ r: MacLink.Role, _ f: Face) -> some View {
        Button {
            guard r != link.role else { return }
            let go = { ShowLock.run(L("맥 연결 바꾸기")) { link.setRole(r) } }
            if link.role == .main, !link.host.online.isEmpty {
                asked = Ask(title: L("서브 맥이 연결되어 있습니다"), text: L("바꾸면 서브 맥이 이 맥을 조작할 수 없게 됩니다. 방송은 그대로 계속됩니다."), button: L("바꾸기"), go: go)
            } else if link.hasMain, link.connected || !MacMedia.shared.sub.deckStreams.isEmpty {
                asked = Ask(title: L("메인 맥에 연결되어 있습니다"), text: L("바꾸면 이 맥의 창은 모두 이 맥을 조작합니다."), button: L("바꾸기"), go: go)
            } else { go() }
        } label: {
            Text(t).font(.system(size: 13, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(RoundedRectangle(cornerRadius: 7).fill(f.role == r ? Color(white: 0.42) : .clear)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(f.role == r ? .isSelected : [])
    }

    private var off: some View {
        VStack(alignment: .leading, spacing: 10) {
            step("1", L("두 맥을 같은 공유기나 스위치에 유선으로 연결합니다."))
            step("2", L("방송하는 맥에서 \"이 맥이 메인\"을 고르면 핀 번호가 나옵니다."))
            step("3", L("도와줄 맥에서 \"이 맥이 서브\"를 고르고 핀 번호를 넣습니다."))
            step("4", L("서브 맥에서 기능마다 이 맥과 메인 맥 중 어느 쪽을 조작할지 고릅니다."))
        }
        .frame(maxWidth: .infinity, alignment: .leading).card()
    }
    private func step(_ n: String, _ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(n).font(.system(size: 13, weight: .bold)).frame(width: 16)
            Text(t).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: main Mac

    @ViewBuilder private func main(_ f: Face) -> some View {
        let h = f.host, full = h.subs.count >= MacLinkProto.maxSubs
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("핀 번호")).font(.system(size: 14, weight: .bold))
                if h.pin.pin != nil {
                    small(L("서브 맥의 같은 창에 넣으세요. 10분 동안 한 번만."))
                    if h.pin.failures > 0 { small(L("방금 틀린 번호가 들어와서 새 번호로 바꿨습니다."), .orange) }
                } else if h.pin.failures > 0 { small(L("틀린 번호가 다섯 번 들어와서 닫았습니다."), .orange) }
                else if full { small(Lf("서브 맥은 %@대까지입니다.", "\(MacLinkProto.maxSubs)")) }
                else { small(L("서브 맥을 더 연결할 때 만드세요.")) }
            }
            Spacer(minLength: 8)
            if let p = h.pin.pin { boxes(p, active: false) }
            else { Button(L("핀 번호 만들기")) { ShowLock.run(L("맥 연결 바꾸기")) { link.newPin() } }.buttonStyle(IntercomKey()).disabled(full) }
        }
        .card()
        if h.failed { small(L("네트워크 포트를 열 수 없습니다. 자동으로 다시 시도합니다."), .orange) }
        else if let p = h.port, let a = SnapshotPrivacy.ip(made == nil ? myAddress : "10.0.0.1") {
            small(Lf("서브 맥에서 안 보이면 이 주소를 넣으세요: %@", LinkAddress.text(a, p))).textSelection(.enabled)
        }
        if let o = h.otherVersion { small(Lf("버전이 달라 연결하지 못한 맥이 있습니다: %@. 두 맥에 같은 버전을 설치하세요.", o), .orange) }
        ForEach(h.subs) { s in sub(s, h) }
        if let s = h.subs.first(where: { $0.id == chosenSub }) ?? h.subs.first {
            head(h.subs.count > 1 ? Lf("%@에 허용할 창", s.name) : L("이 서브 맥에 허용할 창"))
            VStack(spacing: 0) {
                ForEach(MacTool.windows) { t in
                    if t != MacTool.windows.first { Divider() }
                    Toggle(isOn: Binding(get: { s.may(t.rawValue) }, set: { link.allow(s.id, t, $0) })) {
                        label(t).padding(.leading, 6)
                    }
                    .toggleStyle(.checkbox).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                }
            }
            .card(vertical: 4)
        }
        MacMediaSection()

        small(L("스위처의 컷, 송출, 녹화는 각 맥에서 따로 합니다. 메인 맥으로 고른 창에서 누른 재생은 메인 맥의 방송에 나갈 수 있습니다."))
    }

    private func sub(_ s: LinkSub, _ h: LinkHost.Snapshot) -> some View {
        let on = h.online[s.id], many = h.subs.count > 1
        let now = MacTool.windows.filter { on?.tools.contains($0.rawValue) == true }.map(\.title).joined(separator: ", ")
        return HStack(spacing: 10) {
            Circle().fill(on != nil ? Self.greenLight : Color(white: 0.4)).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 3) {
                Text(s.name).font(.system(size: 14, weight: .bold)).lineLimit(1).truncationMode(.middle)
                small(on.map { $0.wired ? L("연결됨 · 유선") : L("연결됨") } ?? L("연결 안 됨"))
                if !now.isEmpty { small(Lf("조작하는 창: %@", now), Self.greenLight) }
            }
            Spacer(minLength: 8)
            Button(L("연결 끊기")) {
                asked = Ask(title: Lf("%@을(를) 끊을까요?", s.name), text: L("다시 연결하려면 새 핀 번호가 필요합니다."), button: L("연결 끊기")) { ShowLock.run(L("맥 연결 바꾸기")) { link.remove(s.id) } }
            }
            .buttonStyle(IntercomKey(height: 30))
        }
        .card(line: many && s.id == (chosenSub ?? h.subs.first?.id) ? Color(white: 0.55) : nil)
        .contentShape(Rectangle()).onTapGesture { chosenSub = s.id }
    }

    // MARK: sub Mac

    @ViewBuilder private func subPairing(_ f: Face) -> some View {
        let c = f.client, usable = c.found.filter(\.usable)
        let pick = c.found.first { $0.id == chosen } ?? (usable.count == 1 ? usable[0] : nil)
        head(L("찾은 메인 맥"))
        if c.found.isEmpty {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                small(L("같은 네트워크에서 찾는 중… 메인 맥에서 \"이 맥이 메인\"을 고르세요."))
            }
            .frame(maxWidth: .infinity, alignment: .leading).card()
        }
        ForEach(c.found) { m in
            Button { chosen = m.id; address = ""; typing = true } label: {
                HStack(spacing: 10) {
                    Circle().fill(m.usable ? Self.greenLight : .orange).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(m.name).font(.system(size: 14, weight: .bold)).lineLimit(1).truncationMode(.middle)
                        small(m.usable ? "HongMix \(m.app)" : Lf("HongMix %@: 두 맥에 같은 버전을 설치하세요.", m.app), m.usable ? nil : .orange)
                    }
                    Spacer(minLength: 8)
                    if address.isEmpty, pick?.id == m.id { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)) }
                }
                .card(line: address.isEmpty && pick?.id == m.id ? Self.greenLight : nil).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(!m.usable)
        }
        HStack(spacing: 12) {
            Text(L("주소로 연결")).font(.system(size: 13, weight: .bold)).fixedSize()
            TextField(L("안 보일 때만: 메인 맥 창에 나온 주소"), text: $address)
                .textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.45)))
        }
        .card()
        let target: LinkClient.Target? = !address.trimmingCharacters(in: .whitespaces).isEmpty ? .typed(address) : pick.map { .found($0.endpoint) }
        let ready = target != nil && f.pin.count == 6 && !c.pairing
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("핀 번호")).font(.system(size: 14, weight: .bold))
                small(L("메인 맥의 같은 창에 나온 여섯 자리."))
            }
            Spacer(minLength: 8)
            ZStack {
                boxes(f.pin, active: typing || made != nil)
                // the real field lies over the boxes, unseen: paste, delete and VoiceOver work as usual
                TextField("", text: Binding(get: { pin }, set: { pin = String($0.filter { $0.isASCII && $0.isNumber }.prefix(6)) }))
                    .textFieldStyle(.plain).focused($typing).opacity(0.011)
                    .onSubmit { if ready, let target { link.pair(target, pin: pin) } }
                    .accessibilityLabel(L("핀 번호"))
            }
            .frame(width: 6 * 42 + 5 * 7).contentShape(Rectangle()).onTapGesture { typing = true }
        }
        .card()
        if let r = c.refusal { small(MacLink.text(r, app: c.otherApp), .orange) }
        HStack {
            if c.pairing { ProgressView().controlSize(.small); small(L("연결 중…")) }
            Spacer()
            if c.pairing { Button(L("취소")) { link.cancelPairing() }.buttonStyle(IntercomKey()) }
            else {
                Button(L("연결하기")) { if let target { link.pair(target, pin: pin) } }
                    .buttonStyle(IntercomKey(fill: Color(red: 0.17, green: 0.42, blue: 0.9), text: .white)).disabled(!ready)
            }
        }
    }

    @ViewBuilder private func subLinked(_ f: Face) -> some View {
        let c = f.client, name = c.main?.name ?? ""
        HStack(spacing: 10) {
            Circle().fill(c.up ? Self.greenLight : .orange).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 3) {
                Text(c.up ? Lf("%@에 연결됨", name) : Lf("%@: 연결 끊김", name)).font(.system(size: 14, weight: .bold)).lineLimit(2)
                if c.up { small(c.wired ? L("핀 번호로 연결 · 유선") : L("핀 번호로 연결")) }
                else {
                    if let r = c.refusal { small(MacLink.text(r, app: c.otherApp), .orange) }
                    if c.refusal != .removed, c.refusal != .replaced { small(L("자동으로 다시 연결합니다. 메인 맥의 방송은 계속됩니다.")) }
                }
            }
            Spacer(minLength: 8)
            Button(L("연결 끊기")) {
                asked = Ask(title: Lf("%@을(를) 끊을까요?", name), text: L("이 맥의 창은 모두 이 맥을 조작합니다. 다시 연결하려면 새 핀 번호가 필요합니다."), button: L("연결 끊기")) {
                    ShowLock.run(L("맥 연결 바꾸기")) { link.unpair() }
                }
            }
            .buttonStyle(IntercomKey(height: 30))
        }
        .card(line: c.up ? Self.greenLight : .orange)
        HStack { head(L("기능")); Spacer(); head(L("조작할 맥")) }
        VStack(spacing: 0) {
            ForEach(MacTool.windows) { t in
                if t != MacTool.windows.first { Divider() }
                let far = f.remote.contains(t), may = !c.denied.contains(t.rawValue)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        label(t)
                        if !may { small(L("메인 맥에서 허용하지 않았습니다."), .orange) }
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 2) {
                        side(L("이 맥"), !far, Color(white: 0.42)) { MacMedia.shared.sub.choose(t, false) }
                        side(name.isEmpty ? L("메인 맥") : name, far, Self.green) { MacMedia.shared.sub.choose(t, true) }
                            .disabled(!may && !far)
                    }
                    .padding(2).background(RoundedRectangle(cornerRadius: 8).fill(Theme.button))
                }
                .padding(.vertical, 5).frame(minHeight: 52)
            }
        }
        .card(vertical: 4)

        MacMediaSection()

        small(L("컷, 송출, 녹화는 각 맥에서 따로 합니다."))
    }

    private func side(_ t: String, _ on: Bool, _ c: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Text(t).font(.system(size: 12, weight: .bold)).lineLimit(1).truncationMode(.middle).padding(.horizontal, 6)
                .frame(minWidth: 112, maxWidth: 170, minHeight: 28, maxHeight: 28).fixedSize()
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? c : .clear)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(t).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: pieces

    private func label(_ t: MacTool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t.title).font(.system(size: 13, weight: .bold))
            small(t.about)
        }
    }
    private func head(_ t: String) -> some View { Text(t).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary).padding(.horizontal, 4) }
    private func small(_ t: String, _ c: Color? = nil) -> some View {
        Text(t).font(.system(size: 12)).foregroundColor(c ?? .secondary).fixedSize(horizontal: false, vertical: true)
    }
    private func boxes(_ p: String, active: Bool) -> some View {
        let d = Array(p)
        return HStack(spacing: 7) {
            ForEach(0..<6, id: \.self) { i in
                Text(i < d.count ? String(d[i]) : " ").font(.system(size: 26, weight: .bold, design: .monospaced)).foregroundColor(.white)
                    .frame(width: 42, height: 50)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.7)))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(active && i == min(d.count, 5) ? Color(red: 0.25, green: 0.53, blue: 1) : Color(white: 0.3), lineWidth: 1))
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(d.map(String.init).joined(separator: " "))
    }

    /// Made-up states for pictures: "off", "main", "main-pin", "main-closed", "sub", "sub-pin", "sub-wrong", "sub-on", "sub-lost", "sub-removed".
    static func face(_ name: String) -> Face? {
        let key = Data(count: 32)
        var a = LinkSub(id: "a", name: L("리플레이 맥"), key: key), f = Face()
        let main = LinkMain(id: "m", name: L("체육관 맥"), key: key)
        func found(_ id: String, _ n: String, _ v: String, _ ok: Bool) -> LinkClient.Found { .init(id: id, name: n, app: v, usable: ok, endpoint: .hostPort(host: "127.0.0.1", port: 8097)) }
        f.host.port = MacLinkProto.port
        switch name {
        case "off": break
        case "main-pin":
            f.role = .main; f.host.pin.show(now: MacLinkProto.now, pin: "482913")
        case "main":
            f.role = .main; f.host.pin.show(now: MacLinkProto.now, pin: "482913")
            f.host.subs = [a]; f.host.online = ["a": .init(wired: true, tools: ["replay", "mixer"], app: "3.0.8")]
        case "main-closed":
            f.role = .main; a.denied = ["mixer"]
            f.host.subs = [a, LinkSub(id: "b", name: "MacBook Pro", key: key)]; f.host.online = ["a": .init(wired: false, tools: [], app: "3.0.8")]
            for _ in 0..<LinkPin.maxFailures { if f.host.pin.pin == nil { f.host.pin.show(now: 0) }; _ = f.host.pin.begin(now: 0); f.host.pin.finish(ok: false, now: 0) }
            f.host.otherVersion = "MacBook Air · HongMix 3.0.9"
        case "sub": f.role = .sub
        case "sub-pin", "sub-wrong":
            f.role = .sub; f.client.found = [found("m", main.name, "3.0.8", true)]
            f.pin = name == "sub-pin" ? "48291" : ""
            if name == "sub-wrong" { f.client.refusal = .pin; f.client.found.append(found("n", "Mac Studio", "3.0.9", false)) }
        case "sub-on": f.role = .sub; f.client.main = main; f.client.up = true; f.client.wired = true; f.remote = [.replay, .mixer]; f.client.denied = ["videoCue"]
        case "sub-lost": f.role = .sub; f.client.main = main; f.remote = [.replay, .mixer]
        case "sub-removed": f.role = .sub; f.client.main = main; f.client.refusal = .removed; f.remote = [.replay]
        default: return nil
        }
        return f
    }
}

private extension View {
    func card(vertical: CGFloat = 13, line: Color? = nil) -> some View {
        padding(.horizontal, 14).padding(.vertical, vertical).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 9).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(line ?? Color(white: 0.24), lineWidth: 1))
    }
}
