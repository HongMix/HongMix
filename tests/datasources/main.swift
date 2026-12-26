// Standalone check of the data source formats, bindings and title table model (bash tests/datasources/run.sh).
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }
func d(_ s: String) -> Data { s.data(using: .utf8)! }

// --- CSV: separator by the first line, quotes, Dutch ";" exports, round trip
check(DataFormats.parseCSV("a,b\n1,2\n") == [["a", "b"], ["1", "2"]], "comma CSV")
check(DataFormats.parseCSV("naam;punten\nAnna;7,5\n") == [["naam", "punten"], ["Anna", "7,5"]], "semicolon CSV keeps decimal commas")
check(DataFormats.parseCSV("a\tb\n1\t2") == [["a", "b"], ["1", "2"]], "TSV")
check(DataFormats.parseCSV("name,note\r\nBo,a; b; c; d; e\r\n") == [["name", "note"], ["Bo", "a; b; c; d; e"]], "Windows line ends: separator from the first line only")
check(DataFormats.parseCSV("\"x, y\";z\n") == [["x, y", "z"]], "quoted separator does not count")
let tricky = [["Naam", "Quote"], ["Anna", "zei \"hoi\", toen"], ["Bram", "regel 1\nregel 2"], ["C;D", ""]]
check(DataFormats.parseCSV(DataFormats.csv(tricky)) == tricky, "csv() round trip")

// --- detection
check(DataFormats.detect(d("x"), name: "/a/b.XLSX") == .excel, "xlsx by extension")
check(DataFormats.detect(d("x"), name: "https://x/feed.rss?x=1") == .xml, "rss by extension, query ignored")
check(DataFormats.detect(d(" [1]"), name: "https://api/x") == .json, "json by content")
check(DataFormats.detect(d("<?xml version"), name: "https://api/x") == .xml, "xml by content")
check(DataFormats.detect(d("a,b"), name: "https://docs.google.com/spreadsheets/d/x/export") == .csv, "sheets = csv")
check(DataFormats.detect(Data([0x50, 0x4B, 0x03, 0x04]), name: "download") == .excel, "zip = excel")

// --- text
let txt = try! DataFormats.parse(d("Eerste regel\n\n  Tweede  \n"), format: .text, hasHeader: false)
check(txt.rows == [["Eerste regel"], ["Tweede"]] && txt.headers == nil, "text: one row per line")

