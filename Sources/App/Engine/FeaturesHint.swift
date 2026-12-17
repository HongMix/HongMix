import Foundation

/// 3.0.2 (#142, otiumvisuals): the start window's one-time "start here" note on [Turn On Features…].
/// Pure logic (no UI imports): `tests/featureshint/run.sh` compiles it alone.
enum FeaturesHint {
    static let key = "featuresHintShown"
    /// First launch = no recent and no pinned projects (an update never shows it to someone who already works
    /// with HongMix). `recent` / `pinned`: the stored lists, one path per line.
    static func firstLaunch(recent: String, pinned: String) -> Bool {
        lines(recent).isEmpty && lines(pinned).isEmpty
    }
    /// Show the note now? Never again once shown (`shown` is set the moment it appears, shown or not).
    static func shouldShow(shown: Bool, recent: String, pinned: String) -> Bool {
        !shown && firstLaunch(recent: recent, pinned: pinned)
    }
    private static func lines(_ s: String) -> [Substring] { s.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
}
