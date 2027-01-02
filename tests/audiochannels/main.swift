import Foundation

// Channel selection of a multichannel audio interface: labels, "all channels" splits, and picking samples.
var failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "ok   " : "FAIL ") + what)
    if !ok { failures += 1 }
}

// labels (1-based for people)
check(AudioChannelPick(first: 0, mono: false).label == "1/2", "pair 1/2")
check(AudioChannelPick(first: 12, mono: false).label == "13/14", "pair 13/14 (USB mixer master)")
check(AudioChannelPick(first: 4, mono: true).label == "5", "mono 5")

// choices for a device
let c6 = AudioChannelPick.choices(channels: 6)
check(c6.stereo.map(\.label) == ["1/2", "3/4", "5/6"], "6 ch: stereo pairs 1/2 3/4 5/6")
check(c6.mono.map(\.label) == ["1", "2", "3", "4", "5", "6"], "6 ch: mono 1…6")
let c1 = AudioChannelPick.choices(channels: 1)
check(c1.stereo.isEmpty && c1.mono.map(\.label) == ["1"], "1 ch (USB mic): mono 1 only")

// "all channels" as stereo: an odd channel count ends with a mono channel
check(AudioChannelPick.all(channels: 6, stereo: true).map(\.label) == ["1/2", "3/4", "5/6"], "all 6 as stereo: 3 strips")
check(AudioChannelPick.all(channels: 5, stereo: true).map(\.label) == ["1/2", "3/4", "5"], "all 5 as stereo: last one mono")
check(AudioChannelPick.all(channels: 14, stereo: true).count == 7, "all 14 as stereo: 7 strips")
check(AudioChannelPick.all(channels: 6, stereo: false).count == 6, "all 6 as mono: 6 strips")

// hand-picked channels: neighbours 1/2, 3/4 … pair up, the rest is mono
check(AudioChannelPick.picks(selected: [1, 4, 5, 12, 13], mono: false).map(\.label) == ["2", "5/6", "13/14"], "picked 2, 5, 6, 13, 14 → 2 · 5/6 · 13/14")
check(AudioChannelPick.picks(selected: [1, 2], mono: false).map(\.label) == ["2", "3"], "2 and 3 are not a pair → two mono")
check(AudioChannelPick.picks(selected: [4, 5], mono: true).map(\.label) == ["5", "6"], "5, 6 as mono → two strips")
check(AudioChannelPick.picks(selected: [], mono: false).isEmpty, "nothing picked → no strips")

// clamping: a pick past the device's channels falls back to the last valid one
check(AudioChannelPick(first: 12, mono: false).clamped(channels: 6) == AudioChannelPick(first: 4, mono: false), "13/14 on a 6 ch device → 5/6")
check(AudioChannelPick(first: 1, mono: false).clamped(channels: 2) == AudioChannelPick(first: 0, mono: false), "2/3 on 2 ch → 1/2")
check(AudioChannelPick(first: 3, mono: true).clamped(channels: 2) == AudioChannelPick(first: 1, mono: true), "mono 4 on 2 ch → mono 2")

// picking samples from non-interleaved channel buffers into interleaved stereo
let frames = 4
let chans: [UnsafeMutablePointer<Float>] = (0..<6).map { c in     // ch c, frame f = c*10+f
    let p = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    for f in 0..<frames { p[f] = Float(c * 10 + f) }
    return p
}
var out = [Float](repeating: -1, count: frames * 2)
func pick(_ p: AudioChannelPick) {
    out.withUnsafeMutableBufferPointer { ob in p.fill(ob.baseAddress!, from: chans.map { UnsafePointer($0) }, frames: frames) }
}
pick(AudioChannelPick(first: 2, mono: false))
check(out == [20, 30, 21, 31, 22, 32, 23, 33], "pair 3/4 → L = ch3, R = ch4")
pick(AudioChannelPick(first: 4, mono: true))
check(out == [40, 40, 41, 41, 42, 42, 43, 43], "mono 5 → L = R = ch5")

check(AudioChannelPick(label: "5") == AudioChannelPick(first: 4, mono: true) && AudioChannelPick(label: "3/4") == AudioChannelPick(first: 2, mono: false), "labels are read back")
check(["", "0", "a", "3/", "3/5", "1/2/3", "-1"].allSatisfy { AudioChannelPick(label: $0) == nil }, "other text is no pick")
check(AudioChannelPick(first: 2, mono: false).outputMap(channels: 6) == [-1, -1, 0, 1, -1, -1], "outputs 3/4 only")
check(AudioChannelPick(first: 4, mono: true).outputMap(channels: 6) == [-1, -1, -1, -1, 0, -1], "output 5 only")
check(AudioChannelPick(first: 9, mono: false).outputMap(channels: 2) == nil && AudioChannelPick(first: 1, mono: false).outputMap(channels: 2) == nil
      && AudioChannelPick(first: 1, mono: true).outputMap(channels: 2) == [-1, 0], "fewer outputs than chosen: none, not another one")

print(failures == 0 ? "audiochannels: all checks passed" : "audiochannels: \(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