// --- JSON: arrays of objects keep key order, nested keys, paths, grids, first array found
let j1 = try! DataFormats.parse(d(#"[{"naam":"Anna","punten":72.50,"club":{"naam":"HV"}},{"punten":3,"naam":"Bram","extra":true}]"#),
                                format: .json)
check(j1.headers == ["naam", "punten", "club.naam", "extra"], "json headers in file order: \(j1.headers ?? [])")
check(j1.rows == [["Anna", "72.50", "HV", ""], ["Bram", "3", "", "true"]], "json rows: \(j1.rows)")
let j2 = try! DataFormats.parse(d(#"{"meta":{"n":2},"data":{"items":[{"a":"1"},{"a":"2"}]}}"#), format: .json)
check(j2.rows == [["1"], ["2"]], "json: first array found by itself")
let j3 = try! DataFormats.parse(d(#"{"x":[1],"data":{"items":[{"a":"1"},{"a":"2"}]}}"#), format: .json, path: "data.items")
check(j3.headers == ["a"] && j3.rows.count == 2, "json path")
check((try? DataFormats.parse(d(#"{"a":1}"#), format: .json, path: "b")) == nil, "json: missing path is an error")
let j4 = try! DataFormats.parse(d(#"{"values":[["Naam","Tijd"],["Anna","14:00"]]}"#), format: .json, hasHeader: true)
check(j4.headers == ["Naam", "Tijd"] && j4.rows == [["Anna", "14:00"]], "json grid with header row (Sheets API)")
check(JSONValue.parse(#"{"s":"café 😀 \"q\""}"#)?["s"] == .string("café 😀 \"q\""), "json escapes")
check(JSONValue.parse("[1,]") == nil && JSONValue.parse("{\"a\":1} x") == nil, "invalid json rejected")

// --- XML: RSS items with enclosure attributes, generic repeating element, path
let rss = """
<?xml version="1.0"?><rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/"><channel><title>Feed</title>
<item><title>Eerste</title><description><![CDATA[<b>Vet</b> nieuws]]></description><enclosure url="https://x/1.jpg" type="image/jpeg"/></item>
<item><title>Tweede</title><media:content url="https://x/2.jpg"/></item></channel></rss>
"""
let x1 = try! DataFormats.parse(d(rss), format: .auto, name: "feed")
check(x1.rows.count == 2, "rss: two items")
let hx = x1.headers ?? []
func col(_ t: DataTable, _ name: String, _ r: Int) -> String {
    guard let i = t.headers?.firstIndex(of: name), t.rows[r].indices.contains(i) else { return "<none>" }
    return t.rows[r][i]
}
check(col(x1, "title", 0) == "Eerste" && col(x1, "title", 1) == "Tweede", "rss titles (\(hx))")
check(col(x1, "description", 0) == "<b>Vet</b> nieuws", "rss CDATA")
check(col(x1, "enclosure.url", 0) == "https://x/1.jpg", "enclosure url column")
check(col(x1, "media:content.url", 1) == "https://x/2.jpg", "media:content url column")
let generic = "<results><meta/><horse id=\"7\"><name>Storm</name><rider><first>Anna</first></rider></horse><horse id=\"9\"><name>Bliksem</name></horse></results>"
let x2 = try! DataFormats.parse(d(generic), format: .xml)
check(col(x2, "id", 0) == "7" && col(x2, "name", 1) == "Bliksem" && col(x2, "rider.first", 0) == "Anna",
      "generic xml: repeating element, attributes, nested child (\(x2.headers ?? []))")
let x3 = try! DataFormats.parse(d(generic), format: .xml, path: "results/horse")
check(x3.rows.count == 2, "xml path")

// --- Excel
if CommandLine.arguments.count > 1, let xlsx = FileManager.default.contents(atPath: CommandLine.arguments[1]) {
    let e1 = try! DataFormats.parse(xlsx, format: .auto, name: "uitslag.xlsx")
    check(e1.headers == ["Naam", "Punten"], "xlsx header from shared strings: \(e1.headers ?? [])")
    check(e1.rows == [["Anna de Vries", "72.5"], ["Bram", "", "0.3"]], "xlsx rows, rich text, gaps, clean numbers: \(e1.rows)")
    let e2 = try! DataFormats.parse(xlsx, format: .excel, path: "programma")
    check(e2.headers == ["Tijd", "Onderdeel", "Datum"], "xlsx sheet by name, inline string")
    check(e2.rows == [["14:00", "Dressuur", "27-11-2026"]], "xlsx time and date formats: \(e2.rows)")
    check((try? DataFormats.parse(xlsx, format: .excel, path: "2"))?.headers == ["Tijd", "Onderdeel", "Datum"], "xlsx sheet by number")
    check((try? DataFormats.parse(xlsx, format: .excel, path: "Bestaat niet")) == nil, "xlsx: unknown sheet is an error")
    // the cell's own time format: seconds, elapsed hours, fractions; plain h:mm as before
    let e3 = try! DataFormats.parse(xlsx, format: .excel, path: "Tijden", hasHeader: false)
    check(e3.rows == [["14:00:02", "01:23", "25:00:05", "01:23.50", "01:23", "14:00:02"]], "xlsx time formats: \(e3.rows)")
} else {
    check(false, "xlsx fixture missing (run through run.sh)")
}
check(DataFormats.columnIndex("A1") == 0 && DataFormats.columnIndex("AB12") == 27, "cell column letters")
check(DataFormats.dateKind(code: "[$-413]d-mmm-yy") == .date && DataFormats.dateKind(code: "0.00\"h\"") == nil, "date format codes")

// --- time format codes
check(["h:mm", "hh:mm", "h:mm AM/PM", "h:mm:ss", "mm:ss", "[h]:mm:ss", "[h]:mm", "[mm]:ss", "mm:ss.0", "h\"h\"mm"].map(DataFormats.timeFormat)
      == ["HH:mm", "HH:mm", "HH:mm", "HH:mm:ss", "mm:ss", "[h]:mm:ss", "[h]:mm", "[mm]:ss", "mm:ss.S", "HH:mm"], "time formats")
check(DataFormats.dateKind(code: "[h]:mm") == .time && DataFormats.dateKind(code: "[$-409]0.00") == nil, "elapsed format is a time")

// --- CSV encodings: BOM, UTF-8, Korean Excel (CP949), Western CP1252
let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))
for s in ["이름,점수\r\n김,10", "홍길동", "이,박,최", "선수,팀\n똠방,서울 FC\n김민수,부산", "온도,25°C\n날씨,맑음"] {
    let got = s.data(using: cp949).map(DataFormats.text)
    check(got == s, "CP949 \(s) → \(got ?? "nil")")
}
for s in ["Naam;Prijs\nRené;€ 5\nZoë;naïve", "Café,Crème brûlée", "Ärger,25°C", "¿Ángel?,España", "ÉTÉ;à la carte;Øre"] {
    let got = s.data(using: .windowsCP1252).map(DataFormats.text)
    check(got == s, "CP1252 \(s) → \(got ?? "nil")")
}
check(DataFormats.text(Data([0xEF, 0xBB, 0xBF]) + d("김,1")) == "김,1", "UTF-8 BOM")
check(DataFormats.text(Data([0xFF, 0xFE]) + "김\t1".data(using: .utf16LittleEndian)!) == "김\t1", "UTF-16 LE BOM")
check(DataFormats.text(Data([0xFE, 0xFF]) + "김\t1".data(using: .utf16BigEndian)!) == "김\t1", "UTF-16 BE BOM")

// --- values
check(DataFormats.truthy("1") && DataFormats.truthy("Ja") && !DataFormats.truthy("") && !DataFormats.truthy(" nee ")
      && !DataFormats.truthy("FALSE") && !DataFormats.truthy("0"), "truthy")
check(DataFormats.columns("", headers: nil, count: 3) == [0, 1, 2], "all columns")
check(DataFormats.columns("3, 1-2, punten, 9", headers: ["Naam", "Punten", "Club"], count: 3) == [2, 0, 1, 1], "column spec")

// --- bindings: selected row + offset, fixed row, old projects
let rows = [["A", "1"], ["B", "2"], ["C", "3"]]
let src = UUID(), inp = UUID()
var b = DataBinding(inputID: inp, fieldID: "Name.Text", sourceID: src, column: 0)
check(b.value(rows: rows, selected: 1) == "B", "selected row")
b.rowOffset = 1
check(b.value(rows: rows, selected: 1) == "C" && b.value(rows: rows, selected: 2) == "", "offset; past the end shows nothing")
b.rowMode = .fixed; b.fixedRow = 0
check(b.value(rows: rows, selected: 2) == "A", "fixed row")
check(b.value(rows: [], selected: 0) == nil, "no data yet: keep the title as it is")
check(DataBinding.row("")! == (.selected, 0, 0) && DataBinding.row("+2")! == (.selected, 2, 0)
      && DataBinding.row("-1")! == (.selected, -1, 0) && DataBinding.row("3")! == (.fixed, 0, 2)
      && DataBinding.row("0") == nil && DataBinding.row("x") == nil, "row text")
let oldJSON = #"{"id":"\#(UUID().uuidString)","inputID":"\#(inp.uuidString)","fieldID":"X.Text","sourceID":"\#(src.uuidString)","column":2}"#
let old = try! JSONDecoder().decode(DataBinding.self, from: d(oldJSON))
check(old.target == .text && old.rowMode == .selected && old.rowOffset == 0 && old.column == 2, "old binding opens as text / selected row")
check(try! JSONDecoder().decode(DataBinding.self, from: JSONEncoder().encode(b)) == b, "binding round trip")
let oldSrc = try! JSONDecoder().decode(DataSourceConfig.self, from: d(#"{"name":"Chips","url":"/x.csv","pollSeconds":3,"hasHeader":false,"row":4,"autoNext":true,"autoNextSeconds":7}"#))
check(oldSrc.format == .auto && oldSrc.path == "" && oldSrc.row == 4 && oldSrc.pollSeconds == 3 && !oldSrc.hasHeader, "old source opens")

// --- title table model
let tableText = DataFormats.csv([["Pos", "Naam", "Punten"]] + (1...7).map { ["\($0)", "Ruiter \($0)", "\(70 + $0).25"] })
let t = TitleTableModel(text: tableText, header: true, columns: "")
check(t.header == ["Pos", "Naam", "Punten"] && t.rows.count == 7 && t.columns == [0, 1, 2], "table with header")
check(t.pageCount(perPage: 3) == 3 && Array(t.rows(page: 2, perPage: 3)).map { $0[0] } == ["7"], "pages")
check(t.page(perPage: 3, chosen: 4, seconds: 0, time: 0, highlight: -1) == 1, "chosen page wraps")
check(t.page(perPage: 3, chosen: 0, seconds: 0, time: 0, highlight: 5) == 1, "page follows the highlighted row")
check(t.page(perPage: 3, chosen: 0, seconds: 5, time: 11, highlight: 5) == 2, "auto pages every n seconds")
check(t.align(0) == "center" && t.align(1) == "left" && t.align(2) == "right", "number columns centred / right")
let w = t.weights()
check(w[1] > w[2] && w[2] > w[0], "names get the widest column")
let noHeader = TitleTableModel(text: tableText, header: false, columns: "Naam")
check(noHeader.header == nil && noHeader.rows.count == 8 && noHeader.columns.isEmpty, "column names need a header")
check(TitleTableModel(text: "", header: true, columns: "").rows.isEmpty, "empty table")

// --- column by name, format strings, rows ↔ columns, loop (30-11-2026)
let hdr = ["Naam", "Club", "Punten"]
let rws = [["Anna", "HV", "72"], ["Bram", "RV", "65"]]
var byName = DataBinding(inputID: UUID(), fieldID: "f", sourceID: UUID(), column: 0)
byName.columnName = "Punten"
check(byName.value(rows: rws, headers: hdr, selected: 1) == "65", "column by name")
check(byName.value(rows: rws.map { [$0[2], $0[0], $0[1]] }, headers: ["punten ", "Naam", "Club"], selected: 0) == "72",
      "column name followed when columns move (case and spaces ignored)")
byName.columnName = "Weg"
check(byName.value(rows: rws, headers: hdr, selected: 0) == "Anna", "missing name falls back to the column number")
var fmt = DataBinding(inputID: UUID(), fieldID: "f", sourceID: UUID(), column: 0)
fmt.format = "Naam: {0} ({Club}) {onbekend}"
check(fmt.value(rows: rws, headers: hdr, selected: 0) == "Naam: Anna (HV) {onbekend}", "format: {0}, other column, unknown kept")
fmt.rowOffset = 5
check(fmt.value(rows: rws, headers: hdr, selected: 0) == "", "format on a missing row shows nothing")
var img = DataBinding(inputID: UUID(), fieldID: "f", sourceID: UUID(), column: 0, target: .image)
img.format = "x {0}"
check(img.value(rows: rws, headers: hdr, selected: 0) == "Anna", "format only for text")
let tr = DataFormats.transposed(DataTable(headers: ["Veld", "Waarde"], rows: [["Thuis", "Ajax"], ["Uit", "PSV", "extra"]]))
check(tr.headers == ["Veld", "Thuis", "Uit"] && tr.rows == [["Waarde", "Ajax", "PSV"], ["", "", "extra"]], "transpose with names")
check(DataFormats.transposed(DataTable(headers: nil, rows: [["a", "b"], ["c", "d"]])).rows == [["a", "c"], ["b", "d"]], "transpose")
check(DataSourceConfig.nextRow(2, by: 1, count: 3, wrap: true) == 0 && DataSourceConfig.nextRow(2, by: 1, count: 3, wrap: false) == 2,
      "loop wraps, no loop stops on the last row")
check(DataSourceConfig.nextRow(0, by: -1, count: 3, wrap: true) == 2, "loop backwards")
let oldCfg = try! JSONDecoder().decode(DataSourceConfig.self, from: d(#"{"name":"x","url":"y"}"#))
check(oldCfg.loop && !oldCfg.transpose, "older projects: loop on, no transpose")

// A ticker: every row of a column one after another (empty cells skipped), format per row, own separator
let news = [["Storm op komst", "NOS"], ["", "x"], ["Ajax wint", "Sport"]]
var tick = DataBinding(inputID: UUID(), fieldID: "Ticker.Text", sourceID: UUID(), column: 0, target: .allRows)
check(tick.value(rows: news, headers: ["Kop", "Bron"], selected: 2) == "Storm op komst  •  Ajax wint", "all rows joined (\(tick.value(rows: news, selected: 0) ?? "nil"))")
tick.format = "{0} ({Bron})"; tick.separator = " | "
check(tick.value(rows: news, headers: ["Kop", "Bron"], selected: 0) == "Storm op komst (NOS) | Ajax wint (Sport)", "format per row, own separator")
check(tick.value(rows: [], selected: 0) == nil, "no rows yet: keep what the ticker shows")
let oldBind = try! JSONDecoder().decode(DataBinding.self, from: d(#"{"inputID":"\#(UUID().uuidString)","fieldID":"f","sourceID":"\#(UUID().uuidString)","column":0}"#))
check(oldBind.separator == "  •  ", "older projects: the default separator")

// 2.9.3: damaged / hostile .xlsx values never crash
check(DataFormats.columnIndex("ZZZZZZZZZZZZZZZZZZZZ1") == DataFormats.maxColumns - 1, "column overflow capped")
check(DataFormats.columnIndex("C12") == 2, "column C")
check(!DataFormats.excelDate(.infinity, .date).isEmpty && !DataFormats.excelDate(1e300, .dateTime).isEmpty, "date overflow")
check((try? DataFormats.parseXLSX(Data(repeating: 0x50, count: 100), sheet: "")) == nil, "garbage is not Excel")

// --- 3.0.0 data binding: {{templates}}, number format, freshness, freeze / keep-last config
let cHdr = ["country", "chips", "Name"]
let cRow = ["NL", "1234567", "Anna"]
check(DataBinding.applyFormat("{{country}} · {{chips}}", value: "NL", row: cRow, headers: cHdr) == "NL · 1234567", "double-brace template")
check(DataBinding.applyFormat("{{ Name }}: {0} ({chips})", value: "NL", row: cRow, headers: cHdr) == "Anna: NL (1234567)", "double + single braces, spaces inside")
check(DataBinding.applyFormat("{{nope}} {x", value: "v", row: cRow, headers: cHdr) == "{{nope}} {x", "unknown / unclosed stay as written")
check(DataBinding.applyFormat("{{chips}} chips", value: "NL", row: cRow, headers: cHdr, grouped: true) == "1,234,567 chips", "template numbers grouped")
check(DataBinding.templateColumns("{{country}} · {chips} {{country}} {0} {{ }}") == ["country", "chips"], "template columns listed once, in order")
check(DataFormats.grouped("1234") == "1,234" && DataFormats.grouped("1234567.50") == "1,234,567.50" && DataFormats.grouped("-9876543") == "-9,876,543",
      "grouped numbers")
check(DataFormats.grouped("999") == "999" && DataFormats.grouped("12:30") == "12:30" && DataFormats.grouped("Anna") == "Anna"
      && DataFormats.grouped("1,234") == "1,234" && DataFormats.grouped("007654") == "007654" && DataFormats.grouped("") == "",
      "non-numbers, short numbers and codes with leading zeros stay")
var nb = DataBinding(inputID: UUID(), fieldID: "Chips.Text", sourceID: UUID(), column: 1)
nb.numberFormat = true
check(nb.value(rows: [cRow], headers: cHdr, selected: 0) == "1,234,567", "number format on a plain column")
nb.target = .color
check(nb.value(rows: [cRow], headers: cHdr, selected: 0) == "1234567", "number format only for text")
nb.target = .text; nb.format = "{{country}} · {{chips}}"
check(nb.value(rows: [cRow], headers: cHdr, selected: 0) == "NL · 1,234,567", "template + number format")
check(try! JSONDecoder().decode(DataBinding.self, from: JSONEncoder().encode(nb)).numberFormat, "numberFormat round trip")
check(!old.numberFormat, "older bindings: no number format")
check(!oldCfg.freezeOnAir && oldCfg.keepLast, "older sources: no freeze, keep last value")
var newCfg = DataSourceConfig(name: "x", url: "y"); newCfg.freezeOnAir = true; newCfg.keepLast = false
let backCfg = try! JSONDecoder().decode(DataSourceConfig.self, from: JSONEncoder().encode(newCfg))
check(backCfg.freezeOnAir && !backCfg.keepLast, "freeze / keep-last round trip")
check(DataFreshness.of(age: 2, poll: 5, failed: false) == .fresh, "fresh")
check(DataFreshness.of(age: 14, poll: 5, failed: false) == .fresh && DataFreshness.of(age: 16, poll: 5, failed: false) == .stale(age: 16), "stale after 3 polls")
check(DataFreshness.of(age: 9, poll: 1, failed: false) == .fresh && DataFreshness.of(age: 11, poll: 1, failed: false) == .stale(age: 11), "stale floor 10 s")
check(DataFreshness.of(age: 3, poll: 5, failed: true) == .failed(age: 3), "failed refresh")
check(DataFreshness.of(age: nil, poll: 5, failed: false) == .stale(age: -1) && DataFreshness.of(age: nil, poll: 5, failed: true) == .failed(age: -1), "never read")
check(DataFreshness.ageText(12) == "12s" && DataFreshness.ageText(180) == "3m" && DataFreshness.ageText(7200) == "2h" && DataFreshness.ageText(-1) == "–", "age text")

// --- a file that is no text must not reach a title: refused, so the last values stay
func refused(_ data: Data, _ f: DataFormat = .csv) -> Bool {
    do { _ = try DataFormats.parse(data, format: f, name: "score.csv"); return false } catch { return error as? DataFormatError == .notText }
}
var rubbish = Data(), seed: UInt64 = 5
for _ in 0..<4000 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; rubbish.append(UInt8(truncatingIfNeeded: seed >> 40)) }
let pngHead = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, 7, 0x80, 0, 0, 4, 0x38, 8, 6, 0, 0, 0])
let zipHead = Data([0x50, 0x4B, 3, 4, 20, 0, 6, 0, 8, 0, 0, 0, 33, 0, 0x7A, 0x11])
for f in [DataFormat.auto, .csv, .text] {
    check(refused(rubbish, f) && refused(pngHead, f) && refused(zipHead, f), "random bytes, PNG and zip as \(f): not a text file")
}
check(refused(Data(rubbish.filter { $0 != 0 })), "random bytes without a zero")
check(refused(Data(repeating: 0, count: 512)), "only zeros")
check(refused(d("name,pts") + Data([0]) + d("Anna,3")), "a zero inside")
for (what, data) in [("UTF-16 LE without BOM", "naam,punten\nAnna,김3\n".data(using: .utf16LittleEndian)!), ("UTF-16 BE without BOM", "naam,punten\nAnna,김3\n".data(using: .utf16BigEndian)!),
                     ("UTF-16 LE with BOM", Data([0xFF, 0xFE]) + "naam,punten\nAnna,김3\n".data(using: .utf16LittleEndian)!), ("zeros after the text", d("naam,punten\nAnna,김3\n") + Data(repeating: 0, count: 9))] {
    let t = try? DataFormats.parse(data, format: .csv, name: "a.csv")
    check(t?.headers == ["naam", "punten"] && t?.rows.first == ["Anna", "김3"], "\(what) is read: \(String(describing: t))")
}
check((try? DataFormats.parse(d("1,2") + Data([0]), format: .csv, hasHeader: false))?.rows == [["1", "2"]], "a short text with one zero after it")
check(!refused(Data([0x02]) + d("12:34 1 0") + Data([0x03, 0x0D, 0x0A])), "a scoreboard line between STX and ETX is text")
check(!refused(d("a,b\r\n1,2\r\n") + Data([0x1A])) && !refused(d("")) && !refused(Data([0x43, 0x61, 0x66, 0xE9, 0x2C, 0x31])), "Ctrl-Z at the end, an empty file, Latin-1")
for e in [cp949, String.Encoding.shiftJIS, .windowsCP1250, .isoLatin1, .macOSRoman] {
    let s = e == cp949 ? "이름,점수\n홍길동,3" : e == .shiftJIS ? "名前,点\n山田,3" : "Café,1\nZoë,3"
    if let b = s.data(using: e) { check(!refused(b), "\(e) is not refused") }
}

if failures == 0 { print("datasources test: PASS") } else { print("datasources test: \(failures) FAILED"); exit(1) }
