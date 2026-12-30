import AppKit
import SwiftUI

/// Help › Try a Demo Project… (3.0.1): pick a show and start it.
enum DemoWindow {
    private static var window: NSWindow?

    static func show(engine: SwitcherEngine) {
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: DemoView.width, height: 560),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L("체험 프로젝트")
        w.identifier = NSUserInterfaceItemIdentifier("demo")
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = NSHostingView(rootView: DemoView(onClose: { w.performClose(nil) }).environment(engine))
        if let main = FullscreenOutput.switcherWindow {
            let f = main.frame
            w.setFrameOrigin(NSPoint(x: f.midX - w.frame.width / 2, y: f.midY - w.frame.height / 2))
        } else { w.center() }
        window = w
        var token: NSObjectProtocol?
        token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak w] _ in
            MainActor.assumeIsolated {
                DemoSession.shared.cancelDownload()
                w?.contentView = nil
                window = nil
            }
            if let t = token { NotificationCenter.default.removeObserver(t) }
        }
        w.makeKeyAndOrderFront(nil)
    }
}

struct DemoView: View {
    @Environment(SwitcherEngine.self) var engine
    var onClose: () -> Void
    static let width: CGFloat = 980
    @ViewState private var scene: DemoScene = .news
    /// Card pictures, drawn once from the shows' own titles.
    @ViewState private var art: [DemoScene: CGImage] = [:]
    private var demo: DemoSession { DemoSession.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("카메라 없이 HongMix를 바로 써 보세요"))
                .font(.system(size: 17, weight: .bold))
            Text(L("프로그램을 하나 고르고 체험 시작을 누르세요. 지금 프로젝트는 저장해 두었다가 원래 프로젝트로 돌아가기를 누르면 그대로 돌아옵니다."))
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                ForEach(DemoScene.shows) { s in card(s) }
            }
            .fixedSize(horizontal: false, vertical: true)       // four cards as tall as the tallest
            basicRow
            safetyBox
            if let p = demo.progress {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: p)
                    Text(Lf("영상 내려받는 중… %@%%", "\(Int(p * 100))"))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundColor(.secondary)
                }
            }
            if let err = demo.errorText {
                Text(err)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack {
                Text(L("영상: Pexels 무료 영상 (처음 한 번 내려받아 ~/Movies/HongMix/Demo 에 저장)"))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Spacer()
                if demo.busy {
                    Button(L("취소")) { demo.cancelDownload() }
                } else {
                    Button(L("닫기")) { onClose() }
                }
                Button(L("체험 시작")) {
                    ShowLock.run(L("다른 프로젝트 열기")) { demo.start(scene, engine: engine) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(demo.busy)
            }
        }
        .padding(20)
        .frame(width: Self.width)
        .onAppear {
            for s in DemoScene.shows where art[s] == nil { art[s] = DemoCardArt.image(DemoShow.make(s)) }
        }
        .onChange(of: demo.active) { _, now in
            if now != nil, !demo.busy, demo.errorText == nil { onClose() }   // started: back to the switcher
        }
    }

    private func card(_ s: DemoScene) -> some View {
        Button { scene = s } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Color.black
                    if let a = art[s] { Image(decorative: a, scale: 2).resizable() }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: s.symbol).font(.system(size: 14))
                        Text(s.title).font(.system(size: 14, weight: .bold)).fixedSize()
                        Spacer(minLength: 0)
                        if demo.active == s { openBadge }
                    }
                    ForEach(s.features, id: \.self) { f in
                        Text(f).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    sizeText(s)
                }
                .padding(10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.white.opacity(scene == s ? 0.10 : 0.04))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(outline(s))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Basic: the small entry that needs no internet.
    private var basicRow: some View {
        Button { scene = .basic } label: {
            HStack(spacing: 8) {
                Image(systemName: DemoScene.basic.symbol).font(.system(size: 13))
                Text(DemoScene.basic.title).font(.system(size: 12, weight: .bold)).fixedSize()
                Text(DemoScene.basic.features.joined(separator: " · "))
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if demo.active == .basic { openBadge }
                sizeText(.basic)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(scene == .basic ? 0.10 : 0.04)))
            .overlay(outline(.basic))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func outline(_ s: DemoScene) -> some View {
        RoundedRectangle(cornerRadius: 8)
            .stroke(scene == s ? Color.accentColor : Color.white.opacity(0.12), lineWidth: scene == s ? 2 : 1)
    }

    private var openBadge: some View {
        Text(L("체험 중")).font(.system(size: 10, weight: .heavy))
            .fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color.orange.opacity(0.85)))
    }

    private func sizeText(_ s: DemoScene) -> some View {
        let mb = Double(demo.downloadSize(s)) / 1_000_000
        return Text(s.clips.isEmpty ? L("내려받기 없음")
                    : mb < 0.05 ? L("영상 준비됨") : Lf("처음 한 번 영상 내려받기 (약 %@ MB)", String(format: "%.0f", max(1, mb))))
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var safetyBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(L("체험은 안전하게 열립니다"), systemImage: "checkmark.shield")
                .font(.system(size: 12, weight: .bold))
            Text(L("• ON AIR나 녹화 중에는 시작할 수 없습니다"))
            Text(L("• 송출·녹화·NDI·DeckLink·외부 출력은 모두 꺼진 채로 열립니다"))
            Text(L("• 위 막대의 원래 프로젝트로 돌아가기를 누르면 지금 프로젝트가 그대로 돌아옵니다"))
        }
        .font(.system(size: 11))
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.green.opacity(0.08)))
    }
}

/// Top bar while a demo is open: "● Demo · Interview" and "Back to My Project" (the only main-window change).
struct DemoChip: View {
    @Environment(SwitcherEngine.self) var engine
    private var demo: DemoSession { DemoSession.shared }

    var body: some View {
        if let s = demo.active {
            HStack(spacing: 6) {
                Text("● " + L("체험 중") + " · " + s.title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.orange)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8).frame(height: 20)
                    .background(Capsule().fill(Color.orange.opacity(0.16)))
                Button { ShowLock.run(L("다른 프로젝트 열기")) { demo.returnToProject(engine: engine) } } label: {
                    Text(L("원래 프로젝트로 돌아가기"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 8).frame(height: 20)
                        .background(Theme.button)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                        .hmBevel(cornerRadius: Theme.radius)
                }
                .buttonStyle(.plain)
                .help(L("체험을 끝내고 체험 전에 열려 있던 프로젝트를 그대로 다시 엽니다"))
            }
        }
    }
}
