import Foundation
import Compression

// Pure data-source logic (no UI, no engine): source / binding models, file formats (CSV, Excel, JSON, XML / RSS,
// text) and the table model titles draw. Tested standalone by tests/datasources (bash tests/datasources/run.sh).

/// What a data source reads. `auto` decides by file extension, then by the content.
enum DataFormat: String, Codable, CaseIterable, Identifiable {
    case auto, csv, excel, json, xml, text
    var id: String { rawValue }
}

/// vMix "Data Sources": a Google Sheet, CSV, Excel file, JSON / XML / RSS feed or text file feeding titles.
struct DataSourceConfig: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var url: String                       // Google Sheets link, http(s) URL, or a local file path
    var format: DataFormat = .auto
    var path = ""                         // Excel: sheet name or number · JSON: key path (a.b.0) · XML: row element
    var pollSeconds: Double = 5
    var hasHeader = true                  // CSV / Excel / text: the first row holds the column names
    var row = 0                           // selected data row (0 = first row after the header)
    var autoNext = false
    var autoNextSeconds: Double = 10
    /// Auto next: after the last row back to the first (off = stop on the last row).
    var loop = true
    /// Rows ↔ columns: for sheets laid out as "label | value" lines (the first column becomes the column names).
    var transpose = false
    /// 2.9.4: added from another device (API): its image cells may name web pictures only, not this Mac's files.
    var addedRemotely = false
    /// 3.0.0: while a title bound to this source is on air its fields keep what they show; the new row lands
    /// when the title goes off air.
    var freezeOnAir = false
    /// 3.0.0: when a refresh fails the titles keep the last good value (off: the bound text goes blank).
    var keepLast = true

    init(name: String, url: String) {
        self.name = name
        self.url = url
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? d }
        id = v(.id, UUID())
        name = v(.name, "")
        url = v(.url, "")
        format = v(.format, .auto)
        path = v(.path, "")
        pollSeconds = min(max(v(.pollSeconds, 5), 0), 1e9)
        hasHeader = v(.hasHeader, true)
        row = min(max(v(.row, 0), 0), 1_000_000_000)
        autoNext = v(.autoNext, false)
        autoNextSeconds = min(max(v(.autoNextSeconds, 10), 0), 1e9)
        loop = v(.loop, true)
        transpose = v(.transpose, false)
        addedRemotely = v(.addedRemotely, false)
        freezeOnAir = v(.freezeOnAir, false)
        keepLast = v(.keepLast, true)
    }

    /// The row after `current` moved by `d` among `count` rows: wraps when `wrap`, else stops at the ends.
    static func nextRow(_ current: Int, by d: Int, count: Int, wrap: Bool) -> Int {
        guard count > 0 else { return 0 }
        let r = current + d
        return wrap ? (r % count + count) % count : max(0, min(count - 1, r))
    }
}

/// Which title-field property a column drives.
enum DataTarget: String, Codable, CaseIterable, Identifiable {
    case text, image, color, visible, table
    case allRows = "allrows"      // every row of the column one after another (a ticker)
    var id: String { rawValue }
}

/// Which row a binding reads: the selected row (plus an offset, for lists like "next up" / standings
/// built from separate fields) or always the same row.
enum DataRowMode: String, Codable, CaseIterable, Identifiable {
    case selected, fixed
    var id: String { rawValue }
}

struct DataBinding: Codable, Equatable, Hashable, Identifiable {
    var id = UUID()
    var inputID: UUID
    var fieldID: String
    var sourceID: UUID
    var column: Int
    var target: DataTarget = .text
    var rowMode: DataRowMode = .selected
    var rowOffset = 0                     // .selected: selected row + this
    var fixedRow = 0                      // .fixed: this row (0 = first data row)
    /// Name of the column when it was bound: the binding follows it when columns move ("" = by number only).
    var columnName = ""
    /// Text: "Naam: {0}". {0} = the cell, {Column name} = another column of the same row. "" = the cell as is.
    var format = ""
    /// .allRows: between two rows.
    var separator = "  •  "
    /// 3.0.0: numbers in the text read 1,234 (thousands separators).
    var numberFormat = false

