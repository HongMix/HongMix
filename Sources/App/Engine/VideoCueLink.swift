import AppKit
import AVFoundation
import QuickLookThumbnailing

/// 3.0.8 Mac link, Video Cue in the app: the main Mac's host and the sub Mac's mirror (model: VideoCueLinkModel).
@MainActor final class VideoCueHost: MacToolHost {
    private static var shared: VideoCueHost?
    /// At launch: both sides are known to the link before anything is chosen.
    static func start(_ engine: SwitcherEngine) {
        guard shared == nil else { return }
        let h = VideoCueHost(engine)
        shared = h
        MacLink.shared.add(host: h, for: .videoCue)
        MacLink.shared.add(mirror: RemoteCue.shared, for: .videoCue)
    }

    private unowned let engine: SwitcherEngine
    private init(_ engine: SwitcherEngine) { self.engine = engine }

    private var players: [VideoCueEngine] { (1...CuePlayerPicker.count(engine)).map { VideoCueEngine.player($0) } }

    private var screens: [NSScreen] {
        let switcher = FullscreenOutput.switcherWindow?.screen
        return NSScreen.screens.filter { $0 != switcher }
    }

    private func showing(_ output: UUID) -> NSScreen? {
        let map = DisplayMap.shared
        return screens.first { map.isShowing($0) && map.assignment(for: $0)?.source == .input(output) }
    }

    func macState() -> any Codable & Sendable {
        var s = CueRemoteState()
        for p in players {
            var w = CueWire.state(p)
            let outs = p.outputs
            w.title = VideoCueList.playerTitle(p.number, input: outs.first?.name)
            w.outputs = outs.map { o in
                var f = p.list.frame(for: o.id)
                if let path = f?.path { f?.path = CueWire.fileName(path) }
                return .init(id: o.id, name: o.name, screen: showing(o.id).map { MonitorIdentity.of($0).key },
                             testCard: p.testCard.contains(o.id), frame: f)
            }
            w.checks = p.list.cues.compactMap { c in p.checkText(c).map { .init(id: c.id, ok: $0.ok, text: $0.text) } }
            s.players.append(w)
        }
        let all = NSScreen.screens, map = DisplayMap.shared
        s.screens = screens.map { .init(key: MonitorIdentity.of($0).key, title: "\((all.firstIndex(of: $0) ?? 0) + 1). \(map.displayName($0))") }
        s.width = Int(engine.format.width); s.height = Int(engine.format.height)
        let d = UserDefaults.standard
        s.clickReadies = VideoCueEngine.clickReadies
        s.monitorBar = d.bool(forKey: VideoCueEngine.monitorBarKey)
        s.inbox = d.bool(forKey: VideoCueInbox.enabledKey)
        return s
    }

    func macFast() -> (any Codable & Sendable)? { CueRemoteFast(players: players.map { CueWire.fast($0) }) }

