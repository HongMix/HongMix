import Foundation

/// Shared by HongMix and its small updater (Sources/Updater): what to swap, and how it went.
/// Everything lives in Application Support/HongMix/Updates.
struct UpdatePlan: Codable {
    var pid: Int32              // HongMix to wait for
    var app: String             // where HongMix is installed
    var fresh: String           // the bundle that takes its place (staged download, or the kept version)
    var keep: String            // where the replaced bundle goes ("" = deleted once the other one runs: going back)
    var bundleID: String
    var from: String, to: String, toBuild: String
    var support: String         // HongMix's Application Support folder
    var preferences: [String]   // settings domains to back up
    var hidden = false          // QC copies: no window on screen
    var environment: [String: String] = [:]
    var title: String, note: String, steps: [String], broken: String
}

struct UpdateState: Codable, Equatable {
    enum Phase: String, Codable { case starting, started, failed }
    enum Reason: String, Codable { case quit, replace, launch, crash, broken }
    var phase: Phase
    var from: String, to: String, toBuild: String
    var revert: Bool
    var reason: Reason?
    var seen: Bool?             // ✕ on the bar about it
}

enum UpdateFiles {
    static let plan = "plan.json", state = "state.json"
    /// Not part of the settings backup: caches that HongMix makes again, and this folder itself.
    static let notBackedUp: Set<String> = ["Browser", "SlideCache", "Updates"]

    static func read<T: Decodable>(_ t: T.Type, _ u: URL) -> T? {
        (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(t, from: $0) }
    }
    static func write<T: Encodable>(_ v: T, _ u: URL) throws { try JSONEncoder().encode(v).write(to: u, options: .atomic) }

    static func version(_ app: String) -> (version: String, build: String, id: String)? {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: app + "/Contents/Info.plist")),
              let p = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any],
              let v = p["CFBundleShortVersionString"] as? String, let b = p["CFBundleVersion"] as? String,
              let i = p["CFBundleIdentifier"] as? String else { return nil }
        return (v, b, i)
    }

    /// Exchanges two bundles in one step, so there is never a moment without HongMix. Falls back to renaming
    /// (undone if the second half fails) where the disk can't, and to copying between disks.
    /// Returns where the bundle that was at `a` is now (`b`, or next to `a` when it could not be moved there).
    @discardableResult static func swap(_ a: String, _ b: String) throws -> String {
        if renamex_np(a, b, UInt32(RENAME_SWAP)) == 0 { return b }
        let e = errno
        guard e == ENOTSUP || e == EXDEV || e == EINVAL else { throw POSIXError(POSIXErrorCode(rawValue: e) ?? .EIO) }
        let fm = FileManager.default
        let near = (a as NSString).deletingLastPathComponent + "/.HongMix-update-" + UUID().uuidString
        try fm.copyItem(atPath: b, toPath: near)          // everything slow happens before the installed one is touched
        do {
            if renamex_np(a, near, UInt32(RENAME_SWAP)) != 0 {
                let aside = near + "-old"
                try fm.moveItem(atPath: a, toPath: aside)
                do { try fm.moveItem(atPath: near, toPath: a) } catch { try? fm.moveItem(atPath: aside, toPath: a); throw error }
                try fm.moveItem(atPath: aside, toPath: near)
            }
        } catch { try? fm.removeItem(atPath: near); throw error }
        try? fm.removeItem(atPath: b)
        do { try fm.moveItem(atPath: near, toPath: b) } catch { return near }      // the exchange itself is done
        return b
    }
}
