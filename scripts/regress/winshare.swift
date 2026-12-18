// Share (%) of a process's largest normal window that nothing covers. Window positions only (CGWindowList info):
// no window or screen capture. Usage: winshare <pid>
import CoreGraphics
import Foundation
let pid = Int(CommandLine.arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []  // front to back
func rect(_ w: [String: Any]) -> CGRect { CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary) ?? .zero }
func mine(_ w: [String: Any]) -> Bool { (w[kCGWindowOwnerPID as String] as? Int) == pid && (w[kCGWindowLayer as String] as? Int) == 0 }
guard let i = list.indices.filter({ mine(list[$0]) }).max(by: { rect(list[$0]).width * rect(list[$0]).height < rect(list[$1]).width * rect(list[$1]).height })
else { print("-1"); exit(0) }
let r = rect(list[i])
let above = list[..<i].filter { ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0.5 && ($0[kCGWindowLayer as String] as? Int ?? 0) < 20 }.map(rect)
var n: UInt32 = 0; CGGetActiveDisplayList(0, nil, &n)
var ids = [CGDirectDisplayID](repeating: 0, count: Int(n)); CGGetActiveDisplayList(n, &ids, &n)
let screens = ids.map(CGDisplayBounds)
var free = 0
for a in 0..<50 { for b in 0..<50 {
    let p = CGPoint(x: r.minX + (CGFloat(a) + 0.5) * r.width / 50, y: r.minY + (CGFloat(b) + 0.5) * r.height / 50)
    if screens.contains(where: { $0.contains(p) }) && !above.contains(where: { $0.contains(p) }) { free += 1 }
} }
print(free * 100 / 2500)
