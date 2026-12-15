import Foundation
import CoreGraphics
import ImageIO

// 3.0.1 — more import formats for H Titles, all read by HongMix's own code (no After Effects needed):
//   • vMix GT (.gtzip / .gtxml) through the same drop as everything else
//   • MOGRT (Premiere / AE Motion Graphics template): its Essential Graphics controls → fields
//   • .htitle (folder written by "H Title Exporter for After Effects"): editable text layers with their
//     keyframes, image layers, In/Hold/Out markers, plus the rest of the comp rendered with alpha
//   • EPS: macOS 14+ can no longer convert PostScript, so it is refused with what to do instead.

extension TitleMediaImport {

    // MARK: - vMix GT

    static func gt(_ url: URL, uid: (String, String) -> String, name: String) throws -> TitleImportResult {
        let r = try GTImporter.load(url: url)
        var notes: [TitleImportNote] = []
        for i in r.report.items {
            notes.append(.init(level: i.level == .exact ? .ok : i.level == .approx ? .changed : .missing, text: i.text))
        }
        // fresh ids when added to an existing title (vMix names like Name.Text stay when free)
        var fields = r.document.fields
        for k in fields.indices { fields[k].id = uid(fields[k].id.components(separatedBy: ".").first ?? "Layer",
                                                     fields[k].id.components(separatedBy: ".").dropFirst().joined(separator: ".").isEmpty
                                                        ? "Text" : fields[k].id.components(separatedBy: ".").dropFirst().joined(separator: ".")) }
        var res = TitleImportResult(fields: fields, notes: notes, name: name)
        var doc = r.document
        doc.fields = fields
        res.document = doc
        return res
    }

    // MARK: - EPS

    static func eps(_ url: URL) throws -> TitleImportResult {
        throw NSError(domain: "HongMix", code: 4, userInfo: [NSLocalizedDescriptionKey:
            L("EPS는 macOS 14부터 Mac이 직접 읽지 못합니다. 일러스트레이터에서 PDF(또는 AI, 'PDF 호환 파일 만들기' 켬)로 저장해 끌어다 놓으세요. 벡터 그대로 들어옵니다.")])
    }

    // MARK: - MOGRT

