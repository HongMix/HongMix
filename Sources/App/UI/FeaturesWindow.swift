import SwiftUI
import AppKit

/// 3.0.1 File › Turn On Features… (⌘N) and Tools: one row per feature — [켜고 열기] / [열기] / [앞으로], off in the
/// "…" menu (asks first, locked while in use). Never changes the project, the program or an output.
struct FeaturesView: View {
    @ObservedObject private var center = FeatureCenter.shared
    @ViewState private var search = ""
    @ViewState private var askOff: Feature?
    @ViewState private var askExperimental: Feature?
    @ViewState private var flashID: String?
    @AppStorage(FeatureCenter.lockOnAirKey) private var lockOnAir = true
    /// Offscreen snapshots: no timer.
    var snapshot = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        let _ = center.tick
        VStack(spacing: 0) {
            header
            Divider()
            BarToolsPreview()
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14, pinnedViews: []) {
                    ForEach(Feature.Group.allCases) { g in
                        let rows = filtered(g)
                        if !rows.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(g.title).font(.system(size: 12, weight: .bold)).foregroundColor(.secondary)
                                    if g == .labs { ExperimentalBadge() }
                                }
                                .padding(.leading, 4)
                                VStack(spacing: 0) {
                                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, f in
                                        row(f)
                                        if i < rows.count - 1 { Divider().padding(.leading, 46) }
                                    }
                                }
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.08), lineWidth: 1))
                            }
                        }
                    }
                    if FeatureCenter.all.allSatisfy({ !matches($0) }) {
                        Text(L("찾는 기능이 없습니다")).foregroundColor(.secondary).frame(maxWidth: .infinity).padding(30)
                    }
                }
                .padding(14)
            }
            Divider()
            footer
        }
        .frame(minWidth: 640, idealWidth: 720, minHeight: 420, idealHeight: 680)
        .background(OpenWindowCapture())
        .onReceive(timer) { _ in if !snapshot { center.tick += 1 } }
        .alert(Lf("%@을(를) 끄시겠어요?", askOff?.title ?? ""), isPresented: Binding(get: { askOff != nil }, set: { if !$0 { askOff = nil } })) {
            Button(L("끄기"), role: .destructive) { if let f = askOff { center.turnOff(f) }; askOff = nil }
            Button(L("취소"), role: .cancel) { askOff = nil }
        } message: {
            Text(L("송출·녹화와 프로젝트는 그대로입니다. 설정에서 다시 켤 수 있습니다."))
        }
        .alert(L("실험적 기능입니다"), isPresented: Binding(get: { askExperimental != nil }, set: { if !$0 { askExperimental = nil } })) {
            Button(L("지금 켜기")) {
                if let f = askExperimental { center.markExperimentalConfirmed(f); turnOnAndOpen(f) }
                askExperimental = nil
            }
            Button(L("취소"), role: .cancel) { askExperimental = nil }
        } message: {
            Text(L("방송 전에 시험해 보세요."))
        }
    }

    // MARK: parts

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundColor(.secondary)
            TextField(L("기능 찾기"), text: $search).textFieldStyle(.plain).font(.system(size: 13))
                .frame(minWidth: 160)
            Spacer(minLength: 8)
            AirBadge()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Toggle(L("송출·녹화 중에는 끄기 전부 잠금"), isOn: $lockOnAir).toggleStyle(.checkbox)
            Spacer(minLength: 8)
            Text(L("켜기와 열기는 송출 중에도 됩니다. 프로젝트는 바뀌지 않습니다."))
                .font(.system(size: 11)).foregroundColor(.secondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    private func row(_ f: Feature) -> some View {
        let on = center.isOn(f)
        let lock = on && f.kind.canTurnOff ? center.offLock(f) : nil      // tool windows have no off: no lock either
        let busy = center.inUse(f)
        return HStack(spacing: 10) {
            Image(systemName: f.icon).font(.system(size: 15)).frame(width: 26)
                .foregroundColor(on ? .accentColor : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(f.title).font(.system(size: 13, weight: .semibold)).fixedSize()
                    if f.experimental { ExperimentalBadge() }
                    if flashID == f.id { Text(L("켜짐")).font(.system(size: 10, weight: .bold)).foregroundColor(.green) }
                }
                HStack(spacing: 5) {
                    Circle().fill(on ? (busy != nil ? Color.red : Color.green) : Color.gray.opacity(0.6)).frame(width: 6, height: 6)
                    Text(center.status(f)).foregroundColor(busy != nil ? .red : .secondary)
                    if !f.caption.isEmpty { Text("· " + f.caption).foregroundColor(.secondary.opacity(0.8)) }
                }
                .font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
                if f.id == "replay" { ReplayLoadLine() }
                if f.module != nil, on || f.kind.isTool {
                    Toggle(L("메인 창 아래에 붙이기"), isOn: Binding(get: { center.moduleAttached(f) },
                                                                 set: { center.setModuleAttached(f, $0) }))
                        .toggleStyle(.checkbox).font(.system(size: 11))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let lock { Image(systemName: "lock.fill").foregroundColor(.orange).help(lock) }
            if let w = f.window, f.kind.isTool || on { BarPinButton(windowID: w) }
            mainButton(f, on: on)
            moreMenu(f, on: on, lock: lock)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func mainButton(_ f: Feature, on: Bool) -> some View {
        let hasWindow = center.hasWindow(f)
        if !on {
            Button(hasWindow ? L("켜고 열기") : L("지금 켜기")) { requestOn(f) }
                .buttonStyle(.borderedProminent).controlSize(.small).fixedSize()
        } else if hasWindow {
            Button(center.isWindowOpen(f) ? L("앞으로") : L("열기")) { center.open(f) }
                .controlSize(.small).fixedSize()
        } else {
            Text(L("켜짐")).font(.system(size: 11, weight: .semibold)).foregroundColor(.green).frame(minWidth: 44)
        }
    }

    private func moreMenu(_ f: Feature, on: Bool, lock: String?) -> some View {
        Menu {
            if on, f.kind.canTurnOff {
                if let lock {
                    Button("🔒 " + lock) {}.disabled(true)
                } else {
                    Button(L("끄기…"), role: .destructive) { askOff = f }
                }
            } else if f.kind.isTool {
                Text(L("도구 창은 따로 끄지 않습니다 (창만 닫기)"))
            }
            if center.isWindowOpen(f), let w = f.window {
                Button(L("창 닫기")) {
                    NSApp.windows.first { ($0.identifier?.rawValue ?? "").hasPrefix(w) && $0.isVisible }?.performClose(nil)
                    center.tick += 1
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help(L("더 보기 (끄기)"))
    }

    // MARK: actions

    private func requestOn(_ f: Feature) {
        if f.experimental, !center.experimentalConfirmed(f) { askExperimental = f; return }
        turnOnAndOpen(f)
    }

    private func turnOnAndOpen(_ f: Feature) {
        center.turnOn(f)
        if !center.open(f) {
            flashID = f.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if flashID == f.id { flashID = nil } }
        }
    }

    private func matches(_ f: Feature) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        return f.title.lowercased().contains(q) || f.caption.lowercased().contains(q) || f.id.contains(q)
            || f.group.title.lowercased().contains(q)
    }

    private func filtered(_ g: Feature.Group) -> [Feature] { FeatureCenter.all.filter { $0.group == g && matches($0) } }
}

extension Feature.Kind {
    var isTool: Bool { if case .tool = self { return true }; return false }
    var canTurnOff: Bool { !isTool }
}

struct ExperimentalBadge: View {
    var body: some View {
        Text(L("실험적")).font(.system(size: 9, weight: .heavy)).foregroundColor(.black)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Color.yellow, in: RoundedRectangle(cornerRadius: 3))
            .fixedSize()
    }
}

/// Top right: what is on air right now (recording / streaming / nothing).
private struct AirBadge: View {
    var body: some View {
        let outs = ProjectIO.engineRef?.outputs.filter(\.running) ?? []
        let rec = outs.contains { $0.config.kind == .record }
        let str = outs.contains { $0.config.kind == .stream }
        HStack(spacing: 6) {
            if rec { pill(L("녹화 중"), .red) }
            if str { pill(L("송출 중"), .red) }
            if !rec && !str { pill(outs.isEmpty ? L("출력 없음") : Lf("출력 %@개", "\(outs.count)"), outs.isEmpty ? .gray : .orange) }
        }
    }
    private func pill(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(t).font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(c.opacity(0.18)))
        .fixedSize()
    }
}
