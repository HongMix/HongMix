import AppKit
import Foundation
import Observation

// MARK: Help › Try a Demo Project (3.0.1; four shows since 3.0.7)
// One click opens a ready-made show (News / Talk show / Sports / Concert, or Basic without a download) so a new user
// can try the switcher without cameras. The shows themselves are data: DemoShows.swift. Safety first:
//   • never while something is on air or recording (outputs, Remote Studio, MultiCorder, replay recording),
//   • the demo project has no outputs at all (stream, record, NDI, DeckLink, displays are off),
//   • the current project is saved first and comes back unchanged with "Back to My Project",
//   • the clips (Pexels, free licence) are downloaded once to ~/Movies/HongMix/Demo — never in the app bundle.

@MainActor @Observable
final class DemoSession {
    static let shared = DemoSession()

    /// The demo scene now open (survives a relaunch until "Back to My Project").
    private(set) var active: DemoScene?
    /// 0…1 while clips are downloading, nil otherwise.
    private(set) var progress: Double?
    private(set) var busy = false
    var errorText: String?

    @ObservationIgnored private var task: URLSessionDownloadTask?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored private var cancelled = false

    private static let sceneKey = "demoScene"

    /// The project that was open before the demo (written before anything is replaced).
    static var returnURL: URL {
        ProjectFile.autosaveURL.deletingLastPathComponent().appendingPathComponent("demo-return.bmix")
    }

    private init() {
        if let s = UserDefaults.standard.string(forKey: Self.sceneKey), let d = DemoScene(rawValue: s),
           FileManager.default.fileExists(atPath: Self.returnURL.path) {
            active = d
        } else {
            UserDefaults.standard.removeObject(forKey: Self.sceneKey)
        }
    }

    /// Why a demo can't start now (nil = it can).
    func blockReason(_ e: SwitcherEngine) -> String? {
        if e.outputs.contains(where: { $0.running }) || e.remoteOutputs.contains(where: { $0.running })
            || e.multiCorderOn || ReplayEngine.shared.recording {
            return L("ON AIR 또는 녹화 중에는 체험을 시작할 수 없습니다. 송출과 녹화를 먼저 멈추세요.")
        }
        return nil
    }

    func missingClips(_ s: DemoScene) -> [DemoClip] { s.clips.filter { !$0.isReady } }

    func downloadSize(_ s: DemoScene) -> Int64 { missingClips(s).reduce(0) { $0 + $1.bytes } }

    // MARK: Start

    func start(_ scene: DemoScene, engine e: SwitcherEngine) {
        guard !busy else { return }
        errorText = nil
        if let r = blockReason(e) { errorText = r; return }
        let missing = missingClips(scene)
        if missing.isEmpty { open(scene, engine: e); return }
        busy = true
        cancelled = false
        download(missing, total: missing.reduce(0) { $0 + $1.bytes }, done: 0) { [weak self] err in
            guard let self else { return }
            self.busy = false
            self.progress = nil
            if self.cancelled { return }
            if let err {
                self.errorText = Lf("영상을 내려받지 못했습니다: %@. 인터넷 연결을 확인하고 다시 누르세요. 기본 (오프라인) 장면은 내려받기 없이 됩니다.", err)
                return
            }
            if let r = self.blockReason(e) { self.errorText = r; return }   // went on air while downloading
            self.open(scene, engine: e)
        }
    }

    func cancelDownload() {
        cancelled = true
        task?.cancel()
    }

