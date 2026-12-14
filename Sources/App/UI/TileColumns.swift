import CoreGraphics

/// 2.9.6: `GridItem(.adaptive(minimum:maximum:))` column math for the AppKit tile grid, the same columns the SwiftUI
/// LazyVGrid lays out: as many as fit at `minWidth` with `gap` between them, each as wide as the width allows up to
/// `maxWidth`. A pure function of the width, so one width always gives the same columns (tests/tilecolumns).
enum TileColumns {
    static func adaptive(width avail: CGFloat, minWidth: CGFloat, maxWidth: CGFloat, gap: CGFloat) -> (n: Int, w: CGFloat) {
        // an unspecified/infinite width must not reach Int(): it traps
        let width = avail.isFinite && avail > 0 ? avail : minWidth
        let n = max(1, Int((width + gap + 0.001) / (minWidth + gap)))   // 0.001: an exact fit isn't lost to rounding
        let w = min(maxWidth, max(minWidth, (width - gap * CGFloat(n - 1)) / CGFloat(n)))
        return (n, w)
    }
}
