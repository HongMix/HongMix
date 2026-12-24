import Foundation
import os

/// What happened during a show, for afterwards: ~/Library/Logs/HongMix/hongmix.log (rotated at 5 MB to
/// hongmix.1.log) and the unified log (Console.app, `log show --predicate 'subsystem == "…HongMix"'`).
/// Inputs and outputs changing state, Blackbox incidents, project load / save problems, FFmpeg errors.
enum AppLog {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/HongMix", isDirectory: true)
    static let url = folder.appendingPathComponent("hongmix.log")
    private static let unified = Logger(subsystem: Bundle.main.bundleIdentifier ?? "HongMix", category: "app")
    private static let queue = DispatchQueue(label: "HongMix.log", qos: .utility)
    private static let maxBytes: UInt64 = 5_000_000
    private static let perSecond = 30            // a flapping source can't fill the disk
    /// FFmpeg lines have their own small budget: a lossy SRT feed repeats "error while decoding MB" every frame
    /// and must not push output / Blackbox lines out, nor fill 5 MB in half an hour.
    private static let ffmpegPerSecond = 3
    // queue only
    private static var handle: FileHandle?
    private static var second = 0, inSecond = 0, dropped = 0, ffInSecond = 0, ffDropped = 0
    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"; return f
    }()

    static func info(_ s: String) { write("INFO ", s) }
    static func warn(_ s: String) { write("WARN ", s) }
    static func error(_ s: String) { write("ERROR", s) }

    /// Any thread: costs the caller one dispatch (the render / audio path may report an FFmpeg error).
    static func write(_ level: String, _ raw: String) {
        let now = Date()
        queue.async {
            let s = redact(raw)
            let sec = Int(now.timeIntervalSince1970)
            if sec != second {
                if dropped > 0 { append(now, "WARN ", "\(dropped) log lines left out (more than \(perSecond) a second)") }
                if ffDropped > 0 { append(now, "WARN ", "\(ffDropped) FFmpeg lines left out (more than \(ffmpegPerSecond) a second)") }
                second = sec; inSecond = 0; dropped = 0; ffInSecond = 0; ffDropped = 0
            }
            if level == "FFMPG" {
                ffInSecond += 1
                guard ffInSecond <= ffmpegPerSecond else { ffDropped += 1; return }
            } else {
                inSecond += 1
                guard inSecond <= perSecond else { dropped += 1; return }
            }
            unified.log("\(level, privacy: .public) \(s, privacy: .public)")
            append(now, level, s)
        }
    }

    /// 3.0.2: also used for status texts in the API's state. A ' can be part of an address, so it doesn't end one.
    /// Addresses keep only scheme and host: stream keys (rtmp://…/app/KEY), SRT stream ids / passphrases,
    /// link keys and ?password= never reach the log file or the unified log (sysdiagnose).
    private static let urlPattern = try! NSRegularExpression(pattern: #"([A-Za-z][A-Za-z0-9+.-]*)://(?:[^\s/?#"]*@)?([^\s/?#'"]*)[^\s"]*"#)
    static func redact(_ s: String) -> String {
        guard s.contains("://") else { return s }
        let r = NSRange(s.startIndex..., in: s)
        return urlPattern.stringByReplacingMatches(in: s, range: r, withTemplate: "$1://$2/…")
    }

    private static func append(_ t: Date, _ level: String, _ s: String) {
        if handle == nil {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
            handle = try? FileHandle(forWritingTo: url)
            _ = try? handle?.seekToEnd()
        }
        guard let h = handle else { return }
        try? h.write(contentsOf: Data("\(stamp.string(from: t)) \(level) \(s)\n".utf8))
        if let size = try? h.offset(), size > maxBytes {
            try? h.close(); handle = nil
            let old = folder.appendingPathComponent("hongmix.1.log")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: url, to: old)
        }
    }

    /// FFmpeg errors (any decoder / muxer thread) into this log.
    static func captureFFmpeg() {
        EncoderLoss.logIndexes()
        mc_log_set_sink { line in
            guard let line else { return }
            AppLog.write("FFMPG", String(cString: line))
        }
    }
}
