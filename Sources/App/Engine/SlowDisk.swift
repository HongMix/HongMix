import Foundation

/// 3.0.1: file checks that can't freeze the main thread. A `stat()` or read on a disk that stopped answering (a
/// sleeping NAS, a USB disk, a macOS folder-access question nobody sees) blocks for as long as the disk does —
/// minutes in a soak, and on main that freezes the UI, the API, tally and Companion together. These run the work
/// beside main and wait a short, bounded time: a local file answers in the same pass as before; a stuck one gives
/// `nil` (no answer yet) and main goes on. One check per path at a time, so a dead disk can't pile up threads.
enum SlowDisk {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var pending: Set<String> = []
    /// Test hook TestSlowDisk (this Mac only): every check here takes this much longer, a stand-in for a disk
    /// that stopped answering. 0 = off (always, unless a test sets it).
    nonisolated(unsafe) static var testDelayMs: UInt32 = 0

    private final class Box<T>: @unchecked Sendable {
        let lock = NSLock()
        var value: T?
        var gaveUp = false
    }

    /// Runs `work` beside the caller and waits at most `timeout`. nil = no answer in time (or the same `key`
    /// is still stuck from an earlier call); the work then finishes on its own and its result goes to `late`
    /// (on main), if given, else it is dropped.
    static func run<T>(key: String, timeout: TimeInterval = 0.25, late: (@MainActor (T) -> Void)? = nil,
                       _ work: @escaping @Sendable () -> T) -> T? {
        lock.lock()
        if pending.contains(key) { lock.unlock(); return nil }
        pending.insert(key)
        lock.unlock()
        let box = Box<T>(), done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let late = late
        let delay = testDelayMs
        DispatchQueue.global(qos: .userInitiated).async {
            if delay > 0 { usleep(delay * 1000) }
            let v = work()
            box.lock.lock(); box.value = v; let gaveUp = box.gaveUp; box.lock.unlock()
            lock.lock(); pending.remove(key); lock.unlock()
            done.signal()
            if gaveUp, let late {
                nonisolated(unsafe) let v = v
                DispatchQueue.main.async { MainActor.assumeIsolated { late(v) } }
            }
        }
        guard done.wait(timeout: .now() + timeout) == .success else {
            box.lock.lock(); let finished = box.value != nil; if !finished { box.gaveUp = true }; box.lock.unlock()
            if finished { box.lock.lock(); defer { box.lock.unlock() }; return box.value }
            AppLog.warn("Slow disk: no answer within \(Int(timeout * 1000)) ms for \((key as NSString).lastPathComponent) — main went on")
            return nil
        }
        box.lock.lock(); defer { box.lock.unlock() }
        return box.value
    }

    /// `FileManager.fileExists`, bounded. nil = the disk didn't answer in time.
    static func exists(_ path: String, timeout: TimeInterval = 0.25) -> Bool? {
        run(key: "stat:" + path, timeout: timeout) { FileManager.default.fileExists(atPath: path) }
    }
}
