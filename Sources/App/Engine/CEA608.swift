import Foundation

/// 3.0.2 (#143, basvcds): finished caption lines → CEA-608 byte pairs (CC1, field 1, roll-up 2 rows).
/// Pure logic (no UI imports): `tests/cea608/run.sh` compiles it alone.
///
/// The pairs carry odd parity in bit 7 and go into H.264 SEI (A/53 cc_data) one pair per frame slot
/// (see mc_cc608.c). Control codes are sent twice (the standard redundancy; decoders drop the repeat).
enum CEA608 {
    /// Characters per caption row (608 has 32 columns).
    static let columns = 32

    // MARK: control codes (CC1)
    static let rollUp2: (UInt8, UInt8) = (0x14, 0x25)
    static let carriageReturn: (UInt8, UInt8) = (0x14, 0x2D)
    static let eraseDisplayed: (UInt8, UInt8) = (0x14, 0x2C)
    static let pacRow15: (UInt8, UInt8) = (0x14, 0x60)      // row 15, column 0, white

    /// Languages whose letters 608 can show (basic + special + Western European extended sets).
    /// Korean, Japanese, Chinese, Cyrillic, Greek, Arabic, Thai … need CEA-708 (a later step).
    static let latinLanguages: Set<String> = ["en", "es", "fr", "pt", "de", "it", "nl", "da", "nb", "no", "nn",
                                              "sv", "fi", "ca", "gl", "eu", "ga", "id", "ms", "af", "sw", "tl", "fil"]

    /// "en-US", "pt_BR", "es" … → can it be sent as 608?
    static func supports(language: String) -> Bool {
        let base = language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
        return latinLanguages.contains(base)
    }

    static func parity(_ b: UInt8) -> UInt8 {
        let v = b & 0x7F
        return v.nonzeroBitCount % 2 == 0 ? v | 0x80 : v
    }

    static func pair(_ a: UInt8, _ b: UInt8) -> UInt16 { UInt16(parity(a)) << 8 | UInt16(parity(b)) }

    /// How one character is written: a basic code (one byte), or a two-byte code that follows a basic
    /// fallback (extended characters: a decoder that knows them backspaces over the fallback).
    enum Code: Equatable { case basic(UInt8), special(UInt8), extended(UInt8, UInt8, fallback: UInt8) }

    private static let basicExceptions: [Character: UInt8] = [
        "á": 0x2A, "é": 0x5C, "í": 0x5E, "ó": 0x5F, "ú": 0x60, "ç": 0x7B, "÷": 0x7C, "Ñ": 0x7D, "ñ": 0x7E, "█": 0x7F,
    ]
    /// ASCII characters whose basic code shows something else (they live in the extended sets).
    private static let asciiTaken: Set<Character> = ["*", "\\", "^", "_", "`", "{", "|", "}", "~"]
    private static let special: [Character: UInt8] = [          // 0x11 0x30…0x3F
        "®": 0x30, "°": 0x31, "½": 0x32, "¿": 0x33, "™": 0x34, "¢": 0x35, "£": 0x36, "♪": 0x37,
        "à": 0x38, "è": 0x3A, "â": 0x3B, "ê": 0x3C, "î": 0x3D, "ô": 0x3E, "û": 0x3F,
    ]
    private static let ext12: [Character: UInt8] = [            // 0x12 0x20…0x3F (Spanish, French, misc.)
        "Á": 0x20, "É": 0x21, "Ó": 0x22, "Ú": 0x23, "Ü": 0x24, "ü": 0x25, "‘": 0x26, "¡": 0x27, "*": 0x28, "’": 0x29,
        "—": 0x2A, "©": 0x2B, "℠": 0x2C, "•": 0x2D, "“": 0x2E, "”": 0x2F, "À": 0x30, "Â": 0x31, "Ç": 0x32, "È": 0x33,
        "Ê": 0x34, "Ë": 0x35, "ë": 0x36, "Î": 0x37, "Ï": 0x38, "ï": 0x39, "Ô": 0x3A, "Ù": 0x3B, "ù": 0x3C, "Û": 0x3D,
        "«": 0x3E, "»": 0x3F,
    ]
    private static let ext13: [Character: UInt8] = [            // 0x13 0x20…0x3F (Portuguese, German, Danish)
        "Ã": 0x20, "ã": 0x21, "Í": 0x22, "Ì": 0x23, "ì": 0x24, "Ò": 0x25, "ò": 0x26, "Õ": 0x27, "õ": 0x28, "{": 0x29,
        "}": 0x2A, "\\": 0x2B, "^": 0x2C, "_": 0x2D, "|": 0x2E, "~": 0x2F, "Ä": 0x30, "ä": 0x31, "Ö": 0x32, "ö": 0x33,
        "ß": 0x34, "¥": 0x35, "¤": 0x36, "¦": 0x37, "Å": 0x38, "å": 0x39, "Ø": 0x3A, "ø": 0x3B,
    ]
    /// Common typography with no 608 code: written as something close.
    private static let substitutes: [Character: String] = [
        "…": "...", "–": "-", "‐": "-", "‑": "-", "′": "'", "″": "\"", "\u{00A0}": " ", "\t": " ", "\n": " ",
        "„": "\"", "‚": "'", "Ł": "L", "ł": "l", "Đ": "D", "đ": "d", "Æ": "AE", "æ": "ae", "Œ": "OE", "œ": "oe", "ı": "i", "‹": "<", "›": ">", "·": ".", "×": "x", "€": "EUR",
    ]

