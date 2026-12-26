import Foundation
import CoreText
import ImageIO
import UniformTypeIdentifiers

// 3.0.0 (experimental): GTImport.swift's intermediate document → a HongMix TitleDocument + an import report.
// Standalone-testable together with Titles.swift's model (tests/gtimport).

// MARK: - Report

struct GTReportItem: Equatable {
    enum Level: Int { case exact, approx, missing }
    var level: Level
    var text: String
}

struct GTReport: Equatable {
    var items: [GTReportItem] = []
    /// Estimated fidelity of the still picture, 0…100 (a guess from element kinds and what was approximated).
    var fidelity = 100
    func items(_ l: GTReportItem.Level) -> [GTReportItem] { items.filter { $0.level == l } }
    var hasProblems: Bool { items.contains { $0.level != .exact } }
}

struct GTImportResult {
    var document: TitleDocument
    var report: GTReport
    var thumbnail: Data?               // the file's own thumbnail.png
    var imageFiles: [URL]              // images written for this title (removed again if the import is cancelled)
}

// MARK: - Importer

enum GTImporter {
    /// Folder for imported images: ~/Library/Application Support/HongMix/Titles/GTImages
    static var imageFolder: URL { TitleLibrary.folder.appendingPathComponent("GTImages", isDirectory: true) }

    /// Family, full or PostScript name of an installed font (CoreText only: safe off the main thread).
    static func fontInstalled(_ name: String) -> Bool {
        if (CTFontManagerCopyAvailableFontFamilyNames() as? [String])?.contains(name) == true { return true }
        let f = CTFontCreateWithName(name as CFString, 12, nil)      // an unknown name gives a fallback font
        return [CTFontCopyFullName(f), CTFontCopyPostScriptName(f), CTFontCopyFamilyName(f)].contains { ($0 as String) == name }
    }

    /// Reads a .gtzip / .gtxml file. Heavy: call off the main thread.
    static func load(url: URL, imageFolder: URL = GTImporter.imageFolder,
                     fontExists: (String) -> Bool = GTImporter.fontInstalled) throws -> GTImportResult {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let size = attrs?[.size] as? Int, size > GTLimits.maxTotalBytes { throw GTImportError.unsafe("file size") }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let name = url.deletingPathExtension().lastPathComponent
        let pkg = url.pathExtension.lowercased() == "gtxml" ? try GTArchive.readXML(data, title: name)
                                                            : try GTArchive.read(data, title: name)
        return try convert(pkg, imageFolder: imageFolder, fontExists: fontExists)
    }

    // font substitutions (Windows / vMix fonts → what a Mac has); only used when the font isn't installed
    private static let fontFallbacks: [(String, [String])] = [
        ("source sans", ["Helvetica Neue"]), ("calibri", ["Helvetica Neue", "Avenir Next"]),
        ("segoe", ["Helvetica Neue"]), ("arial", ["Arial", "Helvetica Neue"]), ("open sans", ["Helvetica Neue"]),
        ("roboto", ["Helvetica Neue"]), ("tahoma", ["Verdana", "Helvetica Neue"]), ("consolas", ["Menlo"]),
        ("courier", ["Courier New", "Menlo"]), ("times", ["Times New Roman", "Georgia"]),
    ]

    static func substitute(_ name: String, fontExists: (String) -> Bool) -> (name: String, replaced: Bool) {
        if name.isEmpty { return ("Helvetica Neue", false) }
        if fontExists(name) { return (name, false) }
        let low = name.lowercased()
        for (key, options) in fontFallbacks where low.contains(key) {
            if let ok = options.first(where: fontExists) { return (ok, true) }
        }
        return ("Helvetica Neue", true)
    }

    /// GT's FontWeight → our weight name ("" for a plain regular is still written, so Light stays Light).
    static func weightName(_ s: String) -> String {
        let k = s.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        switch k {
        case "": return "regular"
        case "thin": return "thin"
        case "extralight", "ultralight": return "extralight"
        case "light": return "light"
        case "normal", "regular": return "regular"
        case "medium": return "medium"
        case "demibold", "semibold": return "semibold"
        case "bold": return "bold"
        case "extrabold", "ultrabold", "heavy": return "extrabold"
        case "black": return "black"
        default: return "regular"
        }
    }

    static func knownWeight(_ s: String) -> Bool {
        ["", "normal", "regular"].contains(s.lowercased()) || weightName(s) != "regular"
    }

    // MARK: images

