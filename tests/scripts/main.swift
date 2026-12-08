// Standalone check of the Scripts parser (bash tests/scripts/run.sh).
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }

// A vMix Web Script: one API query per line, Sleep <ms> in between
let vmix = """
Function=OverlayInput1In&Input=NewsHD.xaml
Sleep 2000
Function=OverlayInput1Out
"""
let p = ScriptLogic.parse(vmix)
check(p.errors.isEmpty, "vMix example parses (\(p.errors))")
check(p.steps == [.call("Function=OverlayInput1In&Input=NewsHD.xaml", line: 1), .sleep(2000, line: 2), .call("Function=OverlayInput1Out", line: 3)],
      "vMix example steps (\(p.steps))")

// Pasted from a browser or Companion: the URL part and a leading ? are dropped
let urls = ScriptLogic.parse("http://127.0.0.1:8088/api/?Function=Cut\n?Function=Fade&Duration=500")
check(urls.steps == [.call("Function=Cut", line: 1), .call("Function=Fade&Duration=500", line: 2)], "URLs are reduced to the query (\(urls.steps))")

// Blank lines and comments (' // #) are skipped; sleep in any case, line numbers stay those of the text
let mixed = ScriptLogic.parse("' intro\n\n  // wait\n# note\nSLEEP 500\n  function=Cut  ")
check(mixed.errors.isEmpty && mixed.steps == [.sleep(500, line: 5), .call("function=Cut", line: 6)], "comments, blanks, case, spaces (\(mixed.steps))")

// Mistakes are reported with their line and never run
let bad = ScriptLogic.parse("Input=1\nSleep\nSleep -5\nSleep 2 s\nFunction=\nFunction=Cut")
check(bad.steps == [.call("Function=Cut", line: 6)], "only the good line runs (\(bad.steps))")
check(bad.errors.map(\.line) == [1, 2, 3, 4, 5], "every bad line reported (\(bad.errors))")

// A sleep is capped (a typo must not hang a show for days)
check(ScriptLogic.parse("Sleep 99999999").steps == [.sleep(ScriptLogic.maxSleepMs, line: 1)], "sleep capped")

// The function of a step (for messages and for refusing a script that starts itself)
check(ScriptLogic.function(of: "input=1&FUNCTION=ScriptStart&Value=Intro") == "ScriptStart", "function name read")

print(failures == 0 ? "scripts: all checks passed" : "scripts: \(failures) failure(s)")
exit(failures == 0 ? 0 : 1)