    static func code(_ c: Character) -> Code? {
        if let b = basicExceptions[c] { return .basic(b) }
        if let s = special[c] { return .special(s) }
        if let e = ext12[c] { return .extended(0x12, e, fallback: fallback(c)) }
        if let e = ext13[c] { return .extended(0x13, e, fallback: fallback(c)) }
        if let a = c.asciiValue, a >= 0x20, a < 0x7F, !asciiTaken.contains(c) { return .basic(a) }
        return nil
    }

    /// The basic character a decoder without the extended sets shows (the letter without its accent).
    private static func fallback(_ c: Character) -> UInt8 {
        let plain = String(c).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        if let a = plain.first?.asciiValue, a >= 0x20, a < 0x7F, !asciiTaken.contains(Character(UnicodeScalar(a))) {
            return String(c) == String(c).uppercased() ? UInt8(Character(UnicodeScalar(a)).uppercased().first!.asciiValue!) : a
        }
        switch c {
        case "‘", "’": return 0x27          // '
        case "“", "”", "«", "»": return 0x22 // "
        case "—": return 0x2D               // -
        default: return 0x20
        }
    }

    /// Text as 608 can write it: substitutes, then accents dropped where 608 has no letter, anything else left out.
    static func clean(_ text: String) -> String {
        var out = ""
        for ch in text {
            if let s = substitutes[ch] { out += s; continue }
            if code(ch) != nil { out.append(ch); continue }
            let plain = String(ch).folding(options: .diacriticInsensitive, locale: nil)
            if plain.count == 1, let p = plain.first, code(p) != nil { out.append(p) }
            // no 608 form (emoji, Hangul, …): left out
        }
        // collapse runs of spaces
        return out.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    /// Rows of at most `columns` characters, broken between words (a word longer than a row is split).
    static func wrap(_ text: String, columns: Int = columns) -> [String] {
        var rows: [String] = [], row = ""
        for word in text.split(separator: " ") {
            var w = String(word)
            while w.count > columns {                   // hard split of a very long word
                if !row.isEmpty { rows.append(row); row = "" }
                rows.append(String(w.prefix(columns))); w = String(w.dropFirst(columns))
            }
            if row.isEmpty { row = w }
            else if row.count + 1 + w.count <= columns { row += " " + w }
            else { rows.append(row); row = w }
        }
        if !row.isEmpty { rows.append(row) }
        return rows
    }

    /// Byte pairs for one row's characters (basic characters two per pair; special/extended as their own pair, twice).
    static func rowPairs(_ row: String) -> [UInt16] {
        var out: [UInt16] = []
        var pending: UInt8? = nil
        func put(_ b: UInt8) {
            if let p = pending { out.append(pair(p, b)); pending = nil } else { pending = b }
        }
        func flush() { if let p = pending { out.append(pair(p, 0x00)); pending = nil } }
        for ch in row {
            switch code(ch) {
            case .basic(let b)?: put(b)
            case .special(let s)?:
                flush(); out.append(pair(0x11, s)); out.append(pair(0x11, s))
            case .extended(let hi, let lo, let fb)?:
                put(fb); flush(); out.append(pair(hi, lo)); out.append(pair(hi, lo))
            case nil: continue
            }
        }
        flush()
        return out
    }

    /// One finished line → pairs: (roll-up 2 on the first line) then per row CR, PAC row 15, the characters.
    /// `start`: true for the first line after a clear (sets roll-up mode).
    static func encodeLine(_ text: String, start: Bool) -> [UInt16] {
        let rows = wrap(clean(text))
        guard !rows.isEmpty else { return [] }
        var out: [UInt16] = []
        func twice(_ c: (UInt8, UInt8)) { out.append(pair(c.0, c.1)); out.append(pair(c.0, c.1)) }
        if start { twice(rollUp2) }
        for r in rows {
            twice(carriageReturn)
            twice(pacRow15)
            out += rowPairs(r)
        }
        return out
    }

    /// Clears the caption on screen (after silence).
    static func clearPairs() -> [UInt16] { [pair(eraseDisplayed.0, eraseDisplayed.1), pair(eraseDisplayed.0, eraseDisplayed.1)] }

    /// Seconds a run of pairs takes at the 608 field-1 rate (about 30 pairs a second).
    static func seconds(pairs n: Int) -> Double { Double(n) / (30000.0 / 1001.0) }
}
