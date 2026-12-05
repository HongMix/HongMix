import Foundation
import os

/// One audio input's channels of a shared interface (AudioDeviceHub).
struct AudioHubRoute {
    let pick: AudioChannelPick
    let failed: () -> Void
    let write: (UnsafePointer<Float>, Int) -> Void
    let resampler: StereoResampler?           // device rate → 48 kHz (nil: already 48 kHz)
}

/// The subscribers of one open interface, read by its CoreAudio I/O thread without waiting (tests/audiohub).
/// An edit (any thread) builds a new immutable list and swaps one pointer; the I/O thread only try-locks that
/// swap (nanoseconds, never an allocation inside), so adding, removing or re-picking one strip doesn't drop a
/// callback of the other strips on the same interface. Before, the I/O thread try-locked the whole table and
/// skipped the callback for every strip whenever an edit held it. Replaced lists stay alive for 2 s, so the
/// I/O thread never releases the last reference (no deallocation there).
final class AudioHubRoutes {
    final class List {
        let routes: [AudioHubRoute]
        init(_ r: [AudioHubRoute]) { routes = r }
    }

    private let editLock = NSLock()
    private var table: [UUID: AudioHubRoute] = [:]                 // editLock
    private var retired: [(list: List, at: UInt64)] = []           // editLock
    /// A stable address (an os_unfair_lock stored in a Swift property may move).
    private let swapLock: UnsafeMutablePointer<os_unfair_lock> = {
        let p = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        p.initialize(to: os_unfair_lock())
        return p
    }()
    private var current = List([])                                 // swapLock
    static let keepRetired: UInt64 = 2_000_000_000

    deinit { swapLock.deallocate() }

    var count: Int {
        editLock.lock(); defer { editLock.unlock() }
        return table.count
    }

    func set(_ id: UUID, _ route: AudioHubRoute) {
        editLock.lock(); defer { editLock.unlock() }
        table[id] = route
        publishLocked()
    }

    /// Returns how many subscribers are left.
    @discardableResult
    func remove(_ id: UUID) -> Int {
        editLock.lock(); defer { editLock.unlock() }
        guard table.removeValue(forKey: id) != nil else { return table.count }
        publishLocked()
        return table.count
    }

    func takeAll() -> [UUID: AudioHubRoute] {
        editLock.lock(); defer { editLock.unlock() }
        let t = table
        table = [:]
        publishLocked()
        return t
    }

    var failedCalls: [() -> Void] {
        editLock.lock(); defer { editLock.unlock() }
        return table.values.map(\.failed)
    }

    /// Frees replaced lists older than 2 s (the health timer calls this; edits do too).
    func prune() {
        editLock.lock(); defer { editLock.unlock() }
        pruneLocked(DispatchTime.now().uptimeNanoseconds)
    }

    private func publishLocked() {
        let fresh = List(Array(table.values))
        let now = DispatchTime.now().uptimeNanoseconds
        os_unfair_lock_lock(swapLock)
        let old = current
        current = fresh
        os_unfair_lock_unlock(swapLock)
        retired.append((old, now))
        pruneLocked(now)
    }

    private func pruneLocked(_ now: UInt64) {
        retired.removeAll { now &- $0.at > Self.keepRetired }
    }

    /// CoreAudio I/O thread: every subscriber's pick of `ch` as 48 kHz interleaved stereo. `scratch` holds
    /// frames × 2 floats. False only if an edit held the pointer swap through 64 tries (that callback is skipped).
    @discardableResult
    func deliver(_ ch: [UnsafePointer<Float>], frames n: Int, scratch: UnsafeMutablePointer<Float>) -> Bool {
        var tries = 0
        while !os_unfair_lock_trylock(swapLock) {
            tries += 1
            if tries == 64 { return false }
        }
        let list = current
        os_unfair_lock_unlock(swapLock)
        for s in list.routes {
            if let rs = s.resampler {
                s.pick.fill(rs.input, from: ch, frames: n)
                rs.process(frames: n, write: s.write)
            } else {
                s.pick.fill(scratch, from: ch, frames: n)
                s.write(scratch, n)
            }
        }
        return true
    }
}
