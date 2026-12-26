import Foundation
import QuartzCore
import AVFoundation

/// Audio Player: a music player whose sound is one mixer strip (input "Audio Player"). Plays the track list on two
/// private decks (plain FFmpeg inputs, not in the input list, as Video Cue does) so the next track can crossfade in.
/// Play order rules: AudioPlayerLogic.swift. Main thread, except `pumpAudio` (render thread or, with
/// `audioOwnClock`, the audio clock thread; under `lock`). Files open on a queue per disk, never on the main thread
/// (a NAS file must not stall the UI), and the next track is opened a few seconds before its crossfade.
/// Nothing starts by itself: loading a project or adding files never plays.
/// 2.9.6: PR #133 by otiumvisuals; open off main, own-clock path, one input only.
final class AudioPlayerEngine: ObservableObject {
    static let shared = AudioPlayerEngine()
    private init() {}

    /// Playlists and settings (saved in the project).
    @Published var doc = AudioPlayerDoc() {
        didSet {
            if let c = current, !doc.allTracks.contains(where: { $0.id == c }) { stop() }   // the playing track was removed
            syncOrder()
            checkFiles()
        }
    }
    /// The playlist the track on air comes from (its order decides what's next, whichever tab is shown).
    private var playingList: UUID?
    /// The track on air (playing or paused); nil = stopped.
    @Published private(set) var current: UUID?
    @Published private(set) var paused = false
    /// The track the play key starts when stopped (a click selects it).
    @Published var selected: UUID?
    /// Position and length, in their own object: only the time display redraws 20×/s, not the list.
    let clock = AudioPlayerClock()
    private(set) var position: Double { get { clock.position } set { if clock.position != newValue { clock.position = newValue } } }
    private(set) var duration: Double { get { clock.duration } set { if clock.duration != newValue { clock.duration = newValue } } }
    /// MediaProbe verdict per file (an unusable file is skipped, never opened).
    @Published private(set) var checks: [String: MediaProbe.Verdict] = [:]
    /// Track lengths for the list (read from the file headers off the main thread).
    @Published private(set) var lengths: [String: Double] = [:]

    var playing: Bool { current != nil && !paused }
    func track(_ id: UUID?) -> AudioTrack? { id.flatMap { i in doc.allTracks.first { $0.id == i } } }
    /// The selection if it is in the shown playlist.
    private var shownSelection: UUID? { selected.flatMap { s in doc.tracks.contains { $0.id == s } ? s : nil } }
    /// What plays after the current track (or what ▶ starts when stopped).
    var upNext: UUID? {
        guard current != nil else { return shownSelection ?? order.first }
        return AudioPlayOrder.next(after: current, in: order, repeatMode: doc.repeatMode, manual: false)
    }

    // MARK: Keys

    /// ▶ / ⏸: start the selected (or first) track, pause, or resume.
    func togglePlay() {
        if current == nil { play(shownSelection ?? order.first) } else if paused { resume() } else { pause() }
    }

