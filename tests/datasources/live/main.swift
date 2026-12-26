import Foundation
// The real DataSourceManager with a file that loses rows while its title is on air. The engine and the title are stand-ins.
func L(_ s: String) -> String { s }
func Lf(_ s: String, _ a: String...) -> String { s + a.joined(separator: " ") }
enum TitleFieldKind { case text, image, shape, table, video, lottie }
struct Field: Equatable { var id: String, text = "", imagePath = "", color = "", visible = true, tableHeader = true, tableHighlight = -1 }
struct TitleDocument: Equatable { var fields: [Field] }
class Input { let id = UUID() }
final class TitleInput: Input {
    var document: TitleDocument, writes = 0
    init(_ f: [String]) { document = TitleDocument(fields: f.map { Field(id: $0) }) }
    func writeLive(_ d: TitleDocument) { document = d; writes += 1 }
    func text(_ f: String) -> String { document.fields.first { $0.id == f }!.text }
    subscript(_ f: String) -> Field { document.fields.first { $0.id == f }! }
}
final class SwitcherEngine {
    var inputs: [Input] = [], seen: Set<UUID> = [], direct: Set<UUID> = [], preview: Set<UUID> = [], lastMessage = ""
    func input(withID i: UUID) -> Input? { inputs.first { $0.id == i } }
    // The real engine walks Program, overlays and layers for each of these: so does this, over the inputs.
    var builds = 0
    private func walk(_ s: Set<UUID>) -> Set<UUID> { builds += 1; var o = Set<UUID>(); for i in inputs where s.contains(i.id) { o.insert(i.id) }; return o }
    func isSeen(_ i: UUID) -> Bool { walk(seen).contains(i) }
    func takenDirectly(_ i: UUID) -> Bool { walk(direct).contains(i) }
    func allSeen() -> Set<UUID> { walk(seen) }
    func allTakenDirectly() -> Set<UUID> { walk(direct) }
    func goesOut(_ i: UUID) -> Bool { seen.contains(i) || direct.contains(i) || preview.contains(i) }      // preview: an output shows Preview
}
enum APIProcessor { static func colorValue(_ s: String) -> String { s } }
enum HexColor { static func parse(_ s: String) -> Int? { s.hasPrefix("#") ? 1 : nil } }

