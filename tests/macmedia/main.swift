import AVFoundation
import Foundation
import VideoToolbox

var bad = 0, count = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) { count += 1; if !ok { bad += 1; print("FAIL line \(line): \(what)") } }
// 3.0.8: signs that NDI turns into spaces must not be in a network name, or the other Mac never finds the source
check(MacMediaNames.net("Main srt://10.0.0.1:9000/a?b=1") == "Main srt 10.0.0.1 9000 a b=1", "a stream's address as a name")
check(MacMediaNames.net("a\"b*c/d:e<f>g?h\\i|j") == "a b c d e f g h i j", "all nine signs")
check(MacMediaNames.net("한글 이름 · CAM #1 & 2") == "한글 이름 · CAM #1 & 2" && MacMediaNames.net("::") == "HongMix", "everything else stays")
// 3.0.8: OMT cuts "HOST (name)" after 63 bytes
for (mac, host) in [("hongmix’s Virtual Machine", "hongmixs-Virtual-Machine.local"), ("승훈의 MacBook Pro 16 리플레이 담당", "MacBook-Pro-16.local"), ("가나다라마바사아자차카타파하 스튜디오 메인", String(repeating: "h", count: 46)), ("M", "m.local")] {
    for (base, sub) in [("Replay A", true), ("Replay B", true), ("1번 카메라 무대 정면 와이드 샷 아주 긴 이름입니다", false), ("🎥🎥🎥🎥🎥🎥🎥🎥🎥🎥", false), ("CAM 1", false)] {
        let n = MacMediaNames.stream(mac: mac, base, host: host, sub: sub), all = "\(host) (\(MacMediaNames.free(n, [n])))"
        check(all.utf8.count <= 63 && n == MacMediaNames.net(n), "fits in 63 bytes: \(all.utf8.count) \(all)")
        check(!sub || n.contains(base), "the deck stays readable: \(n)")
    }
    check(MacMediaNames.stream(mac: mac, "Replay A", host: host, sub: true) != MacMediaNames.stream(mac: mac, "Replay B", host: host, sub: true), "two decks, two names")
    check(mac == "M" || MacMediaNames.stream(mac: mac, "Replay A", host: host, sub: true) != MacMediaNames.stream(mac: mac, "Replay A", host: host + "2", sub: true), "two Macs, two names")
}
check(MacMediaNames.stream(mac: "Gym Mac", "CAM 1", host: "gym.local") == "Gym Mac CAM 1", "short names as they were")
// 3.0.8: cameras with one name (or cut to one) must never change places, whoever asks first after a restart
for (names, host) in [(["Cam", "Cam", "Cam", "Wide"], "gym.local"), (["무대 정면 와이드 카메라 아주 긴 이름 왼쪽", "무대 정면 와이드 카메라 아주 긴 이름 오른쪽", "Wide", "무대 정면 와이드 카메라 아주 긴 이름 가운데"], "hongmixs-Virtual-Machine.local")] {
    let cams = names.enumerated().map { MacCamera(id: UUID(), number: $0.offset + 1, name: $0.element) }, caps = MacMediaCaps(omtIn: true, omtOut: true, ndi: true)
    func run(_ order: [Int]) -> [UUID: String] {
        var b = MacMediaBook(), out: [UUID: String] = [:]
        for (t, k) in order.enumerated() {
            var h = MacMediaHere(client: UUID(), name: "Sub \(k)"); h.caps = caps; h.cameras = [cams[k].id]; _ = b.hear(h, now: Double(t))
            for s in b.streams(mac: "Main", host: host, cameras: cams, caps: caps, used: ["HongMix Program"]) { if let id = s.cameraID { check(out[id] == nil || out[id] == s.name, "a name stays"); out[id] = s.name } }
        }
        return out
    }
    let first = run([0, 1, 2, 3])
    check(Set(first.values).count == 4 && first.values.allSatisfy { "\(host) (\($0))".utf8.count <= 63 }, "four cameras, four names that fit: \(first.values.sorted())")
    for o in [[3, 2, 1, 0], [1, 0, 3, 2], [2, 3, 0, 1]] { check(run(o) == first, "the same names in another order") }
    check(first[cams.first { $0.name == "Wide" }!.id] == "Main Wide", "a name of its own stays plain")
}
do {        // which input gets the picture
    let a = UUID(), b = UUID(), c = UUID(), A = MacPlace(input: a, source: "M (X)"), B = MacPlace(input: b, source: "M (X 2)"), at = ["A": A, "B": B]
    func f(_ k: String, _ n: String, _ p: [String: MacPlace], _ i: [(id: UUID, source: String)]) -> String { MacPlace.find(k, name: n, places: p, inputs: i).map { ($0.id == a ? "a" : $0.id == b ? "b" : "c") + ($0.mine ? "!" : "") } ?? "-" }
    let now: [(id: UUID, source: String)] = [(a, "M (X)"), (b, "M (X 2)")]
    check(f("A", "X", at, now) == "a!" && f("B", "X 2", at, now) == "b!", "each its own")
    check(f("A", "X 2", at, now) == "a!" && f("B", "X", at, now) == "b!", "names changed places: the inputs do not")
    check(f("B", "X", ["A": A], now) == "-", "another picture's input is not taken by its name")
    check(f("A", "X", at, [(a, "OTHER (Cam)"), (b, "M (X 2)")]) == "-", "the operator chose another source there: left alone")
    check(f("A", "X", at, [(a, "OTHER (Cam)"), (b, "M (X 2)"), (c, "M (X)")]) == "c", "but one that receives it counts")
    check(f("A", "X", at, [(b, "M (X 2)")]) == "-" && f("A", "X", [:], now) == "a", "deleted; known by name from an older version")
}
do {        // two cameras renamed to each other's name, then a restart
    let l = UUID(), r = UUID(), caps = MacMediaCaps(omtIn: true, omtOut: true, ndi: true); var h = MacMediaHere(client: UUID(), name: "Sub"); h.caps = caps; h.cameras = [l, r]
    func cams(_ a: String, _ b: String) -> [MacCamera] { [MacCamera(id: l, number: 1, name: a), MacCamera(id: r, number: 2, name: b)] }
    var b = MacMediaBook(); b.hear(h, now: 0); let first = b.streams(mac: "M", host: "m.local", cameras: cams("Left", "Right"), caps: caps, used: []), saved = b.kept(cameras: cams("Left", "Right"))
    var n = MacMediaBook(); n.restore(saved); n.hear(h, now: 0)
    check(n.streams(mac: "M", host: "m.local", cameras: cams("Right", "Left"), caps: caps, used: []).map { [$0.key, $0.name] } == first.map { [$0.key, $0.name] } && saved.count == 2, "names outlive a restart")
    var p = MacPlace(input: l, source: "M (A)"); p = p.now("M-2 (A)"); p = p.now("M-2 (A)"); check(p.past == ["M (A)"] && p.now("M (A)").past == ["M-2 (A)"], "what it received before")
    check(MacPlace.find("A", name: "A", places: ["A": p], inputs: [(l, "M (A)")])?.mine == true, "an older project: still HongMix's own")
    var c = MacMediaBook(); var one = h; one.picture = true; one.cameras = [l]; c.hear(one, now: 0)
    check(Set(c.streams(mac: "M", host: "m.local", cameras: cams("Replay", "x"), caps: caps, used: []).map(\.name)).count == 2, "a camera called Replay")
}
do {        // a changed clip goes again by itself
    typealias Q = MacClipQueue; var q = Q(); let id = UUID(), old = Q.Cut(inFrame: 0, outFrame: 100, camera: 0), new = Q.Cut(inFrame: 0, outFrame: 90, camera: 0), last = Q.Cut(inFrame: 0, outFrame: 80, camera: 0)
    q.add(MacClip(id: id, number: 1, name: "", camera: 0)); q.making(id, old); q.change(id) { $0.step = .done }
    check(q.settled([id: old], at: 0).isEmpty && q.settled([id: new], at: 1).isEmpty && q.settled([id: new], at: 3).isEmpty, "not while it is being changed")
    check(q.settled([id: last], at: 3.5).isEmpty && q.settled([id: last], at: 6).isEmpty && q.settled([id: last], at: 6.6) == [id], "three seconds after the last change")
    check(q.settled([id: old], at: 20).isEmpty && q.settled([id: new], at: 21).isEmpty, "changed back: nothing to send")
}
check(MacMediaNames.omt("HongMix Program", host: "a.local") == "HongMix Program" && MacMediaNames.omt("메인 프로그램 깨끗한 화면 두 번째 출력", host: "hongmixs-Virtual-Machine.local") == "메인 프로그램 깨끗한", "an OMT output with a long name: \(MacMediaNames.omt("메인 프로그램 깨끗한 화면 두 번째 출력", host: "hongmixs-Virtual-Machine.local"))")
check(MacMediaNames.fitsOMT(host: String(repeating: "h", count: 46)) && !MacMediaNames.fitsOMT(host: String(repeating: "h", count: 47)), "a computer name so long that OMT has no room")
do {
    var b = MacMediaBook(); let id = UUID(); var h = MacMediaHere(client: UUID(), name: "Sub"); h.caps = MacMediaCaps(omtIn: false, omtOut: false, ndi: true); h.cameras = [id]
    _ = b.hear(h, now: 0)
    let s = b.streams(mac: "Main", cameras: [MacCamera(id: id, number: 1, name: "udp://127.0.0.1:5000/…")], caps: h.caps, used: [])
    check(s.first?.name == "Main udp 127.0.0.1 5000 …", "the stream's network name: \(s.first?.name ?? "none")")
}
func json<T: Encodable>(_ v: T) -> Data { try! JSONEncoder().encode(v) }
let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory()).appendingPathComponent("work-\(getpid())")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let both = MacMediaCaps(omtIn: true, omtOut: true, ndi: true), onlyNDI = MacMediaCaps(ndi: true), nothing = MacMediaCaps()
let c1 = MacCamera(id: UUID(), number: 1, name: "CAM 1"), c2 = MacCamera(id: UUID(), number: 2, name: "CAM 2"), c3 = MacCamera(id: UUID(), number: 3, name: "CAM 1")
let a = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, b = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
func here(_ id: UUID, _ cams: [UUID] = [], caps: MacMediaCaps = both, picture: Bool = false, q: MacMediaQuality = .normal, clips: Bool = false, decks: [MacStream] = []) -> MacMediaHere {
    MacMediaHere(client: id, name: id == a ? "Replay Mac" : "Sub 2", caps: caps, quality: q, cameras: cams, picture: picture, decks: decks, host: "sub", clips: clips)
}

