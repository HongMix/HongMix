/// 2.8.10 per-input audio delay limits (pure logic, tests/audiodelay).
/// + plays the sound later (every input, up to 6 s); − earlier (files only, up to 1 s: mc_input decodes audio
/// ahead of the picture only as far as its 3 s compressed-video read-ahead and 2 s playlist preload).
enum AudioDelay {
    static let maxDelayMs = 6000
    static let maxAdvanceMs = 1000

    /// The delay in effect: −1000…+6000 ms for files, 0…+6000 ms for everything else.
    static func clamped(_ ms: Int, file: Bool) -> Int { max(file ? -maxAdvanceMs : 0, min(ms, maxDelayMs)) }

    /// PCM ring size for a delay: the delay plus cushion (≤ 120 ms), file lead (100 ms) and slack.
    /// 2 s = the fixed size before 2.8.10, so short delays allocate nothing new.
    // 2.9.0: whole seconds, so stepping the delay does not regrow (and copy) the ring on every 1 ms change
    static func ringSeconds(forDelayMs ms: Int) -> Double { max(2, (Double(abs(ms)) / 1000 + 1.5).rounded(.up)) }

    /// Extra early release asked of mc_input (µs): only for a negative delay on a file.
    static func fileLeadUs(_ ms: Int, file: Bool) -> Int64 {
        let d = clamped(ms, file: file)
        return file && d < 0 ? Int64(-d) * 1000 : 0
    }
}
