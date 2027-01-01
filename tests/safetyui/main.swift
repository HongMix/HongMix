// Standalone check of the windows' safety rules (bash tests/safetyui/run.sh).
import AppKit
import SwiftUI

var failures = 0, passes = 0
@MainActor func check(_ ok: Bool, _ msg: String) { if ok { passes += 1 } else { failures += 1; print("FAIL: \(msg)") } }

// U1: a plain key goes to the field being typed in, not to Cut / Preview / a camera
final class Field: NSTextView {
    var got: [UInt16] = []
    override func keyDown(with event: NSEvent) { got.append(event.keyCode) }
}
func key(_ code: UInt16, _ chars: String, _ mods: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
                     characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
}
let field = Field(frame: .zero)
for (c, s) in [(UInt16(49), " "), (36, "\r"), (18, "1"), (34, "i"), (123, "")] {
    check(TypingKeys.forward(key(c, s), to: field), "key \(c) goes to the field")
}
check(field.got == [49, 36, 18, 34, 123], "the field got the real events: \(field.got)")
check(!TypingKeys.forward(key(18, "1", .command), to: field), "⌘1 stays the switcher's (cut)")
check(!TypingKeys.forward(key(18, "1", .option), to: field), "⌥1 stays the switcher's (transition)")
check(!TypingKeys.forward(key(49, " "), to: NSView()), "no field: Space cuts as before")
check(!TypingKeys.forward(nil, to: field), "no key event (mouse click): the button acts")
field.isEditable = false
check(!TypingKeys.forward(key(49, " "), to: field), "read-only text: the button acts")

// U1: Return / Esc leave a one-line field, and never also press a button
final class Editor: NSTextView {
    var got: [UInt16] = [], marked = false, submits = true
    override func hasMarkedText() -> Bool { marked }
    override func keyDown(with event: NSEvent) {
        got.append(event.keyCode)
        if submits && event.keyCode == 36 { NotificationCenter.default.post(name: NSText.didEndEditingNotification, object: self) }
    }
}
@MainActor func ends(_ e: NSEvent, _ responder: NSResponder) -> (used: Bool, left: Bool) {
    var left = false
    let used = TypingKeys.end(e, in: responder) { left = true }
    return (used, left)
}
let line = Editor(frame: .zero); line.isFieldEditor = true
check(ends(key(36, "\r"), line) == (true, true), "Return: submitted, cursor out, key used up")
check(ends(key(76, "\u{3}"), line) == (true, true), "keypad Enter too")
check(ends(key(53, "\u{1b}"), line) == (true, true), "Esc too")
check(line.got == [36, 76, 53], "the field got each first: \(line.got)")
check(ends(key(49, " "), line) == (false, false), "Space is text")
check(ends(key(36, "\r", .shift), line) == (false, false), "⇧Return is left alone")
line.marked = true; line.submits = false
check(ends(key(36, "\r"), line) == (true, false), "Return that only confirms Korean composition: stays, and no cut")
check(ends(key(53, "\u{1b}"), line) == (true, false), "Esc that cancels a composition: stays")
line.submits = true
check(ends(key(36, "\r"), line) == (true, true), "a Return that confirms and submits at once: out")
let many = Editor(frame: .zero); many.isFieldEditor = false
check(ends(key(36, "\r"), many) == (false, false), "multi-line editor: Return is a new line")
check(!TypingKeys.leaves(.enter, oneLine: false, composing: false, submitted: true), "multi-line never leaves")
check(TypingKeys.isText(NSTextField(string: "x")) && TypingKeys.isText(Editor(frame: .zero)), "a click in a field keeps it")
check(!TypingKeys.isText(NSButton()) && !TypingKeys.isText(NSView()) && !TypingKeys.isText(NSTextField(labelWithString: "a")),
      "a tile, a button, a label or empty background releases it")
check(TypingKeys.leavingWindows.contains("main") && !TypingKeys.leavingWindows.contains("titledesk"), "which windows")

