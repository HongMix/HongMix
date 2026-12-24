// Standalone check of the teleprompter's script and playback state (bash tests/prompter/run.sh).
import Foundation
import CoreGraphics

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }
func near(_ a: Double, _ b: Double, _ eps: Double = 0.01) -> Bool { abs(a - b) < eps }

// A script: three named blocks; 10-character words keep the numbers easy (100 words = 1000 characters)
let w10 = "abcdefghi "                       // one word of 10 characters (with its space)
var script = PrompterScript(blocks: [
    PrompterBlock(name: "Opening", text: String(repeating: w10, count: 10)),    // 100 chars
    PrompterBlock(name: "Intro gast", text: String(repeating: w10, count: 20)), // 200 chars
    PrompterBlock(name: "Afsluiting", text: String(repeating: w10, count: 5)),  // 50 chars
])
let A = script.blocks[0].id, B = script.blocks[1].id, C = script.blocks[2].id
check(script.totalChars == 350 && near(script.charsPerWord, 10), "350 characters, 10 per word")

// Speed in words per minute: 60 wpm = one word (10 characters) a second
var p = PrompterPlayback(script: script)
check(p.pos(script, at: 0) == PrompterPos(block: A, char: 0) && !p.playing, "a new script: at the start, paused")
p.wpm = 60
p.play(at: 100)
check(near(p.pos(script, at: 105).char, 50) && p.pos(script, at: 105).block == A, "playing: 5 s = 5 words")
check(p.pos(script, at: 112) == PrompterPos(block: B, char: 20), "it runs on into the next block")
p.pause(script, at: 112)
check(!p.playing && p.pos(script, at: 999) == PrompterPos(block: B, char: 20), "paused: stands still")
p.play(at: 200)
check(near(p.pos(script, at: 201).char, 30), "Start resumes where it paused")
p.setWPM(120, script, at: 201)
check(near(p.pos(script, at: 202).char, 50), "faster: from where it is, no jump")
check(p.pos(script, at: 10_000) == PrompterPos(block: C, char: 50), "the end: it stays on the last character")

// Jumps: next / previous block, a block by id, one line back (characters given by the layout)
p.pause(script, at: 300)
p.jump(to: C, script, at: 300)
check(p.pos(script, at: 300) == PrompterPos(block: C, char: 0), "jump to a block")
p.previousBlock(script, at: 300)
check(p.pos(script, at: 300) == PrompterPos(block: B, char: 0), "previous block")
p.nextBlock(script, at: 300); p.nextBlock(script, at: 300)
check(p.pos(script, at: 300) == PrompterPos(block: C, char: 0), "next block stops at the last")
p.back(chars: 30, script, at: 300)
check(p.pos(script, at: 300) == PrompterPos(block: B, char: 170), "one line back crosses into the block before")
p.scroll(by: -10_000, script, at: 300)
check(p.pos(script, at: 300) == PrompterPos(block: A, char: 0), "scrolling up stops at the start")

// Black: hides the outputs, pauses; off again: still paused at the same place
p.setWPM(60, script, at: 400); p.jump(to: B, script, at: 400); p.play(at: 400)
p.setBlack(true, script, at: 402)
check(p.black && !p.playing && p.pos(script, at: 500) == PrompterPos(block: B, char: 20), "black pauses at its place")
p.setBlack(false, script, at: 600)
check(!p.black && !p.playing && p.pos(script, at: 700) == PrompterPos(block: B, char: 20), "black off: paused where it was")

// Edits: a later block changes, the reading line stays; the current block changes before / after the line
p.jump(to: B, script, at: 800); p.scroll(by: 40, script, at: 800)          // B:40
var edited = script.replacing(C, text: "Nieuwe afsluiting, korter.")
p.apply(from: script, to: edited, at: 800)
check(p.pos(edited, at: 800) == PrompterPos(block: B, char: 40), "a later block edited: the reading line stays")
script = edited
edited = script.replacing(B, text: String(repeating: w10, count: 20) + "extra words at the end")
p.apply(from: script, to: edited, at: 800)
check(p.pos(edited, at: 800) == PrompterPos(block: B, char: 40), "added after the reading line: no change")
script = edited
edited = script.replacing(B, text: "NEW " + script.blocks[1].text)
p.apply(from: script, to: edited, at: 800)
check(p.pos(edited, at: 800) == PrompterPos(block: B, char: 44), "added before the line in the same block: same words stay on the line")
script = edited
edited = PrompterScript(blocks: script.blocks.filter { $0.id != B })
p.apply(from: script, to: edited, at: 800)
check(p.pos(edited, at: 800).block == C && p.pos(edited, at: 800).char == 0, "the block being read is deleted: the next block's start")
script = edited
// playing while an edit lands: no jump (re-anchored at the edit)
p.wpm = 60; p.jump(to: A, script, at: 900); p.play(at: 900)
edited = script.replacing(C, text: String(repeating: "a ", count: 500))   // changes the average word length
let reached = p.pos(script, at: 905)
check(reached.block == A && reached.char > 30, "it was playing (\(reached.char))")
p.apply(from: script, to: edited, at: 905)
check(p.pos(edited, at: 905) == reached, "an edit while playing keeps the place it had reached")

