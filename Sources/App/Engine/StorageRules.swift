import Foundation

/// Storage housekeeping (2.8.4), the parts without AppKit: which logs go when, where HongMix keeps what, sizes.
/// Recordings are never chosen here: they are only ever moved to the Trash by the operator (StorageSettings).

struct StoredItem: Equatable {
    let path: String
    let bytes: Int64
    let date: Date
}

enum StorageRules {
    /// Items to delete: everything older than `keepDays`, then the oldest until the rest fits in `capBytes`.
    /// Items newer than `protectSince` (an incident still collecting its "after" pictures) always stay.
    static func toDelete(_ items: [StoredItem], now: Date, keepDays: Int, capBytes: Int64,
                         protectSince: TimeInterval = 600) -> [StoredItem] {
        let ageLimit = now.addingTimeInterval(-Double(max(keepDays, 1)) * 86_400)
        let protected = now.addingTimeInterval(-protectSince)
        var gone: [StoredItem] = []
        var keep: [StoredItem] = []
        for i in items.sorted(by: { $0.date < $1.date }) {
            if i.date < ageLimit && i.date < protected { gone.append(i) } else { keep.append(i) }
        }
        var total = keep.reduce(Int64(0)) { $0 + $1.bytes }
        if capBytes > 0 {
            var rest: [StoredItem] = []
            for i in keep {          // oldest first
                if total > capBytes && i.date < protected {
                    gone.append(i)
                    total -= i.bytes
                } else {
                    rest.append(i)
                }
            }
            keep = rest
        }
        return gone
    }

    static let keepDayChoices = [7, 30, 90]
    static let capChoices: [Int64] = [500_000_000, 1_000_000_000, 5_000_000_000, 10_000_000_000]

    /// incidents.txt goes to incidents.1.txt past this size (two old ones kept).
    static let logRotateBytes: Int64 = 5_000_000

    /// Chromium folders that are caches only (rebuilt on demand). Cookies, logins and site storage stay.
    static let browserCacheDirs = [
        "Default/Cache", "Default/Code Cache", "Default/GPUCache", "Default/DawnGraphiteCache",
        "Default/DawnWebGPUCache", "GPUPersistentCache", "GraphiteDawnCache", "GrShaderCache", "ShaderCache",
        "component_crx_cache", "extensions_crx_cache", "chrome_debug.log",
    ]

    /// Replay buffer files: "sNN_NNNNNN.bin" in a "session…" folder (left behind when HongMix didn't close it).
    static func isReplaySegment(_ name: String) -> Bool {
        name.hasPrefix("s") && name.hasSuffix(".bin")
    }

    /// A buffer folder made while "session" was still being deleted (ReplayEngine.sessionDir): "session-<seconds>-<serial>".
    static func replayFolderName(at d: Date, serial: Int) -> String { "session-\(Int(d.timeIntervalSince1970))-\(serial)" }
    /// Exactly such a name, and made before `cutoff`. Anything else in the folder is not ours to delete.
    static func isOldReplayFolder(_ name: String, before cutoff: Date) -> Bool {
        let p = name.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p[1].count == 10, let t = Int(p[1]), let n = Int(p[2]), n > 0, name == "session-\(t)-\(n)" else { return false }
        return Double(t) < cutoff.timeIntervalSince1970.rounded(.down)
    }

    static let recordingExtensions: Set<String> = ["mp4", "mov", "ts", "mkv", "m4a", "wav", "mxf"]

    static func bytesText(_ b: Int64) -> String {
        if b <= 0 { return "0" }
        if b < 1_000_000 { return "< 1 MB" }
        if b < 1_000_000_000 { return "\(Int((Double(b) / 1_000_000).rounded())) MB" }
        return String(format: "%.1f GB", Double(b) / 1_000_000_000)
    }
}

/// Disk sizes (blocking: call off the main thread).
enum DiskUsage {
    /// Allocated size of a file or a folder (recursive).
    static func size(of path: String) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else { return 0 }
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        func one(_ u: URL) -> Int64 {
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { return 0 }
            return Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        let url = URL(fileURLWithPath: path)
        if !isDir.boolValue { return one(url) }
        var total: Int64 = 0
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) {
            for case let u as URL in e {
                if (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { total += one(u) }
            }
        }
        return total
    }

    /// Children of a folder as items (size, modification date).
    static func items(in folder: String, filter: (String) -> Bool = { _ in true }) -> [StoredItem] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder) else { return [] }
        return names.filter(filter).compactMap { n in
            let p = (folder as NSString).appendingPathComponent(n)
            let d = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date ?? Date()
            return StoredItem(path: p, bytes: size(of: p), date: d)
        }
    }
}