// MARK: the way
check(MacMediaCaps.via(from: both, to: both, .auto) == .omt, "OMT first")
check(MacMediaCaps.via(from: both, to: onlyNDI, .auto) == .ndi && MacMediaCaps.via(from: onlyNDI, to: both, .auto) == .ndi, "NDI when one has no OMT")
check(MacMediaCaps.via(from: both, to: nothing, .auto) == nil && MacMediaCaps.via(from: both, to: onlyNDI, .omt) == nil, "none")
check(MacMediaCaps.via(from: both, to: both, .ndi) == .ndi, "NDI chosen")
check(MacMediaQuality.normal.megabits(.omt, height: 1080, fps: 60) == 200 && MacMediaQuality.high.megabits(.omt, height: 1080, fps: 30) == 130
    && MacMediaQuality.low.megabits(.omt, height: 720, fps: 60) == 45 && MacMediaQuality.normal.megabits(.omt, height: 1080, fps: .nan) == 0, "Mbps")

// MARK: only what was ticked
var book = MacMediaBook()
func send(_ caps: MacMediaCaps = both, _ cams: [MacCamera] = [c1, c2, c3]) -> [MacStream] { book.streams(mac: "Gym (Mac)", cameras: cams, caps: caps, used: []) }
check(send().isEmpty, "nobody: nothing")
book.hear(here(a), now: 0)
check(send().isEmpty, "connected, nothing ticked: nothing")
book.hear(here(a, [c1.id]), now: 1)
check(send().count == 1 && send()[0].name.hasPrefix("Gym Mac CAM 1 ") && send()[0].via == .omt && send()[0].cameraID == c1.id, "one ticked: one, signed: another camera has the name too, \(send())")
book.hear(here(a, [c1.id, c3.id]), now: 2)
let twins = send().map(\.name); check(Set(twins).count == 2 && twins.allSatisfy { $0.hasPrefix("Gym Mac CAM 1 ") }, "the same input name twice: two names")
check(send(nothing).isEmpty, "no way: nothing")
check(send(both, [c2]).isEmpty, "a camera that is gone is not sent")
book.hear(here(a, [c3.id]), now: 3)
check(send().map(\.name) == [twins[1]], "unticked stops, the other keeps its name")
book.hear(here(a, [c1.id]), now: 4)
check(send().map(\.name) == [twins[0]], "ticked again: the same name")
book.hear(here(b, [c1.id, UUID()], q: .high), now: 4)
check(send().count == 1 && send()[0].quality == .normal, "a second Mac with another quality: what runs is not restarted; an unknown id is nothing")
do {
    var k = MacMediaBook(); func q() -> [MacMediaQuality] { k.streams(mac: "M", cameras: [c1], caps: both, used: []).map(\.quality) }
    k.hear(here(a, [c1.id], q: .high), now: 0); check(q() == [.high], "the quality asked for")
    k.hear(here(b, [c1.id]), now: 0); check(q() == [.high], "another Mac joins"); k.hear(here(b, []), now: 1); check(q() == [.high], "and leaves")
    k.hear(here(b, [c1.id]), now: 2); _ = q(); k.hear(here(a, []), now: 3); check(q() == [.high], "the first one leaves: it goes on")
    k.hear(here(b, [c1.id], q: .low), now: 4); check(q() == [.low], "the only one asks for another")
    k.hear(here(b, [c1.id], caps: onlyNDI, q: .high), now: 5); check(q() == [.normal], "NDI has one")
}
book.hear(here(b, [c1.id], caps: onlyNDI), now: 4)
check(Set(send().map(\.via)) == [.omt, .ndi] && Set(send().map(\.name)).count == 1, "each its own way")
var ways = MacMediaBook(), mixed = here(a, [c1.id, c3.id]); mixed.vias = [c3.id.uuidString: .ndi, UUID().uuidString: .ndi]
mixed = MacMediaHere.read(try! JSONEncoder().encode(mixed))!
ways.hear(mixed, now: 0)
check(mixed.vias?.count == 1 && ways.streams(mac: "Gym", cameras: [c1, c3], caps: both, used: []).map(\.via) == [.omt, .ndi], "one camera by OMT, the other by NDI")
var used = MacMediaBook(); used.hear(here(a, [c1.id]), now: 0)
check(used.streams(mac: "Gym Mac", cameras: [c1], caps: both, used: ["Gym Mac CAM 1"]).map(\.name) == [twins[0]], "never the name of the operator's own output")

