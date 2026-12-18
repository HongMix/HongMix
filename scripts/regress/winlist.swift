import CoreGraphics
import Foundation
let pidFilter = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1]) : nil
let all = CommandLine.arguments.count > 2 && CommandLine.arguments[2] == "all"     // also below the desktop
let list = CGWindowListCopyWindowInfo(all ? [.optionAll] : [.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
var out: [[String: Any]] = []
for w in list {
    let pid = w[kCGWindowOwnerPID as String] as? Int ?? 0
    if let p = pidFilter, p != pid { continue }
    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    out.append(["id": w[kCGWindowNumber as String] as? Int ?? 0, "name": w[kCGWindowName as String] as? String ?? "",
                "layer": w[kCGWindowLayer as String] as? Int ?? 0, "onscreen": w[kCGWindowIsOnscreen as String] as? Bool ?? false,
                "x": b["X"] ?? 0, "y": b["Y"] ?? 0, "w": b["Width"] ?? 0, "h": b["Height"] ?? 0, "owner": w[kCGWindowOwnerName as String] as? String ?? "",
                "alpha": w[kCGWindowAlpha as String] as? Double ?? 1, "sharing": w[kCGWindowSharingState as String] as? Int ?? 1])
}
let d = try! JSONSerialization.data(withJSONObject: out, options: [])
print(String(data: d, encoding: .utf8)!)
