import Foundation
import AVFoundation
import QuartzCore
import os

/// The presenter's fragments: made from files or the running recording, kept in one folder, given to
/// TelePlayer (Program) and to the presenter's page.
@MainActor final class Telestrator: ObservableObject {
    static let shared = Telestrator()
    static let aiKey = "telestratorAI"
    /// Movies/HongMix/Telestrator, one folder per fragment and the list.
    nonisolated static let folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("HongMix/Telestrator")
    nonisolated static func files(_ id: UUID) -> TeleFiles { TeleFiles(dir: folder.appendingPathComponent(id.uuidString)) }
    private static var list: URL { folder.appendingPathComponent("fragments.json") }

    @Published private(set) var fragments: [TeleFragment] = [] { didSet { if loaded, fragments != oldValue { listed = false; save(); tell() } } }
    @Published private(set) var progress: [UUID: Double] = [:]       // AI frames being made
    @Published private(set) var held: UUID?                           // the clip whose encoding waits for the show
    @Published private(set) var connected = false
    @Published var locked = false { didSet { TelePlayer.shared.set(locked: locked); tell() } }
    @Published private(set) var message = ""
    @Published private(set) var size = ""                             // of all fragments on disk

    weak var engine: SwitcherEngine?
    @Published private(set) var loaded = false                       // the list has been read
    private var timer: Timer?
    private var socket: TeleSocket?
    private var lastStatus = "", listed = false, marked = false, greeting = false
    private var lastPage: String?
    private var recorded: (url: URL, at: Date)?, before: (url: URL, length: Double)?       // the running file and the one it was split from
    private var remade: Set<UUID> = []
    private var live: Set<UUID> = []                                 // cut from a recording that still runs
    private var making = false, smoothing = false
    private var dropped: (id: UUID, flag: OSAllocatedUnfairLock<Bool>)?      // the one being made: set when it is removed
    private var moments: Set<UUID> = [], lastMoment = -TeleMath.momentGap, refused = TeleMath.Refusal.soon
    private var model: AIInterpolator?
    private var encoding: UUID?
    private let gate = OSAllocatedUnfairLock(initialState: false)     // true: encoding waits
    /// What is being encoded here now, for the encoder load. Any thread.
    nonisolated static let job = OSAllocatedUnfairLock<EncodeLoad.Job?>(initialState: nil)
    private let io = DispatchQueue(label: "hongmix.telestrator.io", qos: .utility)

    func attach(_ e: SwitcherEngine) { engine = e; begin() }