// MARK: leaving and coming back
book = MacMediaBook()
book.hear(here(a, [c1.id], picture: true), now: 100)
check(book.expire(now: 109.9).isEmpty && send().count == 2, "9.9 s: still sent")
check(book.expire(now: 110) == [a] && send().isEmpty && book.isEmpty, "10 s: all stops")
book.hear(here(a, [c1.id], picture: true), now: 130)
check(send().map(\.key) == [MacStream.picture, MacStream.camera(c1.id)] && send()[0].name == "Gym Mac Replay", "back: the same again")

// MARK: the Video Cue player a sub Mac's window shows
var cueBook = MacMediaBook()
func wants(_ id: UUID, _ n: Int?, _ caps: MacMediaCaps = both) -> MacMediaHere { var h = here(id, caps: caps, q: .high); h.cue = n; return MacMediaHere.read(json(h))! }
func cues(_ there: Set<Int> = [1, 2], _ caps: MacMediaCaps = both) -> [MacStream] { cueBook.streams(mac: "Gym", cameras: [c1], caps: caps, used: [], cues: there) }
cueBook.hear(wants(a, nil), now: 0)
check(cues().isEmpty, "window closed: no cue picture")
cueBook.hear(wants(a, 2), now: 0)
check(cues().map(\.name) == ["Gym Video Cue 2"] && cues()[0].cuePlayer == 2 && cues()[0].cameraID == nil && cues()[0].quality == .low, "the shown player, low quality: \(cues())")
check(cues([1]).isEmpty && cues([1, 2], nothing).isEmpty, "a player without input, or no way: nothing")
cueBook.hear(wants(b, 2), now: 0)
check(cues().count == 1, "two Macs, the same player: one stream")
cueBook.hear(wants(b, 1), now: 0)
check(Set(cues().compactMap(\.cuePlayer)) == [1, 2], "two players: two")
cueBook.hear(wants(b, 99), now: 0); check(cues().compactMap(\.cuePlayer) == [2], "an unknown player is ignored")
cueBook.hear(wants(b, nil), now: 4)
check(cueBook.expire(now: 4.9).isEmpty && cues().count == 1, "4.9 s: still sent")
check(cueBook.expire(now: 5).isEmpty && cues().isEmpty && cueBook.clients.count == 2, "5 s without a word: the cue picture stops, the Mac is still here")
cueBook.hear(wants(a, 2), now: 6)
check(cues().map(\.name) == ["Gym Video Cue 2"], "back: the same name")
var older = try! JSONSerialization.jsonObject(with: json(wants(a, 2))) as! [String: Any]; older["cue"] = nil
check(MacMediaHere.read(try! JSONSerialization.data(withJSONObject: older)) != nil, "a Mac that does not know the field")
func size(_ w: Int, _ h: Int, _ n: Int, _ d: Int) -> [Int] { let f = MacStream.cueFormat(width: w, height: h, num: n, den: d); return [f.width, f.height, f.num, f.den] }
check(size(1920, 1080, 60000, 1001) == [1280, 720, 60000, 2002] && size(3840, 2160, 50, 1) == [1280, 720, 50, 2] && size(1280, 720, 30, 1) == [1280, 720, 30, 1]
    && size(1080, 1920, 25, 1) == [404, 720, 25, 1] && size(720, 480, 120, 1) == [720, 480, 120, 4], "small, its own shape, at most 30 a second")

