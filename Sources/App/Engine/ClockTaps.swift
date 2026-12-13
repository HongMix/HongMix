import Foundation
import os
import QuartzCore

/// 2.9.5 audioOwnClock: what the audio clock hands the render loop. The clock thread writes Master (before and
/// after FTB) and the ISO / per-source feeds into SPSC rings each block; the render thread takes exactly its
/// tick's frames from each (replay, MultiCorder ISO, the A/V sync analysis), so neither reads buffers the other
/// is writing. All rings move in lockstep (one write and one read of the same length each).
final class ClockTaps {
    static let maxFrames = 4800                       // the longest tick (10 fps) with room to spare
    let ids: Set<UUID>
    let hasPost: Bool
    private let pre = RealtimeAudioRing(seconds: 1)
    private let post: RealtimeAudioRing?
    private let iso: [(id: UUID, ring: RealtimeAudioRing, out: UnsafeMutablePointer<Float>)]
    let masterPreOut = UnsafeMutablePointer<Float>.allocate(capacity: ClockTaps.maxFrames * 2)
    let masterPostOut: UnsafeMutablePointer<Float>?
    private static let silence: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: ClockTaps.maxFrames * 2)
        p.initialize(repeating: 0, count: ClockTaps.maxFrames * 2)
        return p
    }()
    private var primed = false                        // render thread
    private let lastPut = OSAllocatedUnfairLock(initialState: CFTimeInterval(0))   // clock thread writes
    private(set) var shortFrames = 0                  // render thread: silence padded because the clock was late

    init(ids: Set<UUID>, post: Bool) {
        self.ids = ids
        hasPost = post
        self.post = post ? RealtimeAudioRing(seconds: 1) : nil
        masterPostOut = post ? UnsafeMutablePointer<Float>.allocate(capacity: ClockTaps.maxFrames * 2) : nil
        iso = ids.map { (id: $0, ring: RealtimeAudioRing(seconds: 1), out: UnsafeMutablePointer<Float>.allocate(capacity: ClockTaps.maxFrames * 2)) }
        masterPreOut.initialize(repeating: 0, count: ClockTaps.maxFrames * 2)
        masterPostOut?.initialize(repeating: 0, count: ClockTaps.maxFrames * 2)
        for t in iso { t.out.initialize(repeating: 0, count: ClockTaps.maxFrames * 2) }
    }

    deinit {
        masterPreOut.deallocate()
        masterPostOut?.deallocate()
        for t in iso { t.out.deallocate() }
    }

    /// Audio clock thread, after the mix (`post` false, before FTB) and after FTB (`post` true).
    func put(mixer: AudioMixer, frames n: Int, post isPost: Bool) {
        if isPost {
            post?.write(UnsafePointer(mixer.bus(0)), frames: n)
            return
        }
        pre.write(UnsafePointer(mixer.bus(0)), frames: n)
        for t in iso { t.ring.write(mixer.iso(t.id) ?? UnsafePointer(ClockTaps.silence), frames: n) }
        let now = CACurrentMediaTime()
        lastPut.withLock { $0 = now }
    }

    /// Render thread: this tick's `frames` into the out buffers (silence while priming or when short).
    func take(frames: Int) -> Int {
        let f = min(max(0, frames), ClockTaps.maxFrames)
        let block = 480
        if !primed {
            guard pre.available >= block * 2 else { clearOuts(f); return f }
            primed = true
        }
        // The clock writes pre, then iso, then post: a take in between sees pre one block ahead. Every ring
        // moves by the same count (the smallest available), so they never drift apart (2.9.5 review).
        var avail = pre.available
        if let post { avail = min(avail, post.available) }
        for t in iso { avail = min(avail, t.ring.available) }
        // far ahead (render stalled): drop the excess on every ring alike, keep about two blocks queued
        if avail > 48000 / 5 {
            let drop = avail - block * 2
            pre.skip(frames: drop); post?.skip(frames: drop)
            for t in iso { t.ring.skip(frames: drop) }
            avail -= drop
        }
        let g = min(f, avail)
        if g < f { shortFrames += f - g }
        read(pre, masterPreOut, f, g)
        if let post, let out = masterPostOut { read(post, out, f, g) }
        for t in iso { read(t.ring, t.out, f, g) }
        return f
    }

    /// Render thread: how many frames after the next one the render thread will take the sample mixed at `t` is
    /// (frames still queued + the time since the last block). The A/V sync measure pairs a picture with this
    /// position, as the render-thread path pairs it with the sample it mixes in the same tick.
    func lead(at t: CFTimeInterval) -> Int {
        let last = lastPut.withLock { $0 }
        guard primed, last > 0 else { return 0 }
        return pre.available + Int(max(0, min(0.05, t - last)) * 48000)
    }

    func isoOut(_ id: UUID) -> UnsafePointer<Float>? {
        iso.first(where: { $0.id == id }).map { UnsafePointer($0.out) }
    }

    private func read(_ ring: RealtimeAudioRing, _ out: UnsafeMutablePointer<Float>, _ f: Int, _ g: Int) {
        let got = g > 0 ? ring.read(into: out, frames: g) : 0
        if got < f { (out + got * 2).update(repeating: 0, count: (f - got) * 2) }
    }

    private func clearOuts(_ f: Int) {
        masterPreOut.update(repeating: 0, count: f * 2)
        masterPostOut?.update(repeating: 0, count: f * 2)
        for t in iso { t.out.update(repeating: 0, count: f * 2) }
    }
}
