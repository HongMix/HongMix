// The real FFmpegInput (cut out of Inputs.swift by run.sh) on a decoder that only remembers: files that cannot be opened,
// a List that changes just before its next file, Play / Restart / seek after an error, removing an input while it opens.
// Also OptimizedMedia.swift (names, marks) and PageRetry. No picture, no sound, no window.
import Foundation
import QuartzCore

// MARK: what the class uses around it
func L(_ s: String) -> String { s }
func Lf(_ s: String, _ a: String...) -> String { a.reduce(s) { t, x in t.range(of: "%@").map { t.replacingCharacters(in: $0, with: x) } ?? t } }
enum AppLog { static func warn(_ s: String) {}; static func info(_ s: String) {} }
extension Notification.Name { static let hongMixRateConformChanged = Notification.Name("x") }
enum LivePictureClock { static let enabled = false }
enum AudioDelay { static func fileLeadUs(_ ms: Double, file: Bool) -> Int64 { 0 } }
struct SRTStats { init(_ s: mc_srt_stats) {} }
enum InputKind { case media, stream }
enum TriggerEvent { case completion }
struct InputConfig {
    var url = "", playlist: [String] = [], playlistIndex = 0, lowLatency = true, hardwareDecode = true, uprightFile = false
}
final class VideoSlot { static let programFPS = 25.0; var nominalFPS = 0.0, picTrace = false; func clear() {} }
final class AudioRing { func clear() {} }
struct AudioFX { var delayMs = 0.0 }
class InputSource: ObservableObject {
    let id = UUID()
    var kind = InputKind.media, name = "Clip", config: InputConfig
    let video = VideoSlot(), audio = AudioRing(); var audioFX = AudioFX()
    var playing = true { didSet { applyTransport() } }
    var looping = false { didSet { applyTransport() } }
    var markIn = -1.0, markOut = -1.0, rate = 1.0, position = 0.0, duration = 0.0
    var ended = 0, status = ""
    init(config: InputConfig) { self.config = config }
    var supportsTransport: Bool { false }
    var holdsPicture: Bool { false }
    func currentConfig() -> InputConfig { config }
    func applyTransport() {}
    func applyAudioLead() {}
    func pollPosition() {}
    func start() {}
    func stop() {}
    func willStop() {}
    func restart() {}
    func seek(seconds: Double) {}
    func emit(_ e: TriggerEvent) { ended += 1 }
    func postStatus(_ s: Int32, _ m: String) { status = m }
}
class CallbackInput: InputSource { func makeCallbacks() -> mc_callbacks { mc_callbacks() } }
final class SwitcherEngine {
    nonisolated(unsafe) static weak var main: SwitcherEngine?
    var lastMessage = "", inputs: [InputSource] = []
    func input(withID id: UUID) -> InputSource? { inputs.first { $0.id == id } }
}

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "PASS" : "FAIL", what); if !ok { failures += 1 } }
let engine = SwitcherEngine(); SwitcherEngine.main = engine
/// Lets the main queue run, looking at the input every 10 ms like the engine does.
func run(_ i: FFmpegInput?, _ s: Double = 0.25) {
    let end = Date().addingTimeInterval(s)
    while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)); i?.pollPosition() }
}
func list(_ files: [String], loop: Bool = false) -> FFmpegInput {
    let i = FFmpegInput(config: InputConfig(url: files[0], playlist: files.count > 1 ? files : []))
    i.looping = loop
    i.start()
    return i
}
func url() -> String { String(cString: fake_url()) }
func queued() -> String { String(cString: fake_queued()) }