    init(inputID: UUID, fieldID: String, sourceID: UUID, column: Int, target: DataTarget = .text,
         rowMode: DataRowMode = .selected, rowOffset: Int = 0, fixedRow: Int = 0) {
        self.inputID = inputID
        self.fieldID = fieldID
        self.sourceID = sourceID
        self.column = column
        self.target = target
        self.rowMode = rowMode
        self.rowOffset = rowOffset
        self.fixedRow = fixedRow
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? d }
        id = v(.id, UUID())
        inputID = try c.decode(UUID.self, forKey: .inputID)
        fieldID = try c.decode(String.self, forKey: .fieldID)
        sourceID = try c.decode(UUID.self, forKey: .sourceID)
        column = v(.column, 0)
        target = v(.target, .text)
        rowMode = v(.rowMode, .selected)
        rowOffset = min(max(v(.rowOffset, 0), -1_000_000_000), 1_000_000_000)
        fixedRow = v(.fixedRow, 0)
        columnName = v(.columnName, "")
        format = v(.format, "")
        separator = v(.separator, "  •  ")
        numberFormat = v(.numberFormat, false)
    }

    /// The column to read: the one named `columnName` (case and spaces ignored) when it exists, else `column`.
    func resolvedColumn(headers: [String]) -> Int {
        let want = DataBinding.key(columnName)
        guard !want.isEmpty, let i = headers.firstIndex(where: { DataBinding.key($0) == want }) else { return column }
        return i
    }

    /// Shows one row (not a ticker or a table of all rows).
    var ofOneRow: Bool { target != .allRows && target != .table }

    /// Every column the link shows: its own and those its template names.
    func columnsRead(headers: [String]) -> [Int] {
        let named = target == .text ? DataBinding.templateColumns(format) : []
        return [resolvedColumn(headers: headers)] + named.compactMap { n in headers.firstIndex { DataBinding.key($0) == DataBinding.key(n) } }
    }

    private static func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// Fills a format: {0} → value, {Name} → that column of `row`; unknown placeholders stay as written.
    /// 3.0.0: `{{Name}}` / `{{0}}` (double braces) work the same, so "{{country}} · {{chips}}" reads naturally.
    /// `grouped`: every number substituted gets thousands separators.
    static func applyFormat(_ f: String, value: String, row: [String], headers: [String], grouped: Bool = false) -> String {
        guard !f.isEmpty else { return grouped ? DataFormats.grouped(value) : value }
        func cell(_ s: String) -> String { grouped ? DataFormats.grouped(s) : s }
        var out = ""
        var rest = Substring(f)
        while let open = rest.firstIndex(of: "{") {
            let afterOpen = rest.index(after: open)
            let double = afterOpen < rest.endIndex && rest[afterOpen] == "{"
            let nameStart = double ? rest.index(after: afterOpen) : afterOpen
            let closer: String = double ? "}}" : "}"
            guard let close = rest.range(of: closer, range: nameStart..<rest.endIndex) else { break }
            out += rest[..<open]
            let name = String(rest[nameStart..<close.lowerBound]).trimmingCharacters(in: .whitespaces)
            if name == "0" {
                out += cell(value)
            } else if let c = headers.firstIndex(where: { key($0) == key(name) }) {
                out += c < row.count ? cell(row[c]) : ""
            } else {
                out += rest[open..<close.upperBound]
            }
            rest = rest[close.upperBound...]
        }
        return out + rest
    }

    /// The column names a template mentions, in order ({0} excluded), for the link popover.
    static func templateColumns(_ f: String) -> [String] {
        var out: [String] = []
        var rest = Substring(f)
        while let open = rest.firstIndex(of: "{") {
            let afterOpen = rest.index(after: open)
            let double = afterOpen < rest.endIndex && rest[afterOpen] == "{"
            let nameStart = double ? rest.index(after: afterOpen) : afterOpen
            guard let close = rest.range(of: double ? "}}" : "}", range: nameStart..<rest.endIndex) else { break }
            let n = String(rest[nameStart..<close.lowerBound]).trimmingCharacters(in: .whitespaces)
            if !n.isEmpty, n != "0", !out.contains(n) { out.append(n) }
            rest = rest[close.upperBound...]
        }
        return out
    }

    /// Row text: "" = selected row, "+2" / "-1" = selected row plus / minus, "3" = always row 3 (1-based).
    static func row(_ s: String) -> (DataRowMode, Int, Int)? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return (.selected, 0, 0) }
        if t.hasPrefix("+") || t.hasPrefix("-"), let n = Int(t), n > -1_000_000_000, n < 1_000_000_000 { return (.selected, n, 0) }
        if let n = Int(t), n >= 1, n < 1_000_000_000 { return (.fixed, 0, n - 1) }
        return nil
    }

    /// The data row this binding reads when `selected` is the source's selected row.
    func rowIndex(selected: Int) -> Int { rowMode == .fixed ? fixedRow : selected + rowOffset }

    /// The cell this binding shows: nil while the source has no rows yet (keep what the title shows),
    /// "" when the row or column doesn't exist (an offset past the end shows nothing, as in vMix).
    /// Text bindings apply `format` (also when the cell is missing, so "Naam: {0}" keeps its label).
    func value(rows: [[String]], headers: [String] = [], selected: Int) -> String? {
        guard !rows.isEmpty else { return nil }
        if target == .allRows {
            let col = resolvedColumn(headers: headers)
            return rows.compactMap { row -> String? in
                let cell = row.indices.contains(col) ? row[col] : ""
                guard !cell.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                return DataBinding.applyFormat(format, value: cell, row: row, headers: headers, grouped: numberFormat)
            }.joined(separator: separator)
        }
        let r = rowIndex(selected: selected)
        let col = resolvedColumn(headers: headers)
        let row = rows.indices.contains(r) ? rows[r] : []
        let cell = row.indices.contains(col) ? row[col] : ""
        if target == .text, !format.isEmpty, !row.isEmpty {
            return DataBinding.applyFormat(format, value: cell, row: row, headers: headers, grouped: numberFormat)
        }
        return target == .text && numberFormat ? DataFormats.grouped(cell) : cell
    }
}

/// The row each link last wrote, to tell a row that vanished from the data (a title on air keeps what it shows) from a
/// selection moved past the end (shows nothing).
struct DataShownRows {
    private var at: [UUID: (source: UUID, row: Int)] = [:]

    /// A project was opened: its titles show the rows saved with it.
    init(_ bindings: [DataBinding] = [], selected: (UUID) -> Int? = { _ in nil }) {
        for b in bindings { if let s = selected(b.sourceID) { at[b.id] = (b.sourceID, b.rowIndex(selected: s)) } }
    }

    /// Before a link writes: true = its row is gone from the data and the title is on air, leave the title alone. Only for a
    /// title that clearly shows one person of one source. In a list, or with one title per player, the rows below have moved
    /// up and the kept name would be on air twice; with a second source it would stand beside another person's values.
    mutating func keeps(_ b: DataBinding, among all: [DataBinding], headers: [String], count: Int, selected: Int, airs: (UUID) -> Bool, onDesk: () -> Bool) -> Bool {
        guard b.ofOneRow else { return count == 0 && airs(b.inputID) }
        guard count > 0 else { return false }           // no rows at all: nothing is written anyway
        let r = b.rowIndex(selected: selected)
        if r >= 0, r < count { at[b.id] = (b.sourceID, r); return false }
        if let last = at[b.id], last.source == b.sourceID, last.row == r, airs(b.inputID),
           onlyOne(b, all, headers, count, selected, airs), !onDesk() { return true }
        at[b.id] = nil
        return false
    }

    /// The link whose text says who it is, of a title's links whose row is gone: the leftmost column with words in it.
    /// (Two people may share a city or a country.)
    static func who(_ gone: [DataBinding], headers: [String], text: (String) -> String) -> String? {
        gone.filter { $0.target == .text }.map { ($0.resolvedColumn(headers: headers), name(text($0.fieldID))) }
            .filter { $0.1.contains(where: \.isLetter) }.min { $0.0 < $1.0 }?.1
    }
    static func name(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// No other line of this title, and no other title on air, shows a row in a column that this link's line reads (the whole
    /// line counts: chips never stay without their name), and the title reads rows of this source only.
    private func onlyOne(_ b: DataBinding, _ all: [DataBinding], _ headers: [String], _ count: Int, _ selected: Int, _ airs: (UUID) -> Bool) -> Bool {
        let rows = all.filter(\.ofOneRow), mine = rows.filter { $0.inputID == b.inputID }
        guard mine.allSatisfy({ $0.sourceID == b.sourceID }) else { return false }
        let r = b.rowIndex(selected: selected)
        let line = Set(mine.filter { $0.rowIndex(selected: selected) == r }.flatMap { $0.columnsRead(headers: headers) })
        return !rows.contains {
            $0.sourceID == b.sourceID && (0..<count).contains($0.rowIndex(selected: selected))
                && !line.isDisjoint(with: $0.columnsRead(headers: headers)) && ($0.inputID == b.inputID || airs($0.inputID))
        }
    }
}

/// Parsed data: column names (nil = the data has none; the caller numbers the columns) and rows.
struct DataTable: Equatable {
    var headers: [String]?
    var rows: [[String]]
}

enum DataFormatError: Error, Equatable {
    case notExcel, noSheet(String), badJSON, pathNotFound(String), badXML, noRows, notText
}

/// How fresh a source is (3.0.0): the green / amber light in the title editor and the Title Desk.
enum DataFreshness: Equatable {
    case fresh
    case stale(age: Int)       // seconds since the last good read (-1 = never read)
    case failed(age: Int)     // the last refresh failed