    func macCommand(_ name: String, _ body: Data, reply: @escaping (Data?, String?) -> Void) {
        guard body.count <= 512_000, let c = try? JSONDecoder().decode(CueCommand.self, from: body),
              c.p >= 1, c.p <= CuePlayerPicker.count(engine) else { return reply(nil, CueDispatch.invalid) }
        let p = VideoCueEngine.player(c.p)
        let locked = ShowLock.shared.holds && !VideoCueEngine.offAir(p)
        if let e = CueDispatch.run(name, c, p, locked: locked) { return reply(nil, e.isEmpty ? nil : e) }
        let home = NSHomeDirectory()
        func ask(_ kind: String, _ detail: String = "") { reply(nil, CueWire.question(kind, detail)) }
        switch name {
        case "thumb": thumb(c, p, reply)
        case "browse":
            guard let kind = c.value.flatMap(CueFiles.Kind.init(rawValue:)) else { return reply(nil, CueDispatch.invalid) }
            let path = c.path ?? ""
            DispatchQueue.global(qos: .userInitiated).async {
                let list = CueFiles.listing(path, kind, home: home)
                DispatchQueue.main.async { reply(try? JSONEncoder().encode(list), nil) }
            }
        case "click":
            guard let k = p.list.cues.firstIndex(where: { $0.id == c.id }) else { return reply(nil, CueDispatch.gone) }
            engine.readyVideoCue(p, k); reply(nil, nil)
        case "addFiles": addFiles(c, p, home, reply)
        case "background":
            let latest = turn("\(c.p)")
            guard let kind = c.value.flatMap(CueBackground.Kind.init(rawValue:)) else {
                if c.value != nil { return reply(nil, CueDispatch.invalid) }
                p.list.background = nil; return reply(nil, nil)
            }
            let old = p.list.background
            var b = old ?? CueBackground()
            b.kind = kind
            if let color = c.name, color.count == 7, color.hasPrefix("#"), color.dropFirst().allSatisfy(\.isHexDigit) { b.color = color }
            guard let path = c.path else { p.list.background = b; return reply(nil, nil) }
            let tabs = Set(p.tabIDs)
            onDisk(reply, still: { p.list.background == old && latest() && !tabs.isDisjoint(with: p.tabIDs) }, start: {}, work: {
                CueFiles.file(path, kind == .video ? .video : .image, home: home).flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
            }, apply: { found in
                guard let found else { return reply(nil, "file refused") }
                b.path = found
                p.list.background = b; reply(nil, nil)
            })
        case "frame": frame(c, p, home, reply)
        case "playerAdd":
            let n = CuePlayerPicker.count(engine) + 1
            guard n <= VideoCueEngine.maxPlayers else { return reply(nil, CueDispatch.invalid) }
            var cfg = InputConfig(kind: .videoCue, name: "Video Cue \(n)")
            cfg.cuePlayer = n
            VideoCueEngine.player(n).load(VideoCueList())
            engine.addInput(cfg); reply(nil, nil)
        case "inputAdd":
            guard p.outputs.isEmpty else { return reply(nil, nil) }
            var cfg = InputConfig(kind: .videoCue, name: p.number == 1 ? "Video Cue" : "Video Cue \(p.number)")
            cfg.cuePlayer = p.number
            engine.addInput(cfg); reply(nil, nil)
        case "outputAdd":
            let outs = p.outputs
            guard outs.count < 16 else { return reply(nil, CueDispatch.invalid) }
            let base = p.number == 1 ? "Video Cue" : "Video Cue \(p.number) –"
            var cfg = InputConfig(kind: .videoCue, name: "\(base) \(outs.count + 1)")
            cfg.cuePlayer = p.number
            if !outs.isEmpty { cfg.buses = "" }
            engine.addInput(cfg); reply(nil, nil)
        case "rename", "outputRemove", "put", "testCard":
            guard let o = p.outputs.first(where: { $0.id == c.id }) else { return reply(nil, CueDispatch.gone) }
            switch name {
            case "rename":
                guard let t = CueWire.text(c.name) else { return reply(nil, CueDispatch.invalid) }
                o.name = t
            case "testCard": p.setTestCard(c.on == true, output: o.id)
            case "outputRemove":
                guard p.outputs.count > 1 else { return reply(nil, CueDispatch.invalid) }
                let users = VirtualPTZEngine.users(of: o, in: engine), onAir = engine.isOnAir(o.id)
                if c.confirmed != true && (ShowLock.shared.on || InputCloseConfirm.enabled || users > 0 || onAir) {
                    var info: [String] = []
                    if onAir { info.append(L("지금 방송에 나가고 있습니다. 닫으면 검은 화면이 됩니다.")) }
                    if users > 0 { info.append(Lf("가상 PTZ 입력 %@개가 이 입력의 화면을 씁니다. 닫으면 그 입력들은 검게 나옵니다.", "\(users)")) }
                    return ask("output", o.name + "\n" + info.joined(separator: " "))
                }
                engine.requestRemove(o)
            default:
                let map = DisplayMap.shared, old = showing(o.id)
                guard let key = c.screen else {
                    if let old {
                        if ShowLock.shared.holds && c.confirmed != true { return ask("lock") }
                        map.set(source: nil, for: old)
                    }
                    return reply(nil, nil)
                }
                guard let s = screens.first(where: { MonitorIdentity.of($0).key == key }) else { return reply(nil, CueDispatch.gone) }
                if c.confirmed != true {
                    if ShowLock.shared.holds && old != nil { return ask("lock") }
                    if let now = map.assignment(for: s), SwitchSafety.asksDelaySource, now.on, engine.leavesDelay(now.source, .input(o.id)) {
                        return ask("delay", map.displayName(s))
                    }
                }
                if let old { map.set(source: nil, for: old) }
                map.set(source: .input(o.id), for: s)
            }
            reply(nil, nil)
        case "option":
            let key = ["clickReadies": VideoCueEngine.clickReadiesKey, "monitorBar": VideoCueEngine.monitorBarKey,
                       "inbox": VideoCueInbox.enabledKey][c.value ?? ""]
            guard let key, let on = c.on else { return reply(nil, CueDispatch.invalid) }
            UserDefaults.standard.set(on, forKey: key); reply(nil, nil)
        case "listSave", "listPackage": save(name, c, p, home, reply)
        case "listLoad": load(c, p, home, reply)
        case "relink":
            guard let folder = c.path else { return reply(nil, "file refused") }
            onDisk(reply, start: { Set(p.allLists.flatMap { $0.cues.map(\.path) }) }, work: { paths -> ([String], Set<String>)? in
                guard CueFiles.allowed(folder, home: home) else { return nil }
                return (VideoCueList.files(in: URL(fileURLWithPath: folder)).filter { CueFiles.allowed($0, home: home) },
                        paths.filter { !FileManager.default.fileExists(atPath: $0) })
            }, apply: { got in
                guard let (files, gone) = got else { return reply(nil, "file refused") }
                let (found, missing) = p.relink(using: files, gone: gone)
                let text = Lf("미디어 %@개를 다시 연결했습니다.", "\(found)")
                    + (missing > 0 ? "\n" + Lf("아직 찾지 못한 파일: %@개", "\(missing)") : "")
                reply(Data(text.utf8), nil)
            })
        default: reply(nil, CueDispatch.invalid)
        }
    }