// The state sent to views: a place in the text (block + character), never pixels
let wire = p.wire(edited, version: 7, now: 905)
check(wire.v == 7 && wire.b == A.uuidString && near(wire.c, reached.char) && wire.p && !wire.k, "wire: version, block, character, playing, black")
check(near(wire.cps, 60.0 / 60.0 * edited.charsPerWord), "wire: characters per second so views move on their own")

// Saved with the production: opens paused at the start of its first block
var doc = PrompterDoc(script: script, wpm: 150)
doc.profiles = [PrompterProfile(name: "Glas", mirrorH: true)]
let back = try! JSONDecoder().decode(PrompterDoc.self, from: JSONEncoder().encode(doc))
check(back.script == script && back.wpm == 150 && back.profiles.first?.mirrorH == true, "script, speed and profiles saved")
check(try! JSONDecoder().decode(PrompterDoc.self, from: Data("{}".utf8)).profiles.count == 2, "a production without prompter: Glass and Control profiles")
check(PrompterProfile(name: "x").fg == "#FFFFFF" && PrompterProfile(name: "x").bg == "#000000", "white on black")

// Pairing: one controller at a time, a PIN, wrong PINs slow down, the operator takes over
var pair = PrompterPairing(pin: "123456")
check(pair.pair(pin: "000000", now: 0) == nil, "wrong PIN: no session")
let s1 = pair.pair(pin: "123456", now: 1)
check(s1 != nil && pair.allows(s1), "right PIN: a session that may control")
check(!pair.allows(nil) && !pair.allows("guess"), "no / wrong session: may not control")
check(pair.pin != "123456" && pair.pair(pin: "123456", now: 2) == nil, "a used PIN is gone: nobody takes over with the PIN that was shown")
let s2 = pair.pair(pin: pair.pin, now: 3)
check(s2 != nil && pair.allows(s2) && !pair.allows(s1), "a second controller (with the new PIN) replaces the first (one at a time)")
pair.takeOver()
check(!pair.allows(s2) && pair.pin != "123456" && pair.pin.count == 8 && pair.pin.allSatisfy(\.isNumber), "the operator takes over: session gone, new PIN")
var slow = PrompterPairing(pin: "111111")
for k in 0..<5 { _ = slow.pair(pin: "999999", now: Double(k)) }
check(slow.pair(pin: "111111", now: 10) == nil, "five wrong PINs: locked for the rest of the minute")

// Pasting a whole script: "# Name" lines start a block; text before the first heading is a block too
let pasted = PrompterScript.parse("Welkom allemaal.\n# Intro gast\nOnze gast vandaag…\n\n# Afsluiting\nTot ziens!\n")
check(pasted.blocks.map(\.name) == ["Opening", "Intro gast", "Afsluiting"], "blocks from headings (\(pasted.blocks.map(\.name)))")
check(pasted.blocks[1].text == "Onze gast vandaag…" && pasted.blocks[2].text == "Tot ziens!", "block text trimmed of blank lines")
check(PrompterScript.parse("").blocks.isEmpty, "nothing pasted: no blocks")
check(pasted.text == "# Opening\nWelkom allemaal.\n\n# Intro gast\nOnze gast vandaag…\n\n# Afsluiting\nTot ziens!", "and back to text")
// characters count as UTF-16 (like CoreText and the browser): an emoji is 2
check(PrompterScript(blocks: [PrompterBlock(name: "a", text: "hi 👋")]).totalChars == 5, "UTF-16 characters")

