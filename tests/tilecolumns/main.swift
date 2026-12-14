import AppKit
import SwiftUI
// AppKit tile grid column math (TileColumns.adaptive) against a real SwiftUI LazyVGrid laid out offscreen
// (no app launched): same column count and width for every input size, width and spacing.
var fails = 0, checks = 0
func check(_ ok: Bool, _ what: String) { checks += 1; if !ok { fails += 1; print("FAIL:", what) } }

final class Frames { static var xs: [Int: CGRect] = [:] }

@MainActor func swiftUIColumns(width: CGFloat, min: CGFloat, max: CGFloat, gap: CGFloat) -> (n: Int, w: CGFloat) {
    Frames.xs = [:]
    let grid = LazyVGrid(columns: [GridItem(.adaptive(minimum: min, maximum: max), spacing: gap, alignment: .top)],
                         alignment: .leading, spacing: gap) {
        ForEach(0..<12, id: \.self) { i in
            Color.red.frame(height: 20)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { Frames.xs[i] = $0 }
        }
    }.frame(width: width, alignment: .topLeading)
    let host = NSHostingView(rootView: grid)
    host.frame = NSRect(x: 0, y: 0, width: width, height: 2000)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    host.layoutSubtreeIfNeeded()
    let first = Frames.xs[0]?.minY ?? 0
    let n = Frames.xs.values.filter { abs($0.minY - first) < 0.5 }.count
    return (n, Frames.xs[0]?.width ?? -1)
}

MainActor.assumeIsolated {
    let sizes: [(CGFloat, CGFloat)] = [(160, 190), (214, 260), (300, 360), (180, 260)]
    for (mn, mx) in sizes {
        var w: CGFloat = 150
        while w <= 1400 {
            let a = TileColumns.adaptive(width: w, minWidth: mn, maxWidth: mx, gap: 6)
            let s = swiftUIColumns(width: w, min: mn, max: mx, gap: 6)
            if w >= mn {   // below one minimum column SwiftUI overflows; both give one column
                check(a.n == s.n, "n: width \(w) min \(mn): AppKit \(a.n) SwiftUI \(s.n)")
                check(abs(a.w - s.w) < 1.01, "w: width \(w) min \(mn): AppKit \(a.w) SwiftUI \(s.w)")
            }
            w += 7
        }
    }
    // The audit screenshot: ~656 pt of grid at the default size is 3 columns at 214, as the SwiftUI grid showed.
    check(TileColumns.adaptive(width: 654, minWidth: 214, maxWidth: 260, gap: 6).n == 3, "654 pt = 3 columns (exact fit)")
    check(TileColumns.adaptive(width: 656, minWidth: 214, maxWidth: 260, gap: 6).n == 3, "656 pt = 3 columns")
    check(TileColumns.adaptive(width: 641, minWidth: 214, maxWidth: 260, gap: 6).n == 2, "641 pt (a 15 pt legacy scroller taken) = 2")
    check(TileColumns.adaptive(width: .infinity, minWidth: 214, maxWidth: 260, gap: 6).n == 1, "infinite width doesn't trap")
}
let s656 = MainActor.assumeIsolated { swiftUIColumns(width: 656, min: 214, max: 260, gap: 6) }; print("SwiftUI @656:", s656)
print(fails == 0 ? "tilecolumns: \(checks) checks OK" : "tilecolumns: \(fails) of \(checks) FAILED")
exit(fails == 0 ? 0 : 1)
