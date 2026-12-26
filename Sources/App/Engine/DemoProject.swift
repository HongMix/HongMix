import AppKit
import Foundation
import Observation

// MARK: Help › Try a Demo Project (3.0.1)
// One click opens a ready-made project (Interview / Performance / Basic) so a new user can try the switcher
// without cameras. Safety first:
//   • never while something is on air or recording (outputs, Remote Studio, MultiCorder, replay recording),
//   • the demo project has no outputs at all (stream, record, NDI, DeckLink, displays are off),
//   • the current project is saved first and comes back unchanged with "Back to My Project",
//   • the clips (Pexels, free licence) are downloaded once to ~/Movies/HongMix/Demo — never in the app bundle.

enum DemoScene: String, CaseIterable, Identifiable {
    case interview, performance, basic
    var id: String { rawValue }

    var title: String {
        switch self {
        case .interview: return L("인터뷰")
        case .performance: return L("공연")
        case .basic: return L("기본 (오프라인)")
        }
    }

    var symbol: String {
        switch self {
        case .interview: return "person.2.wave.2"
        case .performance: return "music.mic"
        case .basic: return "rectangle.split.3x3"
        }
    }

    /// What the scene shows (one line each).
    var features: [String] {
        switch self {
        case .interview:
            return [L("카메라 1대에서 가상 PTZ 2개 (진행자 · 게스트)"), L("얼굴 자동 따라가기"),
                    L("AI 배경 제거 (흐림)"), L("하단 자막 예시")]
        case .performance:
            return [L("카메라 5대 (영상 3개로 만든 앵글)"), L("멀티뷰 3×3: 스코프와 오디오 미터"),
                    L("인스턴트 리플레이 입력"), L("AR 따라가기 이름 자막")]
        case .basic:
            return [L("테스트 신호 (컬러바 + 립싱크 플래시)"), L("A/V 싱크 측정에 쓰는 플래시 신호"), L("타이틀 3종")]
        }
    }

    var clips: [DemoClip] {
        switch self {
        case .interview: return [DemoClip.interview]
        case .performance: return [DemoClip.concert1, DemoClip.concert2, DemoClip.concert3]
        case .basic: return []
        }
    }
}

/// A free Pexels clip (1080p). `bytes` = the size the server reported when it was chosen (progress estimate only).
struct DemoClip: Equatable {
    let file: String
    let url: String
    let bytes: Int64

    static let interview = DemoClip(file: "interview.mp4",
        url: "https://videos.pexels.com/video-files/6585548/6585548-hd_1920_1080_30fps.mp4", bytes: 2_306_001)
    static let concert1 = DemoClip(file: "concert-1.mp4",
        url: "https://videos.pexels.com/video-files/10050959/10050959-hd_1920_1080_30fps.mp4", bytes: 6_074_704)
    static let concert2 = DemoClip(file: "concert-2.mp4",
        url: "https://videos.pexels.com/video-files/9481006/9481006-hd_1920_1080_24fps.mp4", bytes: 2_022_630)
    static let concert3 = DemoClip(file: "concert-3.mp4",
        url: "https://videos.pexels.com/video-files/13641377/13641377-hd_1920_1080_24fps.mp4", bytes: 11_593_117)

    static let folder: URL = {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies")
        return movies.appendingPathComponent("HongMix/Demo", isDirectory: true)
    }()

    var path: String { DemoClip.folder.appendingPathComponent(file).path }

    /// Downloaded and looks like an MP4 (an interrupted download never gets this name: it is moved in at the end).
    var isReady: Bool { DemoClip.looksLikeMP4(URL(fileURLWithPath: path)) }