do {    // I3: a missing file in the middle is passed over, and named
    let i = list(["a", "bad1", "c"])
    run(i, 0.05)
    fake_set(6, 10, 0); run(i, 0.05)
    check(queued() == "bad1", "the next file is handed over")
    fake_reached_next(); run(i)
    check(i.playlistIndex == 2 && url() == "c" && i.playing, "a file that cannot be opened is skipped")
    check(engine.lastMessage.contains("bad1"), "the operator is told which file")
    i.stop()
}
do {    // I3: at most one round
    let n = fake_open_count()
    let i = list(["bad1", "bad2", "bad3"], loop: true)
    run(i, 0.6)
    check(!i.playing && fake_open_count() - n == 3, "a List without one good file stops after one round (\(fake_open_count() - n) opened)")
    i.stop()
}
do {    // the last file is the missing one
    let i = list(["a", "bad1"])
    run(i, 0.05); fake_set(6, 10, 0); run(i, 0.05); fake_reached_next(); run(i)
    check(!i.playing && i.ended == 1, "a List whose last file is missing ends")
    i.stop()
}
do {    // O25: the disk comes back
    let i = list(["bad"])
    run(i, 0.1)
    check(!i.playing && i.ended == 0, "a clip that cannot be opened is not playing")
    fake_allow_bad(1)
    i.playing = true; run(i)
    check(i.playing && i.duration == 10, "Play opens it again")
    i.stop(); fake_allow_bad(0)
    let j = list(["bad"]); run(j, 0.1); fake_allow_bad(1)
    j.restart(); run(j)
    check(j.playing && j.duration == 10, "Restart opens it again")
    j.stop(); fake_allow_bad(0)
    let k = list(["bad"]); run(k, 0.1); fake_allow_bad(1)
    k.seek(seconds: 4); run(k)
    check(k.duration == 10 && fake_last_seek() == 4, "a seek opens it again, there")
    k.stop(); fake_allow_bad(0)
}
do {    // O36: the next file is deleted after it was handed over
    let i = list(["a", "b", "c"])
    run(i, 0.05); fake_set(6, 10, 0); run(i, 0.05)
    check(queued() == "b", "b is next")
    i.removeItem(1); run(i, 0.05)
    check(queued() == "c", "b deleted: c is next")
    i.removeItem(1); run(i, 0.05)
    check(queued() == "", "nothing left: nothing is next")
    i.stop()
}
do {    // I6: the end counts at once, for a List too
    let i = list(["a", "b"])
    run(i, 0.05); i.selectItem(1); run(i, 1.1)
    fake_set(9.4, 10, 1); i.pollPosition()
    check(!i.playing && i.ended == 1, "finished = everything is out: the end comes at once")
    i.stop()
}
do {    // O34: removed while Next is still changing files
    let i = list(["a", "b"]); run(i, 0.05)
    i.nextItem(); i.stop(); run(nil, 0.2)
    check(fake_live() == 0, "a removed input does not open again")
    fake_open_delay_ms(150)
    let j = FFmpegInput(config: InputConfig(url: "a"))
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { j.stop() }
    j.start(); run(nil, 0.2)
    check(fake_live() == 0, "stopped while it opened: nothing is left behind")
    fake_open_delay_ms(0)
}
do {    // I5: the switch opens the file again where it is and is saved
    let i = list(["a"]); run(i, 0.05); fake_set(3, 10, 0); run(i, 0.05)
    let n = fake_open_count()
    i.upright = true; run(i, 0.2)
    check(fake_open_count() == n + 1 && fake_last_seek() == 3 && i.currentConfig().uprightFile, "upright: opened again at 3 s, saved")
    i.stop()
}

// MARK: OptimizedMedia
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hm-optimized-\(getpid())")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let src = dir.appendingPathComponent("clip.mov"), own = dir.appendingPathComponent("clip_HongMix_ProRes.mov")
    try! Data("one".utf8).write(to: src)
    check(OptimizedMedia.outputURL(for: src) == own, "first copy")
    try! Data("a file of the user".utf8).write(to: own)
    check(OptimizedMedia.existingCopy(for: src) == nil, "a file that HongMix did not make from it is not taken for the copy")
    let second = OptimizedMedia.outputURL(for: src)
    check(second.lastPathComponent == "clip_HongMix_ProRes 2.mov", "nor written over")
    try! Data("copy".utf8).write(to: second)
    OptimizedMedia.writeMark(OptimizedMedia.mark(of: src)!, to: second)
    check(OptimizedMedia.existingCopy(for: src)?.lastPathComponent == second.lastPathComponent, "the copy of this original is used again")
    try! Data("one, rendered again".utf8).write(to: src)
    check(OptimizedMedia.existingCopy(for: src) == nil, "an original that changed gets a new copy")
    try? FileManager.default.removeItem(at: dir)
}
do {    // the copy replaces the file it was made from, not the one that plays by then
    let i = list(["a", "b"]); engine.inputs = [i]; run(i, 0.05); i.selectItem(1); run(i, 0.1)
    OptimizedMedia.madeFrom["a2"] = "a"
    i.replaceFile(with: "a2"); run(i, 0.1)
    check(i.playlist == ["a2", "b"] && i.playlistIndex == 1 && url() == "b", "the List went on meanwhile: only its entry changes")
    engine.inputs = []; i.stop()
    i.replaceFile(with: "z"); run(nil, 0.1)
    check(fake_live() == 0, "a removed input is not opened again by a conversion")
}

// MARK: PageRetry
check((0..<7).map { PageRetry.delay(fails: $0) } == [2, 4, 8, 16, 30, 30, 30], "page retries: 2, 4, 8, 16, then 30 s")
check(!PageRetry.isFailure(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)) && PageRetry.isFailure(NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotFindHost)), "a cancelled load is no failure")

exit(failures == 0 ? 0 : 1)