    var isFresh: Bool { self == .fresh }

    /// `age`: seconds since the last good read (nil = never); `poll`: the source's refresh interval.
    static func of(age: TimeInterval?, poll: TimeInterval, failed: Bool) -> DataFreshness {
        guard let age else { return failed ? .failed(age: -1) : .stale(age: -1) }
        let a = max(0, Int(age))
        if failed { return .failed(age: a) }
        return age > max(poll * 3, 10) ? .stale(age: a) : .fresh
    }

    /// "12s", "3m", "2h" ("–" never).
    static func ageText(_ seconds: Int) -> String {
        if seconds < 0 { return "–" }
        if seconds < 90 { return "\(seconds)s" }
        if seconds < 5400 { return "\(Int((Double(seconds) / 60).rounded()))m" }
        return "\(Int((Double(seconds) / 3600).rounded()))h"
    }
}

enum DataFormats {
    /// "1234567.5" → "1,234,567.5". Anything that isn't a plain number (text, already grouped, dates) stays as it is.
    static func grouped(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        var body = Substring(t)
        var sign = ""
        if body.hasPrefix("-") || body.hasPrefix("+") { sign = String(body.removeFirst()) }
        let parts = body.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let intPart = parts.first, !intPart.isEmpty, intPart.allSatisfy({ $0.isASCII && $0.isNumber }),
              parts.count == 1 || (parts[1].allSatisfy { $0.isASCII && $0.isNumber } && !parts[1].isEmpty),
              intPart.count > 3, !(intPart.hasPrefix("0") && intPart.count > 1) else { return s }
        var out = ""
        for (i, ch) in intPart.reversed().enumerated() {
            if i > 0, i % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return sign + String(out.reversed()) + (parts.count == 2 ? "." + parts[1] : "")
    }

    /// Rows ↔ columns. With column names, they become the first column and the first column the names.
    static func transposed(_ t: DataTable) -> DataTable {
        let grid = (t.headers.map { [$0] } ?? []) + t.rows
        let width = grid.map { $0.count }.max() ?? 0
        let out = (0..<width).map { c in grid.map { c < $0.count ? $0[c] : "" } }
        guard t.headers != nil, let first = out.first else { return DataTable(headers: nil, rows: out) }
        return DataTable(headers: first, rows: Array(out.dropFirst()))
    }

    // MARK: Detection

    static func detect(_ data: Data, name: String) -> DataFormat {
        let lower = name.lowercased()
        let ext = (lower.split(separator: "?").first.map(String.init) ?? lower).split(separator: ".").last.map(String.init) ?? ""
        switch ext {
        case "xlsx", "xlsm": return .excel
        case "json", "geojson": return .json
        case "xml", "rss", "atom": return .xml
        case "csv", "tsv": return .csv
        case "txt": return .text
        default: break
        }
        if lower.contains("docs.google.com/spreadsheets") { return .csv }
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return .excel }
        let head = String(decoding: data.prefix(512), as: UTF8.self).drop { $0 == "\u{FEFF}" || $0.isWhitespace }
        if head.hasPrefix("{") || head.hasPrefix("[") { return .json }
        if head.hasPrefix("<") { return .xml }
        return .csv
    }

    /// Reads `data` as `format` (auto: detected from `name`, the URL or file path, and the content).
    static func parse(_ data: Data, format: DataFormat, name: String = "", path: String = "",
                      hasHeader: Bool = true) throws -> DataTable {
        let f = format == .auto ? detect(data, name: name) : format
        switch f {
        case .auto, .csv: return withHeader(parseCSV(try readableText(data)), hasHeader)
        case .text: return withHeader(parseText(try readableText(data)), hasHeader)
        case .excel: return withHeader(try parseXLSX(data, sheet: path), hasHeader)
        case .json: return try parseJSON(data, path: path, hasHeader: hasHeader)
        case .xml: return try parseXML(data, path: path)
        }
    }

    /// The text of a CSV / text file. A picture, a zip or a damaged file is refused (the title keeps its last values): a zero
    /// character inside, or 1 in 50 characters a control character that text files don't have. Zeros after the text are padding.
    static func readableText(_ d: Data) throws -> String {
        var s = text(d)
        while s.unicodeScalars.last?.value == 0 { s.unicodeScalars.removeLast() }
        if s.isEmpty && !d.isEmpty && d.contains(0) { throw DataFormatError.notText }        // only zeros: written during a power cut
        var odd = 0, n = 0
        for u in s.unicodeScalars {
            n += 1
            switch u.value {
            case 0: throw DataFormatError.notText
            case 0x05...0x08, 0x0E...0x19: odd += 1        // 01-04 (serial scoreboards), tab, line ends, Ctrl-Z, 1C-1F do occur
            default: break
            }
        }
        if odd * 50 > n { throw DataFormatError.notText }
        return s
    }

    /// UTF-16 without a byte order mark: its zero bytes (from commas, digits, line ends) are all on one side of the pairs.
    private static func bareUTF16(_ d: Data) -> String? {
        guard d.count % 2 == 0, d.contains(0) else { return nil }
        var side = [0, 0]
        for (i, b) in d.enumerated() where b == 0 { side[i % 2] += 1 }
        guard side[0] == 0 || side[1] == 0, side[0] + side[1] > 1, let s = String(data: d, encoding: side[0] == 0 ? .utf16LittleEndian : .utf16BigEndian),
              !s.unicodeScalars.contains(where: { $0.value < 0x09 }) else { return nil }
        return max(side[0], side[1]) * 10 >= d.count / 2 ? s : nil        // at least 1 in 10 characters
    }

    /// BOM (UTF-8, UTF-16), then UTF-8, then Korean Excel's CP949 when it really reads as Korean, else CP1252.
    static func text(_ d: Data) -> String {
        let bom = [UInt8](d.prefix(2))
        var s = (bom == [0xFF, 0xFE] || bom == [0xFE, 0xFF] ? String(data: d, encoding: .utf16) : nil)
            ?? bareUTF16(d) ?? String(data: d, encoding: .utf8) ?? korean(d)
            ?? String(data: d, encoding: .windowsCP1252) ?? String(decoding: d, as: UTF8.self)
        if s.first == "\u{FEFF}" { s.removeFirst() }
        return s
    }

