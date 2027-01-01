import SwiftUI
import AppKit

/// Pre-show check › Network: "HongMix 버전" row. The notice itself is UpdateBanner, at the top of the window.
/// Never a popup; installing is the operator's choice after the show.
struct UpdateCheckSection: View {
    @ObservedObject var upd = UpdateCheck.shared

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
            if case let .newer(v, _) = upd.shown {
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
}

/// Top of the pre-show check: "New version X is available" and everything "Update Now" does after that
/// (UpdateInstaller), one bar in place of the other.
struct UpdateBanner: View {
    @ObservedObject var upd = UpdateCheck.shared
    @ObservedObject var ins = UpdateInstaller.shared
    @ViewState private var showNotes = false

    private enum Tone { case yellow, green, red
        var color: Color { self == .yellow ? .yellow : self == .green ? .green : .red }
        var small: Color { self == .red ? Color(red: 1, green: 0.62, blue: 0.62) : color }
    }

    var body: some View {
        let phase = ins.forced?.phase ?? ins.phase
        if let r = ins.forced?.result ?? ins.result, phase == .idle {
            // 3.0.8: a still newer version shows too ("Updated to x" used to hide it until it was closed); not the one just taken back
            VStack(spacing: 0) {
                if ins.forced == nil, let n = offered, !(r.revert && n.version == r.from) { offer(n) }
                done(r)
            }
        } else {
            switch phase {
            case let .downloading(n, total):
                let part = total > 0 ? min(1, Double(n) / Double(total)) : 0
                bar(.yellow, "arrow.down", Lf("받는 중 · %@", "\(Int(part * 100))%"), "\(Self.mb(n, unit: false)) / \(Self.mb(total))", progress: part) {
                    Button(L("취소")) { ins.cancel() }.fixedSize()
                }
            case .checking:
                bar(.yellow, "checkmark.shield", L("파일 검사 중"), L("잠시만 기다리세요")) { ProgressView().controlSize(.small) }
            case let .quitting(v):
                bar(.yellow, "arrow.triangle.2.circlepath", Lf("%@ 설치 준비가 끝났습니다", v), L("HongMix를 끄는 중…")) { EmptyView() }
            case let .ready(v):
                if !ins.later { ready(v) }
            case let .failed(f): failed(f)
            case .idle:
                if let n = offered { offer(n) }
            }
        }
    }

    private var offered: (version: String, url: String)? {
        UpdateCheck.enabled && (UpdateCheck.outsideNetworkAllowed || upd.forced != nil) ? upd.newerNotDismissed : nil
    }

    @ViewBuilder private func offer(_ n: (version: String, url: String)) -> some View {
        if upd.autoSize > 0 || ins.forced != nil {
            Ticker(every: 1) { _ in
                if let l = live { onAir(l, L("지금 업데이트")) } else {
                    bar(.yellow, "arrow.up", UpdateNotice.say("새 버전 %@이 나왔습니다", n.version), Lf("%@ · 받는 동안 그대로 쓸 수 있습니다", Self.mb(max(upd.autoSize, ins.forced == nil ? 0 : 201_000_000)))) {
                        notesButton(n.version, n.url)
                        Button(L("지금 업데이트")) { ins.start() }.buttonStyle(.borderedProminent).fixedSize()
                        close(L("이 버전 알림 끄기")) { upd.setDismissed(true, version: n.version) }
                    }
                }
            }
        } else {      // this release has no file for it: by hand, as before
            bar(.yellow, "arrow.up", UpdateNotice.say("새 버전 %@이 나왔습니다", n.version), L("업데이트를 권장합니다. 지금 버전도 그대로 쓸 수 있습니다. 방송이 끝난 뒤 설치하세요.")) {
                notesButton(n.version, n.url)
                Button(L("다운로드 페이지 열기")) { open(n.url) }.buttonStyle(.borderedProminent).fixedSize()
                close(L("이 버전 알림 끄기")) { upd.setDismissed(true, version: n.version) }
            }
        }
    }

