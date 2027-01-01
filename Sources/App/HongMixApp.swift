import SwiftUI
import AppKit
import UniformTypeIdentifiers
import os

/// `--backstage` runs the crash safety net (Backstage.swift) instead of the switcher.
@main
enum HongMixMain {
    static func main() {
        let args = CommandLine.arguments
        NDITransport.dropInherited()     // before any child: Backstage and helpers don't pass our NDI setting on
        if let i = args.firstIndex(of: MediaProbe.flag), i + 1 < args.count { MediaProbe.runChild(args[i + 1]) }
        if args.contains(Backstage.flag) { Backstage.run() } else {
            // Chromium's framework hooks malloc when it loads: do it now, before any decoder thread exists, so a
            // browser input added later (even during a show) can't race a decoder freeing memory (EXC_BREAKPOINT)
            StorageManager.beforeLaunch()      // a browser cache clear asked for last time (before Chromium loads)
            // 2.9.5: only when the saved session uses Chromium (or the option says always): see ChromiumLoad
            ChromiumLoad.configureAtLaunch()   // 2.9.6: experimental out-of-process Chromium (default off)
            if ChromiumLoad.shouldPreload() { _ = mc_web_preload() }
            HongMixApp.main()
        }
    }
}

struct HongMixApp: App {
    /// Must run before anything reads UserDefaults (first stored property).
    private let migrated: Bool = {
        let r = DefaultsMigration.run()
        DefaultsMigration.migrateFolders()
        if let line = NDITransport.apply() { AppLog.info(line) }     // before anything loads libndi
        return r
    }()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// @Observable: views read it with @Environment(SwitcherEngine.self). The App struct is created once.
    private let engine = SwitcherEngine()
    /// Changing the language rebuilds the window contents (engine and inputs keep running).
    @AppStorage(AppLanguage.defaultsKey) private var language = AppLanguage.current.rawValue
    /// Changing the skin rebuilds every window too, so Replay/Scopes/Statistics/Settings repaint.
    @AppStorage(AppSkin.defaultsKey) private var skin = AppSkin.current.rawValue
    @AppStorage(AppLook.key) private var hardware = true
    @AppStorage(AppLook.textureKey) private var metalTexture = false
    @AppStorage(AppLook.tallyHeaderKey) private var tallyHeader = false
    @AppStorage(AppLook.compactKey) private var compact = false
    private var look: String { (hardware ? (metalTexture ? "hw-metal" : "hw") : "clean") + (tallyHeader ? "-tb" : "") + (compact ? "-compact" : "") }