// Layout: every view breaks lines its own way, but a place in the text maps to a height and back
do {
    let words = String(repeating: "Dit is een zin om te lezen. ", count: 30)
    let sc = PrompterScript(blocks: [PrompterBlock(name: "Een", text: words), PrompterBlock(name: "Twee", text: "Kort.\nNieuwe regel.")])
    let narrow = PrompterLayout(sc, width: 400, fontPx: 40, lineSpacing: 1.3, color: CGColor(gray: 1, alpha: 1), names: false)
    let wide = PrompterLayout(sc, width: 1600, fontPx: 40, lineSpacing: 1.3, color: CGColor(gray: 1, alpha: 1), names: true)
    check(narrow.lines.count > wide.lines.count - 2 && narrow.lines.count > 10, "narrow view: more lines")
    var last: CGFloat = -1, monotone = true, roundTrip = true
    for c in stride(from: 0.0, to: Double(words.utf16.count), by: 7.5) {   // a block's very end = the next block's start
        let p = PrompterPos(block: sc.blocks[0].id, char: c)
        let y = narrow.y(p)
        if y < last { monotone = false }
        last = y
        if let back = narrow.pos(atY: y), abs(back.char - c) > 0.01 || back.block != p.block { roundTrip = false }
    }
    check(monotone, "further in the text = lower on the screen")
    check(roundTrip, "height → place → height lands on the same character")
    check(narrow.y(PrompterPos(block: sc.blocks[1].id, char: 0)) > narrow.y(PrompterPos(block: sc.blocks[0].id, char: 800)), "block two below block one")
    check(narrow.lineChars(at: PrompterPos(block: sc.blocks[0].id, char: 0)) > 5, "a line holds several characters")

    // Mirroring: left-aligned text shows on the left, mirrored on the right
    func inkSides(_ prof: PrompterProfile) -> (Int, Int) {
        let W = 320, H = 180
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let one = PrompterScript(blocks: [PrompterBlock(name: "x", text: "Hallo")])
        var pr = prof; pr.width = 0.9; pr.showMarks = false
        let lay = PrompterPainter.layout(one, pr, W: CGFloat(W), H: CGFloat(H), names: false)
        PrompterPainter.paint(ctx, W: CGFloat(W), H: CGFloat(H), profile: pr, layout: lay, at: PrompterPos(block: one.blocks[0].id, char: 0), black: false)
        let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
        var l = 0, r = 0
        for y in 0..<H { for x in 0..<W where px[(y * W + x) * 4 + 1] > 128 { if x < W / 2 { l += 1 } else { r += 1 } } }
        return (l, r)
    }
    let straight = inkSides(PrompterProfile(name: "Regie")), mirrored = inkSides(PrompterProfile(name: "Glas", mirrorH: true))
    check(straight.0 > 50 && straight.1 == 0, "straight: text on the left (\(straight))")
    check(mirrored.1 > 50 && mirrored.0 == 0, "mirrored: text on the right (\(mirrored))")
}

// A whole-script edit where the block being read lost its id: stay at that place in the order, not the end
do {
    let sc = PrompterScript(blocks: (0..<5).map { PrompterBlock(name: "B\($0)", text: String(repeating: "woord ", count: 20)) })
    var pb = PrompterPlayback(script: sc)
    pb.jump(to: sc.blocks[2].id, sc, at: 0); pb.scroll(by: 10, sc, at: 0)
    var renamed = sc
    for k in 2..<5 { renamed.blocks[k].id = UUID() }
    pb.apply(from: sc, to: renamed, at: 0)
    check(pb.pos(renamed, at: 0).block == renamed.blocks[2].id, "lost id: the block at the same place in the order")
}
// Matching blocks of a pasted script by name keeps their ids, even when a block is added above
do {
    let old = PrompterScript(blocks: [PrompterBlock(name: "A", text: "a"), PrompterBlock(name: "C", text: "c")])
    let new = PrompterScript.parse("# Note\nn\n# A\na\n# C\nc2").keepingIDs(of: old)
    check(new.blocks[1].id == old.blocks[0].id && new.blocks[2].id == old.blocks[1].id, "pasted blocks keep their ids by name")
}
// after 3.0.2: many addresses together get 60 tries a minute; the PIN may be typed as it is shown
do {
    var p = PrompterPairing(pin: "12345678")
    for k in 0..<60 { _ = p.pair(pin: "00000000", now: 1, client: "fe80::\(k)") }
    check(p.pair(pin: "12345678", now: 2, client: "fe80::9999") == nil, "60 wrong PINs from many addresses: nobody tries for the rest of the minute")
    check(p.pair(pin: "1234 5678", now: 62, client: "10.0.0.5") != nil, "a minute later the right PIN works, typed with its space")
    check(PrompterPairing.shown("12345678") == "1234 5678", "the PIN is shown in two groups")
}

