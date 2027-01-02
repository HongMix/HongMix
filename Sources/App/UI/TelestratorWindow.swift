import SwiftUI
import UniformTypeIdentifiers

/// Tools › Telestrator: the operator's side. The link for the presenter's tablet, the clips they can call up, and
/// Clear / Lock while they draw.
struct TelestratorWindow: View {
    @Environment(SwitcherEngine.self) private var engine
    @ObservedObject private var tele = Telestrator.shared
    @AppStorage(Telestrator.aiKey) private var ai = false
    @ViewState private var link = ""
    @ViewState private var qr: NSImage?
    @ViewState private var remoteOn = true
    @ViewState private var askAll = false

    private var hasInput: Bool { engine.inputsForGrid.contains { $0.kind == .telestrator } }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView { side.padding(14) }.frame(width: 270)
            Divider()
            VStack(spacing: 0) {
                HStack {
                    Text(AppLanguage.pick(ko: "클립", en: "Clips", nl: "Clips", fr: "Clips", es: "Clips")).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
                    Spacer()
                    Button(L("지난 10초")) { tele.moment(10) }.cueKey()
                        .help(L("실행 중인 녹화의 지난 10초를 클립으로 저장합니다"))
                    Button(L("파일 추가…")) { addFiles() }.cueKey()
                    Button(L("모두 지우기")) { tele.askRemoveAll { askAll = true } }.cueKey().disabled(tele.fragments.isEmpty)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                HStack(alignment: .firstTextBaseline) {
                    if !tele.fragments.isEmpty { Text(Lf("저장 용량 %@", tele.size)).foregroundColor(.secondary).fixedSize() }
                    Text(tele.message).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.caption).padding(.horizontal, 10).padding(.bottom, 4)
                list
            }
        }
        .frame(minWidth: 680, minHeight: 440)
        .onAppear { tele.attach(engine); TelestratorRemote.windowOpened(); refresh() }
        .onDrop(of: [.fileURL], isTargeted: nil) { items in
            for i in items { _ = i.loadObject(ofClass: URL.self) { u, _ in if let u { DispatchQueue.main.async { add(u) } } } }
            return true
        }
        .confirmationDialog(L("모든 클립을 지울까요?"), isPresented: $askAll) {
            Button(L("모두 지우기"), role: .destructive) { tele.removeAll() }
        } message: { Text(L("그림도 함께 지워집니다. 원본 영상 파일은 그대로 남습니다.")) }
        .toolWindow("telestrator")
    }

    private func refresh() {
        link = TelestratorRemote.link; qr = QRInvite.image(link, scale: 8); remoteOn = APIAccess.enabled && WebFeature.telestrator.isOn
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(tele.connected ? L("발표자 연결됨") : L("발표자를 기다리는 중"), systemImage: tele.connected ? "checkmark.circle.fill" : "circle.dotted")
                .foregroundColor(tele.connected ? .green : .secondary)
            HStack {
                Button(L("그린 것 지우기")) { tele.clearInk() }.cueKey()
                Button(tele.locked ? L("잠금 해제") : L("발표자 잠금")) { tele.locked.toggle() }.cueKey(tele.locked ? Theme.live : nil)
                    .help(L("잠그면 발표자가 그리거나 재생할 수 없습니다. 화면은 그대로 있습니다."))
            }
            if !hasInput {
                Button { engine.addInput(InputConfig(kind: .telestrator, name: "Telestrator")) } label: { Label(L("입력으로 추가"), systemImage: "plus") }.cueKey(Theme.quickPlay)
                Text(L("발표자가 보여 주는 화면이 이 입력에 나옵니다.")).font(.caption).foregroundColor(.secondary)
            }
            Divider()
            Text(L("태블릿이나 터치스크린에서 여세요")).font(.system(size: 11, weight: .bold)).foregroundColor(.secondary)
            if !remoteOn {
                Text(L("원격 제어가 꺼져 있어 링크가 열리지 않습니다.")).font(.caption).foregroundColor(.orange)
                Button(L("원격 제어 켜기")) { WebFeature.telestrator.set(true); APIAccess.enableForLinks(); engine.applyRemoteControl(); refresh() }
            }
            if let qr { Image(nsImage: qr).interpolation(.none).resizable().frame(width: 180, height: 180).background(Color.white) }
            Text(link).font(.system(.caption, design: .monospaced)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            HStack {
                Button(L("복사")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link, forType: .string) }
                Button(L("새 링크")) { TelestratorRemote.newToken(); refresh() }.help(L("새 링크를 만들면 예전 링크는 더 이상 작동하지 않습니다"))
            }
            Divider()
            Toggle(L("AI 슬로 모션"), isOn: Binding(get: { ai }, set: { ai = $0; tele.aiChanged() })).disabled(!ReplayCaps.aiSupported)
            Text(ReplayCaps.aiSupported ? L("느린 재생을 부드럽게 하는 중간 프레임을 백그라운드에서 만듭니다. 방송이 바쁘면 기다립니다.") : L("이 맥에서는 AI 프레임을 만들 수 없어 프레임을 섞어 재생합니다."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    private var list: some View {
        List {
            ForEach(tele.fragments) { f in
                HStack(spacing: 10) {
                    TeleThumb(fragment: f)
                    VStack(alignment: .leading, spacing: 2) {
                        TeleName(name: f.name) { tele.rename(f.id, $0) }
                        state(f).font(.caption).foregroundColor(f.error == nil ? .secondary : .red)
                    }
                    if f.error != nil { Button(L("다시 시도")) { tele.retry(f.id) } }
                    Button { tele.askRemove(f) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help(L("삭제")).accessibilityLabel(L("삭제"))
                }
            }
            .onMove { from, to in
                var ids = tele.fragments.map(\.id); ids.move(fromOffsets: from, toOffset: to); tele.order(ids)
            }
        }
        .overlay {
            if tele.fragments.isEmpty {
                Text(!tele.loaded ? L("불러오는 중…") : L("영상을 여기로 끌어 놓거나, 발표자가 경기 중에 순간을 저장합니다."))
                    .multilineTextAlignment(.center).foregroundColor(.secondary).padding(40)
            }
        }
    }

    private func state(_ f: TeleFragment) -> Text {
        if let e = f.error { return Text(e) }
        let held = tele.held == f.id
        guard f.ready else { return Text(held ? L("방송이 먼저라 기다리는 중…") : L("만드는 중…")) }
        var s = String(format: "%.1f s", f.last - f.trimIn)
        if !f.marks.isEmpty { s += " · " + Lf("그림 %@개", "\(f.marks.count)") }
        if f.smooth { s += " · " + L("AI 슬로 모션 준비됨") } else if let p = tele.progress[f.id], p >= 0 { s += " · " + Lf("AI 슬로 모션 %@", "\(Int(p * 100))%") + (held ? " · " + L("방송이 먼저라 기다리는 중…") : "") }
        return Text(s)
    }

    private func add(_ u: URL) { tele.add(u, name: u.deletingPathExtension().lastPathComponent) }
    private func addFiles() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.movie]; p.allowsMultipleSelection = true
        if p.runModal() == .OK { p.urls.forEach(add) }
    }
}

/// The name is taken on Return or when the field is left, not on every key (a space at the end would be cut off).
private struct TeleName: View {
    let name: String
    let commit: (String) -> Void
    @ViewState private var text = ""
    @FocusState private var editing: Bool
    var body: some View {
        TextField("", text: $text).textFieldStyle(.plain).focused($editing).accessibilityLabel(L("이름"))
            .onAppear { text = name }
            .onChange(of: name) { _, n in text = n }
            .onChange(of: editing) { _, on in if !on { done() } }
            .onSubmit(done)
            .onDisappear(perform: done)
    }
    private func done() {
        let n = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { text = name } else if n != name { commit(n) }
    }
}

private struct TeleThumb: View {
    let fragment: TeleFragment
    @ViewState private var image: NSImage?
    var body: some View {
        ZStack { Color.black; if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) } }
            .frame(width: 96, height: 54).cornerRadius(4)
            .task(id: fragment.ready) {
                guard fragment.ready else { return }
                let u = Telestrator.files(fragment.id).thumb
                let d = await Task.detached { try? Data(contentsOf: u) }.value
                image = d.flatMap { NSImage(data: $0) }
            }
    }
}
