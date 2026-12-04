// Standalone check of the Clock input logic (bash tests/clock/run.sh).
import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }

let ams = TimeZone(identifier: "Europe/Amsterdam")!
let nl = Locale(identifier: "nl_NL")
var cal = Calendar(identifier: .gregorian); cal.timeZone = ams
let t = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 14, minute: 5, second: 9))!

// Clock: 24 h / am-pm, seconds or not
var s = ClockSettings(); s.hour24 = true
check(ClockFace.reading(s, now: t, elapsed: 0, timeZone: ams, locale: nl).main == "14:05:09", "24 h with seconds")
s.showSeconds = false
check(ClockFace.reading(s, now: t, elapsed: 0, timeZone: ams, locale: nl).main == "14:05", "24 h without seconds")
s.hour24 = false; s.showSeconds = true
check(ClockFace.reading(s, now: t, elapsed: 0, timeZone: ams, locale: nl).main == "2:05:09 PM", "12 h with am/pm")
check(ClockFace.reading(s, now: t, elapsed: 0, timeZone: ams, locale: nl).ringSecond == 9, "studio ring: second 9")

// Date in the Mac's language and the chosen notation
s.showDate = true; s.dateFormat = "EEEE d MMMM yyyy"
check(ClockFace.reading(s, now: t, elapsed: 0, timeZone: ams, locale: nl).date == "maandag 30 november 2026", "date in Dutch")
s.dateFormat = "dd-MM-yyyy"
check(ClockFace.reading(s, now: t, elapsed: 0, timeZone: ams, locale: nl).date == "30-11-2026", "date dd-MM-yyyy")
s.showDate = false
check(ClockFace.reading(s, now: t, elapsed: 0, timeZone: ams, locale: nl).date == nil, "no date")

// Countdown from a duration: the running second is shown, then overtime with a +
var cd = ClockSettings(); cd.mode = .countdown; cd.countdownSeconds = 300
check(ClockFace.reading(cd, now: t, elapsed: 0).main == "05:00", "countdown starts at 05:00")
check(ClockFace.reading(cd, now: t, elapsed: 0.4).main == "05:00", "after 0.4 s still 05:00 (the running second)")
check(ClockFace.reading(cd, now: t, elapsed: 295.8).main == "00:05", "4.2 s left shows 00:05")
check(ClockFace.reading(cd, now: t, elapsed: 300).main == "00:00" && !ClockFace.reading(cd, now: t, elapsed: 300).over, "at zero: 00:00")
let ov = ClockFace.reading(cd, now: t, elapsed: 312.5)
check(ov.main == "+00:12" && ov.over, "overtime: +00:12 (\(ov.main))")
cd.countdownSeconds = 3725
check(ClockFace.reading(cd, now: t, elapsed: 0).main == "1:02:05", "over an hour: H:MM:SS")
cd.countdownSeconds = 10; cd.showTenths = true
check(ClockFace.reading(cd, now: t, elapsed: 2.55).main == "00:07.4", "tenths (\(ClockFace.reading(cd, now: t, elapsed: 2.55).main))")

// Countdown to a time of day (ignores the timer)
var to = ClockSettings(); to.mode = .countdown; to.countdownTo = "14:30"
check(ClockFace.reading(to, now: t, elapsed: 99, timeZone: ams).main == "24:51", "to 14:30 at 14:05:09: 24:51 (\(ClockFace.reading(to, now: t, elapsed: 0, timeZone: ams).main))")
to.countdownTo = "14:05"
check(ClockFace.reading(to, now: t, elapsed: 0, timeZone: ams).main == "+00:09", "just passed 14:05: overtime +00:09")
to.countdownTo = "09:00"
check(ClockFace.reading(to, now: t, elapsed: 0, timeZone: ams).main == "18:54:51", "09:00 passed long ago: tomorrow 09:00")
to.countdownTo = "nonsense"; to.countdownSeconds = 60
check(ClockFace.reading(to, now: t, elapsed: 0, timeZone: ams).main == "01:00", "not a time: the duration counts")

// Count up / stopwatch
var up = ClockSettings(); up.mode = .stopwatch
check(ClockFace.reading(up, now: t, elapsed: 75.9).main == "01:15", "stopwatch 75.9 s = 01:15")

// Timer: start, stop, go on, reset
var tm = ClockTimer()
tm.start(at: 10); check(tm.elapsed(at: 15) == 5, "running 5 s")
tm.stop(at: 15); check(tm.elapsed(at: 100) == 5 && !tm.running, "stopped keeps 5 s")
tm.start(at: 200); check(tm.elapsed(at: 203) == 8, "goes on: 8 s")
tm.reset(at: 203); check(tm.elapsed(at: 204) == 1 && tm.running, "reset while running: from 0")
tm.stop(at: 204); tm.reset(at: 300); check(tm.elapsed(at: 400) == 0, "reset while stopped: 0")

// Saved settings: an older / partial project gets defaults
let partial = try! JSONDecoder().decode(ClockSettings.self, from: ##"{"mode":"countdown","color":"#00FF00"}"##.data(using: .utf8)!)
check(partial.mode == .countdown && partial.color == "#00FF00" && partial.size == 0.75 && partial.style == .digital, "partial settings: defaults for the rest")
var full = ClockSettings(); full.style = .studio; full.showDate = true; full.countdownTo = "20:00"
check((try! JSONDecoder().decode(ClockSettings.self, from: JSONEncoder().encode(full))) == full, "settings round trip")
let def = ClockSettings()
check(def.color == "#FF2A1F" && def.size == 0.75 && def.mode == .clock, "default: red clock at 75%")

// 2.6.4: a bad value (inf / nan / huge, e.g. from an old file) never traps
for bad in [Double.infinity, -Double.infinity, Double.nan, 1e20] {
    var b = ClockSettings(); b.mode = .countdown; b.countdownSeconds = bad
    _ = ClockFace.reading(b, now: t, elapsed: 0)
    var u = ClockSettings(); u.mode = .countup
    _ = ClockFace.reading(u, now: t, elapsed: bad)
}
check(ClockFace.duration(.nan, tenths: false, roundUp: true) == "00:00", "nan reads 00:00")
if failures > 0 { print("clock: \(failures) failed"); exit(1) }
print("clock: all checks passed")