    /// Received files wait in the same line (MacCueFiles).
    static let disk = CueDiskLine()
    private func onDisk<I, O>(_ reply: @escaping (Data?, String?) -> Void, still: @escaping () -> Bool = { true }, start: @escaping () -> I,
                              work: @escaping (I) -> O, apply: @escaping (O) -> Void) {
        if !Self.disk.add(still: still, start: start, work: work, apply: apply, changed: { reply(nil, CueDispatch.listChanged) }) {
            reply(nil, MacLink.text(.busy))
        }
    }
    /// Commands for the same picture: only the newest counts, also when an older one is still at the disk.
    private var turns: [String: Int] = [:]
    private func turn(_ key: String) -> () -> Bool {
        let n = turns[key, default: 0] + 1
        turns[key] = n
        return { [weak self] in self?.turns[key] == n }
    }

    private func addFiles(_ c: CueCommand, _ p: VideoCueEngine, _ home: String, _ reply: @escaping (Data?, String?) -> Void) {
        let asked = c.paths ?? [], tab = p.shownTab
        guard !asked.isEmpty, asked.count <= 500 else { return reply(nil, "file refused") }
        let still = {
            guard p.shownTab == tab else { return false }
            let at = [c.before, c.after].compactMap { $0 }
            return at.allSatisfy { id in p.list.cues.contains { $0.id == id } } && (c.group == nil || p.list.groups?.contains { $0.id == c.group } == true)
        }
        onDisk(reply, still: still, start: {}, work: { () -> [String] in
            guard asked.allSatisfy({ CueFiles.allowed($0, home: home) }) else { return [] }
            return asked.flatMap { VideoCuePlayerWindow.media(in: URL(fileURLWithPath: $0)) }
                .filter { CueFiles.file($0, .media, home: home) != nil && FileManager.default.fileExists(atPath: $0) }
        }, apply: { paths in
            guard !paths.isEmpty, p.list.cues.count + paths.count <= 5000 else { return reply(nil, "file refused") }
            if let a = c.after { p.insert(paths: paths, after: a) } else { p.insert(paths: paths, before: c.before, group: c.group) }
            reply(nil, nil)
        })
    }

    private func frame(_ c: CueCommand, _ p: VideoCueEngine, _ home: String, _ reply: @escaping (Data?, String?) -> Void) {
        guard let id = c.id, p.outputs.contains(where: { $0.id == id }) else { return reply(nil, CueDispatch.gone) }
        let was = p.list.frame(for: id), old = was?.path, latest = turn("\(c.p) \(id)"), tabs = Set(p.tabIDs)
        let path: String, chosen = c.value == "choose"
        switch c.value {
        case "none": p.list.setFrame(nil, for: id); return reply(nil, nil)
        case "fill": if let old { p.list.setFrame(CueFrame(path: old), for: id) }; return reply(nil, nil)
        case "fit": guard let old else { return reply(nil, nil) }; path = old
        case "choose": guard let f = c.path else { return reply(nil, "file refused") }; path = f
        default: return reply(nil, CueDispatch.invalid)
        }
        let still = { latest() && p.list.frame(for: id) == was && p.outputs.contains { $0.id == id } && !tabs.isDisjoint(with: p.tabIDs) }
        onDisk(reply, still: still, start: {}, work: { () -> CueFrame? in
            chosen && CueFiles.file(path, .image, home: home) == nil ? nil : CueFrame.detect(path)
        }, apply: { f in
            guard let f else { return reply(nil, "file refused") }
            p.list.setFrame(f, for: id); reply(nil, nil)
        })
    }

