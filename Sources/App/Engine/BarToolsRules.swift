import Foundation

/// Which tool windows have a button on the bottom bar. Two lists of window ids (comma-separated):
/// `pins` = picked with the pin in Turn On Features, always shown; `used` = tools opened from ⋯ Tools while
/// "Show used tools on the bottom bar" is on (3.0.2, #147, otiumvisuals): these seven, in this order, only while it is on.
enum BarToolsRules {
    enum Place: Equatable { case none, used, pinned, fixed }

    /// Always on the bar: no pin, never added.
    static let fixed: [String] = ["replay", "scopes", "multiview", "statistics"]
    static let usedOrder: [String] = ["ptz", "ccu", "talentcue", "videocue", "titledesk", "multilayouts", "videocall"]

    static func ids(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func adding(_ id: String, to raw: String) -> String {
        let l = ids(raw)
        return fixed.contains(id) || l.contains(id) ? raw : (l + [id]).joined(separator: ",")
    }

    static func removing(_ id: String, from raw: String) -> String {
        ids(raw).filter { $0 != id }.joined(separator: ",")
    }

    /// Bar order: the pins as they were pinned, then the used tools in their own fixed order.
    static func shown(pins: String, used: String, usedOn: Bool) -> [String] {
        let p = ids(pins).filter { !fixed.contains($0) }
        let u = ids(used)
        return p + (usedOn ? usedOrder.filter { u.contains($0) && !p.contains($0) } : [])
    }

    static func place(_ id: String, pins: String, used: String, usedOn: Bool) -> Place {
        if fixed.contains(id) { return .fixed }
        if ids(pins).contains(id) { return .pinned }
        return usedOn && usedOrder.contains(id) && ids(used).contains(id) ? .used : .none
    }
}
