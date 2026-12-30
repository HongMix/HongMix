import Foundation
import CoreGraphics
import CoreText
import ImageIO

var failures = 0
func check(_ ok: Bool, _ what: String) { if ok { print("  ok  \(what)") } else { failures += 1; print("  FAIL \(what)") } }
func source(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }

let folder = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory()
func save(_ image: CGImage?, _ name: String) {
    guard let image, let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: folder + "/\(name).png") as CFURL, "public.png" as CFString, 1, nil)
    else { check(false, "picture \(name)"); return }
    CGImageDestinationAddImage(d, image, nil)
    CGImageDestinationFinalize(d)
}

AppLanguage.table = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: "Resources/en.json")))) ?? [:]
check(!AppLanguage.table.isEmpty, "en.json read")

print("Scene names")
for (key, scene) in [("interview", DemoScene.talk), ("performance", .concert), ("basic", .basic), ("news", .news), ("sports", .sports)] {
    check(DemoScene(rawValue: key) == scene, "saved key \(key)")
    check(DemoScene.named(key) == scene, "DemoStart \(key)")
}
check(DemoScene.named("Talk Show") == .talk && DemoScene.named("TALK") == .talk && DemoScene.named("Concert") == .concert, "new API names, any case")
check(DemoScene.named("") == nil && DemoScene.named("rehearsal") == nil, "unknown names refused")
check(DemoScene.shows.count == 4 && !DemoScene.shows.contains(.basic) && DemoScene.allCases.count == 5, "four big cards, Basic apart")

print("Clips")
var files: [String: DemoClip] = [:]
for c in DemoScene.allCases.flatMap(\.clips) {
    check(c.url.hasPrefix("https://videos.pexels.com/video-files/") && c.url.hasSuffix(".mp4") && URL(string: c.url) != nil, "\(c.file): address")
    check(c.bytes > 200_000 && c.bytes < 40_000_000 && (c.to == 0 || c.to > 5), "\(c.file): size \(c.bytes)")
    check(files[c.file] == nil || files[c.file] == c, "\(c.file): one file name, one clip")
    files[c.file] = c
}
check(DemoScene.basic.clips.isEmpty, "Basic downloads nothing")
check(["concert-1.mp4", "concert-2.mp4", "concert-3.mp4", "interview.mp4"].allSatisfy { files[$0] == nil }, "no file name of an older clip: a file already downloaded is used again")
let credits = source("tests/demo/REFERENCES.md")
for c in files.values.sorted(by: { $0.file < $1.file }) {
    let number = c.url.components(separatedBy: "/").dropLast().last ?? "?"
    check(credits.contains("| `\(c.file)` | ") && credits.contains("-\(number)/"), "\(c.file): page \(number) in REFERENCES.md")
}

print("Card stills")
DemoCardArt.folder = URL(fileURLWithPath: "Resources/demo")
/// The clips a card shows: Program itself, or the boxes of its MultiLayout.
func onCard(_ s: DemoShow) -> [DemoClip] {
    guard let p = s.input(s.program) else { return [] }
    var ids = [p.id]
    if case .layout(let l) = p.kind { ids = l.scenes[l.scene].boxes.indices.filter { l.scenes[l.scene].boxes[$0].visible }.compactMap { l.boxes[$0].inputID } }
    return ids.compactMap { s.input($0) }.compactMap { if case .clip(let c) = $0.kind { return c }; return nil }
}
let needed = Set(DemoScene.shows.flatMap { onCard(DemoShow.make($0)) }.map(\.still))
let bundled = Set((try? FileManager.default.contentsOfDirectory(atPath: "Resources/demo"))?.filter { !$0.hasPrefix(".") } ?? [])
check(!needed.isEmpty && needed == bundled, "exactly the stills the cards need: \(needed.sorted().joined(separator: ", "))")
for c in files.values where needed.contains(c.still) {
    let i = DemoCardArt.still(c), size = (try? FileManager.default.attributesOfItem(atPath: "Resources/demo/" + c.still)[.size] as? Int) ?? 0
    check(i?.width == 960 && (500...540).contains(i?.height ?? 0) && size < 120_000, "\(c.still): opens, \(size / 1000) KB")
}
check(source("scripts/build-cli.sh").contains("cp Resources/demo/*.jpg"), "the build copies them into the app")
DemoCardArt.folder = URL(fileURLWithPath: "/nonexistent")
check(DemoScene.shows.allSatisfy { DemoCardArt.image(DemoShow.make($0)) != nil }, "a missing still leaves a dark box")
DemoCardArt.folder = URL(fileURLWithPath: "Resources/demo")

print("Never on air by itself")
let opener = source("Sources/App/Engine/DemoProject.swift")
check(opener.contains("outputs: [],") && !opener.contains("OutputConfig("), "the project has no outputs")
check(!opener.contains("startOutput(") && !opener.contains("startRecording") && !opener.contains("startMultiCorder"), "nothing starts a stream or recording")
let transitions = source("Sources/App/Engine/MixEffects.swift")
let types = (transitions.components(separatedBy: "enum TransitionType").last ?? "").components(separatedBy: "case ").dropFirst().first?
    .components(separatedBy: "\n").first?.components(separatedBy: ", ") ?? []

/// Width a text takes at its designed size against its box (over 1 = the renderer would shrink it).
func fill(_ f: TitleField, _ text: String) -> Double {
    let H = 1080.0
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): TitleRenderer.font(f, size: f.fontSize * H)]))
    return Double(CTLineGetBoundsWithOptions(line, .useOpticalBounds).width) / (f.w * 1920)
}