    /// CP949 text, or nil when the bytes are more likely Western (accented CP1252 often decodes as odd Hangul).
    private static func korean(_ d: Data) -> String? {
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))
        // Everyday Hangul is two high bytes with a lead of B0…C8. "25°C" or "Är" give a low second byte instead,
        // and "¿Án…" gives Hangul glued to a small Latin letter: those count against.
        let b = [UInt8](d)
        var good = 0, bad = 0, i = 0
        while i < b.count {
            if b[i] < 0x80 { i += 1; continue }
            if i + 1 >= b.count || b[i] < 0xA1 || b[i + 1] < 0xA1 { bad += 1 }
            else if (0xB0...0xC8).contains(b[i]) {
                good += 1
                if i + 2 < b.count && (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(b[i + 2]) { bad += 1 }
            }
            i += 2
        }
        guard good > 0, good > bad, let s = String(data: d, encoding: cp949) else { return nil }
        var hangul = false
        for u in s.unicodeScalars {
            switch u.value {
            case 0xAC00...0xD7A3, 0x3131...0x318E: hangul = true
            // what Korean text also holds: Latin-1 signs, Greek / Cyrillic, punctuation and symbols, hanja, full width
            case 0..<0x80, 0xA1...0x0451, 0x2010...0x33FF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF01...0xFFE6: break
            default: return nil
            }
        }
        return hangul ? s : nil
    }

    static func withHeader(_ rows: [[String]], _ hasHeader: Bool) -> DataTable {
        guard hasHeader, let first = rows.first else { return DataTable(headers: nil, rows: rows) }
        return DataTable(headers: first, rows: Array(rows.dropFirst()))
    }

    // MARK: CSV / text

