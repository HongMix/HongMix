import SwiftUI

/// The Video Cue window while it operates the main Mac (Mac link): the same player pane on the copy of its player,
/// plus what needs the main Mac's own inputs, monitors and disk.
struct RemoteCueWindow: View {
    @ObservedObject private var link = MacLink.shared
    @ObservedObject private var cue = RemoteCue.shared
    @ViewState private var player = 1

    var body: some View {
        VStack(spacing: 0) {
            if !cue.message.isEmpty {
                HStack {
                    Text(cue.message).font(.system(size: 11)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button { cue.message = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                }
                .padding(.horizontal, 14).padding(.top, 8)
            }
            if let n = cue.numbers.contains(player) ? player : cue.numbers.first {
                Group {
                    RemoteCuePlayerPicker(player: $player, shown: n).padding(.horizontal, 14).padding(.top, 10)
                    CuePlayerPane(cue: cue.player(n)).id(n)
                }
                .disabled(!link.live(.videoCue))
                .opacity(link.live(.videoCue) ? 1 : 0.5)
            } else {
                Text(link.trouble(.videoCue) ?? L("메인 맥의 Video Cue를 불러오는 중…"))
                    .foregroundColor(.secondary)
                    .frame(minWidth: 1300, maxWidth: .infinity, minHeight: 640, maxHeight: .infinity)
            }
        }
        .sheet(item: $cue.browser) { CueFileBrowser(ask: $0) }
    }
}

private struct RemoteCuePlayerPicker: View {
    @ObservedObject private var cue = RemoteCue.shared
    @Binding var player: Int
    let shown: Int
    @ViewState private var renaming: Int? = nil
    @ViewState private var name = ""

    var body: some View {
        HStack(spacing: 4) {
            ForEach(cue.numbers, id: \.self) { k in
                let p = cue.player(k), input = p.outputs.first
                if renaming == k, let input {
                    TextField("", text: $name).textFieldStyle(.roundedBorder).frame(width: 140)
                        .onSubmit { p.command("rename") { $0.id = input.id; $0.name = name }; renaming = nil }
                        .onExitCommand { renaming = nil }
                } else {
                    Button { player = k } label: {
                        Text(p.title).font(.system(size: 11, weight: .bold)).lineLimit(1)
                            .padding(.horizontal, 10).frame(height: 24)
                            .foregroundColor(k == shown ? .white : .secondary)
                            .replayKey(k == shown ? Theme.accent : ReplayKey.neutral, radius: 4)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(L("이름 바꾸기…")) { name = p.title; renaming = k }.disabled(input == nil)
                    }
                    .help(Lf("Video Cue %@ — 우클릭: 이름 바꾸기 (스위처 입력 이름도 함께 바뀝니다)", "\(k)"))
                }
            }
            if cue.numbers.count < VideoCueEngine.maxPlayers {
                Button { cue.player(shown).command("playerAdd") } label: {
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24)
                        .replayKey(ReplayKey.neutral, radius: 4)
                }
                .buttonStyle(.plain)
                .help(L("새 Video Cue 플레이어 (자체 목록과 자체 입력)"))
            }
            Spacer(minLength: 0)
        }
    }
}

/// The player's picture: moving while it comes in by OMT or NDI, else the thumbnail of what plays or of what is next.
struct RemoteCueScreen: View {
    @ObservedObject var cue: RemoteCuePlayer
    @ObservedObject private var other = RemoteCue.shared
    @ObservedObject private var picture = MacCueLive.shared
    @ViewState private var here = false
    @ViewState private var seen = false

    var body: some View {
        let c = cue.liveCue ?? (cue.list.cues.indices.contains(cue.selected) ? cue.list.cues[cue.selected] : nil)
        let slot = picture.live == cue.number ? picture.slot : nil
        ZStack {
            Color.black
            if let slot {
                MonitorView(fps: 30) { slot.latest() }.id(ObjectIdentifier(slot)).opacity(picture.frozen ? 0.7 : 1)
            } else if let c, let img = other.image(cue.number, c.id) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if slot != nil, picture.frozen {
                Label(L("메인 맥 · 그림 멈춤"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .bold)).foregroundColor(.black).padding(4).background(Color.orange)
            } else {
                Text(slot != nil ? L("메인 맥") : L("메인 맥 · 정지 그림")).font(.system(size: 10)).padding(4).background(Color.black.opacity(0.6))
            }
        }
        .background(WindowVisibility { v in seen = v; if here || !v { picture.watch(cue.number, v) } })
        .onAppear { here = true; if seen { picture.watch(cue.number, true) } }
        .onDisappear { here = false; picture.watch(cue.number, false) }
    }
}

/// The main Mac's Video Cue outputs: name, monitor, frame, test card, remove.
struct RemoteCueOutputs: View {
    @ObservedObject var cue: RemoteCuePlayer
    @ObservedObject private var other = RemoteCue.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("출력")).font(.system(size: 10, weight: .bold)).foregroundColor(.secondary).textCase(.uppercase)
                Spacer()
                Button { cue.command("outputAdd") } label: { Image(systemName: "plus") }
                    .controlSize(.small).help(L("출력 추가"))
            }
            ForEach(cue.outputs) { RemoteCueOutputRow(cue: cue, output: $0) }
        }
        .padding(.top, 6)
    }
}

