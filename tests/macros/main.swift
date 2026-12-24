import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok  \(what)" : "FAIL  \(what)"); if !ok { failed += 1 } }

// a state document as /api/state builds it (through JSON, so numbers and booleans are bridged like the real thing too)
let cam = UUID().uuidString, clip = UUID().uuidString
let swift: [String: Any] = [
    "program": 1, "preview": 2, "ftb": false, "recording": true, "recordingSeconds": 75.4, "streaming": true, "streamConnected": false,
    "inputs": [["number": 1, "key": cam, "name": "Cam 1", "muted": false, "playing": true, "volume": 80, "position": 0.0, "duration": 0.0],
               ["number": 2, "key": clip, "name": "Clip", "muted": true, "playing": false, "volume": 100, "position": 10.0, "duration": 75.0]] as [[String: Any]],
    "overlays": [["channel": 1, "input": 2, "on": true], ["channel": 2, "input": 1, "on": false]] as [[String: Any]],
    "videoCue": ["liveName": "", "nextName": "Opener", "remaining": -1.0] as [String: Any],
    "videoCuePlayers": [["player": 1, "live": 0], ["player": 2, "live": 3]] as [[String: Any]],
    "multiLayouts": [["input": 2, "scene": 2, "sceneName": "Duo"]] as [[String: Any]],
    "talent": ["running": true, "timerText": "4:59"] as [String: Any], "scriptsRunning": ["Intro"],
]
let json = try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: swift)) as! [String: Any]

for (label, st) in [("swift", swift), ("json", json)] {
    func lamp(_ f: String, _ a: [String: String] = [:]) -> MacroLamp? { MacroLamp.of(MacroAction(f, a), st) }
    check(lamp("PreviewInput", ["input": cam]) == .live && lamp("PreviewInput", ["input": clip]) == .ready, "\(label): tally red / green")
    check(lamp("PreviewInput", ["input": UUID().uuidString]) == nil && lamp("Cut") == nil, "\(label): removed or no input is not lit")
    check(lamp("StartStopRecording") == .live && lamp("FadeToBlack") == nil, "\(label): recording lit, FTB not")
    check(lamp("StartStopStreaming") == .on, "\(label): stream without connection is amber")
    check(lamp("OverlayInput1", ["input": clip]) == .live && lamp("OverlayInput1", ["input": cam]) == nil
          && lamp("OverlayInput1Out") == .live && lamp("OverlayInput2", ["input": cam]) == nil, "\(label): overlay with this input")
    check(lamp("Audio", ["input": cam]) == .ready && lamp("AudioOff", ["input": clip]) == .live, "\(label): audio on / off")
    check(lamp("VideoCueGo") == nil && lamp("VideoCueGo", ["player": "2"]) == .live, "\(label): Video Cue player")
    check(lamp("MultiLayoutScene", ["value": "duo"]) == .on && lamp("MultiLayoutScene", ["value": "1"]) == nil, "\(label): MultiLayout scene")
    check(lamp("ScriptStart", ["value": "intro"]) == .on && lamp("TalentStartPause") == .ready, "\(label): script, talent timer")

    func t(_ s: String, own: String? = nil) -> String { MacroText.expand(s, st, own: own) { k, w in "\(k)=\(w)" } }
    check(t("{program}>{preview}") == "Cam 1>Clip", "\(label): program and preview names")
    check(t("REC {rec}") == "REC 1:15", "\(label): recording time")
    check(t("{input} {left} {volume}", own: clip) == "Clip 1:05 100", "\(label): the key's own input")
    check(t("{left}", own: cam) == "–" && t("{cue}") == "–" && t("{cueleft}") == "–", "\(label): nothing to show = dash")
    check(t("{nextcue} {talent}") == "Opener 4:59", "\(label): cue and talent")
    check(t("{title:Score/Home}|{data:Riders/Name}") == "title=Score/Home|data=Riders/Name", "\(label): title and data lookup")
    check(t("{inputs.1.name} {recording} {nonsense}") == "Clip On –", "\(label): any path; unknown = dash")
    check(t("a { b } c {") == "a – c {" && t("plain") == "plain", "\(label): loose braces")

    func rule(_ p: String, _ o: MacroRule.Op, _ v: String = "") -> Bool { var r = MacroRule(); r.path = p; r.op = o; r.value = v; return MacroState.holds(r, st) }
    check(rule("recording", .on) && !rule("recording", .off) && rule("ftb", .off), "\(label): on / off")
    check(rule("input:\(clip).volume", .eq, "100") && rule("input:2.volume", .gt, "99,5") && !rule("input:2.volume", .lt, "100"), "\(label): numbers")
    check(rule("inputs.0.name", .eq, "cam 1") && rule("recording", .eq, "true") && rule("inputs.0.name", .ne, "x"), "\(label): text and true")
    check(!rule("nope.x", .off) && !rule("input:\(UUID().uuidString).muted", .off) && !rule("inputs.9.name", .ne, "x"), "\(label): unknown value never lights")
}
check(MacroState.clock(3675) == "1:01:15" && MacroState.clock(.nan) == "0:00" && MacroState.clock(1e300) != "", "clock")

