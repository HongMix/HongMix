import SwiftUI

/// Tools › Scripts: named scripts in the vMix Web Scripting format (one API query per line, Sleep <ms>).
/// Started with ScriptStart (Value = name) from a shortcut, MIDI, Companion, a trigger or the API.
struct ScriptsWindow: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var manager = ScriptManager.shared
    @ViewState private var chosen: UUID? = nil
    @ViewState private var error: String? = nil

    private var index: Int? { manager.items.firstIndex { $0.id == chosen } ?? (manager.items.isEmpty ? nil : 0) }

    var body: some View {
        HStack(spacing: 0) {
            list.frame(width: 230)
            Divider()
            if let i = index { editor(i) } else { empty }
        }
        .frame(minWidth: 760, minHeight: 460)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(selection: Binding(get: { index.map { manager.items[$0].id } }, set: { chosen = $0; error = nil })) {
                ForEach(manager.items) { s in
                    HStack(spacing: 6) {
                        Circle().fill(manager.running[s.id] != nil ? Theme.live : Color.clear).frame(width: 7, height: 7)
                        Text(s.name.isEmpty ? L("이름 없음") : s.name).lineLimit(1)
                        Spacer(minLength: 0)
                        runButton(s)
                    }
                    .tag(s.id)
                    .contextMenu {
                        Button(L("복제")) { var c = s; c.id = UUID(); c.name += " 2"; manager.items.append(c); chosen = c.id }
                        Button(L("삭제"), role: .destructive) { delete(s) }
                    }
                }
            }
            Divider()
            HStack {
                Button { add() } label: { Label(L("스크립트 추가"), systemImage: "plus") }.buttonStyle(.borderless)
                Spacer()
                if !manager.running.isEmpty {
                    Button(L("모두 중지")) { manager.stopAll() }.buttonStyle(.borderless)
                }
            }
            .padding(8)
        }
    }

    /// An empty script goes at once; one with text asks (it cannot be brought back).
    private func delete(_ s: UserScript) {
        let go = { manager.stop(s.id); manager.items.removeAll { $0.id == s.id } }
        guard UIRules.holdsWork(text: s.text) else { go(); return }
        LossConfirm.ask(Lf("스크립트 '%@'을(를) 삭제할까요?", s.name.isEmpty ? L("이름 없음") : s.name),
                        manager.running[s.id] != nil ? L("실행 중인 스크립트가 멈추고 내용이 지워집니다. 되돌릴 수 없습니다.")
                                                     : L("내용이 지워지고 되돌릴 수 없습니다."), L("삭제"), go: go)
    }

    private func runButton(_ s: UserScript) -> some View {
        let on = manager.running[s.id] != nil
        return Button {
            if on { manager.stop(s.id) } else { error = manager.start(s, engine: engine) }
        } label: { Image(systemName: on ? "stop.fill" : "play.fill").font(.system(size: 10)) }
            .buttonStyle(.borderless)
            .help(on ? L("중지") : L("실행"))
    }

    private func editor(_ i: Int) -> some View {
        let s = $manager.items.row(i)      // by id: the cursor may still be in a deleted script
        let parsed = ScriptLogic.parse(s.wrappedValue.text)
        let line = manager.running[s.wrappedValue.id]
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField(L("이름"), text: s.name).textFieldStyle(.roundedBorder).font(.system(size: 15, weight: .semibold))
                if let line { Text(line > 0 ? Lf("%@행 실행 중", "\(line)") : L("실행 중")).font(.caption).foregroundColor(Theme.live) }
                runButton(s.wrappedValue).controlSize(.large)
            }
            TextEditor(text: s.text)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.35)))
            if let error { Text(error).font(.caption).foregroundColor(.red) }
            ForEach(parsed.errors.prefix(4), id: \.line) { e in
                Text(Lf("%@행: %@", "\(e.line)", e.message)).font(.caption).foregroundColor(.orange)
            }
            Text(L("한 줄에 API 함수 하나 (Function=Cut&Input=1), 기다리기는 Sleep 1000 (밀리초). ' // # 로 시작하는 줄은 메모. 단축키·MIDI·Companion·트리거에서 ScriptStart (Value = 이름)로 시작합니다."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Text(L("아직 스크립트가 없습니다")).font(.headline)
            Button(L("스크립트 추가")) { add() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func add() {
        let s = UserScript(name: Lf("스크립트 %@", "\(manager.items.count + 1)"),
                           text: "' " + L("예") + "\nFunction=OverlayInput1In&Input=1\nSleep 3000\nFunction=OverlayInput1Out\n")
        manager.items.append(s)
        chosen = s.id
    }
}
