import AppKit
import Combine

/// vMix "Shortcuts": any key (with modifiers) → any API function, with optional Input and Value.
struct UserShortcut: Codable, Identifiable, Equatable {
    var id = UUID()
    var key: String              // single character ("a", "1", "F") or a special name ("F1", "Space", "Left" …)
    var command = false
    var shift = false
    var option = false
    var control = false
    var function: String         // e.g. "Cut", "OverlayInput1In", "StartStopRecording"
    var input = ""               // number, name or key; empty = none
    var value = ""
    /// vMix Mix: "" = ME 1, "1" = ME 2, "0,1" = both (overlays). Sent as Mix=… with the function.
    var mix = ""

    init(key: String, function: String, input: String = "", value: String = "") {
        self.key = key; self.function = function; self.input = input; self.value = value
    }

    // Shortcuts saved before `mix` existed decode with mix = "".
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        key = try c.decode(String.self, forKey: .key)
        command = try c.decodeIfPresent(Bool.self, forKey: .command) ?? false
        shift = try c.decodeIfPresent(Bool.self, forKey: .shift) ?? false
        option = try c.decodeIfPresent(Bool.self, forKey: .option) ?? false
        control = try c.decodeIfPresent(Bool.self, forKey: .control) ?? false
        function = try c.decode(String.self, forKey: .function)
        input = try c.decodeIfPresent(String.self, forKey: .input) ?? ""
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        mix = try c.decodeIfPresent(String.self, forKey: .mix) ?? ""
    }

    var label: String {
        var s = ""
        if control { s += "⌃" }
        if option { s += "⌥" }
        if shift { s += "⇧" }
        if command { s += "⌘" }
        return s + (key.count == 1 ? key.uppercased() : key)
    }
}

final class ShortcutManager: ObservableObject {
    static let shared = ShortcutManager()
    @Published var items: [UserShortcut] = [] { didSet { save() } }
    /// When set, the next key press is captured for the shortcut editor instead of being executed.
    var capture: ((NSEvent) -> Void)?
    private var monitor: Any?
    private weak var engine: SwitcherEngine?

    static let commonFunctions = [
        "Cut", "Fade", "Merge", "Wipe", "Slide", "Fly", "CrossZoom", "Zoom", "Stinger1", "Stinger2", "Stinger3", "Stinger4",
        "QuickPlay", "PreviewInput", "CutDirect", "PreviewInputNext", "PreviewInputPrevious",
        "OverlayInput1", "OverlayInput1In", "OverlayInput1Out", "OverlayInput2", "OverlayInput2In", "OverlayInput2Out",
        "OverlayInput3", "OverlayInput4", "OverlayInput5", "OverlayInput6", "OverlayInput7", "OverlayInput8",
        "OverlayInputAllOff", "FadeToBlack",
        "StartStopRecording", "StartStopStreaming", "StartStopExternal", "StartStopMultiCorder", "Fullscreen",
        "Snapshot", "AudioOn", "AudioOff", "Audio", "MasterAudio", "SetVolumeFade",
        "Play", "Pause", "PlayPause", "Restart", "NextPicture", "PreviousPicture",
        "SetText", "StartCountdown", "StopCountdown",
        "DataSourceNextRow", "DataSourcePreviousRow", "DataSourceSelectRow", "SetTablePage",
        "VideoCueGo", "VideoCueStop", "VideoCuePanic", "VideoCueNext", "VideoCuePrevious", "VideoCueSelect",
        "MultiLayoutScene", "MultiLayoutNext", "MultiLayoutPrevious", "MultiLayoutBoxInput", "MultiLayoutBoxOn", "MultiLayoutBoxOff",
        "CutBoth", "AutoBoth", "ME2Follow", "ME2Own", "ME2OnOff", "MasterOverlay1", "MasterOverlay2", "MasterFadeToBlack",
        "ScriptStart", "ScriptStop", "ScriptStopAll",
        "PrompterPlayPause", "PrompterFaster", "PrompterSlower",
        "RemoteStudioConnect", "RemoteStudioDisconnect", "RemoteStudioToggle",
    ]

    /// The scene id of a SwiftUI window ("titledesk" from "titledesk-AppWindow-1").
    static func windowID(_ w: NSWindow?) -> String? {
        guard let raw = w?.identifier?.rawValue else { return nil }
        return raw.components(separatedBy: "-AppWindow").first
    }

