import Foundation

/// Settings of a "Test Signal" input (2.8.8). Saved in `InputConfig.testSignal`; the input itself is stored as a
/// colour input showing bars, so a version without test signals opens the project with SMPTE bars in its place.
struct TestSignalSettings: Codable, Equatable {
    enum Pattern: String, Codable, CaseIterable { case bars75, bars100, grayscale, black }
    enum EndAction: String, Codable, CaseIterable { case loop, hold, black, cut }
    /// beep = beeps on the sync events; tone = continuous; off = silent
    enum Audio: String, Codable, CaseIterable { case beep, tone, off }
    /// sweepFlash = a bar runs left ↔ right, beep + flash when it touches an end (L at the left, R at the right);
    /// sweep = the same without the flash; flash = a white frame and a beep every second; none = no sync events
    enum Sync: String, Codable, CaseIterable { case sweepFlash, sweep, flash, none }
    /// which side beeps in "flash" mode
    enum FlashSides: String, Codable, CaseIterable { case alternate, both, left, right }
    enum TCFormat: String, Codable, CaseIterable { case timecode, clock, elapsed }
    enum Place: String, Codable, CaseIterable { case top, center, bottomLeft, bottomRight }

    var pattern = Pattern.bars75
    var sync = Sync.sweepFlash
    /// one round trip of the sweep bar, seconds (1, 2 or 4)
    var sweepSeconds: Double = 2
    var flashSides = FlashSides.alternate
    /// count down `seconds`, then `end`
    var countdown = false
    var seconds: Double = 10
    var end = EndAction.loop
    /// input (UUID string) cut to when the countdown ends (only while this input is on Program)
    var cutTo = ""
    var audio = Audio.beep
    var leftOn = true
    var rightOn = true
    var leftHz: Double = 1000
    var rightHz: Double = 1000
    var leftDB: Double = -20
    var rightDB: Double = -20
    // stamps on the picture
    var showTC = true
    var tcFormat = TCFormat.timecode
    var tcPlace = Place.bottomRight
    var showFrame = true
    var framePlace = Place.center
    var showLabel = true
    var labelPlace = Place.bottomLeft
    var text = ""
    var textPlace = Place.top

    init() {}

    private enum K: String, CodingKey {
        case pattern, sync, sweepSeconds, flashSides, countdown, seconds, end, cutTo, audio, leftOn, rightOn, leftHz,
             rightHz, leftDB, rightDB, showTC, tcFormat, tcPlace, showFrame, framePlace, showLabel, labelPlace, text,
             textPlace
    }
    /// Field by field: a value this version does not know keeps its default instead of losing the input.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let d = TestSignalSettings()
        func v<T: Decodable>(_ k: K, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)).flatMap { $0 } ?? def }
        pattern = v(.pattern, d.pattern); sync = v(.sync, d.sync); sweepSeconds = v(.sweepSeconds, d.sweepSeconds)
        flashSides = v(.flashSides, d.flashSides)
        countdown = v(.countdown, d.countdown); seconds = v(.seconds, d.seconds); end = v(.end, d.end)
        cutTo = v(.cutTo, d.cutTo); audio = v(.audio, d.audio)
        leftOn = v(.leftOn, d.leftOn); rightOn = v(.rightOn, d.rightOn)
        leftHz = v(.leftHz, d.leftHz); rightHz = v(.rightHz, d.rightHz)
        leftDB = v(.leftDB, d.leftDB); rightDB = v(.rightDB, d.rightDB)
        showTC = v(.showTC, d.showTC); tcFormat = v(.tcFormat, d.tcFormat); tcPlace = v(.tcPlace, d.tcPlace)
        showFrame = v(.showFrame, d.showFrame); framePlace = v(.framePlace, d.framePlace)
        showLabel = v(.showLabel, d.showLabel); labelPlace = v(.labelPlace, d.labelPlace)
        text = v(.text, d.text); textPlace = v(.textPlace, d.textPlace)
        // numbers from a project file or the API: far outside the form's ranges they would stop the drawing code
        sweepSeconds = min(max(sweepSeconds, 0.1), 3600); seconds = min(max(seconds, 0), 360_000)
        leftHz = min(max(leftHz, 0), 24_000); rightHz = min(max(rightHz, 0), 24_000)
        leftDB = min(max(leftDB, -200), 0); rightDB = min(max(rightDB, -200), 0)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(pattern, forKey: .pattern); try c.encode(sync, forKey: .sync)
        try c.encode(sweepSeconds, forKey: .sweepSeconds); try c.encode(flashSides, forKey: .flashSides)
        try c.encode(countdown, forKey: .countdown); try c.encode(seconds, forKey: .seconds); try c.encode(end, forKey: .end)
        try c.encode(cutTo, forKey: .cutTo); try c.encode(audio, forKey: .audio)
        try c.encode(leftOn, forKey: .leftOn); try c.encode(rightOn, forKey: .rightOn)
        try c.encode(leftHz, forKey: .leftHz); try c.encode(rightHz, forKey: .rightHz)
        try c.encode(leftDB, forKey: .leftDB); try c.encode(rightDB, forKey: .rightDB)
        try c.encode(showTC, forKey: .showTC); try c.encode(tcFormat, forKey: .tcFormat); try c.encode(tcPlace, forKey: .tcPlace)
        try c.encode(showFrame, forKey: .showFrame); try c.encode(framePlace, forKey: .framePlace)
        try c.encode(showLabel, forKey: .showLabel); try c.encode(labelPlace, forKey: .labelPlace)
        try c.encode(text, forKey: .text); try c.encode(textPlace, forKey: .textPlace)
    }
}