    var body: some Scene {
        let _ = AppSkin.sync(skin)
        let _ = AppLook.sync(hardware)
        let _ = AppLook.syncTexture(metalTexture)
        let _ = AppLook.syncTallyHeader(tallyHeader)
        let _ = AppLook.syncCompact(compact)
        Window("HongMix", id: "main") {
            InterfaceZoomed {
                ContentView().id(language + skin + look)
                LaunchOverlay()
            }
                .environment(engine)
                .preferredColorScheme(.dark)
                .onAppear {
                    appDelegate.engine = engine
                    ProjectIO.engineRef = engine
                    AppLog.captureFFmpeg()
                    AppLog.info("HongMix \(AppInfo.version) (\(AppInfo.build)) started · macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
                    mc_ndi_set_extra_ips(UserDefaults.standard.string(forKey: "ndiExtraIPs") ?? "")
                    engine.startEngine()
                    MixerLink.register(engine)
                    ProjectIO.restoreLastSession(into: engine)
                    if NDIStagger.active {      // 2.9.5: Backstage saw two crashes within 30 s
                        AppLog.error("Crash loop: restarted with NDI inputs connecting one by one")
                        engine.blackbox.record(.crashLoop, L("30초 안에 두 번 종료되어 다시 시작했습니다. NDI 입력을 1초 간격으로 하나씩 연결합니다."))
                    }
                    ProjectIO.startAutosave(engine)
                    MacLink.shared.start()                          // nothing at all while it is off (default)
                    StorageManager.shared.start(engine: engine)     // replay leftovers, automatic log cleanup
                    RecoveryWriter.shared.sync(engine: engine)      // heartbeat + live state (crash safety net)
                    LaunchModel.shared.onFinished = { [engine] in AfterLaunch.run(engine) }
                    LaunchModel.shared.run(engine: engine)
                    HangWatchdog.start()                            // 2.9.6: a frozen main thread leaves stacks
                }
        }
        .commands { AppMenuCommands(engine: engine) }   // 3.0.1: its own Commands, so it follows a language switch

        Window("Rundown", id: "rundown") {
            RundownView(rundown: engine.rundown)
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1120, height: 680)
        Window("Replay", id: "replay") {
            ReplayView()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1200, height: 860)
        Window("Scopes", id: "scopes") {
            ScopesView()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 960, height: 560)
        // extra Scopes windows (the "+" in a Scopes window), each with its own source — several cameras at once
        WindowGroup("Scopes", id: "scopes-extra") {
            ScopesView(extra: true)
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 960, height: 560)
        Window("Remote Studio", id: "remotestudio") {
            RemoteLinkWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1120, height: 800)
        Window("ME 2", id: "me2") {
            ME2Window()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1280, height: 820)
        // B1: A/V sync measure (flash + beep / face check); AVSyncModel.open(input:) opens it for one input
        Window(L("A/V 싱크 측정"), id: "avsync") {
            AVSyncWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 600, height: 760)
        // 2.9.4: audio matrix as its own window
        Window(L("오디오 매트릭스"), id: "audiomatrix") {
            BusManagerSheet(floating: true)
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 900, height: 470)
        // 2.9.4 v2: AUX video matrix and Stinger settings windows
        Window(L("AUX 영상 매트릭스"), id: "auxmatrix") {
            AuxMatrixWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 900, height: 420)
        Window(L("Stinger 설정"), id: "stingers") {
            StingerSettingsWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 680, height: 900)
        // 2.9.4: camera colour match
        Window(L("카메라 색 맞춤"), id: "colormatch") {
            ColorMatchWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 940, height: 980)
        // 3.0.0: Virtual PTZ (Tools › Virtual PTZ)
        Window("Virtual PTZ", id: "virtualptz") {
            VirtualPTZWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1240, height: 820)
        Window("Videohub", id: "videohub") {
            VideohubWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1100, height: 700)
        Window("HyperDeck", id: "hyperdeck") {
            HyperDeckWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 560, height: 600)
        Window("Data Sources", id: "datasources") {
            DataSourcesSheet(manager: engine.dataSources)
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 900, height: 470)
        Window("Scripts", id: "scripts") {
            ScriptsWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 860, height: 560)
        Window("Audio Mixer", id: "audiomixer") {
            AudioMixerWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 520, height: 640)
        Window("Teleprompter", id: "prompter") {
            PrompterWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1200, height: 760)
        Window("Telestrator", id: "telestrator") {
            TelestratorWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 860, height: 620)
        Window("Talent Cue", id: "talentcue") {
            TalentCueWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1100, height: 720)
        Window(L("인터컴"), id: "intercom") {
            IntercomWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 800, height: 680)
        Window(L("맥 연결"), id: "maclink") {
            MacLinkWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: MacLinkWindow.size.width, height: MacLinkWindow.size.height)
        Window("Audio Player", id: "audioplayer") {
            AudioPlayerWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 520, height: 600)
        Window("Clip Studio", id: "clipstudio") {
            ClipStudioWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1180, height: 760)
        Window("Macro Panel", id: "macros") {
            MacroPanelWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1040, height: 640)
        Window("Video Cue", id: "videocue") {
            VideoCueWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1100, height: 700)
        Window("Camera Control", id: "ccu") {
            CCUWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1500, height: 920)
        Window(L("H 타이틀 데스크"), id: "titledesk") {
            TitleDeskWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1280, height: 780)
        Window("MultiLayouts", id: "multilayouts") {
            MultiLayoutWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1400, height: 820)
        Window(L("기능 켜기"), id: "features") {      // 3.0.1 ⌘N (from PR #142, otiumvisuals)
            FeaturesView()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 720, height: 680)
        .commandsRemoved()
        Window("ToolViewer", id: "toolviewer") {
            ToolViewer()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1920, height: 1080)
        .commandsRemoved()       // only in Window › Tools (option, off by default): the Window menu stays as it was
        Window("Remote Guests", id: "videocall") {
            GuestCallWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1180, height: 720)
        .commandsRemoved()       // opened from its button below the switcher, shown only with the option on
        Window("MultiView", id: "multiview") {
            MultiViewEditor()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 980, height: 720)
        Window(L("상세 EQ"), id: DetailedEQ.windowID) {
            DetailedEQWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 980, height: 620)
        .commandsRemoved()       // opened from a strip's EQ settings (it shows that strip)
        Window("PTZ Control", id: "ptz") {
            PTZControlWindow()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 680, height: 520)
        Window(L("통계 및 모니터링"), id: "statistics") {
            StatisticsSheet(engine: engine)
                .id(language + skin + look)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1440, height: 900)

        Settings {
            SettingsView()
                .id(language + skin + look)
                .environment(engine)
                .preferredColorScheme(.dark)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var engine: SwitcherEngine?

    private var isSecondCopy = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // restarted by Backstage: what was live. Not in …DidFinish…: the main window appears before that, and its
        // RecoveryWriter then has already written this run's own (empty) state over it.
        RecoveryModel.shared.loadPending()
        // 3.0.6: always dark, whatever the Mac does. Following a light/dark change redrew every window at once,
        // while the picture on air waited for the GPU.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let me = ProcessInfo.processInfo.processIdentifier
        if let existing = NSRunningApplication.runningApplications(withBundleIdentifier: "com.hongseunghoon.HongMix")
            .first(where: { $0.processIdentifier != me && !$0.isTerminated }) {
            isSecondCopy = true
            existing.activate(options: [.activateAllWindows])
            NSApp.terminate(nil)
        }
    }

    /// Window id → Korean title key, for the windows declared with `Window(L(…), id:)` (the rest are English names).
    static let translatedWindowTitles: [String: String] = [
        "avsync": "A/V 싱크 측정", "audiomatrix": "오디오 매트릭스", "auxmatrix": "AUX 영상 매트릭스",
        "stingers": "Stinger 설정", "colormatch": "카메라 색 맞춤", DetailedEQ.windowID: "상세 EQ",
        "statistics": "통계 및 모니터링", "titledesk": "H 타이틀 데스크", "features": "기능 켜기", "maclink": "맥 연결",
    ]

    @MainActor static func retitleWindows() {
        for w in NSApp.windows {
            guard let raw = w.identifier?.rawValue else { continue }
            // SwiftUI names scene windows "<id>-AppWindow-<n>"
            let id = raw.components(separatedBy: "-AppWindow").first ?? raw
            if let key = translatedWindowTitles[id] { w.title = L(key) }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UpdateInstaller.shared.onLaunch()    // after an update: tell the updater this version is up
        openMissingWindow(1)
        CrashNotice.checkOnLaunch()          // a crash last time: offer the report for a bug report
        if !UpdateInstaller.shared.proving { BackstageLink.start() }     // crash safety net, from the very start (not after the launch screen)
        AppLanguage.syncSystemLanguage()      // system menus / file panels in the HongMix language (GitHub #7)
        // 3.0.1: tool windows whose title is translated keep the old language once open — retitle them live
        NotificationCenter.default.addObserver(forName: .hongMixLanguageChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Self.retitleWindows() }
        }
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleQuitEvent(_:withReplyEvent:)),
                                                     forEventClass: AEEventClass(kCoreEventClass),
                                                     andEventID: AEEventID(kAEQuitApplication))
        // One click is one action, also in a window that isn't in front: macOS spends the first click on making a
        // window key (a Play key in Video Cue or ME 2 did nothing while the main window was active). Make the
        // clicked window key before the click is delivered, so the control under the mouse gets it.
        // Option (Settings › General › Mistake guard), off by default: with it off a stray click on a window in the
        // back only brings it forward, as in 2.5.1 (a GO key in it doesn't fire on air by accident).
        firstClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { e in
            if FirstClick.acts, let w = e.window, !w.isKeyWindow, w.isVisible, w.canBecomeKey, w.attachedSheet == nil,
               !FullscreenOutput.isOutputWindow(w), NSApp.modalWindow == nil {
                w.makeKeyAndOrderFront(nil)
            }
            return e
        }
        // ⌘Q while a sheet has a focused text field never reaches the menu — catch it here.
        quitKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods == .command, e.charactersIgnoringModifiers?.lowercased() == "w" {
                WindowCloser.closeFront()
                return nil
            }
            if mods == .command, e.charactersIgnoringModifiers?.lowercased() == "q",
               NSApp.windows.contains(where: { $0.attachedSheet != nil }) {
                ProjectIO.requestQuit()
                return nil
            }
            return e
        }
    }
    /// Everything (engine, last session, API, recovery) starts when the switcher window appears. macOS once started the app
    /// without opening it (3.0.8 test: a start right after a quit): then the app stands in the Dock and does nothing. Opening
    /// the app again brings the window, so it does that itself.
    private func openMissingWindow(_ attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.engine == nil, !self.isSecondCopy, attempt <= 5 else { return }
            AppLog.error("No switcher window \(attempt * 3) s after the start (active \(NSApp.isActive), hidden \(NSApp.isHidden), windows \(NSApp.windows.count)): opening it")
            let c = NSWorkspace.OpenConfiguration(); c.activates = false; c.createsNewApplicationInstance = false
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c)
            self.openMissingWindow(attempt + 1)
        }
    }

    private var quitKeyMonitor: Any?
    private var firstClickMonitor: Any?

    /// 3.0.1: not while the switcher is only hidden (its red close button) — closing the last tool window must not quit.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(SwitcherCloseButton.switcher.map { !$0.isVisible && !$0.isMiniaturized } ?? false)
    }
    /// #139: a Dock click brings back the switcher hidden with its red close button (helper windows count as
    /// "visible windows", so AppKit alone would do nothing).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SwitcherCloseButton.showSwitcher() ? false : true
    }

    /// Quit Apple Event (Dock › Quit, scripts, logout): close open sheets first, then quit normally
    /// (still asks when outputs are running).
    @objc func handleQuitEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        ProjectIO.requestQuit()
    }

    /// 2.9.6: outputs running → the question is a floating window (ProjectIO.askQuit) and this quit is cancelled;
    /// "Quit" there quits again, confirmed. Not `.terminateLater`: that spins a modal-panel run loop inside
    /// NSApp.terminate, and a terminate started from a main-queue block (SIGTERM source, a dispatched quit)
    /// would hold the main queue (API, Companion, tally) until answered, and default-mode timers stop meanwhile.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        EncodeWarning.shared.drop()
        guard let engine = engine, !ProjectIO.terminatingFromSignal, !ProjectIO.quitConfirmed else { return .terminateNow }
        if ProjectIO.lockHoldsQuit || engine.anythingGoesOut || ProjectIO.quitDeletesReplay || ProjectIO.savesNow {
            ProjectIO.askQuit()
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        if isSecondCopy { return }           // the first one goes on: its Backstage and recovery files are not ours to stop
        // Quit from the menu / Dock / logout: Backstage stops too. Stopped from outside (Force Quit, a signal):
        // Backstage keeps the Talent screen up and starts HongMix again.
        RecoveryWriter.shared.quitting()
        HangWatchdog.stop()                  // 2.9.6: the last saves on quit aren't a UI hang
        // a quit of any kind (menu, Dock, logout, SIGTERM from a script) means "stop": nothing is resumed
        RecoveryWriter.shared.markClean()
        if !ProjectIO.terminatingFromSignal { BackstageLink.stop() }
        AppLog.info("HongMix quits")
        EncoderTestRun.shared.stopForWork()
        PTZManager.shared.stopAll()
        guard let engine = engine else { return }
        ProjectIO.autosave(engine)
        DisplayMap.shared.closeAll()
        OutputWindows.shared.closeAll()
        IntercomEngine.shared.shutdown()
        engine.shutdown()
        StorageManager.atQuit()  // replay buffer files (Settings › Storage)
        mc_web_shutdown()       // embedded Chromium: close browsers and stop its helper processes
        FocusGuard.shared.appWillQuit()
        ProjectIO.spawnRelaunchIfRequested()   // 2.9.6: "Restart now" (Settings › Engine)
    }
}

