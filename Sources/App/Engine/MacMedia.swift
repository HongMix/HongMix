import AppKit
import Combine
import Foundation
import SystemConfiguration

// 3.0.8 Mac link: pictures and clips between the two Macs. What is sent when: MacMediaLogic.swift. The outputs are outside the
// project (SwitcherEngine.remoteOutputs; idea and first version: Satellite.swift of PR #162 by otiumvisuals), never saved, and
// listed in Statistics. Without a link nothing here runs.

/// This Mac's own choices (UserDefaults "macMedia"), never the other Mac's settings.
struct MacMediaPrefs: Codable, Equatable {
    var client = UUID()
    // sub Mac
    var cameras: [UUID] = []
    var made: [String] = []             // inputs that appeared for these cameras
    var places: [String: MacPlace]?     // and which ones
    var madeIn: String?                 // … in this project
    var names: [String: String]?        // main Mac: under which name each camera goes out
    var namesOf = ""                    // … and when this Mac was called this
    var via = MacViaChoice.auto
    var quality = MacMediaQuality.normal
    var sendBack = false
    var sdi = false                     // the decks go by an SDI cable: nothing is sent over the network
    // main Mac
    var mainFolder = ""                 // the shared folder, when it has another path here
    var toCue = false

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        client = (try? c.decode(UUID.self, forKey: .client)) ?? UUID()
        cameras = (try? c.decode([UUID].self, forKey: .cameras)) ?? []; made = (try? c.decode([String].self, forKey: .made)) ?? []
        places = try? c.decode([String: MacPlace].self, forKey: .places); madeIn = try? c.decode(String.self, forKey: .madeIn)
        names = try? c.decode([String: String].self, forKey: .names); namesOf = (try? c.decode(String.self, forKey: .namesOf)) ?? ""
        via = (try? c.decode(MacViaChoice.self, forKey: .via)) ?? .auto; quality = (try? c.decode(MacMediaQuality.self, forKey: .quality)) ?? .normal
        sendBack = (try? c.decode(Bool.self, forKey: .sendBack)) ?? false; sdi = (try? c.decode(Bool.self, forKey: .sdi)) ?? false
        mainFolder = (try? c.decode(String.self, forKey: .mainFolder)) ?? ""
        toCue = (try? c.decode(Bool.self, forKey: .toCue)) ?? false
    }
}

@MainActor final class MacMedia: ObservableObject {
    static let shared = MacMedia()
    @Published var prefs: MacMediaPrefs {
        didSet { if prefs != oldValue { if let d = try? JSONEncoder().encode(prefs) { UserDefaults.standard.set(d, forKey: Self.key) }; sub.prefsChanged(oldValue) } }
    }
    private static let key = "macMedia"
    let host = MacMediaHost(), sub = MacMediaSub()
    private(set) weak var engine: SwitcherEngine?
    private(set) var caps: MacMediaCaps?
    private var asking = false
    /// The speed of the connection between the two Macs, if the link says which one it uses.
    @Published private(set) var linkMegabits: Double?

    private init() {
        prefs = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(MacMediaPrefs.self, from: $0) } ?? MacMediaPrefs()
    }

    /// At launch. Only signs up with the link.
    static func start(_ e: SwitcherEngine) {
        let m = shared
        m.engine = e
        MacLink.shared.add(host: m.host, for: .media)
        MacLink.shared.add(mirror: m.sub, for: .media)
        MacLink.shared.setRemote(.media, true)          // its state comes whenever a main Mac is connected
        m.host.join()
        ReplayMacHooks.setupChanged = { _ in m.sub.refresh() }
        ReplayMacHooks.mainTime = { MacLink.shared.mainTime(for: $0) }          // IN/OUT pressed on the sub Mac
        MacLink.shared.onInterface = { m.setLink(interface: $0) }
        MacCueFiles.join()
    }

    /// The link tells which network connection it uses ("en0"), nil = none.
    func setLink(interface: String?) {
        guard let interface else { linkMegabits = nil; return }
        DispatchQueue.global(qos: .utility).async {
            let v = MacLinkSpeed.megabits(interface: interface)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.linkMegabits = v } }
        }
    }

    /// Loading the NDI and OMT libraries takes a moment: not on the main thread, and only once a Mac is connected.
    func needCaps(_ then: @escaping () -> Void) {
        guard caps == nil else { return then() }
        guard !asking else { return }
        asking = true
        DispatchQueue.global(qos: .userInitiated).async {
            let c = MacMediaCaps(omtIn: mc_omt_available() != 0, omtOut: mc_omt_send_available() != 0 && MacMediaNames.fitsOMT(host: Self.hostName), ndi: mc_ndi_available() != 0)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.caps = c; self.asking = false; then() } }
        }
    }

    /// The link's file sending.
    static var files: MacFileSending? { (MacLink.shared as AnyObject) as? MacFileSending }
    static let name: String = MacMediaNames.net((SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "", or: "HongMix")
    static var hostName: String { MacMediaNames.thisHost }
}

