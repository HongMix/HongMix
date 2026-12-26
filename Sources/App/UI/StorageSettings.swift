import SwiftUI
import AppKit

/// Settings › Storage (2.8.4): how much HongMix keeps on disk, automatic log cleanup, a clear button per kind.
struct StorageSettings: View {
    @ObservedObject var store = StorageManager.shared
    @ObservedObject var replay = ReplayEngine.shared
    @AppStorage(StorageManager.autoKey) private var auto = true
    @AppStorage(StorageManager.keepDaysKey) private var keepDays = 30
    @AppStorage(StorageManager.capKey) private var cap = 1_000_000_000
    @AppStorage(StorageManager.replayOnQuitKey) private var replayOnQuit = true
    @AppStorage(StorageManager.browserOnLaunchKey) private var browserPending = false
    @ViewState private var confirm: StorageManager.Category? = nil
    @ViewState private var picking = false
    var scanOnAppear = true

    private static let colors: [StorageManager.Category: Color] = [
        .replay: Color(red: 0.50, green: 0.47, blue: 0.87), .incidents: Color(red: 0.85, green: 0.35, blue: 0.19),
        .browser: Color(red: 0.11, green: 0.62, blue: 0.46), .appCache: Color(red: 0.53, green: 0.53, blue: 0.50),
        .slides: Color(red: 0.73, green: 0.46, blue: 0.09), .recordings: Color(red: 0.22, green: 0.54, blue: 0.87),
    ]

