import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Template picker with live thumbnails: built-in templates by category + the user's saved templates.
struct TitleGallery: View {
    @Binding var selection: TitleDocument?
    var onPick: (TitleDocument) -> Void = { _ in }
    /// 3.0.2: inside a small fixed box (H Title Desk › Bulk from Script) only the categories and the tiles; the import
    /// buttons row is ~800 pt wide and the grid's 260 pt minimum spilled over the sheet's own title and buttons.
    var compact = false
    @ObservedObject private var library = TitleLibrary.shared
    @ViewState private var pending: GTPending?
    @ViewState private var importError: String?
    @ViewState private var reading = false
    @ViewState private var filePending: TitleImportPending?   // 3.0.1 "create from file"
    @ViewState private var dropTarget = false
    @ViewState private var fileError: String?
    @ViewState private var category: String = "전체"   // internal id (the Korean key, shown via L()): L() here broke English

    private let columns = [GridItem(.adaptive(minimum: 168, maximum: 220), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 7–8 segments are ~650 pt wide in English: scroll instead of widening the parent Form (left-edge clipping)
            ScrollView(.horizontal, showsIndicators: false) {
                Picker("", selection: $category) {
                    Text(L("전체")).tag("전체")
                    ForEach(TitleTemplate.Category.allCases) { Text(L($0.rawValue)).tag($0.rawValue) }
                    if !library.templates.isEmpty { Text(L("내 템플릿")).tag("내 템플릿") }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    if category == "전체" || category == "내 템플릿" {   // tags are the Korean keys (in English too)
                        ForEach(library.templates, id: \.name) { doc in
                            tile(doc, title: "★ " + doc.name)
                                .contextMenu {
                                    Button(L("휴지통으로 옮기기"), role: .destructive) { library.delete(doc.name) }
                                    Button(L("Finder에서 보기")) { NSWorkspace.shared.open(TitleLibrary.folder) }
                                }
                        }
                    }
                    if category == "전체" || category == TitleTemplate.blank.category.rawValue {
                        tile(TitleDocument(template: .blank), title: L("빈 타이틀"))
                            .overlay(alignment: .top) {
                                Image(systemName: "plus").font(.system(size: 26, weight: .light))
                                    .foregroundColor(.white.opacity(0.7)).padding(.top, 30).allowsHitTesting(false)
                            }
                            .help(L("빈 화면에서 시작합니다 — 편집에서 텍스트·도형·이미지·영상·Lottie를 넣으세요"))
                        createFromFileTile
                    }
                    ForEach(TitleTemplate.allCases.filter { $0 != .blank && (category == "전체" || $0.category.rawValue == category) }) { t in
                        tile(TitleDocument(template: t), title: t.label)
                    }
                }
                .padding(2)
            }
            .frame(minHeight: compact ? 0 : 260)
            .overlay {
                if dropTarget {
                    RoundedRectangle(cornerRadius: 6).stroke(BC.amber, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(BC.amber.opacity(0.08))
                        .overlay(Text(L("놓으면 새 타이틀로 만들기 — vMix GT · PSD · AI · Lottie · MOV · .htitle")).font(.callout.bold()).foregroundColor(BC.amber))
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: TitleImportFlow.dropTypes, isTargeted: $dropTarget) { providers in
                TitleImportFlow.urls(from: providers) { urls in if !urls.isEmpty { createFromFiles(urls) } }
                return true
            }
            if !compact { HStack {
                Button(L("템플릿 파일 가져오기…")) {
                    let p = NSOpenPanel()
                    p.allowsMultipleSelection = true
                    p.allowedContentTypes = [.json, .data]
                    if p.runModal() == .OK { for u in p.urls { _ = library.importFile(u) } }
                }
                Button(L("템플릿 폴더 열기")) { NSWorkspace.shared.open(TitleLibrary.folder) }
                Button(L("vMix GT 가져오기 (실험적)…")) { pickGT() }.disabled(reading)
                Button(L("After Effects 스크립트 받기…")) { TitleImportFlow.revealAEScript() }
                    .help(L("디자이너의 After Effects에서 실행하면 .htitle로 내보냅니다 — 글자는 고칠 수 있게, 나머지는 알파 렌더로. 송출 Mac에는 AE가 필요 없습니다."))
                Spacer()
                Text(L("H 타이틀 편집기에서 '내 템플릿으로 저장'한 디자인이 ★로 표시됩니다."))
                    .font(.caption).foregroundColor(.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            } }
        }
        .sheet(item: $filePending) { p in
            TitleImportReportSheet(pending: p, confirm: { picked in
                if var doc = picked.document {
                    if doc.name.isEmpty { doc.name = L("빈 타이틀") }
                    selection = doc
                    onPick(doc)
                }
                filePending = nil
            }, cancel: { filePending = nil })
        }
        .sheet(item: $pending) { p in
            GTImportSheet(result: p.result, existingNames: library.templates.map(\.name), save: { name in
                if library.save(p.result.document, name: name) != nil {
                    var doc = p.result.document
                    doc.name = name
                    doc.presets = []; doc.selectedPreset = -1
                    selection = doc
                    onPick(doc)
                }
                pending = nil
            }, cancel: {
                GTImportFlow.discard(p.result)
                pending = nil
            })
        }
        .alert(L("파일을 가져오지 못했습니다"), isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
            Button(L("확인"), role: .cancel) {}
        } message: { Text(fileError ?? "") }
        .alert(L("GT 파일을 가져오지 못했습니다"), isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button(L("확인"), role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }

    private var createFromFileTile: some View {
        Button { let u = TitleImportFlow.pick(); if !u.isEmpty { createFromFiles(u) } } label: {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.05))
                    RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    VStack(spacing: 4) {
                        Image(systemName: reading ? "hourglass" : "square.and.arrow.down").font(.system(size: 22, weight: .light))
                        Text(L("GT · PSD · AI · Lottie · MOV · .htitle")).font(.system(size: 9)).foregroundColor(.secondary)
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                Text(L("파일에서 만들기…")).font(.system(size: 11)).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .disabled(reading)
        .help(L("디자인 파일이나 애프터 이펙트 렌더로 새 타이틀을 만듭니다 — 글자는 고칠 수 있는 필드가 됩니다"))
    }

    private func createFromFiles(_ urls: [URL]) {
        reading = true
        TitleImportFlow.read(urls, ids: [], newTitle: true) { r in
            reading = false
            switch r {
            case .success(let p): filePending = p
            case .failure(let e): fileError = e.localizedDescription
            }
        }
    }

    /// 3.0.0 (experimental): vMix GT file → report sheet → "my templates".
    private func pickGT() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = false
        p.allowedContentTypes = ["gtzip", "gtxml"].compactMap { UTType(filenameExtension: $0) } + [.zip, .xml]
        p.message = L("직접 만들었거나 사용 권한이 있는 vMix GT 파일(.gtzip)을 고르세요")
        guard p.runModal() == .OK, let url = p.url else { return }
        reading = true
        GTImportFlow.read(url) { r in
            reading = false
            switch r {
            case .success(let res): pending = GTPending(result: res)
            case .failure(let e): importError = GTImportFlow.errorText(e)
            }
        }
    }

    private func tile(_ doc: TitleDocument, title: String) -> some View {
        let selected = selection.map { $0.template == doc.template && $0.name == doc.name } ?? false
        return Button {
            selection = doc
            onPick(doc)
        } label: {
            VStack(spacing: 4) {
                TitleThumb(doc: doc)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4)
                        .stroke(selected ? Color.accentColor : Color.white.opacity(0.15), lineWidth: selected ? 3 : 1))
                Text(title).font(.system(size: 11, weight: selected ? .bold : .regular)).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

/// A GT file read and waiting for the operator's OK (sheet item).
struct GTPending: Identifiable {
    let id = UUID()
    let result: GTImportResult
}

/// Cached thumbnail of a title document.
struct TitleThumb: View {
    let doc: TitleDocument
    private static var cache: [String: NSImage] = [:]
    private static let images: TitleImageCache = { let c = TitleImageCache(); c.waitForWeb = true; return c }()

    var body: some View {
        if let img = Self.image(doc) {
            Image(nsImage: img).resizable()
        } else {
            Color.black
        }
    }

    static func image(_ doc: TitleDocument) -> NSImage? {
        let key = doc.template.rawValue + "|" + doc.name + "|\(doc.fields.hashValueish)"
        if let c = cache[key] { return c }
        guard let cg = TitleRenderer.thumbnail(doc, images: images) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache[key] = img
        return img
    }
}

private extension Array where Element == TitleField {
    /// Cheap content key so edited user templates get fresh thumbnails.
    var hashValueish: Int {
        var h = Hasher()
        for f in self { h.combine(f.id); h.combine(f.text); h.combine(f.color); h.combine(f.x); h.combine(f.y) }
        return h.finalize()
    }
}