// MARK: - Sending and finding

/// Keeps exactly the wanted pictures going out.
@MainActor final class MacSender {
    private var running: [String: (stream: MacStream, out: OutputChannel)] = [:]
    private var retry: [String: Double] = [:]
    private(set) var failed: [String: String] = [:]
    var streams: [MacStream] { running.values.map(\.stream).sorted { $0.name < $1.name } }
    func output(_ s: MacStream) -> OutputChannel? { running[Self.slot(s)]?.out }
    private static func slot(_ s: MacStream) -> String { s.key + "|" + s.via.rawValue }

    /// `source`: the picture and its sound (nil inside = silent); nil = there is none now.
    func apply(_ want: [MacStream], _ e: SwitcherEngine, source: (MacStream) -> (BusSource, UUID?)?) {
        let now = ProcessInfo.processInfo.systemUptime
        // another project: the same picture comes from another input now
        for (k, r) in running where !want.contains(r.stream) || !r.out.running || source(r.stream)?.0 != r.out.config.source || !Self.fits(r.stream, r.out.config, e.format) {
            e.removeRemoteOutput(r.out)
            running[k] = nil
        }
        failed = failed.filter { f in want.contains { $0.key == f.key } }
        for s in want where running[Self.slot(s)] == nil && now >= retry[Self.slot(s)] ?? 0 {
            guard let (src, sound) = source(s) else { continue }
            var c = OutputConfig.defaultConfig(kind: s.via == .omt ? .omt : .ndi)
            c.name = L("맥 연결") + " · " + s.name
            c.netName = s.name
            c.omtQuality = s.quality.omt
            c.source = src
            if s.key == MacStream.picture, e.format.height > 1080 {      // one look at many pictures: 1080 lines are enough
                c.customFormat = true
                c.fmtHeight = 1080; c.fmtWidth = max(16, Int((1080.0 * Double(e.format.width) / Double(e.format.height)).rounded()) & ~1)
            }
            if s.cuePlayer != nil {
                let f = MacStream.cueFormat(width: e.format.width, height: e.format.height, num: e.format.fpsNum, den: e.format.fpsDen)
                c.customFormat = true; c.fmtInterlaced = false
                c.fmtWidth = f.width; c.fmtHeight = f.height; c.fmtNum = f.num; c.fmtDen = f.den
            }
            let o = e.addRemoteOutput(c, ownSound: .some(sound), macLink: true)
            o.onlyLook = s.cuePlayer != nil
            if let why = e.startOutput(o) {
                e.removeRemoteOutput(o)
                failed[s.key] = why; retry[Self.slot(s)] = now + 5
            } else { running[Self.slot(s)] = (s, o); failed[s.key] = nil; retry[Self.slot(s)] = nil }
        }
    }
    /// Another project format: the Video Cue picture needs another size.
    private static func fits(_ s: MacStream, _ c: OutputConfig, _ f: VideoFormat) -> Bool {
        s.cuePlayer == nil || MacStream.cueFormat(width: f.width, height: f.height, num: f.fpsNum, den: f.fpsDen) == (c.fmtWidth, c.fmtHeight, c.fmtNum, c.fmtDen)
    }
    func stopAll(_ e: SwitcherEngine?) {
        for r in running.values { if let e { e.removeRemoteOutput(r.out) } else { r.out.stop() } }
        running = [:]; failed = [:]; retry = [:]
    }
}

