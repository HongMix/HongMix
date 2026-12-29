import Foundation

/// Sound of a network stream (SRT, RTMP, HLS, UDP) by its time stamps, as its pictures (LivePictureClock). A sender packs up to 0.25 s of
/// sound into one packet group (ffmpeg: 2930 bytes), so it comes in clumps. Held for a fixed 120 ms counted from whenever the ring
/// happened to start, it was 40...93 ms behind its picture with gaps, or 42 ms ahead of it when sent evenly. Now each block is the one
/// that belongs to the picture on air, and both wait as long as the latest sound needs. Mixer thread, no allocation. Tests: tests/mixerflow.
struct LiveSoundSync {
    static let key = "liveSoundStamps"
    static let onByDefault = true     // measured with a PC sending SRT (12-26): sound 60 ms late or 45 ms early before, 0 ms with this
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? onByDefault }
    static let rate = 48000.0
    static let least = 0.120          // what pictures and sound of a live source wait anyway (AudioMixer.liveInputCushion)
    static let quickLeast = 0.050     // "Shortest delay" of one input (a return feed): 3 pictures at 60 in reserve
    static let most = 0.400           // the slot keeps 0.5 s of pictures at 60
    /// Room for a packet group later than any before it (seen: 23 ms over the first minute). The hold grows only when less than `spare` of
    /// it is left: it grew with every such group, and each frame it grows by on air is a picture shown twice (3 of 5 streams, 12-27).
    static let margin = 0.035, spare = 0.010
    static let giveUp = 1.6           // s: its sound comes, but never with its picture (wrong stamps): the fixed cushion, until it starts afresh
    static let again = 60.0           // s until it looks whether they fit now; twice as long each time
    static let ahead = 1.5            // stamps further ahead than this: not worth a silence (the ring keeps 2 s) ...
    static let aheadOnAir = 0.5       // ... in the middle of a sound on air
    static let settle = 25.0          // s at most after its start: until then the core plays off what the sender sent ahead (pace, mc_input.c)
    static let fine = 0.008           // left over when that is done: put right once, then the resampler alone
    static let jump = 0.040           // off by more than this while settling or off air: put right at once
    static let gross = 0.250          // ... on air too
    static let slow = 0.0045          // share of time the hold grows on air: what the resampler follows without a jump (0.5 %) ...
    static let slew = 0.0009          // ... and how fast that share changes, per s (DRIFT_SLEW 0.001)
    static let reach = 24             // frames the resampler wants beyond a block (mc_audio_ring.c: 16 ahead, 0.5 % faster)
    static let kp = 0.4, ki = 0.02    // ratio per s of error, per s^2; the resampler's own 0.1 % per s and 0.5 % still apply

    enum Act: Equatable { case old, wait, play(rate: Double), skip(Int) }
    private(set) var hold = LiveSoundSync.least
    private(set) var error = 0.0      // s, sound after its picture, smoothed (for the statistics)
    private var began = -1.0, asked = -1.0, quick = 0.0, offset = 0.0, pace = 0.0, avgOK = false, dry = false, bad = 0, calmSince = 0.0, calm = 20.0
    private var lost = 0.0, gaveUp = false, retryAt = 0.0, retry = LiveSoundSync.again, run = 0
    private var goal = 0.0, floor = LiveSoundSync.least, early = true, clockAt = 0.0, movedAt = 0.0, lastDelay = 0.0

    /// A gap was heard: the hold takes all it needs at once, one gap instead of several.
    mutating func ranDry() { avgOK = false; dry = true }
    /// The source starts afresh (reconnect: another clock, again a backlog). What it needed before stays.
    mutating func restarted() { afresh(); gaveUp = false; retry = Self.again }
    private mutating func afresh() { began = -1; goal = 0; asked = -1; early = true; avgOK = false; bad = 0; offset = 0; pace = 0; lost = 0 }

    /// One block. `head`: time stamp of the oldest sample in the ring; `lead`: how long before its picture's arrival the latest sound of
    /// the last seconds came (< 0 = after it); `picture`: time stamp of the picture on air in this block; `clock`: PictureClock.offset; `delay`: the
    /// operator's own audio delay (s); `pictures`: one has come at all; `most`: what the picture slot can keep; `run`: AudioRing.headStamp.
    mutating func block(now: Double, frames n: Int, available: Int, head: Double?, lead: Double?, picture: Double?, clock: Double, delay: Double = 0, least: Double = LiveSoundSync.least,
                        most: Double = LiveSoundSync.most, pictures: Bool = true, run: Int = 0, primed: Bool, onAir: Bool) -> Act {
        if least != floor { floor = least; restarted(); hold = least }
        let len = Double(n) / Self.rate, ahead = primed && onAir ? Self.aheadOnAir : Self.ahead
        if gaveUp {
            // looked at only, nothing heard or seen of it: could they meet now?
            if run != self.run { restarted() }
            else if now < retryAt { return .old }
            else if let head, let lead, let picture, len + Self.spare - lead <= min(Self.most, most), head - picture <= ahead { afresh(); gaveUp = false }
            else { retryAt = now + retry; retry *= 2; return .old }
        }
        self.run = run
        if asked < 0 { asked = now }
        guard let head, let lead, let picture else {      // the picture's clock needs half a second; no picture at all: the old way
            if began >= 0 { afresh(); asked = now }         // the pictures' clock starts anew
            return !primed && now - asked < (pictures ? 1.5 : 0.5) ? .wait : .old
        }
        if began < 0 { began = now; calmSince = now; clockAt = clock; movedAt = now }
        if abs(clock - clockAt) > 0.004 { clockAt = clock; movedAt = now }
        let turned = abs(delay - lastDelay) > 0.050      // the operator's knob: at once, faded
        lastDelay = delay
        let settled = early && avgOK && (now - began > Self.settle || (now - began > 4 && now - movedAt > 2))
        if settled { early = false }
        let need = min(Self.most, most, max(floor, len + Self.margin - lead))
        let before = hold
        // unseen, in its first second and after a gap: all the room at once. On air only when little is left, and then only a little.
        let free = !onAir || now - began <= 1 || (dry && !primed), want = free ? need : min(need, max(floor, len + Self.spare + 0.005 - lead))
        if want > hold, free || want - 0.005 > hold || goal > hold { goal = min(Self.most, most, max(goal, want)) }
        if goal > hold {
            if !onAir || early || (dry && !primed) { hold = goal; pace = 0 } else {
                pace = min(Self.slow, pace + Self.slew * len, (2 * Self.slew * (goal - hold)).squareRoot() + 1e-4)
                hold = min(goal, hold + pace * len)
            }
            if !early, now - calmSince > 1 { calm = min(600, calm * 2) }        // it does come now and then: keep it longer
            calmSince = now
        } else {
            pace = 0; goal = 0
            if need > hold - 0.020 { calmSince = now }
            else if now - calmSince > calm { hold = max(need, hold - 0.005 / (onAir ? 2 : 1) * len) }
        }
        let grown = abs(hold - before) < 0.001 ? (hold - before) / len : 0
        let e = head + delay - picture        // > 0: the sound is ahead of its picture
        // its sound is here and there is none for this picture: more than `ahead` too early, or not come yet for good
        let none = e - delay > ahead || (e < 0 && Double(available) + e * Self.rate < Double(n + Self.reach))
        if available < n { lost = 0 } else if primed ? none && abs(e) > Self.gross : true { lost += len } else { lost = 0 }
        if lost > Self.giveUp + delay { gaveUp = true; retryAt = now + retry; retry *= 2; hold = floor; pace = 0; return .old }
        if !primed {
            bad = 0; avgOK = false
            if e > 0.002 { return .wait }
            let k = Int((-e * Self.rate).rounded())
            return available - k >= n + Self.reach ? (k > 0 ? .skip(k) : .play(rate: offset)) : .wait
        }
        if primed { dry = false }
        if avgOK { quick += (-e - quick) * min(1, len / 0.25); error += (-e - error) * min(1, len) } else { quick = -e; error = -e; avgOK = true }
        if !early, grown == 0, abs(quick) < 0.015 { offset = max(-0.002, min(0.002, offset + Self.ki * quick * len)) }      // the sender's clock
        let limit = !onAir || early ? Self.jump : Self.gross
        bad = abs(e) > limit ? bad + 1 : 0
        if bad >= 6 || turned || (settled && abs(error) > Self.fine) {
            bad = 0
            if none, abs(e) > Self.gross { return .play(rate: offset) }        // a wait or a skip would not help: no silence for nothing
            avgOK = false
            return e > 0 ? .wait : .skip(Int((-e * Self.rate).rounded()))
        }
        return .play(rate: Self.kp * quick + offset - grown)
    }
}
