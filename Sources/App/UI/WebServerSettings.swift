import SwiftUI
import AppKit

/// Settings › Web server (2.8.5): remote control and every page HongMix serves on the network in one place —
/// port, what it is for, its own on/off switch, its link (copy / new link) and a self-check.
struct WebServerSettings: View {
    @Environment(SwitcherEngine.self) var engine
    @AppStorage(APIAccess.modeKey) private var apiMode = "lan"
    @AppStorage(APIAccess.passwordKey) private var apiPassword = ""
    /// Only so the page redraws when remote control is switched (APIAccess.enabled has its own default rule).
    @AppStorage(APIAccess.enabledKey) private var enabledSetting: Bool?
    @AppStorage(PrompterRemote.enabledKey) private var prompterOn = false
    @AppStorage(VideoCueInbox.enabledKey) private var inboxOn = false
    @AppStorage(WebFeature.talent.key) private var talentOn = true
    @AppStorage(WebFeature.videoCue.key) private var videoCueOn = true
    @AppStorage(WebFeature.mixer.key) private var mixerOn = true
    @AppStorage(WebFeature.tally.key) private var tallyOn = true
    @AppStorage(WebFeature.telestrator.key) private var telestratorOn = true
    @AppStorage(WebEvents.enabledKey) private var pushOn = false     // 2.8.10
    @AppStorage(WebRemote.holdDangerKey) private var holdOn = false  // 2.8.10
    /// This Mac's address and the keys, read on appear / on a new link (getifaddrs and first key writes stay out of body).
    @ViewState private var ip: String?
    @ViewState private var keys: [String: String] = [:]
    @ViewState private var results: [String: WebCheck.Result] = [:]
    @ViewState private var checking = false
    @ViewState private var checkedAt: Date?

    private struct Item: Identifiable {
        let id: String
        let port: Int
        let name: String
        let about: String
        let path: String            // shown and checked; "" = TCP
        let keyed: Bool             // has a link key (copy / new link)
    }

    private var remoteOn: Bool { _ = enabledSetting; return APIAccess.enabled }
    private var host: String { apiMode == "local" ? "localhost" : (ip ?? "localhost") }

    private var items: [Item] {
        [
            Item(id: "remote", port: 8088, name: L("웹 리모트"), about: L("휴대폰·아이패드에서 Preview/Program, CUT·AUTO"), path: "/", keyed: false),
            Item(id: "api", port: 8088, name: "HTTP API", about: L("HTTP API 명령 (/api/?Function=…)과 상태 XML"), path: "/api/", keyed: false),
            Item(id: "tcp", port: 8099, name: L("TCP API"), about: L("Stream Deck·Companion·외부 제어 장비"), path: "", keyed: false),
            Item(id: "talent", port: 8088, name: L("사회자 (Talent Cue)"), about: L("사회자가 메시지·타이머를 보냄 · 전체 화면 버튼"), path: "/talent?key=", keyed: true),
            Item(id: "videocue", port: 8088, name: L("Video Cue 리모트"), about: L("다른 기기에서 cue GO/STOP·썸네일"), path: "/videocue?key=", keyed: true),
            Item(id: "mixer", port: 8088, name: L("오디오 믹서 리모트"), about: L("휴대폰으로 페이더·뮤트"), path: "/mixer?key=", keyed: true),
            Item(id: "prompter", port: 8088, name: L("텔레프롬프터"), about: L("조작 페이지 (PIN으로 연결) · 보기 링크는 텔레프롬프터 창에서"), path: "/prompter/control", keyed: false),
            Item(id: "telestrator", port: 8088, name: "Telestrator", about: L("발표자가 태블릿으로 영상에 그리기"), path: "/telestrator?key=", keyed: true),
            Item(id: "inbox", port: 8088, name: L("Video Cue 받은 편지함"), about: L("다른 사람이 영상 파일을 올려 cue에 추가"), path: "/videocue/inbox?key=", keyed: true),
            Item(id: "tally", port: 8088, name: L("탤리"), about: L("카메라맨용 빨강/초록 화면 · 비밀번호 없이 보기만"), path: "/tally", keyed: false),
            Item(id: "backstage", port: Int(Backstage.port), name: L("Backstage 사회자 링크"),
                 about: L("HongMix가 멈춰도 사회자 링크 유지 · 켜고 끄기는 설정 › 일반 › 충돌 안전망"), path: "/talent?key=", keyed: false),
        ]
    }