// held keys
check(["cut", "quickplay", "audio", "solo", "busbsendtomaster", "loop"].allSatisfy(WindowKeys.actsOnce), "toggles act once")
check(!["setvolume", "setvolumefade", "datasourcenextrow", "prompterfaster"].contains(where: WindowKeys.actsOnce), "steps repeat")

// U5: only the tool clicked last gets the plain keys
typealias K = WindowKeys
let two = ["videoCue", "replay"]
check(K.owner(shown: two, clicked: nil, large: nil) == "videoCue", "nothing clicked: the first")
check(K.owner(shown: two, clicked: "replay", large: nil) == "replay", "the one clicked")
check(K.owner(shown: ["audioMixer", "replay"], clicked: "audioMixer", large: nil) == "replay", "a tool without keys takes none")
check(K.owner(shown: two, clicked: "replay", large: "videoCue") == "videoCue", "large view: only the large one")
check(K.owner(shown: ["videoCue"], clicked: "replay", large: nil) == "videoCue", "the clicked one was removed")
check(K.owner(shown: ["audioMixer"], clicked: nil, large: nil) == nil, "no tool with keys")

// U10: a user shortcut never takes a window's own key
check(K.keeps("i", window: "replay", shift: false, tool: nil, first: true), "Replay keeps I")
check(K.keeps("Space", window: "replay", shift: false, tool: nil, first: true), "Replay keeps Space")
check(!K.keeps("i", window: "replay", shift: true, tool: nil, first: true), "⇧I is free in Replay")
check(K.keeps("w", window: "ptz", shift: false, tool: nil, first: true), "PTZ keeps W")
check(K.keeps("l", window: "ccu", shift: false, tool: nil, first: true), "CCU keeps L")
check(K.keeps("b", window: "prompter", shift: false, tool: nil, first: true), "Prompter keeps B")
check(!K.keeps("b", window: "replay", shift: false, tool: nil, first: true), "B is free in Replay")
check(!K.keeps("w", window: "main", shift: false, tool: nil, first: true), "the main window keeps nothing")
check(K.keeps("o", window: "toolviewer", shift: false, tool: "replay", first: true), "ToolViewer: the active tool's keys")
check(!K.keeps("o", window: "toolviewer", shift: false, tool: "videoCue", first: true), "ToolViewer: not another tool's")
// the switch off (3.0.4): the operator's shortcut wins in the windows that did not keep keys before
check(!K.toolKeysFirstDefault, "the old behaviour is the default until the operator chooses")
for (key, window) in [("1", "replay"), ("i", "replay"), ("w", "ptz"), ("l", "ccu"), ("b", "prompter")] {
    check(!K.keeps(key, window: window, shift: false, tool: nil, first: false), "off: a shortcut on \(key) wins in \(window)")
}
check(K.keeps("Space", window: "videocue", shift: false, tool: nil, first: false), "Video Cue kept Space before, still does")
check(K.keeps("1", window: "toolviewer", shift: false, tool: "replay", first: false), "ToolViewer kept 1 before, still does")
check(!K.keeps("o", window: "toolviewer", shift: false, tool: "replay", first: false), "off: O is the shortcut's")
// named keys: a shortcut on one never worked in 3.0.4, so the window had its key there
for (key, window) in [("Space", "replay"), ("Left", "ccu"), ("PageUp", "prompter"), ("Tab", "ptz")] {
    check(K.keeps(key, window: window, shift: false, tool: nil, first: false), "off: \(window) keeps its \(key)")
}
check(!K.keeps("Space", window: "replay", shift: true, tool: nil, first: false), "off: ⇧Space is free in Replay")
check(!K.keeps("F5", window: "replay", shift: false, tool: nil, first: false), "off: a named key Replay does not use is the shortcut's")
check(K.windowFirst("space", window: "replay", first: false) && !K.windowFirst("i", window: "replay", first: false), "the editor's note says the same")
// the editor's note: the same comparison as the shortcut itself
func shared(_ k: String, shift: Bool = false, command: Bool = false) -> [String] {
    K.shared(k, command: command, shift: shift, option: false, control: false, deskFKeys: true)
}
check(shared("i") == ["replay", "ptz", "clipstudio"], "I: Replay, PTZ and Clip Studio, got \(shared("i"))")
check(shared("b") == ["prompter"] && shared("I") == ["replay", "ptz", "clipstudio"], "letters in either case")
check(shared("i", shift: true) == ["ptz", "clipstudio"], "⇧I leaves Replay alone")
check(shared("1", command: true).isEmpty && shared("g").isEmpty && shared("").isEmpty, "no note without a shared key")

