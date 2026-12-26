import Foundation
import CoreText

/// Where the texts of a title's tickers stand (render queue of the title). On air a new text (RSS, a sheet, the API) joins behind
/// the running one; it used to replace it at once, and since the way of a ticker depends on its length, the line jumped.
/// A ticker whose text never changes on air stands exactly where it always did.
final class TitleTickers {
    /// On air; off air a new text is there at once, and an In starts with the new text alone.
    private(set) var live = false
    private var takes = 0
    func onAir(_ v: Bool, takes n: Int) {
        if v != live || n != takes { runs = [:]; lines = [] }
        live = v; takes = n
    }
    /// "Change the text at once" (the way up to 3.0.4).
    var atOnce = false

    /// What a laid-out line depends on.
    struct Style: Equatable { var font: CTFont; var color: String; var stroke: String?; var strokeWidth: Double }
    private var lines: [(text: String, style: Style, line: CTLine, width: CGFloat)] = []
    /// Laid out once, not for every picture: 5,000 Korean letters take 12 ms, and two such texts more than a frame lasts.
    func line(_ text: String, _ style: Style, make: () -> CTLine) -> (line: CTLine, width: CGFloat) {
        if let l = lines.first(where: { $0.style == style && $0.text == text }) { return (l.line, l.width) }
        let l = make(), w = CTLineGetBoundsWithOptions(l, .useOpticalBounds).width
        if lines.count >= 48 { lines.removeFirst(16) }     // six outlined tickers in one title still fit
        lines.append((text, style, l, w))
        return (l, w)
    }

    private struct Piece { var text: String; var start: CGFloat? }      // travelled pixels when it came in; nil = by the clock
    private struct Run { var pieces: [Piece]; var time: Double; var pace: Double; var width: CGFloat; var shift: CGFloat = 0 }
    private var runs: [String: Run] = [:]

    /// The texts to draw, each with how far its left edge has moved from the right edge of a field `width` wide.
    func pieces(_ id: String, _ text: String, time: Double, speed: Double, width: CGFloat, gap: CGFloat,
                measure: (String) -> CGFloat) -> [(text: String, moved: CGFloat)] {
        func way(_ s: String) -> CGFloat { max(1, width + measure(s)) }
        let clock = CGFloat(time * speed) * width
        guard live, !atOnce, speed > 0, let old = runs[id], time >= old.time, time - old.time < 1 else {
            runs[id] = Run(pieces: text.isEmpty ? [] : [Piece(text: text)], time: time, pace: speed, width: width)
            return text.isEmpty ? [] : [(text, clock.truncatingRemainder(dividingBy: way(text)))]
        }
        var r = old
        if speed != r.pace || width != r.width {        // goes on from where it is
            r.shift += CGFloat(time * r.pace) * r.width - clock
            r.pace = speed; r.width = width
        }
        r.time = time
        let at = clock + r.shift
        func begin(_ p: Piece) -> CGFloat { p.start ?? at - at.truncatingRemainder(dividingBy: way(p.text)) }
        if text.isEmpty {                               // cleared: gone at once
            r.pieces = []
        } else if r.pieces.last?.text != text {
            while r.pieces.count > 1, let s = r.pieces.last?.start, s > at { r.pieces.removeLast() }     // not seen yet
            if let last = r.pieces.last {
                if last.text != text {
                    let s = begin(last)
                    // it may be in a later round already
                    let round = last.start == nil ? s : s + max(0, ((at - s) / way(last.text)).rounded(.down)) * way(last.text)
                    r.pieces[r.pieces.count - 1].start = round
                    r.pieces.append(Piece(text: text, start: max(at, round + measure(last.text) + gap)))
                }
            } else {
                r.pieces = [Piece(text: text, start: at)]
            }
        }
        while r.pieces.count > 1, at - begin(r.pieces[0]) > way(r.pieces[0].text) { r.pieces.removeFirst() }
        runs[id] = r
        return r.pieces.enumerated().compactMap { i, p in
            guard let s = p.start else { return (p.text, at.truncatingRemainder(dividingBy: way(p.text))) }
            if at < s { return nil }
            return (p.text, i == r.pieces.count - 1 ? (at - s).truncatingRemainder(dividingBy: way(p.text)) : at - s)
        }
    }
}