    private func save(_ name: String, _ c: CueCommand, _ p: VideoCueEngine, _ home: String, _ reply: @escaping (Data?, String?) -> Void) {
        guard let i = c.i, p.lists.indices.contains(i), c.value == nil || p.listName(i) == c.value else { return reply(nil, CueDispatch.listChanged) }
        guard let folder = c.path, let n = CueWire.text(c.name),
              !n.contains("/"), !n.contains(":"), !n.hasPrefix(".") else { return reply(nil, "file refused") }
        let package = name == "listPackage", confirmed = c.confirmed == true, tab = p.tabIDs[i]
        let target = (folder as NSString).appendingPathComponent(package ? n : n + "." + VideoCueList.fileExtension)
        // the list as it is when its turn comes: files added just before are in it. Gone meanwhile: nil.
        onDisk(reply, start: { () -> VideoCueList? in
            guard let i = p.tabIDs.firstIndex(of: tab), p.allLists.indices.contains(i) else { return nil }
            var list = p.allLists[i]
            if (list.name ?? "").isEmpty { list.name = p.listName(i) }
            return list
        }, work: { list -> (Data?, String?) in
            guard let list else { return (nil, CueDispatch.listChanged) }
            guard CueFiles.allowed(folder, home: home), CueFiles.allowed(target, home: home) else { return (nil, "file refused") }
            let url = URL(fileURLWithPath: target)
            do {
                if let q = CueWire.replaces(target, package: package, confirmed: confirmed) { return (nil, q) }
                if package {
                    let missing = try VideoCueEngine.package(list, name: n, into: url)
                    let text = L("패키지를 만들었습니다.") + (missing > 0 ? "\n" + Lf("찾지 못해 빠진 미디어 파일: %@개", "\(missing)") : "")
                    return (Data(text.utf8), nil)
                }
                let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                try enc.encode(list.forFile).write(to: url)
                return (nil, nil)
            } catch VideoCueList.PackageError.holdsMedia {
                return (nil, L("이 폴더에 목록의 미디어가 있습니다. 다른 이름이나 위치를 고르세요."))
            } catch VideoCueList.PackageError.notPackage {
                return (nil, L("이 폴더에는 패키지가 아닌 파일이 있어 바꾸지 않았습니다. 다른 이름이나 위치를 고르세요."))
            } catch { return (nil, error.localizedDescription) }
        }, apply: { reply($0.0, $0.1) })
    }

    private func load(_ c: CueCommand, _ p: VideoCueEngine, _ home: String, _ reply: @escaping (Data?, String?) -> Void) {
        guard let path = c.path else { return reply(nil, "file refused") }
        let url = URL(fileURLWithPath: path)
        let tabs = Set(p.tabIDs)        // another project meanwhile: not into that one
        onDisk(reply, still: { !tabs.isDisjoint(with: p.tabIDs) }, start: {}, work: { () -> ((VideoCueList, Int)?, String?) in
            guard CueFiles.file(path, .list, home: home) != nil else { return (nil, "file refused") }
            guard let (l, missing) = try? VideoCueEngine.readList(from: url) else { return (nil, L("큐 목록 파일이 아닙니다.")) }
            // the media in the list pass the same check as added files
            let inside = l.cues.map(\.path) + [l.background?.path ?? ""] + (l.frames ?? [:]).values.map(\.path)
            guard inside.allSatisfy({ RemotePaths.allowed($0, home: home) }) else { return (nil, "file refused") }
            return ((l, missing), nil)
        }, apply: { got in
            guard let (l, missing) = got.0, p.lists.count < 200 else { return reply(nil, got.1 ?? "file refused") }
            p.addLoadedList(l, from: url)
            reply(missing > 0 ? Data(Lf("미디어 파일 %@개를 이 맥에서 찾지 못했습니다.", "\(missing)").utf8) : nil, nil)
        })
    }

    // MARK: Thumbnails (≤ 320 px JPEG, a few at a time, never on main)