    private func ready(_ v: String) -> some View {
        Ticker(every: 1) { _ in
            if let l = live { onAir(l, L("설치하고 다시 켜기")) } else {
                bar(.yellow, "checkmark", Lf("%@ 설치 준비가 끝났습니다", v), L("HongMix가 꺼졌다가 다시 켜집니다. 지금 작업은 저장됩니다.")) {
                    Button(L("나중에")) { ins.later = true }.fixedSize()
                    Button(L("설치하고 다시 켜기")) { ins.install() }.buttonStyle(.borderedProminent).fixedSize()
                }
            }
        }
    }

    private func onAir(_ live: String, _ button: String) -> some View {
        bar(.red, "record.circle", L("방송이 끝난 뒤 업데이트하세요"), L("녹화나 송출 중에는 받거나 설치하지 않습니다"), badge: live) {
            Button(button) {}.disabled(true).fixedSize()
        }
    }

    private func done(_ r: UpdateState) -> some View {
        bar(.green, "checkmark", r.revert ? UpdateNotice.say("%@으로 되돌렸습니다", r.to) : UpdateNotice.say("%@으로 업데이트했습니다", r.to),
            r.revert ? L("설정은 그대로입니다") : L("문제가 있으면 이전 버전으로 되돌릴 수 있습니다")) {
            if !r.revert {
                notesButton(r.to, "https://github.com/HongMix/HongMix/releases/tag/v\(r.to)")
                if let p = ins.forced != nil ? r.from : ins.previous {
                    Ticker(every: 1) { _ in Button(UpdateNotice.say("%@으로 되돌리기", p)) { ins.goBack() }.disabled(live != nil).fixedSize() }
                }
            }
            close(L("닫기")) { ins.closeResult() }
        }
    }

    private func failed(_ f: UpdateInstaller.Failure) -> some View {
        bar(.red, "exclamationmark", L("업데이트하지 못했습니다"), Self.why(f)) {
            Button(L("다운로드 페이지 열기")) { open(upd.newerNotDismissed?.url ?? UpdateCheck.fallbackPage) }.fixedSize()
            if upd.autoSize > 0 && upd.newerNotDismissed != nil || ins.forced != nil {
                Ticker(every: 1) { _ in Button(L("다시 시도")) { ins.start() }.disabled(live != nil).fixedSize() }
            }
            close(L("닫기")) { ins.closeFailure() }
        }
    }

    static func why(_ f: UpdateInstaller.Failure) -> String {
        let cur = UpdateCheck.current
        switch f {
        case .network: return UpdateNotice.say("%@을 그대로 씁니다. 받는 중에 연결이 끊겼습니다.", cur)
        case .manifest, .file: return UpdateNotice.say("%@을 그대로 씁니다. 받은 파일이 올바르지 않아 지웠습니다.", cur)
        case .space: return UpdateNotice.say("%@을 그대로 씁니다. 디스크 공간이 부족합니다.", cur)
        case .place: return L("이 위치의 HongMix는 바꿀 권한이 없습니다. PKG로 직접 설치하세요.")
        case .copy: return UpdateNotice.say("%@을 그대로 씁니다. 새 버전을 준비하지 못했습니다.", cur)
        case .onAir: return L("녹화나 송출이 시작되어 멈췄습니다. 방송이 끝난 뒤 다시 하세요.")
        case .update(.quit): return UpdateNotice.say("%@을 그대로 씁니다. HongMix가 제때 꺼지지 않았습니다.", cur)
        case .update(.replace): return UpdateNotice.say("%@을 그대로 씁니다. 시스템 설정 › 개인정보 보호 및 보안 › 앱 관리에서 HongMix를 허용하고 다시 하세요.", cur)
        case .update: return UpdateNotice.say("새 버전이 켜지지 않아 %@으로 되돌렸습니다.", cur)
        }
    }

    // MARK: parts

    private var live: String? { ins.forced != nil ? ins.forced?.live : UpdateInstaller.live }

    static func mb(_ n: Int64, unit: Bool = true) -> String { "\(Int((Double(n) / 1_000_000).rounded()))" + (unit ? " MB" : "") }