    var body: some View {
        Form {
            Section {
                usageBar
                HStack {
                    Text(Lf("HongMix가 쓰는 공간 %@", StorageRules.bytesText(total)))
                    Spacer()
                    if store.scanning { ProgressView().controlSize(.small) }
                    Button(L("다시 계산")) { store.scan() }
                }
                if !store.lastCleanText.isEmpty {
                    Text(store.lastCleanText).font(.caption).foregroundColor(.secondary)
                }
            }
            Section(L("자동 정리")) {
                Toggle(L("오래된 기록 자동 정리"), isOn: $auto)
                HStack {
                    Picker(L("보관 기간"), selection: $keepDays) {
                        ForEach(StorageRules.keepDayChoices, id: \.self) { Text(Lf("%@일", "\($0)")).tag($0) }
                    }
                    Picker(L("최대 용량"), selection: $cap) {
                        ForEach(StorageRules.capChoices, id: \.self) { Text(StorageRules.bytesText($0)).tag(Int($0)) }
                    }
                }
                .disabled(!auto)
                Text(L("사고 기록(블랙박스 사진·로그)과 먹통 보고서를 보관 기간이 지나거나 최대 용량을 넘으면 오래된 것부터 지웁니다. HongMix를 켜고 1분 뒤, 그 뒤 6시간마다 조용히 돌고 방송에는 영향이 없습니다. 녹화 파일은 절대 자동으로 지우지 않습니다."))
                    .font(.caption).foregroundColor(.secondary)
                Toggle(L("HongMix를 끌 때 리플레이 버퍼 비우기"), isOn: $replayOnQuit)
                Text(L("리플레이 녹화 영상은 방송 중 다시보기용 임시 파일입니다. 저장한 클립·내보낸 파일은 지우지 않습니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
            Section(L("항목별")) {
                row(.replay, L("리플레이 버퍼"), L("방송 중 다시보기용 녹화 영상"),
                    actions: replay.recording ? AnyView(Text(L("녹화 중")).foregroundColor(.secondary)) : AnyView(clearButton(.replay)))
                row(.incidents, L("사고 기록"), Lf("블랙박스 사진·로그 %@건 · 먹통 보고서", "\(store.counts[.incidents] ?? 0)"),
                    actions: AnyView(HStack {
                        Button(L("폴더 열기")) { open(Blackbox.folder) }
                        clearButton(.incidents)
                    }))
                row(.browser, L("브라우저 캐시"), L("브라우저 입력의 임시 파일 · 로그인은 유지"),
                    actions: AnyView(browserPending
                        ? AnyView(Text(L("다음 실행 때 비움")).foregroundColor(.secondary))
                        : AnyView(Button(L("다음 실행 때 비우기")) { store.clear(.browser) })))
                row(.appCache, L("앱 캐시"), L("macOS가 만든 임시 파일"), actions: AnyView(clearButton(.appCache)))
                row(.slides, L("슬라이드 캐시"), L("PowerPoint·Keynote 변환 이미지 · 필요하면 다시 만듦"), actions: AnyView(clearButton(.slides)))
                row(.recordings, L("녹화 파일"), Lf("%@개 · 자동으로 지우지 않음", "\(store.counts[.recordings] ?? 0)"),
                    actions: AnyView(HStack {
                        Button(L("Finder에서 보기")) { open(store.recordingFolders().first ?? "") }
                        Button(L("골라서 휴지통으로…")) { picking = true }
                    }))
            }
        }
        .formStyle(.grouped)
        .onAppear { if scanOnAppear { store.scan() } }
        .sheet(isPresented: $picking) { RecordingPicker(done: { picking = false }) }
        .alert(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button(L("지금 비우기"), role: .destructive) { if let c = confirm { store.clear(c) }; confirm = nil }
            Button(L("취소"), role: .cancel) { confirm = nil }
        } message: {
            Text(L("휴지통을 거치지 않고 바로 지웁니다. 되돌릴 수 없습니다."))
        }
    }

    private var total: Int64 { store.sizes.values.reduce(0, +) }

    private var confirmTitle: String {
        guard let c = confirm else { return "" }
        return Lf("%@ 비우기 (%@)", name(c), StorageRules.bytesText(store.sizes[c] ?? 0))
    }

    private func name(_ c: StorageManager.Category) -> String {
        switch c {
        case .replay: return L("리플레이 버퍼")
        case .incidents: return L("사고 기록")
        case .browser: return L("브라우저 캐시")
        case .appCache: return L("앱 캐시")
        case .slides: return L("슬라이드 캐시")
        case .recordings: return L("녹화 파일")
        }
    }

    private var usageBar: some View {
        GeometryReader { g in
            HStack(spacing: 0) {
                ForEach(StorageManager.Category.allCases) { c in
                    let v = store.sizes[c] ?? 0
                    if v > 0 && total > 0 {
                        Rectangle().fill(Self.colors[c] ?? .gray)
                            .frame(width: max(2, g.size.width * CGFloat(Double(v) / Double(total))))
                    }
                }
                Spacer(minLength: 0)
            }
            .background(Color.secondary.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .frame(height: 10)
    }

    private func row(_ c: StorageManager.Category, _ title: String, _ detail: String, actions: AnyView) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(Self.colors[c] ?? .gray).frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Text(store.sizes[c].map { StorageRules.bytesText($0) } ?? "…")
                .monospacedDigit().frame(minWidth: 64, alignment: .trailing)
            actions
        }
    }

    private func clearButton(_ c: StorageManager.Category) -> some View {
        Button(L("지금 비우기")) { confirm = c }
            .disabled((store.sizes[c] ?? 0) == 0)
    }

    private func open(_ path: String) {
        guard !path.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            DispatchQueue.main.async { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        }
    }
}

/// Recordings, newest first: tick the ones to move to the Trash (can be put back from the Trash).
struct RecordingPicker: View {
    var done: () -> Void
    var preview: [StoredItem]? = nil
    @ViewState private var items: [StoredItem] = []
    @ViewState private var picked: Set<String> = []
    @ViewState private var busy: Set<String> = []
    @ViewState private var loading = true
    @ViewState private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("녹화 파일 휴지통으로")).font(.headline)
            Text(L("체크한 파일을 휴지통으로 옮깁니다. 휴지통을 비우기 전까지 되살릴 수 있습니다. 지금 녹화 중인 파일은 고를 수 없습니다."))
                .font(.caption).foregroundColor(.secondary)
            HStack {
                Button(L("30일 지난 것 고르기")) {
                    let limit = Date().addingTimeInterval(-30 * 86_400)
                    picked = Set(items.filter { $0.date < limit && !StorageManager.isBusy($0, busy: busy) }.map(\.path))
                }
                Button(L("선택 해제")) { picked = [] }
                Spacer()
                Text(Lf("%@개 선택 · %@", "\(picked.count)", StorageRules.bytesText(selectedBytes)))
                    .foregroundColor(.secondary).monospacedDigit()
            }
            List {
                if loading { ProgressView() }
                ForEach(items, id: \.path) { i in
                    let isBusy = StorageManager.isBusy(i, busy: busy)
                    Toggle(isOn: Binding(get: { picked.contains(i.path) },
                                         set: { on in if on { picked.insert(i.path) } else { picked.remove(i.path) } })) {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text((i.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Text(((i.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath)
                                    .font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            if isBusy { Text(L("녹화 중")).font(.caption).foregroundColor(.red) }
                            Text(Self.dateText(i.date)).foregroundColor(.secondary).monospacedDigit()
                            Text(StorageRules.bytesText(i.bytes)).monospacedDigit().frame(width: 70, alignment: .trailing)
                        }
                    }
                    .disabled(isBusy)
                }
            }
            .frame(minHeight: 300)
            HStack {
                if !message.isEmpty { Text(message).font(.caption).foregroundColor(.secondary) }
                Spacer()
                Button(L("닫기")) { done() }.keyboardShortcut(.cancelAction)
                Button(L("휴지통으로 옮기기")) {
                    let paths = Array(picked)
                    StorageManager.shared.trash(paths) { failed in
                        message = failed == 0 ? Lf("%@개를 휴지통으로 옮겼습니다", "\(paths.count)")
                                              : Lf("%@개는 옮기지 못했습니다", "\(failed)")
                        picked = []
                        load()
                    }
                }
                .disabled(picked.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 760, height: 560)
        .onAppear { load() }
    }

    private var selectedBytes: Int64 { items.filter { picked.contains($0.path) }.reduce(0) { $0 + $1.bytes } }

    private func load() {
        if let p = preview { items = p; loading = false; return }
        let folders = StorageManager.shared.recordingFolders()
        busy = StorageManager.shared.busyFiles()
        loading = true
        DispatchQueue.global(qos: .utility).async {
            let r = StorageManager.recordings(in: folders)
            DispatchQueue.main.async { items = r; loading = false }
        }
    }

    static func dateText(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: d)
    }
}

/// Main window, under the top bar: auto recovery after Backstage restarted HongMix.
struct RecoveryBanner: View {
    @Environment(SwitcherEngine.self) var engine
    @ObservedObject var model = RecoveryModel.shared

    var body: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .restoring:
            bar(color: .red, icon: "arrow.clockwise.circle.fill",
                text: L("자동 복구 중 — HongMix가 비정상 종료되어 다시 켰습니다. 잠시 뒤 송출·녹화·오버레이를 되살립니다"),
                button: L("복구 취소")) { model.cancel(engine) }
        case .done(let s):
            bar(color: .green, icon: "checkmark.circle.fill", text: Lf("복구 완료: %@", s),
                button: L("출력 다시 멈추기")) { model.cancel(engine) }
        case .failed(let s):
            bar(color: .orange, icon: "exclamationmark.triangle.fill", text: Lf("일부만 복구: %@", s),
                button: L("출력 다시 멈추기")) { model.cancel(engine) }
        }
    }

    private func bar(color: Color, icon: String, text: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(text).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            Button(button, action: action)
            if model.phase != .restoring { Button(L("닫기")) { model.dismiss() } }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundColor(.black)
        .padding(.horizontal, 12).frame(height: 24)
        .background(color)
    }
}