/// Finds "MACHINE (name)" on the network, off the main thread, and adds the input once.
@MainActor final class MacInputs {
    var book = MacInputBook()
    private var looking: Set<String> = []
    /// Which input receives a picture: known also when that Mac, or its name, was renamed.
    var places: [String: MacPlace] = [:]

    private static func silent(_ i: InputSource) -> Bool { !i.hadSignal || i.signalLost }
    private static func mayChange(_ i: InputSource, _ e: SwitcherEngine) -> Bool { silent(i) || !e.goesOut(i.id) }
    static func source(_ i: InputSource) -> String { i.config.kind == .omt ? i.config.omtSource : (i.config.kind == .ndi ? i.config.ndiSource : "") }

    nonisolated static func find(_ via: MacVia, name: String, host: String, done: @escaping @MainActor (String?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let all: [String]
            if via == .omt { all = OMTInput.sources() } else {
                var buf = [CChar](repeating: 0, count: 16384)
                _ = mc_ndi_list_sources(&buf, Int32(buf.count), 1500)
                all = String(cString: buf).split(separator: "\n").map(String.init)
            }
            let hit = MacMediaNames.source(all, name: name, host: host)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(hit) } }
        }
    }

    static func config(_ via: MacVia, name: String, source: String) -> InputConfig {
        var c = InputConfig(kind: via == .omt ? .omt : .ndi, name: name)
        if via == .omt { c.omtSource = source } else { c.ndiSource = source }
        return c
    }

    /// An ordinary input named `input` that receives `s`. Never on Program or Preview by itself. `still`: it is wanted when it was found.
    /// `again`: the operator asked for it, also when it was deleted before.
    func ensure(_ s: MacStream, input: String, host: String, _ e: SwitcherEngine, again: Bool = false, still: @escaping () -> Bool, added: @escaping () -> Void = {}) {
        if again { book.forget(s.key) }
        if let at = MacPlace.find(s.key, name: s.name, places: places, inputs: e.inputs.map { ($0.id, Self.source($0)) }), let i = e.inputs.first(where: { $0.id == at.id }) {
            _ = book.wants(s, sources: ["(\(s.name))"])
            places[s.key] = places[s.key].flatMap { $0.input == i.id ? $0.now(Self.source(i)) : nil } ?? MacPlace(input: i.id, source: Self.source(i))
            // A picture under a name that is no longer this one's is another camera: corrected at once, also on air.
            let other = at.mine && !MacMediaNames.isSource(Self.source(i), of: s.name)
            // It comes the other way now (OMT was installed). On air a picture that still runs is left alone; without a signal it is
            // changed there too: the old way sends nothing any more, so waiting would leave it dead for the whole show.
            // Silent the same way: the other Mac has another name now (macOS adds "-2" by itself when a name is taken), so look again.
            guard other || i.config.kind != (s.via == .omt ? .omt : .ndi) || Self.silent(i), other || Self.mayChange(i, e), !looking.contains(s.key) else { return }
            looking.insert(s.key)
            let id = i.id
            Self.find(s.via, name: s.name, host: host) { [weak self, weak e] src in
                self?.looking.remove(s.key)
                guard let self, let src, let e, let i = e.inputs.first(where: { $0.id == id }), still(), other || Self.mayChange(i, e), Self.source(i) == self.places[s.key]?.source, src != Self.source(i) || i.config.kind != (s.via == .omt ? .omt : .ndi) else { return }
                var c = i.currentConfig()
                c.kind = s.via == .omt ? .omt : .ndi
                if s.via == .omt { c.omtSource = src; c.ndiSource = "" } else { c.ndiSource = src; c.omtSource = "" }
                e.replaceInput(i, with: c)
                self.places[s.key] = self.places[s.key]?.now(src)
            }
            return
        }
        guard book.wants(s, sources: []), looking.insert(s.key).inserted else { return }
        Self.find(s.via, name: s.name, host: host) { [weak self, weak e] src in
            guard let self else { return }
            self.looking.remove(s.key)
            guard let src, let e, still(), self.book.wants(s, sources: e.inputs.map(Self.source)) else { return }
            e.addInput(Self.config(s.via, name: input, source: src), takesBus: false)
            self.book.added(s)
            if let i = e.inputs.last(where: { Self.source($0) == src }) { self.places[s.key] = MacPlace(input: i.id, source: src) }
            added()
        }
    }
}