    private func bar<B: View>(_ tone: Tone, _ icon: String, _ title: String, _ small: String, badge: String? = nil, progress: Double? = nil,
                              @ViewBuilder _ buttons: () -> B) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 18, weight: .bold)).foregroundColor(.white).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    if let badge {
                        Text(badge).font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                            .padding(.horizontal, 6).padding(.vertical, 1).background(Color.red, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                Text(small).font(.system(size: 11)).foregroundColor(tone.small).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                if let progress { ProgressView(value: progress).tint(.yellow) }
            }
            Spacer(minLength: 8)
            buttons()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(tone.color.opacity(0.16))
        .overlay(Rectangle().fill(tone.color.opacity(0.45)).frame(height: 1), alignment: .bottom)
    }

    private func close(_ what: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundColor(.secondary).help(what).accessibilityLabel(what)
    }

    private func notesButton(_ version: String, _ url: String) -> some View {
        Button(L("변경 내용")) { if upd.notes.isEmpty { open(url) } else { showNotes = true } }
            .fixedSize()
            .popover(isPresented: Binding(get: { showNotes }, set: { showNotes = $0 }), arrowEdge: .bottom) {
                ScrollView {
                    Text(upd.notes).font(.system(size: 11)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                .frame(width: 460, height: 320)
            }
    }

    private func open(_ s: String) {
        NSWorkspace.shared.open(URL(string: s) ?? URL(string: UpdateCheck.fallbackPage)!)
    }
}

/// Settings › About: the version kept from before the last update.
struct PreviousVersionRow: View {
    @ObservedObject var ins = UpdateInstaller.shared
    var body: some View {
        if let v = ins.previous {
            HStack(spacing: 8) {
                Text(Lf("이전 버전 %@ 보관 중", v))
                Spacer()
                Ticker(every: 1) { _ in Button(UpdateNotice.say("%@으로 되돌리기", v)) { ins.goBack() }.disabled(UpdateInstaller.live != nil) }
                Button(L("지우기")) { ins.deletePrevious() }
            }
        }
    }
}

/// Settings › About: one small line when a newer version is known (hidden while recording/streaming).
struct AboutUpdateHint: View {
    @ObservedObject var upd = UpdateCheck.shared

    var body: some View {
        if UpdateCheck.enabled, let n = upd.newerNotDismissed, !UpdateNotice.onAir {
            HStack(spacing: 6) {
                Circle().fill(Color.yellow).frame(width: 7, height: 7)
                Text(UpdateNotice.say("새 버전 %@이 나왔습니다", n.version)).foregroundColor(.secondary)
                Button(UpdateNotice.actionTitle) { UpdateNotice.act(n.url) }.buttonStyle(.link)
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
/// version turned off. Click: release page (or Update Now, in the pre-show check) or "don't remind me".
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
            .help(UpdateNotice.say("새 버전 %@이 나왔습니다", n.version))
            .popover(isPresented: $showMenu, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(UpdateNotice.say("새 버전 %@이 나왔습니다", n.version)).font(.system(size: 13, weight: .semibold))
                    Text(L("업데이트를 권장합니다. 지금 버전도 그대로 쓸 수 있습니다. 방송이 끝난 뒤 설치하세요."))
                        .font(.system(size: 11)).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(L("이 버전 알림 끄기")) { upd.setDismissed(true, version: n.version); showMenu = false }
                        Spacer()
                        Button(UpdateNotice.actionTitle) { UpdateNotice.act(n.url); showMenu = false }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(14).frame(width: 340)
            }
        }
    }
}

enum UpdateNotice {
    /// Lf with one version number and the right Korean particle behind it.
    static func say(_ key: String, _ version: String) -> String { UpdatePackage.particles(Lf(key, version), after: version) }

    /// Settings › General › Updates: the top-bar badge (off by default).
    static let badgeKey = "updateBadgeInTopBar"

    static var actionTitle: String { UpdateCheck.shared.autoSize > 0 ? L("지금 업데이트") : L("다운로드 페이지 열기") }
    /// About and the top bar: the pre-show check shows the progress, so it opens and the download starts there.
    static func act(_ url: String) {
        if UpdateCheck.shared.autoSize > 0, let e = ProjectIO.engineRef {
            StartupCheckWindow.show(engine: e)
            UpdateInstaller.shared.start()
        } else { NSWorkspace.shared.open(URL(string: url) ?? URL(string: UpdateCheck.fallbackPage)!) }
    }

    /// Recording or streaming right now (no update UI and no request outside the pre-show check).
    static var onAir: Bool {
        guard let e = ProjectIO.engineRef else { return false }
        return e.outputs.contains { $0.running && ($0.config.kind == .record || $0.config.kind == .stream) }
    }
}
