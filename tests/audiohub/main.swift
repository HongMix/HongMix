import Foundation

// One audio interface shared by several strips (AudioDeviceHub → AudioHubRoutes), driven by a fake I/O thread.
// The operator's report: sound cut out after picking other channels of an interface on an input.
var failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "ok   " : "FAIL ") + what)
    if !ok { failures += 1 }
}

/// A fake 7-channel interface: channel c holds the value c + 1 in every frame.
let chans = 7, frames = 512
let bufs: [UnsafeMutablePointer<Float>] = (0..<chans).map { c in
    let p = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    p.initialize(repeating: Float(c + 1), count: frames)
    return p
}
let ch = bufs.map { UnsafePointer($0) }
let scratch = UnsafeMutablePointer<Float>.allocate(capacity: 16384 * 2)

/// Counts what one strip receives (written on the I/O thread only, read after it stopped).
final class Strip {
    var calls = 0, frames = 0
    var left: Float = 0, right: Float = 0
    func route(_ pick: AudioChannelPick, resampler: StereoResampler? = nil) -> AudioHubRoute {
        AudioHubRoute(pick: pick, failed: {}, write: { [unowned self] p, n in
            self.calls += 1
            self.frames += n
            if n > 0 { self.left = p[0]; self.right = p[1] }
        }, resampler: resampler)
    }
}

// routing: stereo pair, mono, odd last channel
do {
    let r = AudioHubRoutes()
    let a = Strip(), b = Strip(), c = Strip()
    r.set(UUID(), a.route(AudioChannelPick(first: 2, mono: false)))
    r.set(UUID(), b.route(AudioChannelPick(first: 4, mono: true)))
    r.set(UUID(), c.route(AudioChannelPick(first: 9, mono: false).clamped(channels: chans)))
    check(r.deliver(ch, frames: frames, scratch: scratch), "deliver ran")
    check(a.left == 3 && a.right == 4, "3/4 → L 3, R 4")
    check(b.left == 5 && b.right == 5, "mono 5 → both sides")
    check(c.left == 5 && c.right == 6, "11/12 on a 7-channel interface → last pair 5/6")
    check(AudioChannelPick(first: 6, mono: true).clamped(channels: chans).label == "7", "odd last channel 7 stays mono 7")
}

// The cutout: an edited input (other channels) is a new source with the same input ID; it subscribes before the
// old one has stopped. Keyed by the input ID, the old one's unsubscribe removed the new subscription.
do {
    let r = AudioHubRoutes()
    let input = UUID()
    let old = Strip(), new = Strip()
    r.set(input, old.route(AudioChannelPick(first: 2, mono: false)))
    r.set(input, new.route(AudioChannelPick(first: 4, mono: false)))      // fresh source starts first …
    r.remove(input)                                                      // … then the old one stops
    r.deliver(ch, frames: frames, scratch: scratch)
    check(new.calls == 0, "keyed by input ID: the new channels are silent (the reported cutout, reproduced)")

    let r2 = AudioHubRoutes()
    let oldSub = UUID(), newSub = UUID()
    let old2 = Strip(), new2 = Strip()
    r2.set(oldSub, old2.route(AudioChannelPick(first: 2, mono: false)))
    r2.set(newSub, new2.route(AudioChannelPick(first: 4, mono: false)))
    r2.remove(oldSub)
    r2.deliver(ch, frames: frames, scratch: scratch)
    check(new2.calls == 1 && new2.left == 5 && new2.right == 6 && old2.calls == 0,
          "keyed per subscription (2.6.5): the new channels 5/6 play, the old 3/4 stopped")
}

// Re-picking one strip thousands of times while the I/O thread runs: the other strip on the same interface gets
// every callback (before: a try-lock over the whole table skipped the callback for every strip during an edit).
do {
    let r = AudioHubRoutes()
    let steady = Strip(), edited = Strip()
    r.set(UUID(), steady.route(AudioChannelPick(first: 0, mono: false)))
    var editedSub = UUID()
    r.set(editedSub, edited.route(AudioChannelPick(first: 2, mono: false)))
    let stop = UnsafeMutablePointer<Int>.allocate(capacity: 1)
    stop.initialize(to: 0)
    var delivered = 0, skipped = 0
    let done = DispatchSemaphore(value: 0)
    let io = Thread {
        while stop.pointee == 0 {
            if r.deliver(ch, frames: 64, scratch: scratch) { delivered += 1 } else { skipped += 1 }
        }
        done.signal()
    }
    io.qualityOfService = .userInteractive
    io.start()
    for k in 0..<5000 {
        let next = UUID()
        r.set(next, edited.route(AudioChannelPick(first: (k % 3) * 2, mono: k % 2 == 1)))   // new source subscribes …
        r.remove(editedSub)                                                             // … old one stops
        editedSub = next
        if k % 500 == 0 { r.prune() }
    }
    usleep(20_000)
    stop.pointee = 1
    done.wait()
    check(delivered > 1000, "I/O thread ran (\(delivered) callbacks)")
    check(steady.calls == delivered, "steady strip got every delivered callback (\(steady.calls)/\(delivered))")
    check(skipped * 1000 <= delivered, "callbacks skipped during 10000 edits: \(skipped) (≤ 0.1 %)")
    check(r.count == 2, "still 2 subscribers after 5000 re-picks")
    let before = edited.calls
    r.deliver(ch, frames: frames, scratch: scratch)
    check(edited.calls == before + 1, "the re-picked strip still plays after the last change")
}

// A removed strip's route (its resampler) is freed off the I/O thread, after the retirement time.
do {
    let r = AudioHubRoutes()
    weak var gone: StereoResampler?
    let id = UUID()
    do {
        let rs = StereoResampler(from: 44100, maxFrames: 4096)
        gone = rs
        r.set(id, Strip().route(AudioChannelPick(first: 0, mono: false), resampler: rs))
    }
    r.remove(id)
    r.prune()
    check(gone != nil, "removed route kept alive (the I/O thread may still be in it)")
    usleep(2_100_000)
    r.prune()
    check(gone == nil, "freed by prune after 2 s")
}

// 44.1 kHz interface → 48 kHz through the route's resampler
do {
    let r = AudioHubRoutes()
    let s = Strip()
    r.set(UUID(), s.route(AudioChannelPick(first: 2, mono: false), resampler: StereoResampler(from: 44100, maxFrames: 4096)))
    for _ in 0..<200 { r.deliver(ch, frames: 441, scratch: scratch) }
    check(abs(s.frames - 96000) < 600, "200 × 441 frames at 44.1 kHz → \(s.frames) frames ≈ 96000 at 48 kHz")
    check(abs(s.left - 3) < 0.01 && abs(s.right - 4) < 0.01, "resampled 3/4 keeps its channels")
}

print(failures == 0 ? "all ok" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