    /// RFC 4180 CSV (quotes, embedded separators / newlines). The separator is whichever of , ; tab
    /// appears most in the first line (outside quotes) — Dutch / German Excel saves CSV with ";".
    static func parseCSV(_ text: String) -> [[String]] {
        let sep = separator(text)
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var it = Array(text)
        if it.first == "\u{FEFF}" { it.removeFirst() }
        var i = 0
        while i < it.count {
            let c = it[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < it.count && it[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"" {
                quoted = true
            } else if c == sep {
                row.append(field); field = ""
            } else if c == "\n" || c == "\r\n" || c == "\r" {
                row.append(field); field = ""
                rows.append(row); row = []
            } else {
                field.append(c)
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }

    static func separator(_ text: String) -> Character {
        var counts: [Character: Int] = [",": 0, ";": 0, "\t": 0]
        var quoted = false
        for c in text {
            if c == "\"" { quoted.toggle(); continue }
            if quoted { continue }
            if c == "\n" || c == "\r" || c == "\r\n" { break }   // "\r\n" is one Character
            if counts[c] != nil { counts[c]! += 1 }
        }
        let best = counts.max { a, b in a.value != b.value ? a.value < b.value : a.key == "," }!
        return best.value > 0 ? best.key : ","
    }

    /// Rows → CSV text (quoted where needed); `parseCSV` reads it back unchanged.
    static func csv(_ rows: [[String]]) -> String {
        rows.map { r in
            r.map { v in
                v.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" || $0 == ";" || $0 == "\t" })
                    ? "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : v
            }.joined(separator: ",")
        }.joined(separator: "\n")
    }

    /// Text file: one row per non-empty line, one column.
    static func parseText(_ text: String) -> [[String]] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { [$0] }
    }

    // MARK: Cell values

    /// "Shown / on" for a visibility binding: anything except empty, 0, false, no, nee, off, hide.
    static func truthy(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !["", "0", "false", "no", "nee", "n", "off", "uit", "hide", "hidden", "verborgen", "-"].contains(t)
    }

    /// Column choice "1,3-4,Score" (1-based numbers, ranges or column names) → 0-based indices.
    /// Empty = every column.
    static func columns(_ spec: String, headers: [String]?, count: Int) -> [Int] {
        let t = spec.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return Array(0..<count) }
        var out: [Int] = []
        for token in t.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let s = token.trimmingCharacters(in: .whitespaces)
            let range = s.split(separator: "-").map { Int($0.trimmingCharacters(in: .whitespaces)) }
            if range.count == 2, let a = range[0], let b = range[1], a >= 1, b >= a {
                if a <= count { out += (a...min(b, count)).map { $0 - 1 } }     // never a list longer than the data
            } else if let n = Int(s), n >= 1 {
                out.append(n - 1)
            } else if let i = headers?.firstIndex(where: { $0.caseInsensitiveCompare(s) == .orderedSame }) {
                out.append(i)
            }
        }
        return out.filter { $0 < count }
    }

    // MARK: Excel (.xlsx)

    /// First sheet, or the sheet named / numbered (1-based) by `sheet`.
    static func parseXLSX(_ data: Data, sheet: String) throws -> [[String]] {
        guard let zip = Zip(data) else { throw DataFormatError.notExcel }
        guard let wb = zip.file("xl/workbook.xml").flatMap({ XMLNode.parse($0) }) else { throw DataFormatError.notExcel }
        let sheets = wb.all("sheet").map { (name: $0.attrs["name"] ?? "", rid: $0.attrs["r:id"] ?? $0.attrs["id"] ?? "") }
        guard !sheets.isEmpty else { throw DataFormatError.noSheet(sheet) }
        let want = sheet.trimmingCharacters(in: .whitespaces)
        var pick = sheets[0]
        if !want.isEmpty {
            if let s = sheets.first(where: { $0.name.caseInsensitiveCompare(want) == .orderedSame }) { pick = s }
            else if let n = Int(want), sheets.indices.contains(n - 1) { pick = sheets[n - 1] }
            else { throw DataFormatError.noSheet(want) }
        }
        var target = "worksheets/sheet\(sheets.firstIndex { $0.rid == pick.rid }.map { $0 + 1 } ?? 1).xml"
        if let rels = zip.file("xl/_rels/workbook.xml.rels").flatMap({ XMLNode.parse($0) }),
           let r = rels.all("Relationship").first(where: { $0.attrs["Id"] == pick.rid }), let t = r.attrs["Target"] {
            target = t
        }
        let sheetPath = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
        guard let ws = zip.file(sheetPath).flatMap({ XMLNode.parse($0) }) else { throw DataFormatError.noSheet(want) }

        let shared: [String] = zip.file("xl/sharedStrings.xml").flatMap { XMLNode.parse($0) }?
            .all("si").map { $0.all("t").map(\.text).joined() } ?? []
        let dateStyles = xlsxDateStyles(zip)
        let timeStyles = xlsxTimeStyles(zip)

        var rows: [[String]] = []
        var cells = 0
        for rowNode in ws.all("row") {
            var row: [String] = []
            for c in rowNode.children where c.name == "c" {
                let col = c.attrs["r"].map(columnIndex) ?? row.count
                var v = c.first("v")?.text ?? ""
                switch c.attrs["t"] {
                case "s": v = Int(v).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? ""
                case "inlineStr": v = c.all("t").map(\.text).joined()
                case "b": v = v == "1" ? "TRUE" : "FALSE"
                case "str", "e": break
                default:
                    if let s = c.attrs["s"].flatMap(Int.init), let kind = dateStyles[s], let d = Double(v) {
                        v = excelDate(d, kind, time: timeStyles[s] ?? "HH:mm")
                    } else {
                        v = number(v)
                    }
                }
                if col >= row.count { row += Array(repeating: "", count: col - row.count + 1) }
                row[col] = v
            }
            let r = min(maxRows, max(rows.count, rowNode.attrs["r"].flatMap(Int.init).map { $0 - 1 } ?? rows.count))
            if r >= maxRows { break }
            while rows.count < r { rows.append([]) }       // keep empty rows where the sheet has them
            // 2.9.4: total cells too — far-right cells in many rows padded every row to that width (GBs of "")
            cells += row.count
            if cells > maxCells { break }
            rows.append(row)
        }
        while let last = rows.last, last.allSatisfy({ $0.isEmpty }) { rows.removeLast() }
        return rows.map { r in r.allSatisfy({ $0.isEmpty }) ? [] : r }.filter { !$0.isEmpty }
    }

    /// 2.9.3: limits for a damaged or hostile .xlsx (Excel's own: 16 384 columns, 1 048 576 rows).
    static let maxColumns = 16_384, maxRows = 1_048_576, maxCells = 2_000_000
    static let maxZipEntry = 256 << 20                         // 256 MB unpacked per part

    /// "C12" → 2 (column letters, 0-based).
    static func columnIndex(_ ref: String) -> Int {
        var n = 0
        for ch in ref.uppercased() {
            guard let a = ch.asciiValue, a >= 65, a <= 90 else { break }
            n = n * 26 + Int(a - 64)
            if n > maxColumns { return maxColumns - 1 }       // 2.9.3: "ZZZZZZZZZZZZZZ1" overflowed Int (crash)
        }
        return max(0, n - 1)
    }

    /// Excel numbers come as "3" / "2.5" / "0.30000000000000004" — show them as a person typed them.
    static func number(_ s: String) -> String {
        guard let d = Double(s), d.isFinite else { return s }
        if d == d.rounded(), abs(d) < 1e15 { return String(Int64(d)) }
        var t = String(format: "%.10g", d)
        if t.contains("e") { t = s }
        return t
    }

    enum DateKind { case date, time, dateTime }

    /// Style index → date / time kind, for cells whose number format shows a date or time.
    static func xlsxDateStyles(_ zip: Zip) -> [Int: DateKind] {
        guard let st = zip.file("xl/styles.xml").flatMap({ XMLNode.parse($0) }) else { return [:] }
        var custom: [Int: DateKind] = [:]
        for f in st.all("numFmt") {
            guard let id = f.attrs["numFmtId"].flatMap(Int.init), let code = f.attrs["formatCode"],
                  let k = dateKind(code: code) else { continue }
            custom[id] = k
        }
        func builtIn(_ id: Int) -> DateKind? {
            switch id {
            case 14...17: return .date
            case 18...21, 45...47: return .time
            case 22: return .dateTime
            default: return custom[id]
            }
        }
        var out: [Int: DateKind] = [:]
        if let xfs = st.first("cellXfs") {
            for (i, xf) in xfs.children.filter({ $0.name == "xf" }).enumerated() {
                if let id = xf.attrs["numFmtId"].flatMap(Int.init), let k = builtIn(id) { out[i] = k }
            }
        }
        return out
    }

    /// Style index → how its time part is written ("HH:mm", "HH:mm:ss", "mm:ss.S", "[h]:mm:ss" …).
    static func xlsxTimeStyles(_ zip: Zip) -> [Int: String] {
        guard let st = zip.file("xl/styles.xml").flatMap({ XMLNode.parse($0) }) else { return [:] }
        var codes = [18: "h:mm am/pm", 19: "h:mm:ss am/pm", 20: "h:mm", 21: "h:mm:ss", 22: "h:mm",
                     45: "mm:ss", 46: "[h]:mm:ss", 47: "mm:ss.0"]
        for f in st.all("numFmt") {
            if let id = f.attrs["numFmtId"].flatMap(Int.init), let code = f.attrs["formatCode"] { codes[id] = code }
        }
        var out: [Int: String] = [:]
        if let xfs = st.first("cellXfs") {
            for (i, xf) in xfs.children.filter({ $0.name == "xf" }).enumerated() {
                if let code = xf.attrs["numFmtId"].flatMap(Int.init).flatMap({ codes[$0] }) { out[i] = timeFormat(code: code) }
            }
        }
        return out
    }

    /// Seconds, fractions and elapsed [h] / [m] / [s] as the cell asks; AM/PM stays on the 24-hour clock as before.
    static func timeFormat(code: String) -> String {
        var plain = "", inQuote = false, skip = false
        for ch in code.lowercased() {
            if skip { skip = false; continue }
            if ch == "\\" { skip = true; continue }
            if ch == "\"" { inQuote.toggle(); continue }
            if inQuote { continue }
            if ch == ";" { break }
            plain.append(ch)
        }
        var elapsed = ""
        for e in ["[hh]", "[h]", "[mm]", "[m]", "[ss]", "[s]"] where plain.contains(e) { elapsed = e; break }
        plain = plain.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
        let seconds = plain.contains("s") || elapsed.hasPrefix("[s")
        var fraction = ""
        if seconds, let r = plain.range(of: #"\.0{1,3}"#, options: .regularExpression) {
            fraction = "." + String(repeating: "S", count: plain[r].count - 1)
        }
        let tail = seconds ? ":ss" + fraction : ""
        if elapsed.hasPrefix("[h") { return elapsed + (plain.contains("m") ? ":mm" : "") + tail }
        if elapsed.hasPrefix("[m") { return elapsed + tail }
        if elapsed.hasPrefix("[s") { return elapsed + fraction }
        if seconds && !plain.contains("h") { return (plain.contains("m") ? "mm:" : "") + "ss" + fraction }
        return "HH:mm" + tail
    }

    static func dateKind(code: String) -> DateKind? {
        // drop quoted text, escaped characters and [colour] / [$-locale] parts
        var plain = ""
        var inQuote = false, inBracket = false, skip = false
        var bracket = "", elapsed = false
        for ch in code.lowercased() {
            if skip { skip = false; continue }
            if ch == "\\" { skip = true; continue }
            if ch == "\"" { inQuote.toggle(); continue }
            if inQuote { continue }
            if ch == "[" { inBracket = true; bracket = ""; continue }
            if ch == "]" {
                inBracket = false
                if let f = bracket.first, "hms".contains(f), bracket.allSatisfy({ $0 == f }) { elapsed = true }   // [h] / [mm] / [s]
                continue
            }
            if inBracket { bracket.append(ch); continue }
            plain.append(ch)
        }
        let hasDate = plain.contains("d") || plain.contains("y")
        let hasTime = plain.contains("h") || plain.contains("s") || elapsed
        switch (hasDate, hasTime) {
        case (true, true): return .dateTime
        case (true, false): return .date
        case (false, true): return .time
        default: return nil
        }
    }

    /// Excel serial day number (1900 system) → "dd-MM-yyyy" / "HH:mm" / both.
    static func excelDate(_ serial: Double, _ kind: DateKind, time: String = "HH:mm") -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let base = cal.date(from: DateComponents(year: 1899, month: 12, day: 30))!
        guard serial.isFinite, abs(serial) < 3_000_000 else { return String(serial) }   // 2.9.3: year ≤ ~10 000
        let digits = time.filter { $0 == "S" }.count
        let scale = [1.0, 10, 100, 1000][min(3, digits)]
        let ticks = (serial * 86400 * scale).rounded()                     // rounded to what is shown
        if kind == .time && time.hasPrefix("[") && ticks >= 0 {            // elapsed: hours / minutes don't wrap
            let all = Int(ticks), per = Int(scale), s = all / per
            let frac = digits > 0 ? String(format: ".%0*d", digits, all % per) : ""
            let width = time.prefix { $0 != "]" }.count - 1                // [h] → 1, [hh] → 2
            switch time.dropFirst().first {
            case "h":
                var out = String(format: "%0*d", width, s / 3600)
                if time.contains(":mm") { out += String(format: ":%02d", s / 60 % 60) }
                if time.contains(":ss") { out += String(format: ":%02d", s % 60) + frac }
                return out
            case "m":
                return String(format: "%0*d", width, s / 60) + (time.contains(":ss") ? String(format: ":%02d", s % 60) + frac : "")
            default:
                return String(format: "%0*d", width, s) + frac
            }
        }
        let clock = time.hasPrefix("[") ? "HH:mm" : time
        let date = base.addingTimeInterval(ticks / scale + (digits > 0 ? 0.0001 : 0))
        let f = DateFormatter()
        f.timeZone = cal.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        switch kind {
        case .date: f.dateFormat = "dd-MM-yyyy"
        case .time: f.dateFormat = clock
        case .dateTime: f.dateFormat = "dd-MM-yyyy " + clock
        }
        return f.string(from: date)
    }

