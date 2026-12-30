import AppKit
import SwiftUI

/// Colors and words of the intercom, the same on the phone page. A color never stands alone: there is always a word.
enum IntercomLook {
    static let onAir = rgb(0xE5383B), next = rgb(0x1FA35B), idle = rgb(0x262C36), lost = rgb(0xE08A2E)
    static let talk = rgb(0x2B86FF), say = rgb(0x5CC8FF), call = rgb(0xFFC53D), callInk = rgb(0x201600), warn = rgb(0xFFB25C)
    static let window = rgb(0x0D1015), row = rgb(0x151A21), key = rgb(0x242B35), field = rgb(0x0A0D11), line = rgb(0x323A46)
    static let light = rgb(0xE9EDF2), ink = rgb(0x10141A), dim = rgb(0x94A0AE), text = rgb(0xEEF1F5)
    static let hear = rgb(0x173A2B), hearInk = rgb(0x74DCA3), go = rgb(0x1D6E50), okText = rgb(0x74DCA3)

    private static func rgb(_ v: Int) -> Color {
        Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
    static func color(_ t: IntercomTally) -> Color {
        switch t {
        case .program: return onAir
        case .preview: return next
        case .idle, .unknown: return idle
        }
    }
    static func word(_ t: IntercomTally) -> String {
        switch t {
        case .program: return L("방송 중")
        case .preview: return L("다음")
        case .idle: return L("대기")
        case .unknown: return L("탈리 모름")
        }
    }
    /// How long ago the last TSL packet came. In steps, so it does not flicker beside the tallies.
    static func lastSignal(_ s: Double) -> String {
        s < 10 ? L("마지막 신호 방금") : s < 60 ? Lf("마지막 신호 %@초 전", "\(Int(s) / 10 * 10)")
            : s < 3600 ? Lf("마지막 신호 %@분 전", "\(Int(s) / 60)") : Lf("마지막 신호 %@시간 전", "\(Int(s) / 3600)")
    }
    /// The app's own icon, never a redrawing.
    @MainActor static var logo: Image { Image(nsImage: NSApp.applicationIconImage) }
}

/// A flat key in the intercom's colors.
struct IntercomKey: ButtonStyle {
    var fill = IntercomLook.key, text = IntercomLook.text
    var height: CGFloat = 34
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .frame(minHeight: height)
            .background(RoundedRectangle(cornerRadius: 9).fill(fill))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
    }
}

/// The number in the color of its tally.
struct IntercomBadge: View {
    let text: String
    var fill = IntercomLook.idle
    var size: CGFloat = 44
    /// "감독" and the like do not fit: headphones.
    var body: some View {
        Group {
            if text.isEmpty { Image(systemName: "headphones").font(.system(size: size * 0.42, weight: .semibold)) }
            else { Text(text).font(.system(size: size * 0.5, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 3) }
        }
        .foregroundColor(.white).frame(width: size, height: size)
        .background(RoundedRectangle(cornerRadius: 10).fill(fill))
    }
}

/// Tools › Intercom: who is there, their tally, listen, talk, call. Two sizes. Closing it keeps the phones connected.
struct IntercomWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var com = IntercomEngine.shared
    @AppStorage("intercomSmall") private var smallSaved = false
    @AppStorage("intercomOnTop") private var onTop = false
    @AppStorage("intercomBigWidth") private var bigWidth = 800.0
    @AppStorage("intercomBigHeight") private var bigHeight = 680.0
    @AppStorage(IntercomEngine.pictureOffKey) private var pictureOff = false
    @ViewState private var window: NSWindow?
    @ViewState private var setup: IntercomSetup.Page?
    @ViewState private var askEnd = false
    /// Snapshots show one size without touching the setting.
    var forceSmall: Bool?

    private var small: Bool { forceSmall ?? smallSaved }
    private var on: Bool { com.running || com.demo }