// faces: own rule beats the lamp, its text shows, lit text colour is automatic
var k = MacroKey("CAM", color: "#112233", [MacroAction("PreviewInput", ["input": cam])]); k.textColor = "#FFFF00"
check(MacroFace(k, swift).color == MacroLamp.live.rawValue && MacroFace(k, swift).textColor == "", "face: lamp")
var r = MacroRule(); r.color = "#00FF00"; r.text = "LIVE {program}"; k.rules = [r]
check(MacroFace(k, swift).color == "#00FF00" && MacroFace(k, swift).text == "LIVE Cam 1", "face: rule first, with its text")
k.rules = []; k.lamp = false
check(MacroFace(k, swift).color == "#112233" && !MacroFace(k, swift).lit && MacroFace(k, swift).textColor == "#FFFF00", "face: lamp off")

// pages
var p = MacroPage(name: "A", columns: 3, rows: 2)
p[MacroPos(2, 1)] = MacroKey("last"); p[MacroPos(0, 0)] = MacroKey("first")
check(p.position(number: 6) == MacroPos(2, 1) && p.position(number: 7) == nil && p.position(number: 0) == nil, "key numbers in reading order")
p.columns = 2; check(p.hiddenKeys == 1 && !p.positions.contains(MacroPos(2, 1)), "smaller grid hides, does not delete")
p.columns = 3; check(p[MacroPos(2, 1)]?.text == "last" && p.hiddenKeys == 0, "larger grid brings them back")
p.swap(MacroPos(0, 0), MacroPos(1, 0)); check(p[MacroPos(0, 0)] == nil && p[MacroPos(1, 0)]?.text == "first", "move to an empty place")
check(p.fill((1...6).map { MacroKey("\($0)") }) == 2 && p[MacroPos(1, 0)]?.text == "first" && p[MacroPos(0, 0)]?.text == "1", "fill keeps existing keys, says what did not fit")
p[MacroPos(0, 0)] = MacroKey(); check(p[MacroPos(0, 0)] == nil, "a cleared key is gone")