    var body: some View {
        Form {
            RemoteControlSection()
            if remoteOn && apiMode == "lan" && apiPassword.isEmpty {
                Section {
                    Label(L("비밀번호가 없어서 같은 네트워크의 누구나 송출을 전환할 수 있습니다. 행사장 와이파이처럼 여러 사람이 쓰는 네트워크에서는 비밀번호를 정하세요."),
                          systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundColor(.orange)
                }
            }
            Section {
                ForEach(items) { row($0) }
            } header: {
                HStack {
                    Text(L("웹 기능"))
                    Spacer()
                    if let t = checkedAt { Text(Lf("점검 %@", t.formatted(date: .omitted, time: .standard))).foregroundColor(.secondary) }
                    Button(checking ? L("점검 중…") : L("전체 점검")) { Task { await check() } }
                        .disabled(checking)
                }
            } footer: {
                Text(L("전체 점검은 이 맥에서 각 페이지를 실제 링크로 열어 봅니다. 아무것도 바꾸지 않습니다. 링크 페이지는 링크 안의 키로 보호되고, 새 링크를 만들면 예전 링크는 더 이상 작동하지 않습니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
            // 2.8.10: push updates for the web remote and the tally (option, off = polling as before)
            Section {
                Toggle(L("즉시 반영 (푸시 업데이트)"), isOn: $pushOn)
            } footer: {
                Text(L("켜면 웹 리모트와 탤리가 바뀐 상태를 연결 하나로 바로 받습니다. 연결이 안 되면 페이지가 예전처럼 주기적으로 묻는 방식으로 돌아갑니다. 이미 열린 페이지는 새로 고치면 적용됩니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
            // 2.8.10: web remote — REC / STREAM / EXTERNAL / FTB by press-and-hold instead of the confirm dialog (option, off)
            Section {
                Toggle(L("위험 버튼 길게 눌러 실행"), isOn: $holdOn)
            } footer: {
                Text(L("켜면 웹 리모트의 REC · STREAM · EXTERNAL · FTB를 1초 동안 길게 눌러야 실행되고, 확인 창은 뜨지 않습니다. 일찍 떼면 취소됩니다. 끄면 예전처럼 확인 창이 뜹니다. 열린 페이지에도 몇 초 안에 반영됩니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
        .textFieldStyle(.roundedBorder)
        .onAppear(perform: refresh)
    }

    @ViewBuilder private func row(_ it: Item) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(String(it.port)).font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary)
                .frame(width: 40, alignment: .leading).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(it.name)
                    status(it)
                }
                Text(it.about).font(.caption).foregroundColor(.secondary)
                Text(display(it)).font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer(minLength: 8)
            if it.keyed || it.id == "tally" || it.id == "prompter" {
                Button(L("복사")) { copy(it) }.controlSize(.small)
            }
            if it.keyed {
                Button(L("새 링크")) { newLink(it) }.controlSize(.small)
                    .help(L("새 링크를 만들면 예전 링크는 더 이상 작동하지 않습니다"))
            }
            if let b = toggle(it) {
                Toggle("", isOn: b).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }

    private func toggle(_ it: Item) -> Binding<Bool>? {
        switch it.id {
        case "talent": return $talentOn
        case "videocue": return $videoCueOn
        case "mixer": return $mixerOn
        case "tally": return $tallyOn
        case "telestrator": return $telestratorOn
        case "prompter": return $prompterOn
        case "inbox": return $inboxOn
        default: return nil
        }
    }

    /// The status chip: the last check, else what the settings say.
    @ViewBuilder private func status(_ it: Item) -> some View {
        let (text, color): (String, Color) = {
            if let r = results[it.id] {
                switch r {
                case .ok: return (L("작동"), .green)
                case .password: return (L("작동 · 비밀번호"), .green)
                case .off: return (L("꺼짐"), .secondary)
                case .error(let m): return (L("오류") + " · " + m, .red)
                }
            }
            if it.id == "backstage" && !BackstageLink.running { return (L("Backstage 꺼짐"), .secondary) }
            if !remoteOn { return (L("원격 제어 꺼짐"), .secondary) }
            if let b = toggle(it), !b.wrappedValue { return (L("꺼짐"), .secondary) }
            return ("", .clear)
        }()
        if !text.isEmpty {
            Text(text).font(.system(size: 10, weight: .semibold)).foregroundColor(color)
                .lineLimit(1).truncationMode(.tail)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(color.opacity(0.15), in: Capsule())
        }
    }

    private func key(_ id: String) -> String { keys[id] ?? "" }

    private func url(_ it: Item, host h: String) -> String {
        if it.path.isEmpty { return "tcp://\(h):\(it.port)" }
        let k: String
        switch it.id {
        case "talent", "backstage": k = key("talent")
        case "videocue", "mixer", "inbox", "telestrator": k = key(it.id)
        default: k = ""
        }
        return "http://\(h):\(it.port)\(it.path)\(k)"
    }

    /// The link as shown (key cut short).
    private func display(_ it: Item) -> String {
        let u = url(it, host: host)
        guard let r = u.range(of: "key="), u.distance(from: r.upperBound, to: u.endIndex) > 6 else { return u }
        return String(u[..<u.index(r.upperBound, offsetBy: 6)]) + "…"
    }

    private func copy(_ it: Item) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url(it, host: host), forType: .string)
    }

    private func newLink(_ it: Item) {
        switch it.id {
        case "talent": TalentCue.shared.regenerateToken()
        case "videocue": VideoCueRemote.newToken()
        case "mixer": AudioMixerRemote.newToken()
        case "inbox": VideoCueInbox.newToken()
        case "telestrator": TelestratorRemote.newToken()
        default: break
        }
        refresh()
        results[it.id] = nil
    }

    private func refresh() {
        ip = HTTPAPIServer.localIPAddress()
        keys = ["talent": TalentCue.shared.token, "videocue": VideoCueRemote.token,
                "mixer": AudioMixerRemote.token, "inbox": VideoCueInbox.token, "telestrator": TelestratorRemote.token]
    }

    private func check() async {
        checking = true
        refresh()
        var out: [String: WebCheck.Result] = [:]
        for it in items {
            if it.id == "backstage" {
                if !BackstageLink.running { out[it.id] = .off(L("Backstage 꺼짐")); continue }
            }
            if !remoteOn { out[it.id] = .off(L("원격 제어 꺼짐")); continue }
            if it.path.isEmpty { out[it.id] = await WebCheck.tcp(UInt16(it.port)); continue }
            out[it.id] = await WebCheck.http(it.port, String(url(it, host: "x").dropFirst("http://x:\(it.port)".count)))
        }
        results = out
        checkedAt = Date()
        checking = false
    }
}