// MARK: ticked on the main Mac
book.ask(c1.id, a, false)
check(!send().contains { $0.cameraID == c1.id }, "unticked there: stops at once")
book.hear(here(a, [c1.id]), now: 131)
check(send().isEmpty && book.clients[a]?.asked == [c1.id: false], "the sub Mac's old list does not bring it back")
book.hear(here(a, []), now: 132)
check(book.clients[a]?.asked.isEmpty == true, "agreed")
book.ask(c2.id, a, true)
check(send().isEmpty, "ticked there: sent once the sub Mac has it in its list")
book.hear(here(a, [c2.id]), now: 133)
check(send().count == 1 && book.clients[a]?.asked.isEmpty == true, "then it is")
for k in 0..<20 { book.hear(here(UUID(), [c1.id]), now: 133 + Double(k) / 100) }
check(book.clients.count == MacMediaBook.most, "not more Macs than 8")

// MARK: one transfer at a time
book = MacMediaBook()
book.hear(here(b, clips: true), now: 0); check(book.turn == b, "turn")
book.hear(here(a, clips: true), now: 0); check(book.turn == b, "keeps its turn")
book.hear(here(b), now: 1); check(book.turn == a, "then the other")
book.hear(here(b, clips: true), now: 5); _ = book.expire(now: 11); check(book.turn == b, "a Mac that left gives its turn away")

// MARK: bad news from the network
check(MacMediaHere.read(Data("x".utf8)) == nil && MacMediaHere.read(json(here(a, (0..<40).map { _ in UUID() }))) == nil, "too much, or nonsense")
check(MacMediaHere.read(json(here(a, [c1.id, c1.id])))?.cameras == [c1.id], "twice is once")
let deck0 = MacStream(key: MacStream.deck(0), name: "Sub (x) Replay A\n", via: .omt, quality: .normal)
check(MacMediaHere.read(json(here(a, decks: [deck0])))?.decks[0].name == "Sub x Replay A", "clean names")
check(MacMediaHere.read(json(here(a, decks: [deck0, deck0]))) == nil && MacMediaHere.read(json(here(a, decks: [MacStream(key: "deck:7", name: "x", via: .omt, quality: .low)]))) == nil, "decks are A and B")

// MARK: what comes back, once
book = MacMediaBook()
let da = MacStream(key: MacStream.deck(0), name: "Sub Replay A", via: .omt, quality: .normal), db = MacStream(key: MacStream.deck(1), name: "Sub Replay B", via: .omt, quality: .normal)
book.hear(here(a, decks: [da, db]), now: 0)
check(book.returns(caps: both).map(\.input) == ["Sub Replay A", "Sub Replay B"] && book.returns(caps: onlyNDI).isEmpty, "two inputs")
var once = MacInputBook()
check(once.wants(da, sources: []), "new"); once.added(da)
check(!once.wants(da, sources: ["SUB (Sub Replay A)"]) && !once.wants(da, sources: []), "not again after a reconnect, not again when deleted")
once.forget(da.key); check(once.wants(da, sources: []), "turned off and on: again")
once = MacInputBook(); once.sent([da.key: a], here: [a]); once.added(da)
once.sent([:], here: []); once.sent([da.key: a], here: [a])
check(!once.wants(da, sources: []), "deleted, and the connection was lost for more than 10 s: stays deleted")
once.sent([:], here: [a]); once.sent([da.key: a], here: [a]); check(once.wants(da, sources: []), "that Mac stopped and started sending: again")
once.added(da); once.newProject(); check(once.wants(da, sources: []) && !once.wants(da, sources: ["SUB (Sub Replay A)"]), "a new project gets it, one that has it does not")
var saved = MacInputBook(); check(!saved.wants(da, sources: ["X (Other)", "SUB (Sub Replay A)"]), "from the project: already there")

// MARK: names
check(MacMediaNames.source(["A (x)", "GYM-MAC (Gym CAM 1)"], name: "Gym CAM 1", host: "gym-mac.local") == "GYM-MAC (Gym CAM 1)", "found")
check(MacMediaNames.source(["ONE (Mac Replay)", "TWO.LOCAL (Mac Replay)", "GYM (Mac Replay)"], name: "Mac Replay", host: "gym.lan") == "GYM (Mac Replay)", "two with the same name: by host")
check(MacMediaNames.source(["ONE (R)", "TWO (R)"], name: "R", host: "gym") == nil, "not clear: none")
for (s, w) in [("../../etc/passwd", "etc-passwd"), (".hidden", "hidden"), ("a/b:c", "a-b-c"), ("", "X"), ("...", "X"), ("  3쿼터 3점슛 ", "3쿼터 3점슛"), ("a\u{202E}b\0c", "abc")] {
    let f = MacMediaNames.file(s, or: "X")
    check(!f.contains("/") && !f.hasPrefix(".") && !f.isEmpty && !f.contains("\0"), "safe: \(f)")
    if s != "../../etc/passwd" { check(f == w, "\(s) → \(f)") }
}
check(MacMediaNames.file(String(repeating: "가", count: 500), or: "X").utf8.count <= 180, "not too long")
check(MacMediaNames.day("2026-12-31") != nil && MacMediaNames.day("../../../..") == nil && MacMediaNames.day("2026-12-3/") == nil && MacMediaNames.day("٢٠٢٦-12-31") == nil, "days")
check(MacMediaNames.clipFile(number: 4, camera: 1, title: "3쿼터 / 3점슛", clock: "05:41:47:10") == "0004 CAM2 3쿼터 - 3점슛 05.41.47.mov", MacMediaNames.clipFile(number: 4, camera: 1, title: "3쿼터 / 3점슛", clock: "05:41:47:10"))
check(MacMediaNames.clipFile(number: 4, camera: 1, title: "", clock: "--:--:--:--") == "0004 CAM2.mov" && MacMediaNames.clipFile(number: 4, camera: 1, title: "", clock: "05:41:47:10", copy: 1) == "0004 CAM2 05.41.47 2.mov", "no clock")