    static func mogrt(_ url: URL, uid: (String, String) -> String, name: String) throws -> TitleImportResult {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let size = (attrs?[.size] as? NSNumber)?.int64Value, size > 1_500_000_000 { throw CocoaError(.fileReadTooLarge) }
        guard let zip = Zip(try Data(contentsOf: url, options: .mappedIfSafe)) else {
            throw NSError(domain: "HongMix", code: 5, userInfo: [NSLocalizedDescriptionKey: L("MOGRT 파일이 아니거나 손상되었습니다")])
        }
        var notes: [TitleImportNote] = []
        var fields: [TitleField] = []
        let folder = assetFolder(for: name)
        let names = zip.names.filter { !$0.hasSuffix("/") && !$0.contains("..") && !$0.hasPrefix("/") }

        // background: a preview movie if the template carries one, else its poster image
        let movie = names.first { ["mp4", "mov", "m4v"].contains(($0 as NSString).pathExtension.lowercased()) }
        let poster = names.filter { ["png", "jpg", "jpeg"].contains(($0 as NSString).pathExtension.lowercased()) }
            .max { (zip.file($0)?.count ?? 0) < (zip.file($1)?.count ?? 0) }
        if let m = movie, let d = zip.file(m) {
            let f = folder.appendingPathComponent((m as NSString).lastPathComponent)
            try d.write(to: f)
            var v = TitleField(id: uid(name, "Video"), kind: .video, x: 0, y: 0, w: 1, h: 1)
            v.imagePath = f.path
            fields.append(v)
            notes.append(.init(level: .changed, text: Lf("미리보기 영상 %@ → 배경 영상 (원래 그래픽 대신)", (m as NSString).lastPathComponent)))
        } else if let p = poster, let d = zip.file(p) {
            let f = folder.appendingPathComponent((p as NSString).lastPathComponent)
            try d.write(to: f)
            var i = TitleField(id: uid(name, "Poster"), kind: .image, x: 0, y: 0, w: 1, h: 1)
            i.imagePath = f.path
            fields.append(i)
            notes.append(.init(level: .changed, text: Lf("포스터 그림 %@ → 정지 배경 (움직임 없음)", (p as NSString).lastPathComponent)))
        }

        // Essential Graphics controls
        guard let defName = names.first(where: { ($0 as NSString).lastPathComponent.lowercased() == "definition.json" }),
              let defData = zip.file(defName),
              let root = try? JSONSerialization.jsonObject(with: defData) else {
            throw NSError(domain: "HongMix", code: 5, userInfo: [NSLocalizedDescriptionKey: L("MOGRT 안에 definition.json이 없습니다")])
        }
        let controls = mogrtControls(root)
        var row = 0, skipped: [String] = []
        for c in controls {
            switch c.value {
            case .text(let s):
                var f = TitleField(id: uid(c.name, "Text"), kind: .text, text: s, x: 0.08, y: 0.70 + Double(row) * 0.075, w: 0.6, h: 0.065)
                f.fontSize = row == 0 ? 0.05 : 0.035
                f.bold = row == 0
                fields.append(f)
                row += 1
            case .color(let r, let g, let b):
                var f = TitleField(id: uid(c.name, "Fill"), kind: .shape, x: 0.06, y: 0.69, w: 0.64, h: max(0.08, 0.075 * Double(max(1, row))))
                f.color = hex(r, g, b)
                f.opacity = 0
                f.visible = false
                fields.append(f)
                notes.append(.init(level: .changed, text: Lf("색 \"%@\" → 색 필드 (숨김, 데이터 연결용)", c.name)))
            case .other(let kind):
                skipped.append("\(c.name) (\(kind))")
            }
        }
        if row > 0 {
            notes.insert(.init(level: .ok, text: Lf("Essential Graphics 글자 %@개 → 고칠 수 있는 텍스트 필드 (이름·기본값 그대로)", "\(row)")), at: 0)
            notes.append(.init(level: .changed, text: L("MOGRT에는 글자 위치 정보가 없어 하단 기본 자리에 놓았습니다. 편집기에서 옮기세요.")))
        }
        for s in skipped { notes.append(.init(level: .missing, text: Lf("항목 %@ — 아직 못 씀", s))) }
        notes.append(.init(level: .missing, text: L("MOGRT 안의 애프터 이펙트 그래픽은 AE 없이는 그릴 수 없습니다. 디자인과 움직임까지 쓰려면 'H 타이틀 내보내기 (After Effects용)'나 Lottie로 내보내세요.")))
        return TitleImportResult(fields: fields, notes: notes, name: name)
    }

    enum MogrtValue { case text(String), color(Double, Double, Double), other(String) }

    /// Every `clientControls` entry (nested groups included) → name + value, tolerant of the field spelling
    /// differences between Premiere and After Effects templates.
    static func mogrtControls(_ root: Any) -> [(name: String, value: MogrtValue)] {
        var out: [(String, MogrtValue)] = []
        func str(_ v: Any?) -> String? {
            if let s = v as? String { return s }
            if let d = v as? [String: Any] {
                if let db = d["strDB"] as? [[String: Any]] {
                    let en = db.first { ($0["localeString"] as? String)?.hasPrefix("en") == true } ?? db.first
                    return en?["str"] as? String
                }
                return str(d["str"]) ?? str(d["textEditValue"]) ?? str(d["value"])
            }
            return nil
        }
        func walk(_ v: Any) {
            if let d = v as? [String: Any] {
                if let cs = d["clientControls"] as? [Any] {
                    for c in cs {
                        guard let cd = c as? [String: Any] else { continue }
                        let name = str(cd["uiName"]) ?? str(cd["name"]) ?? "Field"
                        let val = cd["value"]
                        if let nested = cd["clientControls"] { walk(["clientControls": nested]) ; continue }
                        if let arr = val as? [Double], arr.count >= 3, arr.allSatisfy({ $0 >= 0 && $0 <= 1.0001 }) {
                            let rgb = arr.count == 4 ? Array(arr.suffix(3)) : Array(arr.prefix(3))
                            out.append((name, .color(rgb[0], rgb[1], rgb[2])))
                        } else if let s = str(val) ?? str(cd["textEditValue"]) {
                            out.append((name, .text(s)))
                        } else {
                            let t = (cd["type"] as? Int).map { "type \($0)" } ?? "?"
                            out.append((name, .other(t)))
                        }
                    }
                    return
                }
                for (_, x) in d { walk(x) }
            } else if let a = v as? [Any] { for x in a { walk(x) } }
        }
        walk(root)
        return out
    }

