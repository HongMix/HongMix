import SwiftUI
import AppKit

/// Settings → 단축키: vMix-style shortcut list. "키 입력" captures the next key press.
struct ShortcutsEditor: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var manager = ShortcutManager.shared
    @ViewState private var recordingID: UUID? = nil
    @AppStorage(WindowKeys.toolKeysFirstKey) private var toolKeysFirst = WindowKeys.toolKeysFirstDefault

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("키(조합)에 HongMix 함수를 지정합니다. 입력란·웹페이지에 타이핑 중일 때는 동작하지 않습니다. 기본 단축키(Space=Cut, Return=Quick Play, 1~9=Preview, ⌘1~9=Cut)보다 우선합니다."))
                .font(.caption).foregroundColor(.secondary)
            List {
                if manager.items.isEmpty {
                    Text(L("아직 단축키가 없습니다. 아래 ‘단축키 추가’를 누른 뒤 키를 누르세요."))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 80)
                }
                ForEach($manager.items) { $sc in
                  VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Button(recordingID == sc.id ? L("키를 누르세요…") : sc.label) { record(sc.id) }
                            .frame(width: 130)
                            .foregroundColor(recordingID == sc.id ? .orange : .primary)
                        Picker("", selection: $sc.function) {
                            ForEach(functionChoices(sc.function), id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 210)
                        Picker("", selection: $sc.input) {
                            Text(L("입력 없음")).tag("")
                            ForEach(engine.inputs) { i in
                                Text("\(engine.number(of: i)). \(i.name)").tag(i.id.uuidString)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 200)
                        TextField(L("값"), text: $sc.value).textFieldStyle(.roundedBorder).frame(width: 120)
                        if engine.me2 != nil || !sc.mix.isEmpty {
                            Picker("", selection: $sc.mix) {
                                Text("ME 1").tag("")
                                Text("ME 2").tag("1")
                                Text(L("둘 다")).tag("0,1")
                            }
                            .labelsHidden()
                            .frame(width: 80)
                            .help(L("이 단축키가 작동할 ME. '둘 다'는 오버레이 함수용입니다."))
                        }
                        Spacer()
                        Button(role: .destructive) { manager.items.removeAll { $0.id == sc.id } } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    sharedKeyNote(sc)
                  }
                }
            }
            Toggle(L("앞에 있는 도구 창의 키가 먼저"), isOn: $toolKeysFirst)
                .toggleStyle(.checkbox)
                .help(L("켜면 Replay · PTZ · Camera Control · Teleprompter · Audio Player · Virtual PTZ 창이 앞에 있을 때 그 창이 쓰는 키는 창이 받고, 같은 키의 단축키는 작동하지 않습니다. 끄면 단축키가 먼저입니다."))
            HStack {
                Button(L("단축키 추가")) {
                    let sc = UserShortcut(key: "", function: "Cut")
                    manager.items.append(sc)
                    record(sc.id)
                }
                Button(L("기본 세트 추가 (F1~F4 오버레이, F5 녹화, F6 송출, F12 FTB)")) { addDefaults() }
                Spacer()
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .onDisappear { manager.capture = nil }
    }

    /// Orange note under a shortcut whose key a tool window uses itself: which of the two gets it there.
    @ViewBuilder private func sharedKeyNote(_ sc: UserShortcut) -> some View {
        let windows = WindowKeys.shared(sc.key, command: sc.command, shift: sc.shift, option: sc.option, control: sc.control,
                                       deskFKeys: ShortcutManager.titleDeskFKeys)
        let windowWins = windows.filter { WindowKeys.windowFirst(sc.key, window: $0, first: toolKeysFirst) }
        let shortcutWins = windows.filter { !windowWins.contains($0) }
        if !windowWins.isEmpty { note(Lf("%@ 창에서는 창의 키가 먼저라 이 단축키가 작동하지 않습니다.", names(windowWins))) }
        if !shortcutWins.isEmpty { note(Lf("%@ 창의 같은 키를 이 단축키가 가립니다.", names(shortcutWins))) }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
    }

    private func names(_ windows: [String]) -> String {
        let n = ["videocue": "Video Cue", "multilayouts": "MultiLayouts", "replay": "Replay", "ptz": "PTZ",
                 "ccu": "Camera Control", "prompter": "Teleprompter",
                 "audioplayer": "Audio Player", "virtualptz": "Virtual PTZ", "titledesk": L("H 타이틀 데스크"),
                 "clipstudio": "Clip Studio"]
        return windows.compactMap { n[$0] }.joined(separator: ", ")
    }

    private func functionChoices(_ current: String) -> [String] {
        var l = ShortcutManager.commonFunctions
        if !current.isEmpty && !l.contains(current) { l.insert(current, at: 0) }
        return l
    }

    private func record(_ id: UUID) {
        recordingID = id
        manager.capture = { ev in
            let f = ev.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if let i = manager.items.firstIndex(where: { $0.id == id }) {
                manager.items[i].key = ShortcutManager.keyName(ev)
                manager.items[i].command = f.contains(.command)
                manager.items[i].shift = f.contains(.shift)
                manager.items[i].option = f.contains(.option)
                manager.items[i].control = f.contains(.control)
            }
            manager.capture = nil
            recordingID = nil
        }
    }

    private func addDefaults() {
        let d: [UserShortcut] = [
            UserShortcut(key: "F1", function: "OverlayInput1"), UserShortcut(key: "F2", function: "OverlayInput2"),
            UserShortcut(key: "F3", function: "OverlayInput3"), UserShortcut(key: "F4", function: "OverlayInput4"),
            UserShortcut(key: "F5", function: "StartStopRecording"), UserShortcut(key: "F6", function: "StartStopStreaming"),
            UserShortcut(key: "F12", function: "FadeToBlack"),
        ]
        for s in d where !manager.items.contains(where: { $0.key == s.key && !$0.command && !$0.shift }) {
            manager.items.append(s)
        }
    }
}