// MARK: clips
func clip(_ n: Int, at: Double = 0) -> MacClip { MacClip(id: UUID(), number: n, seconds: 9, at: at, day: "2026-12-31") }
func news(_ f: (inout MacClip) -> Void) -> MacClipNews? { var c = clip(1); c.file = "x.mov"; f(&c); return MacClip.read(json(MacClipNews(client: a, clip: c))) }
check(news { _ in } != nil, "a clip")
check(news { $0.camera = 9 } == nil && news { $0.day = "/etc" } == nil && news { $0.seconds = -1 } == nil && news { $0.bytes = -5 } == nil && news { $0.picture = Data(count: 200_000) } == nil && news { $0.file = "a.command" } == nil, "refused")
check(news { $0.file = "../../x.mov"; $0.progress = 7 }.map { !$0.clip.file.contains("/") && $0.clip.progress == 1 } == true, "made safe")

var q = MacClipQueue()
let k1 = clip(1), k2 = clip(2)
q.add(k1); q.add(k2); q.add(k1)
check(q.clips.count == 2 && q.toMake() == k1.id && q.toSend(up: true, turn: true) == nil, "first the file")
q.change(k1.id) { $0.step = .making }; check(q.toMake() == nil, "one at a time")
q.made(k1.id, file: "1.mov", bytes: 10)
check(q.toMake() == k2.id && q.toSend(up: false, turn: true) == nil && q.toSend(up: true, turn: false) == nil && q.toSend(up: true, turn: true) == k1.id, "sent when connected and on turn")
q.change(k1.id) { $0.step = .sending }; q.made(k2.id, file: "2.mov", bytes: 10)
check(q.toSend(up: true, turn: true) == nil && q.waits, "one transfer")
q.change(k1.id) { $0.step = .done }; check(q.toSend(up: true, turn: true) == k2.id, "next")
q.fail(k2.id, .space); check(!q.waits && q[k2.id]?.why == .space, "failed")
check(q.again(from: [k2.id.uuidString: 1]) == [k2.id] && q[k2.id]?.step == .waiting && q[k2.id]?.file == "" && q.again(from: [k2.id.uuidString: 1]).isEmpty, "again, once per press")
q.newMain(); q.fail(k2.id, .send); check(q.again(from: [k2.id.uuidString: 1]) == [k2.id], "a main Mac that was restarted counts from the start")
q.change(k2.id) { $0.step = .done }; q.newMain()
check(q.again(from: [k2.id.uuidString: 1], have: [k2.id]).isEmpty && q[k2.id]?.step == .done, "only the connection was lost: a clip that is there is not sent again")
check(q.again(from: [k2.id.uuidString: 2]) == [k2.id], "pressed once more: it is")
let cut = MacClipQueue.Cut(inFrame: 10, outFrame: 90, camera: 0), later = MacClipQueue.Cut(inFrame: 10, outFrame: 95, camera: 0), angle = MacClipQueue.Cut(inFrame: 10, outFrame: 90, camera: 1)
q.making(k2.id, cut); check(q.outdated([k2.id: later]).isEmpty, "not sent yet")
q.change(k2.id) { $0.step = .done }
check(q.outdated([k2.id: cut]).isEmpty && q.outdated([:]).isEmpty && q.outdated([k2.id: later]) == [k2.id] && q.outdated([k2.id: angle]) == [k2.id], "another OUT or angle after it was sent")
let copies = q[k2.id]?.copy ?? 0; q.again(k2.id); check(q[k2.id]?.copy == copies + 1 && q.outdated([k2.id: later]).isEmpty, "sent anew: a new copy")

var q2 = MacClipQueue(); let o1 = clip(1), o2 = clip(2), o3 = clip(3)
for (c, s) in [(o1, MacClip.Step.done), (o2, .sending), (o3, .waiting)] { q2.add(c); q2.made(c.id, file: "x.mov", bytes: 1); q2.change(c.id) { $0.step = s } }
q2.otherMain(); check(q2.clips.map(\.id) == [o2.id, o3.id] && q2.toSend(up: true, turn: true) == o2.id && q2[o2.id]?.file == "x.mov", "another main Mac gets only what was not sent")