    private var thumbs: [String: Data] = [:]
    private var making = 0

    private func thumb(_ c: CueCommand, _ p: VideoCueEngine, _ reply: @escaping (Data?, String?) -> Void) {
        guard let cue = p.allLists.lazy.flatMap(\.cues).first(where: { $0.id == c.id }) else { return reply(nil, CueDispatch.gone) }
        let at = c.seconds.flatMap { $0.isFinite && $0 >= 0 && $0 <= 1_000_000 && cue.kind == .video ? ($0 * 10).rounded() / 10 : nil }
        let key = cue.path + (at.map { "@\($0)" } ?? "")
        if let d = thumbs[key] { return reply(d, nil) }
        guard making < 3 else { return reply(nil, "busy") }
        making += 1
        let url = URL(fileURLWithPath: cue.path)
        let done: (CGImage?) -> Void = { [weak self] img in
            let jpg = img.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.6]) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.making -= 1
                    if let jpg { if self.thumbs.count >= 300 { self.thumbs.removeAll() }; self.thumbs[key] = jpg }
                    reply(jpg, jpg == nil ? "no picture" : nil)
                }
            }
        }
        if let at {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 320, height: 320)
            gen.generateCGImageAsynchronously(for: CMTime(seconds: at, preferredTimescale: 600)) { img, _, _ in
                withExtendedLifetime(gen) { done(img) }
            }
        } else {
            let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 160, height: 90), scale: 2, representationTypes: .thumbnail)
            QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { rep, _ in done(rep?.cgImage) }
        }
    }
}

/// The sub Mac's copy of the main Mac's Video Cue: what the window shows while it operates the main Mac.
@MainActor final class RemoteCue: ObservableObject, MacToolMirror {
    static let shared = RemoteCue()

    @Published private(set) var numbers: [Int] = []
    @Published private(set) var screens: [CueRemoteState.Screen] = []
    @Published private(set) var size = CGSize(width: 1920, height: 1080)
    @Published private(set) var clickReadies = false
    @Published private(set) var monitorBar = false
    @Published private(set) var inbox = false
    /// The last answer that was not "done".
    @Published var message = ""
    @Published var browser: CueBrowse? = nil
    private(set) var players: [Int: RemoteCuePlayer] = [:]
    private var owner = 0          // goes up with another main Mac

    func player(_ n: Int) -> RemoteCuePlayer {
        if let p = players[n] { return p }
        let p = RemoteCuePlayer(number: n)
        p.send = { [weak self] name, c, done in MainActor.assumeIsolated { self?.send(name, c, done: done) } }
        players[n] = p
        return p
    }

    func send(_ name: String, _ c: CueCommand, done: @escaping () -> Void = {}, result: @escaping (Data?) -> Void = { _ in }) {
        MacLink.shared.ask(.videoCue, name, c) { [weak self] data, error in
            MainActor.assumeIsolated {
                done()
                guard let self else { return }
                guard let error else { self.message = ""; return result(data) }
                guard let q = CueWire.parseQuestion(error) else { self.message = Self.text(error); return }
                var again = c
                again.confirmed = true
                let asked = self.owner
                self.confirm(q.kind, q.detail) { [weak self] in
                    if let self, self.owner == asked { self.send(name, again, result: result) }      // never a yes for another main Mac
                }
            }
        }
    }

    private static func text(_ error: String) -> String {
        switch error {
        case CueDispatch.gone: return L("메인 맥에서 그 항목이 바뀌었습니다. 다시 고르세요.")
        case CueDispatch.listChanged: return L("메인 맥에서 큐 목록이 바뀌었습니다. 다시 하세요.")
        case "file refused": return L("메인 맥에서 열 수 없는 파일입니다. 동영상·사진·음악·데스크탑·다운로드 폴더나 외장 디스크의 파일만 됩니다.")
        default: return error
        }
    }