/// What one frame of a test signal shows and sounds like. Pure (tested in tests/testsignal): the picture and the
/// sound both come from the frame number, so a beep starts on the very sample its frame starts on.
enum TestSignalLogic {
    static let sampleRate = 48_000

    struct Frame: Equatable {
        var index: Int64          // frame number since start / loop (what the counter shows)
        var flash = false
        var left = false          // sound in the left channel this frame (and the L box lit)
        var right = false
        var sweep: Double?        // sweep bar position 0 (left end) … 1 (right end)
        var remaining: Int64?     // countdown frames left (nil = no countdown)
        var black = false         // countdown ended with "black"
        var ended = false         // countdown reached its end in this or an earlier frame
    }

    /// whole frames per second (29.97 → 30) for "every second", the sweep and the timecode
    static func wholeFPS(num: Int, den: Int) -> Int64 { max(1, Int64((Double(num) / Double(max(1, den))).rounded())) }

    static func totalFrames(_ s: TestSignalSettings, num: Int, den: Int) -> Int64 {
        max(1, Int64((s.seconds * Double(num) / Double(max(1, den))).rounded()))
    }

    /// frames from one end of the sweep to the other (a round trip is twice this)
    static func halfSweep(_ s: TestSignalSettings, num: Int, den: Int) -> Int64 {
        max(1, Int64((max(0.2, s.sweepSeconds) * Double(wholeFPS(num: num, den: den)) / 2).rounded()))
    }

    /// Frame `n` counted from the start (or the last restart).
    static func frame(_ n: Int64, _ s: TestSignalSettings, num: Int, den: Int) -> Frame {
        let fps = wholeFPS(num: num, den: den)
        var f = Frame(index: n)
        var shown = n
        if s.countdown {
            let total = totalFrames(s, num: num, den: den)
            if n >= total {
                f.ended = true
                switch s.end {
                case .loop: shown = n % total
                case .hold, .cut: f.remaining = 0; f.index = total - 1; return f
                case .black: f.remaining = 0; f.black = true; f.index = total - 1; return f
                }
            }
            f.remaining = total - shown
            f.index = shown
        }
        // sync events: which side beeps in this frame, and the flash
        var evL = false, evR = false
        switch s.sync {
        case .sweepFlash, .sweep:
            let half = halfSweep(s, num: num, den: den)
            let k = shown % (2 * half)
            f.sweep = k <= half ? Double(k) / Double(half) : Double(2 * half - k) / Double(half)
            evL = k == 0
            evR = k == half
            f.flash = s.sync == .sweepFlash && (evL || evR)
        case .flash:
            let onBeat = shown % fps == 0
            f.flash = onBeat
            if onBeat {
                switch s.flashSides {
                case .alternate: if (shown / fps) % 2 == 0 { evL = true } else { evR = true }
                case .both: evL = true; evR = true
                case .left: evL = true
                case .right: evR = true
                }
            }
        case .none: break
        }
        switch s.audio {
        case .off: break
        case .tone: f.left = s.leftOn; f.right = s.rightOn
        case .beep: f.left = evL && s.leftOn; f.right = evR && s.rightOn
        }
        return f
    }

    /// The frame that sample `i` (counted from the start, 48 kHz) belongs to.
    static func frameOf(sample i: Int64, num: Int, den: Int) -> Int64 {
        let a = Int64(num), b = Int64(sampleRate) * Int64(max(1, den))
        return (i / b) * a + ((i % b) * a) / b
    }

    /// First sample of frame `n`.
    static func firstSample(ofFrame n: Int64, num: Int, den: Int) -> Int64 {
        let a = Int64(max(1, num)), b = Int64(sampleRate) * Int64(max(1, den))
        let q = (n / a) * b, r = (n % a) * b
        return q + (r + a - 1) / a
    }

    /// "HH:MM:SS:FF" of frame `n` (whole-frame count, non-drop).
    static func timecode(_ n: Int64, num: Int, den: Int) -> String {
        let fps = wholeFPS(num: num, den: den)
        let ff = n % fps, s = n / fps
        return String(format: "%02lld:%02lld:%02lld:%02lld", s / 3600, (s / 60) % 60, s % 60, ff)
    }

    /// "MM:SS:FF" of `frames` (the countdown box).
    static func short(_ frames: Int64, num: Int, den: Int) -> String {
        let fps = wholeFPS(num: num, den: den)
        let s = frames / fps
        return String(format: "%02lld:%02lld:%02lld", s / 60, s % 60, frames % fps)
    }

    /// Real time since start of frame `n`, "HH:MM:SS.mmm".
    static func elapsed(_ n: Int64, num: Int, den: Int) -> String {
        let ms = n * 1000 * Int64(max(1, den)) / Int64(max(1, num))
        return String(format: "%02lld:%02lld:%02lld.%03lld", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }

    /// "1 kHz", "440 Hz"
    static func hz(_ v: Double) -> String {
        v >= 1000 ? (v.truncatingRemainder(dividingBy: 1000) == 0 ? "\(Int(v / 1000)) kHz" : String(format: "%.1f kHz", v / 1000))
                  : "\(Int(v)) Hz"
    }

    static func gain(dB: Double) -> Float { Float(pow(10, min(0, dB) / 20)) }
}