    // MARK: JSON

    /// Rows from a JSON array (found at `path`, or the first array in the document). Objects become columns
    /// (nested objects as "a.b"), arrays of values become positional columns (first row = header when
    /// `hasHeader`, as Google Sheets' API returns them). Keys keep their order from the file.
    static func parseJSON(_ data: Data, path: String, hasHeader: Bool) throws -> DataTable {
        guard let root = JSONValue.parse(text(data)) else { throw DataFormatError.badJSON }
        var node = root
        let p = path.trimmingCharacters(in: .whitespaces)
        if !p.isEmpty {
            for key in p.split(whereSeparator: { $0 == "." || $0 == "/" }).map(String.init) {
                guard let next = node[key] else { throw DataFormatError.pathNotFound(p) }
                node = next
            }
        } else if case .object = root, let arr = root.firstArray() {
            node = arr
        }
        let items: [JSONValue]
        switch node {
        case .array(let a): items = a
        case .object: items = [node]
        default: items = [node]
        }
        if items.isEmpty { return DataTable(headers: [], rows: []) }
        // arrays of arrays: a plain grid
        if items.allSatisfy({ if case .array = $0 { return true } else { return false } }) {
            let grid = items.map { item -> [String] in
                if case .array(let a) = item { return a.map { $0.cellText } } else { return [] }
            }
            return withHeader(grid, hasHeader)
        }
        var headers: [String] = []
        var seen = Set<String>()
        var flat: [[String: String]] = []
        for item in items {
            var row: [String: String] = [:]
            var keys: [String] = []
            item.flatten(prefix: "", into: &row, keys: &keys)
            for k in keys where !seen.contains(k) { seen.insert(k); headers.append(k) }
            flat.append(row)
        }
        return DataTable(headers: headers, rows: flat.map { r in headers.map { r[$0] ?? "" } })
    }

    // MARK: XML / RSS / Atom

    /// One row per repeating element: RSS <item>, Atom <entry>, the element named by `path`
    /// (e.g. "item" or "channel/item"), or else the element that repeats most. Child elements and attributes
    /// become columns ("enclosure.url", "media:content.url" for a child's attributes).
    static func parseXML(_ data: Data, path: String) throws -> DataTable {
        guard let root = XMLNode.parse(data) else { throw DataFormatError.badXML }
        let rowName: String
        let p = path.trimmingCharacters(in: .whitespaces)
        if !p.isEmpty {
            rowName = p.split(whereSeparator: { $0 == "/" || $0 == "." }).last.map(String.init) ?? p
        } else if root.name == "rss" || root.name.hasSuffix(":rdf") || root.name == "RDF" {
            rowName = "item"
        } else if root.name == "feed" {
            rowName = "entry"
        } else {
            var counts: [String: (n: Int, depth: Int)] = [:]
            func walk(_ n: XMLNode, _ d: Int) {
                for c in n.children {
                    let e = counts[c.name] ?? (0, d)
                    counts[c.name] = (e.n + 1, min(e.depth, d))
                    walk(c, d + 1)
                }
            }
            walk(root, 1)
            let best = counts.filter { $0.value.n > 1 }
                .max { a, b in a.value.n != b.value.n ? a.value.n < b.value.n : a.value.depth > b.value.depth }
            guard let name = best?.key else { throw DataFormatError.noRows }
            rowName = name
        }
        let items = root.all(rowName)
        if items.isEmpty { throw p.isEmpty ? DataFormatError.noRows : DataFormatError.pathNotFound(p) }
        var headers: [String] = []
        var seen = Set<String>()
        var flat: [[String: String]] = []
        func add(_ k: String, _ v: String, _ row: inout [String: String]) {
            if row[k] == nil {
                row[k] = v
                if !seen.contains(k) { seen.insert(k); headers.append(k) }
            }
        }
        for item in items {
            var row: [String: String] = [:]
            for (k, v) in item.attrPairs { add(k, v, &row) }
            if item.children.isEmpty { add(item.name, item.text.trimmingCharacters(in: .whitespacesAndNewlines), &row) }
            for c in item.children {
                if c.children.isEmpty {
                    // <title>…</title> → "title"; an empty element that only has attributes (<enclosure url=…/>)
                    // gets just its attribute columns below
                    let t = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty || c.attrs.isEmpty { add(c.name, t, &row) }
                } else {
                    for g in c.children where g.children.isEmpty {
                        add(c.name + "." + g.name, g.text.trimmingCharacters(in: .whitespacesAndNewlines), &row)
                    }
                }
                for (k, v) in c.attrPairs { add(c.name + "." + k, v, &row) }
            }
            flat.append(row)
        }
        return DataTable(headers: headers, rows: flat.map { r in headers.map { r[$0] ?? "" } })
    }
}

