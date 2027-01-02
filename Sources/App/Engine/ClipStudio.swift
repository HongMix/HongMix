import Foundation
import AVFoundation
import AppKit
import os

/// Tools › Clip Studio: scrub the real recording file while it is still being written (or any earlier recording),
/// put markers on it, export clips (as recorded, or 9:16) and the markers for an editor.
/// Reading only: nothing here touches Program, the outputs or the recording itself (clips for Program go to a Video Cue
/// input, which the director switches). The picture is shown in the window only; the sound is heard on the Headphones device only (never the system output, which may be the PA).
/// HongMix records fragmented MOV / MP4 (a fragment about every second), which AVFoundation reads while it grows
/// (AVFragmentedAsset + minder). TS recordings can't be read while recording.
@MainActor final class ClipStudio: ObservableObject {
    static let shared = ClipStudio()

    @Published private(set) var url: URL?
    @Published var markers: [ClipMarker] = [] { didSet { if file.update(to: markers) { sync() } } }
    /// The markers with their change counts and what was deleted: what goes into the sidecar file (sync).
    private var file = ClipMarkerFile()
    @Published private(set) var duration = 0.0
    /// The open file is a recording that is running now, here or on the Mac whose folder it is in.
    @Published private(set) var growing = false
    @Published private(set) var time = 0.0
    @Published private(set) var playing = false
    @Published private(set) var message = ""
    @Published private(set) var saveFailed = false
    /// Export queue: marker id → status ("waiting for the recording", "42 %", …).
    @Published private(set) var exportStatus: [UUID: String] = [:]
    /// Running recordings (record outputs): name + file.
    @Published private(set) var live: [(name: String, url: URL)] = []
    @Published var listen = false { didSet { route() } }

    let player = AVPlayer()
    private var asset: AVFragmentedAsset?
    private var minder: AVFragmentedAssetMinder?
    private var timeObserver: Any?
    private var durationObserver: NSObjectProtocol?
    private var poll: Timer?
    private weak var engine: SwitcherEngine?
    private var jobs: [Job] = []
    private var exporting = false
    private(set) var videoSize = CGSize(width: 1920, height: 1080)
    private(set) var fps = 25.0

    struct Job {
        var marker: ClipMarker
        var range: ClosedRange<Double>
        var source: URL
        var vertical: Bool
        var cropX: Double
        var air: UUID? = nil        // part of a set for Program
        var order = 0               // its place in that set (exports can finish out of order)
    }

    /// A set of clips on its way to Program: exported one by one (in order), then handed to Video Cue as an item.
    private struct AirSet { var name: String; var group: UUID?; var startOnAir: Bool; var away: Bool; var linked = false; var left: Int; var failed = 0; var clips: [(at: Int, cue: VideoCue)] = []
        var cues: [VideoCue] { clips.sorted { $0.at < $1.at }.map(\.cue) } }
    @Published private var airSets: [UUID: AirSet] = [:]
    var sending: Bool { !airSets.isEmpty }

    /// "Play all": the parts and the one playing (empty = normal playback).
    @Published private(set) var sequence: [(id: UUID, range: ClosedRange<Double>)] = []
    @Published private(set) var sequenceIndex = 0
    var playingMarker: UUID? { sequence.indices.contains(sequenceIndex) ? sequence[sequenceIndex].id : nil }