    /// Plays `id` now: crossfades from the track on air, or starts from silence.
    /// `auto` = the end of the previous track (skipping a bad file then follows repeat off: no wrap-around).
    func play(_ id: UUID?, auto: Bool = false) {
        guard var id else { return }
        // the track's playlist becomes the one that plays (its order: next / previous / shuffle)
        if let l = doc.lists.first(where: { $0.tracks.contains { $0.id == id } })?.id, l != playingList {
            playingList = l
            syncOrder()
        }
        // skip files that are gone or failed the check (at most once round the list)
        for _ in 0..<order.count {
            guard let t = track(id) else { return }
            if !isUnusable(t.path) { break }
            guard let n = AudioPlayOrder.next(after: id, in: order, repeatMode: auto ? doc.repeatMode : .all, manual: true),
                  n != id else { if auto { stop() }; return }
            id = n
        }
        guard let t = track(id) else { return }
        AudioPlayerEngine.ensureInput?()
        let wasStopped = current == nil
        let old: Int?, d: Int
        if pendingOpen, let l = live {
            // the last track is still opening: this one takes its place (and replaces what it was replacing)
            old = pendingOld; d = l
        } else {
            old = live.flatMap { decks[$0] != nil ? $0 : nil }
            // the deck not on air; from stopped a free one, so a deck still fading out after ■ isn't cut (a click)
            d = live.map { 1 - $0 } ?? (decks[0] == nil ? 0 : decks[1] == nil ? 1 : 0)
        }
        let fade = old == nil || paused ? 0.02 : max(0.02, doc.crossfade)
        let wasPaused = paused
        openGen &+= 1
        let gen = openGen
        close(deck: d)
        if let p = prepared, p.id == id, p.deck == d, p.path == t.path {
            prepared = nil
            install(p.input, deck: d, old: old, fade: fade, oldFade: wasPaused ? 0.02 : fade)
        } else {
            dropPrepared()
            pendingOpen = true
            pendingOld = old
            open(t.path, deck: d) { [weak self] input in
                guard let self else { return }
                guard gen == self.openGen else { self.closeLater(input); return }   // another track (or ■) came first
                self.pendingOpen = false
                self.install(input, deck: d, old: old, fade: fade, oldFade: wasPaused ? 0.02 : fade)
            }
        }
        live = d
        advanced = false
        current = id
        selected = id
        if wasStopped && doc.shuffle { reorder() }       // the shuffle starts with this track: every other one still follows
        paused = false
        position = 0
        duration = 0
        startTimer()
    }

    /// The opened deck goes on air: it fades in, the one it replaces fades out (both from now, so a slow open
    /// never shortens the crossfade). Paused meanwhile: it waits silent, ▶ fades it in.
    private func install(_ input: FFmpegInput, deck d: Int, old: Int?, fade: Double, oldFade: Double) {
        let now = CACurrentMediaTime()
        close(deck: d)
        lock.lock()
        decks[d] = input
        fades[d] = paused ? Fade(from: 0, to: 0, start: now, seconds: 0) : Fade(from: 0, to: 1, start: now, seconds: fade)
        if let o = old, o != d, decks[o] != nil {
            fades[o] = Fade(from: fades[o]?.level(at: now) ?? 1, to: 0, start: now, seconds: oldFade)
        }
        lock.unlock()
        if let o = old, o != d, decks[o] != nil { closing[o] = now + oldFade }
        if !paused { input.playing = true }
        startTimer()
    }

    func pause() {
        guard let d = live, !paused else { return }
        if pendingOpen, let o = pendingOld, o != d, decks[o] != nil {
            // paused while the next track opens: the one it replaces fades out now (it would play on)
            setFade(o, to: 0, seconds: 0.05)
            closing[o] = CACurrentMediaTime() + 0.05
            pendingOld = nil
        }
        // in the middle of a crossfade: the track that is fading out stops too (it went on for the rest of the crossfade)
        if let end = closing[1 - d], decks[1 - d] != nil {
            setFade(1 - d, to: 0, seconds: 0.05)
            closing[1 - d] = min(end, CACurrentMediaTime() + 0.05)
        }
        setFade(d, to: 0, seconds: 0.05)
        pauseAt = CACurrentMediaTime() + 0.05
        paused = true
    }

    func resume() {
        guard let d = live, paused else { return }
        pauseAt = nil
        decks[d]?.playing = true
        setFade(d, to: 1, seconds: 0.05)
        paused = false
    }

    /// ■: a quick fade (no click), then both decks close. The selection stays on the stopped track.
    func stop() {
        openGen &+= 1            // a track still opening never comes on air
        pendingOpen = false
        dropPrepared()
        let now = CACurrentMediaTime()
        for d in 0..<2 where decks[d] != nil {
            setFade(d, to: 0, seconds: 0.3)
            closing[d] = now + 0.3
        }
        live = nil
        current = nil
        playingList = nil
        syncOrder()          // stopped: ▶ plays from the shown playlist
        paused = false
        pauseAt = nil
        position = 0
        duration = 0
    }

    /// ⏭ (crossfades like the end of a track; at the end of the list with repeat off nothing happens).
    func next() {
        guard current != nil else { selected = AudioPlayOrder.next(after: selected, in: order, repeatMode: .all, manual: true); return }
        if let n = AudioPlayOrder.next(after: current, in: order, repeatMode: doc.repeatMode, manual: true) { play(n) }
    }