var shelf = MacClipShelf()
var s1 = clip(4, at: 50); s1.picture = Data([1])
shelf.take(s1, client: a, mac: "Replay Mac")
check(shelf[s1.id]?.shown == .announced && !shelf.accepts(s1.id, bytes: 100), "first the list, no file that was not announced")
s1.picture = nil; s1.step = .sending; s1.file = "4.mov"; s1.bytes = 100; s1.progress = 0.6
shelf.take(s1, client: a, mac: "Replay Mac")
check(shelf[s1.id]?.shown == .coming(0.6) && shelf[s1.id]?.clip.picture == Data([1]) && shelf.accepts(s1.id, bytes: 100) && !shelf.accepts(s1.id, bytes: 99) && !shelf.accepts(UUID(), bytes: 100), "coming")
shelf.connected([]); check(shelf[s1.id]?.shown == .lost, "lost")
shelf.connected([a]); check(shelf[s1.id]?.shown == .coming(0.6), "goes on")
check(shelf.coming(file: "4.mov", bytes: 100) == s1.id && shelf.coming(file: "4 2.mov", bytes: 100) == s1.id && shelf.coming(file: "4.mov", bytes: 7) == nil, "which clip a file is")
var foreign = s1; foreign.name = "x"; shelf.take(foreign, client: b, mac: "Sub 2"); check(shelf[s1.id]?.clip.name == "", "only its own Mac changes a clip")
shelf.arrived(s1.id, path: "/tmp/4.mov")
check(shelf[s1.id]?.shown == .ready && !shelf.accepts(s1.id, bytes: 100) && shelf.have() == [s1.id], "ready, and not again")
s1.name = "Goal"; s1.step = .waiting; s1.file = ""; shelf.take(s1, client: a, mac: "Replay Mac"); shelf.connected([])
check(shelf[s1.id]?.shown == .ready && shelf[s1.id]?.clip.name == "Goal", "stays playable, a new name comes")
var s1b = s1; s1b.copy = 1; s1b.outText = "new"; shelf.take(s1b, client: a, mac: "Replay Mac")
check(shelf[s1.id]?.shown == .ready && shelf[s1.id]?.path == "/tmp/4.mov" && shelf[s1.id]?.clip.outText != "new", "sent anew: the earlier file stays")
s1b.step = .sending; s1b.file = "4 2.mov"; s1b.bytes = 120; shelf.take(s1b, client: a, mac: "Replay Mac")
check(shelf.coming(file: "4 2.mov", bytes: 120) == s1.id && !shelf.accepts(s1.id, bytes: 100) && shelf[s1.id]?.shown == .ready, "the new one is taken")
var gone = shelf; gone.onlyComing([], client: a); check(gone[s1.id]?.shown == .ready && gone[s1.id]?.wanted == nil, "it does not come any more: the earlier one stays")
shelf.arrived(s1.id, path: "/tmp/4 2.mov")
check(shelf[s1.id]?.path == "/tmp/4 2.mov" && shelf[s1.id]?.clip.outText == "new" && !shelf.accepts(s1.id, bytes: 120), "and takes its place")
s1b.step = .done; shelf.take(s1b, client: a, mac: "Replay Mac"); check(shelf[s1.id]?.wanted == nil, "once")
let s2 = clip(5, at: 60), s3 = clip(6, at: 70); shelf.take(s2, client: a, mac: "r"); shelf.take(s3, client: a, mac: "r")
shelf.onlyComing([s3.id], client: a)
check(shelf[s2.id]?.shown == .failed(.gone) && shelf[s1.id]?.shown == .ready && shelf[s3.id]?.shown == .announced, "what that Mac no longer has")
shelf.askAgain(s2.id); check(shelf.again[s2.id] == 1 && shelf[s2.id]?.shown == .announced, "again")
shelf.hide(s2.id); shelf.take(s2, client: a, mac: "r"); check(shelf[s2.id] == nil, "off the list stays off")

let rows = MacClipMerge.rows([("own3", 65.0), ("own2", nil), ("own1", 40.0)], [("s50", 50.0), ("s70", 70.0), ("s10", 10.0)]).map { r -> String in switch r { case .own(let x): return x; case .sub(let x): return x } }
check(rows == ["s70", "own3", "own2", "s50", "own1", "s10"], "\(rows)")

// MARK: looking for files
var looks = MacClipLooks(); let l1 = UUID()
check((0..<100).allSatisfy { _ in looks.next(l1, free: false, folder: true) == .later }, "busy")
check(looks.ids == [l1], "the disk was busy: looked for later")
check((0..<5).allSatisfy { _ in looks.next(l1, free: true, folder: false) == .later } && looks.next(l1, free: true, folder: true) == .look, "the folder is not known yet: later")
for _ in 0..<14 { _ = looks.next(l1, free: true, folder: true) }
check(looks.next(l1, free: true, folder: true) == .giveUp && looks.ids.isEmpty, "20 times")

// MARK: the shared folder
check(MacShared.candidates(theirs: "/Volumes/Show/Game", mine: "", volumes: ["Show-1", "Other", "Macintosh HD"]) == ["/Volumes/Show/Game", "/Volumes/Show-1/Game"], "a second mount")
check(MacShared.candidates(theirs: "/Volumes/Show-1", mine: "/Users/x/S", volumes: ["Show"]) == ["/Users/x/S", "/Volumes/Show-1", "/Volumes/Show"], "chosen first")
check(MacShared.candidates(theirs: "/Volumes/../etc", mine: "", volumes: []).isEmpty && MacShared.candidates(theirs: "x", mine: "", volumes: []).isEmpty, "no way out")
let fa = out.appendingPathComponent("A").path, fb = out.appendingPathComponent("B").path, mark = UUID()
for f in [fa, fb] { try? FileManager.default.createDirectory(atPath: f, withIntermediateDirectories: true) }
check(MacShared.putMarker(mark, in: fa) && MacShared.sees(mark, in: fa) && !MacShared.sees(mark, in: fb) && !MacShared.sees(UUID(), in: fa), "the marker")
try? Data("no".utf8).write(to: URL(fileURLWithPath: fb + "/" + MacShared.marker(mark))); check(!MacShared.sees(mark, in: fb), "the right marker")
MacShared.takeMarker(mark, in: fa); check(!MacShared.sees(mark, in: fa), "taken away")
check(!MacShared.putMarker(mark, in: out.path + "/none"), "no folder")

let src = out.appendingPathComponent("clip.mov"), bytes = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
try! bytes.write(to: src)
let worker = MacShareWorker()
func onWorker<T>(_ f: @escaping () -> T) -> T? { var r: T?; let d = DispatchSemaphore(value: 0); guard worker.run({ r = f(); d.signal() }) else { return nil }; d.wait(); while worker.busy { usleep(500) }; return r }
var steps = 0
check((try? onWorker { worker.copy(src.path, to: fa + "/day", name: "1.mov", reserve: 0) { _ in steps += 1 } }?.get()) == "1.mov" && steps == 3, "copied")
check((try? onWorker { worker.copy(src.path, to: fa + "/day", name: "1.mov", reserve: 0) { _ in } }?.get()) == "1 2.mov", "never over another file")
check((try? Data(contentsOf: URL(fileURLWithPath: fa + "/day/1 2.mov"))) == bytes, "the same bytes")
if case .failure(.space)? = onWorker({ worker.copy(src.path, to: fa + "/day", name: "2.mov", reserve: 1 << 60) { _ in } }) { check(true, "") } else { check(false, "reserve") }
check((try? FileManager.default.contentsOfDirectory(atPath: fa + "/day"))?.sorted() == ["1 2.mov", "1.mov"], "nothing half is left")
let hang = DispatchSemaphore(value: 0)
check(worker.run { hang.wait() }, "a share that hangs")
let t0 = Date(); check(!worker.run {} && Date().timeIntervalSince(t0) < 0.05, "nobody waits for it"); usleep(120_000); check(worker.stuck(0.1), "and it is noticed"); hang.signal()

