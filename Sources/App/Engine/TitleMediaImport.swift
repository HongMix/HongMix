import Foundation
import AppKit
import AVFoundation
import PDFKit
import UniformTypeIdentifiers

// 3.0.1 — build title fields from outside files (drag onto the title editor or the title library):
//   PNG/JPG/TIFF → image field (full-frame art becomes the background)
//   PSD/PSB      → one field per layer: type layers → editable text fields, the rest → image fields, positions kept
//   AI/PDF       → page art as a sharp 4K image, optionally its text as text fields
//   Lottie JSON  → animated layer + one editable text field per After Effects text layer (data-linkable)
//   MOV/MP4, PNG-sequence folder → video layer (alpha kept); for a new title, name/role text fields are placed
//                  on the graphic's own box and timed to its In/Out by reading the movie's alpha.
// Everything runs off the main thread except the open panel.

struct TitleImportNote: Identifiable, Equatable {
    enum Level { case ok, changed, missing }
    let id = UUID()
    var level: Level
    var text: String
    static func == (a: TitleImportNote, b: TitleImportNote) -> Bool { a.level == b.level && a.text == b.text }
}

struct TitleImportResult {
    var fields: [TitleField]
    var notes: [TitleImportNote]
    var name: String
    var document: TitleDocument? = nil      // a format that brings a whole title (vMix GT)
}

enum TitleMediaImport {
    enum Kind { case image, psd, pdf, lottie, video, sequence, gt, mogrt, htitle, eps }

    static let imageExts: Set<String> = ["png", "jpg", "jpeg", "tif", "tiff", "heic", "webp", "gif", "bmp"]
    static let videoExts: Set<String> = ["mov", "mp4", "m4v", "qt"]

    /// Experimental, off by default: PDF/AI optional-content layers become separate image fields.
    static let pdfLayersKey = "titleImportPDFLayers"