// The PIN lockout is per device: another device on the LAN can't lock the operator out or keep changing the PIN
do {
    var pair = PrompterPairing(pin: "222222")
    for k in 0..<5 { _ = pair.pair(pin: "999999", now: Double(k), client: "10.0.0.66") }
    check(pair.pin == "222222", "five wrong PINs from one device: the PIN on screen stays (no endless rotating)")
    check(pair.pair(pin: "222222", now: 30, client: "10.0.0.66") == nil, "that device is locked for the rest of the minute")
    check(pair.pair(pin: "222222", now: 31, client: "10.0.0.5") != nil, "another device (the operator's tablet) still pairs")
    for k in 0..<5 { _ = pair.pair(pin: "999999", now: Double(40 + k), client: "10.0.0.66") }
    check(pair.pair(pin: pair.pin, now: 110, client: "10.0.0.66") != nil, "after the minute: the device may try again")
}
// Apply in the window merges: a block fixed from the browser meanwhile is kept
do {
    let a = PrompterBlock(name: "A", text: "aaa"), b = PrompterBlock(name: "B", text: "bbb"), c = PrompterBlock(name: "C", text: "ccc")
    let base = PrompterScript(blocks: [a, b, c])
    var draft = base; draft.blocks[0].text = "AAA operator"; draft.blocks.remove(at: 2)        // operator edits A, deletes C
    var current = base; current.blocks[1].text = "bbb browser fix"                              // browser fixes B
    let extra = PrompterBlock(name: "D", text: "ddd"); current.blocks.append(extra)               // and adds D
    let m = PrompterScript.merge(draft: draft, base: base, current: current)
    check(m.blocks.map(\.text) == ["AAA operator", "bbb browser fix", "ddd"], "merge: operator's A, browser's B, C deleted, D kept (\(m.blocks.map(\.text)))")
    var gone = base; gone.blocks.remove(at: 1)                                                      // B deleted elsewhere, untouched here
    check(PrompterScript.merge(draft: base, base: base, current: gone).blocks.map(\.name) == ["A", "C"], "merge: a block deleted elsewhere stays deleted")
}
// Characters per word: kept with the script (read 60×/s while playing), follows edits
do {
    var s = PrompterScript(blocks: [PrompterBlock(name: "A", text: "abcd efgh")])
    check(abs(s.charsPerWord - 4.5) < 0.001, "chars per word from the text")
    s.blocks[0].text = "ab cd ef gh"
    check(abs(s.charsPerWord - 2.75) < 0.001, "chars per word follows an edit")
    let back = try! JSONDecoder().decode(PrompterScript.self, from: JSONEncoder().encode(s))
    check(back == s && abs(back.charsPerWord - 2.75) < 0.001, "chars per word after load")
}

// Titles between the lines: a line "[…]" is a cue (own colour); shown as "▶…" with the same length (sync)
do {
    let t = "Welkom.\n[Instart Video (2:31)]\nDaarna verder.\n  [ Muziek ]  "
    let r = PrompterCue.ranges(t)
    let u = Array(t.utf16)
    check(r.count == 2, "two title lines (\(r.count))")
    check(r.first.map { String(utf16CodeUnits: Array(u[$0]), count: $0.count) } == "[Instart Video (2:31)]", "first title range")
    let shown = PrompterCue.display(t)
    check(shown.utf16.count == t.utf16.count, "same length (the place in the text stays the same)")
    check(shown.contains("▶Instart Video (2:31) ") && !shown.contains("["), "brackets become ▶ …")
    check(PrompterCue.ranges("a [not a title] b").isEmpty, "brackets inside a sentence: normal text")
    check(PrompterProfile(name: "x").cueColor == "#FFD60A", "titles yellow by default")
    check(abs(PrompterProfile(name: "x").aspect - 16.0 / 9.0) < 0.0001, "browser views 16:9 by default")
}

print(failures == 0 ? "prompter: all checks passed" : "prompter: \(failures) failed")
exit(failures == 0 ? 0 : 1)