    var body: some View {
        VStack(spacing: 0) {
            if !on { closed } else if small { tiles } else { GeometryReader { g in list(wide: g.size.width >= 620) } }
        }
        .frame(minWidth: small ? 330 : 420, maxWidth: .infinity, minHeight: small ? 70 : 440, maxHeight: .infinity, alignment: .top)
        .background(IntercomLook.window)
        .foregroundColor(.white)
        .background(WindowGrabber { w in
            window = w
            w.level = onTop ? .floating : .normal
        })
        .onChange(of: onTop) { _, v in window?.level = v ? .floating : .normal }
        .sheet(item: $setup) { p in IntercomSetup(page: p).environment(engine) }
        .onAppear { if forceSmall == nil { com.makeAddress() } }
        .onDisappear { if forceSmall == nil { com.windowClosed() } }
        .confirmationDialog(L("인터컴을 끝낼까요?"), isPresented: $askEnd) {
            Button(L("인터컴 끝내기"), role: .destructive) { com.stop() }
            Button(L("취소"), role: .cancel) {}
        } message: { Text(L("들어와 있는 폰이 모두 끊어집니다. 방송과 녹화에는 영향이 없습니다.")) }
    }

    // MARK: Top keys

    @ViewBuilder private func bar(_ wide: Bool) -> some View {
        HStack(spacing: 8) {
            tool("mic", "mic.slash.fill", L("내 마이크 끄기"), pressed: com.room.mac.micOff, wide) { com.setMicOff(!com.room.mac.micOff) }
            tool("speaker.wave.2", "speaker.slash.fill", L("소리 모두 끄기"), pressed: com.room.mac.soundOff, wide) { com.setSoundOff(!com.room.mac.soundOff) }
            Spacer(minLength: 0)
            Button { onTop.toggle() } label: { if wide { Text(L("항상 위")) } else { Image(systemName: onTop ? "pin.fill" : "pin").frame(width: 18) } }.buttonStyle(IntercomKey(fill: onTop ? IntercomLook.light : IntercomLook.key, text: onTop ? IntercomLook.ink : IntercomLook.text))
                .help(L("항상 위에 두기")).accessibilityLabel(L("항상 위에 두기")).accessibilityAddTraits(onTop ? .isSelected : [])
            Button(L("작게")) { resize() }.buttonStyle(IntercomKey())
            if !com.demo { Button(L("설정하기")) { setup = .numbers }.buttonStyle(IntercomKey()).help(L("번호, 탈리, 소리, 초대")) }
            if !com.demo { Button(L("끝내기")) { if com.room.connected.isEmpty { com.stop() } else { askEnd = true } }.buttonStyle(IntercomKey()) }
        }
        .lineLimit(1).fixedSize(horizontal: false, vertical: true)
        if let n = note { Text(n).font(.system(size: 12)).foregroundColor(IntercomLook.warn).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
        if com.tsl.running, com.tsl.problem == nil {
            TimelineView(.periodic(from: .now, by: 5)) { _ in
                if let s = com.tsl.quiet { Text(verbatim: "TSL · " + IntercomLook.lastSignal(s)).font(.system(size: 11)).foregroundColor(IntercomLook.dim).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
    }

    /// Off = amber: something is switched off that the show may need.
    private func tool(_ s: String, _ off: String, _ name: String, pressed: Bool, _ wide: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 7) { Image(systemName: pressed ? off : s).frame(width: 18); if wide { Text(name) } }
        }
        .buttonStyle(IntercomKey(fill: pressed ? IntercomLook.lost : IntercomLook.key, text: pressed ? .black : IntercomLook.text))
        .help(name).accessibilityLabel(name).accessibilityAddTraits(pressed ? .isSelected : [])
    }

    /// What keeps the intercom from working fully, worst first.
    private var note: String? {
        guard com.running else { return nil }
        switch com.hub {
        case .starting: return L("켜는 중")
        case .connecting: return L("연결 서버에 연결 중")
        case .offline: return L("인터넷 연결을 확인하세요. 자동으로 다시 연결합니다")
        case .error: return L("연결 프로그램을 받지 못했습니다. 자동으로 다시 합니다")
        case .ready: break
        }
        if let p = com.audio.micProblem ?? com.audio.outProblem { return p }
        if com.relayOnly { return L("테스트: 중계 연결만 사용") }
        if com.room.connected.count > IntercomRoom.crowded { return L("10명이 넘으면 소리가 끊길 수 있습니다") }
        return nil
    }

    /// The top left corner stays where it is; the large size comes back as it was.
    private func resize() {
        guard let w = window else { smallSaved.toggle(); return }
        let f = w.frame
        if !small { bigWidth = f.width; bigHeight = f.height }
        smallSaved.toggle()
        let n = com.room.doc.seats.count, across = min(max(n, 2), 6), rows = CGFloat(max(1, (n + across - 1) / across))
        let s = small ? NSSize(width: CGFloat(across) * 122 + 176, height: 44 + rows * 58) : NSSize(width: max(420, bigWidth), height: max(440, bigHeight))
        DispatchQueue.main.async { w.setFrame(NSRect(x: f.minX, y: f.maxY - s.height, width: s.width, height: s.height), display: true, animate: false) }
    }

    // MARK: Not started

    private var closed: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 8)
            IntercomLook.logo.resizable().frame(width: 110, height: 110).accessibilityHidden(true)
            Text(L("폰으로 쓰는 인터컴")).font(.system(size: 20, weight: .semibold))
            Text(L("카메라맨은 폰으로 말하고 듣고, 자기 번호의 탈리를 크게 봅니다. 앱 설치 없이 링크나 QR로 들어옵니다."))
                .foregroundColor(IntercomLook.dim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button { com.start() } label: { Text(L("인터컴 시작")).font(.system(size: 16, weight: .semibold)).frame(maxWidth: 280) }
                .buttonStyle(IntercomKey(fill: IntercomLook.go, text: .white, height: 48))
            Button { setup = .numbers } label: { Text(L("번호, 탈리, 오디오 설정")).frame(maxWidth: 280) }.buttonStyle(IntercomKey(height: 40))
            Text(L("이 맥에는 이어폰이나 헤드셋을 쓰세요. 스피커로 들으면 소리가 울립니다."))
                .font(.system(size: 12)).foregroundColor(IntercomLook.warn).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Large

    private func list(wide: Bool) -> some View {
        VStack(spacing: 10) {
            bar(wide)
            ScrollView {
                VStack(spacing: 8) {
                    asks
                    ForEach(com.room.doc.seats) { IntercomRow(com: com, seat: $0, wide: wide) }
                    IntercomRow(com: com, seat: nil, wide: wide)
                    if com.room.doc.seats.allSatisfy(\.director) && !com.demo {
                        Text(L("카메라 번호를 추가하고 초대 링크를 보내세요")).foregroundColor(IntercomLook.dim)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                        Button(L("번호와 역할")) { setup = .numbers }.buttonStyle(IntercomKey(fill: IntercomLook.go, text: .white))
                    }
                }
            }
            if !com.message.isEmpty { Text(com.message).font(.system(size: 13)).foregroundColor(IntercomLook.dim).lineLimit(2).frame(maxWidth: .infinity) }
            reply
            HStack(spacing: 8) {
                IntercomTalkKey(com: com, key: "all", name: L("모두"), title: L("모두에게 말하기"), height: 46)
                Button(L("모두 호출")) { com.call("all") }.buttonStyle(IntercomKey(height: 46))
                if IntercomEngine.pictureFeature, !com.demo {
                    Button(pictureOff ? L("폰 화면 보내기 켜기") : L("폰 화면 보내기 끄기")) { com.setPicture(pictureOff) }
                        .buttonStyle(IntercomKey(fill: pictureOff ? IntercomLook.lost : IntercomLook.key, text: pictureOff ? .black : IntercomLook.text, height: 46))
                        .help(L("폰에 보내는 방송 화면만 끕니다. 말하기와 탈리는 계속됩니다"))
                }
            }
        }
        .padding(14)
    }

    /// Yellow, and only while someone calls.
    @ViewBuilder private var reply: some View {
        if let w = com.waiting {
            HStack(spacing: 10) {
                Image(systemName: "bell").font(.system(size: 15, weight: .semibold))
                Text(w.number.map { Lf("%@번 %@ 호출", "\($0)", w.name) } ?? Lf("%@ · 호출 중", w.name)).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                Spacer(minLength: 4)
                Button(L("응답")) { com.reply() }.buttonStyle(IntercomKey(fill: IntercomLook.callInk, text: IntercomLook.call, height: 30))
            }
            .foregroundColor(IntercomLook.callInk)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12).fill(IntercomLook.call))
        }
    }

