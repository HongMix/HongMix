import Foundation

/// Which channels of an audio interface one audio input uses: a stereo pair (first, first + 1) or one channel
/// as mono (on left and right). `first` is zero-based; labels are 1-based ("13/14", "5").
/// Pure logic (tests/audiochannels).
struct AudioChannelPick: Codable, Equatable, Hashable {
    var first: Int
    var mono: Bool

    init(first: Int, mono: Bool) { self.first = max(0, first); self.mono = mono }

    var label: String { mono ? "\(first + 1)" : "\(first + 1)/\(first + 2)" }

    /// From a label ("5", "13/14"); nil for anything else.
    init?(label: String) {
        let p = label.split(separator: "/", omittingEmptySubsequences: false).map { Int($0) }
        guard let a = p.first ?? nil, a > 0, a <= 4096, p.count == 1 || p.count == 2 && p[1] == a + 1 else { return nil }
        self.init(first: a - 1, mono: p.count == 1)
    }

    /// Core Audio channel map for a stereo source that plays only on these outputs of a device (-1 = silent);
    /// mono takes the left channel. nil = the device does not have them: never somewhere else, that could be a loudspeaker.
    func outputMap(channels: Int) -> [Int32]? {
        guard first + (mono ? 1 : 2) <= channels else { return nil }
        var map = [Int32](repeating: -1, count: channels)
        map[first] = 0
        if !mono { map[first + 1] = 1 }
        return map
    }

    /// The pairs (1/2, 3/4, …) and single channels a device with `channels` inputs offers.
    static func choices(channels: Int) -> (stereo: [AudioChannelPick], mono: [AudioChannelPick]) {
        let n = max(0, channels)
        let pairs = stride(from: 0, to: n - 1, by: 2).map { AudioChannelPick(first: $0, mono: false) }
        return (pairs, (0..<n).map { AudioChannelPick(first: $0, mono: true) })
    }

    /// Every channel of the device as strips: stereo pairs (an odd last channel becomes mono), or all mono.
    static func all(channels: Int, stereo: Bool) -> [AudioChannelPick] {
        let n = max(0, channels)
        guard stereo else { return (0..<n).map { AudioChannelPick(first: $0, mono: true) } }
        var out = choices(channels: n).stereo
        if n % 2 == 1 { out.append(AudioChannelPick(first: n - 1, mono: true)) }
        return out
    }

    /// Strips for hand-picked channels (zero-based): 1/2, 3/4 … become a stereo pair when both are picked,
    /// any other picked channel is mono; `mono` makes every picked channel its own mono strip.
    static func picks(selected: Set<Int>, mono: Bool) -> [AudioChannelPick] {
        var out: [AudioChannelPick] = []
        for c in selected.filter({ $0 >= 0 }).sorted() {
            if !mono && c % 2 == 1 && selected.contains(c - 1) { continue }     // already in the pair before it
            out.append(AudioChannelPick(first: c, mono: mono || c % 2 == 1 || !selected.contains(c + 1)))
        }
        return out
    }

    /// The same pick on a device with fewer channels: the last pair / channel that exists.
    func clamped(channels: Int) -> AudioChannelPick {
        let n = max(1, channels)
        if mono || n < 2 { return AudioChannelPick(first: min(first, n - 1), mono: mono || n < 2) }
        let lastPair = (n - 2) - (n - 2) % 2
        return AudioChannelPick(first: min(first - first % 2, lastPair), mono: false)
    }

    /// Interleaved stereo `dst` (frames × 2) from non-interleaved channel buffers.
    func fill(_ dst: UnsafeMutablePointer<Float>, from ch: [UnsafePointer<Float>], frames: Int) {
        guard !ch.isEmpty else { for i in 0..<(frames * 2) { dst[i] = 0 }; return }
        let l = ch[min(first, ch.count - 1)]
        let r = mono ? l : ch[min(first + 1, ch.count - 1)]
        for i in 0..<frames {
            dst[i * 2] = l[i]
            dst[i * 2 + 1] = r[i]
        }
    }
}