var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "  ok  " : "  FAIL ") + what); if !ok { failures += 1 } }
let file = FileManager.default.temporaryDirectory.appendingPathComponent("hm-rows-\(ProcessInfo.processInfo.processIdentifier).csv")
defer { try? FileManager.default.removeItem(at: file) }
let head = "Name,City,Pic,Colour,Show\n", rows = ["Kim,Seoul,a.png,#FF0000,1\n", "Lee,Busan,b.png,#00FF00,1\n", "Park,Jeju,c.png,#0000FF,1\n"]
func put(_ r: [String], _ h: String = head) { try! Data((h + r.joined()).utf8).write(to: file) }
let e = SwitcherEngine(), m = DataSourceManager(); m.engine = e
func pump(_ until: () -> Bool) { let end = Date() + 5; while !until(), Date() < end { RunLoop.main.run(mode: .default, before: Date() + 0.005) } }
func read() { let s = m.sources[0]; var done = false; s.fetch { m.apply(); done = true }; pump { done } }
func fresh(_ keepLast: Bool = true, row: Int = 2, saved: Bool = false) -> TitleInput {
    let t = TitleInput(["T", "F", "P", "C", "V", "O", "X", "A", "Tab"]); e.inputs = [t]; e.seen = []; e.direct = []
    var c = DataSourceConfig(name: "D", url: file.path); c.row = row; c.keepLast = keepLast
    func b(_ f: String, _ col: Int, _ target: DataTarget = .text, _ mode: DataRowMode = .selected, _ off: Int = 0, _ fix: Int = 0) -> DataBinding {
        DataBinding(inputID: t.id, fieldID: f, sourceID: c.id, column: col, target: target, rowMode: mode, rowOffset: off, fixedRow: fix) }
    var fmt = b("F", 0); fmt.format = "Name: {0}"
    if saved { t.document.fields[0].text = "Park"; e.seen = [t.id] }
    m.load([c], [b("T", 0), fmt, b("P", 2, .image), b("C", 3, .color), b("V", 4, .visible), b("O", 0, .text, .selected, -1), b("X", 1, .text, .fixed, 0, 2), b("A", 0, .allRows), b("Tab", 0, .table)])
    pump { m.sources[0].loaded }; pump { t.writes > 0 || saved }; return t
}
put(rows); var t = fresh()
check(t.text("T") == "Park" && t.text("F") == "Name: Park" && t.text("O") == "Lee" && t.text("X") == "Jeju" && t["P"].imagePath.hasSuffix("c.png"), "row 3 is shown")
print("On air")
e.seen = [t.id]; put(Array(rows[..<1])); let pic = t["P"].imagePath
for i in 1...3 { read(); check(t.text("T") == "Park" && t.text("F") == "Name: Park" && t.text("X") == "Jeju" && t.text("O") == "Lee", "row gone, refresh \(i): text, template, fixed row and offset stay (\(t.document.fields.prefix(2).map(\.text)))") }
check(t["P"].imagePath == pic && t["C"].color == "#0000FF" && t["V"].visible, "picture, color and visibility stay")
check(t.text("A") == "Kim", "a ticker of all rows follows the rows there are")
put([rows[0], rows[1], "Choi,Daegu,d.png,#FFFFFF,1\n"]); read(); check(t.text("T") == "Choi" && t.text("X") == "Daegu", "the row is back: taken again")
put([rows[0], rows[1], ",Daegu,,,0\n"]); read(); check(t.text("T") == "" && t.text("X") == "Daegu" && !t["V"].visible && t["P"].imagePath == "", "an emptied cell in a row that is there: really empty")
put(rows); read(); put([]); read(); check(t.text("T") == "Park" && t.text("Tab").contains("Park") && t.text("A").contains("Park"), "all rows gone: text, table and ticker stay")
put(Array(rows[..<1])); read(); check(t.text("T") == "Park", "… and with fewer rows back: still there")
put(rows); read(); check(t.text("T") == "Park" && t.text("Tab").contains("Lee"), "… all back")
print("Leaving and coming in again")
put(Array(rows[..<1])); read(); check(t.text("T") == "Park", "on air it stays")
let w = t.writes; for _ in 0..<50 { m.releaseHeld() }; check(t.writes == w && t.text("T") == "Park", "while on air: 50 ticks write nothing")
e.seen = []; m.releaseHeld(); check(t.text("T") == "", "off air: empty at once, as before, not at some later refresh")
e.seen = [t.id]; read(); check(t.text("T") == "", "the next IN shows the empty row, as before")
put(rows); read(); check(t.text("T") == "Park", "the row returns: shown")
e.seen = []; put(Array(rows[..<1])); read(); check(t.text("T") == "", "gone while off air: empty, as before")
print("Moved by the operator, not gone")
t = { put(rows); return fresh(row: 1) }(); e.seen = [t.id]
var bs = m.bindings; bs[0].rowOffset = 1; m.bindings = bs; m.apply(); check(t.text("T") == "Park", "offset +1 shows row 3")
m.select(m.sources[0], row: 2); check(t.text("T") == "", "next row on air, the offset points past the end: shows nothing, as before"); read(); check(t.text("T") == "", "… and stays so")
m.select(m.sources[0], row: 1); check(t.text("T") == "Park", "… and back")
print("Others")
put(rows); t = fresh(); e.direct = [t.id]; put(Array(rows[..<1])); read(); check(t.text("T") == "Park", "taken directly by an output: stays")
e.direct = []; m.releaseHeld(); check(t.text("T") == "", "… until it is not")
put(Array(rows[..<1])); t = fresh(saved: true); check(t.text("T") == "Park", "project opened on air, the row went meanwhile: the saved text stays")
put(rows); t = fresh(false); e.seen = [t.id]; try! FileManager.default.removeItem(at: file); read(); check(t.text("T") == "", "\"keep last value\" off and the file missing: empty, as chosen")
put(rows); t = fresh(); m.sources[0].config.freezeOnAir = true; e.seen = [t.id]; put(Array(rows[..<1])); read(); check(t.text("T") == "Park", "frozen on air: stays")
m.applyPending(title: t.id); check(t.text("T") == "Park" && !e.lastMessage.isEmpty, "… \"apply now\" does not blank it either, and says why: \(e.lastMessage)")
put(rows); t = fresh(row: 0); m.sources[0].config.freezeOnAir = true; e.seen = [t.id]; read(); m.select(m.sources[0], row: 2); put(Array(rows[..<1])); read()
m.applyPending(title: t.id); check(t.text("T") == "Kim", "frozen on row 1, the waiting row 3 is gone: \"apply now\" keeps row 1")
print("Preview shown by an output or a display")
put(rows); t = fresh(); e.seen = [t.id]; put(Array(rows[..<1])); read(); check(t.text("T") == "Park", "on air it stays")
e.seen = []; e.preview = [t.id]; m.releaseHeld(); check(t.text("T") == "", "CUT moves it to Preview: the old name goes, though an output shows Preview")
e.seen = [t.id]; read(); check(t.text("T") == "", "… and the next CUT does not put it on air again"); e.preview = []
put(rows); read(); put(Array(rows[..<1])); read(); e.seen = []; m.takeHeld(t.id); check(t.text("T") == "", "out and in again before the next tick: not the old name either")
print("A list")
func list(_ n: Int) { put((1...n).map { "P\($0),\($0)00\n" }, "Name,Chips\n") }
for (what, fixed) in [("fixed rows 1 to 8", true), ("selected +0 to +7", false)] {
    list(8); t = TitleInput((1...8).flatMap { ["N\($0)", "C\($0)"] } + ["Leader"]); e.inputs = [t]; e.seen = [t.id]
    let c = DataSourceConfig(name: "L", url: file.path)
    func b(_ f: String, _ col: Int, _ i: Int) -> DataBinding { DataBinding(inputID: t.id, fieldID: f, sourceID: c.id, column: col, rowMode: fixed ? .fixed : .selected, rowOffset: fixed ? 0 : i, fixedRow: fixed ? i : 0) }
    m.load([c], (0..<8).flatMap { [b("N\($0 + 1)", 0, $0), b("C\($0 + 1)", 1, $0)] }); pump { t.writes > 0 }
    func names() -> [String] { (1...8).map { t.text("N\($0)") } }
    check(names() == (1...8).map { "P\($0)" }, "\(what): 8 players")
    put([1, 2, 4, 5, 6, 7, 8].map { "P\($0),\($0)50\n" }, "Name,Chips\n"); read()
    check(names() == ["P1", "P2", "P4", "P5", "P6", "P7", "P8", ""] && t.text("C8") == "" && t.text("C7") == "850", "player 3 is out: line 8 empty, nobody twice (\(names().joined(separator: " ")))")
    read(); check(names()[7] == "", "… at the next refresh too"); list(8); read(); check(names()[7] == "P8", "… and filled again with 8")
    put([], "Name,Chips\n"); read(); check(names() == (1...8).map { "P\($0)" }, "the file is empty for a moment: the list stays")
    list(3); read(); check(names() == ["P1", "P2", "P3", "", "", "", "", ""] && t.text("C4") == "", "3 left")
}
print("One title per player")
let two = ["Kim,Seoul,a.png,#FF0000,1\n", "Lee,Busan,b.png,#00FF00,1\n"]
var A = TitleInput(["N"]), B = A
/// Two titles on fixed rows `a` and `b` of the same file.
func pair(_ a: Int, _ b: Int, _ colB: Int = 0) {
    put(two); A = TitleInput(["N"]); B = TitleInput(["N"]); e.inputs = [A, B]; e.seen = []; e.direct = []
    let c = DataSourceConfig(name: "D", url: file.path)
    func l(_ t: TitleInput, _ r: Int, _ col: Int) -> DataBinding { DataBinding(inputID: t.id, fieldID: "N", sourceID: c.id, column: col, rowMode: .fixed, fixedRow: r) }
    m.load([c], [l(B, b, colB), l(A, a, 0)]); pump { A.writes > 0 && B.writes > 0 }
}
pair(0, 1); e.seen = [A.id, B.id]; put([two[1]]); read(); check(A.text("N") == "Lee" && B.text("N") == "", "both on air, player 1 leaves: A shows player 2, B is empty (A \(A.text("N")), B \(B.text("N")))")
read(); check(B.text("N") == "", "… and stays empty"); put(two); read(); check(A.text("N") == "Kim" && B.text("N") == "Lee", "… both back with two rows")
pair(0, 1); e.seen = [B.id]; put([two[1]]); read(); check(B.text("N") == "Lee", "A off air: B keeps its text")
m.takeHeld(A.id); check(A.text("N") == "Lee" && B.text("N") == "", "… A is about to come in with the same person: B is empty before that")
e.seen = [A.id, B.id]; m.releaseHeld(); read(); check(B.text("N") == "", "… and stays so")
pair(0, 1); e.seen = [B.id]; put([two[1]]); read(); e.direct = [A.id]; m.releaseHeld(); check(B.text("N") == "", "an output takes A directly: B is empty at the next tick, not at the next refresh")
let wb = B.writes; for _ in 0..<50 { m.releaseHeld() }; check(B.writes == wb, "… once")
pair(1, 1); e.seen = [A.id, B.id]; put([two[0]]); read(); check(A.text("N") == "Lee" && B.text("N") == "Lee", "two titles on the same vanished row: both keep it")
pair(0, 1, 1); e.seen = [A.id, B.id]; put([two[1]]); read(); check(B.text("N") == "Busan", "the other title reads another column: kept")
print("Two sources in one title")
do {
    let file2 = file.deletingPathExtension().appendingPathExtension("2.csv"); defer { try? FileManager.default.removeItem(at: file2) }
    func put2(_ r: [String]) { try! Data(("Chips\n" + r.map { $0 + "\n" }.joined()).utf8).write(to: file2) }
    put(two); put2(["100", "200"]); let d = TitleInput(["N", "C"]); e.inputs = [d]; e.seen = [d.id]; e.direct = []
    var c1 = DataSourceConfig(name: "D", url: file.path), c2 = DataSourceConfig(name: "E", url: file2.path); c1.row = 1; c2.row = 1
    m.load([c1, c2], [DataBinding(inputID: d.id, fieldID: "N", sourceID: c1.id, column: 0), DataBinding(inputID: d.id, fieldID: "C", sourceID: c2.id, column: 0)])
    pump { d.text("N") == "Lee" && d.text("C") == "200" }; check(d.text("C") == "200", "name from one, chips from the other")
    put2(["100"]); var done = false; m.sources[1].fetch { m.apply(); done = true }; pump { done }
    m.select(m.sources[0], row: 0); check(d.text("N") == "Kim" && d.text("C") == "", "the chips' row is gone, another name is picked: no old chips under it (\(d.text("N")) \(d.text("C")))")
}
print("Lines written through a template")
do {
    put(["P1,100\n", "P2,200\n"], "Name,Chips\n"); let d = TitleInput(["L1", "L2"]); e.inputs = [d]; e.seen = [d.id]
    let c = DataSourceConfig(name: "D", url: file.path)
    func l(_ f: String, _ r: Int, _ col: Int, _ fmt: String) -> DataBinding { var b = DataBinding(inputID: d.id, fieldID: f, sourceID: c.id, column: col, rowMode: .fixed, fixedRow: r); b.format = fmt; return b }
    m.load([c], [l("L1", 0, 0, ""), l("L2", 1, 1, "{{ name }} · {Chips}")]); pump { d.writes > 0 }; check(d.text("L2") == "P2 · 200", "two lines")
    put(["P2,250\n"], "Name,Chips\n"); read(); check(d.text("L1") == "P2" && !d.text("L2").contains("P2"), "player 1 leaves: nobody twice (\(d.text("L1")) | \(d.text("L2")))")
}
#if !OLD
print("A Title Desk card beside a kept plate")
/// A plate (name, city) on row 2 that kept its text; a desk title beside it.
func plate() -> (TitleInput, TitleInput) {
    put(two); let p = TitleInput(["N", "C"]), d = TitleInput(["Headline", "Line"]); e.inputs = [p, d]; e.seen = [p.id]; e.direct = []
    var c = DataSourceConfig(name: "D", url: file.path); c.row = 1
    m.load([c], [DataBinding(inputID: p.id, fieldID: "C", sourceID: c.id, column: 1), DataBinding(inputID: p.id, fieldID: "N", sourceID: c.id, column: 0)])
    pump { p.writes > 0 }; put([two[0]]); read(); return (p, d)
}
func card(_ d: TitleInput, _ n: String, _ l: String) { var x = d.document; x.fields[0].text = n; x.fields[1].text = l; d.writeLive(x); m.deskWrote(d.id) }
do {
    var (p, d) = plate(); check(p.text("N") == "Lee" && p.text("C") == "Busan", "the plate kept its text")
    card(d, "Lee", "Chip leader"); check(p.text("N") == "" && p.text("C") == "", "TAKE of the same person: the plate is empty before the card comes in, the name is there once")
    e.seen = [p.id, d.id]; m.releaseHeld(); read(); check(p.text("N") == "", "… and stays so")
    (p, d) = plate(); card(d, "Park", "Busan"); e.seen = [p.id, d.id]; m.releaseHeld(); read(); check(p.text("N") == "Lee" && p.text("C") == "Busan", "TAKE of another person from the same city: the plate keeps its text")
    card(d, " lee ", "Busan"); check(p.text("N") == "" && p.text("C") == "", "UPDATE of that card to the same person: the plate is empty")
    (p, d) = plate(); card(d, "Park", ""); e.seen = [p.id]; m.releaseHeld(); var x = d.document; x.fields[0].text = "Lee"; d.writeLive(x); read(); check(p.text("N") == "Lee", "the card is off air: the plate keeps")
    m.takeHeld(d.id); check(p.text("N") == "", "… it is keyed in from elsewhere: empty first")
    (p, d) = plate(); put(two); read(); card(d, "Lee", ""); e.seen = [p.id, d.id]; read(); check(p.text("N") == "Lee", "the row is there: the plate follows the data, as before")
}
#endif
print("50 titles, 200 links, one kept")
do {
    put(two); let all = (0..<50).map { _ in TitleInput(["N", "C", "P", "S"]) }; e.inputs = all; e.seen = [all[0].id]; e.direct = []
    let c = DataSourceConfig(name: "D", url: file.path)
    m.load([c], all.enumerated().flatMap { k, t in (0..<4).map { DataBinding(inputID: t.id, fieldID: ["N", "C", "P", "S"][$0], sourceID: c.id, column: $0, rowMode: .fixed, fixedRow: k == 0 ? 1 : 0) } })
    pump { all[49].writes > 0 }; put([two[0]]); read(); check(all[0].text("N") == "Lee" && all[1].text("N") == "Kim", "one is kept")
    func time(_ n: Int, _ f: () -> Void) -> (Double, Int) { e.builds = 0; let s = DispatchTime.now().uptimeNanoseconds; for _ in 0..<n { f() }; return (Double(DispatchTime.now().uptimeNanoseconds - s) / 1000 / Double(n), e.builds / n) }
    let a = time(200) { m.apply() }, r = time(200) { m.releaseHeld() }
    print(String(format: "  apply %.0f µs, %d walks of the picture; one media tick %.1f µs, %d walks", a.0, a.1, r.0, r.1))
    #if !OLD
    check(a.1 <= 2 && r.1 <= 2, "the picture is walked at most twice, however many titles")
    #endif
}
print(failures == 0 ? "live rows test: PASS" : "live rows test: \(failures) FAILED"); exit(failures == 0 ? 0 : 1)