    /// First use: reads the list and opens what is ready.
    func begin() {
        if let e = engine { TelePlayer.shared.set(format: e.format) }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in MainActor.assumeIsolated { Telestrator.shared.beat() } }
        let u = Self.list
        io.async {
            var l: [TeleFragment] = []
            if let d = try? Data(contentsOf: u) {
                do { l = try JSONDecoder().decode([TeleFragment].self, from: d) } catch {      // keep what we can't read
                    AppLog.error("Telestrator list unreadable, kept as fragments-old.json: \(error.localizedDescription)")
                    try? d.write(to: Self.folder.appendingPathComponent("fragments-old.json"))
                }
            }
            DispatchQueue.main.async { [l] in MainActor.assumeIsolated {
                self.loaded = true; self.listed = false
                self.fragments = l + self.fragments
                for f in l where f.ready { self.open(f) }
                self.save()
                self.next()
            } }
        }
    }

    private func save() {
        let l = fragments, u = Self.list
        io.async {
            do {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try JSONEncoder().encode(l).write(to: u, options: .atomic)
            } catch { AppLog.error("Telestrator list: \(error.localizedDescription)") }
        }
        measure()
    }

    private func measure() {
        io.async {
            let all = FileManager.default.enumerator(at: Self.folder, includingPropertiesForKeys: [.fileSizeKey])?.compactMap { ($0 as? URL).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } }
            let t = ByteCountFormatter.string(fromByteCount: Int64(all?.reduce(0, +) ?? 0), countStyle: .file)
            DispatchQueue.main.async { MainActor.assumeIsolated { if self.size != t { self.size = t } } }
        }
    }

    private func change(_ id: UUID, _ f: (inout TeleFragment) -> Void) { if let i = fragments.firstIndex(where: { $0.id == id }) { f(&fragments[i]) } }

    // MARK: fragments

    func add(_ file: URL, from: Double = 0, to: Double? = nil, name: String, growing: Bool = false) {
        begin()
        let f = TeleFragment(name: String(name.prefix(80)), source: file.path, start: from, end: to)
        if growing { live.insert(f.id) }
        fragments.append(f); next()
    }

    /// Names the presenter can give a saved moment with one tap.
    private static var labels: [String] { [L("하이라이트"), L("득점"), L("실수"), L("인터뷰"), L("기타")] }

    static func runningRecordings(_ engine: SwitcherEngine?) -> [(name: String, url: URL, output: OutputChannel)] {
        (engine?.outputs ?? []).filter { $0.config.kind == .record && $0.running && !$0.lastFile.isEmpty }
            .map { ($0.config.name, URL(fileURLWithPath: $0.lastFile), $0) }
    }

    /// The recording moments come from: the first one that can be read while it runs.
    private var recording: (name: String, url: URL, output: OutputChannel)? {
        let l = Self.runningRecordings(engine)
        return l.first { ClipMath.readable($0.url) } ?? l.first
    }

    /// "Save moment": the last seconds of the running recording, and a little of what follows.
    @discardableResult func moment(_ seconds: Double, name: String = "") -> String? {
        guard let rec = recording else { message = L("녹화가 실행 중이 아닙니다"); return "No recording running" }
        guard ClipMath.readable(rec.url) else {
            refused = .format; message = L("TS 녹화에서는 클립을 만들 수 없습니다. 녹화 형식을 MOV 또는 MP4로 바꾸세요."); return "MOV or MP4 only"
        }
        // the queue: one being made and one behind it
        let pending = fragments.filter { moments.contains($0.id) && !$0.ready && $0.error == nil }.count
        let r0 = Self.reserve, tick = CACurrentMediaTime()
        if let no = TeleMath.refusal(since: tick - lastMoment, pending: pending, free: DiskSpace.cachedFreeBytes(at: Self.folder.path), reserve: r0) {
            refused = no
            switch no {
            case .soon: message = L("순간 저장은 3초 간격으로 할 수 있습니다"); return "Wait 3 s between moments"
            case .queue: message = L("앞의 순간을 만드는 중입니다"); return "Still making the earlier moments"
            case .disk, .format: message = Lf("디스크 공간이 부족합니다 (%@ GB 필요)", "\(r0 / 1_000_000_000)"); return "Not enough disk space"
            }
        }
        lastMoment = tick
        message = ""
        // paused: up to where the pause began, nothing follows
        let now = ClipMath.fileTime(now: Date(), started: rec.output.currentFileBegan, pausedSince: rec.output.pausedSince)
        let r = TeleMath.moment(now: now, back: seconds, after: rec.output.pausedSince == nil ? 3 : 0)
        follow(rec)
        // the recording just went on in a new file: what came before is in the old one
        if now < seconds, let b = before {
            var p = TeleFragment(name: name.isEmpty ? TeleMath.clock(b.length) : String(name.prefix(80)), source: b.url.path, start: max(0, b.length - (min(120, seconds) - now)), end: b.length)
            p.name = String(p.name.prefix(76)) + " (1)"; fragments.append(p)
        }
        let f = TeleFragment(name: name.isEmpty ? TeleMath.clock(now) : String(name.prefix(80)), source: rec.url.path, start: r.lowerBound, end: r.upperBound)
        live.insert(f.id); moments.insert(f.id); fragments.append(f); next()
        AppLog.info("Telestrator moment at \(TeleMath.clock(now)) in \(rec.url.lastPathComponent)")
        return nil
    }

    /// What stays free for the recording: Replay's "space to keep on the disk", 5 GB at least.
    static var reserve: Int64 { Int64(max(5, ReplayEngine.shared.settings.keepGB)) * 1_000_000_000 }

    private func follow(_ rec: (name: String, url: URL, output: OutputChannel)) {
        // the same file: its start moves by the length of each pause
        if let r = recorded, r.url != rec.url { before = (r.url, rec.output.currentFileBegan.timeIntervalSince(r.at)) }
        recorded = (rec.url, rec.output.currentFileBegan)
    }

    func remove(_ id: UUID) {
        guard fragments.contains(where: { $0.id == id }) else { return }
        if dropped?.id == id { dropped?.flag.withLock { $0 = true } }
        fragments.removeAll { $0.id == id }; progress[id] = nil; live.remove(id); moments.remove(id)
        TelePlayer.shared.set(id, nil)
        let d = Self.files(id).dir
        io.asyncAfter(deadline: .now() + 1) {      // our own copies, never the source
            try? FileManager.default.removeItem(at: d)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.measure() } }
        }
    }
    /// Runs `then` with whether one of these clips goes out now.
    private func onAir(_ ids: Set<UUID>, _ then: @escaping (Bool) -> Void) {
        guard let e = engine, e.inputs.contains(where: { $0.kind == .telestrator && e.goesOut($0.id) }) else { return then(false) }
        TelePlayer.shared.shows(ids) { on in DispatchQueue.main.async { MainActor.assumeIsolated { then(on) } } }
    }
    /// The operator's trash button: asks first when the clip is on air.
    func askRemove(_ f: TeleFragment) {
        onAir([f.id]) { on in
            guard on else { return self.remove(f.id) }
            LossConfirm.ask(L("방송 중인 클립을 지울까요?"), Lf("'%@'이(가) 지금 방송에 나가고 있습니다. 지우면 방송 화면에서 사라집니다.", f.name), L("삭제")) { Telestrator.shared.remove(f.id) }
        }
    }
    /// `usual`: the window's own question, when nothing is on air.
    func askRemoveAll(_ usual: @escaping () -> Void) {
        onAir(Set(fragments.map(\.id))) { on in
            guard on else { return usual() }
            LossConfirm.ask(L("모든 클립을 지울까요?"), L("지금 방송에 나가는 클립도 있습니다. 지우면 방송 화면에서 사라집니다. 원본 영상 파일은 그대로 남습니다."), L("모두 지우기")) { Telestrator.shared.removeAll() }
        }
    }
    func removeAll() { for f in fragments { remove(f.id) } }
    func rename(_ id: UUID, _ n: String) { let n = n.trimmingCharacters(in: .whitespacesAndNewlines); if !n.isEmpty { change(id) { $0.name = String(n.prefix(80)) } } }
    func retry(_ id: UUID) { remade.remove(id); change(id) { $0.error = nil }; next() }
    func order(_ ids: [UUID]) {
        let known = ids.filter { id in fragments.contains { $0.id == id } }
        let rank = Dictionary(known.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        fragments = fragments.enumerated().sorted { (rank[$0.element.id] ?? Int.max, $0.offset) < (rank[$1.element.id] ?? Int.max, $1.offset) }.map(\.element)
    }
    func aiChanged() { next() }
    func clearInk() { TelePlayer.shared.clearInk(); socket?.send(#"{"op":"clear"}"#) }

    private func open(_ f: TeleFragment) {
        let files = Self.files(f.id)
        Task.detached(priority: .userInitiated) {
            do {
                let w = try await TeleReader.open(files.work), a = try? Data(contentsOf: files.audio, options: .alwaysMapped)
                let s = f.smooth ? try? await TeleReader.open(files.smooth) : nil
                TelePlayer.shared.set(f.id, .init(work: w, smooth: s, audio: a, fps: f.fps, end: f.last))
            } catch {
                await MainActor.run {       // files gone: make them again, once
                    let again = self.remade.insert(f.id).inserted
                    self.change(f.id) { $0.ready = false; $0.smooth = false; if !again { $0.error = error.localizedDescription } }
                    self.next()
                }
            }
        }
    }

    /// One fragment at a time, then the AI frames of what is ready. Never two encoders: a running AI pass stops first.
    private func next() {
        guard loaded, !making, !smoothing else { return }
        guard let f = fragments.first(where: { !$0.ready && $0.error == nil }) else { smoothNext(); return }
        making = true
        let gone = OSAllocatedUnfairLock(initialState: false)
        dropped = (f.id, gone)
        let fmt = engine?.format ?? .defaultFormat, files = Self.files(f.id), src = URL(fileURLWithPath: f.source), growing = live.contains(f.id), e = engine, keep = Self.reserve
        let gate = gate
        Task.detached(priority: .utility) {
            // the program first: before every frame; false once the clip was removed
            let wait: () async -> Bool = {
                while !gone.withLock({ $0 }), gate.withLock({ $0 }) || e?.programStressed(within: 3) == true { try? await Task.sleep(nanoseconds: 100_000_000) }
                return !gone.withLock { $0 }
            }
            let r: Result<(duration: Double, fps: Double), Error>
            do {
                if growing, let end = f.end {       // until the recording has written this far
                    for _ in 0..<60 where !gone.withLock({ $0 }) {
                        let d = (try? await AVFragmentedAsset(url: src, options: nil).load(.duration).seconds) ?? 0
                        let (runs, paused) = await MainActor.run {
                            let r = Self.runningRecordings(self.engine).first { $0.url == src }
                            return (r != nil, r?.output.pausedSince.map { Date().timeIntervalSince($0) } ?? 0)
                        }
                        if TeleMath.ready(end: end, duration: d, growing: runs, paused: paused) { break }
                        try await Task.sleep(nanoseconds: 500_000_000)
                    }
                }
                await MainActor.run { self.encoding = f.id; self.look() }
                r = .success(try await TeleMaker.make(src, from: f.start, to: f.end, size: (fmt.width, fmt.height), files: files, reserve: keep, wait: wait))
            } catch { r = .failure(error) }
            await MainActor.run {
                self.making = false; self.encoding = nil; self.look(); self.dropped = nil; self.live.remove(f.id)
                guard self.fragments.contains(where: { $0.id == f.id }) else {       // removed meanwhile: nothing stays behind
                    try? FileManager.default.removeItem(at: files.dir); self.measure(); self.next(); return
                }
                switch r {
                case .success(let v):
                    self.change(f.id) { $0.duration = v.duration; $0.fps = v.fps; $0.ready = true; $0.smooth = false }
                    if let g = self.fragments.first(where: { $0.id == f.id }) { self.open(g) }
                case .failure(let e):
                    self.change(f.id) { $0.error = e.localizedDescription }
                    AppLog.error("Telestrator \(f.name): \(e.localizedDescription)")
                }
                self.next()
            }
        }
    }

    /// While a clip is encoded: does it have to wait for the show? Its own load does not count, else it would wait for itself.
    private func look() {
        var wait = false, j: EncodeLoad.Job?
        if let e = engine, encoding != nil {
            let lost = EncoderLoss.outputs.filter { [.recording, .stream, .replay, .multiCorder, .replayDisk].contains($0.kind) }.reduce(0) { $0 + $1.recentLost() }
            wait = TeleMath.waits(load: e.encodeLoad(adding: nil, background: false), limit: EncodeLoad.limit, lost: lost) || e.programStressed(within: 3)
            // paced to twice real time at most (TeleMath.pause)
            if !wait { j = .init(codec: "hevc", pixels: e.format.width * e.format.height, fps: e.format.fps * 2, intra: true) }
        }
        gate.withLock { [wait] in $0 = wait }
        Self.job.withLock { [j] in $0 = j }
        let h = wait ? encoding : nil
        if held != h { held = h; tell() }
    }

    // MARK: AI frames for slow motion

    static var aiOn: Bool { UserDefaults.standard.object(forKey: aiKey) as? Bool ?? false }

    private func smoothNext() {
        guard Self.aiOn, ReplayCaps.aiSupported, let e = engine,
              let f = TeleFragment.toSmooth(fragments, making: making, smoothing: smoothing, skip: Set(progress.filter { $0.value == -1 }.keys)) else { return }
        smoothing = true; progress[f.id] = 0; encoding = f.id; look()
        let gate = gate
        let files = Self.files(f.id), had = model, keepFree = Self.reserve
        Task.detached(priority: .utility) {
            var ok = false, stopped = false
            var used = had
            do {
                let size = try await TeleReader.open(files.work)
                if used?.width != size.width || used?.height != size.height { used = AIInterpolator(width: size.width, height: size.height) }
                guard let m = used else { throw TeleError("AI") }
                ok = try await TeleMaker.smooth(files, model: m, reserve: keepFree, wait: {
                    // the program first: give way while it is tight or the telestrator itself is moving
                    while true {
                        let go = await MainActor.run { Self.aiOn && self.fragments.contains { $0.id == f.id } && self.fragments.allSatisfy { $0.ready || $0.error != nil } }
                        if !go { stopped = true; return false }
                        guard gate.withLock({ $0 }) || e.programStressed(within: 3) || TelePlayer.shared.busy else { break }
                        try? await Task.sleep(nanoseconds: 100_000_000)
                    }
                    try? await Task.sleep(nanoseconds: 6_000_000)
                    return true
                }, progress: { p in DispatchQueue.main.async { MainActor.assumeIsolated { self.progress[f.id] = p } } })
                if ok { TelePlayer.shared.set(f.id, smooth: try await TeleReader.open(files.smooth)) }
            } catch { AppLog.warn("Telestrator AI frames \(f.name): \(error.localizedDescription)") }
            let done = ok, again = stopped, keep = used
            await MainActor.run {
                self.model = keep; self.smoothing = false; self.encoding = nil; self.look()
                self.progress[f.id] = done || again ? nil : -1       // -1: this one can't; frames are blended instead
                if done { self.change(f.id) { $0.smooth = true } }
                if !self.fragments.contains(where: { $0.id == f.id }) { try? FileManager.default.removeItem(at: files.dir); self.measure() }
                self.next()
            }
        }
    }

    // MARK: the presenter's page

    func take(_ s: TeleSocket) {
        begin()
        if let old = socket, old !== s {
            // a tablet that wakes up does not take the screen from the one in use
            if s.auto, old.page != s.page { s.active = false; s.send(#"{"op":"taken"}"#); return }
            old.active = false; old.send(#"{"op":"taken"}"#)
        }
        let same = lastPage == nil || lastPage == s.page
        lastPage = s.page; marked = false; greeting = true
        socket = s; connected = true; lastStatus = ""; listed = false
        TelePlayer.shared.pointerOff()
        TelePlayer.shared.now(same: same) { j in s.send(j); DispatchQueue.main.async { MainActor.assumeIsolated { self.greeting = false; self.tell() } } }
    }
    func gone(_ s: TeleSocket) { if socket === s { socket = nil; connected = false; TelePlayer.shared.pointerOff() } }

    func handle(_ m: TeleMessage) {
        guard !locked || ["marks", "name"].contains(m.op) else { return }
        switch m.op {
        case "moment":
            if moment(m.seconds ?? 10, name: m.name ?? "") != nil, !Self.runningRecordings(engine).isEmpty {
                socket?.send(#"{"op":"busy","why":"\#(refused == .disk ? "full" : refused == .format ? "format" : "wait")"}"#)
            }
        case "name": if let id = m.id { rename(id, m.name ?? "") }
        case "remove":
            guard let id = m.id else { return }
            onAir([id]) { on in if on { self.socket?.send(#"{"op":"busy","why":"airClip"}"#) } else { self.remove(id) } }
        case "order": order(m.ids ?? [])
        case "trim":
            guard let id = m.id, let a = m.a, let b = m.b else { return }
            change(id) { $0.trim(a, b) }
            if let f = fragments.first(where: { $0.id == id }) { TelePlayer.shared.set(id, end: f.last) }
        case "marks":
            guard let id = m.id else { return }
            let l = (m.marks ?? []).prefix(TeleFragment.maxMarks).compactMap { k -> TeleMark? in
                let s = TeleStroke.clean(k.strokes); return s.isEmpty || !k.t.isFinite ? nil : TeleMark(t: max(0, k.t), strokes: s)
            }
            change(id) { $0.marks = l }
        default: break
        }
    }

    private func beat() {
        if let e = engine { TelePlayer.shared.set(format: e.format) }
        // a split keeps the same output running; after a stop the next file is a new recording
        if let r = recording { follow(r) } else { recorded = nil; before = nil }
        if encoding != nil { look() }
        _ = DiskSpace.cachedFreeBytes(at: Self.folder.path)       // so "Save moment" knows without waiting
        TelestratorRemote.sweep()                                 // new link or off: also displaced screens and live pictures
        if let s = socket { if s.allowed { tell() } else { s.close() } }
    }

    private func tell() {
        guard let socket, !greeting else { return }
        if !listed, loaded {
            listed = true
            socket.send(WebRemote.json(["op": "list", "fragments": fragments.map { f -> [String: Any] in
                var d: [String: Any] = ["id": f.id.uuidString, "name": f.name, "dur": f.duration, "fps": f.fps, "in": f.trimIn, "out": f.last, "ready": f.ready, "smooth": f.smooth]
                if !marked { d["marks"] = f.marks.map { ["t": $0.t, "strokes": $0.strokes.map { ["tool": $0.tool.rawValue, "color": $0.color, "pts": $0.pts] as [String: Any] }] as [String: Any] } }     // later the page is the one that knows
                if let e = f.error { d["error"] = e }
                return d
            }]))
            marked = true
        }
        let air = engine.map { e in e.inputs.contains { $0.kind == .telestrator && e.isOnAir($0.id) } } ?? false
        let s = WebRemote.json(["op": "status", "onAir": air, "locked": locked, "rec": !Self.runningRecordings(engine).isEmpty,
                                "labels": Self.labels, "held": held?.uuidString ?? "",
                                "ai": Dictionary(uniqueKeysWithValues: progress.map { ($0.key.uuidString, ($0.value * 20).rounded() / 20) })] as [String: Any])
        if s != lastStatus { lastStatus = s; socket.send(s) }
    }

    // MARK: API

    func api(_ fn: String, _ value: String, _ e: SwitcherEngine) -> String? {
        attach(e)
        switch fn {
        case "telestratoradd":
            let p = (value as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: p) else { return "File not found" }
            add(URL(fileURLWithPath: p), name: ((p as NSString).lastPathComponent as NSString).deletingPathExtension)
        case "telestratormoment":
            let v = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if let s = v.first, Double(s) == nil { return "Value=seconds[,name]" }
            return moment(v.first.flatMap(Double.init) ?? 10, name: v.count > 1 ? v[1] : "")
        case "telestratorclear": clearInk()
        case "telestratorlock":
            switch value.lowercased() { case "on": locked = true; case "off": locked = false; case "", "toggle": locked.toggle(); default: return "Value=on|off|toggle" }
        case "telestratortest":        // test hook
            if value == "reset" { TelePlayer.shared.resetStats(); return nil }
            let p = TelePlayer.shared, (t, s) = p.q.sync { (p.transport, p.stats) }
            return "connected=\(connected) locked=\(locked) playing=\(t.playing) rate=\(t.rate) pos=\(t.panes.map { String(format: "%.4f", $0.pos) }.joined(separator: ",")) frames=\(s.frames) slow=\(s.slow) worst=\(String(format: "%.1f", s.worst)) link=\(TelestratorRemote.link)"
                + fragments.map { "\n\($0.id) \($0.name) \(String(format: "%.2f", $0.duration)) s \($0.fps) fps ready=\($0.ready) smooth=\($0.smooth) marks=\($0.marks.count) \($0.error ?? "")" }.joined()
        default: return "unknown function"
        }
        return nil
    }
}
