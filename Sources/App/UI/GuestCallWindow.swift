import CoreImage.CIFilterBuiltins
import SwiftUI
import AppKit

/// Window "Remote Guests": guests call in through VDO.Ninja. Links for guests and moderators, the guests by stage
/// (waiting → green room → on a Remote Guest input), ready lamps, mute / hang up, and the chat.
struct GuestCallWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var gc = GuestCallEngine.shared
    @AppStorage(GuestCallEngine.returnWebKitKey) private var returnWebKit = false     // 3.0.2 (#144)
    @ViewState private var chatTo: String? = nil
    @ViewState private var draft = ""
    @ViewState private var serverDraft = ""
    @ViewState private var nameDraft = ""
    @ViewState private var inviteName = ""
    @ViewState private var showQR = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                header
                links
                returnFeed
                Divider()
                guestList
            }
            .padding(14)
            .frame(minWidth: 620, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            chat
                .frame(width: 360)
        }
        .frame(minWidth: 1000, minHeight: 600)
        .background(BrushedMetal(base: AppLook.hardware ? Theme.window : Color(white: 0.08)))
        .onAppear {
            serverDraft = gc.room?.server ?? "https://vdo.ninja/"
            nameDraft = gc.room?.name ?? "HongMix"
        }
    }

    // MARK: Header: start / stop, status, server

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                if gc.active { gc.stop() } else { gc.start(); serverDraft = gc.room?.server ?? serverDraft }
            } label: {
                Label(gc.active ? L("통화 끝내기") : L("통화 시작"), systemImage: gc.active ? "phone.down.fill" : "phone.fill")
                    .frame(minWidth: 120)
            }
            .controlSize(.large)
            .cueKey(gc.active ? Theme.live : Color(red: 0.16, green: 0.55, blue: 0.25), prominent: true, cleanTint: gc.active ? Theme.live : .green)
            Circle().fill(statusColor).frame(width: 10, height: 10)
            Text(statusText).foregroundColor(.secondary)
            Spacer()
            Text(L("서버")).foregroundColor(.secondary)
            TextField("https://vdo.ninja/", text: $serverDraft)
                .textFieldStyle(.roundedBorder).frame(width: 200)
                .onSubmit { gc.setServer(serverDraft) }
                .disabled(gc.active)          // changing it during a call would drop every guest
            Button(L("새 방")) { gc.newRoom() }.cueKey()
                .disabled(gc.active)
                .help(L("새 방 이름과 비밀번호를 만듭니다. 이전 링크는 더 이상 쓸 수 없습니다. (통화 중에는 바꿀 수 없음)"))
        }
    }

    private var statusColor: Color { !gc.active ? .gray : gc.connected ? .green : .orange }
    private var statusText: String {
        !gc.active ? L("꺼짐") : gc.connected ? Lf("연결됨 · 게스트 %@명", "\(gc.call.guests.count)") : L("연결 중…")
    }

    // MARK: Links

    @ViewBuilder private var links: some View {
        if let r = gc.room {
            VStack(alignment: .leading, spacing: 6) {
                linkRow(L("게스트 링크"), r.guestLink, help: L("게스트에게 보내세요. 게스트는 이름을 적고 대기실에서 기다립니다."))
                linkRow(L("진행자 링크"), r.moderatorLink, help: L("진행자가 자기 브라우저(웹캠 포함)로 엽니다. 게스트를 보고 이야기할 수 있습니다."))
                HStack(spacing: 8) {
                    Text(L("초대")).frame(width: 90, alignment: .leading)
                    TextField(L("게스트 이름 (선택)"), text: $inviteName).textFieldStyle(.roundedBorder)
                    let invite = r.guestLink(named: inviteName)
                    Button(L("복사")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(invite.absoluteString, forType: .string)
                    }.cueKey()
                    Button("QR") { showQR = true }.cueKey()
                        .popover(isPresented: $showQR) { QRInvite(url: invite, name: inviteName) }
                }
                .help(L("이름을 적으면 그 이름이 미리 채워진 링크가 됩니다. QR은 휴대폰으로 스캔해 바로 들어올 수 있습니다."))
            }
        } else {
            Text(L("통화 시작을 누르면 방과 링크가 만들어집니다."))
                .foregroundColor(.secondary)
        }
    }

    private func linkRow(_ title: String, _ url: URL, help: String) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 90, alignment: .leading)
            Text(url.absoluteString)
                .font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L("복사")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }.cueKey()
            Button(L("열기")) { NSWorkspace.shared.open(url) }.cueKey()
        }
        .help(help)
    }

    // MARK: What the guests see and hear

    @ViewBuilder private var returnFeed: some View {
        if let r = gc.room {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(L("이름")).frame(width: 90, alignment: .leading)
                    TextField("HongMix", text: $nameDraft)
                        .textFieldStyle(.roundedBorder).frame(width: 200)
                        .onSubmit { gc.setName(nameDraft) }
                        .disabled(gc.active)
                        .help(L("VDO.Ninja에서 HongMix가 보이는 이름 (Enter로 적용, 통화 중에는 바꿀 수 없음)"))
                    Spacer()
                    Circle().fill(returnColor).frame(width: 9, height: 9)
                    Text(returnText).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
                HStack(spacing: 8) {
                    Text(L("게스트에게")).frame(width: 90, alignment: .leading)
                    Picker(L("화면"), selection: Binding(get: { r.returnVideo }, set: { gc.setReturn(video: $0) })) {
                        Text("Program").tag("program")
                        Text("Preview").tag("preview")
                        ForEach(engine.inputs.filter { $0.config.kind != .videoCall }, id: \.id) { i in
                            Text(i.name).tag("input:" + i.id.uuidString)
                        }
                    }
                    .frame(width: 230)
                    Picker(L("소리"), selection: Binding(get: { r.returnAudio }, set: { gc.setReturn(audio: $0) })) {
                        Text(L("믹스 마이너스 (게스트 제외)")).tag("minus")
                        Text("Master").tag("bus:0")
                        ForEach(1..<AudioMixer.busCount, id: \.self) { b in
                            Text("Bus " + String(UnicodeScalar(UInt8(64 + b)))).tag("bus:\(b)")
                        }
                        Text(L("소리 없음")).tag("off")
                    }
                    .frame(width: 260)
                    Toggle("1080p", isOn: Binding(get: { r.returnHD }, set: { gc.setReturn(hd: $0) }))
                }
                // 3.0.2 (#144, otiumvisuals): option, off by default (Chromium as before)
                Toggle(L("리턴 피드: 하드웨어 H.264 (실험)"), isOn: $returnWebKit)
                    .disabled(gc.active)
                    .help(L("통화 중에는 바꿀 수 없음"))
                Text(L("켜면 게스트에게 가는 화면을 WebKit이 하드웨어 H.264로 보내 CPU를 덜 씁니다. 끄면(기본) 지금처럼 Chromium(VP8)으로 보냅니다. WebKit 페이지가 계속 멈추면 그 통화는 저절로 Chromium으로 돌아갑니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                if !gc.returnNote.isEmpty {
                    Text(gc.returnNote).font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                }
                Toggle(L("그룹으로 무대와 대기실 나누기"),
                       isOn: Binding(get: { r.useGroups }, set: { gc.setUseGroups($0) }))
                    .disabled(gc.active)
                    .help(L("통화 중에는 바꿀 수 없음"))
                Text(L("켜면 방송 중인 게스트는 진행자와 대기 게스트의 소리를 듣지 않습니다. 끄면(기본) 모두가 서로 듣습니다. 진행자 링크가 바뀌니 다시 보내세요."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                if r.useGroups {
                    Toggle(L("입력에 있지만 방송 중이 아닌 게스트도 방송 중인 게스트를 듣기"),
                           isOn: Binding(get: { r.standbyHearsStage }, set: { gc.setStandbyHearsStage($0) }))
                        .help(L("방송 중 = Program에 있거나 LIVE. 끄면(기본) 대기 게스트는 진행자와 다른 대기 게스트를 듣고, 방송 중인 게스트는 방송 중인 게스트와 믹스 마이너스만 듣습니다."))
                }
                if !gc.groupNote.isEmpty {
                    Text(gc.groupNote).font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var returnColor: Color {
        switch gc.returnState { case "": return .gray; case "live": return .green; case "connecting": return .orange; default: return Theme.live }
    }
    private var returnText: String {
        switch gc.returnState {
        case "": return L("게스트 화면 꺼짐")
        case "live": return L("게스트가 보고 있음")
        case "connecting": return L("게스트 화면 연결 중…")
        default: return gc.returnState
        }
    }

    // MARK: Guests by stage

    private var guestList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let waiting = gc.call.guests.filter { $0.stage == .waiting }
                let green = gc.call.guests.filter { $0.stage == .greenRoom }
                let onAir = gc.call.guests.filter { if case .onInput = $0.stage { return true } else { return false } }
                group(L("대기열"), waiting, empty: L("게스트 링크를 연 사람이 여기에 나타납니다."))
                group(L("그린룸"), green, empty: L("들여보낸 게스트는 진행자와 이야기하며 여기서 기다립니다."))
                group(L("입력에 배치됨"), onAir, empty: gc.slots.isEmpty ? L("Remote Guest 입력이 없습니다. ＋ Remote Guest 입력으로 만드세요.") : L("게스트를 Remote Guest 입력에 놓으면 여기에 나타납니다.")) {
                    Button { addGuestInput() } label: { Label(L("Remote Guest 입력"), systemImage: "plus") }
                        .cueKey()
                        .help(L("다음 게스트 자리(Guest 1, 2, 3 …)의 Remote Guest 입력을 만듭니다"))
                }
            }
        }
    }

    /// A Remote Guest input for the next free guest slot (Guest 1, 2, 3 …), in the current input category.
    private func addGuestInput() {
        let slot = (gc.slots.max() ?? 0) + 1
        var c = InputConfig(kind: .videoCall, name: "Guest \(slot)")
        c.guestSlot = slot
        c.browserURL = GuestCallEngine.blankPage
        c.category = InputCategory.current
        engine.addInput(c)
    }

    private func group(_ title: String, _ guests: [CallGuest], empty: String,
                       @ViewBuilder trailing: () -> some View = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(title) (\(guests.count))").font(.headline)
                Spacer()
                trailing()
            }
            if guests.isEmpty {
                Text(empty).font(.caption).foregroundColor(.secondary)
            }
            ForEach(guests, id: \.streamID) { g in row(g) }
        }
    }

    private func onInput(_ g: CallGuest) -> Bool { if case .onInput = g.stage { true } else { false } }

    private func row(_ g: CallGuest) -> some View {
        HStack(spacing: 10) {
            Button { gc.setReady(g.streamID, !g.ready) } label: {
                Circle().fill(g.ready ? Color.green : Theme.live).frame(width: 14, height: 14)
            }
            .buttonStyle(.plain)
            .help(g.ready ? L("준비됨 (클릭하면 준비 안 됨)") : L("준비 안 됨 (클릭하면 준비됨)"))
            Text(g.label).fontWeight(.medium).lineLimit(1)
            if g.goneSince != nil {
                Text(L("연결 끊김 — 기다리는 중")).font(.caption).foregroundColor(.orange)
                    .help(L("VDO.Ninja 목록에서 사라졌습니다. 30초 동안 입력에 그대로 두고, 다시 들어오면 이어집니다."))
            }
            if g.handRaised {
                Image(systemName: "hand.raised.fill").foregroundColor(.yellow).help(L("손을 들었습니다"))
            }
            if g.confirmRejoin {
                Text(L("다시 들어옴 — 같은 사람인가요?")).font(.caption).foregroundColor(.orange)
                    .help(L("끊긴 게스트와 같은 이름으로 새로 들어왔습니다. 확인하기 전까지 입력에 나오지 않습니다."))
            }
            Spacer()
            if g.confirmRejoin {
                Button(L("들여보내기")) { gc.confirmRejoin(g.streamID) }.cueKey(Theme.accent, prominent: true)
            }
            if g.stage == .waiting {
                Button(L("들여보내기")) { gc.admit(g.streamID) }.cueKey(Theme.accent, prominent: true)
            } else {
                Menu {
                    Button(L("입력에서 빼기")) { gc.assign(g.streamID, slot: 0) }
                    ForEach(gc.slots, id: \.self) { s in
                        Button("Guest \(s)") { gc.assign(g.streamID, slot: s) }
                    }
                } label: {
                    if case .onInput(let s) = g.stage { Text("Guest \(s)") } else { Text(L("입력에 놓기")) }
                }
                .frame(width: 120)
            }
            Button { gc.setLive(g.streamID, !g.live) } label: {
                Text("LIVE").font(.system(size: 11, weight: .heavy)).frame(width: 40)
                    .foregroundColor(g.live ? .white : .secondary)
            }
            .cueKey(g.live ? Theme.live : nil, prominent: true, cleanTint: g.live ? Theme.live : nil)
            .disabled(!onInput(g) || g.confirmRejoin)
            .help(onInput(g) ? L("LIVE: 화면이 다른 곳으로 가도 이 게스트의 소리는 계속 나갑니다 (게스트 화면에도 표시)")
                             : L("LIVE는 입력에 올린 게스트만 가능합니다"))
            Button { gc.mute(g.streamID, !g.muted) } label: {
                Image(systemName: g.muted ? "mic.slash.fill" : "mic.fill")
                    .foregroundColor(g.muted ? Theme.live : .primary)
            }
            .cueKey(g.muted ? Theme.live : nil)
            .help(g.muted ? L("음소거 해제") : L("음소거"))
            Button { chatTo = g.streamID } label: { Image(systemName: "bubble.left") }
                .cueKey()
                .help(L("이 게스트에게만 메시지"))
            Button(role: .destructive) { gc.hangUp(g.streamID) } label: { Image(systemName: "phone.down.fill") }
                .cueKey()
                .help(L("통화에서 내보내기"))
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .replayKey(AppLook.hardware ? ReplayKey.neutral : Color.white.opacity(0.05), radius: 5)
    }

    // MARK: Chat

    private var chat: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("메시지")).font(.headline)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(gc.call.messages.enumerated()), id: \.offset) { i, m in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.outgoing ? "→ " + (m.to.flatMap { gc.call.guest($0)?.label } ?? L("모두")) : m.from)
                                    .font(.caption).foregroundColor(.secondary)
                                Text(m.text).textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: m.outgoing ? .trailing : .leading)
                            .id(i)
                        }
                    }
                }
                .onChange(of: gc.call.messages.count) { _, n in proxy.scrollTo(n - 1, anchor: .bottom) }
            }
            Picker(L("받는 사람"), selection: $chatTo) {
                Text(L("모두")).tag(String?.none)
                ForEach(gc.call.guests, id: \.streamID) { g in Text(g.label).tag(Optional(g.streamID)) }
            }
            TextField(L("메시지 입력"), text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                .onSubmit(send)
            HStack {
                Button(L("보내기"), action: send).keyboardShortcut(.return, modifiers: [.command]).cueKey(Theme.accent, prominent: true)
                Button(L("화면에 고정")) { gc.pinned(draft, to: chatTo); draft = "" }.cueKey()
                    .help(L("게스트 화면에 바뀔 때까지 남아 있는 메시지 (예: 1분 후 방송)"))
                Spacer()
            }
            .disabled(!gc.active || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(14)
    }

    private func send() {
        gc.chat(draft, to: chatTo)
        draft = ""
    }
}

/// QR code of an invitation link: a guest scans it with a phone and joins (camera + mic in the phone's browser).
struct QRInvite: View {
    let url: URL
    let name: String

    var body: some View {
        VStack(spacing: 8) {
            if let img = QRInvite.image(url.absoluteString) {
                Image(nsImage: img).interpolation(.none).resizable().frame(width: 260, height: 260)
            }
            Text(name.trimmingCharacters(in: .whitespaces).isEmpty ? L("게스트 링크") : name).font(.headline)
            Text(url.absoluteString).font(.system(.caption2, design: .monospaced)).lineLimit(2).truncationMode(.middle)
                .frame(width: 260).textSelection(.enabled)
        }
        .padding(14)
    }

    /// QR code of `text` (error correction M), `scale` pixels per module. Also the teleprompter's link QR.
    static func image(_ text: String, scale: CGFloat = 10) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: out.extent.width, height: out.extent.height))
    }
}
