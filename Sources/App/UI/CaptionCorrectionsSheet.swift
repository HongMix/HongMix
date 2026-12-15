import SwiftUI

/// 3.0.1: edit the caption corrections ("heard as" → "write as") inside HongMix instead of making a CSV by hand.
/// Saves to ~/Library/Application Support/HongMix/caption-corrections.csv and switches the list to that file.
/// Only lines recognised after saving use the new list — lines already on air are never rewritten.
struct CaptionCorrectionsSheet: View {
    @ObservedObject var captions: CaptionEngine
    var addFrom: String = ""
    let done: () -> Void

    struct Row: Identifiable, Equatable { let id = UUID(); var heard: String; var fixed: String }
    @ViewState private var rows: [Row] = []
    @ViewState private var loaded = false

    static var ownFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HongMix", isDirectory: true).appendingPathComponent("caption-corrections.csv")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("자막 교정 목록")).font(.headline)
            Text(L("음성 인식이 잘못 알아듣는 말을 바로잡습니다. 저장하면 다음 줄부터 바로 적용됩니다 (이미 나간 자막은 바꾸지 않음)."))
                .font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(L("이렇게 들리면")).font(.caption.bold()).frame(width: 260, alignment: .leading)
                Text(L("이렇게 고침")).font(.caption.bold())
            }
            ScrollView {
                VStack(spacing: 4) {
                    ForEach($rows) { $r in
                        HStack {
                            TextField(L("예: 국정 감사"), text: $r.heard).textFieldStyle(.roundedBorder).frame(width: 260)
                            Image(systemName: "arrow.right").foregroundColor(.secondary)
                            TextField(L("예: 국정감사"), text: $r.fixed).textFieldStyle(.roundedBorder).frame(width: 260)
                            Button { rows.removeAll { $0.id == r.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).help(L("이 줄 지우기"))
                        }
                    }
                }
            }
            .frame(height: 300)
            HStack {
                Button { rows.append(Row(heard: "", fixed: "")) } label: { Label(L("줄 추가"), systemImage: "plus") }
                Text(Lf("%@줄", "\(rows.filter { !$0.heard.isEmpty && !$0.fixed.isEmpty }.count)")).foregroundColor(.secondary)
                Spacer()
                Button(L("취소"), action: done).keyboardShortcut(.cancelAction)
                Button(L("저장하고 적용")) { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 680)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            rows = CaptionGlossary.corrections(path: captions.settings.correctionsPath)
                .sorted { $0.0 < $1.0 }.map { Row(heard: $0.0, fixed: $0.1) }
            if !addFrom.isEmpty { rows.insert(Row(heard: addFrom, fixed: addFrom), at: 0) }
        }
    }

    private func save() {
        func cell(_ s: String) -> String { s.replacingOccurrences(of: ",", with: " ").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces) }
        var csv = "원문,교정문\n"
        for r in rows where !cell(r.heard).isEmpty && !cell(r.fixed).isEmpty && cell(r.heard) != cell(r.fixed) {
            csv += "\(cell(r.heard)),\(cell(r.fixed))\n"
        }
        let url = Self.ownFile
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? csv.data(using: .utf8)?.write(to: url, options: .atomic)) != nil else { return }
        captions.settings.useGlossary = true
        if captions.settings.correctionsPath != url.path { captions.settings.correctionsPath = url.path }
        else { captions.reloadCorrections() }
        done()
    }
}