// saving
var doc = MacroPanelDoc(pages: [p, MacroPage(name: "7", columns: 99, rows: 0)])
check(doc.pages[1].columns == 16 && doc.pages[1].rows == 1, "grid limits")
let back = try JSONDecoder().decode(MacroPanelDoc.self, from: JSONEncoder().encode(doc))
check(back == doc, "save and load")
check(doc.page("7", from: nil)?.id == doc.pages[1].id && doc.page("1", from: nil)?.id == p.id && doc.page("a", from: nil)?.id == p.id, "page by name first, then number")
check(doc.page("next", from: doc.pages[1].id)?.id == p.id && doc.page("previous", from: p.id)?.id == doc.pages[1].id && doc.page("9", from: nil) == nil && doc.page("", from: nil) == nil, "next / previous wrap")
check(MacroPanelDoc.blank().isBlank && !doc.isBlank, "blank panel is not saved")
let odd = #"{"pages":[{"name":"X","columns":4,"keys":{"0,0":{"text":"ok","press":[{"function":"Cut"}],"new":1},"1,0":5,"bad":{"text":"?"},"-1,0":{"text":"?"}}}]}"#
let o = try JSONDecoder().decode(MacroPanelDoc.self, from: Data(odd.utf8)).pages[0]
check(o[MacroPos(0, 0)]?.press.first?.function == "Cut" && o[MacroPos(1, 0)] == nil && o.rows == 3 && o.hiddenKeys == 0, "unknown or damaged keys don't lose the rest")
check(try JSONDecoder().decode(MacroPanelDoc.self, from: Data(#"{"pages":[]}"#.utf8)).pages.count == 1, "never without a page")

for bad in ["\"kapot\"", "7", "{}", #"{"pages":5}"#] {
    check((try? JSONDecoder().decode(MacroPanelDoc.self, from: Data(bad.utf8)))?.isBlank == true, "a damaged panel is empty, the project still opens: \(bad)")
}
let part = #"{"pages":[7,{"name":"B","keys":{"0,0":{"text":"ok","press":[{"function":"Cut"}],"rules":[{"op":"new"}]}}}]}"#
check(try JSONDecoder().decode(MacroPanelDoc.self, from: Data(part.utf8)).pages.map { $0[MacroPos(0, 0)]?.press.count } == [1], "a damaged page or rule doesn't lose the rest")

// pages "2" and "3" are left after page 1 was deleted
var two = MacroPanelDoc(pages: ["2", "3"].map { n in var p = MacroPage(name: n); p[MacroPos(0, 0)] = MacroKey("P" + n); return p })
func at(_ v: String) -> String? { two.key(at: v).flatMap { $0.page[$0.pos]?.text } }
check(at("2/1") == "P3" && at("1/1") == "P2" && at("3/1") == "P3" && at("2/2") == nil && at("9/1") == nil && at("2") == nil, "page/key: place first, then name")
check(two.newPageName == "4" && MacroPanelDoc.blank().newPageName == "2", "a new page never gets a name twice")

var named = two; named.pages[1].name = "Regie"
check(named.page(two.pages[1].id.uuidString, from: nil)?.name == "Regie" && named.page(UUID().uuidString, from: nil) == nil, "a page key keeps its page after a rename")
named.pages[0].updateSteps { $0.wait = 5 }
var steps = MacroKey("s", [MacroAction("Cut")]); steps.release = [MacroAction("Fade")]; steps.updateSteps { $0.wait = 7 }
check(steps.press[0].wait == 7 && steps.release[0].wait == 7, "every step of a key")

// themes: readable on every colour, lit always differs from idle
let palette = ["", "#2A2A2E", "#8E1616", "#D21F1F", "#C4570C", "#E0A010", "#1E7A34", "#0E7C86", "#1F56C4", "#6A35B8", "#B8327A", "#E8E8E8", "#1E9E3C", "#E08A10", "#000000", "#FFFFFF", "#808080", "#00FF00"]
for th in MacroTheme.allCases {
    let worst = palette.flatMap { c in ["", "#FFFF00", "#101010"].flatMap { t in [false, true].map { l in th.look(color: c, textColor: t, lit: l) } } }.map { $0.ink.contrast($0.fill) }.min()!
    check(worst >= 3, "\(th): text readable on every colour (lowest contrast \((worst * 10).rounded() / 10))")
    check(palette.allSatisfy { th.look(color: $0, lit: true) != th.look(color: $0, lit: false) }, "\(th): lit looks different")
}
check(MacroTheme.hongmix.look(color: "", textColor: "#FFFF00", lit: false).ink == MacroRGB("#FFFF00"), "own text colour is kept where it reads")
check(MacroTheme.daylight.look(color: "", textColor: "#FFFF00", lit: false).ink == .black, "… and replaced where it doesn't")
var styled = MacroPanelDoc(pages: [MacroPage(name: "1")]); styled.theme = .line
check(try !styled.isBlank && JSONDecoder().decode(MacroPanelDoc.self, from: JSONEncoder().encode(styled)).theme == .line, "the theme is saved")
check(try JSONDecoder().decode(MacroPanelDoc.self, from: Data(#"{"pages":[],"theme":"neon"}"#.utf8)).theme == .hongmix && o.rows == 3, "unknown theme = standard")

// functions
check(MacroFunction.names("MasterOverlay1–2{,In,Out}") == ["MasterOverlay1", "MasterOverlay2", "MasterOverlay1In", "MasterOverlay2In", "MasterOverlay1Out", "MasterOverlay2Out"], "names: number range and choices")
check(MacroFunction.names("Bus[A–G]Solo").count == 7 && MacroFunction.names("Cut") == ["Cut"], "names: letters")
let fns = MacroFunction.load(try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let names = fns.map(\.name)
check(fns.count > 500 && Set(names).count == names.count, "the real list loads (\(fns.count)), no doubles")
check(!names.contains { $0.contains("–") || $0.contains("{") || $0.contains("[") }, "all names written out")
check(!names.contains("SatelliteTest") && !names.contains("TestSlowDisk"), "no test hooks")
for f in ["Cut", "PreviewInput", "OverlayInput1", "OverlayInput1Out", "StartStopRecording", "StartStopStreaming", "FadeToBlack", "VideoCueGo", "VideoCueStop",
          "VideoCueNext", "VideoCuePrevious", "VideoCuePanic", "ReplayMarkInOut", "ReplayPlayLastEventToOutput", "ReplayStartStopRecording",
          "TalentStartPause", "TalentReset", "TalentAddTime", "Audio", "CutDirect", "Fade", "PlayPause", "MacroPage", "MacroPress", "MacroPanelOn", "MacroPanelOff"] {
    check(names.contains(f), "starter keys use a real function: \(f)")
}
// what the editor offers goes out under the right name (a key for Delay B used to move the channel selected in Replay)
let byName = Dictionary(uniqueKeysWithValues: fns.map { ($0.name, $0.args) })
for f in ["ReplayDelayMode", "ReplayDelaySet", "ReplayDelayLive", "ReplayDelayHold", "ReplayDelayNudge", "ReplayDelayLock"] {
    let c = byName[f]?.first { $0.name == "Channel" }
    check(c?.values == ["A", "B"] && c?.optional == false && MacroFunction.needsChannel(f), "\(f): a required channel, A or B")
}
check(byName["ReplayDelayLive"]?.count == 1 && byName["ReplayDelaySet"]?.map(\.name) == ["Channel", "Value"], "LIVE has only the channel, Set also seconds")
check(!MacroFunction.needsChannel("ReplayDelayBoth") && !MacroFunction.needsChannel("ReplayPlay"), "both channels, and Replay itself, need none")
check(byName["ReplaySetSource"]?.map(\.name) == ["Input", "Value"] && byName["ReplaySetSource"]?.first?.type == "input", "a Replay camera has its input")
let twice = fns.filter { Set($0.args.map { $0.name.lowercased() }).count != $0.args.count }.map(\.name)
check(twice.isEmpty, "no function has two fields of one name \(twice)")
let stand = fns.filter { $0.args.contains { a in a.format.hasPrefix("Channel=") || a.values.contains { ["N", "path", "input", "Type"].contains($0) } } }.map(\.name)
check(stand.isEmpty, "no list offers a word that only stands for something \(stand)")
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED"); exit(failed == 0 ? 0 : 1)
