import Foundation

// Stand-ins for the few app pieces the title model / renderer / report sheet touch.

enum AppLanguage { nonisolated(unsafe) static var english = false; nonisolated(unsafe) static var table: [String: String] = [:] }

func L(_ s: String) -> String { AppLanguage.english ? (AppLanguage.table[s] ?? s) : s }

/// `%@` placeholders filled in order, `%%` = percent (same rules as the app's Lf).
func Lf(_ template: String, _ args: String...) -> String {
    let t = L(template)
    var out = "", it = args.makeIterator()
    let chars = Array(t)
    var i = 0
    while i < chars.count {
        if chars[i] == "%", i + 1 < chars.count {
            if chars[i + 1] == "@" { out += it.next() ?? ""; i += 2; continue }
            if chars[i + 1] == "%" { out += "%"; i += 2; continue }
        }
        out.append(chars[i]); i += 1
    }
    return out
}

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }
}

enum TitleInput {
    static func clockString() -> String { "12:00:00" }
    static func formatCountdown(_ s: Double) -> String { String(format: "%02d:%02d", Int(s) / 60, Int(s) % 60) }
}
