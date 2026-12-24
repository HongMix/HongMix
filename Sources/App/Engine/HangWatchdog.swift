import Foundation

/// 2.9.6: a frozen main thread used to leave no trace. The watchdog (Sources/Core/mc_hang.c) pings the main run loop
/// every 0.5 s from its own thread; no answer for 2 s = a UI hang. Then every thread's stack (main first) goes into an
/// Incidents folder at once (main may never come back), and when main answers the Blackbox gets a "UI hang" incident
/// with the length. Hangs less than 5 min apart are one episode: one folder, one incident line (×N, longest, total),
/// stacks of the first 5. Only observes, so on by default; `defaults write … hangWatchdogOff -bool YES` turns it off.
/// Healthy cost: one wake-up every 0.5 s and one run-loop source fire on main, no allocation.
enum HangWatchdog {
    static let intervalMs: UInt32 = 500
    static let thresholdMs: UInt32 = 2000
    static let episodeQuiet: TimeInterval = 300
    static let maxStackFiles = 5
    static let offKey = "hangWatchdogOff"

    private struct Episode {
        var folder: String
        var firstStart: Date
        var count = 0
        var stackFiles = 0
        var longestMs: UInt64 = 0
        var totalMs: UInt64 = 0
        var lastEnd: Date?
    }
    nonisolated(unsafe) private static var episode: Episode?   // watchdog thread only
    /// 3.0.1: the output heartbeat when the current hang began (watchdog thread only), to tell whether the
    /// program output kept going while main was stuck.
    nonisolated(unsafe) private static var framesAtHang: UInt64 = 0
    nonisolated(unsafe) private static var droppedAtHang: UInt64 = 0

    /// Main thread, once (after the launch: the start-up work isn't a hang).
    static func start() {
        guard !UserDefaults.standard.bool(forKey: offKey), mc_hang_running() == 0 else { return }
        mc_hang_start(intervalMs, thresholdMs, Blackbox.folder) { began, ms, raw, symbols in
            if began != 0 {
                HangWatchdog.began(ms: ms, rawPath: raw.map { String(cString: $0) }, symbols: symbols.map { String(cString: $0) })
            } else { HangWatchdog.ended(ms: ms) }
        }
    }

    static func stop() { mc_hang_stop() }

    /// /api/state (and its WebSocket diffs): only what changes per hang, not the live lag.
    static func counts() -> [String: Any] { ["count": Int(mc_hang_count()), "longestMs": Int(mc_hang_longest_ms())] }

    /// /api/ping-bg: lock-free, any thread (also while main is stuck). `mainLagMs`: how long the current ping
    /// has waited (a few ms when healthy); `hungNow` once that passes the 2 s threshold.
    static func snapshot() -> [String: Any] {
        let cur = mc_hang_current_ms()
        return ["count": Int(mc_hang_count()), "longestMs": Int(mc_hang_longest_ms()),
                "hungNow": cur >= UInt64(thresholdMs), "mainLagMs": Int(cur), "watching": mc_hang_running() != 0,
                "render": renderSnapshot()]
    }

    /// 3.0.1: the program output's heartbeat, lock-free (frames rendered, the drop total, ms since the last frame).
    static func renderSnapshot() -> [String: Any] {
        ["frames": Int(mc_hang_render_frames()), "dropped": Int(mc_hang_render_dropped()),
         "lastFrameAgoMs": mc_hang_render_age_ms() == UInt64.max ? -1 : Int(mc_hang_render_age_ms())]
    }

    /// One line for the hang record: is the output still running right now?
    private static func outputLine() -> String {
        let age = mc_hang_render_age_ms()
        if age == UInt64.max { return "program output not started" }
        return age < 1000 ? "program output running (last frame \(age) ms ago)" : "program output NOT running (last frame \(age) ms ago)"
    }

    // MARK: watchdog thread

