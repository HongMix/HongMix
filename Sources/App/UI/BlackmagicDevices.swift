import SwiftUI

/// What the Videohub and HyperDeck lists share: a name, an address, on/off, the link status.
protocol BlackmagicDevice: ObservableObject, Identifiable {
    var name: String { get set }
    var host: String { get set }
    var enabled: Bool { get set }
    var displayName: String { get }
    var number: Int { get }
    var status: TextLink.Status { get }
    /// Connects when it is on (and the feature is on) and has an address.
    func start()
}
extension VideohubDevice: BlackmagicDevice {}
extension HyperDeckDevice: BlackmagicDevice {}

extension TextLink.Status {
    var color: Color {
        switch self {
        case .off: .gray
        case .connecting: .orange
        case .connected: .green
        case .failed: .red
        }
    }
    var label: String {
        switch self {
        case .off: L("꺼짐")
        case .connecting: L("연결 중…")
        case .connected: L("연결됨")
        case .failed(let why): Lf("연결 안 됨: %@", why)
        }
    }
}

/// A tab in a window's device bar: the status dot and the name.
struct DeviceTab<D: BlackmagicDevice>: View {
    @ObservedObject var device: D
    var chosen: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle().fill(device.enabled ? device.status.color : .gray).frame(width: 7, height: 7)
                Text(device.displayName).font(.system(size: 12, weight: chosen ? .semibold : .regular)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 24)
            .background(Capsule().fill(chosen ? Theme.accent.opacity(0.25) : Color.secondary.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .help("\(device.displayName) · \(device.host.isEmpty ? L("주소 없음") : device.host) · \(device.status.label)")
    }
}

/// The chosen device's name (empty = "HyperDeck 2" / "Videohub 2").
struct DeviceNameField<D: BlackmagicDevice>: View {
    @ObservedObject var device: D
    var body: some View {
        HStack(spacing: 6) {
            Text(L("이름")).foregroundColor(.secondary).fixedSize()
            TextField(device.displayName, text: $device.name).textFieldStyle(.roundedBorder).frame(width: 150)
        }
        .font(.system(size: 12))
    }
}

/// Settings › Blackmagic: every Videohub and HyperDeck, each with its own name, address and switch.
struct BlackmagicSettings: View {
    @ObservedObject private var hubs = VideohubEngine.shared
    @ObservedObject private var decks = HyperDeckEngine.shared
    @AppStorage(VideohubEngine.enabledKey) private var videohubOn = false
    @AppStorage(HyperDeckEngine.enabledKey) private var hyperdeckOn = false

    var body: some View {
        Form {
            Section {
                Toggle(L("Videohub 라우터 사용"), isOn: $videohubOn)
                    .onChange(of: videohubOn) { _, on in on ? hubs.start() : hubs.disconnect() }
                ForEach(hubs.devices) { d in
                    DeviceRow(device: d, kind: "Videohub", canRemove: hubs.devices.count > 1) { hubs.remove(d) }
                }
                Button { hubs.add() } label: { Label(L("Videohub 추가"), systemImage: "plus") }
            } header: {
                Text("Videohub")
            } footer: {
                Text(L("IP만 다르면 몇 대든 연결됩니다 (포트 9990). 라우팅은 도구 › Videohub 창에서 합니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
            Section {
                Toggle(L("HyperDeck 사용"), isOn: $hyperdeckOn)
                    .onChange(of: hyperdeckOn) { _, on in on ? decks.start() : decks.disconnect() }
                ForEach(decks.devices) { d in
                    DeviceRow(device: d, kind: "HyperDeck", canRemove: decks.devices.count > 1) { decks.remove(d) }
                }
                HStack {
                    Button { decks.add() } label: { Label(L("HyperDeck 추가"), systemImage: "plus") }
                    Spacer()
                    Button { decks.recordAll() } label: { Label(L("전체 녹화"), systemImage: "record.circle") }
                        .help(L("연결된 모든 HyperDeck 녹화 시작 (HyperDeckRecordAll)"))
                    Button { ShowLock.run(L("전체 정지")) { decks.stopAll() } } label: { Label(L("전체 정지"), systemImage: "stop.fill") }
                        .help(L("연결된 모든 HyperDeck 정지 (HyperDeckStopAll)"))
                }
                .disabled(!hyperdeckOn)
            } header: {
                Text("HyperDeck")
            } footer: {
                Text(L("IP만 다르면 몇 대든 연결됩니다 (포트 9993). 입력 연결·클립은 도구 › HyperDeck 창에서, 재생 버튼은 연결된 입력 타일에 나옵니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// One line: status, number, name, address, on/off, remove.
private struct DeviceRow<D: BlackmagicDevice>: View {
    @ObservedObject var device: D
    var kind: String
    var canRemove: Bool
    var remove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(device.enabled ? device.status.color : .gray).frame(width: 8, height: 8)
                .help(device.status.label)
            Text("\(kind) \(device.number)").font(.system(size: 11)).foregroundColor(.secondary).frame(width: 82, alignment: .leading)
            TextField(L("이름"), text: $device.name, prompt: Text("\(kind) \(device.number)"))
                .textFieldStyle(.roundedBorder).labelsHidden().frame(minWidth: 110)
            TextField(L("IP 주소"), text: $device.host, prompt: Text(L("IP 주소")))
                .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 140)
                .font(.system(size: 12, design: .monospaced))
                .onSubmit { device.start() }
            Toggle("", isOn: $device.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                .help(L("끄면 연결하지 않습니다 (목록에는 남음)"))
            Button(role: .destructive, action: remove) { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless).disabled(!canRemove)
                .help(canRemove ? L("목록에서 빼기") : L("첫 장비는 뺄 수 없습니다"))
        }
    }
}
