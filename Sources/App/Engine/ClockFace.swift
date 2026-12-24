import Foundation

/// Clock input (ClockInput.swift): its settings and what it shows at a moment. No AppKit here, so tests/clock can
/// run it standalone.
struct ClockSettings: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable { case clock, countdown, countup, stopwatch }
    enum Style: String, Codable, CaseIterable { case digital, studio }

    var mode = Mode.clock
    /// digital = the time large; studio = a ring of 60 second dots with the time in the middle.
    var style = Style.digital
    var hour24 = ClockSettings.systemUses24h
    var showSeconds = true
    /// Tenths of a second (countdown / count up / stopwatch).
    var showTenths = false
    var color = "#FF2A1F"
    /// Studio clock: the dots at 0, 5, 10 … seconds (inside the ring).
    var markColor = "#5BD12E"
    /// Font name ("" = the system's monospaced digits).
    var font = ""
    /// Width of the clock as a part of the picture (0.2…1).
    var size = 0.75
    /// "#RRGGBB" or "transparent".
    var background = "#000000"
    var showDate = false
    /// Date notation (DateFormatter pattern), in the Mac's language.
    var dateFormat = "EEEE d MMMM yyyy"
    /// Countdown: from this many seconds …
    var countdownSeconds = 300.0
    /// … or to this time of day ("HH:mm" or "HH:mm:ss"; "" = use the duration).
    var countdownTo = ""

    init() {}

    /// The Mac shows 24-hour time (no am/pm in its short time format).
    static var systemUses24h: Bool {
        guard let f = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) else { return true }
        return !f.contains("a")
    }

    /// `font` value for LED digits (7 segments, drawn by ClockPainter).
    static let ledFont = "LED"

    static let dateFormats = ["EEEE d MMMM yyyy", "d MMMM yyyy", "dd-MM-yyyy", "yyyy-MM-dd", "MM/dd/yyyy", "EEE d MMM"]

    private enum K: String, CodingKey {
        case mode, style, hour24, showSeconds, showTenths, color, markColor, font, size, background, showDate, dateFormat,
             countdownSeconds, countdownTo
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let d = ClockSettings()
        mode = (try? c.decode(Mode.self, forKey: .mode)) ?? d.mode
        style = (try? c.decode(Style.self, forKey: .style)) ?? d.style
        hour24 = (try? c.decode(Bool.self, forKey: .hour24)) ?? d.hour24
        showSeconds = (try? c.decode(Bool.self, forKey: .showSeconds)) ?? d.showSeconds
        showTenths = (try? c.decode(Bool.self, forKey: .showTenths)) ?? d.showTenths
        color = (try? c.decode(String.self, forKey: .color)) ?? d.color
        markColor = (try? c.decode(String.self, forKey: .markColor)) ?? d.markColor
        font = (try? c.decode(String.self, forKey: .font)) ?? d.font
        size = (try? c.decode(Double.self, forKey: .size)) ?? d.size
        background = (try? c.decode(String.self, forKey: .background)) ?? d.background
        showDate = (try? c.decode(Bool.self, forKey: .showDate)) ?? d.showDate
        dateFormat = (try? c.decode(String.self, forKey: .dateFormat)) ?? d.dateFormat
        countdownSeconds = min(max((try? c.decode(Double.self, forKey: .countdownSeconds)) ?? d.countdownSeconds, 0), 360_000)
        countdownTo = (try? c.decode(String.self, forKey: .countdownTo)) ?? d.countdownTo
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(mode, forKey: .mode); try c.encode(style, forKey: .style); try c.encode(hour24, forKey: .hour24)
        try c.encode(showSeconds, forKey: .showSeconds); try c.encode(showTenths, forKey: .showTenths)
        try c.encode(color, forKey: .color); try c.encode(markColor, forKey: .markColor); try c.encode(font, forKey: .font); try c.encode(size, forKey: .size)
        try c.encode(background, forKey: .background); try c.encode(showDate, forKey: .showDate)
        try c.encode(dateFormat, forKey: .dateFormat); try c.encode(countdownSeconds, forKey: .countdownSeconds)
        try c.encode(countdownTo, forKey: .countdownTo)
    }
}