/// After the launch screen: monitor outputs come back, Do Not Disturb (or its approval request),
/// then the pre-show check.
enum AfterLaunch {
    static func run(_ engine: SwitcherEngine) {
        DisplayMap.shared.start(engine: engine)
        OutputWindows.shared.start(engine: engine)
        SwitcherCloseButton.shared.install()
        VideohubEngine.shared.start()
        ScrollBench.install()
        HyperDeckEngine.shared.start()
        MainActor.assumeIsolated { ClipStudio.shared.startReceiving(engine) }
        RecoveryModel.shared.resume(engine)   // restarted after a crash or freeze: bring back what was live
        UpdateCheck.shared.start { UpdateNotice.onAir }   // 10 s after launch unless the pre-show check asked already, never while live
        FocusGuard.shared.launch {
            if !FirstRunTest.shared.launched(engine), SystemCheck.showAtLaunch { StartupCheckWindow.show(engine: engine) }
        }
        UpdateInstaller.shared.settled()
    }
}

enum ProjectIO {
    static let fileType = UTType(filenameExtension: "bmix") ?? .json

    /// Once per place: autosave comes by every few seconds.
    nonisolated private static let badPlaces = OSAllocatedUnfairLock(initialState: Set<String>())
    nonisolated private static let badNumber: @Sendable (String) -> Void = { place in
        if badPlaces.withLock({ $0.insert(place).inserted }) { AppLog.error("Project: a value that is not a number was saved as 0: \(place)") }
    }