// MARK: - Table model (title "table" fields)

/// A title table: CSV text (first row = header when shown) cut into pages of rows and sized columns.
struct TitleTableModel {
    let header: [String]?
    let rows: [[String]]
    let columns: [Int]

    init(text: String, header showHeader: Bool, columns spec: String) {
        var all = DataFormats.parseCSV(text)
        header = showHeader && !all.isEmpty ? all.removeFirst() : nil
        rows = all
        let count = max(header?.count ?? 0, all.map(\.count).max() ?? 0)
        columns = DataFormats.columns(spec, headers: header, count: count)
    }

    func cell(_ row: [String], _ c: Int) -> String { row.indices.contains(c) ? row[c] : "" }

    func pageCount(perPage: Int) -> Int { max(1, (rows.count + max(1, perPage) - 1) / max(1, perPage)) }

    /// Page shown: cycling every `seconds` (when > 0), else the page holding the highlighted row,
    /// else the chosen page (wrapping).
    func page(perPage: Int, chosen: Int, seconds: Double, time: Double, highlight: Int) -> Int {
        let n = pageCount(perPage: perPage)
        if seconds > 0 { return Int(max(0, time) / seconds) % n }
        if highlight >= 0, highlight < rows.count { return highlight / max(1, perPage) }
        return ((chosen % n) + n) % n
    }

    func rows(page: Int, perPage: Int) -> ArraySlice<[String]> {
        let start = min(rows.count, page * max(1, perPage))
        return rows[start..<min(rows.count, start + max(1, perPage))]
    }

    /// Relative column widths from the longest text in each column (so names get room, numbers don't).
    func weights() -> [Double] {
        columns.map { c in
            let longest = ([header.map { cell($0, c) } ?? ""] + rows.map { cell($0, c) }).map(\.count).max() ?? 1
            return Double(min(30, max(2, longest)) + 1)
        }
    }

    /// Column of numbers (scores, times, positions): centred when short, right-aligned when long.
    func align(_ c: Int) -> String {
        let values = rows.map { cell($0, c).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !values.isEmpty, values.allSatisfy(TitleTableModel.isNumberLike) else { return "left" }
        return (values.map(\.count).max() ?? 0) <= 3 ? "center" : "right"
    }

    static func isNumberLike(_ s: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "0123456789+-.,:%'\" ")
        return s.rangeOfCharacter(from: .decimalDigits) != nil && s.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}

// MARK: - Small JSON reader (keeps key order, which JSONSerialization loses)

indirect enum JSONValue: Equatable {
    case object([(String, JSONValue)])
    case array([JSONValue])
    case string(String)
    case number(String)
    case bool(Bool)
    case null

    static func == (a: JSONValue, b: JSONValue) -> Bool {
        switch (a, b) {
        case (.object(let x), .object(let y)): return x.count == y.count && zip(x, y).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        case (.array(let x), .array(let y)): return x == y
        case (.string(let x), .string(let y)), (.number(let x), .number(let y)): return x == y
        case (.bool(let x), .bool(let y)): return x == y
        case (.null, .null): return true
        default: return false
        }
    }

    subscript(key: String) -> JSONValue? {
        switch self {
        case .object(let kv): return kv.first { $0.0 == key }?.1 ?? kv.first { $0.0.caseInsensitiveCompare(key) == .orderedSame }?.1
        case .array(let a): return Int(key).flatMap { a.indices.contains($0) ? a[$0] : nil }
        default: return nil
        }
    }

    /// First array in the document (breadth-first), for feeds like {"data": {"items": [...]}}.
    func firstArray() -> JSONValue? {
        var queue: [JSONValue] = [self]
        while !queue.isEmpty {
            let n = queue.removeFirst()
            if case .array = n { return n }
            if case .object(let kv) = n { queue += kv.map(\.1) }
        }
        return nil
    }

    var cellText: String {
        switch self {
        case .string(let s): return s
        case .number(let n): return n
        case .bool(let b): return b ? "true" : "false"
        case .null: return ""
        case .array(let a): return a.map(\.cellText).joined(separator: ", ")
        case .object(let kv): return kv.map { "\($0.0): \($0.1.cellText)" }.joined(separator: ", ")
        }
    }

    func flatten(prefix: String, into row: inout [String: String], keys: inout [String]) {
        switch self {
        case .object(let kv):
            for (k, v) in kv { v.flatten(prefix: prefix.isEmpty ? k : prefix + "." + k, into: &row, keys: &keys) }
        default:
            let k = prefix.isEmpty ? "value" : prefix
            if row[k] == nil { keys.append(k) }
            row[k] = cellText
        }
    }

    static func parse(_ s: String) -> JSONValue? {
        var p = Parser(Array(s.unicodeScalars))
        p.skip()
        guard let v = p.value() else { return nil }
        p.skip()
        return p.i == p.c.count ? v : nil
    }

    private struct Parser {
        let c: [Unicode.Scalar]
        var i = 0
        init(_ c: [Unicode.Scalar]) { self.c = c }

        mutating func skip() { while i < c.count, [" ", "\n", "\r", "\t", "\u{FEFF}"].contains(c[i]) { i += 1 } }

        mutating func lit(_ w: String) -> Bool {
            let s = Array(w.unicodeScalars)
            guard i + s.count <= c.count, Array(c[i..<i + s.count]) == s else { return false }
            i += s.count
            return true
        }

        var depth = 0
        mutating func value() -> JSONValue? {
            // 3.0.1: a document nested thousands deep would overflow the reader's stack — refuse it as bad JSON
            depth += 1
            defer { depth -= 1 }
            guard depth <= 256 else { return nil }
            skip()
            guard i < c.count else { return nil }
            switch c[i] {
            case "{":
                i += 1
                var kv: [(String, JSONValue)] = []
                skip()
                if i < c.count, c[i] == "}" { i += 1; return .object(kv) }
                while true {
                    skip()
                    guard let k = string() else { return nil }
                    skip()
                    guard i < c.count, c[i] == ":" else { return nil }
                    i += 1
                    guard let v = value() else { return nil }
                    kv.append((k, v))
                    skip()
                    guard i < c.count else { return nil }
                    if c[i] == "," { i += 1; continue }
                    if c[i] == "}" { i += 1; return .object(kv) }
                    return nil
                }
            case "[":
                i += 1
                var a: [JSONValue] = []
                skip()
                if i < c.count, c[i] == "]" { i += 1; return .array(a) }
                while true {
                    guard let v = value() else { return nil }
                    a.append(v)
                    skip()
                    guard i < c.count else { return nil }
                    if c[i] == "," { i += 1; continue }
                    if c[i] == "]" { i += 1; return .array(a) }
                    return nil
                }
            case "\"": return string().map { .string($0) }
            case "t": return lit("true") ? .bool(true) : nil
            case "f": return lit("false") ? .bool(false) : nil
            case "n": return lit("null") ? .null : nil
            default:
                let start = i
                while i < c.count, "+-0123456789.eE".unicodeScalars.contains(c[i]) { i += 1 }
                guard i > start else { return nil }
                return .number(String(String.UnicodeScalarView(c[start..<i])))
            }
        }

        mutating func string() -> String? {
            guard i < c.count, c[i] == "\"" else { return nil }
            i += 1
            var out = String.UnicodeScalarView()
            while i < c.count {
                let ch = c[i]
                i += 1
                if ch == "\"" { return String(out) }
                if ch != "\\" { out.append(ch); continue }
                guard i < c.count else { return nil }
                let e = c[i]
                i += 1
                switch e {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                case "b": out.append("\u{8}")
                case "f": out.append("\u{C}")
                case "u":
                    guard var code = hex4() else { return nil }
                    if (0xD800..<0xDC00).contains(code), i + 1 < c.count, c[i] == "\\", c[i + 1] == "u" {
                        i += 2
                        guard let low = hex4() else { return nil }
                        if (0xDC00..<0xE000).contains(low) { code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00) }
                        else { out.append("\u{FFFD}"); code = low }      // half an emoji (a text cut off): it crashed here
                    }
                    out.append(Unicode.Scalar(code) ?? "\u{FFFD}")
                default: out.append(e)
                }
            }
            return nil
        }

        mutating func hex4() -> UInt32? {
            guard i + 4 <= c.count, let v = UInt32(String(String.UnicodeScalarView(c[i..<i + 4])), radix: 16) else { return nil }
            i += 4
            return v
        }
    }
}

