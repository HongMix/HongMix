import Foundation

/// Which plain keys a window uses itself (user shortcuts don't take them there), and which ToolViewer tool gets them.
enum WindowKeys {
    private static let digits = (0...9).map(String.init)

    /// Key codes with a name of their own; everything else is its character, lowercased.
    static let specialKeys: [UInt16: String] = [
        49: "Space", 36: "Return", 76: "Enter", 48: "Tab", 51: "Backspace", 117: "Delete", 53: "Esc",
        123: "Left", 124: "Right", 125: "Down", 126: "Up", 115: "Home", 119: "End", 116: "PageUp", 121: "PageDown",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 82: "Num0", 83: "Num1", 84: "Num2", 85: "Num3", 86: "Num4", 87: "Num5",
        88: "Num6", 89: "Num7", 91: "Num8", 92: "Num9",
    ]

    /// Return / Esc / Space / Tab answer a dialog or work a sheet: no user shortcut takes them there.
    static let dialogKeys: Set<String> = ["Space", "Return", "Enter", "Esc", "Tab"]

    /// By window id (3.0.1 — titles are translated / renamed). Key names as ShortcutManager.keyName returns them.
    static let byWindow: [String: Set<String>] = [
        "videocue": ["Space", "Esc"],
        "multilayouts": Set((1...9).map(String.init) + ["Left", "Right", "Return", "Enter"]),
        // the tools inside keep their own keys (Video Cue Space / Esc, MultiLayouts 1–9, ← →, Enter)
        "toolviewer": Set((1...9).map(String.init) + ["Space", "Esc", "Left", "Right", "Return", "Enter"]),
        // 2.9.6 Title Desk: TAKE / OUT / arrows / page number + Return (F1–F3: see titleDeskFKeys)
        "titledesk": Set(digits + (0...9).map { "Num\($0)" }
                          + ["Space", "Esc", "Left", "Right", "Up", "Down", "Return", "Enter", "Backspace"]),
        // Clip Studio: play / step / markers 1–9 / I / L / Esc while reviewing the recording
        "clipstudio": Set((1...9).map(String.init) + ["Space", "Left", "Right", "Esc", "i", "l", ",", "."]),
        "replay": ["1", "2", "3", "4", "Space", "Left", "Right", "i", "o"],
        "ptz": Set((1...9).map(String.init) + ["w", "a", "s", "d", "q", "e", "z", "x", "f", "Tab",
                                                "u", "i", "o", "j", "k", "l", "m", ",", "."]),
        "ccu": Set((1...9).map(String.init) + ["Left", "Right", "l"]),
        "prompter": ["Space", "Left", "Right", "Up", "Down", "PageUp", "PageDown", "b"],
        "audioplayer": ["Space"],
        "virtualptz": ["Up", "Down", "Left", "Right", "+", "=", "-"],
    ]

    /// Settings › Shortcuts, "keys of the tool window in front come first". Off = as in 3.0.4: in Replay, PTZ, CCU and
    /// Teleprompter the operator's own shortcut wins, but not on a named key (Space, arrows …): those shortcuts never worked in 3.0.4,
    /// so there the window had its key, and Space in Replay must not cut Program now.
    static let toolKeysFirstDefault = false
    static let toolKeysFirstKey = "toolWindowKeysFirst"
    static var toolKeysFirst: Bool { UserDefaults.standard.object(forKey: toolKeysFirstKey) as? Bool ?? toolKeysFirstDefault }

    /// These kept their keys in 3.0.4 too: not affected by the switch.
    static let alwaysFirst: Set<String> = ["videocue", "multilayouts", "toolviewer", "titledesk", "clipstudio"]
    private static let named = Set(specialKeys.values.map { $0.lowercased() })
    static func windowFirst(_ key: String, window: String, first: Bool) -> Bool {
        first || alwaysFirst.contains(window) || named.contains(key.lowercased())
    }

    /// A shortcut's stored key against the pressed key's name. Both lowercased: up to 3.0.4 "F1" never equaled "f1",
    /// so shortcuts on named keys did not work.
    static func matches(_ stored: String, _ pressed: String) -> Bool { !stored.isEmpty && stored.lowercased() == pressed.lowercased() }

