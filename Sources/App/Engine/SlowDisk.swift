import Foundation

/// 3.0.1: file checks that can't freeze the main thread. A `stat()` or read on a disk that stopped answering (a
/// sleeping NAS, a USB disk, a macOS folder-access question nobody sees) blocks for as long as the disk does —
/// minutes in a soak, and on main that freezes the UI, the API, tally and Companion together. These run the work
/// beside main and wait a short, bounded time: a local file answers in the same pass as before; a stuck one gives
/// `nil` (no answer yet) and main goes on. One check per path at a time, so a dead disk can't pile up threads.
enum SlowDisk {
    private static let lock = NSLock()
    /// Per key that is being worked on: who gave up waiting and wants the result when it comes.
    nonisolated(unsafe) private static var pending: [String: [(Any) -> Void]] = [:]        // lock
    /// Test hook TestSlowDisk (this Mac only): every check here takes this much longer, a stand-in for a disk
    /// that stopped answering. 0 = off (always, unless a test sets it).
    nonisolated(unsafe) static var testDelayMs: UInt32 = 0

    private final class Box<T>: @unchecked Sendable { var value: T? }        // lock

    /// Runs `work` beside the caller and waits at most `timeout`. nil = no answer in time (or the same `key`
    /// is still stuck from an earlier call); the work then finishes on its own and its result goes to `late`
    /// (on main), if given, else it is dropped. `all`: also the `late` of a call that found the key stuck is called.
    static func run<T>(key: String, timeout: TimeInterval = 0.25, all: Bool = false, late: (@MainActor (T) -> Void)? = nil,
                       _ work: @escaping @Sendable () -> T) -> T? {
        nonisolated(unsafe) let late = late
        func tell(_ v: T) {
            nonisolated(unsafe) let v = v
            DispatchQueue.main.async { MainActor.assumeIsolated { late?(v) } }
        }
        lock.lock()
        if pending[key] != nil {
            if all, late != nil { pending[key]?.append { v in if let v = v as? T { tell(v) } } }
            lock.unlock()
            return nil
        }
        pending[key] = []
        lock.unlock()
        let box = Box<T>(), done = DispatchSemaphore(value: 0)
        let delay = testDelayMs
        DispatchQueue.global(qos: .userInitiated).async {
            if delay > 0 { usleep(delay * 1000) }
            let v = work()
            lock.lock()
            box.value = v
            let waiting = pending.removeValue(forKey: key) ?? []
            lock.unlock()
            done.signal()
            waiting.forEach { $0(v) }
        }
        if done.wait(timeout: .now() + timeout) == .success { return lock.withLock { box.value } }
        lock.lock()
        let value = box.value          // it came at this very moment
        if value == nil, late != nil { pending[key]?.append { _ in if let v = box.value { tell(v) } } }
        lock.unlock()
        if value == nil {
            AppLog.warn("Slow disk: no answer within \(Int(timeout * 1000)) ms for \((key as NSString).lastPathComponent) — main went on")
        }
        return value
    }

    /// Makes the folder if it is not there. false = it can't be made, nil = the disk did not answer in time; `late` then runs on main
    /// when it does (an external disk that was asleep).
    static func makeFolder(_ path: String, timeout: TimeInterval = 2, late: (@MainActor () -> Void)? = nil) -> Bool? {
        var after: (@MainActor (Bool) -> Void)?
        if let late { after = { _ in late() } }
        return run(key: "folder:" + path, timeout: timeout, all: true, late: after) {
            do { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) } catch { return false }
            // 3.0.6: a folder that is there already says nothing about writing. The first write to an external disk waits for as long as
            // macOS asks "allow access?" (again after every update), and Replay's first write is on the main thread: wait here instead.
            let probe = path + "/.hongmix-" + UUID().uuidString, fd = open(probe, O_CREAT | O_EXCL | O_WRONLY, 0o600)
            if fd >= 0 { close(fd); unlink(probe) }
            return true
        }
    }
    /// Opens the folder for reading and closes it again. nil = the disk (or macOS, asking for access) did not answer in time; `late` then
    /// runs on main when it does.
    static func canRead(folder: String, timeout: TimeInterval = 0.5, late: (@MainActor (Bool) -> Void)? = nil) -> Bool? {
        run(key: "read:" + folder, timeout: timeout, all: true, late: late) {
            guard let d = opendir(folder) else { return false }
            defer { closedir(d) }
            return readdir(d) != nil
        }
    }

    static func noAnswer(_ path: String, startsLate: Bool = false) -> String {
        Lf("디스크가 응답하지 않음: %@ — 연결을 확인하세요. macOS가 접근 허용을 묻고 있으면 허용을 누르고 다시 해 보세요", path) + (startsLate ? " " + L("(15초 안에 응답하면 저절로 시작합니다)") : "")
    }

    /// `FileManager.fileExists`, bounded. nil = the disk didn't answer in time.
    static func exists(_ path: String, timeout: TimeInterval = 0.25) -> Bool? {
        run(key: "stat:" + path, timeout: timeout) { FileManager.default.fileExists(atPath: path) }
    }
}

/// A recording that could not start because its disk did not answer: it starts by itself when the disk answers within 15 s, unless it was
/// stopped, asked for again (then the newer request counts) or the project changed. One per recorder, main thread.
struct LateStart {
    static let limit: TimeInterval = 15
    private var n = 0, asked: Date?

    mutating func ask(_ now: Date = Date()) -> Int { n += 1; asked = now; return n }
    mutating func cancel() { asked = nil }
    /// True once, for the latest request only.
    mutating func take(_ id: Int, _ now: Date = Date()) -> Bool {
        guard id == n, let t = asked else { return false }
        asked = nil
        return now.timeIntervalSince(t) < Self.limit
    }
    var waits: Bool { asked.map { Date().timeIntervalSince($0) < Self.limit } ?? false }
}