// MARK: - Small XML tree

final class XMLNode {
    let name: String
    var attrs: [String: String]
    var attrPairs: [(String, String)] = []
    var children: [XMLNode] = []
    var text = ""

    init(_ name: String, _ attrs: [String: String]) {
        self.name = name
        self.attrs = attrs
    }

    var deepText: String { children.isEmpty ? text : text + children.map(\.deepText).joined() }

    /// Descendants named `name` (document order). A "prefix:name" element also matches "name".
    func all(_ name: String) -> [XMLNode] {
        var out: [XMLNode] = []
        func walk(_ n: XMLNode) {
            for c in n.children {
                if c.name == name || c.name.split(separator: ":").last.map(String.init) == name { out.append(c) }
                walk(c)
            }
        }
        walk(self)
        return out
    }

    func first(_ name: String) -> XMLNode? {
        for c in children {
            if c.name == name { return c }
            if let f = c.first(name) { return f }
        }
        return nil
    }

    static func parse(_ data: Data) -> XMLNode? {
        let b = Builder()
        let p = XMLParser(data: data)
        p.delegate = b
        p.shouldProcessNamespaces = false
        guard p.parse(), let root = b.root else { return nil }
        return root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLNode?
        var stack: [XMLNode] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            // 3.0.1: the readers walk the tree recursively — refuse absurd nesting instead of overflowing the stack
            if stack.count >= 256 { parser.abortParsing(); return }
            let n = XMLNode(elementName, attributeDict)
            n.attrPairs = attributeDict.sorted { $0.key < $1.key }.filter { !$0.key.hasPrefix("xmlns") }
            if let top = stack.last { top.children.append(n) } else { root = n }
            stack.append(n)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if !stack.isEmpty { stack.removeLast() }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text += string }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            stack.last?.text += String(decoding: CDATABlock, as: UTF8.self)
        }
    }
}

// MARK: - Minimal ZIP reader (for .xlsx: stored and deflated entries)

struct Zip {
    private let data: Data
    private var entries: [String: (method: UInt16, size: Int, rawSize: Int, offset: Int)] = [:]

    init?(_ d: Data) {
        data = Data(d)          // own, zero-based copy
        let n = data.count
        guard n >= 22 else { return nil }
        var eocd = -1
        var i = n - 22
        while i >= max(0, n - 22 - 65_536) {
            if u32(i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        let count = Int(u16(eocd + 10))
        var p = Int(u32(eocd + 16))
        for _ in 0..<count {
            guard p + 46 <= n, u32(p) == 0x0201_4B50 else { return nil }
            let method = u16(p + 10)
            let size = Int(u32(p + 20)), rawSize = Int(u32(p + 24))
            let nameLen = Int(u16(p + 28)), extraLen = Int(u16(p + 30)), commentLen = Int(u16(p + 32))
            let local = Int(u32(p + 42))
            guard p + 46 + nameLen <= n else { return nil }
            let name = String(decoding: data[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            entries[name] = (method, size, rawSize, local)
            p += 46 + nameLen + extraLen + commentLen
        }
    }

    var names: [String] { Array(entries.keys) }

    func file(_ name: String) -> Data? {
        guard let e = entries[name] ?? entries.first(where: { $0.key.caseInsensitiveCompare(name) == .orderedSame })?.value,
              e.offset + 30 <= data.count, u32(e.offset) == 0x0403_4B50 else { return nil }
        let start = e.offset + 30 + Int(u16(e.offset + 26)) + Int(u16(e.offset + 28))
        guard start + e.size <= data.count else { return nil }
        let raw = data[start..<(start + e.size)]
        switch e.method {
        case 0: return Data(raw)
        case 8:
            guard e.rawSize > 0 else { return Data() }
            guard e.rawSize <= DataFormats.maxZipEntry else { return nil }   // 2.9.3: a zip bomb / damaged size
            var out = Data(count: e.rawSize)
            let written = out.withUnsafeMutableBytes { dst in
                Data(raw).withUnsafeBytes { src in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, e.rawSize,
                                              src.bindMemory(to: UInt8.self).baseAddress!, e.size, nil, COMPRESSION_ZLIB)
                }
            }
            return written == e.rawSize ? out : nil
        default: return nil
        }
    }

    private func u16(_ o: Int) -> UInt16 { UInt16(data[o]) | UInt16(data[o + 1]) << 8 }
    private func u32(_ o: Int) -> UInt32 { UInt32(u16(o)) | UInt32(u16(o + 2)) << 16 }
}