    /// Someone wants another number while the old one is on air.
    @ViewBuilder private var asks: some View {
        ForEach(com.room.asks) { a in
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Lf("%@: %@(으)로 바꾸려 합니다", a.name, a.to)).font(.system(size: 14, weight: .semibold))
                    Text(Lf("지금 %@ 방송 중입니다", a.from)).foregroundColor(IntercomLook.warn)
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button(L("그대로 두기")) { com.decide(a.id, false) }.buttonStyle(IntercomKey())
                    Button(L("바꾸기 허용")) { com.decide(a.id, true) }.buttonStyle(IntercomKey(fill: IntercomLook.go, text: .white))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(IntercomLook.row))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(IntercomLook.lost))
        }
    }

    // MARK: Small

    /// Beside the show: every number with its tally and its talk key. Someone who calls: the key is yellow and answers.
    private var tiles: some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                ScrollView {
                    VStack(spacing: 6) {
                        asks
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 6)], spacing: 6) {
                            ForEach(com.room.doc.seats) { IntercomTile(com: com, seat: $0) }
                        }
                    }
                    .frame(maxWidth: .infinity).padding(1)
                }
                .frame(maxWidth: .infinity)
                IntercomTalkKey(com: com, key: "all", name: L("모두"), title: L("모두"), width: 78, height: 50)
                Button(L("크게")) { resize() }.buttonStyle(IntercomKey(height: 50))
            }
            if com.room.mac.micOff || com.room.mac.soundOff || note != nil {
                HStack(spacing: 6) {
                    if com.room.mac.micOff { off(L("내 마이크 꺼짐")) { com.setMicOff(false) } }
                    if com.room.mac.soundOff { off(L("소리 꺼짐")) { com.setSoundOff(false) } }
                    if let n = note { Text(n).font(.system(size: 11)).foregroundColor(IntercomLook.warn).lineLimit(2) }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(8)
    }
    private func off(_ t: String, _ go: @escaping () -> Void) -> some View {
        Button(t, action: go).buttonStyle(IntercomKey(fill: IntercomLook.lost, text: .black, height: 24)).help(L("눌러서 다시 켜기"))
    }
}

