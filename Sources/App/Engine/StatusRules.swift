import Foundation

/// 3.0.7: which of several findings the status light shows (tests/statuslight).
enum StatusRules {
    enum Level: Int, Comparable {
        case ok, watch, act             // fine · HongMix is on it or a look is needed soon · the operator must act now
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }
    struct Row: Identifiable, Equatable {
        let id: String, name: String
        var level = Level.ok
        var text: String                // in the list: what it is now
        var title = "", todo = ""       // on the light while this row is the worst one
    }

    /// The worst first; what is equally bad keeps its place.
    static func sorted(_ r: [Row]) -> [Row] {
        r.enumerated().sorted { ($1.element.level.rawValue, $0.offset) < ($0.element.level.rawValue, $1.offset) }.map(\.element)
    }
    /// The row on the light and how many more are not fine. nil = everything is fine.
    static func worst(_ r: [Row]) -> (row: Row, more: Int)? {
        let bad = sorted(r).filter { $0.level != .ok }
        return bad.first.map { ($0, bad.count - 1) }
    }
}