    static func encode(_ engine: SwitcherEngine) -> Data? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? SafeJSON.encode(engine.makeProject(), enc, found: badNumber)
    }

    static func autosave(_ engine: SwitcherEngine) {
        // after any autosave still writing (else that older snapshot could land last)
        guard let data = encode(engine) else { AppLog.error("Session not saved: the project could not be encoded"); return }
        autosaveQueue.sync {
            do { try data.write(to: ProjectFile.autosaveURL, options: .atomic); lastSavedBG = data; autosaveFails = 0 }      // failed: the timer tries again
            catch { AppLog.error("Session not saved: \(error.localizedDescription)") }
        }
    }

    private static var autosaveTimer: Timer?
    private static let autosaveQueue = DispatchQueue(label: "hongmix.autosave", qos: .utility)
    nonisolated(unsafe) private static var lastSavedBG: Data?       // autosaveQueue only
    nonisolated(unsafe) private static var autosaveFails = 0        // autosaveQueue only: one after the other
    private static var autosaveBusy = false                         // main: one write at a time
    private static var autosaveSkips = 0                            // main
    private static var termSource: DispatchSourceSignal?
    /// SIGTERM (e.g. a script restarting the app): quit cleanly without the "outputs running" prompt.
    static var terminatingFromSignal = false

    /// Saves the session every few seconds (only when it changed) and on SIGTERM / kill,
    /// so a crash or forced quit never loses the input list.
    static func startAutosave(_ engine: SwitcherEngine) {
        autosaveTimer?.invalidate()
        // 2.9.3: only the snapshot (makeProject) runs on the main thread; the JSON encoding, the compare and the
        // write (a slow disk!) run on a serial queue, so a big project or a stalled disk can't stall the UI.
        autosaveTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak engine] _ in
            guard let engine = engine, !autosaveBusy else { return }
            // #153: no key, mouse or command since the last look: nothing the operator did can have changed. What changes
            // by itself (or from a surface) is still looked for every 15 s.
            let any = CGEventType(rawValue: ~0)!
            let idle = min(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any), CACurrentMediaTime() - APIProcessor.lastCommand)
            if idle > 7, autosaveSkips < 2 { autosaveSkips += 1; return }
            autosaveSkips = 0
            let project = engine.makeProject()
            autosaveBusy = true
            autosaveQueue.async {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                var tell = false
                do {
                    let data = try SafeJSON.encode(project, enc, found: badNumber)
                    if data != lastSavedBG { try data.write(to: ProjectFile.autosaveURL, options: .atomic); lastSavedBG = data }
                    autosaveFails = 0
                } catch {
                    autosaveFails += 1
                    if autosaveFails == 1 { AppLog.error("Autosave failed, trying again: \(error.localizedDescription)") }
                    tell = autosaveFails == 3        // once, not for a short hiccup
                }
                let say = tell
                DispatchQueue.main.async { [weak engine] in
                    autosaveBusy = false
                    if say { engine?.lastMessage = L("⚠︎ 자동 저장이 계속 실패합니다. 디스크 공간을 확인하고 프로젝트를 다른 곳에 저장하세요") }
                }
            }
        }
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler {
            terminatingFromSignal = true
            requestQuit()
        }
        src.resume()
        termSource = src
    }

    weak static var engineRef: SwitcherEngine?

    /// The operator answered "Quit" to the outputs-running question: the next terminate goes through.
    static var quitConfirmed = false

    /// 3.0.2: Settings › Storage clears the replay buffer on quit (on by default) and there is something in it.
    static var quitDeletesReplay: Bool { StorageManager.replayOnQuit && ReplayEngine.shared.hasFootage }

    /// 2.9.6: "Outputs are running — quit?" as a floating window, never `runModal()` (that held the main queue:
    /// API, Companion, tally stopped until someone clicked). Asked again (⌘Q twice, Dock, a script) only
    /// brings the open question forward. "Quit" quits through requestQuit (with or without a sheet open).
    /// 3.0.2: the same question when only Replay would lose what it recorded.
    static func askQuit() {
        // 3.0.7: locked: held first; then quitting goes on as always (with its question while something runs), still locked if cancelled
        if lockHoldsQuit {
            if ShowLock.shared.asking?.what == L("HongMix 종료") { return }        // it waits already
            return ShowLock.shared.ask(L("HongMix 종료"), dropped: { relaunchAfterQuit = false; UpdateInstaller.shared.quitCancelled() }) {
                quitHeld = true; DispatchQueue.main.async { requestQuit() }
            }
        }
        quitHeld = false            // good for this one question
        let alert = NSAlert()
        let live = engineRef?.anythingGoesOut ?? true, replay = quitDeletesReplay
        func sending() -> Bool { engineRef.map { e in e.anyOutputRuns || e.remoteSends } ?? true }
        let screenOnly = live && !sending()         // only a monitor / LED wall
        if screenOnly {
            alert.messageText = L("모니터나 LED 월에 화면이 나가고 있습니다")
            alert.informativeText = L("종료하면 그 화면이 꺼집니다.") + (replay ? " " + L("저장된 리플레이도 지워집니다.") : "")
        } else if live {
            alert.messageText = L("송출/녹화가 진행 중입니다")
            alert.informativeText = L("종료하면 모든 출력이 중지되고 녹화 파일이 마무리됩니다.") + (replay ? " " + L("저장된 리플레이도 지워집니다.") : "")
        } else if replay {
            alert.messageText = L("종료하면 저장된 리플레이가 지워집니다. 종료할까요?")
        } else {
            alert.messageText = L("프로젝트가 아직 저장되지 않았습니다. 종료할까요?")
        }
        if savesNow {
            alert.informativeText += (alert.informativeText.isEmpty ? "" : "\n") + L("프로젝트를 저장할 디스크가 응답하지 않습니다. 지금 종료하면 마지막 저장 내용이 그 파일에 들어가지 않을 수 있습니다.")
        }
        alert.addButton(withTitle: L("종료"))
        alert.addButton(withTitle: L("취소"))
        alert.buttons[0].keyEquivalent = ""             // Return and Space = Cancel, on air above all: Q is next to 1, and Space cuts
        alert.buttons[1].keyEquivalent = "\r"
        AppLog.info("Quit asked (outputs running: \(live), Replay would be deleted: \(replay)): waiting for the operator")
        NonModalAlert.show(alert, id: "quitWhileLive", replace: true, focus: NSApp.isActive) { r in
            guard r == .alertFirstButtonReturn else { relaunchAfterQuit = false; UpdateInstaller.shared.quitCancelled(); AppLog.info("Quit cancelled"); return }
            if UpdateInstaller.shared.stoppedByShow() { AppLog.info("Update: not now, recording or streaming started"); return }
            // on air, or Replay recorded something, since the question: ask about that
            if !live && engineRef?.anythingGoesOut == true || screenOnly && sending() || !replay && quitDeletesReplay { quitHeld = true; DispatchQueue.main.async { requestQuit() }; return }
            quitConfirmed = true
            DispatchQueue.main.async { requestQuit() }      // out of the button action first
        }
    }

    /// 2.9.6: set by "Restart now" (Settings › Engine); the quit then starts a fresh copy once this process is gone.
    static var relaunchAfterQuit = false
    private static var quitHeld = false
    static var lockHoldsQuit: Bool { ShowLock.shared.on && !quitHeld }

    /// 2.9.6: Settings › Engine "Restart now". The normal quit path: outputs running → the same non-modal
    /// question (cancel there = no restart). A small shell waits for this pid to exit (the single-instance check
    /// would otherwise send the new copy straight back) and then opens the same app bundle.
    static func requestRestart() {
        relaunchAfterQuit = true
        AppLog.info("Restart requested (Settings › Engine)")
        requestQuit()
    }

    /// Called once on the way out (applicationWillTerminate / the sheet exit path). Never blocks.
    static func spawnRelaunchIfRequested() {
        if UpdateInstaller.shared.leaving(signal: terminatingFromSignal) { return }     // the updater starts HongMix again
        guard relaunchAfterQuit, !terminatingFromSignal else { return }
        relaunchAfterQuit = false
        let pid = ProcessInfo.processInfo.processIdentifier
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "n=0; while kill -0 \"$1\" 2>/dev/null && [ $n -lt 300 ]; do sleep 0.1; n=$((n+1)); done; sleep 0.5; /usr/bin/open \"$2\"",
                       "hongmix-relaunch", String(pid), Bundle.main.bundleURL.path]
        do { try p.run(); AppLog.info("Relaunch helper started") } catch { AppLog.error("Relaunch helper failed: \(error)") }
    }

    /// Quit (menu ⌘Q, Dock, AppleScript, SIGTERM). A SwiftUI sheet that is open makes AppKit ignore
    /// NSApp.terminate, so with a sheet open the app saves and shuts down itself, the same way
    /// applicationWillTerminate does, after the usual "outputs running" question.
    static func requestQuit() {
        EncodeWarning.shared.drop()
        let hasSheet = NSApp.windows.contains { $0.attachedSheet != nil } || NSApp.modalWindow != nil
        guard hasSheet, let engine = engineRef else { NSApp.terminate(nil); return }
        if !terminatingFromSignal && !quitConfirmed && (lockHoldsQuit || engine.anythingGoesOut || quitDeletesReplay || savesNow) {
            askQuit()
            return
        }
        HangWatchdog.stop()                  // 2.9.6: finishing recordings / saving on quit isn't a UI hang
        autosave(engine)
        RecoveryWriter.shared.quitting()
        RecoveryWriter.shared.markClean()
        if !terminatingFromSignal { BackstageLink.stop() }
        DisplayMap.shared.closeAll()
        OutputWindows.shared.closeAll()
        IntercomEngine.shared.shutdown()
        engine.shutdown()
        StorageManager.atQuit()
        mc_web_shutdown()
        FocusGuard.shared.appWillQuit()
        spawnRelaunchIfRequested()           // 2.9.6: "Restart now"
        exit(0)
    }

    static func restoreLastSession(into engine: SwitcherEngine) {
        guard engine.inputs.isEmpty, let data = try? Data(contentsOf: ProjectFile.autosaveURL) else { return }
        backupSession()
        do {
            engine.load(project: try JSONDecoder().decode(ProjectFile.self, from: data))
        } catch {
            // Unreadable (e.g. written by a newer build): keep it aside, or the 5 s autosave would replace it with an empty project.
            let df = DateFormatter()
            df.dateFormat = "yyyyMMdd-HHmmss"
            let kept = ProjectFile.autosaveURL.deletingLastPathComponent()
                .appendingPathComponent("last-session.unreadable-\(df.string(from: Date())).bmix")
            try? FileManager.default.moveItem(at: ProjectFile.autosaveURL, to: kept)
            AppLog.error("Last session unreadable, kept as \(kept.lastPathComponent): \(error)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {     // after the launch screen, like CrashNotice
                let alert = NSAlert()
                alert.messageText = L("마지막 세션을 열 수 없습니다")
                alert.informativeText = Lf("이 버전은 세션 파일을 읽을 수 없습니다. 파일은 %@ 로 보관되었습니다.", kept.path)
                    + "\n\n" + error.localizedDescription
                alert.addButton(withTitle: L("Finder에서 보기"))
                alert.addButton(withTitle: L("닫기"))
                // 2.9.6: non-modal — runModal() in this main-queue block held the API / Companion / tally
                NonModalAlert.show(alert, id: "lastSessionUnreadable", replace: true) { r in
                    if r == .alertFirstButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([kept]) }
                }
            }
        }
    }

    static func backupURL(_ i: Int) -> URL {
        ProjectFile.autosaveURL.deletingLastPathComponent().appendingPathComponent("last-session.\(i).bmix")
    }

    /// 3.0.1 start window › "이전 세션 되살리기": opens a kept session (not added to the recent list).
    /// false = the file can't be read. Otherwise it is restored now, or after the (non-modal) outputs question: `then`.
    @discardableResult static func restoreBackup(_ url: URL, into engine: SwitcherEngine, then done: (() -> Void)? = nil) -> Bool {
        guard let data = try? Data(contentsOf: url), let project = try? JSONDecoder().decode(ProjectFile.self, from: data) else {
            AppLog.error("Backup not readable: \(url.lastPathComponent)"); return false
        }
        confirmReplace(engine, opening: project) {      // also keeps the current session (autosave + backup) first: restoring can be undone
            MainActor.assumeIsolated { DemoSession.shared.projectReplaced() }
            engine.load(project: project)
            AppLog.info("Session restored from \(url.lastPathComponent)")
            done?()
        }
        return true
    }

    /// Keeps the previous three sessions (last-session.1–3.bmix) before something replaces the current one.
    static func backupSession() {
        let fm = FileManager.default
        let cur = ProjectFile.autosaveURL
        guard fm.fileExists(atPath: cur.path) else { return }
        let dir = cur.deletingLastPathComponent()
        func n(_ i: Int) -> URL { dir.appendingPathComponent("last-session.\(i).bmix") }
        // unchanged since the last backup (a relaunch, a crash loop): don't push the older good sessions out
        if let a = try? Data(contentsOf: cur), let b = try? Data(contentsOf: n(1)), a == b { return }
        try? fm.removeItem(at: n(3))
        try? fm.moveItem(at: n(2), to: n(3))
        try? fm.moveItem(at: n(1), to: n(2))
        try? fm.copyItem(at: cur, to: n(1))
    }

    /// Open / Restore stop every output: ask first while something is on air, then keep a backup of the session.
    /// 3.0.1: a floating, non-modal question (was runModal: while it waited the main queue — API, Companion,
    /// tally — was held). `go` runs after [Continue]; Return = Cancel.
    /// 3.0.2: the same for Replay when opening `project` really deletes what it recorded.
    static func confirmReplace(_ engine: SwitcherEngine, opening project: ProjectFile, held: Bool = false, _ go: @escaping () -> Void) {
        EncodeWarning.shared.drop()
        if ShowLock.shared.on, !held {         // held, then the usual question: another project really replaces everything
            let gen = engine.projectGeneration
            return ShowLock.shared.ask(L("다른 프로젝트 열기")) { if engine.projectGeneration == gen { confirmReplace(engine, opening: project, held: true, go) } }
        }
        let proceed = { autosave(engine); backupSession(); go() }
        let live = ReplaceGuard.asks && engine.anyOutputRuns, replay = ReplayEngine.shared.isDeleted(opening: project, from: engine.format)
        guard live || replay else { proceed(); return }
        let alert = NSAlert()
        if live {
            alert.alertStyle = .critical
            alert.messageText = L("송출/녹화가 진행 중입니다")
            alert.informativeText = L("다른 프로젝트를 열면 모든 출력이 중지됩니다.") + (replay ? " " + L("저장된 리플레이도 지워집니다.") : "")
        } else {
            alert.messageText = L("다른 프로젝트를 열면 저장된 리플레이가 지워집니다. 열까요?")
        }
        alert.addButton(withTitle: L("계속"))
        alert.addButton(withTitle: L("취소"))
        alert.buttons[0].keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"          // Return = Cancel
        alert.buttons[0].contentTintColor = .systemRed
        let gen = engine.projectGeneration
        NonModalAlert.show(alert, id: "replaceGuard", replace: true, focus: true) { r in
            // answered late: another project was opened meanwhile — don't replace that one
            guard r == .alertFirstButtonReturn, engine.projectGeneration == gen else { return }
            // on air, or Replay recorded something, since the question
            if !live && ReplaceGuard.asks && engine.anyOutputRuns || !replay && ReplayEngine.shared.isDeleted(opening: project, from: engine.format) {
                DispatchQueue.main.async { confirmReplace(engine, opening: project, held: true, go) }; return
            }
            proceed()
        }
    }

    /// [새로 만들기] at the top left of the switcher / File › New Project… (3.0.1: no shortcut; ⌘N is Turn On Features): an empty project. With any input it always asks first —
    /// [Save and New] / [Don't Save] / [Cancel], Cancel is the default (Return never empties the project) — with a
    /// red warning while outputs run. Non-modal: the API, Companion and tally keep answering while it waits.
    /// 3.0.2 (#142): with Settings › "Open Turn On Features after [New]" on, the Turn On Features window opens once the
    /// empty project is really made (never on Cancel; the API makes no new project through here).
    static func newProject(_ engine: SwitcherEngine, held: Bool = false, then done0: (() -> Void)? = nil) {
        EncodeWarning.shared.drop()
        let done: () -> Void = {
            done0?()
            if FeaturesAfterNew.enabled { DispatchQueue.main.async { MainActor.assumeIsolated { FeaturesWindowOpener.show() } } }
        }
        if ShowLock.shared.on, !held { return ShowLock.shared.ask(L("새 프로젝트")) { newProject(engine, held: true, then: done0) } }
        let running = engine.anyOutputRuns
        guard !engine.inputs.isEmpty || running else { makeEmptyProject(engine); done(); return }
        let a = NSAlert()
        a.messageText = L("새로 만들까요?")
        var info = Lf("지금 세팅(입력 %@개)이 모두 지워집니다. 지우기 전 세션은 시작 창의 ‘이전 세션 되살리기’로 되돌릴 수 있습니다.", "\(engine.inputs.count)")
        if running {
            a.alertStyle = .critical
            info = L("⚠️ 송출/녹화가 진행 중입니다. 새 프로젝트를 만들면 모든 출력이 중지됩니다.") + "\n\n" + info
        }
        a.informativeText = info
        a.addButton(withTitle: L("저장하고 새로"))
        a.addButton(withTitle: L("저장 안 하고 새로"))
        a.addButton(withTitle: L("취소"))
        a.buttons[0].keyEquivalent = ""
        a.buttons[2].keyEquivalent = "\r"            // Return = Cancel
        a.buttons[1].keyEquivalent = ""
        if running { a.buttons[1].contentTintColor = .systemRed; a.buttons[0].contentTintColor = .systemRed }
        let gen = engine.projectGeneration
        // answered late: another project opened meanwhile = do nothing; outputs started meanwhile = ask again (with the warning)
        func stillValid() -> Bool {
            guard engine.projectGeneration == gen else { return false }
            if !running, engine.anyOutputRuns { newProject(engine, held: true, then: done0); return false }
            return true
        }
        NonModalAlert.show(a, id: "newProject", replace: true, focus: true) { r in
            switch r {
            case .alertFirstButtonReturn:
                guard stillValid() else { return }
                save(engine) { ok in if ok, stillValid() { makeEmptyProject(engine); done() } }
            case .alertSecondButtonReturn:
                guard stillValid() else { return }
                makeEmptyProject(engine); done()
            default: break
            }
        }
    }

    /// The empty project (same format and scan, saved default layout); the session is backed up first.
    static func makeEmptyProject(_ engine: SwitcherEngine) {
        autosave(engine)
        backupSession()
        MainActor.assumeIsolated { DemoSession.shared.projectReplaced() }      // 3.0.1: a demo ends here (its saved project is kept)
        // 2.8.10: a new project keeps the scan too (was: 1080i50 silently became 1080p50)
        var empty = ProjectFile(formatID: engine.format.id, interlaced: engine.scanInterlaced ? true : nil, inputs: [], outputs: [],
                                programIndex: nil, previewIndex: nil, transitions: nil, masterVolume: 1)
        empty.bottomLayout = BottomLayout.savedDefault()      // "make this my default layout"
        empty.multiCorder = engine.multiCorderSettings.forNewProject
        empty.busSettings = [BusSettings](repeating: BusSettings(), count: AudioMixer.busCount)
        empty.macroPanel = MacroPanel.savedDefault()          // "use in new projects"
        engine.load(project: empty)
        engine.projectName = ""
        AppLog.info("New project \(engine.format.id)")
    }

    /// 3.0.1: the save panel no longer runs a modal loop (`begin`): the API, Companion and tally keep answering.
    static func save(_ engine: SwitcherEngine, then done: ((Bool) -> Void)? = nil) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [fileType]
        panel.nameFieldStringValue = engine.projectName.isEmpty ? L("HongMix 프로젝트.bmix") : engine.projectName + ".bmix"
        panel.begin { r in
            guard r == .OK, let url = panel.url else { done?(false); return }
            done?(write(engine, to: url))
        }
    }

    /// Files whose disk has not answered yet, and what to write there then instead (saved again meanwhile: the newest counts).
    private static var saving: [String: Data?] = [:]
    static var savesNow: Bool { !saving.isEmpty }

    /// nil = no answer yet: `late` is called with the result when it comes.
    private static func put(_ data: Data, _ url: URL, late: @escaping (Result<Void, Error>) -> Void) -> Result<Void, Error>? {
        let path = url.path
        if saving[path] != nil { saving[path] = .some(data); return nil }          // the first one's `late` goes on with it
        let r = SlowDisk.run(key: "save:" + path, timeout: 2, late: { (r: Result<Void, Error>) in
            let newer: Data? = saving.removeValue(forKey: path).flatMap { $0 }
            if let newer {
                if let r = put(newer, url, late: late) { late(r) }
            } else { late(r) }
        }, { Result { try data.write(to: url, options: .atomic) } })
        if r == nil { saving[path] = .some(nil) }
        return r
    }

    private static func write(_ engine: SwitcherEngine, to url: URL) -> Bool {
        let before = engine.projectName, gen = engine.projectGeneration
        let name = url.deletingPathExtension().lastPathComponent
        engine.projectName = name      // before encoding: the file kept the old name inside
        guard let data = encode(engine) else { engine.projectName = before; return false }
        func failed(_ error: Error) {
            AppLog.error("Project not saved (\(url.path)): \(error.localizedDescription)")
            NonModalAlert.show(NSAlert(error: error), id: "projectError", replace: true, focus: true)
        }
        let wrote = put(data, url) { r in
            do { try r.get() } catch { failed(error); return }
            if engine.projectGeneration == gen, engine.projectName == before { engine.projectName = name }
            RecentProjects.add(url)
            AppLog.info("Project saved late: \(url.path)")
            tell(Lf("디스크가 응답해 프로젝트를 저장했습니다: %@", url.path), focus: false)
        }
        guard let wrote else {
            engine.projectName = before
            tell(Lf("디스크가 응답하지 않아 아직 저장되지 않았습니다: %@ — 응답하면 저장하고 알려 드립니다. 그때까지 HongMix를 끄지 마세요", url.path))
            return false
        }
        do { try wrote.get() } catch { engine.projectName = before; failed(error); return false }
        RecentProjects.add(url)
        RecentProjects.saveThumbnail(engine, for: url)      // 3.0.1: the start window's list shows the program
        AppLog.info("Project saved: \(url.path)")
        return true
    }

    static func open(into engine: SwitcherEngine) {
        EncodeWarning.shared.drop()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [fileType, .json]
        panel.allowsMultipleSelection = false
        panel.begin { r in      // 3.0.1: no modal loop
            guard r == .OK, let url = panel.url else { return }
            open(url, into: engine)
        }
    }

    private static func tell(_ text: String, focus: Bool = true) {
        let alert = NSAlert()
        alert.messageText = text
        NonModalAlert.show(alert, id: "projectError", replace: true, focus: focus)
    }

    /// false = unreadable or missing. Otherwise it opens now, or after the non-modal outputs question (then `done`).
    @discardableResult static func open(_ url: URL, into engine: SwitcherEngine, then done: (() -> Void)? = nil) -> Bool {
        do {
            // beside main, bounded: a network disk that hangs froze the whole app
            // (nothing goes out: a disk that wakes up gets the time it needs)
            let live = engine.anythingGoesOut || ReplayEngine.shared.recording
            guard let read = SlowDisk.run(key: "project:" + url.path, timeout: live ? 2 : 10, { Result { try Data(contentsOf: url) } }) else {
                tell(SlowDisk.noAnswer(url.path)); return false
            }
            let project = try JSONDecoder().decode(ProjectFile.self, from: read.get())
            confirmReplace(engine, opening: project) {
                MainActor.assumeIsolated { DemoSession.shared.projectReplaced() }  // 3.0.1
                engine.load(project: project)
                engine.projectName = url.deletingPathExtension().lastPathComponent      // the file's name: Save must not offer another project's file
                RecentProjects.add(url)
                AppLog.info("Project opened: \(url.path)")
                done?()
            }
            return true
        } catch {
            AppLog.error("Project not opened (\(url.path)): \(error)")
            NonModalAlert.show(NSAlert(error: error), id: "projectError", replace: true, focus: true)
            return false
        }
    }
}


