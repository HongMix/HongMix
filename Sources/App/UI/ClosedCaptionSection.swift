import SwiftUI

/// 3.0.2 (#143, basvcds): Edit Output › Closed Captions (CC) — streams and recordings. Same grouped-form columns
/// as the Encoding rows above it (labels left, controls right).
struct ClosedCaptionSection: View {
    @ObservedObject var output: OutputChannel
    @ObservedObject var captions: CaptionEngine
    let feed: ClosedCaptionFeed
    /// Stream editor: inside its own StreamBox (title from the box), checkbox like "Prefer hardware encoder" above it.
    var compact = false

    static func languageName(_ id: String) -> String {
        // Other than Korean: plain names in that language ("Korean", not the picker's "한국어 (Korean)")
        if AppLanguage.current != .ko {
            let here = AppLanguage.current.locale
            let n = id.contains("-Han") ? here.localizedString(forIdentifier: id)       // Chinese, Simplified / Traditional
                : here.localizedString(forLanguageCode: String(id.split(separator: "-").first ?? ""))
            if let n { return n }
        }
        if let n = CaptionEngine.languages.first(where: { $0.0 == id })?.1 { return n }
        if let n = CaptionEngine.targets.first(where: { $0.0 == id })?.1 { return n }
        return id
    }

    private var description: String {
        L("실시간 자막의 다 말한 문장만 영상 안(CEA-608)에 넣습니다. 화면 자막(Program)이 없어도 나갑니다. 시청자가 플레이어의 CC 버튼으로 켭니다. YouTube는 스트림 설정 › 자막을 \"내장 608/708\"로 두세요.")
    }

    private var sourcePicker: some View {
        Picker(L("보낼 자막"), selection: $output.config.ccSource) {
            Text(Lf("원문 (%@)", Self.languageName(captions.settings.language))).tag(ClosedCaptionFeed.Source.original.rawValue)
            Text(captions.ccTranslationTarget.map { Lf("번역 (%@)", Self.languageName($0)) } ?? L("번역 (끔)"))
                .tag(ClosedCaptionFeed.Source.translation.rawValue)
        }
        .pickerStyle(.segmented)
    }

    var body: some View {
        if compact { compactBody } else { formBody }
    }

    @ViewBuilder private var compactBody: some View {
        if output.config.ccSupported {
            HStack(spacing: 10) {
                Toggle(L("숨김 자막(CC) 넣기"), isOn: $output.config.ccEnabled).disabled(output.running).fixedSize()
                Spacer(minLength: 0)
                if output.config.ccEnabled { sourcePicker.fixedSize() }
            }
            Text(description).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            if output.config.ccEnabled { statusRow }
        } else {
            Toggle(L("숨김 자막(CC) 넣기"), isOn: .constant(false)).disabled(true)
            Text(L("숨김 자막은 H.264에서만 넣을 수 있습니다.")).font(.caption).foregroundColor(.secondary)
        }
    }

    private var formBody: some View {
        Section(L("숨김 자막 (CC)")) {
            if output.config.ccSupported {
                Toggle(isOn: $output.config.ccEnabled) {
                    Text(L("숨김 자막(CC) 넣기"))
                    Text(description)
                }
                .disabled(output.running)
                if output.config.ccEnabled {
                    sourcePicker
                    statusRow
                }
            } else {
                Toggle(isOn: .constant(false)) {
                    Text(L("숨김 자막(CC) 넣기"))
                    Text(L("숨김 자막은 H.264에서만 넣을 수 있습니다."))
                }
                .disabled(true)
            }
        }
    }

    @ViewBuilder private var statusRow: some View {
        switch ClosedCaptionFeed.blocker(for: output.config, captions: captions) {
        case .language(let id)?:
            warning(Lf("%@ 자막은 CEA-608로 보낼 수 없습니다 (608은 영어·서유럽 글자만). 이 출력에는 자막이 나가지 않습니다. 실시간 자막에서 번역(예: English)을 켜고 '번역'을 고르세요. 한국어 등 다른 글자의 CC(CEA-708)는 아직 지원하지 않습니다.",
                       Self.languageName(id)))
        case .translationOff?:
            warning(L("번역이 꺼져 있어 보낼 문장이 없습니다. 도구 › 자막…에서 번역할 언어를 고르세요."))
        case .captionsOff?:
            note("circle", L("실시간 자막이 꺼져 있어 보낼 문장이 없습니다. 도구 › 자막…에서 시작하세요."), .secondary)
        case .codec?:
            EmptyView()
        case nil:
            if feed.engine?.showsDelay(output) == true {
                note("circle", L("이 출력은 딜레이 화면을 내보내므로 자막을 넣지 않습니다 (자막이 화면보다 먼저 나가게 됩니다)."), .secondary)
            } else if output.running {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let text: String = {
                        guard let t = feed.lastSent[output.config.id] else { return L("자막 켜짐 — 아직 보낸 줄 없음") }
                        return Lf("자막 켜짐 — 마지막 줄 %@초 전 보냄", "\(max(0, Int(ctx.date.timeIntervalSince(t))))")
                    }()
                    note("circle.fill", text, .green)
                }
            } else {
                note("circle", L("출력을 시작하면 자막을 넣습니다."), .secondary)
            }
        }
    }

    private func warning(_ s: String) -> some View {
        Label { Text(s).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
            .font(.caption).foregroundColor(.orange)
    }

    private func note(_ icon: String, _ s: String, _ color: Color) -> some View {
        Label { Text(s).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: icon).imageScale(.small) }
            .font(.caption).foregroundColor(color)
    }
}
