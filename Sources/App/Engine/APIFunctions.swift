import AppKit
import Foundation
import CoreImage

/// Executes "Function" calls (HTTP /api/?Function=… and TCP "FUNCTION …") and builds the XML state.
/// Function names and parameters follow the public vMix Web/TCP API reference so existing control
/// surfaces keep working. Main thread only.
enum APIProcessor {
    /// QC hook TestVPTZDrive (3.0.2, #150): the surface driver it runs, kept between calls.
    nonisolated(unsafe) static var testDrive: VirtualPTZDriver?

    /// Function families that exist in the reference but are intentionally not implemented.
    static let unsupportedPrefixes = ["script", "playlist",
                                      "nextplaylist", "previousplaylist", "selectplaylist", "startplaylist",
                                      "stopplaylist", "videocall", "listplayout", "listexport", "listshowhide",
                                      "audioplugin", "busaaudioplugin",
                                      "busbaudioplugin", "busxaudioplugin", "masteraudioplugin", "ndicommand",
                                      "ndistartrecording", "ndistoprecording", "previewoverlayinput",
                                      "setdynamicinput", "selectcategory", "setpictureeffect", "setpicturetransition",
                                      "videodelay", "savevideodelay", "autoplayfirst",
                                      "autoplaynext", "audiochannelmatrix", "setvolumechannelmixer",
                                      "colourcorrectionauto", "inputpreview", "waitforcompletion", "livepause",
                                      "liveplaypause", "keypress", "lastpreset", "openpreset", "savepreset",
                                      "writedurationtorecordinglog"]

    static func resolveInput(_ value: String?, _ e: SwitcherEngine) -> InputSource? {
        guard let v = value?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        if let n = apiInt(v), n >= 1, n <= e.inputs.count { return e.inputs[n - 1] }
        if let id = UUID(uuidString: v) { return e.input(withID: id) }
        if let i = e.inputs.first(where: { $0.name.caseInsensitiveCompare(v) == .orderedSame }) { return i }
        // 3.0.1: a default name follows the HongMix language; a saved shortcut may still use the other language's
        return e.inputs.first { i in
            AppLanguage.localizedDefaultName(v, kind: i.kind, template: (i as? TitleInput)?.document.template)
                .map { $0.caseInsensitiveCompare(i.name) == .orderedSame } ?? false
        }
    }

    /// Input values that always meant "no input": Cut, Fade… then take what is on Preview.
    private static let noInputWords: Set<String> = ["", "0", "-1", "preview", "program", "active"]

    /// A layer / backup / replay camera reference that means "none" (clears); any other unknown name is refused.
    private static func meansNone(_ ref: String) -> Bool { ["", "0", "none"].contains(ref.lowercased()) }

    /// Media, sound and countdown commands that did nothing without an input, and still answered OK.
    private static let inputRequired: Set<String> = [
        "play", "pause", "playpause", "restart", "loop", "loopon", "loopoff", "markreset", "markresetin",
        "markresetout", "autoplayon", "autoplayoff", "autopauseon", "autopauseoff", "autorestarton",
        "autorestartoff", "resetinput", "mirroron", "mirroroff", "deinterlaceon", "deinterlaceoff", "sharpenon",
        "sharpenoff", "colourcorrectionreset", "colorcorrectionreset", "startcountdown", "stopcountdown",
        "pausecountdown", "suspendcountdown", "pauserender", "resumerender", "audio", "audioon", "audiooff",
        "audioauto", "audioautoon", "audioautooff", "solo", "soloon", "solooff"]

    /// Commands that act on something else when Input names nothing (Preview, the last overlay, deck 1…).
    private static func actsWithoutInput(_ fn: String, _ q: [String: String]) -> Bool {
        if ["cut", "cutboth", "autoboth", "arfollowstop"].contains(fn) { return true }
        if let t = TransitionType.named(fn), t != .dip { return true }
        if numberSuffix(fn, "transition") != nil || numberSuffix(fn, "stinger") != nil { return true }
        if fn.hasPrefix("masteroverlay") { return !fn.hasSuffix("out") && !fn.hasSuffix("off") }
        if fn.hasPrefix("multilayout") { return true }
        if fn.hasPrefix("ccu") || fn.hasPrefix("virtualptz") { return true }   // else the selected camera
        if fn.hasPrefix("videocue") { return (q["player"] ?? "").isEmpty }
        if fn.hasPrefix("hyperdeck") { return (q["device"] ?? "").isEmpty && !fn.hasSuffix("all") }
        if fn == "setmonitoroutput" || fn == "monitoroutput" { return !(q["value"] ?? "").contains(",") }
        return false
    }

    /// Would `child` as a layer of `parent` show `parent` inside itself, directly or through its layers / boxes?
    private static func loops(_ child: UUID, in parent: UUID, _ e: SwitcherEngine) -> Bool {
        var seen: Set<UUID> = [], stack = [child]
        while let id = stack.popLast() {
            if id == parent { return true }
            guard seen.insert(id).inserted, let i = e.input(withID: id) else { continue }
            stack += (i is MultiLayoutInput ? i.layersSnapshot : i.layers).compactMap(\.inputID)
        }
        return false
    }

    /// Parses "Input=1&Value=50" (URL-escaped) into lowercase keys.
    static func parseQuery(_ q: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in q.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard let k = kv.first?.removingPercentEncoding?.lowercased() else { continue }
            let v = kv.count > 1 ? (kv[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? kv[1]) : ""
            out[k] = v
        }
        return out
    }

    // finite and bounded only: Int(nan) or Int(1e300) traps, and a non-finite value makes the project unsavable (JSON)
    private static func dbl<S: StringProtocol>(_ s: S) -> Double? {
        guard let d = Double(s.trimmingCharacters(in: .whitespaces)), d.isFinite, abs(d) < 1e9 else { return nil }
        return d
    }
    private static func float<S: StringProtocol>(_ s: S) -> Float? { dbl(s).map { Float($0) } }

    /// "A", "BusA", "a" -> bus index 1…7; "M"/"Master" -> 0
    private static func busIndex(_ v: String) -> Int? {
        var s = v.trimmingCharacters(in: .whitespaces).uppercased()
        if s.hasPrefix("BUS") { s.removeFirst(3) }
        if s == "MASTER" { return 0 }
        return AudioBus.index(s)
    }

    /// Output source names used by SetOutput2…4: Output, Preview, MultiView, Clean, Input (+Input=)
    private static func busSource(_ v: String, input: InputSource?) -> BusSource? {
        switch v.lowercased() {
        case "output", "program": return .program
        case "preview": return .preview
        case "multiview": return .multiview
        case "me2": return .me(2)
        case "talent", "talentdisplay", "talentcue": return .talent
        case "clean", "cleanfeed", "output (clean)": return .clean
        case "overlaysalpha", "alpha", "keyfill", "alphapremultiplied": return .overlaysAlpha
        case "overlaysalphastraight", "alphastraight", "straight": return .overlaysAlphaStraight
        case "input": return input.map { .input($0.id) }
        default:
            return input.map { .input($0.id) }
        }
    }

    /// What an output shows, for the XML state: "Output", "Output2"…, "Preview", "Clean", "MultiView", "MultiView2"…, "Input3".
    private static func outputSourceName(_ c: OutputConfig, _ e: SwitcherEngine) -> String {
        switch c.source {
        case .preview?: return "Preview"
        case .clean?: return "Clean"
        case .programWithout(let m)?: return "Output-" + BusSource.overlayList(m).replacingOccurrences(of: " ", with: "")
        case .multiview?: return "MultiView"
        case .me(let n)?: return "ME\(n)"
        case .multiviewID(let id)?: return e.multiViews.firstIndex { $0.id == id }.map { "MultiView\($0 + 1)" } ?? "MultiView"
        case .input(let id)?: return e.inputs.firstIndex { $0.id == id }.map { "Input\($0 + 1)" } ?? "Input"
        default: return c.bus <= 1 ? "Output" : "Output\(c.bus)"
        }
    }

    /// "Output" -> 1, "Output2" -> 2 …
    private static func busNumber(_ v: String) -> Int? {
        let s = v.lowercased().replacingOccurrences(of: " ", with: "")
        if s == "output" || s == "output1" { return 1 }
        if s.hasPrefix("output"), let n = apiInt(s.dropFirst(6)), (1...4).contains(n) { return n }
        if let n = apiInt(s), (1...4).contains(n) { return n }
        return nil
    }

    /// 3.0.2: a status text for the XML / JSON state: addresses in it keep scheme and host only (AppLog.redact), a
    /// data: page keeps only its scheme. The app's own window still shows the whole text.
    static func publicText(_ s: String) -> String {
        let t = AppLog.redact(s)
        guard let r = t.range(of: "data:[^\\s,]*,", options: [.caseInsensitive, .regularExpression]) else { return t }
        return String(t[..<r.lowerBound]) + "data:…"
    }
    /// The same for an output's message: without its stream key and password.
    static func publicText(_ o: OutputChannel) -> String {
        var t = publicText(o.message)
        // the running key too: StreamingSetKey may have stored the next one
        for secret in [o.config, o.runOrStored].flatMap({ [$0.streamKey, $0.rtmpPassword, $0.srtPassphrase] }) where secret.count >= 4 {
            t = t.replacingOccurrences(of: secret, with: "••••")
        }
        return t
    }

    /// 3.0.2: a remark for the reply of a call that worked (HTTP / TCP), taken once.
    private static var note: String?
    static func takeNote() -> String? { defer { note = nil }; return note }

    /// Returns nil on success, or an error message.
    /// Test hooks and diagnostics: they click, read or write anywhere, so only from this Mac.
    static let localOnly: Set<String> = ["testintercom", "testmaclink", "testshowsafety", "testupdate", "testcaptionline", "testreplayclear", "testfirstrun", "testreplaydelaypending", "testreplaytrace", "testclipclock", "testencodeload", "testencodertest", "testrecordingstop", "testpressbutton", "testreplaycamframes", "testguestreturn", "testvptzdrive", "testvptzbox", "testwindowids", "testslowdisk", "testblockmain", "scrollwindowtoend", "testfeatureoff", "nonmodalpress", "testrestorebackup", "testguestcall", "titleholdplay", "testsaveproject", "testopenproject", "dismissmodal", "testclosebutton", "testreopen", "testmenu", "browserevaljs", "testreplacefile", "dismisssheet", "snapshotallwindows",
                                         "snapshotview", "clickwindow", "holdwindow", "dragwindow", "snapshotwindow",
                                         "testscreenschanged", "showfocusapproval", "avsyncopen", "avsyncclose",
                                         "testreframeoutput", "keywindow", "typewindow", "doubleclickwindow",
                                         "colormatchtest", "clipstudiotest", "telestratortest", "stingersettingstab", "snapshotmultiview", "mainwindowsize", "demostart", "demoreturn", "setlanguage",
                                         "datasourceset", "datasourceremove", "datasourcedump", "datasourceresolve",
                                         "datasourcetabs", "uiaudit", "datasourcepathtree", "datasourcefindpath", "titledump", "testdump", "projectsaveto",
                                         "projectopenfrom", "captioncorrect", "titleimporttest", "testhittest", "relaunchchromekeepdrawing"]
    /// Set while a call from another device runs (main thread): no local files, no test hooks.
    private static var remoteCaller = false

    /// HTTP / TCP entry point. `local` = this Mac's rights: TCP from this Mac, HTTP from this Mac with the header
    /// X-HongMix-Local (APIRules.localRights). HTTP from this Mac without it counts as another device.
    static func performRemote(_ function: String, _ q: [String: String], _ e: SwitcherEngine, local: Bool) -> String? {
        note = nil
        if !local && localOnly.contains(function.lowercased()) { return "Only from this Mac" }
        // 3.0.7 QC hook (tests/intercom): direct calls only, and only when HongMix was started for tests
        if function.lowercased() == "testintercom", IntercomEngine.testing { return IntercomEngine.shared.test(q["value"] ?? "") }
        if function.lowercased() == "testmaclink", MacLink.testing != nil { return MainActor.assumeIsolated { MacLink.shared.test(q["value"] ?? "") } }     // 3.0.8 QC hook
        remoteCaller = !local
        defer { remoteCaller = false }
        return perform(function, q, e)
    }

    /// True while a call from another device runs.
    static var isRemoteCall: Bool { remoteCaller }

    /// 2.9.4: runs `body` with this Mac's rights — for actions the operator stored here (a rundown item's
    /// actions run as the operator made them, also when NEXT came from Companion on another device).
    @discardableResult
    static func asLocal<T>(_ body: () -> T) -> T {
        let was = remoteCaller
        remoteCaller = false
        defer { remoteCaller = was }
        return body()
    }

    /// 2.9.4: functions another device may not store for later (a schedule, a MIDI mapping): stored actions
    /// run with this Mac's rights, so storing one of these would get round the file and test-hook limits.
    static let remoteStoreRefused: Set<String> = localOnly.union([
        "addinput", "browsernavigate", "snapshot", "snapshotinput", "listadd", "setlut", "setimage",
        "setrecordbackup", "setrecordspill", "streamingseturl", "streamingsetkey", "datasourceadd",
        "videocuebackground", "videocueframe", "videocuelistsave", "videocuelistload", "videocueadd",
        "scheduleadd", "midilearn", "audioplayeradd", "telestratoradd",
        "macropress", "macrohold", "macropanelon", "macropage"])
    private static func storeRefused(_ function: String) -> String? {
        guard remoteCaller, remoteStoreRefused.contains(function.trimmingCharacters(in: .whitespaces).lowercased())
        else { return nil }
        return "From another device this function can't be stored (schedule / MIDI): set it up on this Mac"
    }

    /// From another device only web addresses: file:// would read the operator's files.
    private static func remoteURLOK(_ s: String) -> Bool {
        guard remoteCaller else { return true }
        let l = s.lowercased()
        return APIRules.plainText(s) && (l.hasPrefix("http://") || l.hasPrefix("https://"))
    }

    /// 2.9.3: from another device a file or folder must be in a media place — ~/Movies, ~/Pictures, ~/Music,
    /// ~/Desktop, ~/Downloads or an external disk (/Volumes/…), after ~ and symlinks are resolved. Never
    /// ~/Documents, ~/Library, hidden folders or system paths. On this Mac (or with
    /// `remoteAnyFilePath` set) anything goes, as before.
    static func remotePathOK(_ raw: String) -> Bool { remotePathOK(raw, remote: remoteCaller) }
    /// The same for work that ends after the call returned (`remote` = isRemoteCall when it came in).
    static func remotePathOK(_ raw: String, remote: Bool) -> Bool {
        guard remote, !UserDefaults.standard.bool(forKey: "remoteAnyFilePath") else { return true }
        return RemotePaths.allowed(raw, home: NSHomeDirectory())
    }
    private static let pathRefused = "From another device only files in Movies, Pictures, Music, Desktop, Downloads or an external disk"

    /// From another device only network sources for stream inputs (no local files).
    private static func remoteStreamOK(_ s: String) -> Bool {
        guard remoteCaller else { return true }
        let l = s.lowercased()
        return APIRules.plainText(s) && ["rtmp://", "rtmps://", "srt://", "rtsp://", "rtsps://", "http://", "https://", "udp://", "rtp://"]
            .contains { l.hasPrefix($0) }
    }