    // MARK: - .htitle (H Title Exporter for After Effects)

    /// Reads `<name>.htitle/title.json` and turns the editable layers into a Lottie composition HongMix draws
    /// itself (keyframes kept), with the non-editable rest of the comp as a movie or PNG-sequence layer behind.
    static func htitle(_ url: URL, uid: (String, String) -> String, name: String) throws -> TitleImportResult {
        let jsonURL = url.appendingPathComponent("title.json")
        guard let data = try? Data(contentsOf: jsonURL),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (j["format"] as? String) == "htitle" else {
            throw NSError(domain: "HongMix", code: 6, userInfo: [NSLocalizedDescriptionKey:
                L("H 타이틀 패키지가 아닙니다 (title.json 없음). After Effects에서 'H 타이틀 내보내기'로 다시 내보내세요.")])
        }
        let fm = FileManager.default
        let W = (j["width"] as? Double) ?? 1920, H = (j["height"] as? Double) ?? 1080
        let fps = max(1, (j["fps"] as? Double) ?? 30)
        let dur = max(1.0 / fps, (j["duration"] as? Double) ?? 5)
        let markers = j["markers"] as? [String: Any] ?? [:]
        let mIn = (markers["in"] as? Double) ?? 0, mOut = (markers["out"] as? Double) ?? 0
        let title = (j["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? name
        let dir = assetFolder(for: title)
        var notes: [TitleImportNote] = []

        // copy the package (files + background render) so the title owns it
        for item in (try? fm.contentsOfDirectory(atPath: url.path)) ?? [] where !item.hasPrefix(".") {
            try? fm.copyItem(at: url.appendingPathComponent(item), to: dir.appendingPathComponent(item))
        }

        var assets: [[String: Any]] = []
        var layers: [[String: Any]] = []               // Lottie order: first = front
        var fonts: [[String: Any]] = []
        var textCount = 0, imageCount = 0
        let src = (j["layers"] as? [[String: Any]]) ?? []
        for (i, l) in src.enumerated().reversed() {     // file order is back → front
            let type = (l["type"] as? String) ?? ""
            let lname = (l["name"] as? String) ?? "Layer \(i + 1)"
            let ip = ((l["inPoint"] as? Double) ?? 0) * fps, op = ((l["outPoint"] as? Double) ?? dur) * fps
            var layer: [String: Any] = ["ddd": 0, "ind": i + 1, "nm": lname, "ip": ip, "op": op, "st": 0, "sr": 1,
                                        "ks": htitleTransform(l, fps: fps)]
            switch type {
            case "text":
                let font = (l["font"] as? String) ?? "HelveticaNeue"
                if !fonts.contains(where: { ($0["fName"] as? String) == font }) {
                    fonts.append(["fName": font, "fFamily": (l["family"] as? String) ?? font, "fStyle": (l["style"] as? String) ?? "Regular", "ascent": 75])
                }
                let just = ["left": 0, "right": 1, "center": 2][(l["justify"] as? String) ?? "left"] ?? 0
                let size = (l["size"] as? Double) ?? 60
                var doc: [String: Any] = ["s": size, "f": font, "t": (l["text"] as? String) ?? "", "j": just,
                                          "tr": (l["tracking"] as? Double) ?? 0, "lh": (l["leading"] as? Double) ?? size * 1.2,
                                          "fc": (l["color"] as? [Double]) ?? [1, 1, 1]]
                if let b = l["box"] as? [Double], b.count == 4 { doc["sz"] = [b[2], b[3]]; doc["ps"] = [b[0], b[1]] }
                if let sc = l["strokeColor"] as? [Double], let sw = l["strokeWidth"] as? Double, sw > 0 { doc["sc"] = sc; doc["sw"] = sw }
                layer["ty"] = 5
                layer["t"] = ["d": ["k": [["s": doc, "t": 0]]], "a": [], "p": [:], "m": ["g": 1, "a": ["a": 0, "k": [0, 0]]]]
                textCount += 1
            case "image":
                guard let file = l["file"] as? String, !file.contains(".."), !file.hasPrefix("/"),
                      fm.fileExists(atPath: dir.appendingPathComponent(file).path) else {
                    notes.append(.init(level: .missing, text: Lf("이미지 레이어 \"%@\" — 파일 없음", lname))); continue
                }
                let id = "img_\(i)"
                let fu = URL(fileURLWithPath: file)
                var a: [String: Any] = ["id": id, "u": fu.deletingLastPathComponent().relativePath == "." ? "" : fu.deletingLastPathComponent().relativePath + "/",
                                        "p": fu.lastPathComponent, "e": 0]
                if let s = CGImageSourceCreateWithURL(dir.appendingPathComponent(file) as CFURL, nil),
                   let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] {
                    a["w"] = p[kCGImagePropertyPixelWidth] ?? 0; a["h"] = p[kCGImagePropertyPixelHeight] ?? 0
                }
                assets.append(a)
                layer["ty"] = 2; layer["refId"] = id
                imageCount += 1
            default:
                notes.append(.init(level: .missing, text: Lf("레이어 \"%@\" (%@) — 모르는 종류", lname, type))); continue
            }
            layers.append(layer)
        }
        var lottieMarkers: [[String: Any]] = []
        if mIn > 0 { lottieMarkers.append(["tm": mIn * fps, "cm": "TAKE", "dr": 0]) }
        if mOut > 0 { lottieMarkers.append(["tm": mOut * fps, "cm": "OUT", "dr": 0]) }
        let lottieJSON: [String: Any] = ["v": "5.7.0", "fr": fps, "ip": 0, "op": dur * fps, "w": W, "h": H, "nm": title, "ddd": 0,
                                     "assets": assets, "fonts": ["list": fonts], "markers": lottieMarkers, "layers": layers]
        let animURL = dir.appendingPathComponent("editable.json")
        try JSONSerialization.data(withJSONObject: lottieJSON).write(to: animURL)

        var fields: [TitleField] = []
        // the non-editable rest, rendered by AE with alpha
        if let bg = (j["background"] as? [String: Any])?["file"] as? String, !bg.contains(".."), !bg.hasPrefix("/") {
            let bu = dir.appendingPathComponent(bg)
            if fm.fileExists(atPath: bu.path) {
                let fit = Fit(width: W, height: H)
                let r = fit.rect(CGRect(x: 0, y: 0, width: W, height: H))
                var v = TitleField(id: uid(title, "Graphics"), kind: .video, x: r.x, y: r.y, w: r.w, h: r.h)
                v.imagePath = bu.path
                v.stretch = true
                if mIn > 0 { v.mediaInEnd = mIn }
                if mOut > mIn { v.mediaOutStart = mOut }
                v.mediaHoldPlay = v.mediaOutStart > v.mediaInEnd   // 3.0.1: IN→OUT plays on air (AE-like); no OUT marker = IN freeze, never the faded last frame
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: bu.path, isDirectory: &isDir), isDir.boolValue { v.mediaRate = fps }
                fields.append(v)
                notes.append(.init(level: .ok, text: Lf("나머지 그래픽 → AE가 렌더한 알파 영상 (%@)", bg)))
            } else {
                notes.append(.init(level: .missing, text: Lf("배경 렌더 %@ 없음 — AE 렌더가 끝났는지 확인하세요", bg)))
            }
        }
        if !layers.isEmpty {
            var r = try TitleMediaImport.lottie(animURL, uid: uid, name: title)
            // the generated JSON is ours: drop the Lottie importer's generic notes about it, keep font notes
            r.notes.removeAll { $0.level == .ok }
            // 3.0.1: AE Drop Shadow / Glow on a text layer → the field's own shadow / glow (text stays editable)
            for l in src where (l["type"] as? String) == "text" {
                let lname = (l["name"] as? String) ?? ""
                for i in r.fields.indices where r.fields[i].kind == .text && (r.fields[i].id == lname + ".Text" || r.fields[i].id.hasPrefix(lname + ".")) {
                    if l["shadow"] is [String: Any] { r.fields[i].shadow = true }
                    if let g = l["glow"] as? [String: Any] {
                        let c = (l["color"] as? [Double]) ?? [1, 1, 1]
                        r.fields[i].glowColor = TitleMediaImport.hex(c.count > 0 ? c[0] : 1, c.count > 1 ? c[1] : 1, c.count > 2 ? c[2] : 1)
                        let size = max(1, (l["size"] as? Double) ?? 60)
                        r.fields[i].glowSize = min(1, max(0.05, ((g["radius"] as? Double) ?? 10) / size))
                    }
                }
            }
            fields += r.fields
            notes += r.notes
        }
        notes.insert(.init(level: .ok, text: Lf("고칠 수 있는 글자 레이어 %@개 · 이미지 레이어 %@개 (키프레임 그대로)", "\(textCount)", "\(imageCount)")), at: 0)
        if mIn > 0 || mOut > 0 {
            notes.insert(.init(level: .ok, text: Lf("구간: 들어오기 0–%@초 · 머무르기 · 나가기 %@초부터 (AE 마커)",
                                                     String(format: "%.2f", mIn), mOut > 0 ? String(format: "%.2f", mOut) : "—")), at: 1)
        }
        for w in (j["warnings"] as? [String]) ?? [] { notes.append(.init(level: .changed, text: w)) }
        return TitleImportResult(fields: fields, notes: notes, name: title)
    }