    /// The same question the click asks on the main Mac.
    private func confirm(_ kind: String, _ detail: String, _ go: @escaping () -> Void) {
        let parts = detail.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let first = parts.first ?? "", rest = parts.count > 1 ? parts[1] : ""
        switch kind {
        case "lock": ShowLock.shared.ask(L("Video Cue 조작"), go)
        case "list": LossConfirm.ask(Lf("큐 목록 '%@'을(를) 삭제할까요?", rest), Lf("큐 %@개가 지워지고 되돌릴 수 없습니다.", first), L("삭제"), go: go)
        case "output": LossConfirm.ask(Lf("입력 '%@'을(를) 닫을까요?", first),
                                       (rest.isEmpty ? "" : rest + "\n") + L("닫은 입력은 위쪽 Undo로 되돌릴 수 있습니다."), L("닫기"), go: go)
        case "delay": LossConfirm.ask(Lf("'%@'의 딜레이 화면을 바꿀까요?", first),
                                      L("지금 딜레이가 나가고 있습니다. 고른 소스에는 딜레이가 없어서 라이브 화면이 바로 나갈 수 있습니다."), L("그래도 바꾸기"), go: go)
        case "package": LossConfirm.ask(Lf("메인 맥의 패키지 '%@'을(를) 바꿀까요?", first), L("있던 폴더는 메인 맥의 휴지통으로 갑니다."), L("바꾸기"), go: go)
        case "overwrite": LossConfirm.ask(Lf("메인 맥의 '%@'을(를) 덮어쓸까요?", first), L("있던 파일은 되돌릴 수 없습니다."), L("덮어쓰기"), go: go)
        default: break
        }
    }

    func macApply(state: Data) {
        guard let s = try? JSONDecoder().decode(CueRemoteState.self, from: state) else { return }
        for w in s.players { player(w.number).apply(w) }
        let n = s.players.map(\.number)
        if numbers != n { numbers = n }
        screens = s.screens
        size = CGSize(width: max(16, s.width), height: max(16, s.height))
        clickReadies = s.clickReadies; monitorBar = s.monitorBar; inbox = s.inbox
        objectWillChange.send()          // player titles on the tabs
    }

    func macApply(fast: Data) {
        guard let f = try? JSONDecoder().decode(CueRemoteFast.self, from: fast) else { return }
        for p in f.players { players[p.number]?.apply(p) }
    }

    func macLink(up: Bool) {
        if up { message = "" }
        asked.removeAll(); waiting.removeAll(); busy = 0
        objectWillChange.send()
    }
    func macReset() {
        owner += 1
        numbers = []; players = [:]; screens = []; size = CGSize(width: 1920, height: 1080)
        clickReadies = false; monitorBar = false; inbox = false
        message = ""; browser = nil
        images = [:]; asked = []; waiting = []; busy = 0
    }

    /// A file of this Mac dropped on player n's list (MacCueFiles).
    var sendFileToMain: (URL, Int) -> Void = { _, _ in }

    // MARK: Thumbnails: two at a time, kept in memory

    private var images: [String: NSImage] = [:]
    private var asked = Set<String>()
    private var waiting: [(key: String, command: CueCommand)] = []
    private var busy = 0

    /// `at`: a moment of the file (nil = its thumbnail). Never blocks: nil until it arrived.
    func image(_ player: Int, _ id: UUID, at: Double? = nil) -> NSImage? {
        let sec = at.map { ($0 * 2).rounded() / 2 }
        let key = id.uuidString + (sec.map { "@\($0)" } ?? "")
        if let img = images[key] { return img }
        if MacLink.shared.live(.videoCue), asked.insert(key).inserted {
            waiting.append((key, CueCommand(p: player, id: id, seconds: sec)))
            // a dragged timeline: only the newest moments are still wanted
            while waiting.count > 200 { asked.remove(waiting.removeFirst().key) }
            DispatchQueue.main.async { [weak self] in self?.pump() }
        }
        return nil
    }

    private func pump() {
        while busy < 2, !waiting.isEmpty {
            // newest first: what was just scrolled to or scrubbed
            let w = waiting.removeLast()
            busy += 1
            MacLink.shared.ask(.videoCue, "thumb", w.command) { [weak self] data, error in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.busy = max(0, self.busy - 1)
                    if let data, data.count <= 2_000_000, let img = NSImage(data: data) {
                        if self.images.count >= 500 { self.images.removeAll(); self.asked.removeAll() }
                        self.images[w.key] = img
                        self.objectWillChange.send()
                    } else if error == "busy" {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.asked.remove(w.key); self.objectWillChange.send() }
                    }
                    self.pump()
                }
            }
        }
    }
}

/// One question for the main Mac's file browser.
struct CueBrowse: Identifiable {
    let id = UUID()
    var player: Int
    var title: String
    var kind: CueFiles.Kind
    var multiple = false
    /// nil = choose files; else the name of the thing to make in the chosen folder.
    var saveName: String? = nil
    var done: (_ paths: [String], _ name: String) -> Void
}