/// What a row or tile says about one seat (nil = what is said to everyone).
@MainActor private struct IntercomStatus {
    let key: String, big: String, name: String, title: String, state: String
    let color: Color
    let here: Bool, speaking: Bool, lost: Bool, calling: Bool

    init(_ com: IntercomEngine, _ seat: IntercomSeat?) {
        guard let s = seat else {
            key = "all"; big = ""; name = L("모두"); title = L("모두에게 하는 말"); state = L("폰에서 모두에게 말할 때 듣기")
            color = IntercomLook.idle; speaking = false; lost = false; calling = false
            here = true
            return
        }
        let p = com.room.person(on: s.id), t = com.room.tally(s.id)
        key = com.key(s)
        big = s.number.map(String.init) ?? ""
        name = s.number.map(String.init) ?? (s.role.isEmpty ? L("감독") : s.role)
        title = [s.role, s.name].filter { !$0.isEmpty }.joined(separator: " - ")
        lost = com.room.lost(p)
        here = p.map { com.room.live($0) } ?? false
        speaking = p.map { com.room.live($0) && com.room.gain(from: $0.peer, to: "mac") > 0 } ?? false
        calling = p.map { x in com.room.macCalls.contains { $0.from == x.peer } } ?? false
        color = lost ? IntercomLook.lost : IntercomLook.color(t)
        // a director without a number has no tally of their own
        var l = lost ? [L("연결 끊김"), L("돌아오면 자동으로 연결됩니다")] : s.number == nil && s.source == .manual ? [] : [IntercomLook.word(t)]
        if let p, here {
            if speaking { l.append(L("말하고 있음")) } else if calling { l.append(L("호출 중")) }
            if p.demo { l.append(L("체험용")) }
            else if p.away { l.append(L("폰 화면 꺼짐")) }
            else {
                let ms = p.rtt.map { " \($0)ms" } ?? ""
                l.append((p.path == "relay" ? L("중계 연결") : p.path.isEmpty ? L("연결됨") : L("직접 연결")) + ms)
                if !p.micOK { l.append(L("마이크 없음")) }
            }
        } else if !lost { l.append(p == nil || p?.gone != nil ? L("미접속") : L("오디오 테스트 중")) }
        state = l.joined(separator: " · ")
    }
}