    static func kind(of url: URL) -> Kind? {
        var dir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &dir), dir.boolValue {
            if url.pathExtension.lowercased() == "htitle"
                || FileManager.default.fileExists(atPath: url.appendingPathComponent("title.json").path) { return .htitle }
            let files = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
            return files.contains { ["png", "tif", "tiff"].contains(($0 as NSString).pathExtension.lowercased()) } ? .sequence : nil
        }
        let e = url.pathExtension.lowercased()
        if imageExts.contains(e) { return .image }
        if e == "psd" || e == "psb" { return .psd }
        if e == "ai" || e == "pdf" { return .pdf }
        if e == "json" || e == "lottie" { return .lottie }
        if videoExts.contains(e) { return .video }
        if e == "gtzip" || e == "gtxml" { return .gt }
        if e == "mogrt" { return .mogrt }
        if e == "eps" { return .eps }
        return nil
    }

    static func canImport(_ url: URL) -> Bool { kind(of: url) != nil }

    /// Where imported art is written (one folder per import).
    static func assetFolder(for name: String) -> URL {
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|")
        let clean = name.components(separatedBy: bad).joined(separator: "_")
        let dir = TitleLibrary.folder.appendingPathComponent("Assets", isDirectory: true)
            .appendingPathComponent("\(clean)-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 3.0.1: a copy of the source in the title's asset folder, so moving or deleting the original does not
    /// break the title. Very large movies (≥ 2 GB) stay where they are (a note says so).
    static let stashLimit: Int64 = 2 << 30

    static func stash(_ url: URL, name: String, notes: inout [TitleImportNote]) -> URL {
        let fm = FileManager.default
        if url.path.hasPrefix(TitleLibrary.folder.path) { return url }          // already ours
        var dir: ObjCBool = false
        fm.fileExists(atPath: url.path, isDirectory: &dir)
        let attrSize = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
        let size = dir.boolValue ? folderSize(url) : (attrSize?.int64Value ?? 0)
        if size >= stashLimit {
            notes.append(.init(level: .changed, text: Lf("파일이 커서(%@ GB) 복사하지 않고 원래 자리를 씁니다 — 옮기지 마세요",
                                                        String(format: "%.1f", Double(size) / 1_073_741_824))))
            return url
        }
        let dest = assetFolder(for: name).appendingPathComponent(url.lastPathComponent)
        do { try fm.copyItem(at: url, to: dest); return dest } catch { return url }
    }

    private static func folderSize(_ url: URL) -> Int64 {
        var n: Int64 = 0
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        while let u = e?.nextObject() as? URL { n += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return n
    }

    /// A Lottie JSON plus the image files it points at (assets "u" + "p"), copied side by side.
    static func stashLottie(_ url: URL, name: String) -> URL {
        if url.path.hasPrefix(TitleLibrary.folder.path) { return url }
        let fm = FileManager.default
        let dir = assetFolder(for: name)
        let dest = dir.appendingPathComponent(url.lastPathComponent)
        guard (try? fm.copyItem(at: url, to: dest)) != nil else { return url }
        if let data = try? Data(contentsOf: url),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let assets = root["assets"] as? [[String: Any]] {
            for a in assets {
                guard let p = a["p"] as? String, !p.hasPrefix("data:"), (a["e"] as? Int ?? 0) == 0 else { continue }
                let u = (a["u"] as? String) ?? ""
                guard !u.contains(".."), !p.contains(".."), !u.hasPrefix("/") else { continue }
                let src = url.deletingLastPathComponent().appendingPathComponent(u).appendingPathComponent(p)
                let dst = dir.appendingPathComponent(u).appendingPathComponent(p)
                try? fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.copyItem(at: src, to: dst)
            }
        }
        return dest
    }

    /// dotLottie (.lottie = zip: manifest.json, animations/*.json, images/*) → the first animation as a plain
    /// Lottie JSON with its images, inside the title library.
    static func unpackDotLottie(_ url: URL, name: String) throws -> URL {
        let bad = NSError(domain: "HongMix", code: 2, userInfo: [NSLocalizedDescriptionKey:
            L("Lottie(Bodymovin) 파일이 아닙니다. 애프터 이펙트에서 Bodymovin/LottieFiles로 JSON을 내보내 주세요.")])
        guard let zip = Zip(try Data(contentsOf: url)) else { throw bad }
        var anims = zip.names.filter { $0.lowercased().hasPrefix("animations/") && $0.lowercased().hasSuffix(".json") }.sorted()
        if let m = zip.file("manifest.json"), let o = try? JSONSerialization.jsonObject(with: m) as? [String: Any],
           let first = ((o["animations"] as? [[String: Any]])?.first?["id"] as? String),
           let i = anims.firstIndex(of: "animations/\(first).json") { anims.insert(anims.remove(at: i), at: 0) }
        guard let animName = anims.first, var json = zip.file(animName) else { throw bad }
        let dir = assetFolder(for: name)
        // images: "u": "/images/" in dotLottie → relative to the JSON
        if var root = try? JSONSerialization.jsonObject(with: json) as? [String: Any], var assets = root["assets"] as? [[String: Any]] {
            for i in assets.indices {
                if let u = assets[i]["u"] as? String, u.hasPrefix("/") { assets[i]["u"] = String(u.dropFirst()) }
                // dotLottie keeps every picture in images/, whatever "u" says
                if let p = assets[i]["p"] as? String, !p.hasPrefix("data:"), zip.file("images/\(p)") != nil { assets[i]["u"] = "images/" }
            }
            root["assets"] = assets
            if let d = try? JSONSerialization.data(withJSONObject: root) { json = d }
        }
        // 3.0.1: at most 2000 pictures / 1 GB in all (a small crafted zip can't fill the disk)
        var total = 0, count = 0
        for n in zip.names where n.lowercased().hasPrefix("images/") && !n.hasSuffix("/") {
            guard !n.contains(".."), count < 2000, let d = zip.file(n) else { continue }
            total += d.count; count += 1
            if total > 1_000_000_000 { try? FileManager.default.removeItem(at: dir); throw bad }
            let dst = dir.appendingPathComponent(n)
            try? FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: dst)
        }
        let dest = dir.appendingPathComponent("\((animName as NSString).deletingPathExtension.components(separatedBy: "/").last ?? "animation").json")
        try json.write(to: dest)
        return dest
    }

    /// Main thread: file picker for a media layer.
    static func chooseMedia(kind: TitleFieldKind) -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = kind == .video          // PNG sequence folder
        if kind == .lottie { p.allowedContentTypes = [.json] }
        else { p.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .folder] }
        return p.runModal() == .OK ? p.url : nil
    }

    /// Fields for `url` laid out on a 1920×1080 title. `ids` = ids already used (new ids are made unique).
    /// `newTitle` = the file starts a new title (movies then also get name/role text fields).
    static func fields(for url: URL, ids: Set<String> = [], newTitle: Bool = false, extractPDFText: Bool = false) throws -> TitleImportResult {
        guard let k = kind(of: url) else { throw CocoaError(.fileReadUnsupportedScheme) }
        var used = ids
        func uid(_ base: String, _ suffix: String) -> String {
            let b = base.replacingOccurrences(of: ".", with: "_").trimmingCharacters(in: .whitespaces)
            let root = b.isEmpty ? "Layer" : String(b.prefix(40))
            var id = "\(root).\(suffix)", n = 2
            while used.contains(id) { id = "\(root)\(n).\(suffix)"; n += 1 }
            used.insert(id)
            return id
        }
        let name = url.deletingPathExtension().lastPathComponent
        switch k {
        case .image: return try image(url, uid: uid, name: name)
        case .psd: return try psd(url, uid: uid, name: name)
        case .pdf: return try pdf(url, uid: uid, name: name, extractText: extractPDFText)
        case .lottie:
            if url.pathExtension.lowercased() == "lottie" {
                let json = try unpackDotLottie(url, name: name)
                var r: TitleImportResult
                do { r = try lottie(json, uid: uid, name: name) }
                catch { try? FileManager.default.removeItem(at: json.deletingLastPathComponent()); throw error }   // no leftover folder
                r.notes.insert(TitleImportNote(level: .ok, text: L(".lottie(dotLottie) 묶음을 풀어 첫 번째 애니메이션을 가져왔습니다")), at: 0)
                return r
            }
            return try lottie(url, uid: uid, name: name)
        case .video, .sequence: return try video(url, uid: uid, name: name, sequence: k == .sequence, newTitle: newTitle)
        case .gt: return try gt(url, uid: uid, name: name)
        case .mogrt: return try mogrt(url, uid: uid, name: name)
        case .htitle: return try htitle(url, uid: uid, name: name)
        case .eps: return try eps(url)
        }
    }

    /// A whole new title from a file ("Create from file").
    static func document(for url: URL) throws -> (TitleDocument, [TitleImportNote]) {
        let r = try fields(for: url, newTitle: true, extractPDFText: true)
        var doc = TitleDocument(template: .blank)
        doc.fields = r.fields
        doc.name = r.name
        doc.inOutEffect = .fade
        return (doc, r.notes)
    }

    // MARK: - layout helpers

    /// Source pixels → normalised title frame (aspect-fit, centred).
    struct Fit {
        let scale: Double, ox: Double, oy: Double
        init(width: Double, height: Double) {
            let s = min(1920 / max(1, width), 1080 / max(1, height))
            scale = s; ox = (1920 - width * s) / 2; oy = (1080 - height * s) / 2
        }
        func rect(_ r: CGRect) -> (x: Double, y: Double, w: Double, h: Double) {
            ((ox + r.minX * scale) / 1920, (oy + r.minY * scale) / 1080, r.width * scale / 1920, r.height * scale / 1080)
        }
    }

    static func writePNG(_ img: CGImage, to url: URL) -> Bool {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, img, nil)
        return CGImageDestinationFinalize(d)
    }

    static func hex(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> String {
        func c(_ v: Double) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
        return a < 0.999 ? String(format: "#%02X%02X%02X%02X", c(r), c(g), c(b), c(a)) : String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }

    static func fontInstalled(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        return NSFont(name: name, size: 12) != nil
    }

    /// Family name for a PostScript name (title fields store family + weight).
    static func family(of postScript: String) -> (family: String, bold: Bool, weight: String)? {
        guard let f = NSFont(name: postScript, size: 12) else { return nil }
        let traits = NSFontManager.shared.traits(of: f)
        let w = NSFontManager.shared.weight(of: f)          // 0…15, 5 regular, 9 bold
        let weight = w >= 11 ? "black" : w >= 10 ? "heavy" : w >= 9 ? "bold" : w >= 8 ? "semibold" : w >= 6 ? "medium" : w <= 3 ? "light" : "regular"
        return (f.familyName ?? postScript, traits.contains(.boldFontMask) || w >= 8, weight)
    }

    // MARK: - PNG / JPG

    private static func image(_ url: URL, uid: (String, String) -> String, name: String) throws -> TitleImportResult {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Double, let h = props[kCGImagePropertyPixelHeight] as? Double
        else { throw CocoaError(.fileReadCorruptFile) }
        var f = TitleField(id: uid(name, "Source"), kind: .image, x: 0, y: 0, w: 1, h: 1)
        var notes: [TitleImportNote] = []
        f.imagePath = stash(url, name: name, notes: &notes).path
        let fullFrame = abs(w / h - 16.0 / 9.0) < 0.02 && w >= 1280
        if fullFrame {
            notes.append(.init(level: .ok, text: Lf("%@ — 화면 전체 그림 (배경)", url.lastPathComponent)))
        } else {
            // native pixel size on a 1080p frame, centred, never larger than the frame
            let s = min(1, min(1920 / w, 1080 / h))
            f.w = w * s / 1920; f.h = h * s / 1080; f.x = (1 - f.w) / 2; f.y = (1 - f.h) / 2
            notes.append(.init(level: .ok, text: Lf("%@ — 이미지 필드 (%@×%@)", url.lastPathComponent, "\(Int(w))", "\(Int(h))")))
        }
        if (props[kCGImagePropertyHasAlpha] as? Bool) == true { notes.append(.init(level: .ok, text: L("투명 배경(알파) 유지"))) }
        return TitleImportResult(fields: [f], notes: notes, name: name)
    }

    // MARK: - PSD

    private static func psd(_ url: URL, uid: (String, String) -> String, name: String) throws -> TitleImportResult {
        let doc: PSDDocument
        do { doc = try PSDReader.read(url: url) }
        catch let e as PSDError {
            // 16/32-bit, CMYK …: macOS still reads the flattened picture → one image, said plainly
            guard case .unsupported(let why) = e, let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                throw NSError(domain: "HongMix", code: 3, userInfo: [NSLocalizedDescriptionKey:
                    Lf("포토샵 파일을 읽지 못했습니다 (%@).", e.description)])
            }
            let png = assetFolder(for: name).appendingPathComponent("\(name).png")
            guard let dst = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil) else { throw e }
            CGImageDestinationAddImage(dst, img, nil)
            guard CGImageDestinationFinalize(dst) else { throw e }
            var r = try image(png, uid: uid, name: name)
            r.notes.insert(.init(level: .changed, text: Lf("이 PSD(%@)는 레이어를 나눠 읽지 못해 합친 그림 한 장으로 가져왔습니다. 레이어가 필요하면 포토샵에서 8비트 RGB로 바꿔 저장하세요.", why)), at: 0)
            return r
        }
        let fit = Fit(width: Double(doc.width), height: Double(doc.height))
        let folder = assetFolder(for: name)
        var fields: [TitleField] = []
        var notes: [TitleImportNote] = []
        var texts = 0, images = 0, hiddenCount = 0
        var missingFonts = Set<String>(), effects: [String] = [], blends: [String] = []
        for (i, l) in doc.layers.enumerated() {
            guard l.rect.width > 0, l.rect.height > 0 else { continue }
            let r = fit.rect(l.rect)
            let hidden = l.hidden || l.groupHidden
            if hidden { hiddenCount += 1 }
            if let t = l.text, !t.text.isEmpty {
                var f = TitleField(id: uid(l.name, "Text"), kind: .text, text: t.text,
                                   color: hex(t.color.r, t.color.g, t.color.b), x: r.x, y: r.y, w: r.w, h: r.h)
                // a little room: Photoshop's bounds are the ink, a title box needs the line height
                let size = t.fontSize > 0 ? t.fontSize : l.rect.height * 0.8
                f.fontSize = size * fit.scale / 1080
                f.h = max(f.h, f.fontSize * 1.3)
                f.w = max(f.w * 1.15, f.w + 0.01)
                f.align = t.align
                if t.align == "center" { f.x -= (f.w - r.w) / 2 } else if t.align == "right" { f.x -= f.w - r.w }
                if t.text.contains("\n") { f.wrap = true; f.valign = "top" }
                if let fam = family(of: t.fontName) {
                    f.fontName = fam.family; f.bold = fam.bold || t.fauxBold; f.weight = fam.weight
                } else {
                    if !t.fontName.isEmpty { missingFonts.insert(t.fontName); f.originalFont = t.fontName }
                    f.bold = t.fauxBold || t.fontName.lowercased().contains("bold")
                }
                f.opacity = l.opacity
                f.visible = !hidden
                // 3.0.1: layer style → the field's shadow and outline
                if let fx = l.effects {
                    if fx.shadow != nil { f.shadow = true }
                    if let st = fx.stroke, f.fontSize > 0 {
                        f.strokeColor = hex(st.r, st.g, st.b)
                        f.strokeWidth = min(25, st.size * fit.scale / 1080 / f.fontSize * 100)
                    }
                    if fx.color != nil || fx.gradient != nil || !fx.others.isEmpty { effects.append(l.name) }
                } else if l.hasEffects { effects.append(l.name) }
                fields.append(f)
                texts += 1
                continue
            }
            guard let img = l.image else { continue }
            let file = folder.appendingPathComponent(String(format: "%03d.png", i))
            guard writePNG(img, to: file) else { continue }
            var f = TitleField(id: uid(l.name, "Source"), kind: .image, x: r.x, y: r.y, w: r.w, h: r.h)
            f.imagePath = file.path
            f.stretch = true
            f.opacity = l.opacity
            f.visible = !hidden
            fields.append(f)
            images += 1
            if l.hasEffects && (!l.effectsBaked || !(l.effects?.others.isEmpty ?? true)) { effects.append(l.name) }
            if l.blendMode != "norm" && l.blendMode != "pass" { blends.append(l.name) }
        }
        notes.append(.init(level: .ok, text: Lf("레이어 %@개 → 글자 %@개(고칠 수 있음) · 그림 %@개", "\(texts + images)", "\(texts)", "\(images)")))
        notes.append(.init(level: .ok, text: L("위치 · 순서 · 불투명도 · 숨김 그대로")))
        if hiddenCount > 0 { notes.append(.init(level: .ok, text: Lf("숨긴 레이어 %@개도 가져옴 (숨김 상태)", "\(hiddenCount)"))) }
        for f in missingFonts.sorted() { notes.append(.init(level: .changed, text: Lf("글꼴 \"%@\" 없음 → 기본 글꼴로 표시 (설치하면 바로 바뀜)", f))) }
        if !effects.isEmpty {
            notes.append(.init(level: .changed, text: Lf("레이어 효과 중 광선·경사·새틴·패턴 등은 빠짐: %@ — 타이틀 편집기에서 비슷하게 다시 줄 수 있음",
                                                         effects.prefix(4).joined(separator: ", "))))
        }
        if !blends.isEmpty { notes.append(.init(level: .changed, text: Lf("혼합 모드는 '보통'으로: %@", blends.prefix(4).joined(separator: ", ")))) }
        let styled = doc.layers.filter { $0.effectsBaked || ($0.text != nil && ($0.effects?.shadow != nil || $0.effects?.stroke != nil)) }.count
        if styled > 0 { notes.append(.init(level: .ok, text: Lf("레이어 스타일(그림자·획·색/그라디언트 오버레이) %@개 → 그대로 그림", "\(styled)"))) }
        let adj = doc.layers.filter { $0.isAdjustment }.map(\.name)
        if !adj.isEmpty { notes.append(.init(level: .changed, text: Lf("조정·칠 레이어 %@개는 빠짐 (색 보정은 그림에 반영되지 않음): %@", "\(adj.count)", adj.prefix(4).joined(separator: ", ")))) }
        if doc.layers.contains(where: { $0.hasMask || $0.clipped }) { notes.append(.init(level: .ok, text: L("레이어 마스크와 클리핑 마스크는 그림에 적용해 가져옴"))) }
        if doc.layers.contains(where: { $0.isSmartObject }) { notes.append(.init(level: .ok, text: L("고급 개체는 보이는 그림 그대로 가져옴"))) }
        if fields.isEmpty { notes.append(.init(level: .missing, text: L("가져올 레이어가 없습니다 (빈 PSD)"))) }
        if doc.width * 9 != doc.height * 16 {
            notes.append(.init(level: .changed, text: Lf("문서 크기 %@×%@ → 16:9 화면에 맞춤", "\(doc.width)", "\(doc.height)")))
        }
        return TitleImportResult(fields: fields, notes: notes, name: name)
    }

    // MARK: - AI / PDF

    private static func pdf(_ url: URL, uid: (String, String) -> String, name: String, extractText: Bool) throws -> TitleImportResult {
        guard let doc = PDFDocument(url: url), let page = doc.page(at: 0) else {
            throw NSError(domain: "HongMix", code: 1, userInfo: [NSLocalizedDescriptionKey:
                L("PDF로 읽을 수 없습니다. 일러스트레이터에서 'PDF 호환 파일 만들기'를 켜고 다시 저장해 주세요.")])
        }
        let box = page.bounds(for: .cropBox)
        let fit = Fit(width: box.width, height: box.height)
        // 3.0.1: keep the art vector — the file is copied and drawn as PDF at whatever size it is shown
        let folder = assetFolder(for: name)
        let file = folder.appendingPathComponent("art.pdf")
        try? FileManager.default.removeItem(at: file)
        if doc.pageCount > 1, let copy = page.copy() as? PDFPage {
            let one = PDFDocument()
            one.insert(copy, at: 0)
            guard one.write(to: file) else { throw CocoaError(.fileWriteUnknown) }
        } else {
            try FileManager.default.copyItem(at: url, to: file)
        }
        let r = fit.rect(CGRect(x: 0, y: 0, width: box.width, height: box.height))
        // experimental (off by default): one image per Acrobat layer, so each can be switched / animated on its own
        if UserDefaults.standard.bool(forKey: pdfLayersKey), let cg = page.pageRef {
            let layers = PDFTextStrip.layers(cg).filter(\.visible)
            if layers.count >= 2 {
                var fields: [TitleField] = []
                for l in layers {
                    let others = Set(PDFTextStrip.layers(cg).map(\.resource)).subtracting([l.resource])
                    guard let d = PDFTextStrip.strippedPage(cg, hiddenLayers: others, stripText: false) else { continue }
                    let lf = folder.appendingPathComponent("layer-\(fields.count + 1).pdf")
                    guard (try? d.write(to: lf, options: .atomic)) != nil else { continue }
                    var f = TitleField(id: uid(l.name.isEmpty ? "Layer\(fields.count + 1)" : l.name, "Source"), kind: .image,
                                       x: r.x, y: r.y, w: r.w, h: r.h)
                    f.imagePath = lf.path; f.stretch = true
                    fields.append(f)
                }
                if fields.count >= 2 {
                    try? FileManager.default.removeItem(at: file)
                    return TitleImportResult(fields: fields, notes: [
                        .init(level: .ok, text: Lf("실험 기능: Acrobat 레이어 %@개 → 레이어마다 벡터 그림", "\(fields.count)")),
                        .init(level: .changed, text: L("글자는 그림 그대로입니다 (레이어 모드에서는 텍스트 필드로 바꾸지 않음)"))], name: name)
                }
            }
        }
        var art = TitleField(id: uid(name, "Source"), kind: .image, x: r.x, y: r.y, w: r.w, h: r.h)
        art.imagePath = file.path
        art.stretch = true
        var fields = [art]
        var notes: [TitleImportNote] = [.init(level: .ok, text: L("대지 1 → 벡터 그림 (확대해도 선명)"))]
        if doc.pageCount > 1 { notes.append(.init(level: .changed, text: Lf("대지 %@개 중 첫 번째만 가져옴", "\(doc.pageCount)"))) }
        if extractText, let sel = page.selection(for: box) {
            var n = 0
            for line in sel.selectionsByLine() {
                let s = (line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !s.isEmpty else { continue }
                let b = line.bounds(for: page)
                // PDF space is y-up from the page bottom
                let top = CGRect(x: b.minX - box.minX, y: box.maxY - b.maxY, width: b.width, height: b.height)
                let rr = fit.rect(top)
                var f = TitleField(id: uid("Text\(n + 1)", "Text"), kind: .text, text: s, x: rr.x, y: rr.y,
                                   w: rr.w * 1.15 + 0.01, h: rr.h * 1.2)
                f.fontSize = rr.h * 0.82
                if let attr = line.attributedString, attr.length > 0 {
                    if let font = attr.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
                        f.fontName = font.familyName ?? f.fontName
                        f.bold = NSFontManager.shared.traits(of: font).contains(.boldFontMask)
                        f.fontSize = font.pointSize * fit.scale / 1080
                    }
                    if let c = (attr.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)?.usingColorSpace(.sRGB) {
                        f.color = hex(c.redComponent, c.greenComponent, c.blueComponent)
                    }
                }
                fields.append(f)
                n += 1
                if n >= 40 { break }
            }
            if n > 0 {
                notes.append(.init(level: .ok, text: Lf("글자 %@줄 → 텍스트 필드", "\(n)")))
                // the art without its own text, so the fields don't draw on top of the same words
                let all = (sel.selectionsByLine().filter { !($0.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).count
                if all <= n, let cg = page.pageRef, let clean = PDFTextStrip.strippedPage(cg),
                   (try? clean.write(to: file, options: .atomic)) != nil {
                    notes.append(.init(level: .ok, text: L("그림에서는 원래 글자를 빼서 두 번 겹쳐 보이지 않습니다")))
                } else {
                    notes.append(.init(level: .changed, text: L("그림에도 원래 글자가 남아 있습니다. 일러스트레이터에서 글자 레이어를 숨기고 저장하면 겹치지 않습니다.")))
                }
            } else {
                notes.append(.init(level: .changed, text: L("뽑을 수 있는 글자가 없습니다 (윤곽선으로 바뀐 글자)")))
            }
        }
        return TitleImportResult(fields: fields, notes: notes, name: name)
    }

    // MARK: - Lottie

    static func lottie(_ url: URL, uid: (String, String) -> String, name: String) throws -> TitleImportResult {
        let data = try Data(contentsOf: url)
        let comp: LottieComposition
        do { comp = try LottieComposition(data: data, baseURL: url.deletingLastPathComponent()) }
        catch {
            throw NSError(domain: "HongMix", code: 2, userInfo: [NSLocalizedDescriptionKey:
                L("Lottie(Bodymovin) 파일이 아닙니다. 애프터 이펙트에서 Bodymovin/LottieFiles로 JSON을 내보내 주세요.")])
        }
        let fit = Fit(width: comp.width, height: comp.height)
        let r = fit.rect(CGRect(x: 0, y: 0, width: comp.width, height: comp.height))
        let animID = uid(name, "Anim")
        var anim = TitleField(id: animID, kind: .lottie, x: r.x, y: r.y, w: r.w, h: r.h)
        anim.imagePath = stashLottie(url, name: name).path
        // TAKE / OUT points from the After Effects markers
        let fr = comp.frameRate
        func marker(_ names: [String]) -> Double? {
            comp.markers.first { m in names.contains { m.name.lowercased().contains($0) } }.map { ($0.frame - comp.inPoint) / fr }
        }
        var notes: [TitleImportNote] = []
        let inEnd = marker(["in", "take", "hold", "인"]) ?? (comp.markers.count >= 2 ? (comp.markers[0].frame - comp.inPoint) / fr : nil)
        let outStart = marker(["out", "아웃", "나가"]) ?? (comp.markers.count >= 2 ? (comp.markers[1].frame - comp.inPoint) / fr : nil)
        if let inEnd, inEnd > 0 { anim.mediaInEnd = inEnd }
        if let outStart, outStart > 0, outStart > anim.mediaInEnd { anim.mediaOutStart = outStart }
        anim.mediaHoldPlay = anim.mediaOutStart > anim.mediaInEnd   // 3.0.1: IN→OUT plays on air (AE-like); needs an OUT marker
        notes.append(.init(level: .ok, text: Lf("애니메이션 %@초 · %@fps · %@×%@", String(format: "%.2f", comp.duration),
                                                 "\(Int(fr.rounded()))", "\(Int(comp.width))", "\(Int(comp.height))")))
        if anim.mediaInEnd > 0 {
            notes.append(.init(level: .ok, text: Lf("TAKE = %@초에서 멈춤 · OUT = %@초부터 재생 (AE 마커)",
                                                     String(format: "%.2f", anim.mediaInEnd),
                                                     anim.mediaOutStart > 0 ? String(format: "%.2f", anim.mediaOutStart) : "—")))
        } else {
            notes.append(.init(level: .changed, text: L("마커 없음: 끝까지 재생 후 마지막 장면 유지 (편집기에서 멈춤·나가기 시점 지정)")))
        }
        var fields = [anim]
        for t in comp.textLayers {
            var f = TitleField(id: uid(t.name, "Text"), kind: .text, text: t.text, x: r.x + 0.02, y: r.y + r.h * 0.8, w: r.w * 0.4, h: 0.06)
            f.lottieField = animID
            f.lottieLayer = t.name
            f.color = ""                       // "" = the colour from After Effects
            fields.append(f)
        }
        if comp.textLayers.isEmpty {
            notes.append(.init(level: .changed, text: L("글자 레이어 없음 — 편집기에서 '＋ 텍스트'로 글자를 얹을 수 있습니다")))
        } else {
            notes.append(.init(level: .ok, text: Lf("글자 레이어 %@개 → 고칠 수 있고 데이터 연결 가능: %@", "\(comp.textLayers.count)",
                                                     comp.textLayers.map(\.name).prefix(6).joined(separator: ", "))))
        }
        var missingFonts = Set<String>()
        func walk(_ ls: [LottieLayer]) {
            for l in ls {
                if l.type == 5, let d = l.texts.first, !LottieRenderer.hasFont(d.font, comp: comp) { missingFonts.insert(comp.fonts[d.font]?.family ?? d.font) }
                if l.type == 0, let ref = l.refId, let sub = comp.precomps[ref] { walk(sub) }
            }
        }
        walk(comp.layers)
        for f in missingFonts.sorted() { notes.append(.init(level: .changed, text: Lf("글꼴 \"%@\" 없음 → 기본 글꼴로 표시 (설치하면 바로 바뀜)", f))) }
        for w in comp.warnings { notes.append(.init(level: .changed, text: Lf("지원하지 않는 AE 기능: %@ (빼고 그림)", w))) }
        return TitleImportResult(fields: fields, notes: notes, name: name)
    }

    // MARK: - Movie / PNG sequence

    /// In / Out timing and the graphic's box read from the movie's alpha (sampled ~10×/s).
    struct AlphaScan { var inEnd: Double; var outStart: Double; var box: CGRect?; var hasAlpha: Bool; var duration: Double }

    static func scanAlpha(_ url: URL, sequence: Bool) -> AlphaScan? {
        let cache = TitleMediaCache()
        var probe = TitleField(id: "probe", kind: .video, x: 0, y: 0, w: 1, h: 1)
        probe.imagePath = url.path
        let d = cache.duration(probe)
        guard d > 0 else { return nil }
        let step = max(1.0 / 30, min(0.1, d / 120))
        var samples: [(t: Double, cov: Double, box: CGRect)] = []
        let gw = 96, gh = 54
        guard let ctx = CGContext(data: nil, width: gw, height: gh, bitsPerComponent: 8, bytesPerRow: gw * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        var t = 0.0, opaque = true
        while t < d {
            if let img = cache.frame(probe, at: t) {
                if img.alphaInfo != .none && img.alphaInfo != .noneSkipLast && img.alphaInfo != .noneSkipFirst { opaque = false }
                ctx.clear(CGRect(x: 0, y: 0, width: gw, height: gh))
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: gw, height: gh))
                let px = ctx.data!.bindMemory(to: UInt8.self, capacity: gw * gh * 4)
                var n = 0, minX = gw, minY = gh, maxX = -1, maxY = -1
                for y in 0..<gh { for x in 0..<gw where px[(y * gw + x) * 4 + 3] > 24 {
                    n += 1; minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
                let box = maxX >= 0 ? CGRect(x: Double(minX) / Double(gw), y: Double(minY) / Double(gh),
                                             width: Double(maxX - minX + 1) / Double(gw), height: Double(maxY - minY + 1) / Double(gh)) : .null
                samples.append((t, Double(n) / Double(gw * gh), box))
            }
            t += step
        }
        guard let peak = samples.map(\.cov).max(), peak > 0 else { return AlphaScan(inEnd: 0, outStart: 0, box: nil, hasAlpha: !opaque, duration: d) }
        if opaque || peak > 0.995 { return AlphaScan(inEnd: 0, outStart: 0, box: nil, hasAlpha: false, duration: d) }
        let full = samples.filter { $0.cov >= peak * 0.97 }
        let inEnd = full.first?.t ?? 0, outStart = full.last?.t ?? 0
        let box = full.isEmpty ? nil : full[full.count / 2].box      // middle of the hold: the graphic at rest
        // a graphic that is complete only at the very end (no Out) or from the start (no In) gets no point
        return AlphaScan(inEnd: inEnd > step * 1.5 ? inEnd : 0,
                         outStart: outStart < d - step * 2.5 && outStart > inEnd ? outStart + step : 0,
                         box: box?.isNull == false ? box : nil, hasAlpha: true, duration: d)
    }

    private static func video(_ url: URL, uid: (String, String) -> String, name: String, sequence: Bool, newTitle: Bool) throws -> TitleImportResult {
        let vid = uid(name, "Video")
        var v = TitleField(id: vid, kind: .video, x: 0, y: 0, w: 1, h: 1)
        v.stretch = false
        guard let scan = scanAlpha(url, sequence: sequence) else {
            throw NSError(domain: "HongMix", code: 3, userInfo: [NSLocalizedDescriptionKey: L("영상을 열 수 없습니다 (지원하지 않는 코덱이거나 빈 폴더)")])
        }
        var notes: [TitleImportNote] = [.init(level: .ok, text: Lf("%@ — %@초", url.lastPathComponent, String(format: "%.2f", scan.duration)))]
        v.imagePath = stash(url, name: name, notes: &notes).path
        notes.append(scan.hasAlpha ? .init(level: .ok, text: L("투명 배경(알파) 있음 — 다른 화면 위에 얹힘"))
                                   : .init(level: .changed, text: L("알파 없음 — 화면 전체를 덮습니다 (배경 영상으로 쓰기 좋음)")))
        if scan.inEnd > 0 { v.mediaInEnd = scan.inEnd }
        if scan.outStart > 0 { v.mediaOutStart = scan.outStart }
        v.mediaHoldPlay = v.mediaOutStart > v.mediaInEnd   // no Out found: keep the IN freeze (the last frame may be faded out)
        if v.mediaInEnd > 0 || v.mediaOutStart > 0 {
            notes.append(.init(level: .ok, text: Lf("알파를 읽어 자동으로 찾음: 들어오기 끝 %@초 · 나가기 시작 %@초 (편집기에서 바꿀 수 있음)",
                                                     String(format: "%.2f", v.mediaInEnd),
                                                     v.mediaOutStart > 0 ? String(format: "%.2f", v.mediaOutStart) : "—")))
        }
        var fields = [v]
        if newTitle, scan.hasAlpha {
            // name + role on the graphic's own box, coming in as the graphic settles, leaving when its Out starts
            let b = scan.box ?? CGRect(x: 0.06, y: 0.74, width: 0.5, height: 0.16)
            var nameF = TitleField(id: uid("Name", "Text"), kind: .text, text: L("이름"),
                                  x: b.minX + b.width * 0.06, y: b.minY + b.height * 0.12, w: b.width * 0.88, h: b.height * 0.46,
                                  fontSize: max(0.03, min(0.07, b.height * 0.36)))
            var role = TitleField(id: uid("Role", "Text"), kind: .text, text: L("직함 / 설명"), color: "#E6ECF5",
                                  x: b.minX + b.width * 0.06, y: b.minY + b.height * 0.58, w: b.width * 0.88, h: b.height * 0.32,
                                  fontSize: max(0.022, min(0.045, b.height * 0.22)), bold: false)
            nameF.animIn = TitleAnimation.fade.rawValue; role.animIn = TitleAnimation.fade.rawValue
            nameF.inDelay = max(0, v.mediaInEnd - 0.25); role.inDelay = max(0, v.mediaInEnd - 0.15)
            nameF.inDuration = 0.3; role.inDuration = 0.3
            nameF.outDuration = 0.2; role.outDuration = 0.2
            nameF.shadow = true; role.shadow = true
            fields += [nameF, role]
            notes.append(.init(level: .ok, text: L("이름 · 직함 글자를 영상 그래픽 위에 자동 배치 (데이터 연결 가능)")))
        }
        return TitleImportResult(fields: fields, notes: notes, name: name)
    }
}