let wanted: [DemoScene: Int] = [.news: 12, .talk: 12, .sports: 11, .concert: 11, .basic: 4]
for english in [false, true] {
    AppLanguage.english = english
    let lang = english ? "en" : "ko"
    for scene in DemoScene.allCases {
        print("\(scene.rawValue) (\(lang))")
        let s = DemoShow.make(scene)
        let ids = Set(s.inputs.map(\.id))
        check(s.inputs.count == wanted[scene] && ids.count == s.inputs.count, "\(s.inputs.count) inputs, own ids")
        check(Set(s.inputs.map(\.name)).count == s.inputs.count && s.inputs.allSatisfy { !$0.name.isEmpty }, "every input has its own name")
        check(ids.contains(s.program) && ids.contains(s.preview) && s.program != s.preview, "Program and Preview")
        let channels = (s.overlays + s.ready).map(\.channel)
        check(Set(channels).count == channels.count && channels.allSatisfy { (1...8).contains($0) }, "overlay channels")
        check((s.overlays + s.ready).allSatisfy { s.input($0.input)?.document != nil }, "overlays are titles")
        check(s.transitions.count == 4 && s.transitions.allSatisfy { types.contains($0.type) && $0.ms > 0 }, "four known transitions")
        var clips: [DemoClip] = []
        for i in s.inputs {
            switch i.kind {
            case .clip(let c): clips.append(c)
            case .layout(let l):
                var used: [UUID?] = [l.background.inputID]
                for sc in l.scenes { for k in sc.boxes.indices where sc.boxes[k].visible { used.append(l.boxes[k].inputID) } }
                check(!l.scenes.isEmpty && used.allSatisfy { $0 != nil && $0 != i.id && ids.contains($0!) }, "\(i.name): boxes and background exist")
            case .virtualPTZ(let of, let p):
                if case .clip? = s.input(of)?.kind { check(p.box.w > 0.2 && p.box.w <= 1, "\(i.name): a camera and a box") } else { check(false, "\(i.name): its camera") }
            default: break
            }
        }
        check(clips.count == scene.clips.count && scene.clips.allSatisfy { clips.contains($0) }, "uses exactly the clips it downloads")
        for mv in s.multiViews {
            let inputs = mv.slots.compactMap { slot -> UUID? in if case .input(let id) = slot { return id }; return nil }
            check(mv.slots.count == mv.layout.cellCount && inputs.allSatisfy(ids.contains), "\(mv.name): every cell")
        }
        check(s.replayCameras.allSatisfy(ids.contains) && s.replayCameras.count <= 4, "replay cameras")
        for d in s.data {
            let f = s.input(d.input)?.document?.fields.first { $0.id == d.field }
            check(f != nil && d.file.allSatisfy(\.isASCII) && !d.csv.isEmpty, "\(d.file): linked to a field")
        }
        if let c = s.gameClock { check(s.input(c.input)?.document?.fields.contains { $0.id == "Clock.Text" } ?? false, "the scoreboard has a clock") }
        if let m = s.me2 { check([m.program, m.preview, m.overlay].allSatisfy(ids.contains), "ME 2") }
        check(Set(s.crew.map(\.number)).count == s.crew.count && s.crew.allSatisfy { ids.contains($0.input) && !$0.name.isEmpty && !$0.role.isEmpty }, "crew of \(s.crew.count)")
        if scene != .basic { check(s.crew.count >= 4 && !s.multiViews.isEmpty && !s.overlays.isEmpty, "crew, MultiView and titles on air") }

        // what each show is there to teach
        func has(_ id: String, _ mode: TitleTextMode) -> Bool { s.inputs.contains { $0.document?.fields.contains { $0.id == id && $0.mode == mode } ?? false } }
        switch scene {
        case .news: check(has("Ticker.Text", .ticker) && has("Time.Text", .clock) && s.data.count == 2, "ticker, clock, data")
        case .talk: check(has("Time.Text", .countdown) && s.inputs.filter { if case .virtualPTZ = $0.kind { return true }; return false }.count == 2, "break countdown, two virtual PTZ")
        case .sports: check(s.replayCameras.count == 4 && s.gameClock != nil && s.inputs.filter { if case .replay = $0.kind { return true }; return false }.count == 2, "replay A and B, game clock")
        case .concert: check(s.me2 != nil && s.multiViews.first?.special(7)?.kind == .scope && s.multiViews.first?.special(8)?.kind == .audio, "ME 2, scopes, audio meters")
        case .basic: break
        }

        for i in s.inputs {
            guard let d = i.document else { continue }
            if scene != .basic {
                for f in d.fields where f.kind == .text && f.mode != .ticker {
                    let text = f.mode == .clock ? "00:00:00" : f.mode == .countdown ? "00:00" : f.text
                    let lines = [text] + d.presets.compactMap { $0[f.id] }
                    let w = lines.map { fill(f, $0) }.max() ?? 0
                    check(!text.isEmpty && w <= 1, "\(i.name) \(f.id): \(Int(w * 100)) % of its box")
                    check(f.fontSize >= 0.022 && f.h >= f.fontSize * 1.1, "\(i.name) \(f.id): readable and high enough")
                }
            }
            save(TitleRenderer.thumbnail(d, width: 960, height: 540, images: TitleImageCache()),
                 "\(lang)-\(scene.rawValue)-\(i.name.replacingOccurrences(of: "/", with: "-"))")
        }
        if scene != .basic { save(DemoCardArt.image(s, width: 960, height: 540), "card-\(lang)-\(scene.rawValue)") }
        if english {
            let words = s.inputs.flatMap { [$0.name] + ($0.document?.fields.map(\.text) ?? []) } + s.crew.flatMap { [$0.role, $0.name] }
                + scene.features + [scene.title] + s.data.map(\.csv)
            check(!words.joined().unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }, "no Korean left in English")
        }
    }
}
print(failures == 0 ? "demo: all passed" : "demo: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