/// The running part of a timer (countdown / count up / stopwatch): started, stopped, reset. Not saved.
struct ClockTimer: Equatable {
    private(set) var running = false
    private var startedAt: Double = 0       // seconds on a monotonic clock
    private var banked: Double = 0          // seconds from earlier runs

    func elapsed(at now: Double) -> Double { banked + (running ? now - startedAt : 0) }
    mutating func start(at now: Double) { guard !running else { return }; running = true; startedAt = now }
    mutating func stop(at now: Double) { guard running else { return }; banked += now - startedAt; running = false }
    mutating func reset(at now: Double) { banked = 0; startedAt = now }
}

/// What the clock shows.
struct ClockReading: Equatable {
    var main: String
    /// "Overtime" of a countdown (shown with a +).
    var over = false
    var date: String?
    /// Seconds within the minute (0…59) for the studio ring, nil = no ring position (timers below a minute use the count).
    var ringSecond: Int
}

enum ClockFace {
    /// `now` is the wall clock (time of day, date); `elapsed` the timer's running time in seconds.
    static func reading(_ s: ClockSettings, now: Date, elapsed: Double, timeZone: TimeZone = .current,
                        locale: Locale = .current) -> ClockReading {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
        let date: String? = s.showDate ? {
            let f = DateFormatter(); f.locale = locale; f.timeZone = timeZone; f.dateFormat = s.dateFormat
            return f.string(from: now)
        }() : nil
        switch s.mode {
        case .clock:
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone
            f.dateFormat = s.hour24 ? (s.showSeconds ? "HH:mm:ss" : "HH:mm") : (s.showSeconds ? "h:mm:ss a" : "h:mm a")
            return ClockReading(main: f.string(from: now), date: date, ringSecond: cal.component(.second, from: now))
        case .countdown:
            let remaining: Double
            if let target = timeOfDay(s.countdownTo, after: now, calendar: cal) {
                remaining = target.timeIntervalSince(now)
            } else {
                remaining = s.countdownSeconds - elapsed
            }
            let over = remaining < 0
            // counting down shows the second that is still running (4.2 s → 0:05); overtime the full seconds passed
            let shown = over ? -remaining : remaining
            let text = duration(shown, tenths: s.showTenths, roundUp: !over)
            let sec = shown.isFinite && shown < 1e9 ? Int((over ? shown : shown.rounded(.up))) % 60 : 0
            return ClockReading(main: (over ? "+" : "") + text, over: over, date: date, ringSecond: sec)
        case .countup, .stopwatch:
            return ClockReading(main: duration(elapsed, tenths: s.showTenths, roundUp: false), date: date,
                                ringSecond: elapsed.isFinite && elapsed < 1e9 ? Int(elapsed) % 60 : 0)
        }
    }

    /// 75 → "1:15", 3725 → "1:02:05", tenths: "1:15.3". Counting down rounds up to whole seconds.
    static func duration(_ seconds: Double, tenths: Bool, roundUp: Bool) -> String {
        let t = seconds.isFinite ? min(max(0, seconds), 359_999) : 0   // a bad saved value never traps
        let whole = tenths ? Int(t) : Int(roundUp ? t.rounded(.up) : t)
        let h = whole / 3600, m = (whole % 3600) / 60, sec = whole % 60
        var out = h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
        if tenths { out += String(format: ".%d", Int((t * 10).truncatingRemainder(dividingBy: 10))) }
        return out
    }

    /// The next moment (today, else tomorrow) of "HH:mm[:ss]"; nil when empty or not a time.
    static func timeOfDay(_ s: String, after now: Date, calendar: Calendar) -> Date? {
        let p = s.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard (2...3).contains(p.count), let h = p[0], let m = p[1], (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        let sec = p.count == 3 ? (p[2] ?? 0) : 0
        guard let today = calendar.date(bySettingHour: h, minute: m, second: sec, of: now) else { return nil }
        // just passed (within a minute): stay on today so overtime shows; longer ago: tomorrow
        if today < now.addingTimeInterval(-60) { return calendar.date(byAdding: .day, value: 1, to: today) }
        return today
    }
}