/// 1.2: the bundle ID moved from the pre-release (internal) ID to com.hongseunghoon.HongMix.
/// Copy the old settings (language, shortcuts, NDI IPs, …) once so nothing is lost.
enum DefaultsMigration {
    /// The internal pre-release name (only needed to find old settings/folders).
    static let legacyName = ["Brace", "let", "Mix"].joined()
    static let oldDomain = "com." + ["brace", "let", "studio"].joined() + "." + legacyName

    static func run() -> Bool {
        let d = UserDefaults.standard
        guard Bundle.main.bundleIdentifier != oldDomain, !d.bool(forKey: "migratedLegacyDefaults") else { return false }
        if let old = UserDefaults.standard.persistentDomain(forName: oldDomain) {
            for (k, v) in old where d.object(forKey: k) == nil { d.set(v, forKey: k) }
        }
        d.set(true, forKey: "migratedLegacyDefaults")
        return true
    }

    /// Moves ~/Library/Application Support/<old name> (autosave, titles, browser cache) to …/HongMix once.
    static func migrateFolders() {
        let fm = FileManager.default
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let old = support.appendingPathComponent(legacyName, isDirectory: true)
        let new = support.appendingPathComponent("HongMix", isDirectory: true)
        guard fm.fileExists(atPath: old.path) else { return }
        if !fm.fileExists(atPath: new.path) {
            try? fm.moveItem(at: old, to: new)
        } else if let items = try? fm.contentsOfDirectory(atPath: old.path) {
            for it in items where !fm.fileExists(atPath: new.appendingPathComponent(it).path) {
                try? fm.moveItem(at: old.appendingPathComponent(it), to: new.appendingPathComponent(it))
            }
        }
    }