enum MacClipText {
    static func title(_ c: MacClip) -> String { c.name.isEmpty ? Lf("클립 %@", "\(c.number)") : c.name }
    static func why(_ w: MacClip.Why, _ note: String) -> String {
        switch w {
        case .footage: return L("녹화분이 지워졌습니다")
        case .make: return L("파일을 만들지 못했습니다")
        case .space: return L("디스크 공간이 부족합니다")
        case .folder: return L("폴더에 저장하지 못했습니다")
        case .send, .refused: return note.isEmpty ? L("보내지 못했습니다") : note
        case .gone: return L("보내던 맥에 더는 없습니다")
        }
    }
}

// MARK: - Main Mac

@MainActor final class MacMediaHost: ObservableObject, MacToolHost {
    @Published private(set) var state = MacMediaState()
    @Published private(set) var shelf = MacClipShelf() { didSet { if shelf != oldValue { showClips() } } }
    /// Sub Macs that are here: id, name, ticked cameras.
    @Published private(set) var clients: [MacMediaBook.Client] = []

    private var book = MacMediaBook(), sender = MacSender(), inputs = MacInputs()
    private var timer: Timer?, expected: [String: UUID] = [:], roots: [UUID: String] = [:], looks = MacClipLooks(), remade: Set<UUID> = []
    private var deckKeys: Set<String> = [], project = 0, restored = false
    private let disk = DispatchQueue(label: "macmedia.host", qos: .utility), share = MacShareWorker()
    private var media: MacMedia { .shared }
    private static var now: Double { ProcessInfo.processInfo.systemUptime }
    static var clipFolder: String { ("~/Movies/HongMix/Sub Replay" as NSString).expandingTildeInPath }

    func macState() -> any Codable & Sendable { state }

    func macCommand(_ name: String, _ body: Data, reply: @escaping (Data?, String?) -> Void) {
        let bad = L("메인 맥이 이 요청을 이해하지 못했습니다")
        switch name {
        case "here":
            guard let h = MacMediaHere.read(body) else { return reply(nil, bad) }
            guard book.hear(h, now: Self.now) else { return reply(nil, L("연결된 서브 맥이 너무 많습니다")) }
            run()
            reply(nil, nil)
        case "clip":
            guard let n = MacClip.read(body) else { return reply(nil, bad) }
            guard let c = book.clients[n.client] else { return reply(nil, bad) }
            shelf.take(n.clip, client: n.client, mac: c.here.name)
            if n.clip.step == .done { look(n.clip.id) }
            fill()
            guard n.clip.step == .sending, !n.clip.shared, n.clip.progress == 0 else { return reply(nil, nil) }
            room(n.clip, reply)
        case "clips":
            guard body.count < 64_000, let n = try? JSONDecoder().decode(MacClipIDs.self, from: body) else { return reply(nil, bad) }
            shelf.onlyComing(Set(n.clips), client: n.client)
            reply(nil, nil)
        case "folder":
            guard body.count < 8000, let f = try? JSONDecoder().decode(MacFolderAsk.self, from: body), book.clients[f.client] != nil else { return reply(nil, bad) }
            findFolder(f, reply)
        default: reply(nil, bad)
        }
    }

    /// Something changed, or a second went by.
    private func run() {
        if timer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        media.needCaps { [weak self] in self?.apply() }
    }
    private func tick() {
        for g in book.expire(now: Self.now) { roots[g] = nil }
        for id in looks.ids { look(id) }
        apply()
        if book.isEmpty { timer?.invalidate(); timer = nil }
    }

