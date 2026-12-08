import Foundation

/// Scripts in the vMix "Web Scripting" format: one API query per line (Function=…&Input=…),
/// `Sleep <ms>` to wait. Pure: parsing only (tests/scripts); Scripts.swift runs them.
enum ScriptStep: Equatable {
    case call(String, line: Int)      // the query, e.g. "Function=Cut&Input=1"
    case sleep(Int, line: Int)        // milliseconds
}

struct ScriptLine: Equatable { var line: Int; var message: String }

enum ScriptLogic {
    static let maxSleepMs = 3_600_000   // one hour

    static func parse(_ text: String) -> (steps: [ScriptStep], errors: [ScriptLine]) {
        var steps: [ScriptStep] = [], errors: [ScriptLine] = []
        for (i, raw) in text.components(separatedBy: .newlines).enumerated() {
            let n = i + 1
            var s = raw.trimmingCharacters(in: .whitespaces)
            if s.isEmpty || s.hasPrefix("'") || s.hasPrefix("//") || s.hasPrefix("#") { continue }
            let words = s.split(separator: " ", omittingEmptySubsequences: true)
            if words.first?.lowercased() == "sleep" {
                guard words.count == 2, let ms = Int(words[1]), ms >= 0 else {
                    errors.append(ScriptLine(line: n, message: "Sleep <milliseconds>")); continue
                }
                steps.append(.sleep(min(ms, maxSleepMs), line: n)); continue
            }
            if let q = s.firstIndex(of: "?") { s = String(s[s.index(after: q)...]) }   // a pasted URL or "?Function=…"
            guard let f = function(of: s), !f.isEmpty else {
                errors.append(ScriptLine(line: n, message: "Function=… missing")); continue
            }
            steps.append(.call(s, line: n))
        }
        return (steps, errors)
    }

    /// The Function= value of a query (any case), nil when there is none.
    static func function(of query: String) -> String? {
        for pair in query.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if kv.first?.lowercased() == "function" { return kv.count > 1 ? String(kv[1]).removingPercentEncoding ?? String(kv[1]) : "" }
        }
        return nil
    }
}