// named keys: what the editor stores must match what the monitor reads (3.0.4: "F1" never equaled "f1")
let none = [false, false, false, false]
let combos = (0..<16).map { n in (0..<4).map { n & (1 << $0) != 0 } }      // ⌘ ⇧ ⌥ ⌃
for name in K.specialKeys.values.sorted() {
    for m in combos {
        check(K.fits(name, m, pressed: name, m), "\(name) \(m) fires")
        check(combos.filter { K.fits(name, m, pressed: name, $0) }.count == 1, "\(name): only with exactly its modifiers")
    }
}
check(K.fits("a", none, pressed: "a", none) && K.fits("A", none, pressed: "a", none), "letters as before")
check(!K.matches("", ""), "a shortcut with no key recorded never fires")
check(!K.matches("1", "Num1") && !K.matches("Num1", "1") && K.matches("Num1", "Num1"), "numpad and number row are two keys")
check(!K.matches("Return", "Enter"), "Return and the keypad's Enter too")

// who gets the key
func may(_ k: String, _ window: String?, typing: Bool = false, dialog: Bool = false, command: Bool = false,
         first: Bool = false, desk: Bool = true, tool: String? = nil) -> Bool {
    K.shortcutMayRun(k, window: window, command: command, shift: false, option: false, control: false,
                     typing: typing, dialog: dialog, tool: tool, first: first, deskFKeys: desk)
}
for k in ["Space", "Return", "1", "F1"] {
    check(may(k, "main"), "main window: a shortcut on \(k) wins over the built-in key")
    check(!may(k, "main", typing: true), "a field or web page still gets \(k)")
}
check(!may("Space", "main", dialog: true) && !may("Return", nil, dialog: true) && !may("Esc", "main", dialog: true),
      "a dialog or sheet keeps Space / Return / Esc")
check(may("F1", "main", dialog: true) && may("Space", "main", dialog: true, command: true), "other keys still run there")
for k in ["F1", "F2", "F3"] {
    check(!may(k, "titledesk"), "Title Desk keeps \(k)")
    check(may(k, "titledesk", desk: false), "unless its F keys are off")
}
check(may("F4", "titledesk"), "F4 is free in Title Desk")
for (k, w) in [("Space", "replay"), ("Left", "replay"), ("Space", "audioplayer"), ("PageUp", "prompter"), ("Tab", "ptz"), ("Up", "virtualptz")] {
    check(!may(k, w), "default: \(w) keeps its \(k), as in 3.0.4")
    check(!may(k, w, first: true), "switch on: \(w) keeps \(k)")
}
check(may("i", "replay") && may("Space", "main"), "default: the operator's I wins in Replay, Space in the main window")
check(!may("Space", "videocue") && !may("Return", "multilayouts") && !may("Space", "toolviewer"), "these keep theirs")
check(shared("F1") == ["titledesk"] && shared("Space").contains("audioplayer"), "the note names them")

// held keys
check(["snapshot", "remotestudiotoggle", "prompterplaypause", "videocuego", "rundownnext", "titledesktoggle"].allSatisfy(WindowKeys.actsOnce),
      "a held Space must not toggle or fire again and again")
check(!["videocuenext", "previewinputnext", "nextpicture", "datasourcepreviousrow"].contains(where: WindowKeys.actsOnce), "selection steps repeat")