    private func apply() {
        guard let e = media.engine, let caps = media.caps else { return }
        let back = book.returns(caps: caps)
        let own = e.inputs.filter { i in i.isLiveSource && !back.contains { MacMediaNames.isSource(MacInputs.source(i), of: $0.stream.name) } }
        let cameras = own.map { MacCamera(id: $0.id, number: e.number(of: $0), name: $0.name) }
        let used = Set(e.outputs.filter { $0.config.hasNetName }.map(\.config.sentName))
        let me = MacMedia.name + "|" + MacMedia.hostName
        if !restored { restored = true; if media.prefs.namesOf == me, let n = media.prefs.names { book.restore(n) } }
        let want = book.streams(mac: MacMedia.name, host: MacMedia.hostName, cameras: cameras, caps: caps, used: used,
                                cues: Set(e.inputs.compactMap { ($0 as? VideoCueInput)?.player.number }))
        let names = book.kept(cameras: cameras)
        if names != media.prefs.names ?? [:] || (media.prefs.namesOf != me && !names.isEmpty) { var p = media.prefs; p.names = names; p.namesOf = me; media.prefs = p }
        let asksPicture = want.contains { $0.key == MacStream.picture }
        if asksPicture, e.macMultiView == nil, let l = MultiViewLayoutKind(rawValue: "replay") { e.macMultiView = MultiViewConfig(name: "Replay", layout: l); ReplayEngine.shared.setPictureCode(true) }
        sender.apply(want, e) { s in
            if let id = s.cameraID { return (.input(id), id) }
            if let n = s.cuePlayer { return e.inputs.first { ($0 as? VideoCueInput)?.player.number == n }.map { (.input($0.id), nil) } }
            return e.macMultiView.map { (.multiviewID($0.id), nil) }
        }
        if !asksPicture, e.macMultiView != nil { e.macMultiView = nil; ReplayEngine.shared.setPictureCode(false) }
        // what comes back
        if project != e.projectGeneration { project = e.projectGeneration; inputs.book.newProject() }
        func key(_ b: (input: String, stream: MacStream, host: String, client: UUID)) -> String { b.client.uuidString + " " + b.stream.key }
        let now = Dictionary(back.map { (key($0), $0.client) }) { a, _ in a }
        inputs.book.sent(now, here: Set(book.clients.keys))
        deckKeys = Set(now.keys)
        for b in back {
            var s = b.stream
            s.key = key(b)
            inputs.ensure(s, input: b.input, host: b.host, e, still: { [weak self] in self?.deckKeys.contains(s.key) == true })
        }
        // shown
        var n = MacMediaState()
        n.airs = Set(now.filter { k, _ in inputs.places[k].map { e.goesOut($0.input) } == true }.values).sorted { $0.uuidString < $1.uuidString }
        n.name = MacMedia.name; n.host = MacMedia.hostName; n.caps = caps
        n.height = e.format.height; n.fps = e.format.fps
        n.cameras = cameras
        n.pictureProblem = asksPicture && e.macMultiView == nil
        base = n
        fill()
    }
    private var base = MacMediaState()
    /// Takes the newest of everything into what the sub Macs see.
    private func fill() {
        let live = Set(book.clients.keys)
        shelf.connected(live)
        var n = base
        n.sending = sender.streams; n.failed = sender.failed
        n.here = live.map(\.uuidString).sorted()
        for (id, c) in book.clients where !c.asked.isEmpty { n.asked[id.uuidString] = Dictionary(uniqueKeysWithValues: c.asked.map { ($0.key.uuidString, $0.value) }) }
        n.turn = book.turn
        n.have = shelf.have().sorted { $0.uuidString < $1.uuidString }
        n.again = Dictionary(uniqueKeysWithValues: shelf.again.map { ($0.key.uuidString, $0.value) })
        if n != state { state = n }
        let c = book.clients.values.sorted { $0.here.client.uuidString < $1.here.client.uuidString }
        if c.map(\.here) != clients.map(\.here) || c.map(\.asked) != clients.map(\.asked) { clients = c }
    }

    /// Ticked or unticked here. Unticked: it stops at once.
    func set(camera: UUID, for client: UUID, _ on: Bool) { book.ask(camera, client, on); apply() }
    func receivers(_ s: MacStream) -> OutputChannel? { sender.output(s) }

    // MARK: clips