    /// ⏮: restart the track (more than 3 s in), or the one before.
    func previous() {
        guard current != nil else { selected = AudioPlayOrder.previous(before: selected, position: 0, in: order, repeatMode: .all); return }
        guard let p = AudioPlayOrder.previous(before: current, position: position, in: order, repeatMode: doc.repeatMode) else { return }
        if p == current { seek(0) } else { play(p) }
    }

    func seek(_ seconds: Double) {
        guard let d = live, let deck = decks[d] else { return }
        deck.seek(seconds: max(0, min(seconds, max(0, duration - 0.1))))
        position = seconds
        advanced = false
    }

    // MARK: List

    // MARK: Playlists (tabs: click = show, ▶ from stopped plays from it; what plays keeps playing)

    func showList(_ k: Int) { if doc.lists.indices.contains(k) { doc.shown = k } }
    func addList(name: String) { doc.lists.append(AudioPlaylist(name: name)); doc.shown = doc.lists.count - 1 }
    func renameList(_ k: Int, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        if doc.lists.indices.contains(k), !n.isEmpty { doc.lists[k].name = n }
    }
    /// The last playlist stays; removing the one that plays stops it (fade).
    func removeList(_ k: Int) { doc.removeList(k) }
    func saveList(_ k: Int, to url: URL) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(doc.lists[k]).write(to: url, options: .atomic)
    }
    /// A saved playlist as a new tab (new ids: the same file opened twice is two lists).
    func openList(from url: URL) throws {
        var l = try JSONDecoder().decode(AudioPlaylist.self, from: Data(contentsOf: url))
        l.id = UUID()
        l.tracks = l.tracks.map { AudioTrack(path: $0.path) }
        if l.name.isEmpty { l.name = url.deletingPathExtension().lastPathComponent }
        doc.lists.append(l)
        doc.shown = doc.lists.count - 1
    }

    func add(paths: [String], at index: Int? = nil) {
        let new = paths.map { AudioTrack(path: $0) }
        guard !new.isEmpty else { return }
        let i = min(max(0, index ?? doc.tracks.count), doc.tracks.count)
        doc.tracks.insert(contentsOf: new, at: i)
        if selected == nil { selected = new[0].id }
    }

    func remove(_ ids: Set<UUID>) {
        doc.tracks.removeAll { ids.contains($0.id) }
        if let s = selected, ids.contains(s) { selected = nil }
    }

    func move(_ from: IndexSet, to: Int) { doc.tracks.move(fromOffsets: from, toOffset: to) }

    /// Loads a project's player: stopped, nothing plays.
    func load(_ new: AudioPlayerDoc?) {
        stop()
        doc = new ?? AudioPlayerDoc()
        reorder()
        selected = doc.tracks.first?.id
    }

    /// API: AudioPlayerAdd (Value = file or folder) / Play / Pause / PlayPause / Stop / Next / Previous. nil = done, else the error.
    func api(_ fn: String, _ value: String = "", listed: [String]? = nil) -> String? {
        // 3.0.2: the same folder rule as Video Cue, before anything is listed (`listed` = checked already)
        if fn == "audioplayeradd", listed == nil, !APIProcessor.remotePathOK(value) {
            return "From another device only files in Movies, Pictures, Music, Desktop, Downloads or an external disk"
        }
        // 2.9.6: APIProcessor.perform (HTTP/TCP, Companion, scripts) runs on main, so a folder was listed there.
        // List it on a background queue; wait up to 0.2 s so the usual answer (and "No audio file") stays the
        // same, else answer now and add the tracks when the listing is done (a slow NAS never stalls main).
        if fn == "audioplayeradd", listed == nil, Thread.isMainThread {
            let url = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
            let box = ListingBox(), done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let found = AudioPlayOrder.audioFiles(in: [url])
                if box.finish(found) {
                    DispatchQueue.main.async {
                        if let err = self?.api(fn, value, listed: found) { AppLog.error("AudioPlayerAdd (slow folder): \(err)") }
                    }
                }
                done.signal()
            }
            if done.wait(timeout: .now() + 0.2) == .success || box.giveUp() != nil, let found = box.result {
                return api(fn, value, listed: found)
            }
            AppLog.info("AudioPlayerAdd: listing \(url.lastPathComponent) in the background (slow folder)")
            return nil
        }
        // a folder is listed before the hop: a NAS folder must not stall the main thread
        let paths = listed ?? (fn == "audioplayeradd" ? AudioPlayOrder.audioFiles(in: [URL(fileURLWithPath: (value as NSString).expandingTildeInPath)]) : [])
        // the HTTP/TCP API calls in on its own queues; the decks belong to the main thread
        guard Thread.isMainThread else { return DispatchQueue.main.sync { api(fn, value, listed: paths) } }
        switch fn {
        case "audioplayeradd":          // Value = an audio file or a folder (its audio files by name)
            guard !paths.isEmpty else { return "No audio file at \(value)" }
            add(paths: paths)
        case "audioplayerplay":         // Value = track number in the shown playlist (1 = first); empty = play / resume
            if let n = apiInt(value.trimmingCharacters(in: .whitespaces)) {
                guard doc.tracks.indices.contains(n - 1) else { return "No track \(n) in \(doc.lists[doc.shown].name)" }
                play(doc.tracks[n - 1].id)
            } else if current == nil { play(shownSelection ?? order.first) } else if paused { resume() }
        case "audioplayerpause": pause()
        case "audioplayerplaypause": togglePlay()
        case "audioplayerstop": stop()
        case "audioplayernext": next()
        case "audioplayerprevious": previous()
        default: return "Unknown Audio Player function"
        }
        return nil
    }

    /// AudioPlayerAdd's background listing: whoever comes second (the listing, or main giving up) knows it.
    private final class ListingBox: @unchecked Sendable {
        private let lock = NSLock()
        private var found: [String]?
        private var abandoned = false
        var result: [String]? { lock.lock(); defer { lock.unlock() }; return found }
        /// Listing done. True = main already gave up, so the caller adds the tracks itself.
        func finish(_ f: [String]) -> Bool { lock.lock(); defer { lock.unlock() }; found = f; return abandoned }
        /// Main stops waiting. Non-nil = the listing finished just in time after all.
        func giveUp() -> [String]? { lock.lock(); defer { lock.unlock() }; abandoned = found == nil; return found }
    }

    /// Set by SwitcherEngine: adds the "Audio Player" input when the first track starts and there is none.
    static var ensureInput: (() -> Void)?

    // MARK: Decks

    private let lock = NSLock()
    private var decks: [InputSource?] = [nil, nil]
    private var fades: [Fade?] = [nil, nil]          // read by the render thread under `lock`
    private var closing: [Double?] = [nil, nil]      // close the deck at this time (faded out)
    private var live: Int?                           // the deck on air
    private var advanced = false                     // the next track already started for this one
    private var pauseAt: Double?
    private var order: [UUID] = []
    private var timer: Timer?
    private let closeQueue = DispatchQueue(label: "audioplayer.close", qos: .userInitiated)
    /// bumped by every play / stop: an open that finishes after a newer request is closed again
    private var openGen: UInt64 = 0
    private var pendingOpen = false
    private var pendingOld: Int?           // the deck the opening track replaces
    /// the next track, opened (paused) a few seconds before its crossfade so it starts on time
    private var prepared: (deck: Int, id: UUID, path: String, input: FFmpegInput)?
    private var preparing = false
    private var prepGen: UInt64 = 0
    /// seconds before the crossfade the next track is opened
    private static let prepareLead: Double = 6

    /// The playlist whose order counts: the playing one, else the shown one.
    private var orderTracks: [AudioTrack] {
        if let p = playingList, let l = doc.lists.first(where: { $0.id == p }) { return l.tracks }
        return doc.tracks
    }
    private var orderKey: ([UUID], Bool) = ([], false)

    /// Rebuilds the order only when its playlist's tracks or shuffle changed (a reshuffle on every edit would jump).
    private func syncOrder() {
        let key = (orderTracks.map(\.id), doc.shuffle)
        if key != orderKey { reorder() }
    }

    private func reorder() {
        var rng = SystemRandomNumberGenerator()
        let ids = orderTracks.map(\.id)
        orderKey = (ids, doc.shuffle)
        order = AudioPlayOrder.order(ids, shuffle: doc.shuffle, first: current, using: &rng)
    }

    private func isUnusable(_ path: String) -> Bool {
        if case .unusable? = MediaProbe.cached(path) { return true }
        return false
    }

    private func checkFiles() {
        for t in doc.allTracks where checks[t.path] == nil {
            let path = t.path
            checks[path] = MediaProbe.cached(path) ?? .usable("")       // asked once; the answer replaces it
            MediaProbe.check(path) { [weak self] v in if self?.checks[path] != v { self?.checks[path] = v } }
            Task.detached { [weak self] in
                if !FileManager.default.fileExists(atPath: path) {      // off the main thread (a sleeping disk / NAS)
                    let why = L("파일이 없습니다")
                    await MainActor.run { self?.checks[path] = .unusable(why) }
                    return
                }
                guard let d = try? await AVURLAsset(url: URL(fileURLWithPath: path)).load(.duration), d.seconds.isFinite else { return }
                await MainActor.run { self?.lengths[path] = d.seconds }
            }
        }
    }

    private func setFade(_ d: Int, to: Double, seconds: Double) {
        let now = CACurrentMediaTime()
        lock.lock()
        fades[d] = Fade(from: fades[d]?.level(at: now) ?? 0, to: to, start: now, seconds: seconds)
        lock.unlock()
    }

    /// Opens `path` paused off the main thread (FFmpeg open + probe can block for seconds on a NAS), one after another per disk; `done` runs on the main thread with the opened deck.
    private func open(_ path: String, deck d: Int, _ done: @escaping (FFmpegInput) -> Void) {
        var cfg = InputConfig(kind: .media, name: "Audio Player \(d + 1)")
        cfg.url = path
        cfg.loop = false             // a track ends (InputConfig loops by default); repeat is the player's job
        let deck = FFmpegInput(config: cfg)
        deck.playing = false
        VolumeQueues.tracks.async(path) {
            deck.start()
            DispatchQueue.main.async { done(deck) }
        }
    }

    /// Silent at once; the decoder closes off the main thread (it can block).
    private func close(deck d: Int) {
        closing[d] = nil
        lock.lock(); let old = decks[d]; decks[d] = nil; fades[d] = nil; lock.unlock()
        if let old { closeLater(old) }
    }

    /// Closes a deck off the main thread, a little later: the render / audio clock thread may still hold the
    /// block's copy of `decks`, and the last release (deinit) must not happen on it.
    /// 2.9.6: the final release is always on closeQueue: after stop(), one more hop, and only once nothing else
    /// (a render / audio thread's copy of `decks`) still holds the deck — checked every 0.1 s, at most 2 s,
    /// then released here anyway (logged) so a leaked reference can't keep it forever.
    private func closeLater(_ deck: InputSource) {
        let hold = DeckHold(deck)
        let q = closeQueue
        q.asyncAfter(deadline: .now() + 0.25) {
            hold.deck?.stop()
            q.async { Self.release(hold, on: q, tries: 0) }
        }
    }

    private final class DeckHold: @unchecked Sendable {     // closeQueue only
        var deck: InputSource?
        init(_ d: InputSource) { deck = d }
    }

    private static func release(_ hold: DeckHold, on q: DispatchQueue, tries: Int) {
        if isKnownUniquelyReferenced(&hold.deck) || tries >= 20 {
            if tries >= 20 { AppLog.info("Audio Player: a closed deck is still referenced after 2 s; released on its close queue") }
            hold.deck = nil                                  // deinit here, on closeQueue
            return
        }
        q.asyncAfter(deadline: .now() + 0.1) { release(hold, on: q, tries: tries + 1) }
    }

    private func dropPrepared() {
        prepGen &+= 1
        preparing = false
        if let p = prepared { prepared = nil; closeLater(p.input) }
    }

    /// Opens the track after the current one on the free deck, paused, before its crossfade is due.
    private func prepareNext(free f: Int) {
        guard !preparing, prepared == nil, decks[f] == nil, closing[f] == nil,
              let n = AudioPlayOrder.next(after: current, in: order, repeatMode: doc.repeatMode, manual: false),
              let t = track(n), !isUnusable(t.path) else { return }
        preparing = true
        let gen = prepGen
        open(t.path, deck: f) { [weak self] input in
            guard let self else { return }
            guard gen == self.prepGen else { self.closeLater(input); return }
            self.preparing = false
            self.prepared = (f, n, t.path, input)
        }
    }

    private func startTimer() {
        guard timer == nil else { return }
        // 10×/s while a deck is open (the time display and the crossfade start); nothing per video frame
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 10×/s: position, opening and crossfading into the next track before the end, closing faded decks.
    private func tick() {
        let now = CACurrentMediaTime()
        for d in 0..<2 { if let c = closing[d], now >= c { close(deck: d) } }
        if let p = pauseAt, now >= p, let d = live { decks[d]?.playing = false; pauseAt = nil }
        if let d = live, let deck = decks[d], !paused {
            deck.pollPosition()
            position = deck.position
            duration = deck.duration
            let ended = !deck.playing && deck.duration > 0
            let xfStart = AudioPlayOrder.crossfadeStart(duration: deck.duration, crossfade: doc.crossfade)
            if !advanced && deck.position >= xfStart - Self.prepareLead { prepareNext(free: 1 - d) }
            // the next track crossfades in before the end (once per track)
            if !advanced && (ended || deck.position >= xfStart) {
                advanced = true
                if let n = AudioPlayOrder.next(after: current, in: order, repeatMode: doc.repeatMode, manual: false) { play(n, auto: true) }
            }
            // nothing came after it (end of the list, repeat off): stopped once the track really ended
            if ended && live == d {
                stop()
                selected = order.first
            }
        }
        if decks.allSatisfy({ $0 == nil }) && !pendingOpen { timer?.invalidate(); timer = nil }
    }

    // MARK: Render thread

    // render / audio clock thread only (fixed buffers: no allocation per block)
    private static let maxFrames = AudioMixer.rate
    private let deckBuf = UnsafeMutablePointer<Float>.allocate(capacity: AudioPlayerEngine.maxFrames * 2)
    private let mixBuf = UnsafeMutablePointer<Float>.allocate(capacity: AudioPlayerEngine.maxFrames * 2)
    /// the render loop and the audio clock thread could both pump for a moment while `audioOwnClock` switches:
    /// the second one skips that block instead of sharing the buffers
    private let pumpLock = NSLock()

    /// The player's sound into the Audio Player input's ring (2.9.6: one ring, so a second input can't double
    /// it), every deck at its (equal-power) fade level, ramped across the block. Always exactly `frames`, silence
    /// when idle, so the mixer channel never starves. Also with no input: the decks never back up.
    func pumpAudio(into ring: AudioRing?, frames: Int) {
        guard frames > 0, frames <= Self.maxFrames, pumpLock.try() else { return }
        defer { pumpLock.unlock() }
        let now = CACurrentMediaTime(), dt = Double(frames) / Double(AudioMixer.rate)
        lock.lock(); let ds = decks, fs = fades; lock.unlock()
        mixBuf.initialize(repeating: 0, count: frames * 2)
        for d in 0..<2 {      // read each deck once
            guard let deck = ds[d] else { continue }
            let got = deck.audio.read(into: deckBuf, frames: frames, diagnose: false)
            let a = Float(sin((fs[d]?.level(at: now) ?? 0) * .pi / 2)), b = Float(sin((fs[d]?.level(at: now + dt) ?? 0) * .pi / 2))
            guard got > 0, a > 0 || b > 0 else { continue }
            for k in 0..<got {
                let g = a + (b - a) * Float(k) / Float(frames)
                mixBuf[2 * k] += deckBuf[2 * k] * g
                mixBuf[2 * k + 1] += deckBuf[2 * k + 1] * g
            }
        }
        ring?.write(UnsafePointer(mixBuf), frames: frames)
    }
}

final class AudioPlayerClock: ObservableObject {
    @Published var position: Double = 0
    @Published var duration: Double = 0
}

/// The mixer input "Audio Player": sound only, whatever the player plays.
final class AudioPlayerInput: InputSource {
    // always a mixer strip: silent until the first track plays
    override func start() { postStatus(Int32(MC_STATE_RUNNING), "Audio Player"); noteAudioTrack(true) }
    override func stop() { audio.clear() }
}