    /// From another device a snapshot is a file name in ~/Pictures/HongMix (any folder in Value is dropped).
    /// Pressing the same Snapshot key again replaces that file, as in vMix and 2.6.0.
    private static func snapshotPath(_ value: String) -> String?? {
        guard !value.isEmpty else { return .some(nil) }
        guard remoteCaller else { return .some(value) }
        var name = (value.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
        if name.isEmpty || name == "." || name == ".." { return nil }
        if !name.lowercased().hasSuffix(".png") { name += ".png" }
        return .some((("~/Pictures/HongMix" as NSString).expandingTildeInPath as NSString).appendingPathComponent(name))
    }

    /// Main: when the last command came in (#153, autosave).
    static var lastCommand: CFTimeInterval = 0
    /// Main: the operator did something outside the windows (X-Touch, MIDI): controllers and the autosave look at once.
    static func surfaceUsed() { lastCommand = CACurrentMediaTime(); StatePush.shared.wake() }

    static func perform(_ function: String, _ q: [String: String], _ e: SwitcherEngine) -> String? {
        lastCommand = CACurrentMediaTime()
        // a state read right after this command must see it (not every command sends a switch event)
        defer {
            if Thread.isMainThread { APIState.invalidate() }
            StatePush.shared.wake()
        }
        let fn = function.lowercased()
        let input = resolveInput(q["input"], e)
        let value = q["value"] ?? ""
        let durationMs = apiInt(q["duration"] ?? "")
        let title = input as? TitleInput
        func needInput() -> String { "Input not found" }
        // An Input that names nothing must not end up acting on Preview (on air).
        if input == nil {
            let ref = (q["input"] ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            if inputRequired.contains(fn) || (!noInputWords.contains(ref) && actsWithoutInput(fn, q)) { return needInput() }
        }

        // --- Instant Replay (vMix-style Replay… functions)
        if fn == "replaysetsource" {     // HongMix: Input=… (empty/0 = none), Value=CAM 1–4
            guard let k = apiInt(value), (1...ReplaySettings.maxCameras).contains(k) else { return "Value=1…\(ReplaySettings.maxCameras)" }
            guard input != nil || meansNone((q["input"] ?? "").trimmingCharacters(in: .whitespaces)) else { return needInput() }
            ReplayEngine.shared.setSource(k - 1, input?.id)
            return nil
        }
        if fn.hasPrefix("replay") { return ReplayEngine.shared.api(fn, value, q) }
        if fn == "telestratoradd", !remotePathOK(value) { return pathRefused }
        if fn.hasPrefix("telestrator") { return MainActor.assumeIsolated { Telestrator.shared.api(fn, value, e) } }
        if fn.hasPrefix("audioplayer") { return AudioPlayerEngine.shared.api(fn, value) }
        if fn == "clipmarker" { return MainActor.assumeIsolated { ClipStudio.shared.liveMarker(e, value: value) } }
        if fn == "clipstudiotest" { return MainActor.assumeIsolated { ClipStudio.shared.test(value) } }   // test hook
        if fn.hasPrefix("videocue") {   // HongMix: Player = 1, 2, … or Input = a Video Cue input picks the player (else 1)
            if let p = q["player"], !p.isEmpty {
                guard let vc = VideoCueEngine.players.first(where: { $0.number == apiInt(p) }) else { return "No Video Cue player \(p)" }
                return vc.api(fn, value)
            }
            return ((input as? VideoCueInput)?.player ?? .shared).api(fn, value)
        }
        if fn.hasPrefix("multilayout") { return MultiLayoutInput.api(fn, value, input, e) }
        if fn.hasPrefix("guestcall") { return GuestCallEngine.shared.api(fn, value) }   // refused with the option off
        if fn.hasPrefix("intercom") { return IntercomEngine.shared.api(fn, value) }
        if fn.hasPrefix("toolviewer") { return ToolViewerAPI.api(fn, value) }
        if fn.hasPrefix("macro") { return MacroPanel.shared.api(fn, value, e, heldFor: q["duration"].flatMap { apiDouble($0) }.map { $0 / 1000 }) }
        if fn.hasPrefix("script") { return ScriptManager.shared.api(fn, value, e) }
        if fn.hasPrefix("videohub") { return VideohubEngine.shared.api(fn, value, device: q["device"]) }   // Device = number or name, else 1
        if fn.hasPrefix("hyperdeck") { return HyperDeckEngine.shared.api(fn, value, device: q["device"], input: input?.id) }
        // --- ME 2 (Mix=1), Master Overlays, Master FTB
        let me = MixEffectsAPI.perform(fn, q, input: input, durationMs: durationMs, e)
        if me.handled { return me.error }
        if fn.hasPrefix("prompter") { return PrompterEngine.shared.api(fn, value) }
        if fn.hasPrefix("remotestudio") { return e.remoteStudioAPI(fn, value) }

        // --- Transitions by effect name: Fade, Merge, Wipe, Slide, Fly, CrossZoom, Zoom
        if let t = TransitionType.named(function), t != .dip {
            if let i = input { e.setPreview(i.id) }
            e.autoTransition(t, durationMs: durationMs ?? e.defaultTransition.durationMs)
            return nil
        }
        if let n = numberSuffix(fn, "transition") {
            if let i = input { e.setPreview(i.id) }
            e.transition(slot: n)
            return nil
        }
        // Input = media input for the stinger, Value = cut point in ms (optional) — 2.3.5; 2.9.4: SetStinger2…4
        if fn == "setstinger" || numberSuffix(fn, "setstinger") != nil {
            let n = fn == "setstinger" ? 1 : numberSuffix(fn, "setstinger")!
            guard (1...SwitcherEngine.stingerCount).contains(n) else { return "Stinger 1…\(SwitcherEngine.stingerCount)" }
            guard let i = input, i.kind == .media else { return "Input = a media (video) input" }
            e.stingers[n - 1].inputID = i.id
            if let ms = apiInt(value) { e.stingers[n - 1].cutPointMs = max(0, ms) }
            return nil
        }
        if let n = numberSuffix(fn, "stinger") {
            guard (1...SwitcherEngine.stingerCount).contains(n) else { return "Stinger 1…\(SwitcherEngine.stingerCount)" }
            if let i = input { e.setPreview(i.id) }
            e.stinger(n)
            return nil
        }
        if let n = numberSuffix(fn, "settransitionduration") {
            guard let ms = apiInt(value) else { return "Value required" }
            e.transitionSlots[n - 1].durationMs = max(0, ms)
            return nil
        }
        if let n = numberSuffix(fn, "settransitioneffect") {
            guard let t = TransitionType.named(value) else { return "Unknown effect" }
            e.transitionSlots[n - 1].type = t
            return nil
        }
        // --- Overlays: OverlayInputN, …In, …Out, …Off, …Last, …Zoom
        if fn.hasPrefix("overlayinput"), fn != "overlayinputalloff" {
            let rest = fn.dropFirst("overlayinput".count)
            guard let ch = rest.first.flatMap({ Int(String($0)) }), (1...SwitcherEngine.overlayCount).contains(ch) else { return "Bad overlay" }
            switch rest.dropFirst() {
            case "", "zoom":
                guard let i = input else { return needInput() }
                e.toggleOverlay(ch, i.id)
            case "in":
                guard let i = input else { return needInput() }
                e.overlayIn(ch, i.id)
            case "out":
                e.overlayOut(ch)
            case "off":
                e.overlayOffImmediate(ch)
            case "last":
                if let id = e.overlayIDs[ch - 1] { e.overlayIn(ch, id) }
            default:
                return "Unknown overlay function"
            }
            return nil
        }
        // --- Output 2-4 sources
        if let n = numberSuffix(fn, "setoutput"), n >= 2 {
            guard let src = busSource(value, input: input) else { return "Unknown source" }
            e.setBusSource(n, src)
            return nil
        }
        // --- Audio buses by letter: BusAAudio, SetBusAVolume …
        if let r = busFunction(fn) {
            return performBus(r.bus, r.action, value, e)
        }

        switch fn {
        // ===== Transition / switching
        case "cut":
            if let i = input { e.setPreview(i.id) }
            e.cut()
        case "quickplay":
            guard let i = input else { return needInput() }
            e.quickPlay(i.id)
        case "cutdirect", "activeinput":
            guard let i = input else { return needInput() }
            e.cutDirect(i.id)
        case "previewinput":
            guard let i = input else { return needInput() }
            e.setPreview(i.id)
        case "previewinputnext", "previewinputprevious":
            guard !e.inputs.isEmpty else { return "No inputs" }
            let cur = e.number(ofID: e.previewID)
            var n = fn == "previewinputnext" ? cur + 1 : cur - 1
            if n < 1 { n = e.inputs.count }
            if n > e.inputs.count { n = 1 }
            e.setPreview(e.inputs[n - 1].id)
        case "fadetoblack", "ftb":
            e.toggleFTB()
        case "overlayinputalloff":
            e.overlayAllOff()
        case "setfader":
            e.setTBar((dbl(value) ?? 0) / 255.0)

        // ===== Media transport / input properties
        case "play":
            input?.playing = true
        case "pause":
            input?.playing = false
        case "playpause":
            if let i = input { i.playing.toggle() }
        case "restart":
            input?.restart()
        case "loop":
            if let i = input { i.looping.toggle() }
        case "loopon":
            input?.looping = true
        case "loopoff":
            input?.looping = false
        case "setposition":
            guard let i = input, let ms = dbl(value) else { return "Input/Value required" }
            i.seek(seconds: ms / 1000)
        case "setrate", "setrateslowmotion":
            guard let i = input, let r = dbl(value) else { return "Input/Value required" }
            i.rate = max(0.05, min(4, r))
        case "markin":
            guard let i = input else { return needInput() }
            i.markIn = i.position
        case "markout":
            guard let i = input else { return needInput() }
            i.markOut = i.position
        case "markreset":
            input?.markIn = -1
            input?.markOut = -1
        case "markresetin":
            input?.markIn = -1
        case "markresetout":
            input?.markOut = -1
        case "autoplayon": input?.autoPlay = true
        case "autoplayoff": input?.autoPlay = false
        case "autopauseon": input?.autoPause = true
        case "autopauseoff": input?.autoPause = false
        case "autorestarton": input?.autoRestart = true
        case "autorestartoff": input?.autoRestart = false
        case "setinputname":
            guard let i = input, !value.isEmpty else { return "Input/Value required" }
            i.name = value
        case "removeinput":
            guard let i = input else { return needInput() }
            if e.delayInUse(i) { return "Not removed: an output shows this Delay channel, or an input with a Delay in it. Choose another picture for that output first." }
            e.removeInput(i)
        case "moveinput":
            guard let i = input, let to = apiInt(value) else { return "Input/Value required" }
            e.moveInput(from: e.number(of: i) - 1, to: max(0, min(e.inputs.count - 1, to - 1)))
        case "createvirtualinput":     // vMix: Input = the original → a virtual copy (same picture, no 2nd decoder)
            guard let i = input else { return needInput() }
            return e.createVirtualInput(of: i) == nil ? "This input can't have a virtual copy" : nil
        case "addinput":
            return addInput(value, e)
        case "resetinput":
            input?.adjust = VideoAdjust()
        case "mirroron": input?.adjust.mirror = true
        case "mirroroff": input?.adjust.mirror = false
        case "deinterlaceon": input?.adjust.deinterlace = true
        case "deinterlaceoff": input?.adjust.deinterlace = false
        case "sharpenon": input?.adjust.sharpen = true
        case "sharpenoff": input?.adjust.sharpen = false
        case "setalpha":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            i.adjust.alpha = max(0, min(1, v / 255))
        case "setzoom":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            i.adjust.zoom = max(0.01, min(5, v))
            i.adjust.zoomX = 1; i.adjust.zoomY = 1
        case "setzoomx", "setzoomy":       // vMix: horizontal / vertical zoom (1 = 100 %)
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            let z = max(0.01, i.adjust.zoom)
            if fn == "setzoomx" { i.adjust.zoomX = max(0.01, min(5, v)) / z } else { i.adjust.zoomY = max(0.01, min(5, v)) / z }
        case "setpositionfit", "setfitmode":   // HongMix: Value=fit|fill|stretch
            guard let i = input else { return needInput() }
            switch value.lowercased() {
            case "fit", "letterbox": i.adjust.fitMode = 0
            case "fill", "crop": i.adjust.fitMode = 1
            case "stretch": i.adjust.fitMode = 2
            default: return "Value=fit|fill|stretch"
            }
        case "setpanx":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            i.adjust.panX = max(-2, min(2, v))
        case "setpany":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            i.adjust.panY = max(-2, min(2, v))
        case "setcropx1", "setcropx2", "setcropy1", "setcropy2":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            let c = max(0, min(1, v))
            switch fn {
            case "setcropx1": i.adjust.cropL = c
            case "setcropx2": i.adjust.cropR = 1 - c
            case "setcropy1": i.adjust.cropT = c
            default: i.adjust.cropB = 1 - c
            }
        case "setcrop":
            guard let i = input else { return needInput() }
            let v = value.split(separator: ",").compactMap { float($0) }.map { max(0, min(1, $0)) }
            guard v.count == 4 else { return "Value=X1,Y1,X2,Y2" }
            i.adjust.cropL = v[0]; i.adjust.cropT = v[1]; i.adjust.cropR = 1 - v[2]; i.adjust.cropB = 1 - v[3]
        case "colourcorrectionreset", "colorcorrectionreset":   // 2.9.5: US spelling alias (docs/api/CONSISTENCY.md)
            input?.adjust.resetColor()
        case "setccgainr", "setccgaing", "setccgainb", "setccgainrgb",
             "setccgammar", "setccgammag", "setccgammab", "setccgammargb",
             "setccliftr", "setccliftg", "setccliftb", "setccliftrgb":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            applyCC(fn, v, i)
        case "setcchue":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            i.adjust.hue = max(-180, min(180, v))
        case "setccsaturation":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            i.adjust.saturation = max(0, min(3, v))
        case "setccexposure":     // HongMix: Input, Value=stops (-3…3)
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            i.adjust.exposure = max(-3, min(3, v))
        case "setcccontrast", "setcchighlights", "setccshadows", "setccblacks", "setcctemperature", "setcctint":
            // HongMix: Input, Value=-100…100
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            let x = max(-100, min(100, v))
            switch fn {
            case "setcccontrast": i.adjust.contrast = x
            case "setcchighlights": i.adjust.highlights = x
            case "setccshadows": i.adjust.shadows = x
            case "setccblacks": i.adjust.blacks = x
            case "setcctemperature": i.adjust.temperature = x
            default: i.adjust.tint = x
            }
        case "ndiselectsourcebyname":
            guard let i = input, i.kind == .ndi, !value.isEmpty else { return "NDI input/Value required" }
            var c = i.currentConfig()
            c.ndiSource = value
            e.replaceInput(i, with: c)
        case "ndiselectsourcebyindex":
            guard let i = input, i.kind == .ndi, let idx = apiInt(value) else { return "NDI input/Value required" }
            var buf = [CChar](repeating: 0, count: 16384)
            _ = mc_ndi_list_sources(&buf, Int32(buf.count), 0)
            let list = String(cString: buf).split(separator: "\n").map(String.init)
            guard list.indices.contains(idx) else { return "Index out of range" }
            var c = i.currentConfig()
            c.ndiSource = list[idx]
            e.replaceInput(i, with: c)
        case "ndireconnect":                  // HongMix: Input=NDI — fresh receiver now, skipping the retry wait
            guard let n = input as? NDIInput else { return "NDI input required" }
            guard n.reconnect() else { return "NDI receiver not open" }

        case "omtselectsourcebyname":         // HongMix: OMT input, Value=HOST (Source) or omt://host:port
            guard let i = input, i.kind == .omt, !value.isEmpty else { return "OMT input/Value required" }
            var c = i.currentConfig()
            c.omtSource = value
            e.replaceInput(i, with: c)

        // ===== Web Browser input
        case "browsernavigate":
            guard let b = input as? BrowserInput, !value.isEmpty else { return "Browser input/Value required" }
            guard remoteURLOK(value) else { return "Value=http(s) address" }
            b.navigate(value)
        case "browserreload":
            guard let b = input as? BrowserInput else { return "Browser input required" }
            b.reload()
        case "browserback":
            guard let b = input as? BrowserInput else { return "Browser input required" }
            b.goBack()
        case "browserforward":
            guard let b = input as? BrowserInput else { return "Browser input required" }
            b.goForward()
        case "browserkeyboardenabled", "browserkeyboarddisabled", "browsermouseenabled", "browsermousedisabled":
            guard let b = input as? BrowserInput else { return "Browser input required" }
            switch fn {
            case "browserkeyboardenabled": b.keyboardEnabled = true
            case "browserkeyboarddisabled": b.keyboardEnabled = false; b.releaseKeyboard()
            case "browsermouseenabled": b.mouseEnabled = true
            default: b.mouseEnabled = false
            }
        case "browserclick":   // HongMix extension: Value="x,y" normalised 0…1 — same path as a click in Preview
            guard let b = input as? BrowserInput else { return "Browser input required" }
            let p = value.split(separator: ",").compactMap { dbl($0) }
            guard p.count == 2 else { return "Value=x,y (0-1)" }
            b.forwardMouse(.leftMouseDown, at: CGPoint(x: p[0], y: p[1]))
            b.forwardMouse(.leftMouseUp, at: CGPoint(x: p[0], y: p[1]))
        case "browserevaljs":  // HongMix extension (diagnostics): runs JS, result goes to the status line
            guard let b = input as? BrowserInput else { return "Browser input required" }
            b.evalJS(value) { r in e.lastMessage = "JS: " + r }
            // interaction happens in the browser window opened from the input menu

        // ===== Title (GT)
        case "settext", "settextcolour", "settextcolor", "settextvisible", "settextvisibleon", "settextvisibleoff",
             "setimage", "setimagevisible", "setimagevisibleon", "setimagevisibleoff", "setcolor", "setcolour":
            guard let t = title else { return "Title input required" }
            return titleField(fn, t, q, value)
        case "settablepage":      // HongMix extension: Input=title [SelectedName=table field] Value=N (1-based)|Next|Previous
            guard let t = title else { return "Title input required" }
            let name = q["selectedname"]
            guard let idx = t.document.fields.indices.first(where: { i in
                t.document.fields[i].kind == .table && (name == nil || name!.isEmpty
                    || t.document.fields[i].id.caseInsensitiveCompare(name!) == .orderedSame
                    || t.document.fields[i].id.split(separator: ".").first.map(String.init)?.caseInsensitiveCompare(name!) == .orderedSame)
            }) else { return "Table field not found" }
            var doc = t.document
            switch value.lowercased() {
            case "next", "": doc.fields[idx].tablePage += 1
            case "previous", "prev": doc.fields[idx].tablePage -= 1
            default:
                guard let n = apiInt(value), n >= 1 else { return "Value=N|Next|Previous" }
                doc.fields[idx].tablePage = n - 1
            }
            doc.fields[idx].tableFollow = false     // a chosen page wins over "follow the selected row"
            t.document = doc
        case "setcountdown":
            guard let t = title, let s = TitleInput.parseTime(value) else { return "Title input/Value required" }
            t.setCountdown(s)
        case "startcountdown": title?.startCountdown()
        case "stopcountdown": title?.stopCountdown()
        case "pausecountdown": title?.pauseCountdown()
        case "suspendcountdown": title?.suspendCountdown()
        case "adjustcountdown":
            guard let t = title, let s = dbl(value) else { return "Title input/Value required" }
            t.adjustCountdown(by: s)
        case "changecountdown":
            guard let t = title, let s = TitleInput.parseTime(value) else { return "Title input/Value required" }
            t.changeCountdown(to: s)
        case "settickerspeed":
            guard let t = title, let v = dbl(value) else { return "Title input/Value required" }
            t.document.tickerSpeed = max(0, v / 100)
        case "pauserender": title?.renderPaused = true
        case "resumerender": title?.renderPaused = false
        case "selecttitlepreset":
            guard let t = title, let idx = apiInt(value) else { return "Title input/Value required" }
            t.applyPreset(idx)
        case "nexttitlepreset":
            guard let t = title, !t.document.presets.isEmpty else { return "No presets" }
            t.applyPreset((t.document.selectedPreset + 1) % t.document.presets.count)
        case "previoustitlepreset":
            guard let t = title, !t.document.presets.isEmpty else { return "No presets" }
            let n = t.document.presets.count
            t.applyPreset((t.document.selectedPreset - 1 + n) % n)
        case "titlebeginanimation":
            guard let t = title else { return "Title input required" }
            t.beginAnimation(out: value.lowercased().contains("out"))

        // ===== Audio (inputs)
        case "setvolume":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            i.volume = max(0, min(1, v / 100))
        case "setvolumefade":
            guard let i = input else { return needInput() }
            let p = value.split(separator: ",").compactMap { float($0) }
            guard p.count == 2 else { return "Value=Volume,Milliseconds" }
            e.fadeVolume(i, to: p[0] / 100, ms: Int(p[1]))
        case "setvolumechannel1", "setvolumechannel2":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            if fn.hasSuffix("1") { i.channel1 = max(0, min(1, v / 100)) } else { i.channel2 = max(0, min(1, v / 100)) }
        case "setbalance":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            i.balance = max(-1, min(1, v))
        case "setgain":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            i.gainDB = max(0, min(24, v))
        case "setgainchannel1", "setgainchannel2":
            guard let i = input, let v = float(value) else { return "Input/Value required" }
            let lin = powf(10, max(0, min(24, v)) / 20)
            if fn.hasSuffix("1") { i.channel1 = min(lin, 16) } else { i.channel2 = min(lin, 16) }
        case "audio":
            if let i = input { i.muted.toggle() }
        case "audioon":
            input?.muted = false
        case "audiooff":
            input?.muted = true
        case "audioauto":
            if let i = input { i.audioFollowsVideo.toggle() }
        case "audioautoon":
            input?.audioFollowsVideo = true
        case "audioautooff":
            input?.audioFollowsVideo = false
        case "audiobus", "audiobuson", "audiobusoff":
            guard let i = input else { return needInput() }
            let letters = value.isEmpty ? ["M"] : value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            for l in letters {
                guard let b = busIndex(l) else { return "Unknown bus \(l)" }
                let name = AudioBus.all[b]
                switch fn {
                case "audiobuson": i.setBus(name, true)
                case "audiobusoff": i.setBus(name, false)
                default: i.setBus(name, !i.onBus(name))
                }
            }
        case "setaudiochannels":     // HongMix: Input=audio input, Value=13/14 (pair) · 5 (one channel, mono) · 1/2 (default)
            guard let i = input, i.kind == .audio else { return "Audio input required" }
            let v = value.trimmingCharacters(in: .whitespaces)
            let parts = v.split(separator: "/").compactMap { apiInt($0.trimmingCharacters(in: .whitespaces)) }
            var c = i.currentConfig()
            if parts.count == 2, parts[0] >= 1, parts[1] == parts[0] + 1 {
                c.audioChannels = parts[0] == 1 ? nil : AudioChannelPick(first: parts[0] - 1, mono: false)
            } else if parts.count == 1, parts[0] >= 1 {
                c.audioChannels = AudioChannelPick(first: parts[0] - 1, mono: true)
            } else { return "Value=1/2, 13/14 or a single channel (5)" }
            c.audioFX.channelMode = 0
            e.replaceInput(i, with: c)
        case "setbusname", "setbuscolor", "setbuscolour":   // HongMix: Value=bus,name / bus,#RRGGBB ("" = default)
            let p = value.split(separator: ",", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard let b = p.first.flatMap(busIndex), b > 0 else { return "Value=bus (A…G),text" }
            let v = p.count > 1 ? p[1] : ""
            if fn == "setbusname" { e.busSettings[b].name = v } else {
                guard v.isEmpty || HexColor.parse(v) != nil else { return "Color as #RRGGBB" }
                e.busSettings[b].color = v
            }
        case "audiopluginmanager":     // HongMix: opens the Audio Unit plugin manager
            AUPluginManagerWindow.show()
        case "audiopluginadd", "audiopluginremove", "audiopluginbypass", "audiopluginparam", "audiopluginshow":
            // HongMix Audio Units. Input=… for an input, or Value starting with a bus (Master, A…G):
            //   AudioPluginAdd Input=2 Value=aufx:lmtr:appl (or the plugin's name) · AudioPluginRemove Value=Master,1
            //   AudioPluginBypass Input=2 Value=1[,on|off] · AudioPluginParam Input=2 Value=1,cutoff,200 · AudioPluginShow Input=2 Value=1
            var parts = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            var bus: Int? = nil
            if let f = parts.first?.lowercased(), f == "master" || f == "m" { bus = 0; parts.removeFirst() }
            else if let f = parts.first, f.count == 1, let b = busIndex(f.lowercased()), b > 0 { bus = b; parts.removeFirst() }
            guard bus != nil || input != nil else { return "Input=… or Value=bus,…" }
            var fx = bus.map { e.busSettings[$0].fx } ?? input!.audioFX
            if fn == "audiopluginadd" {
                guard let want = parts.first, !want.isEmpty else { return "Value=[bus,]type:subtype:manufacturer or name" }
                let lib = AUPluginLibrary.shared
                if lib.items.isEmpty { lib.refresh() }
                guard let item = lib.item(want) ?? lib.items.first(where: { $0.name.caseInsensitiveCompare(want) == .orderedSame }) else {
                    return "Plugin not found: \(want)"
                }
                guard fx.au.count < 8 else { return "At most 8 Audio Units per strip" }
                fx.au.append(AUPluginSlot(component: item.id, name: item.name, manufacturer: item.manufacturer))
            } else {
                guard let n = parts.first.flatMap({ apiInt($0) }), fx.au.indices.contains(n - 1) else { return "Value=[bus,]slot number (1…\(fx.au.count))" }
                let k = n - 1
                switch fn {
                case "audiopluginremove": fx.au.remove(at: k)
                case "audiopluginshow":            // the plugin's own window
                    AUEditorWindows.open(fx.au[k].id, title: fx.au[k].name)
                    return nil
                case "audiopluginbypass":
                    let v = parts.count > 1 ? parts[1].lowercased() : ""
                    fx.au[k].bypass = v == "on" ? true : v == "off" ? false : !fx.au[k].bypass
                default:
                    guard parts.count == 3, let v = float(parts[2]) else { return "Value=[bus,]slot,parameter,value" }
                    return AUHost.shared.setParameter(fx.au[k].id, parts[1], v)
                }
            }
            if let b = bus { e.busSettings[b].fx = fx } else { input!.audioFX = fx }
        case "pluginon", "pluginoff", "pluginonoff", "setplugin":
            // HongMix plugins (Gate, EQ, Compressor). Input=… for an input, or Value starting with a bus (Master, A…G):
            //   PluginOn Input=2 Value=eq · PluginOff Value=A,comp · SetPlugin Input=2 Value=eq,low,-3 · SetPlugin Value=Master,comp,ratio,4
            var parts = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces).lowercased() }
            var bus: Int? = nil
            if let f = parts.first, f == "master" || f == "m" { bus = 0; parts.removeFirst() }
            else if let f = parts.first, f.count == 1, let b = busIndex(f), b > 0 { bus = b; parts.removeFirst() }
            guard bus != nil || input != nil else { return "Input=… or Value=bus,…" }
            guard let plug = parts.first, ["denoise", "nr", "gate", "eq", "comp", "compressor"].contains(plug) else { return "Plugin: denoise, gate, eq or comp" }
            var fx = bus.map { e.busSettings[$0].fx } ?? input!.audioFX
            if fn == "setplugin" {
                guard parts.count == 3, let v = float(parts[2]) else { return "Value=[bus,]plugin,parameter,value" }
                switch (plug, parts[1]) {
                case ("denoise", "amount"), ("nr", "amount"): fx.denoiseAmount = max(3, min(24, v))
                case ("gate", "threshold"): fx.gateThreshold = max(-80, min(0, v))
                case ("eq", "low"): fx.eqLow = max(-15, min(15, v))
                case ("eq", "mid"): fx.eqMid = max(-15, min(15, v))
                case ("eq", "high"): fx.eqHigh = max(-15, min(15, v))
                case ("comp", "threshold"), ("compressor", "threshold"): fx.compThreshold = max(-60, min(0, v))
                case ("comp", "ratio"), ("compressor", "ratio"): fx.compRatio = max(1, min(20, v))
                default: return "Parameters: denoise amount · gate threshold · eq low/mid/high · comp threshold/ratio"
                }
            } else {
                func set(_ on: inout Bool) { on = fn == "pluginon" ? true : fn == "pluginoff" ? false : !on }
                switch plug {
                case "denoise", "nr": set(&fx.denoiseOn)
                case "gate": set(&fx.gateOn)
                case "eq": set(&fx.eqOn)
                default: set(&fx.compOn)
                }
            }
            if let b = bus { e.busSettings[b].fx = fx } else { input!.audioFX = fx }
        case "setbussend":          // HongMix: Input, Value=bus,level (0…100; 100 = as Master)
            guard let i = input else { return needInput() }
            let p = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard p.count == 2, let b = busIndex(p[0]), b > 0, let v = float(p[1]) else { return "Value=bus (A…G),level (0…100)" }
            var snd = i.send(AudioBus.all[b]); snd.level = max(0, min(1, v / 100)); i.setSend(AudioBus.all[b], snd)
        case "setbussendfollow", "setbussendown":   // HongMix: Input, Value=bus — follow the channel fader / own level
            guard let i = input else { return needInput() }
            guard let b = busIndex(value.trimmingCharacters(in: .whitespaces)), b > 0 else { return "Value=bus (A…G)" }
            var snd = i.send(AudioBus.all[b]); snd.followsFader = fn == "setbussendfollow"; i.setSend(AudioBus.all[b], snd)
        case "solo":
            if let i = input { i.solo.toggle() }
        case "soloon": input?.solo = true
        case "solooff": input?.solo = false
        case "setmastervolume":
            guard let v = float(value) else { return "Value required" }
            e.masterVolume = max(0, min(1, v / 100))
        case "setheadphonesvolume":
            guard let v = float(value) else { return "Value required" }
            e.headphonesVolume = max(0, min(1, v / 100))
        case "masteraudio":
            e.masterMuted.toggle()
        case "masteraudioon":
            e.masterMuted = false
        case "masteraudiooff":
            e.masterMuted = true
        case "audiomixershowhide":
            e.mixerVisible.toggle()

        // ===== Outputs
        case "startstreaming":
            e.setOutputs(kind: .stream, running: true, filter: streamFilter(value))
        case "stopstreaming":
            e.setOutputs(kind: .stream, running: false, filter: streamFilter(value))
        case "startstopstreaming":
            let on = e.outputs.contains { $0.config.kind == .stream && $0.running && (streamFilter(value)?($0) ?? !$0.config.returnFeed) }
            e.setOutputs(kind: .stream, running: !on, filter: streamFilter(value))
        case "startsrtoutput", "stopsrtoutput", "startstopsrtoutput":
            let filter: (OutputChannel) -> Bool = { o in
                srtFilter(value)(o)
            }
            let on: Bool
            switch fn {
            case "startsrtoutput": on = true
            case "stopsrtoutput": on = false
            default: on = !e.outputs.contains { $0.config.kind == .stream && $0.running && filter($0) }
            }
            guard e.outputs.contains(where: { $0.config.kind == .stream && filter($0) }) else { return "No SRT output configured" }
            e.setOutputs(kind: .stream, running: on, filter: filter)
        case "streamingseturl", "streamingsetkey", "streamingsetusername", "streamingsetpassword", "streamingsetverifytls":
            return streamingSet(fn, value, e)
        case "startrecording":
            e.setOutputs(kind: .record, running: true)
        case "stoprecording":
            e.setOutputs(kind: .record, running: false)
        case "startstoprecording":
            e.setOutputs(kind: .record, running: !e.anyRunning(kind: .record))
        case "startexternal":
            for k in OutputKind.external { e.setOutputs(kind: k, running: true) }
        case "stopexternal":
            for k in OutputKind.external { e.setOutputs(kind: k, running: false) }
        case "startstopexternal":
            let on = e.anyExternalRunning
            for k in OutputKind.external { e.setOutputs(kind: k, running: !on) }
        case "startmulticorder":
            e.startMultiCorder()
        case "stopmulticorder":
            e.stopMultiCorder()
        case "startstopmulticorder":
            if e.multiCorderOn { e.stopMultiCorder() } else { e.startMultiCorder() }
        case "pauserecording", "resumerecording", "pauseresumerecording":     // 3.0.7 (HongMix): same file, the pause is not in it
            let rows = e.recordRows.filter { !$0.iso }
            guard !rows.isEmpty else { return "Not recording" }
            e.pauseRecordings(fn == "pauserecording" || (fn == "pauseresumerecording" && rows.contains { $0.pausedSince == nil }), rows)
        case "pausemulticorder", "resumemulticorder", "pauseresumemulticorder":       // Input = that one only
            if input == nil, !(q["input"] ?? "").isEmpty { return needInput() }      // never all of them for a name that is gone
            let rows = e.recordRows.filter { $0.iso && (input == nil || $0.id == input?.id) }
            guard !rows.isEmpty else { return "MultiCorder is not recording" + (input == nil ? "" : " that input") }
            e.pauseRecordings(fn == "pausemulticorder" || (fn == "pauseresumemulticorder" && rows.contains { $0.pausedSince == nil }), rows)
        // Talent Cue (HongMix): timer and messages from Companion / Stream Deck, like the moderator link
        case "talentstart": TalentCue.shared.startTimer()
        case "talentpause": TalentCue.shared.pauseTimer()
        case "talentstartpause":
            if TalentCue.shared.timer.running { TalentCue.shared.pauseTimer() } else { TalentCue.shared.startTimer() }
        case "talentreset": TalentCue.shared.resetTimer()
        case "talentaddtime":                // Value = seconds (negative = less)
            guard let v = float(value) else { return "Value=seconds" }
            TalentCue.shared.timer.add(seconds: Double(v))
        case "talentmessage":                // Value = message number (1-based), 0 = hide
            let t = TalentCue.shared
            guard let n = apiInt(value) else { return "Value=message number (0 = hide)" }
            if n == 0 { t.hideMessage() } else if t.messages.indices.contains(n - 1) { t.show(t.messages[n - 1].id) } else { return "No message \(n)" }
        case "talentblackout", "talentblackouton", "talentblackoutoff":
            TalentCue.shared.blackout = fn == "talentblackouton" ? true : fn == "talentblackoutoff" ? false : !TalentCue.shared.blackout
        case "changesliveon", "changesliveoff", "changesliveonoff":   // HongMix: changes to inputs on air live at once (on) or with the next take (off)
            e.changesDirectLive = fn == "changesliveon" ? true : fn == "changesliveoff" ? false : !e.changesDirectLive
        case "applychanges":                                          // HongMix: waiting changes on air now
            e.applyHeldChanges()
        case "fullscreen":
            FullscreenOutput.shared.toggle(engine: e)
        case "fullscreenon":
            FullscreenOutput.shared.show(engine: e)
        case "fullscreenoff":
            FullscreenOutput.shared.hide()
        case "setoutputfullscreen", "setoutputfullscreen2":
            if let b = busNumber(value), b >= 2 {
                FullscreenOutput.shared.setSource(e.busSources[b - 2], engine: e)
            } else if let src = busSource(value, input: input) {
                FullscreenOutput.shared.setSource(src, engine: e)
            } else {
                return "Value=Output|Preview|MultiView|Clean|Input|Output2…4"
            }
        case "setoutputoverlays":   // HongMix: Value=output (name or number)[,overlays left off] — e.g. Stream,2,3 · Stream (all on)
            let parts = value.split(separator: ",", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard let ref = parts.first, !ref.isEmpty,
                  let o = e.outputs.first(where: { $0.config.name.caseInsensitiveCompare(ref) == .orderedSame })
                    ?? apiInt(ref).flatMap({ e.outputs.indices.contains($0 - 1) ? e.outputs[$0 - 1] : nil }) else {
                return "Output not found"
            }
            if let s = o.config.source, !s.isProgram { return "Output does not show Program" }
            if o.config.source == nil && o.config.bus != 1 { return "Output does not show Program" }
            var m: UInt8 = 0
            for p in parts.dropFirst() where !p.isEmpty {
                guard let n = apiInt(p), (1...8).contains(n) else { return "Overlays 1…8" }
                m |= UInt8(1 << (n - 1))
            }
            o.config.source = m == 0 ? nil : .programWithout(m)
        case "setoutputorientation":  // HongMix: Value=output (name or number),rotation[,h][,v] — e.g. Record,90 or NDI 1,0,h
            let parts = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 2, let rot = apiInt(parts[1]), OutputOrientation.rotations.contains(rot) else {
                return "Value=output,0|90|180|270[,h][,v]"
            }
            guard let o = e.outputs.first(where: { $0.config.name.caseInsensitiveCompare(parts[0]) == .orderedSame })
                    ?? apiInt(parts[0]).flatMap({ e.outputs.indices.contains($0 - 1) ? e.outputs[$0 - 1] : nil }) else {
                return "Output not found: \(parts[0])"
            }
            let flags = Set(parts.dropFirst(2).map { $0.lowercased() })
            DispatchQueue.main.async {
                o.config.orientation = OutputOrientation(rotation: rot, flipH: flags.contains("h"), flipV: flags.contains("v"))
            }
        case "testreframeoutput":    // HongMix test hook: Value=url,aspect(9:16|1:1|original),fill(crop|blur|black)[,height][,fx][,start]
            // adds (or reconfigures) a stream output named "Reframe Test" with a custom URL — 2.8.2
            let p = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard p.count >= 3, let a = OutputAspect(rawValue: p[1]), let fl = OutputFill(rawValue: p[2]) else {
                return "Value=url,9:16|1:1|original,crop|blur|black[,height][,fx][,start]"
            }
            DispatchQueue.main.async {
                let o: OutputChannel
                if let x = e.outputs.first(where: { $0.config.name == "Reframe Test" }) { o = x } else {
                    var c = OutputConfig.defaultConfig(kind: .stream); c.name = "Reframe Test"
                    e.addOutput(c); o = e.outputs.last!
                }
                if o.running { o.stop() }
                o.config.proto = .custom; o.config.customURL = p[0]
                o.config.aspect = a; o.config.fill = fl
                o.config.reframeHeight = p.count > 3 ? apiInt(p[3]) ?? 0 : 0
                o.config.metalFXUpscale = p.contains("fx")
                if p.contains("start") { _ = o.start(format: e.format) }
            }
        case "setoutputcrop":        // HongMix: Value=output,position — a 9:16 / 1:1 crop output's position: left|center|right or 0…1 (live)
            let parts = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let x = ReframeGeometry.position(parts[1]) else {
                return "Value=output,left|center|right|0..1"
            }
            guard let o = e.outputs.first(where: { $0.config.name.caseInsensitiveCompare(parts[0]) == .orderedSame })
                    ?? apiInt(parts[0]).flatMap({ e.outputs.indices.contains($0 - 1) ? e.outputs[$0 - 1] : nil }) else {
                return "Output not found: \(parts[0])"
            }
            DispatchQueue.main.async { o.config.cropX = x }
        case "setcanvas":            // HongMix: Value=WxH[@num/den], e.g. 1080x1920 or 1920x1080@50/1 (outputs must be stopped)
            let v = value.lowercased().replacingOccurrences(of: " ", with: "")
            let parts = v.split(separator: "@")
            let wh = parts.first.map { $0.split(separator: "x").compactMap { apiInt($0) } } ?? []
            guard wh.count == 2 else { return "Value=WxH[@num/den]" }
            var num = e.format.fpsNum, den = e.format.fpsDen
            if parts.count == 2 {
                let fr = parts[1].split(separator: "/").compactMap { apiInt($0) }
                guard fr.count == 2, fr[0] > 0, fr[1] > 0 else { return "Value=WxH[@num/den]" }
                num = fr[0]; den = fr[1]
            }
            guard (1.0...120.0).contains(Double(num) / Double(den)) else { return "Frame rate 1…120" }
            let f = VideoFormat.make(width: wh[0], height: wh[1], fpsNum: num, fpsDen: den)
            let ok = Thread.isMainThread ? e.setFormat(f) : DispatchQueue.main.sync { e.setFormat(f) }
            if !ok { return "Stop all outputs first" }
        case "setoutputsource":   // HongMix: Value=output (name or number),source — source: Output/Output2…4 (bus),
                                  // Preview, Clean, MultiView, MultiView name/number (MultiView2…), or an input (name/number; or Input=)
            let parts = value.split(separator: ",", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 || (parts.count == 1 && input != nil) else { return "Value=output,source" }
            let ref = parts[0]
            guard let o = e.outputs.first(where: { $0.config.name.caseInsensitiveCompare(ref) == .orderedSame })
                    ?? apiInt(ref).flatMap({ e.outputs.indices.contains($0 - 1) ? e.outputs[$0 - 1] : nil }) else {
                return "Output not found: \(ref)"
            }
            let src = parts.count > 1 ? parts[1] : ""
            let low = src.lowercased().replacingOccurrences(of: " ", with: "")
            if low.hasPrefix("output"), let b = busNumber(src) { o.config.bus = b; o.config.source = nil; return nil }
            switch low {
            case "program": o.config.bus = 1; o.config.source = nil; return nil
            case "preview": o.config.source = .preview; return nil
            case "clean", "cleanfeed": o.config.source = .clean; return nil
            case "multiview", "multiview1": o.config.source = .multiview; return nil
            case "me2": o.config.source = .me(2); return nil
            default: break
            }
            if low.hasPrefix("multiview"), let n = apiInt(low.dropFirst(9)), e.multiViews.indices.contains(n - 1) {
                o.config.source = n == 1 ? .multiview : .multiviewID(e.multiViews[n - 1].id); return nil
            }
            if let k = e.multiViews.firstIndex(where: { $0.name.caseInsensitiveCompare(src) == .orderedSame }) {
                o.config.source = k == 0 ? .multiview : .multiviewID(e.multiViews[k].id); return nil
            }
            guard let i = src.isEmpty ? input : resolveInput(src, e) else { return "Source not found: \(src)" }
            o.config.source = .input(i.id)
        case "setoutputexternal2":
            guard let b = busNumber(value) else { return "Value=Output|Output2|Output3|Output4" }
            let ext = e.outputs.filter { $0.config.kind.isExternal }
            guard ext.count >= 2 else { return "Second NDI/OMT/DeckLink output not configured" }
            ext[1].config.bus = b
        case "snapshot":
            guard let path = snapshotPath(value) else { return "Value=file name" }
            return e.snapshot(path: path) == nil ? "Snapshot failed" : nil
        // ===== Data Sources (vMix: DataSourceSelectRow Value=Name,Table,Index · Next/PreviousRow Value=Name,Table)
        case "datasourceselectrow", "datasourcenextrow", "datasourcepreviousrow", "datasourceautonexton",
             "datasourceautonextoff", "datasourceautonextonoff", "datasourceloopon", "datasourceloopoff", "datasourcelooponoff",
             "datasourcetransposeon", "datasourcetransposeoff",
             "datasourcerefresh", "datasourcefreezeon", "datasourcefreezeoff", "datasourcefreezeonoff",
             "datasourcekeeplaston", "datasourcekeeplastoff", "datasourcekeeplastonoff":
            let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if fn == "datasourcerefresh", parts.isEmpty { e.dataSources.refreshAll(); break }     // no name = every source
            guard let n = parts.first, let src = e.dataSources.source(named: n) else { return "Data source not found" }
            switch fn {
            case "datasourceselectrow":
                guard let idx = parts.last.flatMap({ apiInt($0) }) else { return "Value=Name,Table,Index" }
                e.dataSources.select(src, row: idx)
            case "datasourcenextrow": e.dataSources.step(src, by: 1)
            case "datasourcepreviousrow": e.dataSources.step(src, by: -1)
            case "datasourceautonexton": src.config.autoNext = true
            case "datasourceautonextoff": src.config.autoNext = false
            // HongMix: Loop (auto next back to the first row) and rows ↔ columns
            case "datasourceloopon": src.config.loop = true
            case "datasourceloopoff": src.config.loop = false
            // 3.0.0: refresh now · freeze while on air · keep the last value when a refresh fails
            case "datasourcerefresh": e.dataSources.refresh(src)
            case "datasourcefreezeon": src.config.freezeOnAir = true
            case "datasourcefreezeoff": src.config.freezeOnAir = false; e.dataSources.apply()
            case "datasourcefreezeonoff":
                src.config.freezeOnAir.toggle()
                if !src.config.freezeOnAir { e.dataSources.apply() }
            case "datasourcekeeplaston": src.config.keepLast = true; e.dataSources.apply()
            case "datasourcekeeplastoff": src.config.keepLast = false; e.dataSources.apply()
            case "datasourcekeeplastonoff": src.config.keepLast.toggle(); e.dataSources.apply()
            case "datasourcelooponoff": src.config.loop.toggle()
            case "datasourcetransposeon", "datasourcetransposeoff":
                src.config.transpose = fn == "datasourcetransposeon"
                src.fetch { e.dataSources.select(src, row: src.config.row) }
            default: src.config.autoNext.toggle()
            }
        case "setlayer", "setmultiviewoverlay":   // vMix: Input=target Value="LayerNumber,InputRef" (empty ref clears)
            guard let i = input else { return needInput() }
            let parts = value.split(separator: ",", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard let n = apiInt(parts.first ?? ""), (1...10).contains(n) else { return "Value=LayerNumber,Input" }
            let arg = parts.count > 1 ? parts[1] : ""
            let ref = resolveInput(arg, e)?.id
            if ref == nil && !meansNone(arg) { return "Input not found: \(arg)" }
            if let r = ref, loops(r, in: i.id, e) { return "An input can't be its own layer (also not through another input's layers)" }
            if let r = ref, e.input(withID: r)?.neverOnAir == true { return "Input is never on air (MultiView / monitor only)" }
            while i.layers.count < n { i.layers.append(InputLayer(x: 0.6, y: 0.6, w: 0.3, h: 0.3)) }
            i.layers[n - 1].inputID = ref
        case "layerlayout":       // HongMix extension: Input=target Value=quad|nine|split2|onePlus3|pipBR …
            if value.lowercased() == "none", let i = input { i.layers = []; return nil }
            guard let i = input, let layout = LayerLayout(rawValue: value) else { return "Value=" + LayerLayout.allCases.map(\.rawValue).joined(separator: "|") }
            let rects = layout.rects(gap: 0.01)
            var out: [InputLayer] = []
            for (k, r) in rects.enumerated() {
                var l = k < i.layers.count ? i.layers[k] : InputLayer(x: 0, y: 0, w: 0, h: 0)
                l.x = r.0; l.y = r.1; l.w = r.2; l.h = r.3; l.fill = r.4
                out.append(l)
            }
            var pool = e.inputs.filter { c in !loops(c.id, in: i.id, e) && !c.kind.isAudioOnly && !out.contains { $0.inputID == c.id } }
            for k in out.indices where out[k].inputID == nil && !pool.isEmpty { out[k].inputID = pool.removeFirst().id }
            i.layers = out
        // HongMix auto ducking
        case "duckingon": e.ducking.enabled = true
        case "duckingoff": e.ducking.enabled = false
        case "setducktrigger", "setducked":      // Input=…, Value=On/Off
            guard let i = input else { return needInput() }
            let on = value.isEmpty || ["on", "true", "1"].contains(value.lowercased())
            if fn == "setducktrigger" { i.audioFX.duckTrigger = on } else { i.audioFX.ducked = on }
        case "setrecordaudiotracks":   // HongMix multitrack: Value=buses for extra tracks, e.g. "AB" ("" = off)
            let v = AudioBus.all.filter { value.uppercased().contains($0) }.joined()
            // the file's track count is fixed at start: "AB" → "B" would put bus B on A's track
            guard !e.outputs.contains(where: { $0.running && $0.config.kind == .record }) else { return outputBusy }
            for o in e.outputs where o.config.kind == .record { o.config.extraAudioBuses = v }
        case "setrecordingformat":     // HongMix: Value=[recording name,]format — Project, 1080p, 720p50, 1080p25 …
                                       // (only smaller than the project; frame rate = project or half). Applies from the next start.
            let parts = value.split(separator: ",", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
            let recs = e.outputs.filter { $0.config.kind == .record }
            let targets = parts.count == 2 ? recs.filter { $0.config.name.caseInsensitiveCompare(parts[0]) == .orderedSame } : recs
            guard !targets.isEmpty else { return parts.count == 2 ? "Recording not found: \(parts[0])" : "No recording output" }
            let f = (parts.last ?? "").lowercased().replacingOccurrences(of: " ", with: "")
            var height = 0, div = 1
            if f != "project" && !f.isEmpty {
                let hp = f.split(separator: "p", maxSplits: 1, omittingEmptySubsequences: false)
                guard let h = apiInt(hp[0]), h > 0 else { return "Value=[name,]Project|1080p|720p50 …" }
                guard h <= e.format.height, [2160, 1440, 1080, 720, 540].contains(h) || h == e.format.height else {
                    return "Height \(h) not possible (project is \(e.format.height)p; 2160/1440/1080/720/540, only smaller)"
                }
                height = h == e.format.height ? 0 : h
                if hp.count > 1, !hp[1].isEmpty {
                    guard let fps = dbl(hp[1]) else { return "Value=[name,]Project|1080p|720p50 …" }
                    if abs(fps - e.format.fps) < 0.6 { div = 1 }
                    else if e.format.fps >= 47.9, abs(fps - e.format.fps / 2) < 0.6 { div = 2 }
                    else if e.format.fps >= 47.9 { return String(format: "Frame rate: %.2f or %.2f", e.format.fps, e.format.fps / 2) }
                    else { return String(format: "Frame rate: %.2f (half only from 50p projects)", e.format.fps) }
                }
            }
            for o in targets { o.config.outHeight = height; o.config.fpsDivisor = div }
        // LUT
        case "setlut":            // Input=…, Value=/path/file.cube ("" = off)
            guard let i = input else { return needInput() }
            guard remotePathOK(value) else { return pathRefused }
            i.lutPath = (value as NSString).expandingTildeInPath
        case "setlutstrength":    // Value=0…1
            guard let i = input, let v = float(value) else { return "Input + Value=0…1" }
            i.lutStrength = max(0, min(1, v))
        // Live captions (HongMix)
        case "startcaptions": e.captions.start()
        case "stopcaptions": e.captions.stop()
        case "startstopcaptions": if e.captions.running { e.captions.stop() } else { e.captions.start() }
        case "captionstest": e.captions.sendTest()
        case "clearcaptions": e.captions.clearCaptions()
        case "setcaptionlayout":     // Value=right|bottom|band
            let v = value.lowercased()
            guard ["right", "bottom", "band"].contains(v) else { return "Value=right|bottom|band" }
            e.captions.settings.style = e.captions.settings.style.applying(preset: v)
        case "captionlabelon", "captionlabeloff", "captionlabelonoff":
            e.captions.settings.style.labelShow = fn == "captionlabelon" ? true : (fn == "captionlabeloff" ? false : !e.captions.settings.style.labelShow)
        case "setcaptionlines", "setcaptionsize", "setcaptionletterspacing", "setcaptionlinespacing", "setcaptionchars":
            guard let v = dbl(value) else { return "Value=number" }
            var st = e.captions.settings.style
            switch fn {
            case "setcaptionlines": st.lines = max(1, min(6, Int(v))); st.preset = "custom"
            case "setcaptionsize": st.fontSize = max(16, min(96, v)); st.preset = "custom"
            case "setcaptionletterspacing": st.letterSpacing = max(-4, min(16, v))
            case "setcaptionlinespacing": st.lineHeight = max(90, min(200, v)); st.preset = "custom"
            default: st.lineChars = max(6, min(40, Int(v))); st.preset = "custom"
            }
            e.captions.settings.style = st
        // AI background removal (HongMix)
        case "backgroundremovalon", "backgroundremovaloff", "backgroundremovalonoff":
            guard let i = input else { return needInput() }
            i.bgRemoval.enabled = fn == "backgroundremovalon" ? true : (fn == "backgroundremovaloff" ? false : !i.bgRemoval.enabled)
        case "setbackgroundremoval":   // Input=…, Value=transparent|blur|image[,fast|balanced|accurate]
            guard let i = input else { return needInput() }
            let parts = value.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if let b = parts.first, ["transparent", "blur", "image"].contains(b) { i.bgRemoval.background = b }
            if parts.count > 1 { i.bgRemoval.quality = ["fast": 0, "balanced": 1, "accurate": 2][parts[1]] ?? i.bgRemoval.quality }
            i.bgRemoval.enabled = true
        case "rundownnext":       // HongMix rundown: NEXT / PREVIOUS / GO Value=n (1-based) / RESET
            e.rundown.next(e)
        case "rundownprevious":
            e.rundown.previous(e)
        case "rundowngo":
            guard let n = apiInt(value) else { return "Value=item number" }
            e.rundown.go(n - 1, e)
        case "rundownreset":
            e.rundown.reset()
        case "setdelay":          // HongMix: Value=seconds — broadcast delay of stream + record outputs (applies on next start)
            guard let v = apiInt(value), v >= 0 else { return "Value=seconds" }
            let sec = min(v, OutputConfig.maxDelaySeconds)
            for o in e.outputs where o.config.kind == .stream || o.config.kind == .record { o.config.delaySeconds = sec }
        case "delaydump":         // HongMix: dump the broadcast delay of every running delayed output
            for o in e.outputs where o.running && o.runOrStored.delaySeconds > 0 { o.dumpDelay() }
        case "scheduleadd":       // HongMix extension: Value="HH:MM[:SS],Function[,Input[,Value]]" (daily)
            let parts = value.split(separator: ",", maxSplits: 3, omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
            let t = (parts.first ?? "").split(separator: ":").compactMap { apiInt($0) }
            guard parts.count >= 2, t.count >= 2, (0...23).contains(t[0]), (0...59).contains(t[1]) else { return "Value=HH:MM[:SS],Function[,Input[,Value]]" }
            if let refused = storeRefused(parts[1]) { return refused }
            var a = ScheduledAction()
            a.hour = t[0]; a.minute = t[1]; a.second = t.count > 2 ? min(59, max(0, t[2])) : 0
            a.function = parts[1]
            if parts.count > 2 { a.input = parts[2] }
            if parts.count > 3 { a.value = parts[3] }
            a.name = q["selectedname"] ?? ""
            e.scheduler.actions.append(a)
        case "scheduleremove":    // HongMix extension: Value=name or index (1-based); empty = all
            if value.isEmpty { e.scheduler.actions.removeAll() }
            else if let n = apiInt(value), n >= 1, n <= e.scheduler.actions.count { e.scheduler.actions.remove(at: n - 1) }
            else { e.scheduler.actions.removeAll { $0.name == value } }
        case "setbackupinput":    // HongMix extension: Input=live input, Value=backup input ("" = none)
            guard let i = input else { return needInput() }
            let arg = value.trimmingCharacters(in: .whitespaces), backup = resolveInput(arg, e)?.id
            if backup == nil && !meansNone(arg) { return "Input not found: \(arg)" }
            i.backupInputID = backup
        // HongMix: module columns in the main window (ModuleLayout.swift). Value=videoCue|talentCue|scoreboard|replay|ptz
        case "moduleadd", "moduleclose", "moduletoggle":
            guard let k = ModuleKind.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(value) == .orderedSame }) else {
                return "Value=" + ModuleKind.allCases.map(\.rawValue).joined(separator: "|")
            }
            let open = e.bottomLayout.modules.last { $0.kind == k }
            if fn == "moduleclose" || (fn == "moduletoggle" && open != nil) {
                if let m = open { e.bottomLayout.remove(m.id) }
            } else {
                guard e.bottomLayout.canAdd(k) else { return "Already open" }
                e.bottomLayout.add(k)
            }
        // HongMix: scoreboard titles (Scoreboard module). Input=title.
        //   ScoreboardScore Value=A,+1 | B,-1 | A,7 (set) · ScoreboardPeriod Value=+1 | -1 | 3 · ScoreboardReset
        //   ScoreboardClock Value=start | stop | startstop | reset | set,10:00 | up | down
        case "scoreboardscore", "scoreboardperiod", "scoreboardclock", "scoreboardreset":
            guard let t = input as? TitleInput else { return "Input=scoreboard title" }
            let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            func apply(_ field: String, _ v: String) -> String? {
                if v.hasPrefix("+") || v.hasPrefix("-"), let d = apiInt(v) { ScoreboardClocks.add(t, field, d); return nil }
                guard let n = apiInt(v), n >= 0 else { return "Value: +N, -N or N" }
                ScoreboardClocks.setField(t, field, String(n)); return nil
            }
            switch fn {
            case "scoreboardscore":
                guard parts.count == 2, ["A", "B"].contains(parts[0].uppercased()) else { return "Value=A|B,+N|-N|N" }
                return apply("Score\(parts[0].uppercased()).Text", parts[1])
            case "scoreboardperiod": return apply("Period.Text", parts.first ?? "+1")
            case "scoreboardreset": ScoreboardClocks.shared.resetAll(t)
            default:
                let c = ScoreboardClocks.shared
                switch parts.first?.lowercased() ?? "" {
                case "start": if !c.clock(t.id).running { c.startStop(t.id) }
                case "stop": if c.clock(t.id).running { c.startStop(t.id) }
                case "startstop": c.startStop(t.id)
                case "reset": c.reset(t.id)
                case "set":
                    guard parts.count == 2, let sec = ScoreMath.seconds(parts[1]) else { return "Value=set,10:00" }
                    c.set(t.id, seconds: sec)
                case "up": c.setCountUp(t.id, true)
                case "down": c.setCountUp(t.id, false)
                default: return "Value=start|stop|startstop|reset|set,10:00|up|down"
                }
            }
        case "setmixerwidth":     // HongMix: Value=width in points, empty / auto = automatic
            guard let m = e.bottomLayout.mixer else { return "Audio mixer hidden" }
            e.bottomLayout.update(m.id) { if let v = dbl(value) { $0.width = max($0.kind.minWidth, v); $0.auto = false } else { $0.auto = true } }
        case "datasourceadd":     // HongMix extension: Value="Name,URL-or-path"
            let parts = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { return "Value=Name,URL" }
            guard remoteURLOK(parts[1]) else { return "Value=Name,http(s) address" }
            var cfg = DataSourceConfig(name: parts[0], url: parts[1])
            cfg.addedRemotely = remoteCaller
            e.dataSources.add(cfg)
        case "datasourcebind":    // HongMix extension: Input=title SelectedName=field
                                  // Value="Name,ColumnIndex-or-ColumnName[,text|image|color|visible|table[,+N|-N|N]]"
                                  // Format="Naam: {0}" (text; {0} = the cell, {Column} = another column of the row)
                                  // (row: +N / -N = selected row plus N, N = always row N (1-based); default: selected)
            let parts = value.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let t = title, let f = q["selectedname"], (2...4).contains(parts.count), !parts[1].isEmpty,
                  let src = e.dataSources.source(named: parts[0]) else {
                return "Input, SelectedName, Value=Name,Column[,text|image|color|visible|table[,+N|N]]"
            }
            var b: DataBinding
            if let col = apiInt(parts[1]) {
                b = DataBinding(inputID: t.id, fieldID: f, sourceID: src.id, column: col)
            } else {          // by column name: followed when the columns move
                b = DataBinding(inputID: t.id, fieldID: f, sourceID: src.id, column: 0)
                b.columnName = parts[1]
                b.column = b.resolvedColumn(headers: src.headers)
            }
            if let fm = q["format"] { b.format = fm }
            if let sep = q["separator"] { b.separator = sep }
            if parts.count > 2, !parts[2].isEmpty {
                guard let target = DataTarget(rawValue: parts[2].lowercased()) else { return "Target: text|image|color|visible|table|allrows" }
                b.target = target
            }
            if parts.count > 3 {
                guard let row = DataBinding.row(parts[3]) else { return "Row: +N, -N or N (1-based)" }
                (b.rowMode, b.rowOffset, b.fixedRow) = row
            }
            e.dataSources.bindings.append(b)
            e.dataSources.apply()
        case "titlebindfield":    // 3.0.0: Input=title SelectedName=field Value="Source[,Column]" [Format="{{country}} · {{chips}}"] [NumberFormat=true]
                                  // links the field to a column and / or a template (the field kind decides what it drives); re-links an existing link
            let parts = value.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let t = title, let f = q["selectedname"], (1...2).contains(parts.count), !parts[0].isEmpty,
                  let src = e.dataSources.source(named: parts[0]),
                  let field = t.document.fields.first(where: { $0.id == f }) else {
                return "Input, SelectedName=field, Value=Source[,Column], [Format], [NumberFormat]"
            }
            var col = 0
            if parts.count == 2, !parts[1].isEmpty {
                if let n = apiInt(parts[1]) { col = n } else if let i = src.headers.firstIndex(where: {
                    $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(parts[1]) == .orderedSame }) { col = i }
                else { return "Column not found" }
            } else if q["format"] == nil && field.kind != .table { return "Value=Source,Column (or Format=template)" }
            e.dataSources.setLink(input: t.id, field: f, kind: field.kind, source: src, column: col,
                                  template: q["format"] ?? "", numberFormat: ["1", "true", "on", "yes"].contains((q["numberformat"] ?? "").lowercased()))
        case "titleholdplay":     // 3.0.1 QC hook: Input=title Value=1|0 — every video field: play IN→OUT on air (1) or freeze on IN (0)
            guard let t = title, ["0", "1"].contains(value) else { return "Input=title, Value=1|0" }
            var d = t.document
            for i in d.fields.indices where d.fields[i].kind == .video { d.fields[i].mediaHoldPlay = value == "1" }
            t.document = d
        case "titleunbindfield":  // 3.0.0: Input=title SelectedName=field — back to direct input (the text stays)
            guard let t = title, let f = q["selectedname"] else { return "Input, SelectedName=field" }
            e.dataSources.unlink(input: t.id, field: f)
        case "titleapplypendingrow":   // 3.0.0: Input=title — a frozen on-air title takes the row that waits (explicit, no confirm)
            guard let t = title else { return needInput() }
            guard e.dataSources.sources(of: t.id).contains(where: { e.dataSources.pendingRow($0, title: t.id) != nil }) else { return "No pending row" }
            e.dataSources.applyPending(title: t.id)
        case "titlesetrow", "titlenextrow", "titleprevrow":   // 3.0.0: Input=title [Value=row (1-based)]: every source the title reads moves
            guard let t = title else { return needInput() }
            guard !e.dataSources.sources(of: t.id).isEmpty else { return "Title has no data link" }
            switch fn {
            case "titlesetrow":
                guard let r = apiInt(value), r >= 1 else { return "Value=row (1-based)" }
                e.dataSources.selectTitleRow(t.id, row: r - 1)
            case "titlenextrow": e.dataSources.stepTitle(t.id, by: 1)
            default: e.dataSources.stepTitle(t.id, by: -1)
            }
        // HongMix test extensions (window behaviour checks)
        case "mainwindowfullscreen":   // Value=on|off|toggle — macOS full screen of the switcher window
            guard let w = FullscreenOutput.switcherWindow else { return "No main window" }
            let isFS = w.styleMask.contains(.fullScreen)
            let want = value.lowercased() == "on" ? true : (value.lowercased() == "off" ? false : !isFS)
            if want != isFS { w.toggleFullScreen(nil) }
        case "displayoutputmode":      // Value=window|fullscreen
            guard let m = DisplayOutputMode(rawValue: value.lowercased()) else { return "Value=window|fullscreen" }
            FullscreenOutput.shared.setMode(m, engine: e)
        case "setmulticorder":         // HongMix extension: Input, Value=on|off — "MultiCorder 녹화" checkbox
            guard let i = input else { return needInput() }
            i.multiCorder = value.lowercased() != "off"
        // HongMix MIDI extensions (MIDIControl.swift)
        case "midilearn":        // Value=Function|Input|Value — next MIDI message maps to it ("" / cancel = stop)
            if let fn = value.split(separator: "|").first, let refused = storeRefused(String(fn)) { return refused }
            return e.midi.apiLearn(value)
        case "midienable":       // Value=on|off (empty = toggle)
            let v = value.lowercased()
            e.midi.enabled = v == "on" || v == "true" || v == "1" ? true : (v == "off" || v == "false" || v == "0" ? false : !e.midi.enabled)
        case "testreplacefile":        // HongMix test hook: Input, Value=path — the Finder ⌘-drop replace (asks first)
            guard let i = input, !value.isEmpty else { return "Input, Value=path" }
            let u = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
            DispatchQueue.main.async { FileDrop.replace(i, with: u, engine: e) }
        case "displayoutputdisplay":   // Value=CGDirectDisplayID (0 = automatic) — which monitor Display uses
            guard let id = UInt32(value) else { return "Value=displayID (0 = automatic)" }
            FullscreenOutput.shared.setDisplay(id, engine: e)
        case "recorddiskwarning":      // HongMix: Value=10|30|60|0 — warn when recording time left drops below (0 = off)
            guard let m = apiInt(value), RecordingSafety.warnOptions.contains(m) else { return "Value=10|30|60|0" }
            e.recordingSafety.warnMinutes = m
        case "recordpausereminder":    // 3.0.7, HongMix: Value=minutes, says once that a recording is still paused (0 = never)
            guard let m = apiInt(value), RecordingSafety.pauseOptions.contains(m) else { return "Value=5|10|20|30|60|0" }
            e.recordingSafety.pauseMinutes = m
        case "setrecordbackup":        // HongMix: Value=folder ("" = off) — backup recording of every record output (next start)
            guard remotePathOK(value) else { return pathRefused }
            for o in e.outputs where o.config.kind == .record { o.config.backupFolder = value }
        case "setrecordspill":         // HongMix: Value=on|off[,folder] — continue on another disk when full (next start)
            let parts = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let on = (parts.first ?? "").lowercased() == "on"
            if parts.count > 1 { guard remotePathOK(parts[1]) else { return pathRefused } }
            for o in e.outputs where o.config.kind == .record {
                o.config.spillToBackupWhenFull = on
                if parts.count > 1 { o.config.spillFolder = parts[1] }
            }
        // ===== Photos / PDF Slides (SlideInputs.swift): vMix NextPicture / PreviousPicture (SelectIndex above)
        case "nextpicture", "previouspicture":
            // no Input (e.g. a keyboard shortcut left on "none"): the Photos / PDF input on Program, else in Preview
            let target = input ?? [e.programID, e.previewID].compactMap { $0.flatMap { e.input(withID: $0) } }
                .first { $0 is SlideDeckInput }
            guard let s = target as? SlideDeckInput else { return target == nil ? needInput() : "Input is not Photos / PDF Slides" }
            if fn == "nextpicture" { s.next() } else { s.previous() }
        case "virtualsetpresenter":    // HongMix extension: Input (Virtual Set), Value=presenter input (empty/0 = none)
            guard let v = input as? VirtualSetInput else { return input == nil ? needInput() : "Input is not a Virtual Set" }
            if value.isEmpty || value == "0" { v.virtualSet.presenterInputID = nil }
            else if let p = resolveInput(value, e), p.id != v.id { v.virtualSet.presenterInputID = p.id }
            else { return "Input not found: \(value)" }
        case "virtualsetpreset":       // HongMix extension: Input (Virtual Set), Value=centre|leftThird|rightThird|full
            guard let v = input as? VirtualSetInput else { return input == nil ? needInput() : "Input is not a Virtual Set" }
            guard let p = VirtualSetPreset.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(value) == .orderedSame }) else {
                return "Value=centre|leftThird|rightThird|full"
            }
            v.applyPreset(p)
        case _ where fn.hasPrefix("ccu"):   // 2.9.6 CCU panel (CCUAPI.swift)
            return CCUEngine.shared.api(fn, value: value, input: input, engine: e)
        case _ where fn.hasPrefix("virtualptz"):   // 3.0.0 Virtual PTZ (VirtualPTZ.swift)
            return VirtualPTZEngine.shared.api(fn, value: value, input: input, engine: e)
        case _ where fn.hasPrefix("ptz"):   // vMix PTZ… functions + HongMix PTZPresetRecall/Store (PTZ.swift)
            return PTZManager.shared.api(fn, value: value, input: input, engine: e)
        case "desktopcaptureaudio":    // HongMix extension: Input (Desktop Capture), Value=on|off (empty = toggle)
            guard let i = input else { return needInput() }
            guard i.kind == .screen else { return "Input is not a Desktop Capture" }
            let on: Bool
            switch value.lowercased() {
            case "on", "true", "1": on = true
            case "off", "false", "0": on = false
            case "": on = !i.config.captureAudio
            default: return "Value=on|off"
            }
            guard on != i.config.captureAudio else { return nil }
            var c = i.currentConfig()
            c.captureAudio = on
            e.replaceInput(i, with: c)      // capture restarts with the new setting, like other source changes
        case "relaunchchromekeepdrawing": // HongMix extension: Value=confirm [, Browser=chrome|edge|brave]
            // Quits the operator's browser (tabs are restored), so it must be asked for explicitly.
            guard value.lowercased() == "confirm" else {
                return "This quits and relaunches the browser (tabs are restored) so hidden windows keep drawing. Call again with Value=confirm"
            }
            let id: String?
            switch (q["browser"] ?? "").lowercased() {
            case "": id = nil
            case "chrome": id = "com.google.Chrome"
            case "edge": id = "com.microsoft.edgemac"
            case "brave": id = "com.brave.Browser"
            default: return "Browser=chrome|edge|brave"
            }
            ChromeKeepAlive.relaunch(bundleID: id) { result in e.lastMessage = result.message }
        case "outputwindowfill":       // green button of the output window
            FullscreenOutput.shared.testFill()
        case "outputwindowzoombutton": // real click on the output window's green button
            return FullscreenOutput.shared.testClickZoomButton() ? nil : "No output window"
        case "outputwindowsystemfullscreen": // ⌃⌘F / Window › Enter Full Screen on the output window
            FullscreenOutput.shared.testToggleSystemFullScreen()
        case "outputwindowexit":       // Esc on the output window
            FullscreenOutput.shared.testExit()
        case "testscreenschanged":     // test hook: macOS "screen parameters changed" (Dock, wake, plug…) — 2.3.4
            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        // ===== Monitor outputs (HongMix): Value = monitor number[,source]; source Output|Preview|Clean|MultiView|Off|input
        case "setmonitoroutput", "monitoroutput":
            let p = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let n = p.first.flatMap({ apiInt($0) }) else { return "Value=monitor[,Output|Preview|Clean|MultiView|Aux1–3|Off|input]" }
            var src: BusSource?
            if p.count > 1 {
                if p[1].lowercased() == "off" { src = nil }
                // HongMix: Aux1–3 = follow Output 2–4 (OutputN copies its source once, as before)
                else if p[1].lowercased().hasPrefix("aux"), let k = apiInt(p[1].dropFirst(3)), (1...3).contains(k) { src = .output(k + 1) }
                else if let b = busNumber(p[1]), b >= 2 { src = e.busSources[b - 2] }
                else if let s = busSource(p[1], input: resolveInput(p[1], e)) { src = s }
                else { return "Unknown source \(p[1])" }
            } else if let i = input { src = .input(i.id) } else { src = .program }
            return DisplayMap.shared.set(source: src, monitor: n) ? nil : "Monitor \(n) not connected (or it is the switcher's screen)"
        case "monitoroutputoff":
            guard let n = apiInt(value) else { return "Value=monitor" }
            return DisplayMap.shared.set(source: nil, monitor: n) ? nil : "Monitor \(n) not connected"
        case "identifymonitors":
            DisplayMap.shared.identify()
        // ===== Do Not Disturb (HongMix)
        case "donotdisturbon": FocusGuard.shared.set(on: true)
        case "donotdisturboff": FocusGuard.shared.set(on: false)
        case "donotdisturbonoff": FocusGuard.shared.toggle()
        case "showfocusapproval": FocusGuard.shared.askApproval()   // HongMix test hook (screenshots): the approval sheet
        case "startupcheck", "showstartupcheck": StartupCheckWindow.show(engine: e)
        // HongMix test hooks (3.0.1 start-window QC): save / open a project at Value=path without the file panels,
        // through the same steps as File › Save / Open (recent list, last-opened time, program thumbnail)
        case "testsaveproject":
            guard value.hasPrefix("/"), let data = ProjectIO.encode(e) else { return "Value=/path/name.bmix" }
            let u = URL(fileURLWithPath: value)
            do { try data.write(to: u, options: .atomic) } catch { return "not saved: \(error.localizedDescription)" }
            RecentProjects.add(u); RecentProjects.saveThumbnail(e, for: u)
        case "testclosebutton":  // HongMix test hook (#139 QC): clicks the switcher's red close button
            guard let b = SwitcherCloseButton.switcher?.standardWindowButton(.closeButton) else { return "no switcher window" }
            b.performClick(nil)
        case "testreopen":       // HongMix test hook (#139 QC): what a Dock-icon click does → "shown" / "nothing to show"
            return SwitcherCloseButton.showSwitcher() ? "shown" : "nothing to show"
        case "testclipclock":    // HongMix test hook (3.0.2 QC): Value=mode,phase us,drift ppm (mc_input_test_clip_clock)
            let v = value.split(separator: ",").compactMap { Int32($0) }
            guard v.count == 3 else { return "Value=mode,phase,ppm" }
            mc_input_test_clip_clock(v[0], v[1], v[2])
            return nil
        case "testreplaytrace":  // HongMix test hook (3.0.2 QC): Value=start | <path> (CSV: pick / hook / show, time, frame)
            if value.lowercased() == "holes" { return ReplayEngine.shared.qcHoles() }
            if value == "size" { return ReplayEngine.shared.qcSize }
            if value.hasPrefix("freegb=") {        // freegb=<GB that look free now> (it goes on changing with the disk), freegb=real
                ReplayEngine.qcFreeOffset = apiDouble(value.dropFirst(7)).map {
                    Int64($0 * 1e9) - (OutputConfig.freeSpace(at: ReplayEngine.shared.settings.folderPath) ?? 0) } ?? 0
                return "set"
            }
            if value.hasPrefix("keepgb="), let n = apiInt(value.dropFirst(7)) { ReplayEngine.shared.settings.keepGB = n; return "set" }
            if value == "stallstart" { mc_stall_start(); return "watching" }
            if value.hasPrefix("stallbusy=") { mc_stall_busy(Double(value.dropFirst(10)) ?? 0); return "set" }
            if value.hasPrefix("stalldump=") { return mc_stall_dump(String(value.dropFirst(10))) == 0 ? "written" : "nothing written" }
            if value.lowercased() == "encoders" { return (ReplayEngine.shared.qcEncoders() + e.outputs.compactMap { $0.qcTiming() }).joined(separator: " ;; ") }
            if value == "start" { ReplayTrace.start(); return "tracing" }
            if value.hasPrefix("slowdisk=") {      // slowdisk=<ms per file and second>,<ms per clean-up>,<1 = clean up as before 3.0.2>
                let v = value.dropFirst(9).split(separator: ",").compactMap { Int32($0) }
                mc_output_debug_slow_disk(v.first ?? 0, v.count > 1 ? v[1] : 0, v.count > 2 ? v[2] : 0); mc_output_debug_slow_every(v.count > 3 ? v[3] : 1); return "set"
            }
            if value.hasPrefix("edge=") { ReplayEngine.qcEdge = Int64(value.dropFirst(5)); return "set" }
            if value.hasPrefix("block=") { let v = value.dropFirst(6).split(separator: ",").compactMap { Int32($0) }; mc_output_debug_block(v.first ?? 0, v.count > 1 ? v[1] : 1); return "set" }   // block=<ms>,<mask>
            if value.hasPrefix("slowdelete=") { mc_replay_debug_slow_deletes(Int32(value.dropFirst(11)) ?? 0); return "set" }
            if value.hasPrefix("slowread=") {      // slowread=<ms>,<every n-th read>, pictures and sound
                let v = value.dropFirst(9).split(separator: ",").compactMap { Int32($0) }
                mc_replay_debug_slow_reads(v.first ?? 0, v.count > 1 ? v[1] : 1); return "set"
            }
            if value.hasPrefix("slowopen=") { mc_replay_debug_slow_opens(Int32(value.dropFirst(9)) ?? 0); return "set" }
            return ReplayTrace.dump(value) ? "written" : "write failed"
        case "testreplaydelaypending":   // HongMix test hook (3.0.2 QC close-ups): Value=A|B,change|live|toobig|clear
            let p = value.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let c = p.first == "b" ? 1 : 0, r = ReplayEngine.shared
            switch p.count > 1 ? p[1] : "clear" {
            case "change": r.delayPending[c] = .change(seconds: 900)
            case "live": r.delayPending[c] = .live
            case "toobig":
                let mx = r.delayMaxSeconds() ?? 13_800
                let ask = ((mx + 3600) / 3600).rounded(.up) * 3600      // a whole number of hours above the max: really too big
                r.delayPending[c] = .tooBig(seconds: ask, needed: r.delayNeededBytes(ask), usable: r.delayRetentionBytes() ?? 0, max: mx)
            default: r.delayPending[c] = nil
            }
        case "testcaptionline":  // HongMix test hook (3.0.2 #143 QC): Value=line[|translation] as a finished Live Captions line
                                 // (no recogniser, no Translation framework), "clear" = the caption cleared → sent/skipped/pending per output
            let feed = e.closedCaptions
            ClosedCaptionFeed.testCaptionsRunning = value != "off"
            if value == "off" { return nil }
            if value == "clear" { feed.cleared() }
            else {
                let parts = value.components(separatedBy: "|")
                let tr = parts.count > 1 ? parts[1] : nil
                CaptionEngine.testTranslation = { tr ?? $0 }
                feed.finished(parts[0])
            }
            let pend = e.outputs.map { "\($0.config.name)=\($0.ccPending)" }.joined(separator: ",")
            return "sent=\(feed.sentLines);skipped=\(feed.skipped);pending=\(pend)"
        case "testwindowids":    // HongMix test hook (3.0.2 QC): every window's identifier ("+" visible, "-" not), app hidden or not
            let ids = NSApp.windows.compactMap { w in w.identifier.map { (w.isVisible ? "+" : "-") + $0.rawValue } }
            return (NSApp.isHidden ? "hidden;" : "shown;") + ids.joined(separator: ",")
        case "testmenu":         // HongMix test hook: Value=Menu/Item[/Sub] — runs that menu-bar item (as the operator would)
            let parts = value.split(separator: "/").map(String.init)
            var menu = NSApp.mainMenu, item: NSMenuItem?
            for (i, t) in parts.enumerated() {
                item = menu?.items.first { $0.title == t }
                if i < parts.count - 1 { menu = item?.submenu; menu?.update() }
            }
            guard let it = item, let m = it.menu, let idx = Optional(m.index(of: it)), idx >= 0 else { return "no menu item \(value)" }
            m.performActionForItem(at: idx)
        // 3.0.1 Turn On Features (⌘N): open the window, turn a feature on (same as Settings), on + open its window.
        // Never off from the API (the window asks first and locks while in use).
        case "featureswindow":
            MainActor.assumeIsolated { FeaturesWindowOpener.show(keepFocus: true) }
        case "featureon", "featureopen":
            guard let f = FeatureCenter.feature(value) else {
                return "Value=" + FeatureCenter.all.map(\.id).joined(separator: "|")
            }
            // 3.0.1 review: an experimental feature is turned on from the API only after the window's one-time question
            if MainActor.assumeIsolated({ f.experimental && !FeatureCenter.shared.isOn(f) && !FeatureCenter.shared.experimentalConfirmed(f) }) {
                return "experimental: turn it on once in Turn On Features (⌘N) first"
            }
            MainActor.assumeIsolated {
                let c = FeatureCenter.shared
                if !c.isOn(f) { c.turnOn(f) }
                if fn == "featureopen" { c.open(f, keepFocus: true) }
            }
        case "testslowdisk":   // HongMix test hook (3.0.1 QC): Value=ms (0 = off, ≤ 60000) — every bounded file check
            // (SlowDisk) takes that much longer, to check that main and the API stay responsive on a stuck disk
            guard let ms = UInt32(value), ms <= 60000 else { return "Value=0…60000 (ms)" }
            SlowDisk.testDelayMs = ms
        case "testblockmain":   // HongMix test hook (3.0.1 QC): Value=ms (≤ 20000) — main sleeps that long (a stand-in for
            // a stuck disk), to check the hang watchdog's record and that the outputs keep running while main is stuck
            guard let ms = apiInt(value), ms > 0, ms <= 20000 else { return "Value=1…20000 (ms)" }
            DispatchQueue.main.async { usleep(useconds_t(ms) * 1000) }
        case "scrollwindowtoend":   // HongMix test hook (3.0.1 QC): Value=window title — scrolls its first scroll view to the end
            return MainActor.assumeIsolated { () -> String in
                let parts = value.components(separatedBy: "|")      // "title|min": first shrink it to its minimum size
                guard let w = NSApp.windows.first(where: { $0.isVisible && $0.title.localizedCaseInsensitiveContains(parts[0]) }),
                      let root = w.contentView else { return "no window" }
                if parts.count > 1 {
                    var f = w.frame; let h = max(w.minSize.height, w.frameRect(forContentRect: NSRect(origin: .zero, size: w.contentMinSize)).height)
                    f.origin.y += f.height - h; f.size.height = h; w.setFrame(f, display: true); root.layoutSubtreeIfNeeded()
                }
                func find(_ v: NSView) -> NSScrollView? {
                    if let s = v as? NSScrollView, (s.documentView?.frame.height ?? 0) > s.contentView.bounds.height { return s }
                    for c in v.subviews { if let s = find(c) { return s } }
                    return nil
                }
                guard let sv = find(root), let doc = sv.documentView else { return "no scroll view" }
                let y = doc.isFlipped ? max(0, doc.frame.height - sv.contentView.bounds.height) : 0
                sv.contentView.scroll(to: NSPoint(x: 0, y: y)); sv.reflectScrolledClipView(sv.contentView)
                return "scrolled"
            }
        case "testfeatureoff":   // HongMix test hook (3.0.1 QC): what the window's Turn Off does → "off" / "locked: …"
            return MainActor.assumeIsolated { () -> String in
                guard let f = FeatureCenter.feature(value) else { return "unknown feature" }
                let c = FeatureCenter.shared
                if !f.kind.canTurnOff { return "no off (tool window)" }
                if let r = c.offLock(f) { return "locked: " + r }
                return c.turnOff(f) ? "off" : "not off"
            }
        case "nonmodalpress":    // HongMix test hook (3.0.1 QC): Value=alertID,return|1|2|3 — a key/button on a floating alert
            let p = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 2, let a = NonModalAlert.showing(p[0]) else { return "no alert" }
            if p[1] == "text" { return a.messageText + " | " + a.informativeText }
            let b = p[1] == "return" ? a.buttons.first { $0.keyEquivalent == "\r" } : apiInt(p[1]).flatMap { $0 >= 1 && $0 <= a.buttons.count ? a.buttons[$0 - 1] : nil }
            guard let b else { return "no such button" }
            b.performClick(nil)
            return "pressed " + b.title
        case "testrestorebackup": // HongMix test hook (3.0.1 QC): Value=1–3 — the start window's Restore button
            var did = false
            guard ProjectIO.restoreBackup(ProjectIO.backupURL(apiInt(value) ?? 1), into: e, then: { did = true }) else { return "not restored" }
            return did ? "restored" : "asking"
        case "testguestcall":    // HongMix test hook (3.0.1 QC): Value=n dummy guests in the call model, 0 = none
            GuestCallEngine.shared.testSetDummyGuests(apiInt(value) ?? 0)
            return "guests \(GuestCallEngine.shared.call.guests.count)"
        case "dismissmodal":     // HongMix test hook: Value=1|2 — answers an app-modal alert (button 1 / 2)
            guard NSApp.modalWindow != nil else { return "no modal alert" }
            NSApp.stopModal(withCode: value == "2" ? .alertSecondButtonReturn : .alertFirstButtonReturn)
        case "testopenproject":
            guard value.hasPrefix("/") else { return "Value=/path/name.bmix" }
            var did = false
            guard ProjectIO.open(URL(fileURLWithPath: value), into: e, then: { did = true }) else { return "not opened" }
            return did ? "opened" : "asking"
        case "dismisssheet":         // HongMix test hook: Value=1|2 — answers the sheet on the main window (button 1 / 2)
            guard let w = FullscreenOutput.switcherWindow?.attachedSheet != nil ? FullscreenOutput.switcherWindow
                    : NSApp.windows.first(where: { $0.attachedSheet != nil }), let sh = w.attachedSheet else { return "No sheet" }
            w.endSheet(sh, returnCode: value == "2" ? .alertSecondButtonReturn : .alertFirstButtonReturn)
        case "openwindow":   // HongMix extension: Value=a window id (docs/api/functions.json), e.g. replay|clipstudio|telestrator|maclink
            guard let open = ContentView.apiOpenWindow, !value.isEmpty else { return "Value=window id" }
            if value.lowercased() == "videocall" && !GuestCallEngine.enabled { return "Remote Guests is off (Settings)" }
            if value.lowercased() == "demo" {   // 3.0.1: Help › Try a Demo Project… (an AppKit window, not a scene)
                MainActor.assumeIsolated { DemoWindow.show(engine: e) }
                return nil
            }
            open(value.lowercased())
        case "colormatchtest":   // 2.9.4 test hook (this Mac): Input=reference, Value=targets[;chart|scene|face[;parade|vector|wave]]
            guard let ref = input else { return needInput() }
            let parts = value.split(separator: ";").map(String.init)
            let ts = (parts.first ?? "").split(separator: ",").compactMap { resolveInput($0.trimmingCharacters(in: .whitespaces), e)?.id }
            guard !ts.isEmpty else { return "Value=targets (numbers or names, comma separated)[;chart|scene|face]" }
            let mode = parts.count > 1 ? ColorMatch.Area(rawValue: parts[1].lowercased()) : nil
            let scope = parts.count > 2 ? ColorMatchModel.ScopeMode(rawValue: parts[2].lowercased()) : nil
            ContentView.apiOpenWindow?("colormatch")
            MainActor.assumeIsolated { ColorMatchModel.shared.test(reference: ref.id, targets: ts, area: mode, scope: scope, engine: e) }
        case "stingersettingstab":   // 2.9.4 test hook (this Mac): Value=1…4 — opens Stinger settings on that tab
            guard let n = apiInt(value), (1...SwitcherEngine.stingerCount).contains(n) else { return "Value=1…4" }
            MainActor.assumeIsolated { StingerSettingsModel.shared.tab = n }
            ContentView.apiOpenWindow?("stingers")
        case "avsyncopen":   // HongMix extension (test hook): Input=… Value=face|flash — opens A/V Sync on that input
            guard let i = input else { return needInput() }
            AVSyncModel.open(input: i.id, face: value.lowercased() == "face")
        case "avsyncclose":  // HongMix extension (test hook): closes A/V Sync like ⌘W (the measure / face check stops)
            guard let w = NSApp.windows.first(where: { w in
                guard w.isVisible else { return false }
                let id = w.identifier?.rawValue.lowercased() ?? ""
                return id == "avsync" || id.hasPrefix("avsync-")
            }) else { return "Window not open" }
            w.performClose(nil)
        case "closewindow":  // HongMix extension: Value=window title (e.g. Replay, Scopes, Audio Mixer) or the OpenWindow id
            // (videocue, multilayouts, audiomixer …) — closes it like ⌘W
            guard !value.isEmpty, let w = NSApp.windows.first(where: { w in
                w.isVisible && Self.closeWindowMatches(title: w.title, id: w.identifier?.rawValue ?? "", value: value)
            }) else {
                return "Window not open"
            }
            ShowLock.shared.pass { w.performClose(nil) }
        case "snapshotallwindows":   // HongMix test hook: Value=folder — PNG of every visible HongMix window
            return snapshotAllWindows(value) ? nil : "Snapshot failed"
        case "demostart":            // HongMix: Value=news|talk|sports|concert|basic — Help › Try a Demo Project (this Mac only)
            // (the 3.0.1 names interview and performance open the talk show and the concert)
            guard let sc = DemoScene.named(value) else { return DemoScene.apiValues }
            return MainActor.assumeIsolated { () -> String? in     // API calls run on the main thread
                if let r = DemoSession.shared.blockReason(e) { return r }
                DemoSession.shared.start(sc, engine: e)
                return DemoSession.shared.errorText
            }
        case "demoreturn":           // HongMix: back to the project that was open before the demo
            let open = MainActor.assumeIsolated { DemoSession.shared.active != nil }
            guard open else { return "No demo open" }
            if let why = MainActor.assumeIsolated({ DemoSession.shared.returnToProject(engine: e, fromAPI: true) }) { return why }
        // ===== 3.0.1 test hooks for the dummy-file suite (scripts/regress/dummy.py), this Mac only
        case "datasourceset":        // Value=Name,key,value — key: format|path|header|transpose|poll|autonextseconds|url
            let p = value.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard p.count == 3, let src = e.dataSources.source(named: p[0]) else { return "Value=Name,key,value" }
            let v = p[2]
            switch p[1].lowercased() {
            case "format": guard let f = DataFormat(rawValue: v.lowercased()) else { return "format: auto|csv|excel|json|xml|text" }
                src.config.format = f
            case "path": src.config.path = v
            case "header": src.config.hasHeader = v.lowercased() == "on" || v == "1" || v.lowercased() == "true"
            case "transpose": src.config.transpose = v.lowercased() == "on" || v == "1" || v.lowercased() == "true"
            case "poll": guard let d = dbl(v), d >= 1 else { return "poll: seconds ≥ 1" }; src.config.pollSeconds = d
            case "autonextseconds": guard let d = dbl(v), d >= 1 else { return "seconds ≥ 1" }; src.config.autoNextSeconds = d
            case "url": src.config.url = v
            default: return "key: format|path|header|transpose|poll|autonextseconds|url"
            }
            src.fetch { e.dataSources.apply() }
        case "datasourceremove":     // Value=Name
            guard let src = e.dataSources.source(named: value) else { return "Data source not found" }
            e.dataSources.remove(src)
        case "datasourcedump":       // Value=Name,file — JSON: headers, rows, row, status, failed, lastFetch
            let p = value.split(separator: ",", maxSplits: 1).map(String.init)
            guard p.count == 2, let src = e.dataSources.source(named: p[0]) else { return "Value=Name,file" }
            let o: [String: Any] = ["headers": src.headers, "rows": src.rows, "row": src.config.row + 1, "status": src.status,
                                    "failed": src.failed, "loaded": src.loaded,
                                    "lastSuccess": src.lastSuccess?.timeIntervalSince1970 ?? 0]
            guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]),
                  (try? d.write(to: URL(fileURLWithPath: (p[1] as NSString).expandingTildeInPath))) != nil else { return "Write failed" }
        case "datasourceresolve":    // Value=file,address — writes the address HongMix will read (Google Sheets → CSV export)
            let p = value.split(separator: ",", maxSplits: 1).map(String.init)
            guard p.count == 2 else { return "Value=file,address" }
            let r = DataSource.resolvedURL(p[1])?.absoluteString ?? "(none)"
            try? r.write(toFile: (p[0] as NSString).expandingTildeInPath, atomically: true, encoding: .utf8)
        case "datasourcetabs":       // Value=file,address — writes the number of Google Sheets tabs found (async, ~1 s)
            let p = value.split(separator: ",", maxSplits: 1).map(String.init)
            guard p.count == 2 else { return "Value=file,address" }
            let file = (p[0] as NSString).expandingTildeInPath
            DataSource.googleTabs(p[1]) { tabs in try? "\(tabs.count)".write(toFile: file, atomically: true, encoding: .utf8) }
        case "datasourcepathtree":   // 3.0.1 test hook: Value=Name,file — JSON of the "Find path…" tree (async)
            let p = value.split(separator: ",", maxSplits: 1).map(String.init)
            guard p.count == 2, let src = e.dataSources.source(named: p[0]) else { return "Value=Name,file" }
            let file = (p[1] as NSString).expandingTildeInPath, cfg = src.config
            DataPathFinder.load(cfg.url) { d, err in
                guard let d else { try? ("error: " + (err ?? "")).write(toFile: file, atomically: true, encoding: .utf8); return }
                DispatchQueue.global(qos: .utility).async {
                    let f = cfg.format == .auto ? DataFormats.detect(d, name: cfg.url) : cfg.format
                    var out: [[String: Any]] = []
                    func walk(_ n: DataPathNode, _ depth: Int) {
                        var o: [String: Any] = ["name": n.name, "pick": n.pick, "depth": depth]
                        switch n.kind {
                        case .object: o["kind"] = "object"
                        case .array(let c): o["kind"] = "array"; o["count"] = c
                        case .repeating(let c): o["kind"] = "repeating"; o["count"] = c
                        case .value(let v): o["kind"] = "value"; o["value"] = v
                        }
                        if n.isTable {
                            o["rows"] = DataPathFinder.preview(d, format: f, name: cfg.url, path: n.pick, hasHeader: cfg.hasHeader).count
                        }
                        out.append(o)
                        for c in n.children ?? [] { walk(c, depth + 1) }
                    }
                    switch f {
                    case .json: DataPathFinder.jsonTree(d).map { walk($0, 0) }
                    case .xml: DataPathFinder.xmlTree(d).map { walk($0, 0) }
                    case .excel:
                        for n in DataPathFinder.excelSheets(d) {
                            out.append(["name": n, "kind": "sheet", "pick": n,
                                        "rows": DataPathFinder.preview(d, format: .excel, name: cfg.url, path: n, hasHeader: cfg.hasHeader).count])
                        }
                    default: break
                    }
                    if let j = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]) {
                        try? j.write(to: URL(fileURLWithPath: file))
                    }
                }
            }
        case "testvptzdrive", "testvptzbox":   // 3.0.2 QC hooks (#150): Value=x,y,z (PTZ Control surface rates, −1…1;
            // 0,0,0 = release) or raw:x,y,z (the engine joystick as 3.0.1's surface sent it) · TestVPTZBox: cx,cy,w now
            return MainActor.assumeIsolated { () -> String in
                let vp = VirtualPTZEngine.shared
                guard let v = vp.input(vp.selected, e) ?? vp.inputs(e).first, let live = v.ptz else { return "No Virtual PTZ input" }
                if fn == "testvptzbox" {
                    let b = live.peek.box
                    return String(format: "%.5f,%.5f,%.5f", b.cx, b.cy, b.w)
                }
                let raw = value.lowercased().hasPrefix("raw:")
                let n = value.dropFirst(raw ? 4 : 0).split(separator: ",").compactMap { apiDouble(String($0)) }
                guard n.count == 3, n.allSatisfy(\.isFinite) else { return "Value=x,y,z or raw:x,y,z" }
                if raw { vp.joystick(v, x: n[0], y: n[1], z: n[2], e: e); return "ok" }
                if APIProcessor.testDrive?.input !== v {
                    APIProcessor.testDrive?.stopAll()
                    APIProcessor.testDrive = VirtualPTZDriver(input: v)      // the driver holds the input weakly
                }
                let d = APIProcessor.testDrive!
                if n[0] == 0 && n[1] == 0 { d.stopMove() } else { d.move(panSpeed: n[0], tiltSpeed: -n[1]) }
                if n[2] == 0 { d.zoomStop() } else { d.zoom(n[2]) }
                return "ok"
            }
        case "testguestreturn":      // 3.0.2 QC hook: Value=""|crash|viewurl — Remote Guests return feed state / path (#144)
            return MainActor.assumeIsolated { GuestCallEngine.shared.testReturn(value.lowercased()) }
        case "testreplaycamframes":  // 3.0.2 QC hook: the Replay CAM buttons on screen → "A1=x,y,w,h;…" (window points)
            return MainActor.assumeIsolated {
                ReplayCamButtons.frames.sorted { $0.key < $1.key }.map { k, f in let r = f.rect; return
                    "\(k)=\(Int(r.midX)),\(Int(r.midY)),\(Int(r.width)),\(Int(r.height))" }.joined(separator: ";")
            }
        case "testrecordingstop":    // 3.0.2 QC hook: Value=close | folder:/path — the buttons of the "not recording" notice (a folder panel can't be used hidden)
            if value == "close" { RecordingStop.shared.acknowledge(); return nil }
            guard value.hasPrefix("folder:/") else { return "Value=close|folder:/path" }
            RecordingStop.shared.recordElsewhere(String(value.dropFirst(7)), e)
            return nil
        case "testencodeload":       // 3.0.2 QC hook: Value=%|multicorder — counts as if everything needed that much (100 = as it is)
            if value == "lossok" { FrameLossNotice.shared.acknowledge(); return nil }       // OK in its popover
            if value == "multicorder" { e.clickStartMultiCorder(); return nil }      // the menu item (a menu cannot be pressed hidden)
            let w = value.components(separatedBy: ":")        // minimize|restore|close:<window id or title>
            if w.count == 2 {
                guard let win = NSApp.windows.first(where: { ($0.isVisible || $0.isMiniaturized) && (($0.identifier?.rawValue ?? "").localizedCaseInsensitiveContains(w[1]) || $0.title.localizedCaseInsensitiveContains(w[1])) }) else { return "no window" }
                switch w[0] { case "minimize": win.miniaturize(nil); case "restore": win.deminiaturize(nil); default: win.performClose(nil) }
                return nil
            }
            EncodeWarning.shared.testScale = (Double(value) ?? 100) / 100
            return nil
        case "testencodertest":      // 3.0.2 QC hook: Value=start|cancel|clear|old|report
            let r = EncoderTestRun.shared
            if value.hasPrefix("says="), let l = Double(value.dropFirst(5)) {
                return "\(EncodeLoadMeter.percent(l)) \(EncodeLoadMeter.says(l)) \(EncodeLoadMeter.color(l) == .orange ? "orange" : l > EncodeLoad.limit ? "red" : "blue")"
            }
            if value.hasPrefix("plan="), let p = UISnapshots.encodingPlan(String(value.dropFirst(5))) {     // streams,record,cameras,replay,their codecs,hd|4k,fps
                UISnapshots.plan = p
                return r.speeds.map { "\(EncodeLoadMeter.percent(p.load($0))) \(String(format: "%.4f", p.load($0))) | \(EncodeLoadMeter.says(p.load($0))) | \(p.advice($0))" } ?? "not tested"
            }
            if value == "engines" {
                return "chip \(mc_output_video_engines()) found \(r.speeds?.engines ?? 0) byPixels \(r.speeds?.byPixels.map { "\($0)" } ?? "-") places \(mc_output_places_encoders()) proResOnCPU \(e.proResOnCPU) sizeIsGuess \(ReplayEngine.shared.sizeIsGuess)"
            }
            switch value {
            case "start": r.start(e); return r.note
            case "cancel": r.cancel(); return nil
            case "clear": r.keep(nil); return nil
            case "old": if var s = r.saved { s.system = "other"; r.keep(s) }; return nil        // as after a macOS update
            case "othermac": if var s = r.saved { s.model = "Mac0,0"; r.keep(s) }; return nil
            case "oldmethod": if var s = r.saved { s.method = 0; r.keep(s) }; return nil
            case "battery": if var s = r.saved { s.speeds.battery = true; r.keep(s) }; return nil
            case "report": return r.report(fps: e.format.fps)
            default: return "running \(r.running) left \(r.secondsLeft) result \(r.speeds.map { EncoderTestRun.counts($0, fps: e.format.fps).map { "\($0.name) \($0.most)" }.joined(separator: ", ") } ?? "none") outdated \(r.outdated) note \(r.note ?? "")"
            }
        case "testfirstrun":        // 3.0.2 QC hook: Value=close|phase=welcome|measuring|- — the first launch
            return FirstRunTest.shared.test(value.lowercased())
        case "testreplayclear":      // 3.0.2 QC hook: the button "Delete all recorded footage and events" of the Replay settings
            return MainActor.assumeIsolated { ReplayEngine.shared.clickClearAll() }
        case "testshowsafety":       // 3.0.7, QC hook: Value=on|off|state|finish|cancel|light:ok|watch|act|real
            let l = ShowLock.shared, s = StatusLight.shared
            switch value.lowercased() {
            case "on": l.set(true)
            case "off": l.set(false)
            case "finish": l.finish()
            case "cancel": l.close()
            case let v where v.hasPrefix("light:"): s.preview(String(v.dropFirst(6)))
            default: break
            }
            return "lock=\(l.on) asking=\(l.asking?.what ?? "-") light=\(s.head.level) title=\(s.head.title) todo=\(s.head.todo) rows=" + s.list.rows.map { "\($0.name):\($0.level):\($0.text)" }.joined(separator: ";")
        case "testupdate":           // 3.0.4, QC hook: Value=state|start|cancel|install|later|back — what the update bar's buttons call
            let u = UpdateInstaller.shared
            switch value {
            case "start": u.start()
            case "cancel": u.cancel()
            case "install": u.install()
            case "later": u.later = true
            case "back": u.goBack()
            default: break
            }
            return "\(u.phase) result=\(u.result.map { "\($0.from)>\($0.to)" } ?? "-") previous=\(u.previous ?? "-") offered=\(UpdateCheck.shared.newerNotDismissed?.version ?? "-") auto=\(UpdateCheck.shared.autoSize) later=\(u.later)"
        case "testpressbutton":      // 3.0.2 QC hook: Value=window|label part|n — that button pressed via accessibility
            let p = value.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard p.count >= 2 else { return "Value=window|label part[|n]" }
            let n = p.count > 2 ? apiInt(p[2]) ?? 1 : 1
            let frame = p.count > 3 && p[3].lowercased() == "frame"     // …|n|frame: where it is, not pressed
            return MainActor.assumeIsolated { UIAudit.pressOne(window: p[0], match: p[1], nth: n, frameOnly: frame) }
        case "uiaudit":              // 3.0.1 QC hook: Value=file[,press][,window] — "no dummy buttons" check (async)
            let p = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard let f = p.first, !f.isEmpty else { return "Value=file[,press][,window]" }
            let file = (f as NSString).expandingTildeInPath
            if p.count > 1 && p[1].lowercased() == "menubar" {   // every menu-bar item: a title, and an action or submenu
                return MainActor.assumeIsolated { UIAudit.menuBar(file: file) }
            }
            let press = p.count > 1 && p[1].lowercased() == "press"
            let only = p.count > 2 && !p[2].isEmpty ? p[2] : nil
            // QC only: never while anything is on air / recording; pressing the switcher window needs its name
            if press, let why = MainActor.assumeIsolated({ DemoSession.shared.blockReason(e) }) { return "Refused: " + why }
            if press, only == nil { return "Refused: name the window to press (Value=file,press,window)" }
            guard MainActor.assumeIsolated({ UIAudit.begin() }) else { return "Already running" }
            Task { @MainActor in await UIAudit.run(file: file, press: press, only: only); UIAudit.end() }
        case "datasourcefindpath":   // 3.0.1: Value=Name — opens Data Sources on that source with "Find path…" open; close
            if value.lowercased() == "close" { e.dataSources.pathFinderFor = nil; return nil }
            guard let src = e.dataSources.source(named: value) else { return "Data source not found" }
            e.dataSources.pathFinderFor = src.id
            ContentView.apiOpenWindow?("datasources")
        case "titledump":            // Input=title Value=file — JSON of every field: id, kind, text, color, visible, image
            guard let t = title else { return "Title input required" }
            let fields: [[String: Any]] = t.document.fields.map {
                ["id": $0.id, "kind": "\($0.kind)", "text": t.displayText($0), "color": $0.color, "visible": $0.visible, "image": $0.imagePath]
            }
            guard let d = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]),
                  (try? d.write(to: URL(fileURLWithPath: (value as NSString).expandingTildeInPath))) != nil else { return "Write failed" }
        case "titleimporttest":      // 3.0.1 test hook: Value=design file, SelectedName=result JSON — what a drop on the
                                     // H Title Desk does (read off the main thread, all layers ticked, new title input)
            let src = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
            let outPath = q["selectedname"] ?? ""
            guard FileManager.default.fileExists(atPath: src.path), !outPath.isEmpty else { return "File and SelectedName required" }
            let out = URL(fileURLWithPath: (outPath as NSString).expandingTildeInPath)
            TitleImportFlow.read([src], ids: [], newTitle: true) { r in
                var j: [String: Any] = ["file": src.lastPathComponent]
                switch r {
                case .success(let p):
                    j["ok"] = p.document != nil
                    j["fields"] = p.fields.count
                    j["kinds"] = (p.document?.fields ?? p.fields).map { "\($0.kind)" }
                    j["notes"] = p.notes.map { ["level": "\($0.level)", "text": $0.text] }
                    if var d = p.document {
                        if d.name.isEmpty { d.name = p.name }
                        let before = Set(e.inputs.map(\.id))
                        TitleDeskEngine.shared.addTitle(d, name: d.name.isEmpty ? "Title" : d.name, e)
                        if let n = e.inputs.first(where: { !before.contains($0.id) }) { j["input"] = e.number(of: n); j["name"] = n.name }
                    }
                case .failure(let err): j["ok"] = false; j["error"] = err.localizedDescription
                }
                if let d = try? JSONSerialization.data(withJSONObject: j, options: [.sortedKeys]) { try? d.write(to: out) }
            }
        case "testdump":             // Value=file — JSON: inputs (name, kind, slides), Video Cue / Audio Player counts
            let ins: [[String: Any]] = e.inputs.map { i in
                var d: [String: Any] = ["name": i.name, "kind": i.kind.rawValue]
                if let s = i as? SlideDeckInput { d["slides"] = s.source?.count ?? 0 }
                return d
            }
            let o: [String: Any] = ["inputs": ins, "videoCue": VideoCueEngine.shared.list.cues.count,
                                    "videoCueLists": VideoCueEngine.shared.lists.count,
                                    "audioPlayer": AudioPlayerEngine.shared.doc.allTracks.count]
            guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]),
                  (try? d.write(to: URL(fileURLWithPath: (value as NSString).expandingTildeInPath))) != nil else { return "Write failed" }
        case "projectsaveto":        // Value=file — the project as File › Save would write it
            guard !value.isEmpty, let data = ProjectIO.encode(e) else { return "Value=file" }
            do { try data.write(to: URL(fileURLWithPath: (value as NSString).expandingTildeInPath), options: .atomic) }
            catch { return error.localizedDescription }
        case "projectopenfrom":      // Value=file — like File › Open, without the panel or the on-air question
            do {
                // 3.0.1: read beside main, bounded (an API call must not freeze the app on a stuck disk)
                let url = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
                guard let read = SlowDisk.run(key: "project:" + url.path, timeout: 1, { Result { try Data(contentsOf: url) } })
                else { return VideoCueEngine.diskSlow }
                let data = try read.get()
                let project = try JSONDecoder().decode(ProjectFile.self, from: data)
                MainActor.assumeIsolated { DemoSession.shared.projectReplaced() }
                e.load(project: project)
            } catch { return "Project not opened: \(error.localizedDescription)" }
        case "captioncorrect":       // Value=outfile|corrections.csv|text — the text after the CSV's corrections
            let p = value.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard p.count == 3 else { return "Value=outfile|csv|text" }
            let out = CaptionGlossary.apply(p[2], CaptionGlossary.corrections(path: p[1]))
            try? out.write(toFile: (p[0] as NSString).expandingTildeInPath, atomically: true, encoding: .utf8)
        case "setlanguage":          // HongMix test hook: Value=ko|en|nl|fr|es|pl|hi — the HongMix language, like Settings › General
            guard let l = AppLanguage(rawValue: value.lowercased()) else { return "Value=" + AppLanguage.allCases.map(\.rawValue).joined(separator: "|") }
            AppLanguage.set(l)
        case "snapshotmultiview":    // HongMix test hook: Value=on|off (render Output 2 without an output) or a PNG path
            switch value.lowercased() {
            case "on": e.snapshotForceBus2 = true
            case "off": e.snapshotForceBus2 = false
            default:
                guard let path = snapshotPath(value) else { return "Value=on|off|file name" }
                return e.snapshotMultiView(path: path) == nil ? "No MultiView frame (SetOutput2 MultiView, SnapshotMultiView on)" : nil
            }
        case "snapshotview":         // HongMix test hook: Value=name,path — offscreen render (works on a locked screen)
            let p = value.split(separator: ",", maxSplits: 1).map { String($0) }
            guard p.count == 2 else { return "Value=startup|display|general|topbar|banner|focusapproval|focusinfo,path" }
            return UISnapshots.render(p[0], to: (p[1] as NSString).expandingTildeInPath, engine: e)
        case "showinputproperties":   // HongMix extension: Input=… Value=tab (0 General … 3 Position … 6 Layers)
            guard let i = input else { return needInput() }
            ContentView.apiShowProperties?(i, apiInt(value) ?? 0)
        case "testhittest":            // HongMix test hook: Value=title,x,y — the view under that point (class names, deepest first)
            let p = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard p.count >= 3, let x = Double(p[1]), let y = Double(p[2]),
                  let w = NSApp.windows.first(where: { $0.isVisible && $0.title.localizedCaseInsensitiveContains(p[0]) }),
                  let frameView = w.contentView?.superview else { return "Value=title,x,y" }
            let cv = w.contentView!
            let pt = cv.convert(NSPoint(x: x, y: cv.isFlipped ? y : cv.bounds.height - y), to: nil)
            var v = frameView.hitTest(frameView.convert(pt, from: nil))
            var names: [String] = []
            while let cur = v, names.count < 6 { names.append(String(describing: type(of: cur))); v = cur.superview }
            return "HIT " + names.joined(separator: " < ")
        case "clickwindow", "dragwindow", "holdwindow":
            // HongMix test hook: Value=title|sheet,x,y[,x2,y2] — a click (or a drag to x2,y2) sent to that window
            // from inside the app (points from the content's top-left). Never moves the real pointer.
            let p = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard p.count >= 3, let x = dbl(p[1]), let y = dbl(p[2]),
                  let w = NSApp.windows.first(where: { ($0.isVisible || NSApp.isHidden) && (p[0] == "sheet" ? $0.isSheet : $0.title.localizedCaseInsensitiveContains(p[0])) }),
                  let cv = w.contentView else { return "Value=title,x,y[,x2,y2]" }
            func at(_ x: Double, _ y: Double) -> NSPoint { cv.convert(NSPoint(x: x, y: cv.isFlipped ? y : cv.bounds.height - y), to: nil) }
            func ev(_ t: NSEvent.EventType, _ pt: NSPoint) -> NSEvent? {
                NSEvent.mouseEvent(with: t, location: pt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            // a drag is posted to the app's event queue, so controls that track the mouse in their own loop (sliders)
            // see the drag and the release as from a real mouse; a click goes straight to the window
            let start = at(x, y)
            var events: [NSEvent?] = [ev(.leftMouseDown, start)]
            var end = start
            if fn == "dragwindow", p.count >= 5, let x2 = dbl(p[3]), let y2 = dbl(p[4]) {
                end = at(x2, y2)
                for k in 1...10 {
                    let f = Double(k) / 10
                    events.append(ev(.leftMouseDragged, NSPoint(x: start.x + (end.x - start.x) * f, y: start.y + (end.y - start.y) * f)))
                }
            }
            events.append(ev(.leftMouseUp, end))
            if fn == "holdwindow" {      // 3.0.7: title,x,y,seconds — the button stays down that long
                let up = p.count > 3 ? dbl(p[3]) ?? 2.3 : 2.3
                if let d = events[0] { w.sendEvent(d) }
                DispatchQueue.main.asyncAfter(deadline: .now() + up) { if let u = ev(.leftMouseUp, start) { w.sendEvent(u) } }
            } else if fn == "dragwindow" {
                for e in events.compactMap({ $0 }) { NSApp.postEvent(e, atStart: false) }
            } else {
                for e in events.compactMap({ $0 }) { w.sendEvent(e) }
            }
            return nil
        case "doubleclickwindow":
            // HongMix test hook: Value=title,x,y — a double click sent to that window from inside the app
            let p = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard p.count >= 3, let x = dbl(p[1]), let y = dbl(p[2]),
                  let w = NSApp.windows.first(where: { $0.isVisible && $0.title.localizedCaseInsensitiveContains(p[0]) }),
                  let cv = w.contentView else { return "Value=title,x,y" }
            let pt = cv.convert(NSPoint(x: x, y: cv.isFlipped ? y : cv.bounds.height - y), to: nil)
            for (t, n) in [(NSEvent.EventType.leftMouseDown, 1), (.leftMouseUp, 1), (.leftMouseDown, 2), (.leftMouseUp, 2)] {
                if let ev = NSEvent.mouseEvent(with: t, location: pt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1) {
                    NSApp.postEvent(ev, atStart: false)   // queued: a control that tracks the mouse would wait forever on sendEvent
                }
            }
        case "keywindow", "typewindow":
            // HongMix test hook: KeyWindow Value=title,keycode[,shift|cmd] · TypeWindow Value=title,text — key presses
            // posted to the app's queue for that window (made key first), so key monitors and text fields see them
            // as from a real keyboard. Never touches the real keyboard.
            let p = value.split(separator: ",", maxSplits: fn == "typewindow" ? 1 : 2).map { String($0) }
            guard p.count >= 2, let w = NSApp.windows.first(where: { $0.isVisible && $0.title.localizedCaseInsensitiveContains(p[0]) }) else {
                return "Value=title,keycode[,shift|cmd] or title,text"
            }
            w.makeKeyAndOrderFront(nil)
            // 3.0.2: ",down" / ",up" post only that half, so a test can hold a key (PTZ W A S D)
            let half = p.count > 2 ? p[2].lowercased() : ""
            let types: [NSEvent.EventType] = half.contains("down") ? [.keyDown] : half.contains("up") ? [.keyUp] : [.keyDown, .keyUp]
            func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags) {
                for t in types {
                    if let ev = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: w.windowNumber, context: nil, characters: chars,
                                                 charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                        NSApp.postEvent(ev, atStart: false)
                    }
                }
            }
            if fn == "typewindow" {
                for ch in p[1] { key(0, String(ch), []) }
            } else {
                guard let code = UInt16(p[1].trimmingCharacters(in: .whitespaces)) else { return "keycode" }
                let m = p.count > 2 ? p[2].lowercased() : ""
                let chars: String = [49: " ", 53: "\u{1b}", 36: "\r", 123: "\u{F702}", 124: "\u{F703}", 125: "\u{F701}", 126: "\u{F700}",
                                     0: "a", 1: "s", 2: "d", 13: "w", 12: "q", 14: "e", 32: "u"][Int(code)] ?? ""
                key(code, chars, m.contains("shift") ? .shift : m.contains("cmd") ? .command : [])
            }
        case "snapshotwindow":   // HongMix extension: PNG of the main window (UI layout check)
            return snapshotWindow(value) ? nil : "Snapshot failed"
        case "resizewindow":     // HongMix extension: Value=width,height[,window title] (3.0.1: title picks the window)
            let parts = value.split(separator: ",", maxSplits: 2).map { String($0).trimmingCharacters(in: .whitespaces) }
            let p = parts.prefix(2).compactMap { dbl(Substring($0)) }
            let title = parts.count > 2 ? parts[2] : nil
            guard p.count == 2, let w = NSApp.windows.first(where: { win in win.isVisible && win.contentView != nil && win.styleMask.contains(.titled)
                    && (title.map { win.title.localizedCaseInsensitiveContains($0) } ?? true) }) else { return "Value=width,height[,title]" }
            w.setContentSize(NSSize(width: p[0], height: p[1]))
            return nil
        case "mainwindowsize":   // HongMix test hook: Value=width,height — the switcher window itself (large README shots),
                                 // not limited to the screen; frame origin is kept
            // 3.0.1: Value=width,height[,window id or title] sizes a tool window too (full-size QC shots)
            let parts = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.first == "sweep" {              // steps: grow and shrink from inside, as a drag does; the times go to the log
                guard let w = FullscreenOutput.switcherWindow else { return "Window not found" }
                WindowSweep.run(w, steps: parts.count > 1 ? min(600, Int(parts[1]) ?? 120) : 120)
                return nil
            }
            let p = parts.prefix(2).compactMap { dbl(Substring($0)) }
            guard p.count == 2, p[0] >= 400, p[1] >= 300, p[0] <= 8192, p[1] <= 8192 else { return "Value=width,height[,window]" }
            let target: NSWindow?
            if parts.count > 2, !parts[2].isEmpty {
                let q = parts[2]
                target = NSApp.windows.first { $0.isVisible && (($0.identifier?.rawValue ?? "").localizedCaseInsensitiveContains(q) || $0.title.localizedCaseInsensitiveContains(q)) }
            } else { target = FullscreenOutput.switcherWindow }
            guard let w = target else { return "Window not found" }
            let r = w.frameRect(forContentRect: NSRect(origin: .zero, size: NSSize(width: p[0], height: p[1])))
            w.setFrame(NSRect(origin: w.frame.origin, size: r.size), display: true)
            return nil
        case "snapshotinput":
            guard let i = input else { return needInput() }
            guard let path = snapshotPath(value) else { return "Value=file name" }
            return e.snapshot(input: i, path: path) == nil ? "Snapshot failed" : nil

        // ===== List input (vMix List): Input = the list, Value = 1-based index / file path
        case "nextitem", "previousitem", "selectindex", "listadd", "listremove", "listremoveall", "listshuffle":
            guard let i = input else { return needInput() }
            if let s = i as? SlideDeckInput, ["nextitem", "previousitem", "selectindex"].contains(fn) {   // Photos / PDF Slides
                if fn == "nextitem" { s.next() }
                else if fn == "previousitem" { s.previous() }
                else {
                    guard let n = apiInt(value), n >= 1, n <= s.count else { return "Value=1…\(s.count)" }
                    s.select(n - 1)
                }
                return nil
            }
            guard let list = i as? FFmpegInput, list.kind == .media else { return "Input is not a List" }
            switch fn {
            case "nextitem": list.nextItem()
            case "previousitem": list.previousItem()
            case "selectindex":
                guard let n = apiInt(value), list.playlist.indices.contains(n - 1) else { return "Value=1…\(list.playlist.count)" }
                list.selectItem(n - 1, play: list.playing)
            case "listadd":
                guard !value.isEmpty else { return "Value=path" }
                guard remotePathOK(value) else { return pathRefused }
                let path = (value as NSString).expandingTildeInPath
                switch path.contains("://") ? true : SlowDisk.exists(path) {   // 3.0.1: bounded (a disk that stopped answering froze the app)
                case false?: return "File not found: \(value)"
                case nil: return VideoCueEngine.diskSlow
                default: break
                }
                list.addItems([path])
            case "listremove":
                guard let n = apiInt(value), list.playlist.indices.contains(n - 1) else { return "Value=1…\(list.playlist.count)" }
                list.removeItem(n - 1)
            case "listremoveall":
                // keep the item on air so the input doesn't go black; vMix empties the list
                if list.playlist.indices.contains(list.playlistIndex) { list.playlist = [list.playlist[list.playlistIndex]] }
            default: list.shuffleList()
            }
        // ===== Layers (vMix: Layer… and the older MultiViewOverlay… names). Value = layer 1…10
        case "layeron", "layeroff", "layeronoff", "multiviewoverlay", "multiviewoverlayon", "multiviewoverlayoff":
            guard let i = input else { return needInput() }
            guard let n = apiInt(value), i.layers.indices.contains(n - 1) else { return "Value=layer 1…\(i.layers.count)" }
            switch fn {
            case "layeron", "multiviewoverlayon": i.layers[n - 1].visible = true
            case "layeroff", "multiviewoverlayoff": i.layers[n - 1].visible = false
            default: i.layers[n - 1].visible.toggle()
            }
        case "movelayer", "movemultiviewoverlay":
            // Value = "from,to" (1-based): changes stacking order (higher = in front)
            guard let i = input else { return needInput() }
            let p = value.split(separator: ",").compactMap { apiInt($0.trimmingCharacters(in: .whitespaces)) }
            guard p.count == 2, i.layers.indices.contains(p[0] - 1), i.layers.indices.contains(p[1] - 1) else {
                return "Value=from,to"
            }
            let l = i.layers.remove(at: p[0] - 1)
            i.layers.insert(l, at: p[1] - 1)

        case "setlayeropacity", "setlayerrotation":
            // HongMix extension: Value = "layer,value" — opacity 0…100 %, rotation degrees (clockwise)
            guard let i = input else { return needInput() }
            let p = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 2, let n = apiInt(p[0]), i.layers.indices.contains(n - 1), let v = dbl(p[1]) else {
                return "Value=layer,value"
            }
            if fn == "setlayeropacity" { i.layers[n - 1].opacity = Float(max(0, min(100, v)) / 100) }
            else { i.layers[n - 1].rotation = max(-180, min(180, v)) }

        case "setlayerrect":
            // HongMix extension: Value = "layer,x,y,width,height" in output pixels (vMix Layer Designer values)
            guard let i = input else { return needInput() }
            // finite only: Int(nan) traps, and a non-finite value would make the project unsavable (JSON)
            let p = value.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }.filter { $0.isFinite && abs($0) < 1e6 }
            guard p.count == 5, i.layers.indices.contains(Int(p[0]) - 1), p[3] >= 8, p[4] >= 8 else {
                return "Value=layer,x,y,width,height"
            }
            let W = Double(e.format.width), H = Double(e.format.height), n = Int(p[0]) - 1
            i.layers[n].x = p[1] / W; i.layers[n].y = p[2] / H; i.layers[n].w = p[3] / W; i.layers[n].h = p[4] / H

        case "layerpreset":
            // HongMix extension: Value = "layer,preset name" — apply a saved layer preset (Layers › Preset,
            // app-wide) to that layer; its input stays
            guard let i = input else { return needInput() }
            let p = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 2, let n = apiInt(p[0]), i.layers.indices.contains(n - 1) else { return "Value=layer,preset name" }
            guard let pr = LayerPresetStore.shared.preset(named: p[1]) else { return "Layer preset not found: \(p[1])" }
            pr.apply(to: &i.layers[n - 1])
        case "layerpresetsave":
            // HongMix extension: Value = "layer,preset name" — save that layer's placement as a preset
            // (same name = replaced)
            guard let i = input else { return needInput() }
            let p = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 2, !p[1].isEmpty, let n = apiInt(p[0]), i.layers.indices.contains(n - 1) else { return "Value=layer,preset name" }
            LayerPresetStore.shared.add(LayerPreset(name: String(p[1].prefix(60)), from: i.layers[n - 1]))

        case "arfollow", "arfollowauto":
            // HongMix AR follow: Input = the graphic (e.g. a name title on an overlay); Value = camera[,x,y,w,h]
            // (the object's box, 0…1 from the top left). ArFollowAuto: the biggest person (Value=camera,Any: or subject).
            guard let g = input else { return needInput() }
            let p = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let cam = resolveInput(p.first, e), cam.id != g.id else { return "Value=camera[,x,y,w,h]" }
            if fn == "arfollow" {
                let n = p.dropFirst().compactMap { apiDouble(String($0)) }
                guard n.count == 4, n.allSatisfy({ $0.isFinite }), n[2] > 0, n[3] > 0 else { return "Value=camera,x,y,w,h (0…1)" }
                let box = CGRect(x: n[0], y: n[1], width: n[2], height: n[3]).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                guard !box.isEmpty else { return "Box outside the picture" }
                return ARFollowEngine.shared.follow(graphic: g, camera: cam, box: box) ? nil : "At most 8 AR follows"
            }
            guard cam.video.age < 0.5, let pb = cam.video.latest() else { return "No picture from the camera" }
            let gid = g.id
            ARFollowEngine.shared.autoSearch[gid] = "searching"     // 2.9.6: the result shows in /api/state
            // 2.9.6 (247): people only (never a graphic or a lineup card); Value=camera,Any also takes other subjects
            let any = p.dropFirst().first?.lowercased() == "any"
            ARFinder.search(pb) { [weak g, weak cam] found in   // Vision on the finder's own queue, a small proxy
                guard let b = ARFinder.biggest(found, orOther: any), let g, let cam else {
                    ARFollowEngine.shared.autoSearch[gid] = "nothing"
                    e.lastMessage = "ARFollowAuto: " + L("찾은 것이 없습니다"); return
                }
                let person = found.people.contains(b)
                ARFollowEngine.shared.autoSearch[gid] = ARFollowEngine.shared.follow(graphic: g, camera: cam, box: b,
                                                                                     target: person ? .person : .any) ? "found" : "nothing"
            }

        case "arfollowstop":   // Input = the graphic; none = every AR follow
            if let g = input { ARFollowEngine.shared.stop(graphic: g.id) } else { ARFollowEngine.shared.stopAll() }

        case "arfollowposition":   // Input = the graphic; Value = Above|Below|Left|Right[,gap 0…0.3]
            guard let g = input, var s = ARFollowEngine.shared.follows[g.id] else { return "Input is not an AR follow" }
            let p = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard let a = p.first.flatMap(ARAnchor.init(rawValue:)) else { return "Value=Above|Below|Left|Right[,gap]" }
            s.anchor = a
            if p.count > 1 { guard let gap = Double(p[1]), gap.isFinite else { return "Gap 0…0.3" }; s.gap = CGFloat(min(max(gap, 0), 0.3)) }
            ARFollowEngine.shared.set(s, for: g.id)

        case "titledesktake":      // HongMix extension: TAKE the NEXT card (or Value = page number / card name)
            let d = TitleDeskEngine.shared
            d.sync(e)
            if !value.isEmpty {
                guard let c = d.card(named: value) else { return "Card not found" }
                d.next = c
            }
            guard d.next != nil else { return "No card" }
            return d.take(nil, e)
        case "titledeskout":       // HongMix extension: OUT the NEXT card's overlay (Value = 1…8: that overlay)
            TitleDeskEngine.shared.out(apiInt(value).flatMap { (1...SwitcherEngine.overlayCount).contains($0) ? $0 : nil }, e)
        case "titledeskallout":    // HongMix extension: every overlay the desk uses out
            TitleDeskEngine.shared.allOut(e)
        case "titledesknext":      // HongMix extension: the next card (on into the next title input)
            TitleDeskEngine.shared.sync(e)
            TitleDeskEngine.shared.select(next: true)
        case "titledeskprevious":
            TitleDeskEngine.shared.sync(e)
            TitleDeskEngine.shared.select(next: false)
        case "titledesknextrow":   // HongMix extension: the NEXT data card shows the next row (the next rider)
            TitleDeskEngine.shared.stepRow(1, e)
        case "titledeskpreviousrow":
            TitleDeskEngine.shared.stepRow(-1, e)
        case "titledeskupdate":    // HongMix extension: the NEXT card is on air and edited: its new text live, no out / in
            return TitleDeskEngine.shared.update(e) ? nil : "The NEXT card is not on air"
        case "titledesktoggle":    // HongMix extension: Value = page number / card name: in if it isn't on air, out if it is
            TitleDeskEngine.shared.sync(e)
            guard let c = TitleDeskEngine.shared.card(named: value) else { return "Card not found" }
            return TitleDeskEngine.shared.toggle(c, e)
        case "titledeskselect":    // HongMix extension: Value = page number / card name
            TitleDeskEngine.shared.sync(e)
            guard let c = TitleDeskEngine.shared.card(named: value) else { return "Card not found" }
            TitleDeskEngine.shared.next = c
        case "layertrim":
            // HongMix extension: Value = layer — "Trim Transparent Background" (crop the layer to the visible
            // pixels of its source; titles / PNGs with alpha)
            guard let i = input else { return needInput() }
            guard let n = apiInt(value), i.layers.indices.contains(n - 1), let sid = i.layers[n - 1].inputID,
                  let src = e.inputs.first(where: { $0.id == sid }) else { return "Value=layer" }
            guard let c = AlphaTrim.crop(ifUseful: src) else { return "No transparent edges" }
            i.layers[n - 1].cropL = c.0; i.layers[n - 1].cropT = c.1; i.layers[n - 1].cropR = c.2; i.layers[n - 1].cropB = c.3

        case "clockstart", "clockstop", "clockstartstop", "clockreset":   // HongMix: Input = a Clock input (its timer)
            guard let c = input as? ClockInput else { return "Clock input required" }
            DispatchQueue.main.async {
                switch fn {
                case "clockstart": c.startTimer()
                case "clockstop": c.stopTimer()
                case "clockreset": c.resetTimer()
                default: c.toggleTimer()
                }
            }
        case "setclockcountdown":   // HongMix: Input = Clock, Value = mm:ss / seconds, or a time of day HH:mm with "to " (to 20:00)
            guard let c = input as? ClockInput else { return "Clock input required" }
            let v = value.trimmingCharacters(in: .whitespaces)
            DispatchQueue.main.async {
                var s = c.settings
                s.mode = .countdown
                if v.lowercased().hasPrefix("to ") { s.countdownTo = String(v.dropFirst(3)) }
                else if let sec = ClockSettingsForm.seconds(v) { s.countdownSeconds = sec; s.countdownTo = "" }
                c.settings = s
                c.resetTimer()
            }
        case "setneveronair":       // HongMix: Input, Value = On / Off — never to Preview / Program / overlays / layers
            guard let i = input else { return needInput() }
            let on = ["on", "true", "1"].contains(value.lowercased())
            DispatchQueue.main.async { e.setNeverOnAir(i, on) }
        case "upscaleon", "upscaleoff", "upscale":
            // HongMix extension: AI upscaling of a low-resolution input (Input Settings › Position)
            guard let i = input else { return needInput() }
            i.upscale = fn == "upscaleon" ? true : (fn == "upscaleoff" ? false : !i.upscale)

        default:
            if unsupportedPrefixes.contains(where: { fn.hasPrefix($0) }) {
                return "Not supported in HongMix: \(function)"
            }
            return "Function not found: \(function)"
        }
        return nil
    }

    /// "transition3" with prefix "transition" -> 3 (1…4)
    private static func numberSuffix(_ fn: String, _ prefix: String) -> Int? {
        guard fn.hasPrefix(prefix) else { return nil }
        let rest = fn.dropFirst(prefix.count)
        guard rest.count == 1, let n = apiInt(rest), (1...4).contains(n) else { return nil }
        return n
    }

    private enum BusAction { case toggle, on, off, volume, sendToggle, sendOn, sendOff, soloToggle, soloOn, soloOff }

    /// Matches BusAAudio/BusAAudioOn/Off, BusXAudio (Value=A), BusXSendToMaster…, BusXSolo…, SetBusAVolume.
    private static func busFunction(_ fn: String) -> (bus: Int?, action: BusAction)? {
        if fn.hasPrefix("setbus"), fn.hasSuffix("volume") {
            let mid = String(fn.dropFirst(6).dropLast(6))
            return (busIndex(mid), .volume)
        }
        guard fn.hasPrefix("bus") else { return nil }
        let rest = String(fn.dropFirst(3))
        guard let letter = rest.first else { return nil }
        let explicitBus: Int? = letter == "x" ? nil : busIndex(String(letter))
        if letter != "x" && explicitBus == nil { return nil }
        let tail = String(rest.dropFirst())
        let action: BusAction
        switch tail {
        case "audio": action = .toggle
        case "audioon": action = .on
        case "audiooff": action = .off
        case "sendtomaster": action = .sendToggle
        case "sendtomasteron": action = .sendOn
        case "sendtomasteroff": action = .sendOff
        case "solo": action = .soloToggle
        case "soloon": action = .soloOn
        case "solooff": action = .soloOff
        default: return nil
        }
        return (explicitBus ?? -1, action)
    }

    private static func performBus(_ bus: Int?, _ action: BusAction, _ value: String, _ e: SwitcherEngine) -> String? {
        var b = bus ?? -1
        if b < 0 {
            // BusX… functions take the bus letter in Value
            guard let v = busIndex(value) else { return "Value=A…G required" }
            b = v
        }
        guard (0..<AudioMixer.busCount).contains(b) else { return "Unknown bus" }
        switch action {
        case .toggle: e.busSettings[b].muted.toggle()
        case .on: e.busSettings[b].muted = false
        case .off: e.busSettings[b].muted = true
        case .volume:
            guard let v = float(value) else { return "Value required" }
            e.setBusVolume(b, v / 100)
        case .sendToggle: e.busSettings[b].sendToMaster.toggle()
        case .sendOn: e.busSettings[b].sendToMaster = true
        case .sendOff: e.busSettings[b].sendToMaster = false
        case .soloToggle: e.busSettings[b].solo.toggle()
        case .soloOn: e.busSettings[b].solo = true
        case .soloOff: e.busSettings[b].solo = false
        }
        return nil
    }

    private static func applyCC(_ fn: String, _ v: Float, _ i: InputSource) {
        var a = i.adjust
        let ch = fn.hasSuffix("rgb") ? "rgb" : String(fn.last!)
        func set(_ r: inout Float, _ g: inout Float, _ b: inout Float, _ value: Float) {
            if ch == "rgb" || ch == "r" { r = value }
            if ch == "rgb" || ch == "g" { g = value }
            if ch == "rgb" || ch == "b" { b = value }
        }
        if fn.contains("gain") {
            set(&a.gainR, &a.gainG, &a.gainB, max(0, min(4, v)))
        } else if fn.contains("gamma") {
            set(&a.gammaR, &a.gammaG, &a.gammaB, max(0.1, min(4, v)))
        } else {
            set(&a.liftR, &a.liftG, &a.liftB, max(-1, min(1, v)))
        }
        i.adjust = a
    }

    private static func titleField(_ fn: String, _ t: TitleInput, _ q: [String: String], _ value: String) -> String? {
        let name = q["selectedname"]
        let index = q["selectedindex"].flatMap { apiInt($0) }
        let isImage = fn.hasPrefix("setimage")
        let idxOpt = isImage ? t.imageFieldIndex(name: name, index: index) :
            (fn == "setcolor" || fn == "setcolour") ? t.fieldIndex(name: name ?? "Background.Fill", index: nil) :
            t.fieldIndex(name: name, index: index)
        guard let idx = idxOpt else { return "Field not found" }
        var doc = t.document
        switch fn {
        case "settext": doc.fields[idx].text = value
        case "settextcolour", "settextcolor", "setcolor", "setcolour":
            let c = colorValue(value)
            guard HexColor.parse(c) != nil else { return "Color as #RRGGBB" }      // (it went on air white)
            doc.fields[idx].color = c
        case "settextvisible", "setimagevisible": doc.fields[idx].visible.toggle()
        case "settextvisibleon", "setimagevisibleon": doc.fields[idx].visible = true
        case "settextvisibleoff", "setimagevisibleoff": doc.fields[idx].visible = false
        case "setimage":
            guard remotePathOK(value) else { return pathRefused }
            doc.fields[idx].imagePath = value
        default: return "Unknown title function"
        }
        t.writeLive(doc)
        return nil
    }

    private static let namedColors: [String: String] = [
        "white": "#FFFFFF", "black": "#000000", "red": "#FF0000", "green": "#00C000", "blue": "#0050FF",
        "yellow": "#FFD000", "orange": "#FF8000", "gray": "#808080", "grey": "#808080", "transparent": "#00000000",
    ]

    /// CloseWindow: does a window (title, SwiftUI id) match the API value? Case and spaces don't matter, so a
    /// window's old title still reaches it by its id: 2.9.4 renamed "Video Call" to "Remote Guests" and
    /// Value=Video Call found nothing (HTTP 500 "Window not open"); "video call" → "videocall" is its id.
    static func closeWindowMatches(title: String, id: String, value: String) -> Bool {
        func compact(_ s: String) -> String { s.lowercased().filter { !$0.isWhitespace } }
        let v = value.lowercased().trimmingCharacters(in: .whitespaces), c = compact(value)
        guard !c.isEmpty else { return false }
        let id = id.lowercased(), t = title.lowercased()
        return t == v || compact(t) == c || id == c || id.hasPrefix(c + "-")
    }

    static func colorValue(_ v: String) -> String {
        let s = v.trimmingCharacters(in: .whitespaces)
        if let named = namedColors[s.lowercased()] { return named }
        return s.hasPrefix("#") ? s : "#" + s
    }

    static func srtFilter(_ value: String) -> (OutputChannel) -> Bool {
        return { o in o.runOrStored.proto == .srt && (apiInt(value).map { o.config.bus == $0 } ?? true) }
    }

    static func streamFilter(_ value: String) -> ((OutputChannel) -> Bool)? {
        guard let idx = apiInt(value) else { return nil }
        return { o in o.config.bus == idx + 1 || o.config.name.hasSuffix("\(idx)") }
    }

    /// StreamingSetURL / Key / Username / Password. Value = "text" or "index,text" (0-based stream output).
    /// A setting that would change the running file half way (other settings are stored for the next start).
    private static let outputBusy = "Stop that output first"

    private static func streamingSet(_ fn: String, _ value: String, _ e: SwitcherEngine) -> String? {
        if !e.outputs.contains(where: { $0.config.kind == .stream }) {
            e.addOutput(OutputConfig.defaultConfig(kind: .stream))
        }
        let streams = e.outputs.filter { $0.config.kind == .stream }
        var idx = 0
        var text = value
        if let comma = value.firstIndex(of: ","), let n = apiInt(value[..<comma]) {
            idx = n
            text = String(value[value.index(after: comma)...])
        }
        guard streams.indices.contains(idx) else { return "Stream index out of range" }
        let o = streams[idx]
        switch fn {
        case "streamingseturl":
            // 2.9.4: from another device a network address only — a file path here was overwritten with the
            // stream (the output wrote to it) once streaming started
            guard remoteStreamOK(text) else { return "Value=rtmp(s):// or srt:// address" }
            if text.lowercased().hasPrefix("srt://") {
                o.config.proto = .custom
                o.config.customURL = text
            } else {
                // 3.0.2: the stored key and sign-in belong to the server they were typed for. Another device that names
                // another server has to send them again (Key / Username / Password after the address).
                let c = o.config
                if remoteCaller, !(c.streamKey.isEmpty && c.rtmpUsername.isEmpty && c.rtmpPassword.isEmpty),
                   APIRules.serverHost(text) == nil || APIRules.serverHost(text) != APIRules.serverHost(c.rtmpServer) {
                    o.config.streamKey = ""; o.config.rtmpUsername = ""; o.config.rtmpPassword = ""
                    note = "New server: the stored stream key and sign-in were cleared. Send StreamingSetKey next."
                    AppLog.info("Output \(c.name): stream server changed from another device, stored key cleared")
                }
                o.config.proto = .rtmp
                o.config.rtmpServer = text
            }
        case "streamingsetkey": o.config.streamKey = text
        case "streamingsetusername": o.config.rtmpUsername = text
        case "streamingsetverifytls": o.config.verifyTLS = !["0", "false", "off", "no"].contains(text.lowercased())   // 3.0.0 (#124)
        default: o.config.rtmpPassword = text
        }
        return nil
    }

    /// AddInput Value="Type|Path", e.g. "Video|/Users/me/a.mp4", "Image|…", "Colour|#FF0000", "NDI|MACHINE (Src)",
    /// "Stream|srt://…", "Title|LowerThird", "VideoCue", "MultiLayout", "Replay|A"
    private static func addInput(_ value: String, _ e: SwitcherEngine) -> String? {
        var parts = value.split(separator: "|", maxSplits: 1).map(String.init)
        if parts.count == 1, ["videocue", "multilayout", "clock", "videocall", "guest", "testsignal", "audioplayer", "telestrator", "title", "gt", "xaml", "replay"].contains(parts[0].lowercased()) { parts.append("") }    // no path needed (2.9.6: Title| = Lower Third)
        guard parts.count == 2 else { return "Value=Type|Path" }
        let type = parts[0].lowercased(), arg = parts[1]
        // 2.9.3: from another device, local files only from media places, stream / web inputs only network addresses
        if ["video", "audiofile", "media", "photos", "pdf", "slides", "powerpoint", "virtualset", "image"].contains(type),
           !remotePathOK(arg) { return pathRefused }
        if ["stream", "srt", "rtmp"].contains(type), !remoteStreamOK(arg) { return "Value=Stream|network address (rtmp, srt, rtsp, http…)" }
        if ["browser", "web", "webbrowser"].contains(type), !remoteURLOK(arg) { return "Value=Browser|http(s) address" }
        var c: InputConfig
        switch type {
        case "video", "audiofile", "media":
            c = InputConfig(kind: .media, name: (arg as NSString).lastPathComponent)
            c.loop = InputConfig.newVideoLoop
            c.url = arg
        case "photos" where isDirectory(arg):  // vMix Photos: a folder as a slideshow
            c = InputConfig(kind: .photos, name: (arg as NSString).lastPathComponent)
            c.slides.path = arg
        case "pdf", "slides", "powerpoint":    // PDF Slides (vMix PowerPoint): a PDF, or a PowerPoint / Keynote deck (2.3.3)
            c = InputConfig(kind: .pdfSlides, name: ((arg as NSString).lastPathComponent as NSString).deletingPathExtension)
            c.slides.path = arg
        case "clock":                          // Value=Clock|clock | countdown | countup | stopwatch (never on air by default)
            c = InputConfig(kind: .clock, name: InputKind.clock.label)
            var cs = ClockSettings()
            if let m = ClockSettings.Mode(rawValue: arg.lowercased()) { cs.mode = m }
            c.clock = cs
        case "multilayout":                    // Value=MultiLayout|name (boxes and scenes: MultiLayouts window / MultiLayout… functions)
            c = InputConfig(kind: .multiLayout, name: arg.isEmpty ? "MultiLayout" : arg)
            c.multiLayout = MultiLayoutSettings.starter
        case "videocall", "guest":             // Value=VideoCall|slot (guests: Video Call window / GuestCall… functions)
            guard GuestCallEngine.enabled else { return "Remote Guests is off (Settings)" }
            let slot = max(1, apiInt(arg) ?? 1)
            c = InputConfig(kind: .videoCall, name: "Guest \(slot)")
            c.guestSlot = slot
            c.browserURL = GuestCallEngine.blankPage
        case "virtualset":                     // Value=VirtualSet|background picture (presenter: VirtualSetPresenter)
            c = InputConfig(kind: .virtualSet, name: arg.isEmpty ? "Virtual Set" : ((arg as NSString).lastPathComponent as NSString).deletingPathExtension)
            c.virtualSet.backgroundPath = arg
        case "videocue":                       // Value=VideoCue| (the cue list is in the Video Cue window / VideoCueAdd)
            c = InputConfig(kind: .videoCue, name: "Video Cue")
        case "telestrator":                    // Value=Telestrator| (clips: Telestrator window / TelestratorAdd)
            c = InputConfig(kind: .telestrator, name: "Telestrator")
        case "audioplayer":                    // Value=AudioPlayer| (tracks: Audio Player window / AudioPlayerAdd); one only
            guard !e.inputs.contains(where: { $0.kind == .audioPlayer }) else { return "There is already an Audio Player input" }
            c = InputConfig(kind: .audioPlayer, name: "Audio Player")
            c.audioFollowsVideo = false
            c.volume = 0                       // fader at −∞ until raised
        case "image", "photos":
            c = InputConfig(kind: .image, name: (arg as NSString).lastPathComponent)
            c.imagePath = arg
        case "colour", "color":
            c = InputConfig(kind: .color, name: "Colour")
            c.color = arg
        case "testsignal":                     // Value=TestSignal  or  TestSignal|{"pattern":"bars100","countdown":true,…}
            c = InputConfig(kind: .color, name: L("테스트 신호"))
            c.color = "bars"
            c.testSignal = arg.isEmpty ? TestSignalSettings()
                : ((try? JSONDecoder().decode(TestSignalSettings.self, from: Data(arg.utf8))) ?? TestSignalSettings())
        case "ndi":
            c = InputConfig(kind: .ndi, name: arg)
            c.ndiSource = arg
        case "omt":                            // Value=OMT|HOST (Source)  or  OMT|omt://host:port
            c = InputConfig(kind: .omt, name: arg)
            c.omtSource = arg
        case "stream", "srt", "rtmp":
            c = InputConfig(kind: .stream, name: publicText(arg))      // 3.0.2: the name is in the state, a key or sign-in is not
            c.url = arg
        case "browser", "web", "webbrowser":
            c = InputConfig(kind: .browser, name: publicText(arg))
            c.browserURL = arg
        case "desktopcapture", "screen":
            c = InputConfig(kind: .screen, name: "Desktop Capture")
            c.screenDisplayID = UInt32(arg) ?? 0
        case "audio", "audioinput":
            c = InputConfig(kind: .audio, name: arg.isEmpty ? "Audio" : arg)
            c.audioDeviceID = CameraInput.audioDevices().first { $0.localizedName == arg || $0.uniqueID == arg }?.uniqueID ?? ""
        case "replay":                         // 2.9.6: Value=Replay|A or Replay|B (Instant Replay channel input; A when empty)
            let ch = arg.uppercased() == "B" || arg == "2" ? 1 : 0
            c = InputConfig(kind: .replay, name: ch == 0 ? "Replay A" : "Replay B")
            c.replayChannel = ch
        case "title", "gt", "xaml":
            let t = TitleTemplate.allCases.first { $0.rawValue.caseInsensitiveCompare(arg) == .orderedSame } ?? .lowerThird
            c = InputConfig(kind: .title, name: t.label)
            c.title = TitleDocument(template: t)
        default:
            return "Unsupported input type \(parts[0])"
        }
        e.addInput(c)
        return nil
    }

    private static func isDirectory(_ path: String) -> Bool {
        let full = (path as NSString).expandingTildeInPath
        return SlowDisk.run(key: "dir:" + full) {
            var dir: ObjCBool = false
            return FileManager.default.fileExists(atPath: full, isDirectory: &dir) && dir.boolValue
        } ?? false
    }

    private static func snapshotAllWindows(_ folder: String) -> Bool {
        let dir = (folder as NSString).expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var n = 0
        for w in NSApp.windows where w.isVisible {
            guard let v = w.contentView ?? nil, v.bounds.width > 20, v.bounds.height > 20,
                  let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: rep)
            n += 1
            let name = w.title.isEmpty ? "window" : w.title.replacingOccurrences(of: "/", with: "-")
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(n)-\(name).png"))
        }
        return n > 0
    }

    private static func snapshotWindow(_ path: String) -> Bool {
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }),
              let v = w.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        // in the window's own look, not the Mac's (words on glass still come out black: only the screen blends them)
        w.effectiveAppearance.performAsCurrentDrawingAppearance { v.cacheDisplay(in: v.bounds, to: rep) }
        // Metal monitors aren't captured by cacheDisplay: paint their current frames in (aspect-fit, like on screen)
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            let ci = CIContext()
            func walk(_ view: NSView) {
                if let m = view as? MonitorLayerView, let pb = m.renderer?.source(), !m.isHiddenOrHasHiddenAncestor {
                    var r = m.convert(m.bounds, to: v)
                    if v.isFlipped { r.origin.y = v.bounds.height - r.maxY }     // CG context is bottom-left
                    let img = CIImage(cvPixelBuffer: pb)
                    if let cg = ci.createCGImage(img, from: img.extent) {
                        let ia = img.extent.width / max(1, img.extent.height)
                        var fit = r
                        if r.width / max(1, r.height) > ia { fit.size.width = r.height * ia; fit.origin.x = r.midX - fit.width / 2 }
                        else { fit.size.height = r.width / ia; fit.origin.y = r.midY - fit.height / 2 }
                        let cgc = ctx.cgContext
                        cgc.setFillColor(CGColor(gray: 0, alpha: 1)); cgc.fill(r)
                        cgc.draw(cg, in: fit)
                    }
                }
                view.subviews.forEach(walk)
            }
            walk(v)
            NSGraphicsContext.restoreGraphicsState()
        }
        let file = path.isEmpty ? (("~/Pictures/HongMix/window.png") as NSString).expandingTildeInPath
                                : (path as NSString).expandingTildeInPath
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: file))) != nil
    }

    // MARK: - XML state

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func tf(_ b: Bool) -> String { b ? "True" : "False" }

    static func typeName(_ k: InputKind) -> String {
        switch k {
        case .camera, .decklink: return "Capture"
        case .media: return "Video"
        case .stream: return "Stream"
        case .ndi: return "NDI"
        case .omt: return "OMT"
        case .color: return "Colour"
        case .image: return "Image"
        case .title: return "GT"
        case .screen: return "DesktopCapture"
        case .browser: return "Browser"
        case .audio: return "Audio"
        case .replay: return "Replay"
        case .videoCue: return "VideoCue"
        case .audioPlayer: return "AudioPlayer"
        case .photos: return "Photos"
        case .pdfSlides: return "PowerPoint"
        case .virtualSet: return "VirtualSet"
        case .multiLayout: return "MultiLayout"
        case .videoCall: return "VideoCall"
        case .clock: return "Clock"
        case .prompter: return "Teleprompter"
        case .telestrator: return "Telestrator"
        }
    }

    /// XML state using the same element/attribute layout as the vMix Web API, so existing
    /// control surfaces (e.g. Bitfocus Companion's vMix module) can read it.
    static func stateXML(_ e: SwitcherEngine) -> String {
        var x = "<vmix>"
        // version is reported for protocol compatibility with existing control surfaces
        x += "<version>27.0.0.0</version><edition>HongMix</edition><preset></preset>"
        x += "<format>\(esc(e.apiFormatName))</format>"
        x += "<inputs>"
        for (idx, i) in e.inputs.enumerated() {
            let m = e.audioMixer.meter(for: i.id)
            let state = i.supportsTransport ? (i.playing ? "Running" : "Paused") : "Running"
            let busList = AudioBus.letters(i.buses).map { String($0) }.joined(separator: ",")
            x += "<input key=\"\(i.id.uuidString.lowercased())\" number=\"\(idx + 1)\" type=\"\(typeName(i.kind))\" "
            x += "title=\"\(esc(i.name))\" shortTitle=\"\(esc(i.name))\" state=\"\(state)\" "
            x += "position=\"\(safeInt(i.position * 1000))\" duration=\"\(safeInt(i.duration * 1000))\" "
            if i.neverOnAir { x += "hmNeverOnAir=\"True\" " }
            if let c = i as? ClockInput { x += "hmClock=\"\(c.settings.mode.rawValue)\" hmClockRunning=\"\(tf(c.running))\" " }
            if i.markIn >= 0 { x += "markIn=\"\(safeInt(i.markIn * 1000))\" " }
            if i.markOut > 0 { x += "markOut=\"\(safeInt(i.markOut * 1000))\" " }
            x += "loop=\"\(tf(i.looping))\" muted=\"\(tf(i.muted))\" volume=\"\(safeInt(Double(i.volume * 100).rounded()))\" "
            x += "balance=\"\(i.balance)\" solo=\"\(tf(i.solo))\" soloPFL=\"\(tf(i.solo))\" audiobusses=\"\(busList)\" "
            if !i.busSends.isEmpty {   // HongMix: own bus levels, e.g. "A:50:own,B:80" (level 0…100, own = not following the fader)
                x += "hmBusSends=\"\(i.busSends.sorted { $0.key < $1.key }.map { "\($0.key):\(safeInt(Double($0.value.level * 100).rounded()))\($0.value.followsFader ? "" : ":own")" }.joined(separator: ","))\" "
            }
            if i.audioFX.anyPlugin { x += "hmPlugins=\"\(i.audioFX.pluginList)\" " }
            if i.destination != .normal { x += "hmDestination=\"\(i.destination.label)\" " }   // with ME 2: Both / ME1 / ME2
            x += "gainDb=\"\(i.gainDB)\" audioauto=\"\(tf(i.audioFollowsVideo))\" "
            if let f = i as? FFmpegInput, f.isList { x += "selectedIndex=\"\(f.playlistIndex + 1)\" " }
            if let s = i as? SlideDeckInput, s.count > 0 { x += "selectedIndex=\"\(s.currentIndex + 1)\" hmSlideCount=\"\(s.count)\" " }
            x += "hmState=\"\(i.state)\" hmStatus=\"\(esc(publicText(i.status)))\" "
            if !i.lutPath.isEmpty {
                let st = LUTCache.shared.error(i.lutPath) ?? (LUTCache.shared.isLoaded(i.lutPath) ? "loaded" : "loading")
                x += "lut=\"\(esc(i.lutPath))\" lutState=\"\(esc(st))\" lutApplied=\"\(tf(i.composed != nil))\" "
            }
            x += String(format: "meterF1=\"%.4f\" meterF2=\"%.4f\"", m.0, m.1)
            x += ">\(esc(i.name))"
            if let t = i as? TitleInput {
                var ti = 0, ii = 0
                for f in t.document.fields {
                    switch f.kind {
                    case .text:
                        x += "<text index=\"\(ti)\" name=\"\(esc(f.id))\">\(esc(t.displayText(f)))</text>"
                        ti += 1
                    case .image:
                        x += "<image index=\"\(ii)\" name=\"\(esc(f.id))\">\(esc(f.imagePath))</image>"
                        ii += 1
                    case .shape:
                        break
                    case .table:        // HongMix: the table's CSV text
                        x += "<table name=\"\(esc(f.id))\">\(esc(f.text))</table>"
                    case .video, .lottie:   // HongMix 3.0.1: media layer (file path)
                        x += "<media name=\"\(esc(f.id))\">\(esc(f.imagePath))</media>"
                    }
                }
            }
            if let f = i as? FFmpegInput, f.isList {
                x += "<list>"
                for (k, item) in f.playlist.enumerated() {
                    x += k == f.playlistIndex ? "<item selected=\"true\">\(esc(item))</item>" : "<item>\(esc(item))</item>"
                }
                x += "</list>"
            }
            let a = i.adjust
            if a != VideoAdjust() {
                x += String(format: "<position panX=\"%.3f\" panY=\"%.3f\" zoomX=\"%.3f\" zoomY=\"%.3f\" />",
                            a.panX, a.panY, a.zoom * a.zoomX, a.zoom * a.zoomY)
            }
            x += "</input>"
        }
        x += "</inputs><overlays>"
        for c in 0..<SwitcherEngine.overlayCount {
            let n = e.overlayOn[c] ? e.number(ofID: e.overlayIDs[c]) : 0
            x += n > 0 ? "<overlay number=\"\(c + 1)\">\(n)</overlay>" : "<overlay number=\"\(c + 1)\" />"
        }
        x += "</overlays>"
        x += "<preview>\(e.number(ofID: e.previewID))</preview><active>\(e.number(ofID: e.programID))</active>"
        x += "<fadeToBlack>\(tf(e.ftbOn))</fadeToBlack><transitions>"
        for (i, t) in e.transitionSlots.enumerated() {
            x += "<transition number=\"\(i + 1)\" effect=\"\(t.type.label)\" duration=\"\(t.durationMs)\" />"
        }
        x += "</transitions>"
        x += MixEffectsAPI.stateXML(e)
        // a recording that failed (disk full, no write access) is not reported as recording to Companion etc.
        let recordingOK = e.outputs.contains { $0.config.kind == .record && $0.running && $0.health != .failing }
        // 3.0.7: only while something is paused, so nothing changes for who never pauses. "True" = none of them records now
        func pausedXML(_ iso: Bool) -> String {
            let rows = e.recordRows.filter { $0.iso == iso }, n = rows.filter { $0.pausedSince != nil }.count
            return n == 0 ? "" : " paused=\"\(tf(n == rows.count))\" pausedCount=\"\(n)\""
        }
        x += "<recording\(pausedXML(false))>\(tf(recordingOK))</recording>"
        x += "<external>\(tf(e.anyExternalRunning))</external>"
        x += "<streaming>\(tf(e.anyRunning(kind: .stream)))</streaming>"
        x += "<playList>False</playList><multiCorder\(pausedXML(true))>\(tf(e.multiCorderOn))</multiCorder>"
        if let err = e.multiCorderError { x += "<hmMultiCorderError>\(esc(err))</hmMultiCorderError>" }
        let cf = e.captions.currentFrame
        x += "<hmCaptions running=\"\(tf(e.captions.running))\" rows=\"\(cf.rows.count)\" layout=\"\(cf.style.preset)\" status=\"\(esc(e.captions.status))\">\(esc(cf.rows.map(\.text).joined(separator: " / ")))</hmCaptions>"
        let rp = ReplayEngine.shared
        x += "<hmReplay events=\"\(rp.events.count)\" recording=\"\(tf(rp.recording))\" exporting=\"\(rp.exports.count)\">\(esc(rp.exportMessage))</hmReplay>"
        for d in rp.delayState() {    // 3.0.2 Simple Delay (one per channel)
            x += "<hmReplayDelay channel=\"\(d["channel"] ?? "")\" mode=\"\(d["mode"] ?? "")\" delay=\"\(d["delay"] ?? 0)\" "
            x += "distance=\"\(d["distance"] ?? 0)\" held=\"\(tf(d["held"] as? Bool ?? false))\" building=\"\(tf(d["building"] as? Bool ?? false))\" "
            x += "locked=\"\(tf(d["locked"] as? Bool ?? false))\" onAir=\"\(tf(d["onAir"] as? Bool ?? false))\" camera=\"\(d["camera"] ?? 1)\" "
            x += "late=\"\(d["late"] ?? 0)\" lateLongest=\"\(d["lateLongest"] ?? 0)\" lateSound=\"\(d["lateSound"] ?? 0)\" "
            x += "max=\"\(d["max"] ?? -1)\">\(esc(d["warning"] as? String ?? ""))</hmReplayDelay>"
        }
        x += "<fullscreen>\(tf(FullscreenOutput.shared.isShowing))</fullscreen>"
        for vc in VideoCueEngine.players {    // Video Cue (player 1 first): the list, the selected cue and the one on air (feedback for Companion / Stream Deck)
            let liveCue = vc.liveIndex
            x += "<hmVideoCue player=\"\(vc.number)\" selected=\"\(vc.selected + 1)\" live=\"\(liveCue.map { String($0 + 1) } ?? "")\" "
            x += "list=\"\(vc.shown + 1)\" listName=\"\(esc(vc.listName(vc.shown)))\" paused=\"\(tf(vc.livePaused))\" "
            x += "remaining=\"\(vc.remaining.map { String(format: "%.1f", $0) } ?? "")\">"
            for (k, c) in vc.list.cues.enumerated() {
                x += "<cue number=\"\(k + 1)\" name=\"\(esc(c.displayName))\" kind=\"\(c.kind.rawValue)\" "
                x += "selected=\"\(tf(k == vc.selected))\" live=\"\(tf(k == liveCue))\" group=\"\(esc(vc.list.groups?.first { $0.id == c.group }?.name ?? ""))\" />"
            }
            for k in vc.lists.indices { x += "<list number=\"\(k + 1)\" name=\"\(esc(vc.listName(k)))\" shown=\"\(tf(k == vc.shown))\" />" }
            x += "</hmVideoCue>"
        }
        for (idx, i) in e.inputs.enumerated() {     // MultiLayouts: scene on air and visible boxes per MultiLayout input
            guard let m = i as? MultiLayoutInput else { continue }
            let s = m.multiLayout
            let on = s.scenes.indices.contains(s.scene) ? s.scenes[s.scene] : nil
            let boxes = on.map { sc in sc.boxes.indices.filter { sc.boxes[$0].visible }.map { String($0 + 1) }.joined(separator: ",") } ?? ""
            x += "<hmMultiLayout input=\"\(idx + 1)\" key=\"\(i.id.uuidString.lowercased())\" scene=\"\(on == nil ? "" : String(s.scene + 1))\" "
            x += "sceneName=\"\(esc(on?.name ?? ""))\" boxes=\"\(boxes)\">"
            for (k, sc) in s.scenes.enumerated() {
                x += "<scene number=\"\(k + 1)\" name=\"\(esc(sc.name))\" active=\"\(tf(k == s.scene))\" />"
            }
            x += "</hmMultiLayout>"
        }
        x += "<audio>"
        for b in 0..<AudioMixer.busCount {
            let s = e.busSettings[b]
            let m = e.audioMixer.busMeter(b)
            let tag = b == 0 ? "master" : "bus\(AudioBus.all[b])"
            x += "<\(tag) volume=\"\(safeInt(Double(s.volume * 100).rounded()))\" muted=\"\(tf(s.muted))\" "
            x += String(format: "meterF1=\"%.4f\" meterF2=\"%.4f\" ", m.0, m.1)
            if b == 0 {
                x += "headphonesVolume=\"\(safeInt(Double(e.headphonesVolume * 100).rounded()))\" />"
            } else {
                x += "sendToMaster=\"\(tf(s.sendToMaster))\" solo=\"\(tf(s.solo))\" name=\"\(esc(s.title(b)))\" color=\"\(s.colorHex(b))\" plugins=\"\(s.fx.pluginList)\" />"
            }
        }
        x += "</audio><message>\(esc(publicText(e.lastMessage)))</message>"
        if GuestCallEngine.enabled || GuestCallEngine.shared.active {    // Guest Call (VDO.Ninja): the call and its guests (option off: XML as before)
            let gc = GuestCallEngine.shared
            x += "<guestCall active=\"\(tf(gc.active))\" connected=\"\(tf(gc.connected))\">"
            for g in gc.call.guests {
                let stage: String
                switch g.stage {
                case .waiting: stage = "waiting"
                case .greenRoom: stage = "greenroom"
                case .onInput(let s): stage = "input\(s)"
                }
                x += "<guest id=\"\(esc(g.streamID))\" name=\"\(esc(g.label))\" stage=\"\(stage)\" ready=\"\(tf(g.ready))\" live=\"\(tf(g.live))\" muted=\"\(tf(g.muted))\" confirmRejoin=\"\(tf(g.confirmRejoin))\" />"
            }
            x += "</guestCall>"
        }
        x += "<dataSources>"
        for d in e.dataSources.sources {
            let fr = d.freshness()
            var ageSec = -1, stale = false, failed = false
            switch fr {
            case .fresh: ageSec = d.lastSuccess.map { max(0, Int(Date().timeIntervalSince($0))) } ?? -1
            case .stale(let a): ageSec = a; stale = true
            case .failed(let a): ageSec = a; stale = true; failed = true
            }
            x += "<dataSource name=\"\(esc(d.config.name))\" rows=\"\(d.rows.count)\" row=\"\(d.config.row + 1)\" status=\"\(esc(publicText(d.status)))\" stale=\"\(tf(stale))\" failed=\"\(tf(failed))\" ageSeconds=\"\(ageSec)\" freezeOnAir=\"\(tf(d.config.freezeOnAir))\" keepLast=\"\(tf(d.config.keepLast))\" />"
        }
        x += "</dataSources>"
        // HongMix diagnostics (ignored by vMix clients)
        for i in e.inputs {
            let st = i.video.stats
            let ad = i.audio.diagnostics
            let mixAudio = i.mixAudioDiagnostics
            let decodeMode = (i as? FFmpegInput)?.videoDecodeModeName() ?? "n/a"
            x += String(format: "<inputStats number=\"%d\" fps=\"%.2f\" measuredFps=\"%.2f\" jitterMs=\"%.2f\" maxGapMs=\"%.2f\" late=\"%d\" w=\"%d\" h=\"%d\" status=\"%@\" decodeMode=\"%@\" sourceDropped=\"%d\" signalLost=\"%@\" audioBufferMs=\"%.1f\" audioWritten=\"%lld\" audioRead=\"%lld\" audioShortReads=\"%lld\" mixPrimes=\"%lld\" mixUnderflows=\"%lld\" ptsUs=\"%lld\" ptsStepMs=\"%.2f\" programReuseTicks=\"%llu\" maxProgramFrameAgeMs=\"%.2f\" />",
                        e.number(of: i), st.fps, st.updateFPS, st.jitterMs, st.maxGapMs, st.late, st.width, st.height, esc(publicText(i.status)), esc(decodeMode), i.video.sourceDropped,
                        tf(i.signalLost), Double(ad.available) / 48.0, ad.written, ad.read, ad.shortReads,
                        mixAudio.primes, mixAudio.underflows, st.latestPTSUs, st.lastPTSStepMs,
                        st.repeatedProgramTicks, st.maxProgramFrameAgeMs)
            // where a live source's sound arrives late: the longest gap between writes since the last read
            if x.hasSuffix(" />") { x.removeLast(3) }
            x += String(format: " audioWriteMaxGapMs=\"%.1f\"", i.audio.takeMaxWriteGapMs())
            // 2.9.6: underflows judged ~1.5 s after they happen. Silent = the source sent no audio (stall, flap, loss);
            // Starved = the sound came (late) but HongMix's ring ran dry: only this one is a HongMix problem.
            let split = i.underflowSplit
            x += String(format: " mixUnderflowsSourceSilent=\"%lld\" mixUnderflowsRingStarved=\"%lld\" audioJitterExtraMs=\"%d\"",
                        split.silent, split.starved, split.jitterExtraMs)
            // 2.9.6 (248): sound skipped / held back while audible (lip-sync re-align): heard, but not an underflow.
            // videoAVDelayMs = how long this live input's picture waits for its sound (live lip sync).
            let sk = i.audioSkipDiagnostics
            x += String(format: " audioSkips=\"%lld\" audioSkipMaxMs=\"%.1f\" audioRealignWaits=\"%lld\" videoAVDelayMs=\"%.1f\"",
                        sk.skips, sk.skipMaxMs, sk.waits, i.video.currentAVDelay * 1000)
            if let n = i as? NDIInput {
                let d = n.receiveDiagnostics()
                x += String(format: " ndiVideoCallbackMaxMs=\"%.1f\" ndiAudioGapMaxMs=\"%.1f\"", d.videoCallbackMs, d.audioGapMs)
            }
            x += " />"
            if let u = i.upscaler {
                x += String(format: "<inputUpscaleStats number=\"%d\" state=\"%@\" factor=\"%.2f\" ms=\"%.2f\" srcW=\"%d\" srcH=\"%d\" />",
                            e.number(of: i), "\(u.state)", u.factor, u.averageMs, u.sourceSize.0, u.sourceSize.1)
            }
            if let fi = i as? FFmpegInput, let ss = fi.srtStats() {
                // HongMix extension: SRT receive link (no peer address — the XML may be shown on other devices)
                let link = e.srtMonitor.links.first { $0.id == "in:\(i.id)" }
                x += String(format: "<inputSrtStats number=\"%d\" connected=\"%@\" mode=\"%@\" rttMs=\"%.1f\" lossPercent=\"%.2f\" lost=\"%lld\" retransmitted=\"%lld\" dropped=\"%lld\" recentDrops=\"%lld\" rateMbps=\"%.2f\" bufferMs=\"%d\" latencyMs=\"%d\" recommendedLatencyMs=\"%d\" />",
                            e.number(of: i), tf(ss.connected), esc(ss.mode), ss.rttMs, ss.lossPercent, ss.lost, ss.retransmitted,
                            ss.dropped, link?.recentDrops ?? 0, ss.rateMbps, ss.bufferMs, ss.latencyMs, link?.recommendedLatency ?? 0)
            }
            if let fileInput = i as? FFmpegInput, let q = fileInput.audioQueueDiagnostics() {
                x += String(format: "<inputAudioQueueStats number=\"%d\" currentMs=\"%.1f\" peakMs=\"%.1f\" lateChunks=\"%llu\" maxLateMs=\"%.1f\" pcmMinBeforeReadMs=\"%@\" />",
                            e.number(of: i), Double(q.queued_frames) / 48.0, Double(q.peak_queued_frames) / 48.0,
                            q.late_chunks, Double(q.max_lateness_us) / 1000.0,
                            ad.minReadAvailable.map { String(format: "%.1f", Double($0) / 48.0) } ?? "")
            }
        }
        for a in e.audioMixer.outputRingStats {
            x += String(format: "<audioOutputStats name=\"%@\" underflowCallbacks=\"%llu\" underflowFrames=\"%llu\" primingSilenceFrames=\"%llu\" queuedMs=\"%.1f\" />",
                        esc(a.name), a.shortReads, a.shortFrames, a.primingSilenceFrames, Double(a.availableFrames) / 48.0)
        }
        for i in e.inputs {
            if let st = (i as? FFmpegInput)?.srtStats() {
                x += String(format: "<srtStats input=\"%d\" mode=\"%@\" peer=\"%@\" rttMs=\"%.1f\" rateMbps=\"%.2f\" lossPct=\"%.2f\" lost=\"%lld\" retrans=\"%lld\" dropped=\"%lld\" bufferMs=\"%d\" latencyMs=\"%d\" />",
                            e.number(of: i), st.mode, st.peer, st.rttMs, st.rateMbps, st.lossPercent, st.lost, st.retransmitted, st.dropped, st.bufferMs, st.latencyMs)
            }
            if let ns = (i as? NDIInput)?.ndiStats() {   // HongMix extension: NDI receive health (read-only)
                x += String(format: "<ndiStats input=\"%d\" connected=\"%@\" connections=\"%d\" fps=\"%.2f\" width=\"%d\" height=\"%d\" dropped=\"%lld\" queued=\"%d\" ageMs=\"%lld\" health=\"%d\" />",
                            e.number(of: i), tf(ns.connected), ns.connections, ns.fps, ns.width, ns.height,
                            ns.dropped, ns.queued, ns.frameAgeMs, ns.health.rawValue)
            }
        }
        for o in e.outputs {
            if let st = o.srtStats() {
                x += String(format: "<srtStats output=\"%@\" mode=\"%@\" peer=\"%@\" rttMs=\"%.1f\" rateMbps=\"%.2f\" lossPct=\"%.2f\" lost=\"%lld\" retrans=\"%lld\" dropped=\"%lld\" bufferMs=\"%d\" latencyMs=\"%d\" />",
                            esc(o.config.name), st.mode, st.peer, st.rttMs, st.rateMbps, st.lossPercent, st.lost, st.retransmitted, st.dropped, st.bufferMs, st.latencyMs)
            }
        }
        // every output (also stopped ones) and what it shows, for Companion / Stream Deck feedback (SetOutputSource)
        x += "<hmOutputs>"
        for (k, o) in e.outputs.enumerated() {
            x += "<output number=\"\(k + 1)\" name=\"\(esc(o.config.name))\" kind=\"\(o.config.kind.rawValue)\" "
            x += "running=\"\(tf(o.running))\" source=\"\(esc(outputSourceName(o.config, e)))\" />"
        }
        x += "</hmOutputs>"
        for o in e.outputs where o.running {
            x += "<outputStats name=\"\(esc(o.config.name))\" kind=\"\(o.config.kind.rawValue)\" state=\"\(o.state)\" message=\"\(esc(publicText(o)))\" stats=\"\(esc(o.statsText))\" framesLost=\"\(o.framesLost)\" delayMs=\"\(o.delayBufferedMs)\" dumped=\"\(tf(o.delayDumped))\" file=\"\(esc(o.lastFile))\" backupFile=\"\(esc(o.backupFile))\" backupState=\"\(o.backupState)\" mainDiskFailed=\"\(tf(o.mainDiskFailed))\" spills=\"\(o.spillCount)\" remaining=\"\(o.remainingSeconds.map { String(safeInt($0)) } ?? "")\" backupRemaining=\"\(o.backupRemainingSeconds.map { String(safeInt($0)) } ?? "")\" diskWarning=\"\(tf(e.recordingSafety.diskWarning))\" uptime=\"\(Int(o.uptime ?? 0))\" paused=\"\(tf(o.pausedSince != nil))\" reconnects=\"\(o.reconnectCount)\" sharedWith=\"\(o.sharedWith)\" kbpsHistory=\"\(o.kbpsHistoryText())\" />"
        }
        for b in e.inputs.compactMap({ $0 as? BrowserInput }) {
            let st = b.video.stats
            x += String(format: "<browserCapture title=\"%@\" mode=\"%@\" updateFps=\"%.1f\" engine=\"%@\" back=\"%d\" forward=\"%d\" />",
                        esc(b.name), b.captureMode, st.updateFPS, String(cString: mc_web_version()), b.canGoBack ? 1 : 0, b.canGoForward ? 1 : 0)
        }
        x += String(format: "<renderStats avgMs=\"%.2f\" maxMs=\"%.2f\" dropped=\"%d\" droppedRaw=\"%d\" uiStallMs=\"%.0f\" outputMonitorFps=\"%d\" uiUpdates=\"%@\" slowTick=\"%@\" />",
                    e.renderMs, e.renderMsPeak, e.droppedTicks, e.droppedRawTicks, e.uiStallMs, MonitorRenderer.drawsPerSecond, esc(e.uiUpdateReport), esc(e.slowTickReport))
        x += "<encoderLoss " + EncoderLoss.Kind.allCases.map { "\($0.rawValue)=\"\(EncoderLoss.total($0))\"" }.joined(separator: " ")
        x += " last=\"\(EncoderLoss.lastDate.map { ISO8601DateFormatter().string(from: $0) } ?? "")\" />"
        let asked = Date(), lossDate = ISO8601DateFormatter()
        for o in EncoderLoss.outputs {      // unit: pictures, except sound (ms), replayDisk (packets) and fileEnd (files)
            x += "<outputLoss kind=\"\(o.kind.rawValue)\" output=\"\(esc(o.name))\" now=\"\(o.losing(asked))\" last10s=\"\(o.recentLost(asked))\" since=\"\(lossDate.string(from: o.since))\" sinceThen=\"\(o.inRun)\" last=\"\(lossDate.string(from: o.last))\" total=\"\(o.total)\" />"
        }
        for f in EncoderLoss.filesWaiting {
            x += "<fileWriting output=\"\(esc(f.name))\" behindMs=\"\(f.w.nowMs)\" mostMs=\"\(f.w.mostMs)\" waitingBytes=\"\(f.w.bytes)\" />"
        }
        let load = { (l: Double?) in l.map { String(Int(($0 * 100).rounded())) } ?? "unknown" }, ask = EncodeWarning.shared.ask
        x += "<encodeLoad now=\"\(load(e.encodeLoad(adding: nil)))\" nowApart=\"\(load(e.encodeLoad(adding: nil, apart: true)))\" settings=\"\(load(e.encodeLoadOfSettings()))\" asking=\"\(ask.map { "\($0.place)" } ?? "")\" asked=\"\(ask.map { load($0.load) } ?? "")\" hevc=\"\(ask?.hevc ?? false)\" asks=\"\(EncodeWarning.shared.asked)\" />"
        let stop = RecordingStop.shared
        x += "<hmRecordingStop rec=\"\(tf(stop.rec))\" text=\"\(esc(stop.fullText))\">" + stop.items.map {
            "<item kind=\"\($0.kind)\" name=\"\(esc($0.title))\" why=\"\($0.why.rawValue)\" tries=\"\($0.tries)\" gaveUp=\"\(tf($0.gaveUp))\" fileThere=\"\(tf($0.fileThere))\" />"
        }.joined() + "</hmRecordingStop>"
        let notice = FrameLossNotice.shared
        x += "<frameLossNotice look=\"\(notice.look.rawValue)\" total=\"\(notice.detail.total)\" />"
        let reads = ReplayEngine.shared.deckReads
        let late = ReplayEngine.shared.lateReads         // a running Delay: pictures that stayed on air for another tick, the longest stay, frames without sound
        x += "<replayDecks early=\"\(reads.early)\" missing=\"\(reads.missing)\" late=\"\(late[0].pictures + late[1].pictures)\""
        for (n, l) in zip(["A", "B"], late) { x += " late\(n)=\"\(l.pictures)\" longest\(n)=\"\(l.longest)\" sound\(n)=\"\(l.sound)\"" }
        x += " />"
        x += "<schedule>"
        let now = Date()
        let iso = ISO8601DateFormatter()
        for (k, a) in e.scheduler.actions.enumerated() {
            x += "<action index=\"\(k + 1)\" name=\"\(esc(a.name))\" enabled=\"\(tf(a.enabled))\" time=\"\(a.timeText)\" days=\"\(a.weekdays.map(String.init).joined(separator: ","))\" function=\"\(esc(a.function))\" input=\"\(esc(a.input))\" value=\"\(esc(a.value))\" next=\"\(a.nextFire(after: now).map { iso.string(from: $0) } ?? "")\" lastFired=\"\(a.lastFired.map { iso.string(from: $0) } ?? "")\" />"
        }
        x += "</schedule>"
        x += HyperDeckEngine.shared.xml { esc($0) }   // HongMix: decks for Companion feedback (option on)
        x += VideohubEngine.shared.xml { esc($0) }
        x += MainActor.assumeIsolated { FeatureCenter.shared.xml() }      // 3.0.1: Turn On Features (Companion feedback)
        x += "</vmix>"
        return x
    }

    /// "0121..." — one digit per input: 0 off, 1 program, 2 preview.
    static func tallyString(_ e: SwitcherEngine) -> String {
        e.inputs.map { String(e.tally(of: $0)) }.joined()
    }
}