    func join() {
        ReplayExtraClips.shared.act = { [weak self] id, what in self?.act(id, what) }
        MacMedia.files?.takeFiles(MacClip.tag, folder: { [weak self] name, bytes, from in
            // only a clip that was announced; `room` made the folder
            guard let self, let id = self.shelf.coming(file: name, bytes: bytes), let day = self.shelf[id]?.wanted?.day else { return nil }
            self.expected[from] = id
            return URL(fileURLWithPath: Self.clipFolder + "/" + day)
        }, got: { [weak self] u, from in
            if let self, let id = self.expected.removeValue(forKey: from) { self.arrived(id, u.path) }
        })
    }
    /// Before a file comes: its folder, and what recording needs stays free. An answer = why not.
    private func room(_ c: MacClip, _ reply: @escaping (Data?, String?) -> Void) {
        let folder = Self.clipFolder + "/" + c.day
        disk.async {
            let made = (try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)) != nil
            let free = made ? RecordDisk.freeBytes(folder) : nil
            let why: MacClip.Why? = !made ? .folder : (free.map { $0 < c.bytes + OutputConfig.recordDiskReserve } == true ? .space : nil)
            DispatchQueue.main.async { reply(why.flatMap { try? JSONEncoder().encode([$0]) }, nil) }
        }
    }
    private func arrived(_ id: UUID, _ path: String) {
        guard shelf[id]?.wanted != nil else { return }
        let old = shelf[id]?.path
        looks.done(id)
        shelf.arrived(id, path: path)
        AppLog.info("Mac link: clip \((path as NSString).lastPathComponent) arrived")
        // changed and sent again: a second cue would play both. The one that is there may be on air, so it stays.
        if media.prefs.toCue { if old == nil { cue(id) } else if let c = shelf[id]?.clip { media.engine?.lastMessage = Lf("고친 클립이 왔습니다: %@. Video Cue에는 고치기 전 클립이 있습니다", MacClipText.title(c)) } }
        fill()
    }

    /// The sub Mac says it is there: in the shared folder, or from before this Mac was started again.
    private func look(_ id: UUID) {
        guard let i = shelf[id], let c = i.wanted, c.step == .done, !c.file.isEmpty else { looks.done(id); return }
        let root = c.shared ? roots[i.client].map { $0 + "/" + MacShared.folder } : Self.clipFolder
        switch looks.next(id, free: !i.looking && !(c.shared && share.busy), folder: root != nil) {
        case .later: return
        case .giveUp:
            if i.path != nil {          // the earlier file stays
                shelf.set(id) { $0.next = nil }
                media.engine?.lastMessage = MacClipText.title(c) + ": " + MacClipText.why(c.shared ? .folder : .gone, "")
            } else if c.shared || !remade.insert(id).inserted { shelf.set(id) { $0.clip.step = .failed; $0.clip.why = c.shared ? .folder : .gone } } else { shelf.askAgain(id) }
            return
        case .look: break
        }
        guard let root else { return }
        let path = root + "/" + c.day + "/" + c.file, bytes = c.bytes
        shelf.set(id) { $0.looking = true }
        let work = {
            var s = stat()
            let there = stat(path, &s) == 0 && s.st_mode & S_IFMT == S_IFREG && Int64(s.st_size) == bytes
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.shelf.set(id) { $0.looking = false }
                guard there else { return }
                self.arrived(id, path)
                if c.shared { for n in self.looks.ids where !self.share.busy { self.look(n) } }      // many after a reconnect: not one a second
            } }
        }
        if c.shared { if !share.run(work) { shelf.set(id) { $0.looking = false } } } else { disk.async(execute: work) }
    }
    func again(_ id: UUID) { shelf.askAgain(id); looks.done(id); fill() }

    private func act(_ id: UUID, _ what: ReplayExtraClip.Action) {
        switch what {
        case .videoCue: cue(id)
        case .play(let deck):
            if let i = shelf[id] { _ = play(i, on: deck) }
        case .delete:
            let on = ReplayEngine.shared.decks(playing: id)
            if !on.isEmpty {
                media.engine?.lastMessage = Lf("덱 %@에 올라와 있는 클립이라 지우지 않았습니다. 덱을 LIVE로 돌린 뒤 지우세요", on.map { $0 == 0 ? "A" : "B" }.joined(separator: ", "))
                return
            }
            if let p = shelf[id]?.path, VideoCueEngine.players.contains(where: { $0.uses(path: p) }) {
                media.engine?.lastMessage = Lf("목록에서만 뺐습니다: %@. Video Cue가 쓰는 클립이라 파일은 남겼습니다", (p as NSString).lastPathComponent)
            } else if let p = shelf[id]?.path, p.hasPrefix(Self.clipFolder + "/") { disk.async { try? FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil) } }
            hide(id)
        }
    }
    /// API TestMacLink play:<n>,A|B : the n-th clip that arrived, on a deck of this Mac.
    func testPlay(_ arg: String) -> String {
        let p = arg.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }, got = shelf.items.filter { $0.path != nil }
        guard p.count == 2, let n = Int(p[0]), let deck = ["A", "B"].firstIndex(of: p[1]) else { return "play:number,A|B" }
        guard got.indices.contains(n - 1) else { return "\(got.count) clips arrived" }
        return play(got[n - 1], on: deck) ?? "ok"
    }
    private func play(_ i: MacClipShelf.Item, on deck: Int) -> String? {
        guard let p = i.path else { return nil }
        let c = i.clip
        return ReplayEngine.shared.playFile(ReplayDeckClip(id: c.id, name: c.name, mac: i.mac, number: c.number, camera: c.camera, inText: c.inText), path: p, on: deck)
    }
    /// Into Replay's CLIP BIN.
    private var pictures: [UUID: CGImage] = [:]
    private func showClips() {
        pictures = pictures.filter { shelf[$0.key] != nil }
        let bin = ReplayExtraClips.shared
        let rows = shelf.items.map { i -> ReplayExtraClip in
            let c = i.clip
            if pictures[c.id] == nil, let d = c.picture { pictures[c.id] = NSBitmapImageRep(data: d)?.cgImage }
            let f: ReplayExtraClip.File
            switch i.shown {
            case .announced: f = .coming(0)
            case .coming(let p): f = .coming(p)
            case .ready: f = .here(ByteCountFormatter.string(fromByteCount: c.bytes, countStyle: .file))
            case .lost: f = .broken(L("연결 끊김, 다시 연결되면 이어서 받음"))
            case .failed(let w): f = .broken(MacClipText.why(w, c.note))
            }
            return ReplayExtraClip(id: c.id, name: c.name, number: c.number, camera: c.camera, picture: pictures[c.id], inText: c.inText, outText: c.outText,
                                   seconds: c.seconds, made: Date(timeIntervalSince1970: c.at), file: f)
        }
        let name = shelf.items.last?.mac ?? ""
        if bin.rows != rows { bin.rows = rows }
        if bin.macName != name { bin.macName = name }
    }
    func hide(_ id: UUID) { shelf.hide(id); looks.done(id); fill() }

    /// To the end of the playlist "Replays" in Video Cue, like this Mac's own clips (Replay › Video Cue).
    func cue(_ id: UUID) {
        guard let i = shelf[id], let p = i.path else { return }
        let n = ReplayEngine.shared.settings.videoCuePlayer
        (VideoCueEngine.players.first { $0.number == n } ?? .shared).addClips([p], toList: "Replays", note: i.clip.name)
    }

    // MARK: shared folder

    private func findFolder(_ f: MacFolderAsk, _ reply: @escaping (Data?, String?) -> Void) {
        let mine = media.prefs.mainFolder
        var said = false
        func say(_ path: String?, _ why: String?) {
            guard !said else { return }
            said = true
            if let path { roots[f.client] = path; reply(try? JSONEncoder().encode(path), nil) } else { reply(nil, why) }
        }
        let slow = L("메인 맥에서 공유 폴더가 응답하지 않습니다")
        guard share.run({
            let volumes = (try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? []
            let hit = MacShared.candidates(theirs: f.path, mine: mine, volumes: volumes).first { MacShared.sees(f.marker, in: $0) }
            DispatchQueue.main.async { MainActor.assumeIsolated { say(hit, L("메인 맥에는 이 폴더가 보이지 않습니다. 메인 맥에서도 같은 공유 폴더를 여세요")) } }
        }) else { return say(nil, slow) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { MainActor.assumeIsolated { say(nil, slow) } }
    }
}