    /// Key and modifiers (⌘ ⇧ ⌥ ⌃) both.
    static func fits(_ stored: String, _ wanted: [Bool], pressed: String, _ held: [Bool]) -> Bool {
        wanted == held && matches(stored, pressed)
    }

    /// May a user shortcut have this key press? `typing`: a text field or web page has it. `dialog`: a sheet or alert.
    static func shortcutMayRun(_ key: String, window: String?, command: Bool, shift: Bool, option: Bool, control: Bool,
                               typing: Bool, dialog: Bool, tool: String?, first: Bool, deskFKeys: Bool) -> Bool {
        if typing { return false }
        if command || option || control { return true }
        if dialog && dialogKeys.contains(key) { return false }
        guard let window else { return true }
        if window == "titledesk" && deskFKeys && ["F1", "F2", "F3"].contains(key) { return false }
        return !keeps(key, window: window, shift: shift, tool: tool, first: first)
    }

    /// Windows whose own key a shortcut also is (the editor says so next to it), whichever way the switch is.
    static func shared(_ key: String, command: Bool, shift: Bool, option: Bool, control: Bool, deskFKeys: Bool) -> [String] {
        guard !command, !option, !control, !key.isEmpty else { return [] }
        return ["videocue", "multilayouts", "replay", "ptz", "ccu", "prompter", "audioplayer", "virtualptz", "titledesk", "clipstudio"].filter { w in
            if w == "replay" && shift { return false }
            if w == "titledesk" && deskFKeys && ["F1", "F2", "F3"].contains(where: { matches(key, $0) }) { return true }
            return (byWindow[w] ?? []).contains { matches(key, $0) }
        }
    }

    /// ToolViewer tools with plain keys (ToolKind raw value → window id).
    static let toolWindow: [String: String] = [
        "videoCue": "videocue", "multiLayouts": "multilayouts", "replay": "replay", "ptz": "ptz", "prompter": "prompter",
    ]

    /// true = the window keeps this key: no user shortcut there. `tool` = the ToolViewer tool that has the keys.
    static func keeps(_ key: String, window: String, shift: Bool, tool: String?, first: Bool) -> Bool {
        if window == "replay", shift { return false }      // Replay's keys are unshifted: ⇧ shortcuts still work
        if byWindow[window]?.contains(key) == true { return windowFirst(key, window: window, first: first) }
        guard window == "toolviewer", let tool, let own = toolWindow[tool] else { return false }
        return keeps(key, window: own, shift: shift, tool: nil, first: first)
    }

    /// A held key: these user-shortcut functions (lowercased) act on the first press only. Anything that cuts, takes,
    /// starts, stops or switches something on / off; steps (volume, next row, faster) keep repeating.
    static func actsOnce(_ f: String) -> Bool {
        ["cut", "auto", "fade", "transition", "stinger", "quickplay", "overlayinput", "startstop", "wipe", "slide", "zoom",
         "fly", "ftb", "masterfade", "masteroverlay", "me2", "playpause", "fullscreen", "snapshot", "remotestudio",
         "scriptstart", "videocuepanic", "rundownnext", "titledesktake", "delaydump"].contains { f.hasPrefix($0) }
            || ["playpause", "toggle", "onoff", "startpause", "go"].contains { f.hasSuffix($0) }
            || ["audio", "audioauto", "audiobus", "solo", "loop", "masteraudio", "audiopluginbypass"].contains(f)
            || (f.hasPrefix("bus") && ["audio", "solo", "sendtomaster"].contains { f.hasSuffix($0) })
    }

    /// The tool that gets the plain keys: the large one; else the one clicked last; else the first that has any.
    static func owner(shown: [String], clicked: String?, large: String?) -> String? {
        let visible = large.map { l in shown.contains(l) ? [l] : shown } ?? shown
        let keyed = visible.filter { toolWindow[$0] != nil }
        if let clicked, keyed.contains(clicked) { return clicked }
        return keyed.first
    }
}