    /// Saved projects may still point at the old default folders → use the HongMix ones.
    static func modernize(_ path: String) -> String {
        let legacy = "~/Movies/" + legacyName
        return path.hasPrefix(legacy) ? "~/Movies/HongMix" + path.dropFirst(legacy.count) : path
    }
}

/// ⌘W: closes the front helper window (Scopes, Rundown, Replay, PTZ, Statistics, input monitor, pre-show
/// check, Settings …) or the open sheet (same as its Cancel / Close). Never the switcher window — closing
/// it would quit HongMix mid-show — and never the Display output window: those only beep.
enum WindowCloser {
    static func closeFront() {
        guard let w = NSApp.keyWindow else { NSSound.beep(); return }
        if let parent = w.sheetParent {             // a sheet (input editor, scheduler, outputs …)
            // Only HongMix's own SwiftUI sheets (= Cancel/Close). A question (NSAlert "Stop the stream?")
            // must be answered with a button: ending it here could count as an answer.
            // (alerts, open/save panels are NSPanels).
            let question = w is NSPanel || String(describing: type(of: w)).contains("Alert")
            if question { NSSound.beep() } else { parent.endSheet(w) }
            return
        }
        if w.attachedSheet != nil { NSSound.beep(); return }     // its sheet is waiting for an answer
        let isSwitcher = w === FullscreenOutput.switcherWindow || (w.identifier?.rawValue.hasPrefix("main") ?? false)
        guard !isSwitcher, !FullscreenOutput.isOutputWindow(w), w.styleMask.contains(.closable) else {
            NSSound.beep(); return
        }
        w.performClose(nil)
    }
}

/// File › Open Recent: the last 10 projects opened or saved (files that no longer exist are left out).
enum RecentProjects {
    static let key = "recentProjects"     // paths, newest first, one per line
    static let limit = 10

    static func add(_ url: URL) {
        let d = UserDefaults.standard
        let old = (d.string(forKey: key) ?? "").split(separator: "\n").map(String.init).filter { $0 != url.path }
        d.set(([url.path] + old).prefix(limit).joined(separator: "\n"), forKey: key)
        touch(url)      // 3.0.1: last opened / saved time for the start window
    }
}

