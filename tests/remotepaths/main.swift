import Foundation
var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("FAIL: \(what)") } }
let h = "/Users/op"
for ok in ["~/Movies/a.mp4", "/Users/op/Desktop/show/b.mov", "~/Pictures/x.png", "/Volumes/Media/clip.mov", "~/Downloads/a.cube", ""] {
    check(RemotePaths.allowed(ok, home: h), "allow \(ok)")
}
for bad in ["~/Documents/tax.pdf", "~/Library/Preferences/x.plist", "/etc/passwd", "~/.ssh/id_rsa",
            "~/Movies/../Documents/a.pdf", "~/Movies/.hidden/a.mp4", "file:///Users/op/Movies/a.mp4",
            "relative/a.mp4", "/Volumes", "/Volumes/Macintosh HD/../Users/op/Documents/a.txt", "/etc/passwd\u{0}/../../Users/op/Movies/x", "~/Movies/a\nb.mp4", "/Volumes/../etc/hosts", "/Users/op/MoviesX/a.mp4", "/Volumes/TM/Backups.backupdb/Mac/x.mov", "/Volumes/Backups of Mac/x.mov"] {
    check(!RemotePaths.allowed(bad, home: h), "refuse \(bad)")
}
// a symlink out of a media folder is followed
let tmp = NSTemporaryDirectory() + "rp-\(getpid())"
try? FileManager.default.createDirectory(atPath: tmp + "/Movies", withIntermediateDirectories: true)
try? FileManager.default.createDirectory(atPath: tmp + "/Documents", withIntermediateDirectories: true)
try? FileManager.default.createSymbolicLink(atPath: tmp + "/Movies/link", withDestinationPath: tmp + "/Documents")
check(!RemotePaths.allowed(tmp + "/Movies/link/a.pdf", home: tmp), "symlink out")
check(RemotePaths.allowed(tmp + "/Movies/a.mp4", home: tmp), "real movies")
try? FileManager.default.removeItem(atPath: tmp)
print(failed == 0 ? "remotepaths: OK" : "remotepaths: \(failed) FAILED"); exit(failed == 0 ? 0 : 1)