/// Hold = talk while held, a tap leaves it open. To someone who calls it is the answer.
private struct IntercomTalkKey: View {
    @ObservedObject var com: IntercomEngine
    let key: String, name: String
    var title: String?, calling = false
    var width: CGFloat? = nil, height: CGFloat = 44

    var body: some View {
        let on = com.talking(key)
        Group {
            if let t = title { Text(t).font(.system(size: 14, weight: .bold)).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center).padding(.horizontal, 6) }
            else { Image(systemName: on ? "mic.fill" : calling ? "bell" : "mic").font(.system(size: 17)) }
        }
        .foregroundColor(on ? .white : calling ? IntercomLook.callInk : title != nil ? IntercomLook.ink : IntercomLook.text)
        .frame(minWidth: width ?? 0, maxWidth: width ?? .infinity, minHeight: height)
        .background(RoundedRectangle(cornerRadius: 10).fill(on ? IntercomLook.talk : calling ? IntercomLook.call : title != nil ? IntercomLook.light : IntercomLook.key))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(IntercomLook.talk.opacity(on ? 0.35 : 0), lineWidth: 3).padding(-3))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in com.pressTalk(key) }.onEnded { _ in com.releaseTalk() })
        .help(calling ? L("눌러서 응답") : L("꾹 누르면 누르는 동안, 톡 누르면 켜 둡니다"))
        .accessibilityElement().accessibilityLabel(calling ? Lf("%@ 호출에 응답", name) : Lf("%@에게 말하기", name)).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { com.setTalk(key, !com.talking(key)) }
    }
}

private struct IntercomRow: View {
    @ObservedObject var com: IntercomEngine
    let seat: IntercomSeat?
    let wide: Bool
    @ViewState private var editing = false
    @ViewState private var askOut = false

    private var phone: Bool { seat.flatMap { com.room.person(on: $0.id) }.map { !$0.demo && ($0.gone == nil || com.room.lost($0)) } ?? false }

