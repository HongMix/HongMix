// Standalone check of the Audio Player play order (bash tests/audioplayer/run.sh).
import Foundation

var failures = 0, passes = 0
func check(_ ok: Bool, _ msg: String) { if ok { passes += 1 } else { failures += 1; print("FAIL: \(msg)") } }

struct Seeded: RandomNumberGenerator {     // fixed sequence: the test is the same every run
    var s: UInt64
    mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s }
}
let ids = (0..<5).map { _ in UUID() }
let (a, b, c, d, e) = (ids[0], ids[1], ids[2], ids[3], ids[4])
typealias O = AudioPlayOrder

// next: list order, end of list
check(O.next(after: a, in: ids, repeatMode: .off, manual: false) == b, "next after the first is the second")
check(O.next(after: e, in: ids, repeatMode: .off, manual: false) == nil, "end of list, repeat off: stop")
check(O.next(after: e, in: ids, repeatMode: .all, manual: false) == a, "end of list, repeat all: first again")
check(O.next(after: c, in: ids, repeatMode: .one, manual: false) == c, "repeat one: the same track at its end")
check(O.next(after: c, in: ids, repeatMode: .one, manual: true) == d, "repeat one: ⏭ still moves on")
check(O.next(after: nil, in: ids, repeatMode: .off, manual: false) == a, "nothing played yet: the first")
check(O.next(after: UUID(), in: ids, repeatMode: .off, manual: false) == a, "removed track: the first")
check(O.next(after: a, in: [], repeatMode: .all, manual: false) == nil, "empty list: nothing")

// previous
check(O.previous(before: c, position: 10, in: ids, repeatMode: .off) == c, "more than 3 s in: restart")
check(O.previous(before: c, position: 1, in: ids, repeatMode: .off) == b, "early in the track: the one before")
check(O.previous(before: a, position: 1, in: ids, repeatMode: .off) == a, "first track, repeat off: stays")
check(O.previous(before: a, position: 1, in: ids, repeatMode: .all) == e, "first track, repeat all: the last")

// shuffle: every track once, the playing one first, list order when off
var rng = Seeded(s: 42)
let sh = O.order(ids, shuffle: true, first: c, using: &rng)
check(Set(sh) == Set(ids) && sh.count == ids.count, "shuffle keeps every track once: \(sh)")
check(sh.first == c, "shuffle starts with the playing track")
check(sh != ids, "shuffle changes the order")
check(O.order(ids, shuffle: false, first: c, using: &rng) == ids, "shuffle off: list order")

// crossfade timing and curve
check(O.crossfadeStart(duration: 200, crossfade: 3) == 197, "next starts 3 s before the end")
check(O.crossfadeStart(duration: 200, crossfade: 0) == 200, "crossfade 0: at the end (cut)")
check(O.crossfadeStart(duration: 4, crossfade: 12) == 2, "short track: not before half of it")
check(O.crossfadeStart(duration: 0, crossfade: 3) == .infinity, "unknown length: never early")
let mid = O.crossfadeGains(0.5)
check(abs(mid.out * mid.out + mid.in * mid.in - 1) < 1e-9, "equal power: out² + in² = 1")
check(O.crossfadeGains(0) == (1, 0) || (abs(O.crossfadeGains(0).out - 1) < 1e-9 && abs(O.crossfadeGains(0).in) < 1e-9), "start: only the old track")
check(abs(O.crossfadeGains(1).in - 1) < 1e-9 && abs(O.crossfadeGains(1).out) < 1e-9, "end: only the new track")

// repeat key cycle
check(AudioRepeat.off.next == .all && AudioRepeat.all.next == .one && AudioRepeat.one.next == .off, "repeat cycles off → all → one")

// saved doc: missing keys load with defaults, crossfade clamped
let doc = try! JSONDecoder().decode(AudioPlayerDoc.self, from: #"{"crossfade": 99}"#.data(using: .utf8)!)
check(doc.tracks.isEmpty && !doc.shuffle && doc.repeatMode == .off && doc.crossfade == 12, "doc: defaults + clamp \(doc)")
var full = AudioPlayerDoc(); full.tracks = [AudioTrack(path: "/x/Song.mp3")]; full.shuffle = true; full.repeatMode = .one; full.crossfade = 5
let back = try! JSONDecoder().decode(AudioPlayerDoc.self, from: JSONEncoder().encode(full))
check(back == full && back.tracks[0].name == "Song.mp3", "doc round trip")
full.lists.append(AudioPlaylist(name: "Break", tracks: [AudioTrack(path: "/x/B.wav")])); full.shown = 1
let back2 = try! JSONDecoder().decode(AudioPlayerDoc.self, from: JSONEncoder().encode(full))
check(back2 == full && back2.tracks.map(\.name) == ["B.wav"] && back2.allTracks.count == 2, "two playlists round trip, shown one's tracks")
let old = try! JSONDecoder().decode(AudioPlayerDoc.self, from: #"{"tracks":[{"id":"6F1C2D3E-1111-2222-3333-444455556666","path":"/x/Old.mp3"}],"shown":7}"#.data(using: .utf8)!)
check(old.lists.count == 1 && old.lists[0].name == "Playlist 1" && old.tracks.first?.name == "Old.mp3" && old.shown == 0,
      "first-version file: one playlist with its tracks, shown clamped")

// dropped files and folders
let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ap-test-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
for n in ["10 b.mp3", "2 a.WAV", "notes.txt", "cover.jpg"] { FileManager.default.createFile(atPath: tmp.appendingPathComponent(n).path, contents: Data()) }
let found = O.audioFiles(in: [tmp, tmp.appendingPathComponent("notes.txt"), tmp.appendingPathComponent("10 b.mp3")])
check(found.map { ($0 as NSString).lastPathComponent } == ["2 a.WAV", "10 b.mp3", "10 b.mp3"], "folder: audio files by name; other files skipped: \(found)")
try? FileManager.default.removeItem(at: tmp)

// removing a playlist left of the one on screen keeps that one on screen (▶ played the next list)
var three = AudioPlayerDoc(); three.lists = ["A", "B", "C"].map { AudioPlaylist(name: $0) }; three.shown = 1
three.removeList(0)
check(three.lists[three.shown].name == "B", "left of the shown list: the shown one stays, got \(three.lists[three.shown].name)")
three.removeList(0)                        // the shown one itself
check(three.lists.map(\.name) == ["C"] && three.shown == 0, "the shown list removed: its neighbor")
three.removeList(0)
check(three.lists.count == 1, "the last playlist stays")

print("\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