    /// `rawPath`: the C side's raw file (PCs + image list, written before anything that could wait on the loader),
    /// moved into the episode folder here. `symbols`: nil when dladdr took over 1 s (then only the raw file exists).
    private static func began(ms: UInt64, rawPath: String?, symbols: String?) {
        let now = Date()
        let start = now.addingTimeInterval(-Double(ms) / 1000)
        let sameEpisode = episode?.lastEnd.map { now.timeIntervalSince($0) < episodeQuiet } ?? false
        if !sameEpisode {
            episode = Episode(folder: Blackbox.folderPath(.uiHang, at: start), firstStart: start)
        }
        guard var e = episode else { return }
        e.count += 1
        let fm = FileManager.default
        try? fm.createDirectory(atPath: e.folder, withIntermediateDirectories: true)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        if e.stackFiles < maxStackFiles {
            e.stackFiles += 1
            let suffix = e.stackFiles == 1 ? "" : "_\(e.stackFiles)"
            if let raw = rawPath {
                let dst = (e.folder as NSString).appendingPathComponent("stacks-raw\(suffix).txt")
                try? fm.removeItem(atPath: dst)
                try? fm.moveItem(atPath: raw, toPath: dst)
            }
            let name = "stacks\(suffix).txt"
            let head = "HongMix \(AppInfo.version) — UI hang #\(e.count): the main thread hasn't answered since "
                + "\(f.string(from: start)) (\(ms) ms when these stacks were taken).\n"
                + "Swift names are mangled: `xcrun swift-demangle < \(name)`. Addresses + images: stacks-raw\(suffix).txt.\n\n"
            let body = symbols ?? "Symbols took over 1 s (the loader may be what's stuck): see stacks-raw\(suffix).txt and atos.\n"
            try? (head + body).write(toFile: (e.folder as NSString).appendingPathComponent(name), atomically: true, encoding: .utf8)
        } else if let raw = rawPath {
            try? fm.removeItem(atPath: raw)
        }
        framesAtHang = mc_hang_render_frames(); droppedAtHang = mc_hang_render_dropped()
        let out = outputLine()
        appendLine("\(f.string(from: start))\t#\(e.count)\tbegan (\(ms) ms without an answer); \(out)\n", to: e.folder)
        episode = e
        AppLog.error("UI hang: the main thread hasn't answered for \(ms) ms (\(out)); stacks in \(e.folder)")
    }

    private static func ended(ms: UInt64) {
        guard var e = episode else { return }
        let now = Date()
        e.totalMs += ms
        e.longestMs = max(e.longestMs, ms)
        e.lastEnd = now
        episode = e
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        // frames the output made since the hang was noticed (the first `thresholdMs` aren't in it), and drops
        let made = mc_hang_render_frames() &- framesAtHang
        let dNow = mc_hang_render_dropped()
        let dropped = dNow >= droppedAtHang ? dNow - droppedAtHang : dNow      // the counter may reset meanwhile
        let expected = Int((Double(ms &- min(ms, UInt64(thresholdMs))) / 1000 * mc_hang_render_fps()).rounded())
        let out = "output during it: \(made) frames (≈\(expected) expected), \(dropped) dropped"
        appendLine("\(f.string(from: now))\t#\(e.count)\tended after \(ms) ms; \(out)\n", to: e.folder)
        AppLog.warn("UI hang ended after \(ms) ms; \(out)")
        let (folder, count, longest, total, first) = (e.folder, e.count, e.longestMs, e.totalMs, e.firstStart)
        DispatchQueue.main.async {
            ProjectIO.engineRef?.blackbox.hangEnded(folder: folder, ms: ms, count: count, longestMs: longest,
                                                    totalMs: total, firstStart: first)
        }
    }

    private static func appendLine(_ line: String, to folder: String) {
        let path = (folder as NSString).appendingPathComponent("hangs.txt")
        guard let d = line.data(using: .utf8) else { return }
        if let fh = FileHandle(forWritingAtPath: path) {
            _ = try? fh.seekToEnd(); try? fh.write(contentsOf: d); try? fh.close()
        } else {
            try? d.write(to: URL(fileURLWithPath: path))
        }
    }
}