    var body: some View {
        let s = IntercomStatus(com, seat), r = com.room.mac.row(s.key)
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                key(r.on ? "speaker.wave.2" : "speaker.slash", Lf("%@ 듣기", s.name), fill: r.on ? IntercomLook.hear : IntercomLook.key, ink: r.on ? IntercomLook.hearInk : IntercomLook.dim) { com.setRow(s.key, on: !r.on) }
                    .accessibilityAddTraits(r.on ? .isSelected : [])
                Button { if seat != nil, !com.demo { editing = true } } label: {
                    HStack(spacing: 10) {
                        if seat == nil { Image(systemName: "person.3").font(.system(size: 15)).frame(width: 44, height: 44).background(RoundedRectangle(cornerRadius: 10).fill(IntercomLook.idle)) }
                        else { IntercomBadge(text: s.big, fill: s.color) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.title).font(.system(size: 14, weight: .semibold)).lineLimit(wide ? 1 : 2).fixedSize(horizontal: false, vertical: true)
                            Text(s.state).font(.system(size: 12)).foregroundColor(s.lost ? IntercomLook.warn : s.speaking ? IntercomLook.say : IntercomLook.dim).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(([s.title, s.state] + (seat == nil || com.demo ? [] : [L("눌러서 번호, 역할, 이름 편집")])).joined(separator: "\n"))
                .popover(isPresented: $editing) { if let seat { IntercomSeatEditor(com: com, seat: seat, done: { editing = false }).padding(14).frame(width: 620) } }
                if wide { volume(s, r).frame(width: 96) }
                if seat != nil {
                    key(s.calling ? "bell.fill" : "bell", s.calling ? Lf("%@ 호출에 응답", s.name) : Lf("%@ 호출", s.name), fill: s.calling ? IntercomLook.call : IntercomLook.key, ink: s.calling ? IntercomLook.callInk : IntercomLook.text) {
                        if s.calling { com.reply(s.key) } else { com.call(s.key) }
                    }
                    IntercomTalkKey(com: com, key: s.key, name: s.name, width: 60)
                }
            }
            if !wide { volume(s, r) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12).fill(IntercomLook.row))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(IntercomLook.say, lineWidth: s.speaking ? 1.5 : 0))
        .contextMenu { if phone { Button(L("이 폰 내보내기"), role: .destructive) { askOut = true } } }
        .alert(L("이 폰을 내보낼까요?"), isPresented: $askOut) {
            Button(L("폰 내보내기"), role: .destructive) { if let seat, let p = com.room.person(on: seat.id) { com.hangUp(p.peer) } }
            Button(L("내보내고 링크도 새로 만들기"), role: .destructive) { if let seat, let p = com.room.person(on: seat.id) { com.hangUp(p.peer, renew: true) } }
            Button(L("취소"), role: .cancel) {}
        } message: { Text(L("이 폰의 이 브라우저는 다시 들어올 수 없습니다. 초대 화면에서 풀 수 있습니다. 하지만 링크를 가진 사람은 다른 브라우저로 다시 들어올 수 있습니다. 확실히 막으려면 링크도 새로 만드세요. 그러면 같은 링크로 들어온 사람도 모두 끊어집니다.")) }
    }

    private func volume(_ s: IntercomStatus, _ r: IntercomRoom.Row) -> some View {
        Slider(value: Binding(get: { r.vol }, set: { com.setRow(s.key, volume: $0) }), in: 0...100)
            .controlSize(.small).tint(IntercomLook.dim).disabled(!r.on)
            .help(Lf("%@ 볼륨", s.name)).accessibilityLabel(Lf("%@ 볼륨", s.name))
    }

    private func key(_ icon: String, _ label: String, fill: Color, ink: Color, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Image(systemName: icon).font(.system(size: 15)).frame(width: 18) }
            .buttonStyle(IntercomKey(fill: fill, text: ink, height: 44)).help(label).accessibilityLabel(label)
    }
}

private struct IntercomTile: View {
    @ObservedObject var com: IntercomEngine
    let seat: IntercomSeat

    var body: some View {
        let s = IntercomStatus(com, seat)
        HStack(spacing: 6) {
            IntercomBadge(text: s.big, fill: s.color, size: 38).opacity(s.here || s.lost ? 1 : 0.55)
            IntercomTalkKey(com: com, key: s.key, name: s.name, calling: s.calling, height: 38)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 12).fill(IntercomLook.row))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(IntercomLook.say, lineWidth: s.speaking ? 1.5 : 0))
        .help([s.title, s.state].filter { !$0.isEmpty }.joined(separator: "\n"))
        .accessibilityElement(children: .contain).accessibilityLabel([s.name, s.state].joined(separator: ", "))
    }
}
