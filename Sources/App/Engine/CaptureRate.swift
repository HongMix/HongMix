import Foundation

/// Which of a camera's or capture card's modes "Automatic" takes (CameraInput.lockFrameRate). No app types here: tests/capturerate.
enum CaptureRate {
    struct Mode: Equatable { var width: Int, height: Int, min: Double, max: Double }

    /// The same rate: 60.00 for 59.94, 30.00 for 29.97.
    static func near(_ m: Mode, _ want: Double) -> Bool { m.max * 1.002 >= want && m.min * 0.998 <= want }

    /// Landscape modes up to 1080p, the largest picture first. Many HDMI capture cards offer 60.00 or 30.00 only, never 59.94:
    /// the same rate within 0.2 % counts as the program rate. Without it: twice the rate (25p from a card at 50 takes every other
    /// picture, evenly) or half of it (30 for 59.94), the larger picture of the two. Nothing near at all (24p on such a card):
    /// the slowest rate above the program's, so no picture is lost, else the fastest.
    static func pick(_ modes: [Mode], program: Double) -> (index: Int, rate: Double)? {
        let fit = modes.indices.filter { modes[$0].width <= 1920 && modes[$0].height <= 1080 && modes[$0].width > modes[$0].height }
        let rates = fit.map { modes[$0].max }
        let last = rates.filter { $0 >= program }.min() ?? rates.max()
        let steps: [[Double]] = [[program], program >= 50 ? [program * 2, program / 2] : [program * 2], last.map { [$0] } ?? []]
        for step in steps {
            var best: (index: Int, rate: Double)?
            for want in step {
                func off(_ m: Mode) -> Double { max(0, want - m.max, m.min - want) }
                for i in fit where near(modes[i], want) {
                    let area = modes[i].width * modes[i].height
                    guard let b = best else { best = (i, want); continue }
                    let had = modes[b.index].width * modes[b.index].height
                    if area > had || (area == had && b.rate == want && off(modes[i]) < off(modes[b.index])) { best = (i, want) }
                }
            }
            if let best { return best }
        }
        return nil
    }
}