    /// Lottie transform from an .htitle layer: each property is a constant or a list of [t, v…] keys (seconds).
    private static func htitleTransform(_ l: [String: Any], fps: Double) -> [String: Any] {
        func prop(_ key: String, _ def: [Double]) -> [String: Any] {
            if let keys = l[key] as? [[Double]], keys.count > 1, keys.allSatisfy({ $0.count == def.count + 1 }) {
                let easeKeys = (l[key + "Ease"] as? [String]) ?? []
                let bezKeys = (l[key + "Bez"] as? [Any]) ?? []     // 3.0.1: AE's own speed graph per segment
                var k: [[String: Any]] = []
                for (n, kf) in keys.enumerated() {
                    var e: [String: Any] = ["t": kf[0] * fps, "s": Array(kf.dropFirst())]
                    if n < keys.count - 1 {
                        if n < bezKeys.count, (bezKeys[n] as? String) == "hold" {
                            e["h"] = 1
                        } else if n < bezKeys.count, let b = bezKeys[n] as? [Double], b.count == 4, b.allSatisfy({ $0.isFinite }) {
                            e["o"] = ["x": [min(1, max(0, b[0]))], "y": [b[1]]]
                            e["i"] = ["x": [min(1, max(0, b[2]))], "y": [b[3]]]
                        } else {
                            let linear = n < easeKeys.count && easeKeys[n] == "linear"
                            e["o"] = ["x": [linear ? 0.0 : 0.333], "y": [linear ? 0.0 : 0.0]]
                            e["i"] = ["x": [linear ? 1.0 : 0.667], "y": [1.0]]
                        }
                    }
                    k.append(e)
                }
                return ["a": 1, "k": k]
            }
            if let keys = l[key] as? [[Double]], let first = keys.first, first.count == def.count + 1 {
                return ["a": 0, "k": Array(first.dropFirst())]
            }
            if let v = l[key] as? [Double], v.count == def.count { return ["a": 0, "k": v] }
            if let v = l[key] as? Double, def.count == 1 { return ["a": 0, "k": v] }
            return ["a": 0, "k": def.count == 1 ? def[0] as Any : def]
        }
        return ["a": prop("anchor", [0, 0]), "p": prop("position", [0, 0]), "s": prop("scale", [100, 100]),
                "r": prop("rotation", [0]), "o": prop("opacity", [100])]
    }
}