// Shortcuts that ask first (recording, streaming, black)
func ask(_ f: String, _ on: Bool, _ idle: Bool, mix: String = "") -> AirKey.Ask? { AirKey.ask(f, mix: mix) { _ in (on, idle) } }
check(ask("fadetoblack", false, true) == .init(what: .black, stops: false) && ask("ftb", false, true) != nil, "to black asks")
check(ask("fadetoblack", true, true) == nil && ask("masterfadetoblack", true, true) == nil, "back from black does not")
check(ask("fadetoblack", false, true, mix: " 1")?.what == .me2Black && ask("masterfadetoblack", false, false) == nil, "ME 2; off: no question")
check(ask("startstoprecording", true, true) == .init(what: .record, stops: true)
      && ask("startstoprecording", false, true) == .init(what: .record, stops: false), "the toggle asks what it would do")
check(ask("stoprecording", false, true) == nil && ask("startstreaming", true, false) == nil, "nothing would change: no question")
check(ask("stopstreaming", true, false)?.stops == true && ask("hyperdeckrecordtoggle", false, false) == nil, "stream stop, no deck")
check(ask("stopexternal", true, false)?.what == .external && ask("startstopexternal", true, false)?.stops == true
      && ask("startstopexternal", false, false) == nil, "NDI / DeckLink: asks to stop, not to start")
check(["cut", "overlayinput1", "macropress", "scriptstart", "startexternal", "videocuepanic"].allSatisfy { ask($0, true, true) == nil }, "others never ask")

// A LUT change waits only when the picture changes
check(LUTLook(path: "a").differs(from: LUTLook(path: "b")) && LUTLook(path: "a").differs(from: LUTLook()), "another LUT, LUT off")
check(!LUTLook().differs(from: LUTLook(strength: 0.5)) && !LUTLook(path: "a", strength: 0).differs(from: LUTLook()), "no LUT: nothing waits")

// U9: a binding to a row outlives the row
struct Row: Identifiable, Equatable { var id: Int; var text: String }
var rows = [Row(id: 1, text: "a"), Row(id: 2, text: "b")]
let all = Binding(get: { rows }, set: { rows = $0 })
let second = all.row(1)
rows.removeLast()
check(second.wrappedValue.text == "b", "a deleted last row keeps its value (no crash)")
second.wrappedValue.text = "late"
check(rows == [Row(id: 1, text: "a")], "and writes nowhere")
rows = [Row(id: 1, text: "a"), Row(id: 2, text: "b")]
let b = all.row(1)
rows.removeFirst()
b.wrappedValue.text = "B"
check(rows == [Row(id: 2, text: "B")], "the row is followed by its id")
rows = [Row(id: 7, text: "x"), Row(id: 7, text: "y")]
all.row(1).wrappedValue.text = "Y"
check(rows.map(\.text) == ["x", "Y"], "two rows with one id keep their own")

// U7 / U8 / U11 / U12
check(!UIRules.clearAllLoses(hasStore: false, events: 0) && UIRules.clearAllLoses(hasStore: true, events: 0)
      && UIRules.clearAllLoses(hasStore: false, events: 1), "Delete all asks only when something is there")
check(!UIRules.holdsWork(items: 0) && UIRules.holdsWork(items: 1), "an empty list goes without a question")
check(!UIRules.holdsWork(text: " \n") && UIRules.holdsWork(text: "Cut"), "an empty script too")
check(UIRules.skippedLocked([false, true]) == "B" && UIRules.skippedLocked([true, true]) == "A, B"
      && UIRules.skippedLocked([false, false]) == "", "names the locked channels")
check(UIRules.delayKeyEnabled(isLockKey: true, recording: false, locked: true), "unlock while nothing records")
check(!UIRules.delayKeyEnabled(isLockKey: true, recording: false, locked: false), "no lock without recording")
check(!UIRules.delayKeyEnabled(isLockKey: false, recording: false, locked: true), "other keys stay off")

print("\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