struct RecentProjectsMenu: View {
    let engine: SwitcherEngine
    @AppStorage(RecentProjects.key) private var raw = ""
    @AppStorage(RecentProjects.pinnedKey) private var pinned = ""
    /// 3.0.1: file checks run off the main thread (a dead network / external volume must not stall the menu bar)
    @StateObject private var model = RecentProjectsModel()

    var body: some View {
        let urls = RecentProjects.entries(recent: raw, pinned: pinned)
            .filter { model.info[$0.path]?.exists == true }.map { URL(fileURLWithPath: $0.path) }
        Menu(L("최근 프로젝트 열기")) {
            ForEach(urls, id: \.self) { u in
                Button(u.deletingPathExtension().lastPathComponent) { ProjectIO.open(u, into: engine) }
            }
            if !urls.isEmpty { Divider() }
            Button(L("목록 지우기")) { raw = "" }.disabled(urls.isEmpty)
        }
        .onAppear { model.load(RecentProjects.paths(raw) + RecentProjects.paths(pinned)) }
        .onChange(of: raw + "\n" + pinned) { _, _ in model.load(RecentProjects.paths(raw) + RecentProjects.paths(pinned)) }
    }
}

/// The red close button on the switcher window (#139, otiumvisuals).
/// Off (default, as before): it only hides the switcher — outputs, recording and streaming go on — and a Dock click or
/// Window › HongMix brings it back (before, hidden helper windows kept the app running with no way back).
/// On (Settings › General): it quits HongMix like ⌘Q (asks while outputs run, saves the session).
final class SwitcherCloseButton: NSObject {
    static let shared = SwitcherCloseButton()
    static let quitsKey = "closeButtonQuits"
    private var token: Any?

    func install() {
        guard token == nil else { return }
        hook()
        token = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] _ in self?.hook() }
    }

    static var switcher: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") ?? false } }

    private func hook() {
        guard let w = Self.switcher, let b = w.standardWindowButton(.closeButton), b.target !== self else { return }
        b.target = self
        b.action = #selector(close)
    }

    @objc private func close() {
        if UserDefaults.standard.bool(forKey: Self.quitsKey) { ProjectIO.requestQuit() }
        else { Self.switcher?.orderOut(nil) }
    }

    /// Dock click / Window menu: the hidden switcher comes back. false = nothing to bring back (let AppKit decide).
    @discardableResult static func showSwitcher() -> Bool {
        guard let w = switcher, !w.isVisible || w.isMiniaturized else { return false }
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }
}

/// View › Modules, only with the modules layout on (Settings › General).
/// The menu-bar groups of the app itself. A Commands struct redraws only when state it reads changes, so each one
/// reads the language: switching Korean ↔ English renames the menu bar at once (3.0.1).
struct AppMenuCommands: Commands {
    let engine: SwitcherEngine
    @AppStorage(AppLanguage.defaultsKey) private var language = AppLanguage.current.rawValue

    var body: some Commands {
        let _ = language
        CommandGroup(replacing: .newItem) {
            // 3.0.1: ⌘N opens Turn On Features (nothing is erased); a new, empty project is ⌘⇧N and always asks first
            Button(L("기능 켜기…")) { FeaturesWindowOpener.show() }
                .keyboardShortcut("n")
            Button(L("새 프로젝트…")) { ProjectIO.newProject(engine) }      // 3.0.1: no shortcut (also the [새로 만들기] button)
            Button(L("프로젝트 열기…")) { ProjectIO.open(into: engine) }
                .keyboardShortcut("o")
            RecentProjectsMenu(engine: engine)      // #140 (otiumvisuals)
            // here, not in .saveItem: on macOS 26 the replaced .saveItem group isn't shown (only the system Close)
            Button(L("프로젝트 저장…")) { ProjectIO.save(engine) }
                .keyboardShortcut("s")
        }
        CommandGroup(replacing: .appSettings) {          // 3.0.7: held while the show is locked
            LockedSettingsButton { Text(L("설정…")) }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .saveItem) {
            // ⌘W itself is handled in AppDelegate's key monitor (also reaches sheets with a focused text field).
            Button(L("창 닫기")) { WindowCloser.closeFront() }
                .keyboardShortcut("w")
        }
        InterfaceZoomCommands()
        ModuleCommands(engine: engine)
        CommandGroup(after: .appInfo) {
            Button(L("Audio Unit 플러그인") + "…") { AUPluginManagerWindow.show() }
            Button(L("시작 전 점검…")) { StartupCheckWindow.show(engine: engine) }
            Button(L("로그 보기")) {          // the file only exists after the first line: then show the folder
                try? FileManager.default.createDirectory(at: AppLog.folder, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: AppLog.url.path) { NSWorkspace.shared.activateFileViewerSelecting([AppLog.url]) }
                else { NSWorkspace.shared.open(AppLog.folder) }
            }
        }
        ToolsCommands()
        CommandGroup(after: .help) {      // 3.0.1: one-click demo project (DemoProject.swift)
            Button(L("체험 프로젝트…")) { DemoWindow.show(engine: engine) }
        }
        CommandGroup(replacing: .appTermination) {
            Button(L("HongMix 종료")) { ProjectIO.requestQuit() }
                .keyboardShortcut("q")
        }
    }
}

struct ModuleCommands: Commands {
    let engine: SwitcherEngine
    @AppStorage(ModulesLayout.key) private var on = false
    @AppStorage(AppLanguage.defaultsKey) private var language = AppLanguage.current.rawValue

    var body: some Commands {
        let _ = language
        CommandGroup(after: .sidebar) {
            if on { Menu(L("모듈")) { ModuleMenuItems(engine: engine) } }
        }
    }
}

/// PR #47 as an option: one click acts in a control window that isn't in front (off = the click only brings it forward).
enum FirstClick {
    static let key = "firstClickActs"
    static var acts: Bool { UserDefaults.standard.bool(forKey: key) }
}

/// PR #59 as an option (Settings › General › Mistake guard), ON by default (operator's decision): ⌘N / Open
/// while an output runs asks first, because it stops every output.
enum ReplaceGuard {
    static let key = "confirmReplaceWhileLive"
    static var asks: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// Window › Zoom In / Out: scales the main window's controls for big or small screens. Only the window
/// is redrawn: ContentView keeps its identity, so engine, inputs and outputs are not touched.
enum InterfaceZoom {
    static let key = "interfaceZoom"
    static let steps: [Double] = [0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.4, 1.5, 1.75]
    static func step(_ z: Double, by d: Int) -> Double {
        let i = steps.firstIndex { $0 >= z - 0.001 } ?? steps.count - 1
        return steps[min(max(i + d, 0), steps.count - 1)]
    }
    /// The biggest step whose minimum window (1280×780 × zoom) still fits the screen: at 1.4 a 1080p screen
    /// would lose the T-bar and outputs below its edge.
    static var largestFitting: Double {
        guard let f = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame else { return steps.last! }
        return steps.last { 1280 * $0 <= f.width && 780 * $0 <= f.height } ?? 1
    }
    /// The zoom used: the chosen one, but never bigger than fits (a zoom saved on a big screen, opened on a small one).
    static func effective(_ z: Double) -> Double { min(z, max(1, largestFitting)) }
}

struct InterfaceZoomed<Content: View>: View {
    @AppStorage(InterfaceZoom.key) private var zoom = 1.0
    @ViewBuilder var content: Content