// MARK: the clip on its way, with a line that is cut
@MainActor final class Shelf {
    var shelf = MacClipShelf(), expected: UUID?
    init(_ line: LocalCopy, _ folder: URL) {
        line.takeFiles(MacClip.tag, folder: { [unowned self] name, bytes, _ in expected = shelf.coming(file: name, bytes: bytes); return expected == nil ? nil : folder },
                       got: { [unowned self] u, _ in if let id = expected { shelf.arrived(id, path: u.path) } })
    }
}
func spin(_ s: Double, _ until: () -> Bool) { let e = Date().addingTimeInterval(s); while !until(), Date() < e { RunLoop.main.run(until: Date().addingTimeInterval(0.002)) } }
MainActor.assumeIsolated {
    let line = LocalCopy(), main = Shelf(line, URL(fileURLWithPath: fb))
    var c = clip(9); c.file = "9.mov"; c.bytes = Int64(bytes.count); c.step = .sending
    main.shelf.take(c, client: a, mac: "r")
    var ended: [String?] = [], last = 0.0
    line.onPiece = { n in if n == 10 { line.up = false } }
    _ = line.sendFile(src, name: "9.mov", tag: MacClip.tag, to: nil, progress: { last = $0 }, done: { ended.append($0) })
    spin(0.3) { !ended.isEmpty }
    check(ended.isEmpty && last > 0.1 && last < 0.9 && main.shelf[c.id]?.path == nil, "cut: waits at \(last)")
    let before = line.pieces
    line.up = true
    spin(5) { !ended.isEmpty }
    check(ended.count == 1 && ended[0] == nil && main.shelf[c.id]?.shown == .ready && line.pieces - before < 46 - 9, "goes on where it was: \(line.pieces) pieces")
    check((try? Data(contentsOf: URL(fileURLWithPath: fb + "/9.mov"))) == bytes, "whole")
    _ = line.sendFile(src, name: "x.mov", tag: MacClip.tag, to: nil, progress: { _ in }, done: { ended.append($0) }); spin(1) { ended.count == 2 }
    check(ended.last == "refused", "not announced: refused")
    var d = clip(10); d.file = "10.mov"; d.bytes = c.bytes; d.step = .sending; main.shelf.take(d, client: a, mac: "r"); line.flipByte = true; line.onPiece = nil
    _ = line.sendFile(src, name: "10.mov", tag: MacClip.tag, to: nil, progress: { _ in }, done: { ended.append($0) }); spin(5) { ended.count == 3 }
    check(ended.last == "hash" && main.shelf[d.id]?.path == nil, "damaged: never playable")
    let h = line.sendFile(src, name: "10.mov", tag: MacClip.tag, to: nil, progress: { _ in }, done: { ended.append($0) }); h?.cancel(); spin(0.2) { false }
    check(ended.count == 4 && ended.last == "removed" && !FileManager.default.fileExists(atPath: fb + "/.10.mov.part"), "cancelled: nothing left")
}

