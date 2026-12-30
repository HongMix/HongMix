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

    /// Title Desk option (on by default): F1 TAKE · F2 OUT · F3 NEXT while the desk is the front window.
    static var titleDeskFKeys: Bool { UserDefaults.standard.object(forKey: "titleDeskFKeys") as? Bool ?? true }

    static func keyName(_ e: NSEvent) -> String {
        if let s = WindowKeys.specialKeys[e.keyCode] { return s }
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
            // a field, web page, dialog or the window's own key keeps it; else it is ours and nobody else sees it
            guard let sc = self.claim(ev), let engine = self.engine else { return ev }
            // a key held down repeats: cuts and toggles act once (that flipped Program again and again)
            if ev.isARepeat && WindowKeys.actsOnce(sc.function.lowercased()) { return nil }
            var q: [String: String] = [:]
            if !sc.input.isEmpty { q["input"] = sc.input }
            if !sc.value.isEmpty { q["value"] = sc.value }
            if !sc.mix.isEmpty { q["mix"] = sc.mix }
            AirKeyConfirm.run(sc.function, q, engine) {      // recording, streaming, black: asks first (option)
                if let err = APIProcessor.performStored(sc.function, q, engine) { engine.lastMessage = Lf("단축키 %@: %@", "\(sc.label)", "\(err)") }
            }
            return nil
        }
    }

    /// The user shortcut that gets this key press; nil = the field, web page, dialog or window keeps it. Windows with
    /// their own key monitor (PTZ, CCU, Teleprompter) ask too, so it does not matter which monitor runs first.
    func claim(_ ev: NSEvent) -> UserShortcut? {
        let w = ev.window
        let f = ev.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let k = ShortcutManager.keyName(ev)
        let r = w?.firstResponder
        let dialog = w.map { $0.sheetParent != nil || $0 is NSPanel || String(describing: type(of: $0)).contains("Alert") } ?? false
        guard WindowKeys.shortcutMayRun(k, window: ShortcutManager.windowID(w), command: f.contains(.command), shift: f.contains(.shift),
                                        option: f.contains(.option), control: f.contains(.control),
                                        typing: r is NSText || r is BrowserEventView, dialog: dialog,
                                        tool: ToolKeys.shared.owner?.rawValue, first: WindowKeys.toolKeysFirst,
                                        deskFKeys: ShortcutManager.titleDeskFKeys) else { return nil }
        let held = [f.contains(.command), f.contains(.shift), f.contains(.option), f.contains(.control)]
        return items.first { WindowKeys.fits($0.key, [$0.command, $0.shift, $0.option, $0.control], pressed: k, held) }
    }
}