private struct RemoteCueOutputRow: View {
    let cue: RemoteCuePlayer
    let output: CueRemoteState.Output
    @ObservedObject private var other = RemoteCue.shared
    @ViewState private var draft: String? = nil

    private func send(_ name: String, _ set: (inout CueCommand) -> Void = { _ in }) {
        cue.command(name) { $0.id = output.id; set(&$0) }
    }

    var body: some View {
        HStack(spacing: 6) {
            // sent on Return: half-typed names don't rename the main Mac's input
            TextField("", text: Binding(get: { draft ?? output.name }, set: { draft = $0 }))
                .textFieldStyle(.roundedBorder).frame(width: 120)
                .onSubmit { if let d = draft { send("rename") { $0.name = d } }; draft = nil }
            Menu {
                Button(L("화면 없음")) { send("put") }
                Divider()
                ForEach(other.screens, id: \.key) { s in Button(s.title) { send("put") { $0.screen = s.key } } }
            } label: {
                Text(other.screens.first { $0.key == output.screen }?.title ?? L("화면 없음")).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            Menu {
                Button(L("프레임 선택… (투명 PNG)")) {
                    other.browser = CueBrowse(player: cue.number, title: L("메인 맥의 프레임 파일"), kind: .image) { paths, _ in
                        send("frame") { $0.value = "choose"; $0.path = paths.first }
                    }
                }
                if output.frame != nil {
                    Divider()
                    Button(L("영상을 프레임 구멍에 맞추기 (자동)")) { send("frame") { $0.value = "fit" } }
                    Button(L("영상이 화면 전체를 채움")) { send("frame") { $0.value = "fill" } }
                    Divider()
                    Button(L("프레임 없음")) { send("frame") { $0.value = "none" } }
                }
            } label: {
                Image(systemName: output.frame != nil ? "square.dashed.inset.filled" : "square.dashed")
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help(output.frame.map { L("프레임: ") + $0.path } ?? L("이 출력에 프레임 (오버레이 그림) 넣기"))
            Toggle(L("테스트 화면"), isOn: Binding(get: { output.testCard }, set: { v in send("testCard") { $0.on = v } }))
                .toggleStyle(.button).controlSize(.small)
            Button { send("outputRemove") } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .disabled(cue.outputs.count < 2)
                .help(cue.outputs.count < 2 ? L("마지막 출력은 지울 수 없습니다") : L("이 출력 삭제"))
        }
        .contextMenu {
            Button(L("이 출력 삭제"), role: .destructive) { send("outputRemove") }.disabled(cue.outputs.count < 2)
        }
    }
}

struct RemoteCueThumb: View {
    let player: Int
    let id: UUID
    let symbol: String
    var height: CGFloat = 36
    @ObservedObject private var cue = RemoteCue.shared

    var body: some View {
        ZStack {
            Color.black
            if let img = cue.image(player, id) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: symbol).foregroundColor(.secondary)
            }
        }
        .frame(width: height * 16 / 9, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

/// The main Mac's media places (only those): choose files, or a folder and a name.
private struct CueFileBrowser: View {
    let ask: CueBrowse
    @Environment(\.dismiss) private var dismiss
    @ViewState private var listing = CueFiles.Listing()
    @ViewState private var picked: [String] = []
    @ViewState private var name = ""

    private var folders: Bool { ask.kind == .folder }
    /// "" = choose a folder only; a text = name what is made there.
    private var saves: Bool { !(ask.saveName ?? "").isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ask.title).font(.system(size: 13, weight: .bold))
            HStack(spacing: 8) {
                Button { open((listing.path as NSString).deletingLastPathComponent) } label: { Image(systemName: "chevron.up") }
                    .disabled(listing.path.isEmpty)
                Text(listing.path.isEmpty ? L("메인 맥") : listing.path).font(.caption).foregroundColor(.secondary)
                    .lineLimit(1).truncationMode(.head)
            }
            List {
                ForEach(listing.entries) { e in
                    HStack(spacing: 6) {
                        Image(systemName: e.folder ? "folder" : "doc").frame(width: 16)
                        Text(e.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if picked.contains(e.path) { Image(systemName: "checkmark").foregroundColor(Theme.accent) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if e.folder { open(e.path) }
                        else if picked.contains(e.path) { picked.removeAll { $0 == e.path } }
                        else { picked = ask.multiple ? picked + [e.path] : [e.path] }
                    }
                }
            }
            if saves { TextField(L("이름"), text: $name).textFieldStyle(.roundedBorder) }
            HStack {
                if ask.multiple && !listing.path.isEmpty {
                    Button(L("이 폴더 전체 추가")) { finish([listing.path]) }
                }
                Spacer()
                Button(L("취소")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("확인")) { finish(folders ? [listing.path] : picked) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(folders ? listing.path.isEmpty || (saves && name.isEmpty) : picked.isEmpty)
            }
        }
        .padding(14)
        .frame(width: 520, height: 460)
        .onAppear { name = ask.saveName ?? ""; open("") }
    }

    private func finish(_ paths: [String]) {
        dismiss()
        ask.done(paths, name)
    }

    private func open(_ path: String) {
        var c = CueCommand(p: ask.player)
        c.path = path; c.value = ask.kind.rawValue
        RemoteCue.shared.send("browse", c, result: { d in
            guard let d, let l = try? JSONDecoder().decode(CueFiles.Listing.self, from: d) else { return }
            listing = l
            picked = []
        })
    }
}