    private func download(_ clips: [DemoClip], total: Int64, done: Int64, completion: @escaping (String?) -> Void) {
        guard let clip = clips.first else { completion(nil); return }
        guard let url = URL(string: clip.url) else { completion("URL"); return }
        progress = total > 0 ? Double(done) / Double(total) : 0
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.setValue("HongMix/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        let t = URLSession.shared.downloadTask(with: req) { tmp, resp, error in
            // runs on a background queue: move the file before the system deletes `tmp`
            var failure: String?
            if let error { failure = error.localizedDescription }
            else if let http = resp as? HTTPURLResponse, http.statusCode != 200 { failure = "HTTP \(http.statusCode)" }
            else if let tmp, DemoClip.looksLikeMP4(tmp) {
                let fm = FileManager.default
                do {
                    try fm.createDirectory(at: DemoClip.folder, withIntermediateDirectories: true)
                    let dest = URL(fileURLWithPath: clip.path)
                    try? fm.removeItem(at: dest)
                    try fm.moveItem(at: tmp, to: dest)
                } catch { failure = error.localizedDescription }
            } else { failure = L("받은 파일이 영상이 아닙니다") }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.observation = nil
                    self.task = nil
                    if let failure { completion(failure); return }
                    if self.cancelled { completion(nil); return }      // Cancel between two clips
                    self.download(Array(clips.dropFirst()), total: total, done: done + clip.bytes, completion: completion)
                }
            }
        }
        observation = t.progress.observe(\.fractionCompleted) { [weak self] p, _ in
            let f = p.fractionCompleted
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, total > 0 else { return }
                    self.progress = min(1, (Double(done) + f * Double(clip.bytes)) / Double(total))
                }
            }
        }
        task = t
        t.resume()
    }

    // MARK: Open / return

    private func open(_ scene: DemoScene, engine e: SwitcherEngine) {
        // Keep the operator's project first (only when coming from it: switching demo scenes keeps the original).
        if active == nil {
            guard let data = ProjectIO.encode(e) else { errorText = L("현재 프로젝트를 저장하지 못해 체험을 시작하지 않았습니다."); return }
            do {
                try FileManager.default.createDirectory(at: Self.returnURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: Self.returnURL, options: .atomic)
            } catch {
                errorText = L("현재 프로젝트를 저장하지 못해 체험을 시작하지 않았습니다.") + " " + error.localizedDescription
                return
            }
            ProjectIO.autosave(e)
            ProjectIO.backupSession()
        }
        let show = DemoShow.make(scene)
        leaveShow()
        e.load(project: project(show, e))
        active = scene
        UserDefaults.standard.set(scene.rawValue, forKey: Self.sceneKey)
        goOnAir(show, e)
        AppLog.info("Demo project opened: \(scene.rawValue)")
    }

    /// "Back to My Project": the project saved when the demo started, exactly as it was.
    /// `fromAPI`: never a modal alert (it would block the main queue: API, Companion, tally) — refuse instead.
    @discardableResult func returnToProject(engine e: SwitcherEngine, fromAPI: Bool = false, confirmed: Bool = false) -> String? {
        guard active != nil else { return "No demo open" }
        if fromAPI, let why = blockReason(e) { return why }
        if !confirmed, blockReason(e) != nil {          // something started during the demo: the switch stops it
            // 3.0.1: non-modal (runModal held the main queue: API, Companion, tally); Return = Cancel
            let a = NSAlert()
            a.alertStyle = .critical
            a.messageText = L("송출/녹화가 진행 중입니다")
            a.informativeText = L("다른 프로젝트를 열면 모든 출력이 중지됩니다.")
            a.addButton(withTitle: L("계속"))
            a.addButton(withTitle: L("취소"))
            a.buttons[0].keyEquivalent = ""
            a.buttons[1].keyEquivalent = "\r"
            a.buttons[0].contentTintColor = .systemRed
            let gen = e.projectGeneration
            NonModalAlert.show(a, id: "replaceGuard", replace: true, focus: true) { [weak self] r in
                if r == .alertFirstButtonReturn, e.projectGeneration == gen { self?.returnToProject(engine: e, confirmed: true) }
            }
            return "Asking"
        }
        do {
            let data = try Data(contentsOf: Self.returnURL)
            let project = try JSONDecoder().decode(ProjectFile.self, from: data)
            leaveShow()
            e.load(project: project)
            if let b = project.bottomLayout { e.bottomLayout = b }
            // the restored project is the session again before the kept copy goes
            ProjectIO.autosave(e)
            active = nil
            UserDefaults.standard.removeObject(forKey: Self.sceneKey)
            try? FileManager.default.removeItem(at: Self.returnURL)
            AppLog.info("Demo closed: back to the saved project")
            return nil
        } catch {
            AppLog.error("Demo return failed: \(error)")
            let a = NSAlert()
            a.messageText = L("원래 프로젝트를 열지 못했습니다")
            a.informativeText = Lf("저장해 둔 파일은 그대로 있습니다: %@", Self.returnURL.path) + "\n\n" + error.localizedDescription
            NonModalAlert.show(a, id: "demoReturnFailed", focus: NSApp.isActive) { _ in }
            return "Could not open the saved project"
        }
    }

    /// File › New / Open during a demo: the demo is over and "Back to My Project" would now replace that
    /// project. The saved copy is kept beside the session (demo-return-<time>.bmix) and the chip goes away.
    func projectReplaced() {
        guard active != nil else { return }
        leaveShow()
        active = nil
        UserDefaults.standard.removeObject(forKey: Self.sceneKey)
        // the Sports show pointed Replay at the Demo folder (2 GB, auto-delete): the next project must not
        // inherit that — put back the replay settings of the project that was open before the demo
        if let d = try? Data(contentsOf: Self.returnURL), let p = try? JSONDecoder().decode(ProjectFile.self, from: d),
           let r = p.replay {
            ReplayEngine.shared.settings = r
        }
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let kept = Self.returnURL.deletingLastPathComponent().appendingPathComponent("demo-return-\(df.string(from: Date())).bmix")
        try? FileManager.default.moveItem(at: Self.returnURL, to: kept)
        AppLog.info("Demo ended by opening another project; the earlier project is kept as \(kept.lastPathComponent)")
    }

    // MARK: Shows

    /// Scoreboard whose clock the open show started.
    @ObservationIgnored private var gameClock: UUID?

    /// Before another show or project comes in.
    private func leaveShow() {
        if let id = gameClock, ScoreboardClocks.shared.clock(id).running { ScoreboardClocks.shared.startStop(id) }
        gameClock = nil
        IntercomEngine.shared.stopDemoCrew()
    }

    /// The show as a project file: opened like any other project.
    private func project(_ show: DemoShow, _ e: SwitcherEngine) -> ProjectFile {
        // No outputs in the project: stream, record, NDI, DeckLink and displays all stay off.
        var p = ProjectFile(formatID: e.format.id, interlaced: e.scanInterlaced ? true : nil, inputs: configs(show), outputs: [],
                            programIndex: show.inputs.firstIndex { $0.id == show.program },
                            previewIndex: show.inputs.firstIndex { $0.id == show.preview },
                            transitions: show.transitions.map { TransitionSlot(type: TransitionType(rawValue: $0.type) ?? .fade, durationMs: $0.ms) },
                            masterVolume: 1)
        p.multiCorder = e.multiCorderSettings       // as they are
        p.busSettings = [BusSettings](repeating: BusSettings(), count: AudioMixer.busCount)
        p.multiViews = show.multiViews
        if let m = show.me2 {
            var panel = MEPanel()
            panel.name = m.name
            panel.programID = m.program
            panel.previewID = m.preview
            panel.overlayIDs[0] = m.overlay
            panel.follow = false
            p.me2 = panel
        }
        if !show.replayCameras.isEmpty {            // put back by returnToProject / projectReplaced
            var r = ReplayEngine.shared.settings
            let ids = show.replayCameras.map(\.uuidString) + Array(repeating: "", count: ReplaySettings.maxCameras)
            r.cameraIDs = Array(ids.prefix(ReplaySettings.maxCameras))
            r.cameraAudio = Array(repeating: "", count: ReplaySettings.maxCameras)
            r.delayMode = [false, false]
            r.toVideoCue = false
            r.folder = DemoClip.folder.appendingPathComponent("Replay").path
            r.maxGB = 2
            r.autoDelete = true
            p.replay = r
        }
        let linked = dataLinks(show)
        p.dataSources = linked.sources
        p.dataBindings = linked.bindings
        return p
    }

    private func configs(_ show: DemoShow) -> [InputConfig] {
        func clip(_ clip: DemoClip, _ name: String) -> InputConfig {
            var c = InputConfig(kind: .media, name: name)
            c.url = clip.path
            c.loop = true
            if clip.to > 0 { c.markOut = clip.to }
            c.autoPause = false             // cameras never stand still
            c.adjust.fitMode = 1            // some clips are a little wider than 16:9
            return c
        }
        return show.inputs.map { i in
            var c: InputConfig
            switch i.kind {
            case .clip(let v):
                c = clip(v, i.name)
            case .title(let d):
                c = InputConfig(kind: .title, name: i.name)
                c.title = d
            case .layout(let l):
                c = InputConfig(kind: .multiLayout, name: i.name)
                c.multiLayout = l
            case .virtualPTZ(let source, let ptz):
                c = InputConfig(kind: .media, name: i.name)
                if case .clip(let v)? = show.input(source)?.kind { c = clip(v, i.name) }
                c.adjust.fitMode = 0        // its box is the framing
                c.virtualOf = source.uuidString
                c.muted = true              // the sound stays with the original
                c.vptz = ptz
            case .replay(let channel):
                c = InputConfig(kind: .replay, name: i.name)
                c.replayChannel = channel
            case .bars:
                c = InputConfig(kind: .color, name: i.name)
                c.color = "bars"
                c.testSignal = TestSignalSettings()
            }
            c.id = i.id
            return c
        }
    }

    /// The show's CSV files, written next to the clips. One that can't be written is left out: its title already
    /// holds the same text.
    private func dataLinks(_ show: DemoShow) -> (sources: [DataSourceConfig], bindings: [DataBinding]) {
        var sources: [DataSourceConfig] = [], bindings: [DataBinding] = []
        for d in show.data {
            let file = DemoClip.folder.appendingPathComponent(d.file)
            do {
                try FileManager.default.createDirectory(at: DemoClip.folder, withIntermediateDirectories: true)
                try Data(d.csv.utf8).write(to: file, options: .atomic)
            } catch {
                AppLog.info("Demo data \(d.file): \(error.localizedDescription)")
                continue
            }
            let s = DataSourceConfig(name: d.name, url: file.path)
            sources.append(s)
            bindings.append(DataBinding(inputID: d.input, fieldID: d.field, sourceID: s.id, column: 0, target: d.target))
        }
        return (sources, bindings)
    }

    /// What a project file doesn't bring back by itself: running clips, overlays on air, the game clock, the crew.
    private func goOnAir(_ show: DemoShow, _ e: SwitcherEngine) {
        for i in show.inputs {
            if case .clip = i.kind { e.input(withID: i.id)?.playing = true }
        }
        for o in show.overlays { e.overlayIn(o.channel, o.input) }
        for o in show.ready { e.assignOverlay(o.channel, o.input) }
        if let m = show.me2 { e.me2OverlayIn(1, m.overlay) }
        if let c = show.gameClock {
            gameClock = c.input
            ScoreboardClocks.shared.set(c.input, seconds: c.seconds)
            ScoreboardClocks.shared.startStop(c.input)
        }
        IntercomEngine.shared.startDemoCrew(Self.crew(show))
    }

    /// The pretend intercom crew of a show, in the shape the intercom takes.
    static func crew(_ show: DemoShow) -> [(number: Int, role: String, name: String, input: UUID)] {
        show.crew.map { (number: $0.number, role: $0.role, name: $0.name, input: $0.input) }
    }
}
