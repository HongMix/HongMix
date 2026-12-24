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
    private let pre: RealtimeAudioRing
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
    private let lastPut: OSAllocatedUnfairLock<CFTimeInterval>   // clock thread writes
    // 3.0.3: a new set of feeds goes on with the rings it shares with the old one, so switching one camera's sound leaves
    // no gap in the others. A feed that was not there before joins in the clock thread's next block, brought level with
    // `pre` by silence; until then it reads as silence and does not count.
    private struct Ready { var iso: [Bool]; var post: Bool }
    private let ready: OSAllocatedUnfairLock<Ready>
    private var joinIso: Bool, joinPost: Bool         // clock thread: some ring still has to join
    private(set) var shortFrames = 0                  // render thread: silence padded because the clock was late

    /// `old`: what the render thread used until now (called there).
    init(ids: Set<UUID>, post: Bool, from old: ClockTaps? = nil) {
        let had = old?.ready.withLock { $0 }
        pre = old?.pre ?? RealtimeAudioRing(seconds: 1)
        lastPut = old?.lastPut ?? OSAllocatedUnfairLock(initialState: 0)
        primed = old?.primed ?? false
        shortFrames = old?.shortFrames ?? 0
        let keptPost = had?.post == true ? old?.post : nil
        self.ids = ids
        hasPost = post
        self.post = post ? (keptPost ?? RealtimeAudioRing(seconds: 1)) : nil
        masterPostOut = post ? UnsafeMutablePointer<Float>.allocate(capacity: ClockTaps.maxFrames * 2) : nil
        var isReady: [Bool] = []
        iso = ids.map { id in
            let kept = old?.iso.indices.first { old!.iso[$0].id == id && had!.iso[$0] }.map { old!.iso[$0].ring }
            isReady.append(kept != nil || old == nil)
            return (id: id, ring: kept ?? RealtimeAudioRing(seconds: 1), out: UnsafeMutablePointer<Float>.allocate(capacity: ClockTaps.maxFrames * 2))
        }
        let postReady = !post || keptPost != nil || old == nil
        ready = OSAllocatedUnfairLock(initialState: Ready(iso: isReady, post: postReady))
        joinIso = isReady.contains(false)
        joinPost = !postReady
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
            if joinPost, let post {
                joinPost = false
                ready.withLock { r in      // `pre` already has this block
                    ClockTaps.pad(post, max(0, pre.available - n))
                    post.write(UnsafePointer(mixer.bus(0)), frames: n)
                    r.post = true
                }
                return
            }
            post?.write(UnsafePointer(mixer.bus(0)), frames: n)
            return
        }
        if joinIso {
            joinIso = false
            ready.withLock { r in
                let queued = pre.available
                for k in iso.indices where !r.iso[k] { ClockTaps.pad(iso[k].ring, queued); r.iso[k] = true }
            }
        }
        pre.write(UnsafePointer(mixer.bus(0)), frames: n)
        for t in iso { t.ring.write(mixer.iso(t.id) ?? UnsafePointer(ClockTaps.silence), frames: n) }
        let now = CACurrentMediaTime()
        lastPut.withLock { $0 = now }
    }

    private static func pad(_ ring: RealtimeAudioRing, _ frames: Int) {
        var left = frames
        while left > 0 {
            let k = min(left, maxFrames)
            ring.write(UnsafePointer(silence), frames: k)
            left -= k
        }
    }

    /// Render thread: this tick's `frames` into the out buffers (silence while priming or when short).
    func take(frames: Int) -> Int {
        let f = min(max(0, frames), ClockTaps.maxFrames)
        let block = 480
        if !primed {
            guard pre.available >= block * 2 else { clearOuts(f); return f }
            primed = true
        }
        return ready.withLock { take(f, block, $0) }      // held by the clock thread only while a new feed joins
    }

    private func take(_ f: Int, _ block: Int, _ r: Ready) -> Int {
        // The clock writes pre, then iso, then post: a take in between sees pre one block ahead. Every ring
        // moves by the same count (the smallest available), so they never drift apart (2.9.5 review).
        var avail = pre.available
        if let post, r.post { avail = min(avail, post.available) }
        for (k, t) in iso.enumerated() where r.iso[k] { avail = min(avail, t.ring.available) }
        // far ahead (render stalled): drop the excess on every ring alike, keep about two blocks queued
        if avail > 48000 / 5 {
            let drop = avail - block * 2
            pre.skip(frames: drop)
            if r.post { post?.skip(frames: drop) }
            for (k, t) in iso.enumerated() where r.iso[k] { t.ring.skip(frames: drop) }
            avail -= drop
        }
        let g = min(f, avail)
        if g < f { shortFrames += f - g }
        read(pre, masterPreOut, f, g)
        if let post, let out = masterPostOut { read(post, out, f, r.post ? g : 0) }
        for (k, t) in iso.enumerated() { read(t.ring, t.out, f, r.iso[k] ? g : 0) }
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