    private init() {
        player.isMuted = true
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                if t.isNumeric, self.seeking == 0 { self.time = t.seconds }   // mid-seek it still reports the old place
                let p = self.player.rate != 0
                if self.playing != p { self.playing = p }
            }
        }
        NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] n in
            let item = n.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, item === self.player.currentItem, !self.sequence.isEmpty else { return }
                if self.sequenceIndex + 1 < self.sequence.count { self.playPart(self.sequenceIndex + 1) } else { self.stopSequence() }
            }
        }
    }

    /// The window is open: follow the running recordings (once a second, cheap: no file access).
    func attach(_ engine: SwitcherEngine) {
        self.engine = engine
        refreshLive()
        if poll == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refreshLive() } }
            RunLoop.main.add(t, forMode: .common)
            poll = t
        }
        if minder == nil, let asset, duration > 0 { minder = AVFragmentedAssetMinder(asset: asset, mindingInterval: 1) }
        if url == nil, !viaMain, let first = live.first { open(first.url) }
    }

    /// The window closed: stop playing and polling (exports already queued go on).
    func detach() {
        stopSequence()
        follow = false   // else the next duration change would start playing again behind the closed window
        player.pause()
        if jobs.isEmpty && !exporting { minder = nil }   // a waiting export still needs the file's new length
        poll?.invalidate(); poll = nil
    }

    private func runningRecordings() -> [(name: String, url: URL, output: OutputChannel)] {
        (engine?.outputs ?? []).filter { $0.config.kind == .record && $0.running && !$0.lastFile.isEmpty }
            .map { ($0.config.name, real(URL(fileURLWithPath: $0.lastFile)), $0) }
    }

    /// Files are compared by their real path (ClipMath.realFile). The disk is asked once per spelling, off the main thread.
    private var realFiles: [URL: URL] = [:]
    private var resolving: Set<URL> = []
    private let resolver = DispatchQueue(label: "clipstudio.path", qos: .userInitiated, attributes: .concurrent)   // a hung share holds up only its own file
    /// As written until the answer is in; then the list of recordings is read again.
    private func real(_ u: URL) -> URL {
        if let r = realFiles[u] { return r }
        resolve(u) { [weak self] r in if r != u { self?.refreshLive() } }
        return u
    }
    private func resolve(_ u: URL, then: @escaping (URL) -> Void) {
        guard resolving.insert(u).inserted else { return }
        resolver.async { [weak self] in
            let r = ClipMath.realFile(u)
            DispatchQueue.main.async {
                guard let self else { return }
                self.resolving.remove(u)
                if let r { self.realFiles[u] = r; self.realFiles[r] = r }
                then(r ?? u)
            }
        }
    }

    private func refreshLive() {
        if viaMain {
            ClipLink.mirror.look()
            if url == nil, opening == nil, poll != nil, let u = ClipLink.mirror.first { open(u) }
        }
        let now = runningRecordings().map { (name: $0.name, url: $0.url) }
        if now.map(\.url) != live.map(\.url) { live = now }
        sync()
        for u in Set([url].compactMap { $0 } + jobs.map(\.source)) where !now.contains(where: { $0.url == u }) { measure(u) }
        let g = url.map(isGrowing) ?? false
        guard g != growing else { return }
        growing = g
        // another Mac's recording shows only by growing that it runs: then to its live end, like our own
        if g, duration > 0, let t = openedAt, Date().timeIntervalSince(t) < 10, time < 0.1, player.rate == 0 { toLive() }
    }

    // MARK: a recording on another Mac (shared folder)

    /// Mac link: this window operates the main Mac.
    var viaMain: Bool { MacLink.shared.isRemote(.clips) }

    private let io = DispatchQueue(label: "clipstudio.io", qos: .utility)      // never the main thread: a share can hang
    private let linkIO = DispatchQueue(label: "clipstudio.linkio", qos: .utility)      // its own: a dead share holds up nothing else
    private var openedAt: Date?
    private var sizes: [URL: Int64] = [:]
    private var grewAt: [URL: Date] = [:]
    private var measuring: Set<URL> = []
    /// The open file is on a network volume and not recorded here: its items can go to the Mac that records it.
    @Published private(set) var away = false

    /// shortcut: a running recording is one that grew in the last 10 s; a network that hangs longer looks like its end.
    private func isGrowing(_ u: URL) -> Bool {
        live.contains { $0.url == u } || ClipLink.mirror.records(u) || grewAt[u].map { Date().timeIntervalSince($0) < 10 } ?? false
    }

    /// Opening the file again also makes the network volume ask for its size: else macOS keeps showing the old
    /// length for seconds and the player doesn't see the new part.
    private func measure(_ u: URL) {
        guard measuring.insert(u).inserted else { return }
        io.async { [weak self] in
            var st = stat()
            let fd = Darwin.open(u.path, O_RDONLY)
            let ok = fd >= 0 && fstat(fd, &st) == 0
            if fd >= 0 { close(fd) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.measuring.remove(u)
                guard ok else { return }
                if let old = self.sizes[u], st.st_size > old {
                    self.grewAt[u] = Date()
                    if u == self.url, self.unread { self.load(u) }     // opened before its first seconds were written
                }
                self.sizes[u] = st.st_size
            }
        }
    }

    private var syncing = false, syncAgain = false
    /// Our markers into the sidecar file, and the other Mac's into the window.
    private func sync() {
        guard let u = url else { return }
        guard !syncing else { syncAgain = true; return }
        syncing = true
        let mine = file
        io.async { [weak self] in
            let (merged, saved) = ClipMarkerFile.store(mine, for: u)
            DispatchQueue.main.async {
                guard let self else { return }
                self.syncing = false
                if self.url == u { self.adopt(merged, saved: saved) }
                if self.syncAgain { self.syncAgain = false; self.sync() }
            }
        }
    }

    /// What the open file's sidecar holds now, into the window.
    private func adopt(_ merged: ClipMarkerFile, saved: Bool) {
        if saveFailed == saved { saveFailed = !saved }
        let now = merged.merged(with: file)
        if now != file { file = now; markers = now.markers }
    }

    // MARK: open

    private var opening: URL?       // the last one asked for, until its real path is known
    func open(_ u: URL) {
        opening = u
        if let r = realFiles[u] { return openReal(r) }
        resolver.async { [weak self] in
            let r = ClipMath.realFile(u)
            DispatchQueue.main.async {
                guard let self, self.opening == u else { return }      // another one was chosen meanwhile
                if let r { self.realFiles[u] = r; self.realFiles[r] = r }
                self.openReal(r ?? u)
            }
        }
    }

    private func openReal(_ u: URL) {
        opening = nil
        guard u != url else { return }
        if !ClipMath.readable(u) {
            message = L("TS 녹화는 Clip Studio에서 열 수 없습니다. 녹화 형식을 MOV 또는 MP4로 바꾸세요.")
            return
        }
        if let old = url { let f = file; io.async { _ = ClipMarkerFile.store(f, for: old) } }     // a change still on its way to the file
        stopSequence()
        player.replaceCurrentItem(with: nil)
        follow = false       // else the next file starts playing when it grows
        url = u
        file = ClipMarkerFile()     // the sidecar is read by sync() (refreshLive below), off the main thread
        markers = []
        saveFailed = false
        openedAt = Date()
        away = false
        io.async { [weak self] in
            let remote = (try? u.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == false
            DispatchQueue.main.async {
                guard let self, self.url == u else { return }
                self.away = (remote || ClipLink.mirror.records(u)) && !self.runningRecordings().contains { $0.url == u }
            }
        }
        duration = 0; time = 0; message = ""
        refreshLive()
        load(u)
    }

    private var unread = false      // the file could not be opened (yet)

    private func load(_ u: URL) {
        if let o = durationObserver { NotificationCenter.default.removeObserver(o) }
        durationObserver = nil; minder = nil; unread = false
        let a = AVFragmentedAsset(url: u, options: nil)
        asset = a
        Task { [weak self] in
            // the duration and tracks must be loaded before the minder adds new fragments (else it stays at the first)
            let d = try? await a.load(.duration)
            let video = try? await a.loadTracks(withMediaType: .video).first
            let size = try? await video?.load(.naturalSize)
            let frame = try? await video?.load(.minFrameDuration)   // exact (1001/30000); nominalFrameRate is off on a file that just started
            guard let self, self.asset === a else { return }
            guard let d, video != nil else { self.unread = true; self.message = L("이 파일을 열 수 없습니다 (영상 없음 또는 아직 비어 있음)."); return }
            self.message = ""
            if let size, size.width > 0 { self.videoSize = size }
            if let frame, frame.isNumeric, frame.seconds > 0 { self.fps = 1 / frame.seconds }
            self.duration = d.seconds.isFinite ? d.seconds : 0
            self.minder = AVFragmentedAssetMinder(asset: a, mindingInterval: 1)
            self.durationObserver = NotificationCenter.default.addObserver(forName: .AVAssetDurationDidChange, object: a, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.asset === a else { return }
                    let s = a.duration.seconds
                    if s.isFinite { self.duration = s }
                    if self.follow, self.player.rate == 0 { self.player.play() }
                    self.startJobs()
                }
            }
            let item = AVPlayerItem(asset: a)
            self.player.replaceCurrentItem(with: item)
            self.route()
            // a running recording opens at its live end, a finished one at the start
            if self.growing { self.toLive() }
        }
    }

    func openFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        if let u = url { p.directoryURL = u.deletingLastPathComponent() }
        p.begin { [weak self] r in
            guard r == .OK, let u = p.url else { return }
            MainActor.assumeIsolated { self?.open(u) }
        }
    }

    // MARK: transport

    var behindLive: Double { growing ? max(0, duration - time) : 0 }

    /// Seeks under way: until they land `time` is where they go, so a marker right after a jump gets the new place.
    private var seeking = 0
    private func move(to t: Double, then: ((Bool) -> Void)? = nil) {
        seeking += 1
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] done in
            DispatchQueue.main.async { self?.seeking -= 1; then?(done) }
        }
    }

    func seek(_ t: Double) {
        let c = min(max(0, t), max(0, duration - 0.04))
        endSequence()
        time = c; follow = false
        move(to: c)
    }

    // MARK: play all

    /// Plays the markers one after another in this window; any seek ends it.
    func playSequence(_ ms: [ClipMarker], pre: Double, post: Double) {
        let s = ClipMath.sequence(ms, pre: pre, post: post, duration: duration)
        guard !s.isEmpty else { return }
        follow = false
        sequence = s
        playPart(0)
    }

    private func playPart(_ i: Int) {
        sequenceIndex = i
        let r = sequence[i].range, id = sequence[i].id
        time = r.lowerBound
        player.pause()
        player.currentItem?.forwardPlaybackEndTime = .invalid
        move(to: r.lowerBound) { [weak self] done in
            guard done, let self, self.playingMarker == id else { return }   // stopped or moved on meanwhile
            self.player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: r.upperBound, preferredTimescale: 600)
            self.player.play()
        }
    }

    private func endSequence() {
        guard !sequence.isEmpty else { return }
        sequence = []
        player.currentItem?.forwardPlaybackEndTime = .invalid
    }

    func stopSequence() { endSequence(); player.pause() }

    func step(_ s: Double) { seek(time + s) }
    func playPause() {
        follow = false
        if player.rate != 0 { player.pause() } else {
            if time >= duration - 0.1 { seek(growing ? max(0, duration - 2) : 0) }
            player.play()
        }
        playing = player.rate != 0
    }
    /// Following the live end: play resumes when the player ran into the end of what was written so far.
    private var follow = false
    func toLive() { seek(max(0, duration - 2)); follow = true; player.play() }

    /// Heard only on the Headphones device while it is there (see CuePreviewPlayer.route).
    private func route() {
        let r = engine?.audioOutputRoutes[8]
        if listen, let r, let uid = CueListen.device(enabled: r.enabled, uid: r.deviceUID, firstChannel: r.firstChannel),
           CoreAudioOutputs.devices().contains(where: { $0.uid == uid }) {
            player.audioOutputDeviceUniqueID = uid
            player.isMuted = false
        } else {
            player.isMuted = true
            if listen { message = L("소리는 헤드폰 출력으로만 나옵니다: 오디오 출력에서 Headphones 장치를 켜세요.") }
        }
    }

    // MARK: markers

    private static var standardNames: [String] {
        [L("하이라이트"), L("득점"), L("인터뷰"), L("연설"), L("재미"), L("실수"), L("스폰서"), L("리플레이"), L("기타")]
    }

    @Published private(set) var categories: [ClipCategory] = {
        let d = UserDefaults.standard
        return ClipCategories.list(saved: d.data(forKey: ClipCategories.key), names: standardNames,
                                   oldNames: d.string(forKey: ClipCategories.oldNamesKey) ?? "",
                                   oldRanges: d.string(forKey: ClipCategories.oldRangesKey) ?? "")
    }() {
        didSet { UserDefaults.standard.set(ClipCategories.data(categories, names: Self.standardNames), forKey: ClipCategories.key) }
    }

    func labelled(_ m: ClipMarker) -> ClipMarker { ClipCategories.labelled(m, categories, names: Self.standardNames) }

    /// Changes a category, or adds it. The open recording's markers follow a new name or colour.
    func saveCategory(_ c: ClipCategory) {
        if let i = categories.firstIndex(where: { $0.id == c.id }) {
            let old = categories[i]
            categories[i] = c
            if old.name != c.name || old.color != c.color { markers = ClipCategories.relabelled(markers, from: old, to: c) }
        } else if categories.count < ClipCategories.max {
            categories.append(c)
        }
    }

    /// Only the key goes: its markers stay, with their name and colour.
    func deleteCategory(_ id: Int) {
        guard categories.count > 1, categories.contains(where: { $0.id == id }) else { return }
        markers = markers.map { $0.category == id ? labelled($0) : $0 }
        categories.removeAll { $0.id == id }
    }

    func resetCategories() {
        markers = markers.map(labelled)
        categories = ClipCategories.standard(Self.standardNames)
    }

    func addMarker(_ c: ClipCategory, inPoint: Double?) {
        guard url != nil else { return }
        if let a = inPoint, abs(time - a) >= 0.04 {
            markers.append(ClipMarker(time: min(a, time), end: max(a, time), category: c.id, label: c.name, color: c.color))
        } else if c.range {
            markers.toggleRange(category: c.id, label: c.name, color: c.color, at: time)
        } else {
            markers.append(ClipMarker(time: time, category: c.id, label: c.name, color: c.color))
        }
        markers.sort { $0.time < $1.time }
    }

    /// API / Stream Deck: a marker now on the running recording (the first record output if there are several).
    /// The file's own sidecar is written even while Clip Studio shows another file or is closed.
    func liveMarker(_ engine: SwitcherEngine, value: String) -> String? {
        self.engine = engine
        let v = value.split(separator: ",", maxSplits: 1).map { String($0) }
        let name = v.first?.trimmingCharacters(in: .whitespaces) ?? ""
        guard let cat = name.isEmpty ? categories.first : ClipCategories.find(name, in: categories) else {
            return "Value=1…\(categories.count) or a category name"
        }
        let recs = runningRecordings()
        guard !recs.isEmpty else { return "No recording running" }
        guard let rec = recs.first(where: { ClipMath.readable($0.url) }) else { return "MOV or MP4 only" }
        let at = ClipMath.fileTime(now: Date(), started: rec.output.currentFileBegan, pausedSince: rec.output.pausedSince)
        let m = ClipMarker(time: at, category: cat.id, label: cat.name, color: cat.color,
                           note: v.count > 1 ? String(v[1].trimmingCharacters(in: .whitespaces).prefix(200)) : "")   // a remote caller: capped
        // the sidecar is read and written on the io queue (a share can hang); it is serial, so markers keep their order
        let u = rec.url, mine = u == url ? file : ClipMarkerFile(), range = cat.range
        io.async { [weak self] in
            let open = ClipMath.realFile(u) ?? u       // as the open file is named, also before runningRecordings() knows it
            var f = (ClipMarkerFile.read(u) ?? ClipMarkerFile()).merged(with: mine)
            var all = f.markers
            if range { all.toggleRange(category: m.category, label: m.label, color: m.color, at: m.time, note: m.note) } else { all.append(m) }
            f.update(to: all)
            let (merged, saved) = ClipMarkerFile.store(f, for: u)
            if !saved { AppLog.error("Clip Studio: could not write the marker file of \(u.lastPathComponent)") }
            DispatchQueue.main.async {
                guard let self else { return }
                if self.url == open { self.adopt(merged, saved: saved); return }
                // written at the same moment as the other Mac: no window here to put it back, so once more
                self.io.asyncAfter(deadline: .now() + 2) { _ = ClipMarkerFile.store(f, for: u) }
            }
        }
        AppLog.info("Clip Studio marker \(cat.name) at \(ClipMath.clock(m.time)) in \(rec.url.lastPathComponent)")
        return nil
    }

    // MARK: export

    func export(_ ms: [ClipMarker], pre: Double, post: Double, vertical: Bool, cropX: Double, air: UUID? = nil) {
        guard let src = url else { return }
        for (n, m) in ms.filter({ !$0.isOpen }).enumerated() {
            // a moment's range is clamped later, against the file as it is then (the end may not be written yet)
            let r = m.isRange ? m.time...(m.end ?? m.time) : max(0, m.time - pre)...(m.time + post)
            jobs.append(Job(marker: labelled(m), range: r, source: src, vertical: vertical, cropX: cropX, air: air, order: n))
            exportStatus[m.id] = L("대기 중")
        }
        startJobs()
    }

    /// The playlist (and the input made for it) that clips for Program go to.
    static let airList = "Clip Studio"

    /// The items made so far (empty before the first one).
    func airItems() -> [CueGroup] {
        engine?.inputs.lazy.compactMap { ($0 as? VideoCueInput)?.player.allLists.first { $0.name == Self.airList } }.first?
            .groups?.filter(\.item) ?? []
    }

    /// Clips for the director: exported as recorded, then a new item in the Video Cue input "Clip Studio", or added to
    /// the item `group`. Nothing goes on air by itself: an item plays when that input is put on Program, or
    /// (`startOnAir` off) waits there on its first frame for GO. `away`: in the Video Cue of the Mac that records.
    func sendToItem(_ ms: [ClipMarker], name: String, group: UUID? = nil, startOnAir: Bool, away: Bool = false, pre: Double, post: Double) {
        let ms = ms.filter { !$0.isOpen }
        guard url != nil, engine != nil, !ms.isEmpty else { return }
        let id = UUID()
        airSets[id] = AirSet(name: name, group: group, startOnAir: startOnAir, away: away, linked: away && viaMain, left: ms.count)
        export(ms, pre: pre, post: post, vertical: false, cropX: 0.5, air: id)
    }

    /// One clip of a set is done (nil = failed); after the last one the set goes to Video Cue.
    private func airDone(_ j: Job, _ out: URL?) {
        guard let id = j.air, var set = airSets[id] else { return }
        set.left -= 1
        if let out {
            var c = VideoCue(path: out.path)
            c.name = "\(j.marker.label ?? "") \(ClipMath.clock(j.marker.time))"
            c.note = markers.first { $0.id == j.marker.id }?.note ?? j.marker.note    // typed while it was exporting
            set.clips.append((j.order, c))
        } else { set.failed += 1 }
        airSets[id] = set.left > 0 ? set : nil
        guard set.left <= 0, !set.clips.isEmpty, let engine else { return }
        if set.linked { sendLinked(set); return }
        if set.away { sendAway(set, folder: Self.clips(of: j.source)); return }
        guard let p = Self.airPlayer(engine) else { message = L("Video Cue 플레이어가 모두 사용 중입니다."); return }
        p.addItem(set.cues, named: set.name, to: set.group, startOnAir: set.startOnAir, toList: Self.airList)
        message = Lf("%@에 준비됨: %@", p.title, set.name)
        if set.failed > 0 { message += " · " + Lf("클립 %@개 실패", "\(set.failed)") }
    }

    /// The Video Cue player with the "Clip Studio" playlist and an input; else a new one with its own input, so the
    /// director's own cue lists stay as they are. nil = every player is taken.
    private static func airPlayer(_ e: SwitcherEngine) -> VideoCueEngine? {
        let inputs = e.inputs.compactMap { $0 as? VideoCueInput }
        if let i = inputs.first(where: { $0.player.allLists.contains { $0.name == airList } }) { return i.player }
        let unused = inputs.isEmpty && VideoCueEngine.players.count == 1 && VideoCueEngine.shared.allLists.allSatisfy(\.isBlank)
        let n = unused ? 1 : max(VideoCueEngine.players.count, inputs.map(\.player.number).max() ?? 1) + 1
        guard n <= VideoCueEngine.maxPlayers else { return nil }
        var list = VideoCueList(); list.name = airList
        let p = VideoCueEngine.player(n)
        p.load(list)
        var c = InputConfig(kind: .videoCue, name: airList)
        c.cuePlayer = n
        e.addInput(c, takesBus: false)      // never on an empty Program / Preview by itself
        return p
    }

    /// A stream, recording or Replay runs: a 9:16 export (it encodes) is asked about first.
    var onAir: Bool {
        guard let engine else { return false }
        return engine.outputs.contains { $0.running && ($0.config.kind == .stream || $0.config.kind == .record) }
            || engine.multiCorderOn || ReplayEngine.shared.recording
    }
    var exportLoad: Double? { engine?.encodeLoad(adding: nil) }
    var exportsPending: Bool { current != nil || !jobs.isEmpty }

    /// Stops the running export and drops the queued ones; a set for Program they belong to is not sent.
    func cancelExports() {
        for j in jobs { exportStatus[j.marker.id] = L("취소됨") }
        for id in (jobs + [current?.job].compactMap { $0 }).compactMap(\.air) { airSets[id] = nil }
        jobs = []
        current?.stop.cancel()
    }

    /// One export at a time, at utility priority; a clip whose end is not written yet waits for the recording.
    private var waiting = false
    private var current: (job: Job, stop: ExportStop)?
    /// A 9:16 export is encoded again, as fast as the chip has room: measured (1080p, 2027-01-01) as much as two 1080p60 recordings.
    /// A clip that is only copied needs no encoder.
    private nonisolated static let verticalLoad = EncodeLoad.Job(codec: "h264", pixels: 1920 * 1080, fps: 120)
    nonisolated static let job = OSAllocatedUnfairLock<EncodeLoad.Job?>(initialState: nil)
    /// Lengths of growing recordings that are not the open one, read from the file.
    private var lengths: [URL: Double] = [:]
    private var timing: Set<URL> = []
    private func measureLength(_ u: URL) {
        guard timing.insert(u).inserted else { return }
        Task { [weak self] in
            let d = try? await AVURLAsset(url: u).load(.duration).seconds
            guard let self else { return }
            self.timing.remove(u)
            if let d, d.isFinite { self.lengths[u] = d }
        }
    }

    private func startJobs() {
        guard !exporting, !jobs.isEmpty else { return }
        let states = jobs.map { j -> (end: Double, duration: Double?, growing: Bool) in
            let grows = isGrowing(j.source)
            if grows, j.source != url { measureLength(j.source) }
            return (j.range.upperBound, j.source == url ? duration : lengths[j.source], grows)
        }
        let next = ClipMath.nextReady(states)
        for (k, j) in jobs.enumerated() where k != next {
            let s = states[k]
            let status = ClipMath.ready(end: s.end, duration: s.duration, growing: s.growing) ? L("대기 중") : L("녹화를 기다리는 중…")
            if exportStatus[j.marker.id] != status { exportStatus[j.marker.id] = status }
        }
        guard let i = next else {
            guard !waiting else { return }   // one retry pending, not one per call
            waiting = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.waiting = false; self?.refreshLive(); self?.startJobs()
            }
            return
        }
        let j = jobs.remove(at: i), stop = ExportStop(), reserve = Telestrator.reserve
        exporting = true
        current = (j, stop)
        Self.job.withLock { $0 = j.vertical ? Self.verticalLoad : nil }
        exportStatus[j.marker.id] = L("내보내는 중…")
        Task.detached(priority: .utility) { [weak self] in
            let result = await Self.run(j, stop, reserve: reserve)
            await MainActor.run {
                guard let self else { return }
                self.exporting = false
                self.current = nil
                Self.job.withLock { $0 = nil }
                switch result {
                case .success(let out):
                    self.exportStatus[j.marker.id] = L("완료")
                    self.message = Lf("저장됨: %@", out.lastPathComponent)
                    self.lastExport = out
                    self.airDone(j, out)
                case .failure where stop.cancelled:
                    self.exportStatus[j.marker.id] = L("취소됨")
                    self.message = L("내보내기를 취소했습니다")
                case .failure(let e):
                    self.exportStatus[j.marker.id] = L("실패")
                    self.message = Lf("내보내기 실패: %@", e.localizedDescription)
                    AppLog.error("Clip Studio export: \(e.localizedDescription)")
                    self.airDone(j, nil)
                }
                self.startJobs()
            }
        }
    }

    /// Cancel for the export that runs: the session is made off the main thread.
    private final class ExportStop: @unchecked Sendable {
        private let lock = NSLock()
        private var session: AVAssetExportSession?
        private var stopped = false
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
        /// false = cancelled before it began.
        func start(_ s: AVAssetExportSession, done: @escaping @Sendable () -> Void) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !stopped else { return false }
            session = s
            s.exportAsynchronously(completionHandler: done)
            return true
        }
        func cancel() {
            lock.lock(); stopped = true; let s = session; lock.unlock()
            s?.cancelExport()
        }
    }

    @Published private(set) var lastExport: URL?
    nonisolated private static func clips(of recording: URL) -> URL { recording.deletingLastPathComponent().appendingPathComponent("Clips") }

    // MARK: items to / from another Mac

    static let receiveKey = "clipStudioReceive"
    private var receiver: Timer?
    private var taken: Set<String> = []      // item files dealt with, or our own

    /// After launch: with "Receive items" on, look for items another Mac left in the Clips folder of our recordings.
    func startReceiving(_ engine: SwitcherEngine) {
        self.engine = engine
        guard receiver == nil else { return }
        ClipLink.join()
        receiver = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.receive() } }
    }

    /// Items that lie ready while "Receive items" is off, for the window to say so.
    @Published private(set) var waitingItems: [String] = []

    private var receiving = false
    private var seenAt: [String: Date] = [:]     // item files whose clips aren't all there yet
    private func receive() {
        // off: only look, and only for an open window
        guard UserDefaults.standard.bool(forKey: Self.receiveKey) || poll != nil, !receiving, let engine else { return }
        let folders = clipFolders(engine), skip = taken
        receiving = true
        io.async { [weak self] in
            var found: [(URL, ClipItemFile?, Bool)] = []    // complete: all its clips are there
            for f in folders {
                for n in ((try? FileManager.default.contentsOfDirectory(atPath: f)) ?? []).sorted()
                where n.hasSuffix("." + ClipItemFile.ext) && !n.hasPrefix(".") && !skip.contains(n) {
                    let u = URL(fileURLWithPath: f).appendingPathComponent(n)
                    let item = (try? Data(contentsOf: u)).flatMap(ClipItemFile.read)
                    let complete = item?.clips.allSatisfy { FileManager.default.fileExists(atPath: f + "/" + $0.file) } ?? false
                    found.append((u, item, complete))
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.receiving = false
                let on = UserDefaults.standard.bool(forKey: Self.receiveKey)
                let names = on ? [] : found.compactMap { $0.2 ? $0.1?.item : nil }
                if self.waitingItems != names { self.waitingItems = names }
                guard on else { self.seenAt = [:]; return }
                for (u, item, complete) in found {
                    let n = u.lastPathComponent, since = self.seenAt[n] ?? Date()
                    self.seenAt[n] = since
                    guard let ok = ClipItemFile.verdict(complete: complete, waited: Date().timeIntervalSince(since)) else { continue }
                    self.seenAt[n] = nil
                    self.take(ok ? item : nil, from: u)
                }
            }
        }
    }

    /// Where clips of this Mac's recordings are.
    private func clipFolders(_ engine: SwitcherEngine) -> Set<String> {
        let recs = engine.outputs.filter { $0.config.kind == .record }
        return Set(recs.map { ($0.config.recordFolder as NSString).expandingTildeInPath + "/Clips" }
            + recs.filter { !$0.lastFile.isEmpty }.map { Self.clips(of: URL(fileURLWithPath: $0.lastFile)).path })
    }

    /// Into Video Cue like an item made here; one with the same name gets the clips added. false = every player is taken.
    private func add(_ item: ClipItemFile, in folder: URL) -> Bool {
        guard let engine, let p = Self.airPlayer(engine) else { return false }
        p.addItem(item.clips.map { c in
            var v = VideoCue(path: folder.appendingPathComponent(c.file).path)
            v.name = c.name; v.note = c.note
            return v
        }, named: item.item, to: airItems().first { $0.name == item.item }?.id, startOnAir: item.startOnAir, toList: Self.airList)
        message = Lf("%@에 준비됨: %@", p.title, item.item)
        AppLog.info("Clip Studio: item \(item.item) (\(item.clips.count) clips) from another Mac")
        return true
    }

    /// Mac link, main Mac: what a sub Mac's Clip Studio is told.
    fileprivate func linkState() -> ClipLinkState {
        ClipLinkState(recordings: runningRecordings().filter { ClipMath.readable($0.url) }.map { .init(name: $0.name, file: $0.url.lastPathComponent) },
                      items: airItems().suffix(200).map(\.name))
    }
    /// Mac link, main Mac: an item whose clips a sub Mac left in the Clips folder of our recording.
    fileprivate func takeLinked(_ item: ClipItemFile, _ done: @escaping (String?) -> Void) {
        guard let engine else { return done(L("메인 맥이 요청을 읽지 못했습니다")) }
        let folders = clipFolders(engine).sorted()
        linkIO.async { [weak self] in
            var folder = ClipShare.folder(of: item, in: folders)
            if folder == nil {          // on a server both Macs use, a new file can show up a moment later here
                Thread.sleep(forTimeInterval: 2)
                folder = ClipShare.folder(of: item, in: folders)
            }
            DispatchQueue.main.async { [folder] in
                guard let folder else { return done(L("메인 맥의 녹화 폴더에서 클립을 찾을 수 없습니다. 메인 맥이 녹화하는 폴더를 함께 쓰고 있는지 확인하세요.")) }
                done(self?.add(item, in: URL(fileURLWithPath: folder)) == true ? nil : L("Video Cue 플레이어가 모두 사용 중입니다."))
            }
        }
    }
    /// Mac link, sub Mac: the item straight to the main Mac, which answers.
    private func sendLinked(_ set: AirSet) {
        let failed = set.failed > 0 ? " · " + Lf("클립 %@개 실패", "\(set.failed)") : "", main = MacLink.shared.mainName
        message = L("보내는 중…")
        ClipLink.mirror.send(itemFile(set)) { [weak self] e in
            self?.message = (e.map { ($0 == ClipMirror.noAnswer ? $0 : Lf("보내지 못했습니다: %@", $0)) + " · " + L("클립은 녹화 폴더의 Clips에 저장되어 있습니다.") }
                             ?? Lf("%@에 준비됨: %@", main, set.name)) + failed
        }
    }
    private func itemFile(_ set: AirSet) -> ClipItemFile {
        ClipItemFile(item: set.name, startOnAir: set.startOnAir, clips: set.cues.map {
            .init(file: ($0.path as NSString).lastPathComponent, name: $0.name, note: $0.note) })
    }

    /// An item file another Mac left: into Video Cue, or marked as failed.
    private func take(_ item: ClipItemFile?, from u: URL) {
        taken.insert(u.lastPathComponent)
        guard let item, add(item, in: u.deletingLastPathComponent()) else {
            AppLog.error("Clip Studio: could not take in \(u.lastPathComponent)")
            io.async { try? FileManager.default.moveItem(at: u, to: u.appendingPathExtension(ClipItemFile.failedExt)) }
            return
        }
        io.async { try? FileManager.default.removeItem(at: u) }
    }

    /// The item file next to the clips; then see whether the other Mac takes it.
    private func sendAway(_ set: AirSet, folder: URL) {
        let item = itemFile(set)
        let u = folder.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000)).\(ClipItemFile.ext)")
        let bad = u.appendingPathExtension(ClipItemFile.failedExt)
        let failed = set.failed > 0 ? " · " + Lf("클립 %@개 실패", "\(set.failed)") : ""
        taken.insert(u.lastPathComponent)
        message = L("보내는 중…")
        Task.detached(priority: .utility) { [weak self] in
            var text = L("다른 맥이 아직 받지 않았습니다. 그 맥의 Clip Studio에서 '다른 맥에서 받기'를 켜세요.")
            do {
                try JSONEncoder().encode(item).write(to: u, options: .atomic)
                for _ in 0..<75 {       // the other Mac gives the clips 60 s to arrive, and a network drive can show new files up to a minute late
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    if FileManager.default.fileExists(atPath: u.path) { continue }
                    let refused = FileManager.default.fileExists(atPath: bad.path)
                    if refused { try? FileManager.default.removeItem(at: bad) }
                    text = refused ? Lf("다른 맥이 받을 수 없습니다: %@", item.item) : Lf("다른 맥에 준비됨: %@", item.item)
                    break
                }
            } catch { text = Lf("내보내기 실패: %@", error.localizedDescription) }
            let t = text + failed
            await MainActor.run { self?.message = t }
        }
    }

    struct ExportError: LocalizedError { let errorDescription: String? }

    nonisolated private static func run(_ j: Job, _ stop: ExportStop, reserve: Int64) async -> Result<URL, Error> {
        let a = AVFragmentedAsset(url: j.source, options: nil)
        do {
            let d = try await a.load(.duration).seconds
            guard let video = try await a.loadTracks(withMediaType: .video).first else { throw ExportError(errorDescription: L("영상 트랙 없음")) }
            let m = j.marker
            guard let r = ClipMath.range(ClipMarker(time: j.range.lowerBound, end: j.range.upperBound, category: m.category),
                                         pre: 0, post: 0, duration: d) else { throw ExportError(errorDescription: L("마커가 파일 밖에 있습니다")) }
            let folder = clips(of: j.source)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let size = (try? FileManager.default.attributesOfItem(atPath: j.source.path)[.size] as? NSNumber)?.int64Value ?? 0
            if let need = ClipMath.shortage(file: size, clip: r.upperBound - r.lowerBound, duration: d, free: DiskSpace.freeBytes(at: folder.path), reserve: reserve) {
                throw ExportError(errorDescription: Lf("디스크 공간이 부족합니다 (%@ GB 필요)", "\((need + 999_999_999) / 1_000_000_000)"))
            }
            let ext = j.vertical ? "mp4" : (j.source.pathExtension.lowercased() == "mp4" ? "mp4" : "mov")
            let name = ClipMath.fileName(recording: j.source.deletingPathExtension().lastPathComponent, category: m.label ?? "",
                                         time: m.time, note: m.note, ext: ext)
            var out = folder.appendingPathComponent(name)
            var n = 2
            while FileManager.default.fileExists(atPath: out.path) {      // never overwrite an earlier export
                out = folder.appendingPathComponent((name as NSString).deletingPathExtension + "_\(n).\(ext)"); n += 1
            }
            let preset = j.vertical ? AVAssetExportPresetHighestQuality : AVAssetExportPresetPassthrough
            guard let s = AVAssetExportSession(asset: a, presetName: preset) else { throw ExportError(errorDescription: L("내보내기를 시작할 수 없습니다")) }
            s.outputURL = out
            s.outputFileType = ext == "mp4" ? .mp4 : .mov
            s.timeRange = CMTimeRange(start: CMTime(seconds: r.lowerBound, preferredTimescale: 600),
                                      end: CMTime(seconds: r.upperBound, preferredTimescale: 600))
            if j.vertical {
                let size = try await video.load(.naturalSize)
                let frame = try await video.load(.minFrameDuration)
                let crop = ClipMath.verticalCrop(width: size.width, height: size.height, x: j.cropX)
                let vc = AVMutableVideoComposition()
                vc.renderSize = CGSize(width: crop.width, height: size.height)
                vc.frameDuration = frame.isNumeric && frame.seconds > 0 ? frame : CMTime(value: 1, timescale: 30)
                let ins = AVMutableVideoCompositionInstruction()
                ins.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: d, preferredTimescale: 600))
                let li = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
                li.setTransform(CGAffineTransform(translationX: -crop.origin, y: 0), at: .zero)
                ins.layerInstructions = [li]
                vc.instructions = [ins]
                s.videoComposition = vc
            }
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                if !stop.start(s, done: { c.resume() }) { c.resume() }
            }
            guard s.status == .completed else {
                try? FileManager.default.removeItem(at: out)
                throw s.error ?? ExportError(errorDescription: L("내보내기 실패"))
            }
            return .success(out)
        } catch { return .failure(error) }
    }

    func revealExports() {
        if let e = lastExport { NSWorkspace.shared.activateFileViewerSelecting([e]) }
        else if let u = url {
            let f = Self.clips(of: u)
            NSWorkspace.shared.open(FileManager.default.fileExists(atPath: f.path) ? f : u.deletingLastPathComponent())
        }
    }

    /// Markers for an editor, next to the recording: "<name> markers.fcpxml" (Final Cut Pro) or ".xml" (Premiere / Resolve).
    func exportEditMarkers(premiere: Bool, reveal: Bool = true) {
        guard let u = url else { return }
        let media = EditMarkers.Media(url: u, duration: duration, fps: fps, width: Int(videoSize.width), height: Int(videoSize.height))
        let ms = markers.map(labelled)
        let text = premiere ? EditMarkers.xmeml(media, markers: ms) : EditMarkers.fcpxml(media, markers: ms)
        let out = u.deletingLastPathComponent().appendingPathComponent(u.deletingPathExtension().lastPathComponent + " markers." + (premiere ? "xml" : "fcpxml"))
        do {
            try text.write(to: out, atomically: true, encoding: .utf8)
            message = Lf("저장됨: %@", out.lastPathComponent)
            if reveal { NSWorkspace.shared.activateFileViewerSelecting([out]) }
        } catch {
            message = Lf("내보내기 실패: %@", error.localizedDescription)
        }
    }

    /// Test hook (ClipStudioTest): Value=state|live|play|seek:<s>|mark:<category>|cat:<name>[,<colour>[,range]]|playall|open:<file>|away:<item>|air[:<item>]|item[:play,restart,next,previous,<s>]|export|export916|fcpxml|xmeml — the answer is the state.
    func test(_ value: String) -> String? {
        let v = value.lowercased()
        if v == "live" { toLive() }
        else if v.hasPrefix("open:") { open(URL(fileURLWithPath: String(value.dropFirst(5)))) }
        else if v.hasPrefix("away:") { sendToItem(markers, name: String(value.dropFirst(5)), startOnAir: true, away: true, pre: 1, post: 1) }
        else if v == "play" { playPause() }
        else if v.hasPrefix("seek:"), let t = Double(v.dropFirst(5)) { seek(t) }
        else if v.hasPrefix("mark:"), let c = ClipCategories.find(String(value.dropFirst(5)), in: categories) { addMarker(c, inPoint: nil) }
        else if v.hasPrefix("cat:") {                   // cat:<name>,<colour>[,range] = add or change, cat:<name> = delete, cat:reset
            let a = value.dropFirst(4).split(separator: ",").map(String.init), old = a.first.flatMap { ClipCategories.find($0, in: categories) }
            if v == "cat:reset" { resetCategories() }
            else if a.count == 1, let old { deleteCategory(old.id) }
            else if a.count > 1 { saveCategory(ClipCategory(id: old?.id ?? Int.random(in: 1_000...999_999_999), name: a[0], color: a[1], range: a.count > 2)) }
        }
        else if v == "playall" { playSequence(markers, pre: 1, post: 1) }
        else if v == "air" || v.hasPrefix("air:") {     // an item with that name: added to it
            let name = v == "air" ? "Test" : String(value.dropFirst(4))
            sendToItem(markers, name: name, group: v == "air" ? nil : airItems().first { $0.name == name }?.id, startOnAir: true, pre: 1, post: 1)
        }
        else if v.hasPrefix("item") {                   // the bar under the monitors, of the item input's player
            guard let e = engine, let p = Self.airPlayer(e) else { return "No player" }
            switch v.dropFirst(5) {
            case "play": p.transportPlay()
            case "restart": p.transportRestart()
            case "next": p.transportNext()
            case "previous": p.transportPrevious()
            case let s: if let t = Double(s) { p.transportSeek(t) }
            }
            guard let t = p.transport else { return "no item" }
            return String(format: "%@ %d/%d elapsed=%.2f remaining=%.2f running=%@ paused=%@ live=%@", t.item.name, t.item.index + 1, t.item.cues.count,
                          t.elapsed ?? -1, t.remaining ?? -1, "\(t.running)", "\(t.paused)", p.liveCue?.displayName ?? "-")
        }
        else if v == "export" || v == "export916" { export(markers, pre: 2, post: 2, vertical: v == "export916", cropX: 0.5) }
        else if v == "fcpxml" || v == "xmeml" { exportEditMarkers(premiere: v == "xmeml", reveal: false) }
        let st = markers.map { exportStatus[$0.id] ?? "-" }.joined(separator: "|")
        return "categories=\(categories.map { "\($0.name)/\($0.color)\($0.range ? "/range" : "")" }.joined(separator: "|")) markers=\(markers.map { "\(labelled($0).label ?? "")@\(ClipMath.clock($0.time))" }.joined(separator: "|")) "
            + String(format: "time=%.2f dur=%.2f rate=%.1f growing=%@ part=%d/%d msg=%@ export=%@", time, duration, player.rate, "\(growing)",
                      sequence.isEmpty ? 0 : sequenceIndex + 1, sequence.count, message, st)
            + (viaMain ? " link=" + ClipLink.mirror.state.recordings.map { "\($0.file):\(ClipLink.mirror.found[$0.file] == nil ? "missing" : "found")" }.joined(separator: "|") : "")
    }
}

/// Mac link: signs Clip Studio up, both sides.
@MainActor enum ClipLink {
    static let mirror = ClipMirror(link: MacLink.shared)
    private static let host = ClipHost(state: { ClipStudio.shared.linkState() }, take: { ClipStudio.shared.takeLinked($0, $1) })
    static func join() {
        MacLink.shared.add(host: host, for: .clips)
        MacLink.shared.add(mirror: mirror, for: .clips)
    }
}