    /// Plain keys a window uses itself (by window id, 3.0.1 — titles are translated / renamed); user shortcuts don't take them there.
    static let windowKeys: [String: Set<String>] = [
        "videocue": ["Space", "Esc"],
        "multilayouts": Set((1...9).map(String.init) + ["Left", "Right", "Return", "Enter"]),
        // the tools inside keep their own keys (Video Cue Space / Esc, MultiLayouts 1–9, ← →, Enter)
        "toolviewer": Set((1...9).map(String.init) + ["Space", "Esc", "Left", "Right", "Return", "Enter"]),
        // 2.9.6 Title Desk: TAKE / OUT / arrows / page number + Return (F1–F3: see titleDeskFKeys below)
        "titledesk": Set((0...9).map(String.init) + (0...9).map { "Num\($0)" }
                          + ["Space", "Esc", "Left", "Right", "Up", "Down", "Return", "Enter", "Backspace"]),
    ]

    /// Title Desk option (on by default): F1 TAKE · F2 OUT · F3 NEXT while the desk is the front window.
    static var titleDeskFKeys: Bool { UserDefaults.standard.object(forKey: "titleDeskFKeys") as? Bool ?? true }

    private static let specialKeys: [UInt16: String] = [
        49: "Space", 36: "Return", 76: "Enter", 48: "Tab", 51: "Backspace", 117: "Delete", 53: "Esc",
        123: "Left", 124: "Right", 125: "Down", 126: "Up", 115: "Home", 119: "End", 116: "PageUp", 121: "PageDown",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 82: "Num0", 83: "Num1", 84: "Num2", 85: "Num3", 86: "Num4", 87: "Num5",
        88: "Num6", 89: "Num7", 91: "Num8", 92: "Num9",
    ]

    static func keyName(_ e: NSEvent) -> String {
        if let s = specialKeys[e.keyCode] { return s }
        return (e.charactersIgnoringModifiers ?? "").lowercased()
    }

    private init() {
        if let d = UserDefaults.standard.data(forKey: "userShortcuts"),
           let v = try? JSONDecoder().decode([UserShortcut].self, from: d) { items = v }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: "userShortcuts") }
    }

    func install(engine: SwitcherEngine) {
        self.engine = engine
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            guard let self = self else { return ev }
            if let cap = self.capture {
                cap(ev)
                return nil
            }
            // never steal keys from text fields or the web page being typed into
            if let r = ev.window?.firstResponder, r is NSText || r is BrowserEventView { return ev }
            // windows with their own plain keys (Video Cue Space / Esc, MultiLayouts 1–9 / arrows / Enter) keep them
            if let t = ShortcutManager.windowID(ev.window), let own = ShortcutManager.windowKeys[t],
               ev.modifierFlags.intersection([.command, .option, .control]).isEmpty,
               own.contains(ShortcutManager.keyName(ev)) { return ev }
            if ShortcutManager.windowID(ev.window) == "titledesk", ShortcutManager.titleDeskFKeys,
               ev.modifierFlags.intersection([.command, .option, .control]).isEmpty,
               ["F1", "F2", "F3"].contains(ShortcutManager.keyName(ev)) { return ev }
            guard let sc = self.match(ev), let engine = self.engine else { return ev }
            // a key held down repeats: that flipped Program again and again
            if ev.isARepeat, ["cut", "auto", "fade", "transition", "stinger", "quickplay", "overlayinput", "startstop", "wipe", "slide", "zoom", "fly", "ftb", "masterfade", "masteroverlay", "me2", "playpause", "fullscreen"].contains(where: { sc.function.lowercased().hasPrefix($0) }) { return nil }
            var q: [String: String] = [:]
            if !sc.input.isEmpty { q["input"] = sc.input }
            if !sc.value.isEmpty { q["value"] = sc.value }
            if !sc.mix.isEmpty { q["mix"] = sc.mix }
            if let err = APIProcessor.perform(sc.function, q, engine) { engine.lastMessage = Lf("단축키 %@: %@", "\(sc.label)", "\(err)") }
            return nil
        }
    }

    private func match(_ e: NSEvent) -> UserShortcut? {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let k = ShortcutManager.keyName(e)
        return items.first {
            $0.key.lowercased() == k && $0.command == f.contains(.command) && $0.shift == f.contains(.shift) &&
                $0.option == f.contains(.option) && $0.control == f.contains(.control)
        }
    }
}
