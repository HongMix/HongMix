// 3.0.2 (#142): the start window's one-time Turn On Features note.
import Foundation
var fails = 0
func check(_ c: Bool, _ m: String) { if !c { fails += 1; print("FAIL:", m) } }
check(FeaturesHint.shouldShow(shown: false, recent: "", pinned: ""), "first launch shows")
check(!FeaturesHint.shouldShow(shown: true, recent: "", pinned: ""), "once shown, never again")
check(!FeaturesHint.shouldShow(shown: false, recent: "/a.bmix", pinned: ""), "has a recent project: no note")
check(!FeaturesHint.shouldShow(shown: false, recent: "", pinned: "/p.bmix"), "has a pinned project: no note")
check(FeaturesHint.shouldShow(shown: false, recent: "\n \n", pinned: ""), "blank lines count as empty")
check(FeaturesHint.key == "featuresHintShown", "key name (saved settings)")
print(fails == 0 ? "featureshint: OK" : "featureshint: \(fails) failed")
exit(fails == 0 ? 0 : 1)