/// QC: how long the main window takes for one step of a resize. One step after the other with nothing between them, so the time from
/// one to the next is all the main thread does for it: the frame, the layout, the hand-over to the display.
private enum WindowSweep {
    static func run(_ w: NSWindow, steps: Int) {
        let start = w.frame; var ms: [Double] = [], n = 0, last = 0.0
        func step() {
            let t = CACurrentMediaTime()
            if n > 1 { ms.append((t - last) * 1000) }                       // the first one also opens caches
            last = t
            guard n < steps else {
                w.setFrame(start, display: true)
                let s = ms.sorted(), c = s.count
                AppLog.info(String(format: "Window sweep: %d steps, mean %.1f, median %.1f, 90%% %.1f, worst %.1f ms, over 16.7: %d, over 33: %d", c,
                                   s.reduce(0, +) / Double(max(1, c)), s[c / 2], s[c * 9 / 10], s[c - 1], s.filter { $0 > 16.7 }.count, s.filter { $0 > 33.4 }.count))
                return
            }
            let k = CGFloat(n < steps / 2 ? n : steps - n) + 1
            n += 1
            w.setFrame(NSRect(x: start.minX, y: start.maxY - start.height - k * 4, width: start.width + k * 6, height: start.height + k * 4), display: true)
            RunLoop.main.perform(inModes: [.common]) { step() }
        }
        step()
    }
}