    static func looksLikeMP4(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        guard let head = try? h.read(upToCount: 12), head.count == 12,
              String(decoding: head[4..<8], as: UTF8.self) == "ftyp" else { return false }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return size > 200_000
    }
}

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
    /// Bumped on every start / return: delayed setup steps of an older demo do nothing.
    @ObservationIgnored private var generation = 0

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
        generation += 1
        // No outputs in the project: stream, record, NDI, DeckLink and displays all stay off.
        var empty = ProjectFile(formatID: e.format.id, interlaced: e.scanInterlaced ? true : nil, inputs: [], outputs: [],
                                programIndex: nil, previewIndex: nil, transitions: nil, masterVolume: 1)
        empty.multiCorder = e.multiCorderSettings       // as they are
        empty.busSettings = [BusSettings](repeating: BusSettings(), count: AudioMixer.busCount)
        e.load(project: empty)
        active = scene
        UserDefaults.standard.set(scene.rawValue, forKey: Self.sceneKey)
        build(scene, e)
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
            generation += 1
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
        generation += 1
        active = nil
        UserDefaults.standard.removeObject(forKey: Self.sceneKey)
        // the Performance scene pointed Replay at the Demo folder (2 GB, auto-delete): the next project must not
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

    // MARK: Scenes

    private func media(_ clip: DemoClip, _ name: String, from start: Double = 0) -> InputConfig {
        var c = InputConfig(kind: .media, name: name)
        c.url = clip.path
        c.loop = true
        if start > 0 { c.markIn = start }
        return c
    }

    private func title(_ t: TitleTemplate, _ name: String, _ texts: [String: String]) -> InputConfig {
        var c = InputConfig(kind: .title, name: name)
        var doc = TitleDocument(template: t)
        for k in doc.fields.indices { if let s = texts[doc.fields[k].id] { doc.fields[k].text = s } }
        c.title = doc
        return c
    }

    private func program(_ e: SwitcherEngine, _ id: UUID?) { if let id { e.cutDirect(id) } }

    private func id(_ e: SwitcherEngine, _ name: String) -> InputSource? { e.inputs.first { $0.name == name } }

    /// Runs `step` after `delay` s if this demo is still open (the clips need a moment to show a picture).
    private func later(_ delay: Double, _ step: @escaping () -> Void) {
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == g, self.active != nil else { return }
                step()
            }
        }
    }

    private func api(_ e: SwitcherEngine, _ fn: String, input: InputSource?, _ value: String = "") {
        var q: [String: String] = ["value": value]
        if let input { q["input"] = input.id.uuidString }
        if let err = APIProcessor.perform(fn, q, e) { AppLog.info("Demo setup \(fn): \(err)") }
    }

    private func build(_ scene: DemoScene, _ e: SwitcherEngine) {
        switch scene {
        case .interview:
            let cam = L("인터뷰 카메라"), blur = L("배경 흐림 (AI)"), lt = L("하단 자막")
            e.addInput(media(.interview, cam))
            var b = media(.interview, blur)
            b.bgRemoval.enabled = true
            b.bgRemoval.background = "blur"
            e.addInput(b)
            e.addInput(title(.lowerThird, lt, ["Headline.Text": L("홍길동"), "Description.Text": L("HongMix 체험 인터뷰")]))
            program(e, id(e, cam)?.id)
            // Two Virtual PTZ shots from the one camera, each following a face (people found in the picture)
            later(2.0) { [weak self] in
                guard let self, let src = self.id(e, cam) else { return }
                let names = [L("진행자"), L("게스트")]
                let g = self.generation
                VirtualPTZEngine.shared.findPeople(in: src) { people in
                    MainActor.assumeIsolated {
                        guard self.generation == g, self.active == .interview, e.input(withID: src.id) != nil else { return }
                        let ids = VirtualPTZEngine.shared.create(source: src, names: names, start: people.isEmpty ? .center : .people,
                                                                 people: people, e: e)
                        for (k, v) in ids.enumerated() {
                            self.api(e, "virtualptzfollowface", input: e.input(withID: v), ["A", "B"][min(k, 1)])
                        }
                        if let host = ids.first { self.program(e, host) }
                        if ids.count > 1 { e.setPreview(ids[1]) }
                    }
                }
            }
        case .performance:
            let cams = (1...5).map { "CAM \($0)" }
            e.addInput(media(.concert1, cams[0]))
            e.addInput(media(.concert2, cams[1]))
            e.addInput(media(.concert3, cams[2]))
            e.addInput(media(.concert1, cams[3], from: 6))     // same clip, later in the song: another angle
            e.addInput(media(.concert3, cams[4], from: 8))
            let name = L("보컬 이름 자막")
            e.addInput(title(.nameStrap, name, ["Headline.Text": L("보컬"), "Description.Text": "HongMix Live"]))
            var rc = InputConfig(kind: .replay, name: "Replay A")
            rc.replayChannel = 0
            e.addInput(rc)
            var r = ReplayEngine.shared.settings
            var camIDs = cams.compactMap { id(e, $0)?.id.uuidString }
            while camIDs.count < ReplaySettings.maxCameras { camIDs.append("") }
            r.cameraIDs = Array(camIDs.prefix(ReplaySettings.maxCameras))
            r.folder = DemoClip.folder.appendingPathComponent("Replay").path
            r.maxGB = 2
            r.autoDelete = true
            ReplayEngine.shared.settings = r
            program(e, id(e, cams[0])?.id)
            e.setPreview(id(e, cams[1])?.id)
            // MultiView 3×3: Preview, Program, cameras, waveform, vectorscope and the audio-meter cell
            var all = e.multiViews
            var mv = MultiViewConfig(name: all.first?.name ?? "MultiView 1", layout: .grid9)
            let camSlots: [MultiViewSlot] = cams.prefix(4).map { n in id(e, n).map { .input($0.id) } ?? .auto }
            mv.slots = [.preview, .program] + camSlots + [.empty, .empty, .empty]
            mv.setSpecial(MultiViewSpecial(kind: .scope, scope: .waveform), at: 6)
            mv.setSpecial(MultiViewSpecial(kind: .scope, scope: .vector), at: 7)
            mv.setSpecial(MultiViewSpecial(kind: .audio), at: 8)
            mv.meterCells = [0, 1, 2, 3, 4, 5]
            if !all.isEmpty { mv.id = all[0].id; all[0] = mv; e.multiViews = all }
            later(2.5) { [weak self] in
                guard let self, let g = self.id(e, name), let c = self.id(e, cams[0]) else { return }
                self.api(e, "arfollowauto", input: g, c.id.uuidString)
            }
        case .basic:
            var ts = InputConfig(kind: .color, name: L("테스트 신호"))
            ts.color = "bars"
            ts.testSignal = TestSignalSettings()
            e.addInput(ts)
            e.addInput(title(.titleCard, L("오프닝 타이틀"), [:]))
            e.addInput(title(.lowerThird, L("하단 자막"), ["Headline.Text": L("홍길동"), "Description.Text": L("HongMix 체험")]))
            e.addInput(title(.liveBug, "LIVE", [:]))
            program(e, e.inputs.first?.id)
            e.setPreview(e.inputs.dropFirst().first?.id)
        }
    }
}
