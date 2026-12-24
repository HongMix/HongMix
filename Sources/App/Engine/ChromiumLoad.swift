import Foundation

/// 2.9.5: when the built-in Chromium (CEF) is loaded.
///
/// Loading CEF installs its allocator (PartitionAlloc) as the malloc of the whole process: from then on every
/// allocation, NDI's and FFmpeg's included, goes through it, and under heavy load it can stop the app with an
/// out-of-memory trap (seen with 2.9.4: libndi's operator new → CEF trap). The hook also can't safely go in while
/// engine threads run (the old "decoder freeing memory" crash), so it is loaded at launch or not at all.
///
/// Rule: CEF loads at launch only if the saved session has a Chromium browser input (or the option "Chromium
/// 항상 미리 준비" is on). After 3.0.2: a browser input added later in the session opens in the helper process (HongMix Web
/// Host), so it is Chromium at once: no window on the desktop, no screen recording, its sound in the mixer. It used to open
/// in Safari/WebKit until the next launch, and only its editor said so. WebKit stays for a build without the helper.
enum ChromiumLoad {
    /// Option (Settings > Engine): load Chromium at every launch, as before 2.9.5. Default off.
    static let alwaysKey = "chromiumAlwaysPreload"
    /// 2.9.6 option (Settings > Engine, experimental, default off): Chromium runs in its own helper process
    /// ("HongMix Web Host"), so its allocator never becomes HongMix's malloc. Read once at launch.
    static let outOfProcessKey = "chromiumOutOfProcess"

    /// main(), first: switch the engine to the helper process when the option is on (before anything loads).
    static func configureAtLaunch() {
        if UserDefaults.standard.bool(forKey: outOfProcessKey) { mc_web_set_out_of_process(1) }
    }

    /// main(), before the app starts: load CEF now?
    static func shouldPreload() -> Bool {
        if mc_web_out_of_process() != 0 { return false }   // nothing to load into HongMix: the helper does it
        if UserDefaults.standard.bool(forKey: alwaysKey) { return true }
        guard let data = try? Data(contentsOf: ProjectFile.autosaveURL) else { return false }
        return sessionUsesChromium(data)
    }

    /// A Chromium browser input in a saved session (JSON only: nothing of the app is up yet). A file that can't be
    /// read as JSON keeps the old behavior (load), so a browser input in it is never shown in the wrong engine.
    static func sessionUsesChromium(_ data: Data) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return true }
        guard let inputs = obj["inputs"] as? [[String: Any]] else { return false }
        return inputs.contains { ($0["kind"] as? String) == InputKind.browser.rawValue && ($0["browserUseWebKit"] as? Bool) != true }
    }

    /// This session has Chromium (loaded at launch, or out of process: always ready, even for inputs added later).
    static var loaded: Bool { mc_web_loaded() != 0 }
    /// Main thread, a Chromium input starts: true when Chromium can show it now, in the helper process if it wasn't loaded at launch.
    static func ready() -> Bool {
        if !loaded {
            mc_web_set_out_of_process(1)
            if loaded { AppLog.info("Chromium: not loaded at launch, running in the helper process this session") }
        }
        return loaded
    }
    private static let hasHelper = FileManager.default.isExecutableFile(atPath:
        Bundle.main.bundlePath + "/Contents/Helpers/HongMix Web Host.app/Contents/MacOS/HongMix Web Host")
    /// Chromium is there but can't start before the next launch: Chromium inputs use WebKit until then.
    static var afterRestart: Bool { mc_web_available() != 0 && !loaded && !hasHelper }
}