    /// Validates and re-encodes an image as PNG (at most 2560 px on the long side).
    static func normalizedPNG(_ data: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) >= 1,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let pw = props[kCGImagePropertyPixelWidth] as? Int, let ph = props[kCGImagePropertyPixelHeight] as? Int,
              pw > 0, ph > 0, pw <= GTLimits.maxImageSide, ph <= GTLimits.maxImageSide, pw * ph <= 80_000_000
        else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: min(max(pw, ph), 2560)]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, cg, nil)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }

    // MARK: conversion

    static func convert(_ pkg: GTPackage, imageFolder: URL,
                        fontExists: (String) -> Bool = GTImporter.fontInstalled) throws -> GTImportResult {
        let gt = pkg.document
        let W = gt.width, H = gt.height
        var items: [GTReportItem] = []
        func add(_ l: GTReportItem.Level, _ s: String) { items.append(GTReportItem(level: l, text: s)) }

        var doc = TitleDocument(template: .titleCard)
        doc.name = pkg.title
        var fields: [TitleField] = []
        var used: Set<String> = []
        var penalties: [Double] = []
        var written: [URL] = []
        var imageByEntry: [String: String] = [:]        // zip entry → written file path
        let importID = String(UUID().uuidString.prefix(8)).lowercased()
        var fontCache: [String: Bool] = [:]
        let exists: (String) -> Bool = { n in
            if let c = fontCache[n] { return c }
            let r = fontExists(n); fontCache[n] = r; return r
        }

        func unique(_ base: String) -> String {
            var id = base, n = 2
            while used.contains(id) { id = base + "_\(n)"; n += 1 }
            used.insert(id)
            return id
        }
        func frac(_ v: Double, _ d: Double) -> Double { d > 0 ? v / d : 0 }

        // counters for the report
        var nText = 0, nShape = 0, nImage = 0, nTicker = 0, hidden = 0
        var unsupported: [String: Int] = [:]
        var fontNotes: [String: String] = [:]           // GT font → what replaced it
        var shadowNames: [String] = [], spacingNames: [String] = [], strokeNames: [String] = []
        var radialNames: [String] = [], textGradNames: [String] = [], bitmapNames: [String] = []
        var dashNames: [String] = [], sizeModeNames: [String] = [], anchorNames: [String] = []
        var justifyNames: [String] = [], tickerNames: [String] = [], sequenceNames: [String] = []
        var italicNames: [String] = [], otherShadowNames: [String] = [], strokeGradNames: [String] = []
        var weightNotes: Set<String> = []
        var missingImages: [String] = []
        var sampleNames: [String] = []
        var seqCount = 0, seqLayerNames: [String] = []
        var fieldOfElement: [String: Int] = [:]          // 3.0.1: GT element name → field index (per-element animations)
        var fieldsOfGroup: [String: (depth: Int, fields: [Int])] = [:]   // 3.0.1: GT Layer (group) name → the fields inside it

        for (index, e) in gt.elements.enumerated() {
            var penalty = 0.0
            let label = e.name.isEmpty ? "#\(index + 1)" : e.name
            var f: TitleField
            let w = e.w > 0 ? e.w : (e.kind == .text ? 300 : 100)
            let h = e.h > 0 ? e.h : (e.kind == .text ? max(20, e.fontSize * 1.3) : 100)
            func place(_ f: inout TitleField) {
                f.x = frac(e.x, W); f.y = frac(e.y, H); f.w = frac(w, W); f.h = frac(h, H)
                f.visible = e.visible && e.opacity > 0
                f.opacity = e.opacity > 0 && e.opacity < 1 ? e.opacity : 1
                f.rotation = e.rotation * 180 / .pi
            }
            if !(e.visible && e.opacity > 0) { hidden += 1 }
            if !e.anchor.isEmpty && e.anchor.lowercased() != "topleft" { anchorNames.append(label); penalty += 0.15 }
            for u in e.unsupported { unsupported[u, default: 0] += 1; penalty += 0.25 }
            if e.shadow && e.kind != .text && e.kind != .ticker { otherShadowNames.append(label); penalty += 0.1 }

            switch e.kind {
            case .text, .ticker:
                let isTicker = e.kind == .ticker
                f = TitleField(id: unique(((e.name.isEmpty ? (isTicker ? "Ticker" : "Text\(nText + 1)") : e.name)) + ".Text"),
                               kind: .text, mode: isTicker ? .ticker : .plain, x: 0, y: 0, w: 0.5, h: 0.1)
                f.text = e.text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                place(&f)
                let px = e.fontSize > 0 ? e.fontSize : 40
                f.fontSize = px / H
                let sub = substitute(e.fontFamily, fontExists: exists)
                f.fontName = sub.name
                if sub.replaced {
                    if !e.fontFamily.isEmpty { f.originalFont = e.fontFamily; fontNotes[e.fontFamily] = sub.name; penalty += 0.1 }
                }
                f.weight = weightName(e.fontWeight)
                if !knownWeight(e.fontWeight) { weightNotes.insert(e.fontWeight); penalty += 0.05 }
                if e.italic { italicNames.append(label); penalty += 0.1 }
                f.bold = ["bold", "extrabold", "black"].contains(f.weight)
                switch e.textAlign.lowercased() {
                case "center": f.align = "center"
                case "right": f.align = "right"
                case "justify", "justified": f.align = "left"; justifyNames.append(label); penalty += 0.05
                default: f.align = "left"
                }
                switch e.verticalAlign.lowercased() {
                case "center", "middle": f.valign = "center"
                case "bottom": f.valign = "bottom"
                default: f.valign = "top"
                }
                f.wrap = e.wrapText
                f.uppercase = e.uppercase
                if e.lineSpacing > 0 {
                    if e.lineSpacing <= 5 { f.lineSpacing = e.lineSpacing }
                    else { f.lineSpacing = min(4, max(0.5, e.lineSpacing / (px * 1.2))) }
                    spacingNames.append(label)
                }
                if let b = e.fill {
                    switch b.kind {
                    case .solid:
                        f.color = (b.color ?? GTColor(r: 1, g: 1, b: 1, a: 1)).hex
                    default:
                        if let c = b.stops.first?.color ?? b.color { f.color = c.hex }
                        textGradNames.append(label); penalty += 0.2
                    }
                } else {
                    f.color = "#FFFFFF"
                }
                if e.strokeThickness > 0, let sb = e.stroke, let sc = sb.color ?? sb.stops.first?.color, sc.a > 0 {
                    f.strokeColor = sc.hex
                    f.strokeWidth = min(20, max(1, e.strokeThickness / px * 100))
                    strokeNames.append(label)
                    if sb.kind != .solid { strokeGradNames.append(label); penalty += 0.1 }
                }
                f.shadow = e.shadow
                if e.shadow { shadowNames.append(label) }
                if isTicker {
                    tickerNames.append(label); penalty += 0.2
                    if !e.tickerDirection.isEmpty && e.tickerDirection.lowercased() != "left" { penalty += 0.1 }
                    if e.tickerSpeed > 0 { doc.tickerSpeed = min(1, max(0.02, e.tickerSpeed * 30 / W)) }
                    nTicker += 1
                    f.wrap = false
                    f.valign = "center"
                } else { nText += 1 }

            case .rectangle, .ellipse:
                let isEllipse = e.kind == .ellipse
                f = TitleField(id: unique((e.name.isEmpty ? "Shape\(nShape + 1)" : e.name) + ".Fill"), kind: .shape, x: 0, y: 0, w: 0.5, h: 0.1)
                place(&f)
                f.ellipse = isEllipse
                if let r = e.radius, r > 0, !isEllipse { f.cornerRadius = min(0.5, r / H) }
                f.color = "#00000000"
                if let b = e.fill {
                    switch b.kind {
                    case .solid:
                        f.color = (b.color ?? GTColor(r: 1, g: 1, b: 1, a: 1)).hex
                    case .linear:
                        let stops = b.stops
                        if stops.count >= 2 {
                            f.gradient = stops.map { TitleGradientStop(pos: $0.pos, color: $0.color.hex) }
                            f.color = stops.first!.color.hex
                            f.color2 = stops.last!.color.hex
                            f.gradX0 = b.start.x; f.gradY0 = b.start.y; f.gradX1 = b.end.x; f.gradY1 = b.end.y
                        } else if let c = stops.first?.color ?? b.color {
                            f.color = c.hex
                        }
                    case .radial:
                        let cs = b.stops.map(\.color)
                        if !cs.isEmpty {
                            let n = Double(cs.count)
                            f.color = GTColor(r: cs.map(\.r).reduce(0, +) / n, g: cs.map(\.g).reduce(0, +) / n,
                                              b: cs.map(\.b).reduce(0, +) / n, a: cs.map(\.a).reduce(0, +) / n).hex
                        } else if let c = b.color { f.color = c.hex }
                        radialNames.append(label); penalty += 0.25
                    case .bitmap, .other:
                        bitmapNames.append(label); penalty += 0.5
                    }
                } else if !e.hasFillProperty && e.stroke == nil {
                    penalty += 0                          // nothing to draw: a transparent box
                }
                if e.strokeThickness > 0, let sb = e.stroke, let sc = sb.color ?? sb.stops.first?.color, sc.a > 0 {
                    f.borderColor = sc.hex
                    f.borderWidth = e.strokeThickness / H
                    if sb.kind != .solid { strokeGradNames.append(label); penalty += 0.1 }
                    if e.dashed { dashNames.append(label); penalty += 0.05 }
                }
                nShape += 1

            case .image:
                f = TitleField(id: unique((e.name.isEmpty ? "Image\(nImage + 1)" : e.name) + ".Source"), kind: .image, x: 0, y: 0, w: 0.5, h: 0.1)
                place(&f)
                f.stretch = e.sizeMode.lowercased() == "stretch"
                if !e.sizeMode.isEmpty, !["stretch", "centered", "center", "uniform"].contains(e.sizeMode.lowercased()) {
                    sizeModeNames.append(label); penalty += 0.1
                }
                // 3.0.1: an image sequence becomes a looping video layer (PNG-sequence folder)
                let frames = GTArchive.sequenceEntries(e, doc: gt, names: Array(pkg.images.keys)).filter { pkg.images[$0] != nil }
                if frames.count > 1 {
                    let dir = imageFolder.appendingPathComponent("gt-\(importID)-seq-\(seqCount + 1)", isDirectory: true)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    var n = 0
                    for entry in frames {
                        guard let data = pkg.images[entry], let png = normalizedPNG(data) else { continue }
                        let u = dir.appendingPathComponent(String(format: "frame_%05d.png", n))
                        if (try? png.write(to: u, options: .atomic)) != nil { written.append(u); n += 1 }
                    }
                    if n > 1 {
                        seqCount += 1
                        f.kind = .video
                        f.imagePath = dir.path
                        f.mediaLoop = true
                        seqLayerNames.append(label)
                    }
                }
                if f.kind == .image, let src = e.imageSources.first {
                    if (gt.resourceFrames[GTParser.normKey(src)] ?? 1) > 1 || e.imageSources.count > 1 {
                        sequenceNames.append(label); penalty += 0.2
                    }
                    let entry = GTArchive.entryName(for: src, doc: gt, names: Array(pkg.images.keys))
                    if let entry, let data = pkg.images[entry] {
                        if let path = imageByEntry[entry] { f.imagePath = path }
                        else if let png = normalizedPNG(data) {
                            try? FileManager.default.createDirectory(at: imageFolder, withIntermediateDirectories: true)
                            let u = imageFolder.appendingPathComponent("gt-\(importID)-\(imageByEntry.count + 1).png")
                            if (try? png.write(to: u, options: .atomic)) != nil {
                                written.append(u)
                                imageByEntry[entry] = u.path
                                f.imagePath = u.path
                            }
                        }
                    }
                }
                if f.imagePath.isEmpty { missingImages.append(label); penalty += 0.6 }
                nImage += 1

            case .other(let name):
                unsupported["<\(name)>", default: 0] += 1
                continue
            }
            if sampleNames.count < 3 { sampleNames.append(f.id) }
            if !e.name.isEmpty, fieldOfElement[e.name.lowercased()] == nil { fieldOfElement[e.name.lowercased()] = fields.count }
            for (d, g) in e.layerPath.enumerated() where !g.isEmpty {
                var entry = fieldsOfGroup[g.lowercased()] ?? (d, [])
                entry.depth = max(entry.depth, d); entry.fields.append(fields.count)
                fieldsOfGroup[g.lowercased()] = entry
            }
            fields.append(f)
            penalties.append(min(1, penalty))
        }
        guard !fields.isEmpty else { throw GTImportError.empty }
        doc.fields = fields

        // layers
        if gt.layers > 0 { add(.approx, Lf("그룹 %@개를 펴서 위치만 유지했습니다 (그룹 이동·마스크는 사라짐)", "\(gt.layers)")) }
        if gt.layersScaled > 0 { add(.approx, Lf("안쪽 크기가 다른 그룹 %@개: 크기 변환은 적용하지 않았습니다", "\(gt.layersScaled)")) }
        if abs(W - 1920) > 0.5 || abs(H - 1080) > 0.5 {
            add(.approx, Lf("캔버스 %@를 1920×1080 비율로 변환했습니다", "\(Int(W))×\(Int(H))"))
        }

        // animations: the document-level in / out effect
        let (effect, seconds, inCount) = transition(gt.animations)
        let targets = AnimTargets(element: fieldOfElement, group: fieldsOfGroup)
        let perElement = applyElementAnimations(gt.animations, to: &doc.fields, targets: targets)
        let (loops, changes) = applyStoryboardExtras(gt.animations, to: &doc.fields, targets: targets)
        if loops > 0 { add(.approx, Lf("연속(Continuous) 애니메이션 %@개 → 필드 '반복' (숨쉬기·깜빡임·떠 있기 중 가까운 것)", "\(loops)")) }
        if changes > 0 { add(.approx, Lf("데이터 바뀔 때(DataChanging/DataChanged) %@개 → 필드 '데이터 바뀔 때' 애니메이션 (가장 가까운 효과, 지연·길이는 적용 안 함)", "\(changes)")) }
        if let effect {
            doc.inOutEffect = effect
            doc.animateSeconds = seconds
        }
        if perElement > 0 {
            add(.exact, Lf("요소별 들어오기·나가기 %@개 → 필드마다 지연 · 길이 그대로 (효과는 가장 가까운 것)", "\(perElement)"))
        } else if let effect {
            add(.approx, Lf("전환 애니메이션 %@개 → 문서 전체 '%@' 효과 1개 (%@초)", "\(inCount)", effect.label,
                            String(format: "%.1f", seconds)))
        }
        let moving = gt.animations.filter { (isTransition($0.storyboard) || $0.storyboard.lowercased().hasPrefix("datachang"))
            && isUsedKind($0.kind) && !["none", "hidden"].contains($0.kind.lowercased()) && !targets.fields($0.object).isEmpty }
        let turned = Set(moving.filter { !directionKept($0) }.map(\.object)).sorted()
        if !turned.isEmpty { add(.approx, Lf("애니메이션 방향은 가장 가까운 것으로 바꿨습니다: %@", names(turned))) }
        let eased = moving.filter { !$0.interpolation.isEmpty }.count
        if eased > 0 { add(.approx, Lf("가속 곡선(Interpolation) %@개는 HongMix 기본 곡선으로 바꿨습니다", "\(eased)")) }
        // `Hidden` in TransitionIn: GT shows these only when a page brings them in → imported hidden, by name
        var shownAtIn = Set<String>(), hiddenAtIn: [String] = []
        let ins = gt.animations.filter { $0.storyboard.lowercased() == "transitionin" }
        for a in ins where a.kind.lowercased() != "hidden" && a.kind.lowercased() != "none" { shownAtIn.insert(a.object.lowercased()) }
        for a in ins where a.kind.lowercased() == "hidden" && !shownAtIn.contains(a.object.lowercased()) {
            let hit = targets.fields(a.object).filter { doc.fields.indices.contains($0) }
            if hit.isEmpty { continue }
            for i in hit { doc.fields[i].visible = false }
            if !hiddenAtIn.contains(a.object) { hiddenAtIn.append(a.object) }
        }
        if !hiddenAtIn.isEmpty {
            add(.approx, Lf("GT에서 처음에 숨겨진 항목은 숨겨서 가져왔습니다 (타이틀 편집기의 눈 버튼으로 표시): %@", hiddenAtIn.joined(separator: ", ")))
        }
        // animations that lose something without any other line
        let kept = gt.animations.filter { (isTransition($0.storyboard) || isExtra($0.storyboard))
            && !["none", "hidden"].contains($0.kind.lowercased()) }
        let unmatched = kept.filter { targets.fields($0.object).isEmpty }.map { $0.object.isEmpty ? "?" : $0.object }
        if !unmatched.isEmpty { add(.missing, Lf("대상 요소를 찾지 못한 애니메이션 %@개: %@", "\(unmatched.count)", names(Set(unmatched).sorted()))) }
        let landed = kept.filter { !targets.fields($0.object).isEmpty && (isUsedKind($0.kind) || $0.storyboard.lowercased() == "continuous") }
        let perStage = Dictionary(grouping: landed, by: { "\($0.storyboard.lowercased())|\($0.object.lowercased())" })
        let stacked: [String] = perStage.values.filter { $0.count > 1 }.map { $0[0].object }
        if !stacked.isEmpty { add(.approx, Lf("한 요소의 같은 단계에 애니메이션이 여러 개면 하나만 씁니다: %@", names(Set(stacked).sorted()))) }
        let notText = kept.filter { a in a.storyboard.lowercased().hasPrefix("datachang")
            && targets.fields(a.object).contains { doc.fields.indices.contains($0) && doc.fields[$0].kind != .text } }.map(\.object)
        if !notText.isEmpty { add(.missing, Lf("데이터 바뀔 때 애니메이션은 글자에만 적용합니다: %@", names(Set(notText).sorted()))) }
        if !seqLayerNames.isEmpty { add(.exact, Lf("이미지 시퀀스 → 반복 재생 영상 레이어: %@", names(seqLayerNames))) }
        let other = Dictionary(grouping: gt.animations.filter { !isTransition($0.storyboard) && !isExtra($0.storyboard) }, by: { $0.storyboard })
        if !other.isEmpty {
            let kinds = Set(other.values.flatMap { $0.map(\.kind) }).sorted().joined(separator: ", ")
            let n = other.values.reduce(0) { $0 + $1.count }
            add(.missing, Lf("페이지 전환 등 %@개는 아직 지원하지 않습니다 (%@)", "\(n)", kinds))
        }
        let loose = gt.animations.filter { isTransition($0.storyboard) && !isUsedKind($0.kind) }
        if !loose.isEmpty {
            let kinds = Set(loose.map(\.kind)).sorted().joined(separator: ", ")
            add(.missing, Lf("요소별 애니메이션 종류를 알 수 없어 건너뜀: %@", kinds))
        }

        // exact / counts
        if nText > 0 { add(.exact, Lf("텍스트 %@개 (필드 이름 그대로: 예 %@)", "\(nText)", sampleNames.first { $0.hasSuffix(".Text") } ?? "Name.Text")) }
        if nShape > 0 { add(.exact, Lf("도형 %@개 (색·그라디언트·테두리)", "\(nShape)")) }
        if nImage - missingImages.count > 0 { add(.exact, Lf("이미지 %@개", "\(nImage - missingImages.count)")) }

        // approximations
        for (gtFont, ours) in fontNotes.sorted(by: { $0.key < $1.key }) {
            add(.approx, Lf("글꼴 %@은(는) 이 Mac에 없어 %@로 대체했습니다", gtFont, ours))
        }
        if !justifyNames.isEmpty { add(.approx, Lf("양쪽 맞춤은 왼쪽 맞춤으로: %@", names(justifyNames))) }
        if !spacingNames.isEmpty { add(.approx, Lf("줄 간격을 배율로 바꿨습니다: %@", names(spacingNames))) }
        if !strokeNames.isEmpty { add(.approx, Lf("글자 외곽선 두께는 비슷하게 맞췄습니다: %@", names(strokeNames))) }
        if !shadowNames.isEmpty { add(.approx, Lf("그림자는 HongMix 기본 그림자로 대체했습니다: %@", names(shadowNames))) }
        if !radialNames.isEmpty { add(.approx, Lf("방사형 그라디언트는 평균 단색으로 바꿨습니다: %@", names(radialNames))) }
        if !textGradNames.isEmpty { add(.approx, Lf("글자색 그라디언트는 첫 색 단색으로 바꿨습니다: %@", names(textGradNames))) }
        if !sizeModeNames.isEmpty { add(.approx, Lf("이미지 배치 방식은 비율 유지로 근사했습니다: %@", names(sizeModeNames))) }
        if !tickerNames.isEmpty { add(.approx, Lf("티커는 한 줄 왼쪽 스크롤로 근사했습니다: %@", names(tickerNames))) }
        if !anchorNames.isEmpty { add(.approx, Lf("기준점(Anchor)은 무시했습니다: %@", names(anchorNames))) }
        if !dashNames.isEmpty { add(.approx, Lf("점선 테두리는 실선으로: %@", names(dashNames))) }
        if hidden > 0 { add(.approx, Lf("보이지 않는 요소 %@개는 숨김 상태로 가져왔습니다", "\(hidden)")) }

        if !weightNotes.isEmpty { add(.approx, Lf("알 수 없는 글꼴 굵기는 보통으로 바꿨습니다: %@", names(weightNotes.sorted()))) }
        if !strokeGradNames.isEmpty { add(.approx, Lf("외곽선 그라디언트는 첫 색 단색으로 바꿨습니다: %@", names(strokeGradNames))) }

        // missing
        if !italicNames.isEmpty { add(.missing, Lf("기울임(Italic)은 지원하지 않아 바로 선 글자로 가져왔습니다: %@", names(italicNames))) }
        if !otherShadowNames.isEmpty { add(.missing, Lf("도형·이미지 그림자는 지원하지 않아 빠졌습니다: %@", names(otherShadowNames))) }
        if gt.layersRotated > 0 { add(.missing, Lf("회전한 그룹 %@개: 그룹 회전은 적용하지 않았습니다", "\(gt.layersRotated)")) }
        if !gt.layerEffects.isEmpty { add(.missing, Lf("그룹 효과는 지원하지 않아 빠졌습니다: %@", gt.layerEffects.sorted().joined(separator: ", "))) }
        for (u, n) in unsupported.sorted(by: { $0.key < $1.key }) {
            if u.hasPrefix("<") { add(.missing, Lf("알 수 없는 요소 %@ %@개를 건너뛰었습니다", u, "\(n)")) }
            else { add(.missing, Lf("%@ %@곳: 지원하지 않아 빠졌습니다", u, "\(n)")) }
        }
        for (u, n) in gt.unknownElements.sorted(by: { $0.key < $1.key }) {
            add(.missing, Lf("알 수 없는 요소 %@ %@개를 건너뛰었습니다", "<\(u)>", "\(n)"))
        }
        if !sequenceNames.isEmpty { add(.missing, Lf("이미지 시퀀스는 첫 장만 가져왔습니다: %@", names(sequenceNames))) }
        if !bitmapNames.isEmpty { add(.missing, Lf("이미지 채우기는 지원하지 않아 채우기 없이 가져왔습니다: %@", names(bitmapNames))) }
        if !missingImages.isEmpty { add(.missing, Lf("파일 안에서 이미지를 찾지 못했습니다: %@", names(missingImages))) }

        // fidelity: mean of the per-element scores, less a little for animations that couldn't be kept
        let mean = penalties.isEmpty ? 1 : penalties.map { 1 - $0 }.reduce(0, +) / Double(penalties.count)
        let skipped = gt.elements.count - fields.count
        let lost = Double(skipped) / Double(max(1, gt.elements.count))
        let fidelity = Int((max(0, mean * (1 - lost)) * 100).rounded())

        return GTImportResult(document: doc, report: GTReport(items: items, fidelity: min(100, max(0, fidelity))),
                              thumbnail: pkg.thumbnail.flatMap(normalizedPNG), imageFiles: written)
    }

    private static func names(_ n: [String]) -> String {
        let head = n.prefix(4).joined(separator: ", ")
        return n.count > 4 ? head + " …" : head
    }

    // MARK: animations

    private static func isTransition(_ s: String) -> Bool {
        let l = s.lowercased()
        return l == "transitionin" || l == "transitionout"
    }
    private static let mappedKinds: Set<String> = ["fade", "fly", "expand", "reveal", "zoomfade", "zoom", "none", "hidden"]
    private static func isUsedKind(_ k: String) -> Bool { mappedKinds.contains(k.lowercased()) }

    /// 3.0.1: per-element In/Out (kind, delay, duration) onto the fields, when the elements don't all move alike.
    /// Returns how many animations were applied (0 = the document-wide effect is enough, nothing changed).
    /// 3.0.1: where a GT animation lands. An element name → that field; a Layer (group) name → every field inside it
    /// (GT moves the whole group). Order of application: outer group, inner group, the element's own (the most specific wins).
    struct AnimTargets {
        var element: [String: Int] = [:]
        var group: [String: (depth: Int, fields: [Int])] = [:]
        func fields(_ object: String) -> [Int] {
            let k = object.lowercased()
            if let i = element[k] { return [i] }
            return group[k]?.fields ?? []
        }
        /// higher = applied later = wins
        func rank(_ object: String) -> Int {
            let k = object.lowercased()
            return element[k] != nil ? 1_000_000 : (group[k]?.depth ?? -1)
        }
        func sorted(_ anims: [GTAnimation]) -> [GTAnimation] {
            anims.enumerated().sorted { (a, b) in
                let ra = rank(a.element.object), rb = rank(b.element.object)
                return ra != rb ? ra < rb : a.offset < b.offset
            }.map(\.element)
        }
    }

    static func applyElementAnimations(_ anims: [GTAnimation], to fields: inout [TitleField], targets: AnimTargets) -> Int {
        // `Hidden` beside another TransitionIn only says that the element starts hidden: that In does it, whatever the order in the file
        let comesIn = Set(anims.filter { $0.storyboard.lowercased() == "transitionin" && isUsedKind($0.kind) && !["none", "hidden"].contains($0.kind.lowercased()) }
            .map { $0.object.lowercased() })
        let usable = targets.sorted(anims.filter {
            isTransition($0.storyboard) && isUsedKind($0.kind) && !targets.fields($0.object).isEmpty
                && !($0.storyboard.lowercased() == "transitionin" && $0.kind.lowercased() == "hidden" && comesIn.contains($0.object.lowercased()))
        })
        let ins = usable.filter { $0.storyboard.lowercased() == "transitionin" }
        let sigs = Set(ins.map { "\($0.kind.lowercased())|\($0.direction.lowercased())|\($0.delay)|\($0.duration)" })
        let outs = usable.filter { $0.storyboard.lowercased() == "transitionout" }
        guard sigs.count > 1 || ins.contains(where: { $0.delay > 0 }) || !outs.isEmpty && Set(outs.map { "\($0.kind)|\($0.direction)|\($0.delay)|\($0.duration)" }).count > 1
                || outs.contains(where: { $0.delay > 0 }) || !ins.isEmpty && !outs.isEmpty && Set(ins.map(\.duration)) != Set(outs.map(\.duration))
                || !ins.isEmpty && !outs.isEmpty && Set(ins.map(effect(for:))) != Set(outs.map(effect(for:)))   // Out differs from In
        else { return 0 }
        // as in GT, an element without its own In / Out just appears / disappears
        for i in fields.indices { fields[i].animIn = "none"; fields[i].animOut = "none" }
        for a in usable {
            let eff = effect(for: a)
            for i in targets.fields(a.object) where fields.indices.contains(i) {
                if a.storyboard.lowercased() == "transitionin" {
                    fields[i].animIn = eff; fields[i].inDelay = max(0, a.delay); fields[i].inDuration = max(0.05, a.duration)
                } else {
                    fields[i].animOut = eff; fields[i].outDelay = max(0, a.delay); fields[i].outDuration = max(0.05, a.duration)
                }
            }
        }
        return usable.count
    }

    static func isExtra(_ storyboard: String) -> Bool {
        let l = storyboard.lowercased()
        return l == "continuous" || l == "datachanging" || l == "datachanged"
    }

    /// 3.0.1: Continuous → the field's loop; DataChanging / DataChanged → its "when the data changes" effect.
    static func applyStoryboardExtras(_ anims: [GTAnimation], to fields: inout [TitleField], targets: AnimTargets) -> (Int, Int) {
        var loops = 0, changes = Set<Int>()
        for a in targets.sorted(anims) {
            let hit = targets.fields(a.object).filter { fields.indices.contains($0) }
            if hit.isEmpty { continue }
            if a.storyboard.lowercased() == "continuous" { loops += 1 }
            for i in hit {
            switch a.storyboard.lowercased() {
            case "continuous":
                let k = a.kind.lowercased()
                fields[i].animLoop = k.contains("blink") || k.contains("fade") || k.contains("flash") || k.contains("opacity") ? "blink"
                                   : k.contains("fly") || k.contains("move") || k.contains("slide") ? "float" : "pulse"
            case "datachanged", "datachanging":
                guard fields[i].kind == .text else { continue }
                // the DataChanged (new text in) effect wins over DataChanging (old text out)
                if a.storyboard.lowercased() == "datachanged" || fields[i].animChange.isEmpty {
                    let e = effect(for: a)
                    fields[i].animChange = e == "none" ? "cross" : e
                }
                changes.insert(i)
            default: continue
            }
            }
        }
        return (loops, changes.count)
    }

    static func effect(for a: GTAnimation) -> String {
        switch a.kind.lowercased() {
        case "none", "hidden": return "none"
        case "fly":                                                // Direction = the side it comes from
            let d = a.direction.lowercased()
            if d.contains("top") { return TitleAnimation.slideDown.rawValue }
            if d.contains("bottom") || d.contains("up") || d.contains("down") { return TitleAnimation.slideUp.rawValue }
            return (d.contains("right") ? TitleAnimation.slideRight : .slideLeft).rawValue
        case "expand", "reveal":                                   // Direction = the edge it grows from (left when absent)
            switch a.direction.lowercased() {
            case "right": return TitleAnimation.wipeFromRight.rawValue
            case "bottom": return TitleAnimation.wipeFromBottom.rawValue
            case "top": return TitleAnimation.wipeFromTop.rawValue
            default: return TitleAnimation.wipe.rawValue
            }
        case "zoom", "zoomfade": return TitleAnimation.pop.rawValue
        default: return TitleAnimation.fade.rawValue
        }
    }

    /// false = `effect(for:)` had to use another direction than the file's (the report says so).
    static func directionKept(_ a: GTAnimation) -> Bool {
        let d = a.direction.lowercased()
        switch a.kind.lowercased() {
        case "expand", "reveal": return ["", "left", "right", "bottom", "top"].contains(d)
        case "fly": return ["", "left", "right", "bottom", "top"].contains(d)
        default: return true
        }
    }

    /// The document's one in/out effect from its TransitionIn animations (nil = none in the file).
    static func transition(_ anims: [GTAnimation]) -> (TitleAnimation?, Double, Int) {
        let ins = anims.filter { $0.storyboard.lowercased() == "transitionin" && !["none", "hidden"].contains($0.kind.lowercased()) }
        guard !ins.isEmpty else { return (nil, 0.4, 0) }
        let kinds = Set(ins.map { $0.kind.lowercased() })
        var effect: TitleAnimation = .fade
        if let fly = ins.first(where: { $0.kind.lowercased() == "fly" }) {
            effect = TitleAnimation(rawValue: Self.effect(for: fly)) ?? .slideLeft
        } else if let grow = ins.first(where: { ["expand", "reveal"].contains($0.kind.lowercased()) }) {
            effect = TitleAnimation(rawValue: Self.effect(for: grow)) ?? .wipe
        } else if kinds.contains("zoom") || kinds.contains("zoomfade") {
            effect = .pop
        }
        let end = ins.map { $0.delay + max(0.05, $0.duration) }.max() ?? 0.4
        return (effect, min(2, max(0.2, end)), ins.count)
    }
}