    var body: some View {
        let zoom = InterfaceZoom.effective(zoom)
        GeometryReader { g in
            ZStack { content }
                .frame(width: g.size.width / zoom, height: g.size.height / zoom)
                .scaleEffect(zoom, anchor: .topLeading)
        }
        .overlay { if zoom != 1 { ZoomDropRouter() } }
        .frame(minWidth: 1280 * zoom, minHeight: 780 * zoom)   // the layout itself never gets below 1280×780
    }
}

/// Zoomed (≠ 100 %), SwiftUI draws the window through a scaled layer whose subviews keep unscaled frames that
/// fall outside it, so AppKit's search for a drop target never reaches SwiftUI's drop views: nothing could be
/// dropped (category tabs, tiles, files from Finder). This view on top takes every drag (clicks pass through)
/// and hands it to the drop view really under the pointer (found by its real, scaled place in the window).
private struct ZoomDropRouter: NSViewRepresentable {
    func makeNSView(context: Context) -> Router { Router() }
    func updateNSView(_ v: Router, context: Context) {}

    final class Router: NSView {
        private var current: NSView?
        private var targets: [NSView] = []

        override init(frame: NSRect) {
            super.init(frame: frame)
            registerForDraggedTypes([.fileURL, .URL, .string, .init("public.data"), .init("public.item")])
        }
        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }      // never in the way of a click

        /// The drop view under the pointer; the last one found is the one drawn on top.
        private func target(_ info: NSDraggingInfo) -> NSView? {
            let p = info.draggingLocation
            return targets.last { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor && $0.convert($0.bounds, to: nil).contains(p) }
        }
        private func collect() {
            guard let root = window?.contentView?.superview else { targets = []; return }
            func walk(_ v: NSView) -> [NSView] {
                (v !== self && !v.registeredDraggedTypes.isEmpty ? [v] : []) + v.subviews.flatMap(walk)
            }
            targets = walk(root)
        }

        override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
            collect()
            current = target(info)
            return current?.draggingEntered(info) ?? []
        }
        override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation {
            let t = target(info)
            if t !== current {
                current?.draggingExited(info)
                current = t
                return t?.draggingEntered(info) ?? []
            }
            return t?.draggingUpdated(info) ?? []
        }
        override func draggingExited(_ info: NSDraggingInfo?) { current?.draggingExited(info); current = nil }
        override func prepareForDragOperation(_ info: NSDraggingInfo) -> Bool { current?.prepareForDragOperation(info) ?? false }
        override func performDragOperation(_ info: NSDraggingInfo) -> Bool { current?.performDragOperation(info) ?? false }
        override func concludeDragOperation(_ info: NSDraggingInfo?) { current?.concludeDragOperation(info); current = nil; targets = [] }
        override func draggingEnded(_ info: NSDraggingInfo) { current?.draggingEnded(info); current = nil; targets = [] }
    }
}

struct InterfaceZoomCommands: Commands {
    @AppStorage(InterfaceZoom.key) private var zoom = 1.0

    @AppStorage(AppLanguage.defaultsKey) private var language = AppLanguage.current.rawValue

    var body: some Commands {
        let _ = language
        CommandGroup(after: .windowSize) {
            Divider()
            Button(L("인터페이스 확대")) { zoom = InterfaceZoom.step(zoom, by: 1) }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(InterfaceZoom.step(zoom, by: 1) > InterfaceZoom.largestFitting || zoom >= InterfaceZoom.steps.last!)
            Button(L("인터페이스 축소")) { zoom = InterfaceZoom.step(zoom, by: -1) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(zoom <= InterfaceZoom.steps.first!)
            Button(Lf("실제 크기 (%@%%)", "\(Int((zoom * 100).rounded()))")) { zoom = 1 }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(zoom == 1)
        }
    }
}

/// PR #28 as an option (Settings › General, off by default): a Tools menu next to Window with the tool windows and
/// the ToolViewer; off, the menus are exactly as before (the tool windows stay in the Window menu either way).
enum ToolsMenu {
    static let key = "toolsMenu"
}

struct ToolsCommands: Commands {
    @AppStorage(ToolsMenu.key) private var on = false

    @AppStorage(AppLanguage.defaultsKey) private var language = AppLanguage.current.rawValue

    var body: some Commands {
        let _ = language
        // its own menu next to Window (only with the option on)
        if on {
            CommandMenu("Tools") { ToolsMenuItems() }
        }
    }
}

/// Window › Tools: the tool windows (also on the buttons below the switcher).
private struct ToolsMenuItems: View {
    @Environment(\.openWindow) private var openWindow
    @AppStorage(GuestCallEngine.enabledKey) private var remoteGuests = false
    @AppStorage(VideohubEngine.enabledKey) private var videohub = false
    @AppStorage(HyperDeckEngine.enabledKey) private var hyperdeck = false
    var body: some View {
        Button(L("기능 켜기…")) { openWindow(id: "features") }
        Divider()
        Button("ToolViewer") { openWindow(id: "toolviewer") }
            .keyboardShortcut("t", modifiers: [.command, .shift])
        Divider()
        Button("Rundown") { openWindow(id: "rundown") }
        Button("Data Sources") { openWindow(id: "datasources") }
        Button("Audio Mixer") { openWindow(id: "audiomixer") }
        Button("Replay") { openWindow(id: "replay") }
        Button("Scopes") { openWindow(id: "scopes") }
        Button("PTZ") { openWindow(id: "ptz") }
        Button("Virtual PTZ") { openWindow(id: "virtualptz") }
        Button("MultiView") { openWindow(id: "multiview") }
        Divider()
        if remoteGuests { Button("Remote Guests") { openWindow(id: "videocall") } }
        Button("Talent Cue") { openWindow(id: "talentcue") }
        Button(L("인터컴")) { openWindow(id: "intercom") }
        Button("ME 2") { openWindow(id: "me2") }
            .keyboardShortcut("2", modifiers: [.command, .option])      // the only ME 2 default key
        Button("Remote Studio") { openWindow(id: "remotestudio") }
        Button("Teleprompter") { openWindow(id: "prompter") }
        Button("Telestrator") { openWindow(id: "telestrator") }
        if videohub { Button("Videohub") { openWindow(id: "videohub") } }
        if hyperdeck { Button("HyperDeck") { openWindow(id: "hyperdeck") } }
        Button("Scripts") { openWindow(id: "scripts") }
        Button("Video Cue") { openWindow(id: "videocue") }
        Button("Macro Panel") { openWindow(id: "macros") }
        Button("Audio Player") { openWindow(id: "audioplayer") }
        Button("Clip Studio") { openWindow(id: "clipstudio") }
        Button("Camera Control") { openWindow(id: "ccu") }
        Button(L("H 타이틀 데스크")) { openWindow(id: "titledesk") }
        Button("MultiLayouts") { openWindow(id: "multilayouts") }
        Divider()
        Button(L("맥 연결…")) { openWindow(id: "maclink") }
        Divider()
        Button(L("통계 및 모니터링")) { openWindow(id: "statistics") }
        Button(L("A/V 싱크 측정…")) { openWindow(id: "avsync") }
        Divider()
        ToolWindowToggles(shortcuts: true)   // 2.9.4 v2: ⌥⌘A / ⌥⌘U / ⌥⌘C / ⌥⌘S
    }
}

/// 3.0.2 (#142, otiumvisuals): Settings › General › Extra Features option, off by default.
enum FeaturesAfterNew {
    static let key = "openFeaturesAfterNew"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }
}

/// Opens the Turn On Features window from anywhere (menus, start window, API, Companion).
enum FeaturesWindowOpener {
    /// `keepFocus` (API, Companion): shown, but the operator's key window keeps the keyboard.
    @MainActor static func show(keepFocus: Bool = false) {
        let key = keepFocus ? NSApp.keyWindow : nil
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("features") == true && $0.isVisible }) {
            if keepFocus { w.orderFront(nil) } else { w.makeKeyAndOrderFront(nil) }
        } else {
            FeatureCenter.shared.openWindow?(id: "features")
        }
        if let key {
            for t in [0.05, 0.3] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { if NSApp.keyWindow !== key, key.isVisible { key.makeKey() } } }
        }
    }
}