// MARK: a clip as it was recorded
/// Key frames like Replay's store has them: Annex B with the parameter sets in every picture, or ProRes.
func record(_ codec: CMVideoCodecType, _ n: Int, w: Int, h: Int) -> [Data] {
    var s: VTCompressionSession?, frames: [Data] = []
    VTCompressionSessionCreate(allocator: nil, width: Int32(w), height: Int32(h), codecType: codec, encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &s)
    guard let s else { return [] }
    VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowTemporalCompression, value: kCFBooleanFalse)
    VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
    for k in 0..<n {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        guard let pb else { continue }
        CVPixelBufferLockBaseAddress(pb, [])
        memset(CVPixelBufferGetBaseAddress(pb)!, Int32(40 + k * 5), CVPixelBufferGetBytesPerRow(pb) * h)
        CVPixelBufferUnlockBaseAddress(pb, [])
        VTCompressionSessionEncodeFrame(s, imageBuffer: pb, presentationTimeStamp: CMTime(value: Int64(k) * 1001, timescale: 60000), duration: .invalid, frameProperties: nil, infoFlagsOut: nil) { st, _, sb in
            guard st == noErr, let sb, let bb = CMSampleBufferGetDataBuffer(sb), let f = CMSampleBufferGetFormatDescription(sb) else { return }
            var raw = Data(count: CMBlockBufferGetDataLength(bb)); let len = raw.count
            raw.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: len, destination: $0.baseAddress!) }
            guard codec == kCMVideoCodecType_H264 || codec == kCMVideoCodecType_HEVC else { frames.append(raw); return }
            var d = Data(), i = 0, total = 1
            while i < total {
                var p: UnsafePointer<UInt8>?, m = 0
                if codec == kCMVideoCodecType_HEVC { CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(f, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &m, parameterSetCountOut: &total, nalUnitHeaderLengthOut: nil) }
                else { CMVideoFormatDescriptionGetH264ParameterSetAtIndex(f, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &m, parameterSetCountOut: &total, nalUnitHeaderLengthOut: nil) }
                if let p { d += [0, 0, 0, 1]; d.append(p, count: m) }
                i += 1
            }
            var at = 0
            while at + 4 <= raw.count {
                let m = raw[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
                d += [0, 0, 0, 1]; d += raw[at + 4..<at + 4 + m]; at += 4 + m
            }
            frames.append(d)
        }
    }
    VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
    return frames
}
func sound(_ frames: Int, at pos: Int64) -> CMSampleBuffer? {
    var d = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
    var f: CMAudioFormatDescription?, b: CMBlockBuffer?, s: CMSampleBuffer?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &d, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &f)
    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: frames * 8, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: frames * 8, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &b)
    CMBlockBufferFillDataBytes(with: 0, blockBuffer: b!, offsetIntoDestination: 0, dataLength: frames * 8)
    CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: b!, formatDescription: f!, sampleCount: frames, presentationTimeStamp: CMTime(value: pos, timescale: 48000), packetDescriptions: nil, sampleBufferOut: &s)
    return s
}
/// Decoded pictures, their times (in frames) and the lengths of both tracks.
func readBack(_ u: URL, _ num: Int = 60000, _ den: Int = 1001) -> (times: [Int], levels: [Int], video: Double, audio: Double) {
    let asset = AVURLAsset(url: u), done = DispatchSemaphore(value: 0)
    var r: (times: [Int], levels: [Int], video: Double, audio: Double) = ([], [], 0, 0)
    Task.detached {
        if let v = try? await asset.loadTracks(withMediaType: .video).first, let rd = try? AVAssetReader(asset: asset) {
            r.video = ((try? await v.load(.timeRange))?.duration.seconds) ?? 0
            if let a = try? await asset.loadTracks(withMediaType: .audio).first { r.audio = ((try? await a.load(.timeRange))?.duration.seconds) ?? 0 }
            let o = AVAssetReaderTrackOutput(track: v, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            rd.add(o); rd.startReading()
            while let s = o.copyNextSampleBuffer() {
                guard let pb = CMSampleBufferGetImageBuffer(s) else { continue }
                CVPixelBufferLockBaseAddress(pb, .readOnly)
                r.levels.append(Int(CVPixelBufferGetBaseAddress(pb)!.load(fromByteOffset: CVPixelBufferGetBytesPerRow(pb) * 20 + 80, as: UInt8.self)))
                CVPixelBufferUnlockBaseAddress(pb, .readOnly)
                r.times.append(Int((CMSampleBufferGetPresentationTimeStamp(s).seconds * Double(num) / Double(den)).rounded()))
            }
        }
        done.signal()
    }
    done.wait()
    return r
}
for (name, codec, kind) in [("H.264", kCMVideoCodecType_H264, ReplayCopyMovie.Kind(0)), ("HEVC", kCMVideoCodecType_HEVC, .init(2)), ("ProRes Proxy", kCMVideoCodecType_AppleProRes422Proxy, .init(1)), ("ProRes LT", kCMVideoCodecType_AppleProRes422LT, .init(3))] {
    let n = 30, f = record(codec, n, w: 640, h: 360)
    check(f.count == n, "\(name): \(f.count) recorded")
    let u = out.appendingPathComponent("\(name).mov"), m = ReplayCopyMovie(url: u, kind: kind, width: 640, height: 360, fpsNum: 60000, fpsDen: 1001)
    var pos: Int64 = 0, ok = true
    for (k, d) in f.enumerated() where k != 12 {        // one picture is missing in the recording
        let want = Int64((Double(k + 1) * 800.8).rounded()), s = sound(Int(want - pos), at: pos); pos = want
        ok = ok && d.withUnsafeBytes { m.add($0.bindMemory(to: UInt8.self), index: Int64(k), sound: s) }
    }
    check(ok && m.finish(length: Int64(n)), "\(name): written (\(m.problem))")
    let r = readBack(u)
    check(r.times == (0..<n).filter { $0 != 12 }, "\(name): every picture at its time \(r.times)")
    check(zip(r.times, r.levels).allSatisfy { abs($0.1 - (40 + $0.0 * 5)) <= 4 }, "\(name): the right pictures \(r.levels)")
    check(abs(r.video - 0.5005) < 0.002 && abs(r.audio - 0.5005) < 0.002, "\(name): \(r.video) s, sound \(r.audio) s")
    print("  \(name): \(r.times.count) pictures, picture \(r.video) s, sound \(r.audio) s")
}
let LONG = Double(ProcessInfo.processInfo.environment["LONG"] ?? "6")!
// clips as long as real ones: picture and sound must not wait for each other
for (name, codec, kind, num, den, spf) in [("H.264 29.97", kCMVideoCodecType_H264, ReplayCopyMovie.Kind(0), 30000, 1001, 1601.6), ("HEVC 59.94", kCMVideoCodecType_HEVC, .init(2), 60000, 1001, 800.8),
                                           ("ProRes 25", kCMVideoCodecType_AppleProRes422Proxy, .init(1), 25, 1, 1920.0)] {
    let n = Int(LONG * Double(num) / Double(den)), f = record(codec, n, w: 640, h: 360), from = Date()
    let u = out.appendingPathComponent("long \(name).mov"), m = ReplayCopyMovie(url: u, kind: kind, width: 640, height: 360, fpsNum: num, fpsDen: den)
    var pos: Int64 = 0, ok = true
    for (k, d) in f.enumerated() where ok {
        let want = Int64((Double(k + 1) * spf).rounded()), s = sound(Int(want - pos), at: pos); pos = want
        ok = d.withUnsafeBytes { m.add($0.bindMemory(to: UInt8.self), index: Int64(k), sound: s) }
        if !ok { print("  \(name): stands at picture \(k)") }
    }
    let took = { Date().timeIntervalSince(from) }
    check(ok && m.finish(length: Int64(n)) && took() < 5, "\(name): 6 s written in \(took()) s (\(m.problem))")
    let r = readBack(u, num, den)
    print("  \(name): \(r.times.count) of \(n) pictures, picture \(r.video) s, sound \(r.audio) s, most in hand \(m.mostWaiting)")
    check(r.times.count == n && r.times == Array(0..<n) && abs(r.video - r.audio) < 0.03, "\(name): every picture, sound as long")
}
let junk = ReplayCopyMovie(url: out.appendingPathComponent("junk.mov"), kind: .hevc, width: 640, height: 360, fpsNum: 60, fpsDen: 1)
check([UInt8](repeating: 7, count: 500).withUnsafeBufferPointer { !junk.add($0, index: 0, sound: nil) } && !junk.finish(length: 1), "something else: refused, then the ordinary export")
if let v = MacLinkSpeed.megabits(interface: "lo0") { print("  lo0 \(v) Mbps") }
check(MacLinkSpeed.megabits(interface: "nope9") == nil, "no such connection")

try? FileManager.default.removeItem(at: out)
print(bad == 0 ? "macmedia: \(count) checks PASS" : "macmedia: \(bad) of \(count) FAILED")
exit(bad == 0 ? 0 : 1)
