import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if !ok { failures += 1; print("FAIL: \(what)") } else { print("ok   \(what)") }
}
let now = Date(timeIntervalSince1970: 2_000_000_000)
func item(_ name: String, daysAgo: Double, mb: Int64) -> StoredItem {
    StoredItem(path: "/x/\(name)", bytes: mb * 1_000_000, date: now.addingTimeInterval(-daysAgo * 86_400))
}
// age
do {
    let items = [item("old", daysAgo: 40, mb: 1), item("mid", daysAgo: 20, mb: 1), item("new", daysAgo: 1, mb: 1)]
    let g = StorageRules.toDelete(items, now: now, keepDays: 30, capBytes: 0).map(\.path)
    check(g == ["/x/old"], "30 days: only the 40-day-old item goes (\(g))")
    let g7 = StorageRules.toDelete(items, now: now, keepDays: 7, capBytes: 0).map(\.path)
    check(Set(g7) == ["/x/old", "/x/mid"], "7 days: two go")
}
// size cap: oldest first until it fits
do {
    let items = (0..<10).map { item("i\($0)", daysAgo: Double(10 - $0), mb: 200) }    // 2 GB, i0 oldest
    let g = StorageRules.toDelete(items, now: now, keepDays: 90, capBytes: 1_000_000_000).map(\.path)
    check(g == ["/x/i0", "/x/i1", "/x/i2", "/x/i3", "/x/i4"], "1 GB cap: the 5 oldest go (\(g))")
    let left = items.filter { !g.contains($0.path) }.reduce(Int64(0)) { $0 + $1.bytes }
    check(left <= 1_000_000_000, "what is left fits the cap")
}
// protected: an incident still being written (last 10 min) never goes, even over the cap
do {
    let fresh = StoredItem(path: "/x/fresh", bytes: 3_000_000_000, date: now.addingTimeInterval(-60))
    let g = StorageRules.toDelete([fresh], now: now, keepDays: 1, capBytes: 500_000_000)
    check(g.isEmpty, "an item from the last 10 minutes stays")
}
// empty
check(StorageRules.toDelete([], now: now, keepDays: 30, capBytes: 1).isEmpty, "nothing → nothing")
// replay file names
check(StorageRules.isReplaySegment("s00_000001.bin"), "replay segment recognized")
check(!StorageRules.isReplaySegment("HongMix_20261109.mp4"), "a recording is not a replay segment")
check(!StorageRules.isReplaySegment("settings.json"), "other files are not replay segments")
// browser cache list keeps sign-ins
check(!StorageRules.browserCacheDirs.contains { $0.contains("Cookies") || $0.contains("Local Storage") }, "browser clear keeps cookies and site storage")
// sizes on disk
do {
    let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("hongmix-storage-\(getpid())")
    try? FileManager.default.createDirectory(atPath: dir + "/sub", withIntermediateDirectories: true)
    try! Data(count: 300_000).write(to: URL(fileURLWithPath: dir + "/a.bin"))
    try! Data(count: 700_000).write(to: URL(fileURLWithPath: dir + "/sub/b.bin"))
    let s = DiskUsage.size(of: dir)
    check(s >= 1_000_000 && s < 1_200_000, "folder size counts subfolders (\(s))")
    check(DiskUsage.items(in: dir).count == 2, "two children listed")
    check(DiskUsage.size(of: dir + "/missing") == 0, "missing path → 0")
    try? FileManager.default.removeItem(atPath: dir)
}
// buffer folders a crash leaves behind (D5): exactly our own names, older than now
let cut = Date(timeIntervalSince1970: 1_790_000_000)
check(StorageRules.isOldReplayFolder(StorageRules.replayFolderName(at: cut.addingTimeInterval(-60), serial: 3), before: cut), "the name HongMix makes")
check(!StorageRules.isOldReplayFolder(StorageRules.replayFolderName(at: cut, serial: 1), before: cut), "made just now: not old")
for n in ["session", "session-ai", "session-", "session-1789999000", "session-1789999000-", "session-1789999000-0", "session-1789999000--1", "session-1789999000-01",
          "session-1789999000-1-2", "session-1789999000-1 copy", "Session-1789999000-1", "session-20261225-1", "session-+789999000-1", "my session-1789999000-1"] {
    check(!StorageRules.isOldReplayFolder(n, before: cut), "not ours: \(n)")
}
check(StorageRules.bytesText(0) == "0" && StorageRules.bytesText(1_500_000_000) == "1.5 GB" && StorageRules.bytesText(250_000_000) == "250 MB", "size text")
print(failures == 0 ? "storage: all passed" : "storage: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
