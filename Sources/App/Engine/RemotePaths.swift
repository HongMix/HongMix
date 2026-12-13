import Foundation

/// 2.9.3: which local files a call from another device (web API, TCP) may name.
/// Media places only — ~/Movies, ~/Pictures, ~/Music, ~/Desktop, ~/Downloads and external disks (/Volumes/…),
/// after ~, "..", and symlinks are resolved; never hidden folders, ~/Documents, ~/Library or system paths.
enum RemotePaths {
    static func allowed(_ raw: String, home: String) -> Bool {
        if raw.isEmpty { return true }                           // "" = off / clear
        if raw.contains("://") { return false }                  // file:// and friends: not a plain path
        // NUL / control characters: C code (ffmpeg, fopen) would cut the path there
        if raw.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) { return false }
        // "..": standardizingPath drops it by text before symlinks are seen (/Volumes/Macintosh HD/../Users/…)
        if raw.split(separator: "/").contains("..") { return false }
        let expanded = raw.hasPrefix("~") ? home + raw.dropFirst() : raw
        let path = resolved((expanded as NSString).standardizingPath)
        guard path.hasPrefix("/") else { return false }
        let h = resolved(home)
        let roots = ["Movies", "Pictures", "Music", "Desktop", "Downloads"].map { h + "/" + $0 } + ["/Volumes"]
        guard let root = roots.first(where: { path == $0 || path.hasPrefix($0 + "/") }) else { return false }
        let below = path.dropFirst(root.count).split(separator: "/")
        if root == "/Volumes", below.isEmpty { return false }   // /Volumes itself is not a disk
        // 2.9.4: never a Time Machine backup (old HFS "Backups.backupdb", APFS "Backups of …" volumes)
        if root == "/Volumes", let v = below.first {
            if below.contains("Backups.backupdb") || v.hasPrefix("Backups of ") { return false }
            if FileManager.default.fileExists(atPath: "/Volumes/\(v)/Backups.backupdb") { return false }
        }
        return !below.contains { $0.hasPrefix(".") }
    }

    /// realpath of the deepest part that exists, the rest appended (a file not made yet can't hide a symlink).
    static func resolved(_ p: String) -> String {
        var head = p, tail: [String] = []
        while !head.isEmpty, head != "/" {
            if let r = realpath(head, nil) {
                defer { free(r) }
                return ([String(cString: r)] + tail.reversed()).joined(separator: "/")
            }
            tail.append((head as NSString).lastPathComponent)
            head = (head as NSString).deletingLastPathComponent
        }
        return p
    }
}
