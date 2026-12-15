import SwiftUI
import AppKit

/// Pre-show check › Network: "HongMix 버전" row and, when GitHub has a newer release, a quiet banner.
/// Never a popup; installing is the operator's choice after the show.
struct UpdateCheckSection: View {
    @ObservedObject var upd = UpdateCheck.shared
    @ViewState private var showNotes = false

    var body: some View {
        let cur = UpdateCheck.current
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle().fill(dot).frame(width: 8, height: 8).frame(width: 16)
                    Text(L("HongMix 버전"))
                }
                .frame(width: 190, alignment: .leading)
                Text(valueText(cur)).foregroundColor(valueColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 12))
            .padding(.vertical, 5)
            if case let .newer(v, u) = upd.shown {
                if v != upd.dismissed { banner(version: v, url: u) }
                HStack(spacing: 6) {
                    Text(L("GitHub에서 최신 버전 번호만 확인합니다. 서버나 계정은 필요 없습니다."))
                    Toggle(L("이 버전 알림 끄기"), isOn: Binding(get: { upd.dismissed == v },
                                                         set: { upd.setDismissed($0, version: v) }))
                        .toggleStyle(.checkbox)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 10)).foregroundColor(.secondary)
            }
        }
    }

    private enum Kind { case ok, newer, gray }
    private var kind: Kind {
        guard UpdateCheck.enabled, UpdateCheck.outsideNetworkAllowed || upd.forced != nil else { return .gray }
        switch upd.shown {
        case .upToDate: return .ok
        case .newer: return .newer
        default: return .gray
        }
    }
    private var dot: Color { kind == .ok ? .green : kind == .newer ? .yellow : .gray }
    private var valueColor: Color { kind == .newer ? .yellow : kind == .ok ? .primary : .secondary }

    private func valueText(_ cur: String) -> String {
        if !UpdateCheck.enabled { return L("업데이트 확인 꺼짐") }
        if !UpdateCheck.outsideNetworkAllowed && upd.forced == nil { return Lf("%@ · 외부 연결 꺼짐 (확인 안 함)", cur) }
        switch upd.shown {
        case .upToDate: return Lf("%@ · 최신입니다", cur)
        case let .newer(v, _): return Lf("%@ 사용 중 · 최신 %@", cur, v)
        case .checking: return Lf("%@ · 확인 중…", cur)
        case .unknown: return Lf("%@ · 잠시 뒤 확인", cur)
        case .failed: return Lf("%@ · 확인 못 함 (방송에는 영향 없음)", cur)
        case .offline: return Lf("%@ · 인터넷에 연결되어 있지 않아 업데이트를 확인할 수 없습니다", cur)
        }
    }

    private func banner(version: String, url: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
            VStack(alignment: .leading, spacing: 3) {
                Text(Lf("새 버전 %@이 나왔습니다", version)).font(.system(size: 13, weight: .semibold))
                Text(L("업데이트를 권장합니다. 지금 버전도 그대로 쓸 수 있습니다. 방송이 끝난 뒤 설치하세요."))
                    .font(.system(size: 11)).foregroundColor(.yellow)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(L("변경 내용")) {
                if upd.notes.isEmpty { open(url) } else { showNotes = true }
            }
            .popover(isPresented: Binding(get: { showNotes }, set: { showNotes = $0 }), arrowEdge: .bottom) {
                ScrollView {
                    Text(upd.notes).font(.system(size: 11)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                .frame(width: 460, height: 320)
            }
            Button(L("다운로드 페이지 열기")) { open(url) }.buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.yellow.opacity(0.16)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.yellow.opacity(0.45), lineWidth: 1))
    }

    private func open(_ s: String) {
        NSWorkspace.shared.open(URL(string: s) ?? URL(string: UpdateCheck.fallbackPage)!)
    }
}

/// Settings › About: one small line when a newer version is known (hidden while recording/streaming).
struct AboutUpdateHint: View {
    @ObservedObject var upd = UpdateCheck.shared

    var body: some View {
        if UpdateCheck.enabled, let n = upd.newerNotDismissed, !UpdateNotice.onAir {
            HStack(spacing: 6) {
                Circle().fill(Color.yellow).frame(width: 7, height: 7)
                Text(Lf("새 버전 %@이 나왔습니다", n.version)).foregroundColor(.secondary)
                Button(L("다운로드 페이지 열기")) {
                    NSWorkspace.shared.open(URL(string: n.url) ?? URL(string: UpdateCheck.fallbackPage)!)
                }
                .buttonStyle(.link)
            }
            .font(.caption)
        } else if UpdateCheck.enabled, UpdateCheck.outsideNetworkAllowed, upd.shown == .offline {
            // 2.9.5: no internet: say so (it checks again by itself when the connection is back)
            HStack(spacing: 6) {
                Image(systemName: "wifi.slash").foregroundColor(.orange)
                Text(L("인터넷에 연결되어 있지 않아 업데이트를 확인할 수 없습니다")).foregroundColor(.secondary)
            }
            .font(.caption)
        }
    }
}

/// Top bar, next to the format: "Update available · 3.1.0" when GitHub has a newer version.
/// Option (Settings › General › Updates), off by default. Hidden while recording/streaming and for a
/// version turned off. Click: release page or "don't remind me"; it never downloads or installs.
struct TopBarUpdateBadge: View {
    @ObservedObject var upd = UpdateCheck.shared
    @AppStorage(UpdateNotice.badgeKey) private var on = false
    @ViewState private var showMenu = false

    var body: some View {
        if on, UpdateCheck.enabled, let n = upd.newerNotDismissed, !UpdateNotice.onAir {
            Button { showMenu = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.circle.fill")
                    Text(Lf("업데이트 있음 · %@", n.version))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.black)
                .padding(.horizontal, 8).frame(height: 20)
                .background(Color.yellow, in: Capsule())
            }
            .buttonStyle(.plain)
            .help(Lf("새 버전 %@이 나왔습니다", n.version))
            .popover(isPresented: $showMenu, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(Lf("새 버전 %@이 나왔습니다", n.version)).font(.system(size: 13, weight: .semibold))
                    Text(L("업데이트를 권장합니다. 지금 버전도 그대로 쓸 수 있습니다. 방송이 끝난 뒤 설치하세요."))
                        .font(.system(size: 11)).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(L("이 버전 알림 끄기")) { upd.setDismissed(true, version: n.version); showMenu = false }
                        Spacer()
                        Button(L("다운로드 페이지 열기")) {
                            NSWorkspace.shared.open(URL(string: n.url) ?? URL(string: UpdateCheck.fallbackPage)!)
                            showMenu = false
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(14).frame(width: 340)
            }
        }
    }
}

enum UpdateNotice {
    /// Settings › General › Updates: the top-bar badge (off by default).
    static let badgeKey = "updateBadgeInTopBar"

    /// Recording or streaming right now (no update UI and no request outside the pre-show check).
    static var onAir: Bool {
        guard let e = ProjectIO.engineRef else { return false }
        return e.outputs.contains { $0.running && ($0.config.kind == .record || $0.config.kind == .stream) }
    }
}
