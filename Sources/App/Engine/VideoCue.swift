import Foundation
import AppKit
import QuartzCore
import CoreVideo
import AVFoundation

/// Video Cue: cue-list playback (window "Video Cue", input "Video Cue"). The show logic is CueMachine
/// (VideoCueLogic.swift); this runs its commands on two private decks — plain FFmpeg/Image inputs that are
/// not in the input list, so they are no tiles, not saved and not mixed on their own. The Video Cue input
/// composes the decks (each faded by its level) on the GPU and sums their sound into one mixer channel.
/// Main thread, except `layers` and `pumpAudio` (render thread, under `lock`).
final class VideoCueEngine: CuePlayerControl {
    /// Player 1: what the API, the module and Companion use when no player is named.
    static var shared: VideoCueEngine { player(1) }

    /// Option (off by default, the old behaviour): a click on a cue also readies it and puts its input on Preview.
    static let clickReadiesKey = "videoCueClickReadies"
    static var clickReadies: Bool { UserDefaults.standard.bool(forKey: clickReadiesKey) }
    /// Option (off by default, the old behaviour): a Video Cue's controls under the Preview / Output monitors.
    static let monitorBarKey = "videoCueMonitorBar"

    /// Cue player `n` (1…), made when first asked for. Each has its own playlists, decks, background and frames;
    /// a Video Cue input shows one player (InputConfig.cuePlayer). Any thread (the render and audio threads ask).
    static func player(_ n: Int) -> VideoCueEngine {
        let n = min(max(1, n), maxPlayers)
        playersLock.lock(); defer { playersLock.unlock() }
        while playerList.count < n { playerList.append(VideoCueEngine(number: playerList.count + 1)) }
        return playerList[n - 1]
    }
    static let maxPlayers = 8
    /// Every player made so far (player 1 first). Any thread.
    static var players: [VideoCueEngine] { playersLock.lock(); defer { playersLock.unlock() }; return playerList }
    private static var playerList: [VideoCueEngine] = []
    private static let playersLock = NSLock()

    /// 1, 2, …: shown as "Video Cue 2" etc.
    let number: Int
    private init(number: Int) { self.number = number }

    /// Media check per file (MediaProbe, a separate process): an unusable file is never opened in HongMix.
    @Published private(set) var checks: [String: MediaProbe.Verdict] = [:]

    /// File lengths of clips in a group (an item's total time), read once per file beside main.
    private var fileSeconds: [String: Double] = [:]
    private var measuring: Set<String> = []
    private func measureItems() {
        for c in list.cues where c.group != nil && c.kind != .still && measuring.insert(c.path).inserted {
            let path = c.path
            Task.detached(priority: .utility) { [weak self] in
                guard let d = try? await AVURLAsset(url: URL(fileURLWithPath: path)).load(.duration).seconds, d.isFinite, d > 0 else { return }
                await MainActor.run { [weak self] in self?.fileSeconds[path] = d }
            }
        }
    }

    private func checkFiles() {
        // stills open through ImageIO, not FFmpeg: the FFmpeg check would refuse HEIC / PDF / PSD that work
        for c in list.cues where c.kind != .still && checks[c.path] == nil {
            let path = c.path
            MediaProbe.check(path) { [weak self] v in if self?.checks[path] != v { self?.checks[path] = v } }
        }
    }

    /// The playlist shown (and the one GO plays from). The other playlists are in `lists`.
    @Published var list = VideoCueList() {
        didSet {
            checkFiles()
            measureItems()
            if switchingList { machine.switchList(list.cues, selected: switchSelection) } else { machine.retarget(list.cues) }
            machine.playThrough = Set((list.groups ?? []).filter(\.playThrough).map(\.id))
            // picture settings of a cue on air apply at once (the render thread reads its copy under the lock)
            lock.lock()
            for d in 0..<2 { if let c = machine.deckCue[d] { looks[d] = c } }
            let ds = decks
            lock.unlock()
            // the repeat key on a cue that plays: its deck loops (or not) from now on
            for d in 0..<2 {
                guard let deck = ds[d], let c = machine.deckCue[d] else { continue }
                let loop = c.endAction == .loop
                if deck.looping != loop { deck.looping = loop }
            }
            if list.background != oldValue.background { applyBackground() }
            if list.frames != oldValue.frames { applyFrames() }
            publish()
        }
    }
    @Published private(set) var selected = 0
    @Published private(set) var live: Int?
    /// The cue (id) each deck holds; it may come from another playlist.
    @Published private(set) var deckCue: [UUID?] = [nil, nil]
    /// The live cue is paused (its Play key shows Pause while it plays).
    @Published private(set) var livePaused = false
    /// The live cue is running or paused (not ended on its last frame): its key is Pause / Play.
    @Published private(set) var liveRunning = false
    /// Every playlist (tabs); `shown` is the one in `list` (kept there while shown).
    @Published private(set) var lists: [VideoCueList] = [VideoCueList()] {
        didSet { while tabIDs.count < lists.count { tabIDs.append(UUID()) } }
    }
    /// Which playlist is which, for an answer that comes later (Mac link): place and name can change. Not saved.
    private(set) var tabIDs = [UUID()]
    var shownTab: UUID? { tabIDs.indices.contains(shown) ? tabIDs[shown] : nil }
    @Published private(set) var shown = 0
    private var listSelection: [Int] = [0]
    private var switchingList = false
    private var switchSelection = 0
    private var paused = [false, false]
    private var pausedBySwitch = false
    // not @Published: they change 20×/s; the window reads them in its 10×/s TimelineView only
    private(set) var positions: [Double] = [0, 0]
    private(set) var durations: [Double] = [0, 0]

    private var machine: CueMachine = {
        var m = CueMachine(cues: [])
        m.skip = { $0.kind != .still && MediaProbe.cached($0.path)?.isUsable == false }   // a failed media check
        return m
    }()
    private let lock = NSLock()
    private var decks: [InputSource?] = [nil, nil]
    private var fades: [Fade?] = [nil, nil]
    private var looks: [VideoCue?] = [nil, nil]  // render thread's copy of each deck's cue (picture, outputs)
    private var background: InputSource?          // the list's fallback picture (under `lock`)
    private var frameDecks: [UUID: InputSource] = [:]   // output id → its frame picture (under `lock`)
    private var frameAreas: [UUID: CGRect] = [:]        // output id → the opening the media goes into (under `lock`)
    private var panicked = false                   // PANIC hides the background too, until the next GO (under `lock`)
    /// Outputs showing the test card instead of the show (window › Outputs).
    @Published private(set) var testCard: Set<UUID> = []
    private var testCardShown: Set<UUID> = []     // render thread's copy (under `lock`)
    private var bars: InputSource?                 // colour bars, made the first time a test card is asked for
    private var fadeOpen = [false, false]        // a fade whose end the machine hasn't heard yet
    private var wasPlaying = [false, false]
    private var startedAt: [Double] = [0, 0]     // stills: when GO showed them
    private var timer: Timer?
    private let closeQueue = DispatchQueue(label: "videocue.close", qos: .userInitiated)

    // MARK: Actions (window, API)

    /// Returns why nothing started (API, Companion), nil = done.
    @discardableResult func go() -> String? {
        if list.cues.indices.contains(machine.selected), case .unusable(let why)? = MediaProbe.cached(list.cues[machine.selected].path),
           list.cues[machine.selected].kind != .still {
            AppLog.warn("Video Cue: GO on \(list.cues[machine.selected].displayName) refused: \(why)")
            if !TestSilence.on { NSSound.beep() }          // the row is struck through with the reason
            return why          // after PANIC the background stays off too: nothing went on air
        }
        setPanicked(false); pausedBySwitch = false
        let cmds = machine.go()
        run(cmds)
        return cmds.contains { if case .play = $0 { true } else { false } } ? nil : "No cue to start"
    }

    /// The live cue (a copy: it may come from another playlist).
    var liveCue: VideoCue? { machine.live.flatMap { machine.deckCue[$0] } }
    /// Where the live cue is in the shown playlist (nil = nothing live, or it comes from another playlist).
    var liveIndex: Int? { liveCue.flatMap { c in list.cues.firstIndex { $0.id == c.id } } }

    /// Pause / play the live cue (video and audio; a still has nothing to pause).
    func togglePause() {
        guard let d = machine.live, let deck = decks[d], let c = machine.deckCue[d], c.kind != .still,
              paused[d] || wasPlaying[d] else { return }      // a cue that reached its end (hold) can't be paused
        paused[d].toggle()
        if !paused[d] { pausedBySwitch = false }
        deck.playing = !paused[d]
        publish()
    }

    /// The switcher's Program changed: a Video Cue input went on air or left it (SwitcherEngine).
    func programChanged(onAir: Bool) {
        if onAir {
            // back on Program after a pause on leaving: it plays on
            if pausedBySwitch, let d = machine.live, paused[d] { pausedBySwitch = false; togglePause(); return }
            pausedBySwitch = false
            // the next cue starts by itself when it asks for that (and nothing plays yet)
            if live == nil, list.cues.indices.contains(selected), list.cues[selected].goOnAir { go() }
            else if nextIsItem { arm() }     // an item the operator starts: its first frame until GO
        } else if let c = liveCue {
            switch c.offAction {
            case .nothing: break
            case .stop: stop()      // the following cue is already next (GO moved the selection on)
            case .pause:
                // an item that played to its end: the input is free for the next one
                if !liveRunning, allLists.lazy.compactMap({ $0.group(of: c) }).first?.item == true { stop(); return }
                if let d = machine.live, !paused[d], c.kind != .still { togglePause(); pausedBySwitch = true }
            }
        }
    }

    /// The list's switch settings for every cue (and for cues added later); one cue can still be set differently.
    func applySwitchSettings(goOnAir: Bool? = nil, offAction: VideoCue.OffAction? = nil) {
        var l = list
        if let g = goOnAir { l.goOnAirDefault = g; for i in l.cues.indices { l.cues[i].goOnAir = g } }
        if let o = offAction { l.offActionDefault = o; for i in l.cues.indices { l.cues[i].offAction = o } }
        list = l
    }
    func stop() { pausedBySwitch = false; run(machine.stop()) }
    /// Black and silent at once — the background too, until the next GO.
    func panic() { setPanicked(true); pausedBySwitch = false; run(machine.panic()) }
    private func setPanicked(_ on: Bool) { lock.lock(); panicked = on; lock.unlock() }
    func next() { machine.next(); publish() }
    func previous() { machine.previous(); publish() }
    func select(_ index: Int) { machine.select(index); publish() }
    /// Readies the selected cue (shown still on its first frame) while nothing is live; see CueMachine.arm.
    func arm() { run(machine.arm()) }

    func add(paths: [String]) { insert(paths: paths, before: nil, group: nil) }

    /// Files dropped or added at a place: before the cue `before` (joining its group), or at the end of `group` / the list.
    func insert(paths: [String], before: UUID?, group: UUID?) {
        let new = paths.map { p -> VideoCue in
            var c = VideoCue(path: p)
            c.goOnAir = list.goOnAirDefault ?? false
            c.offAction = list.offActionDefault ?? .nothing
            return c
        }
        guard !new.isEmpty else { return }
        var l = list
        l.cues.insertCues(new, before: before, group: group); l.joinItems(new.map(\.id))
        list = l
    }

    /// A file at the end of the playlist `tab`, shown or not. false: that playlist is gone.
    func append(_ path: String, to tab: UUID) -> Bool {
        guard let i = tabIDs.firstIndex(of: tab), lists.indices.contains(i) else { return false }
        if i == shown { insert(paths: [path], before: nil, group: nil); return true }
        var c = VideoCue(path: path)
        c.goOnAir = lists[i].goOnAirDefault ?? false
        c.offAction = lists[i].offActionDefault ?? .nothing
        lists[i].cues.append(c)
        return true
    }

    /// Files / cues dropped on the lower half of a cue: right after it, in its group.
    func insert(paths: [String], after anchor: UUID) {
        let new = paths.map { p -> VideoCue in
            var c = VideoCue(path: p)
            c.goOnAir = list.goOnAirDefault ?? false
            c.offAction = list.offActionDefault ?? .nothing
            return c
        }
        if !new.isEmpty { var l = list; l.cues.insertCues(new, after: anchor); l.joinItems(new.map(\.id)); list = l }
    }
    func move(_ ids: [UUID], after anchor: UUID) { moved(ids) { $0.moveCues(ids, after: anchor) } }
    private func moved(_ ids: [UUID], _ change: (inout [VideoCue]) -> Void) {
        var l = list
        let before = Dictionary(l.cues.map { ($0.id, $0.group) }, uniquingKeysWith: { a, _ in a })
        change(&l.cues)
        l.joinItems(l.cues.filter { ids.contains($0.id) && before[$0.id] != $0.group }.map(\.id))
        list = l
    }

    /// Move cues before the cue `before` (joining its group), or to the end of `group` (nil = end of the list).
    func move(_ ids: [UUID], before: UUID?, group: UUID?) { moved(ids) { $0.moveCues(ids, before: before, group: group) } }

    func remove(at index: Int) {
        guard list.cues.indices.contains(index) else { return }
        list.cues.remove(at: index)        // a deck playing it keeps its copy
    }

    func remove(id: UUID) { list.cues.removeAll { $0.id == id } }

    func update(_ cue: VideoCue) { if let k = list.cues.firstIndex(where: { $0.id == cue.id }) { list.cues[k] = cue } }
    func setBackground(_ background: CueBackground?) { list.background = background }
    var tabCount: Int { lists.count }
    func listCueCount(_ index: Int) -> Int { allLists.indices.contains(index) ? allLists[index].cues.count : 0 }
    func checkText(_ cue: VideoCue) -> (ok: Bool, text: String)? {
        switch checks[cue.path] {
        case .usable(let s)?: return (true, s)
        case .unusable(let why)?: return (false, why)
        default: return nil
        }
    }

    // MARK: Groups

    /// A new group; with `cues` given, those cues move into it (at the place of the first one).
    @discardableResult
    func addGroup(name: String, cues ids: [UUID] = []) -> UUID {
        let g = CueGroup(name: name)
        var l = list
        l.groups = (l.groups ?? []) + [g]
        if !ids.isEmpty { l.cues.groupCues(ids, into: g.id) }
        list = l
        return g.id
    }

    func updateGroup(_ id: UUID, _ change: (inout CueGroup) -> Void) {
        guard var gs = list.groups, let i = gs.firstIndex(where: { $0.id == id }) else { return }
        change(&gs[i])
        list.groups = gs
    }

    /// Remove a group; its cues stay where they are, without a group.
    func removeGroup(_ id: UUID) {
        var l = list
        l.groups?.removeAll { $0.id == id }
        if l.groups?.isEmpty == true { l.groups = nil }
        for i in l.cues.indices where l.cues[i].group == id { l.cues[i].group = nil }
        list = l
    }

    /// GO on a group: its first cue (with play-through the rest follows).
    @discardableResult func goGroup(_ id: UUID) -> String? {
        guard let i = list.cues.firstIndex(where: { $0.group == id }) else { return "No cue in this group" }
        select(i); return go()
    }

    /// The group's cues start when the input goes on Program (else they wait for GO).
    func setGroupStart(_ id: UUID, onAir: Bool) {
        var l = list
        for i in l.cues.indices where l.cues[i].group == id { l.cues[i].goOnAir = onAir }
        list = l
    }

    // MARK: Transport (the bar under Preview / Output, the tile): what one GO plays, handled as one video

    /// None of this player's inputs is on air and no transition runs: the picture may change (set by SwitcherEngine).
    static var offAir: (VideoCueEngine) -> Bool = { _ in true }

    /// What plays (or is paused), else what the next GO plays, else what ended last.
    typealias Transport = CueTransportState

    var transport: Transport? {
        let atNext = list.cues.indices.contains(selected)
        if let d = live, liveRunning || !atNext, let c = machine.deckCue[d] {
            let source = allLists.first { l in l.cues.contains { $0.id == c.id } } ?? VideoCueList(cues: [c])
            guard let i = source.cues.firstIndex(where: { $0.id == c.id }) else { return nil }
            return transport(source, i, deck: d, running: liveRunning)
        }
        let armed = machine.armed.flatMap { d in atNext && machine.deckCue[d]?.id == list.cues[selected].id ? d : nil }
        return transport(list, selected, deck: armed, running: false)
    }
    private func transport(_ l: VideoCueList, _ i: Int, deck d: Int?, running: Bool) -> Transport? {
        guard let item = l.item(at: i, seconds: { fileSeconds[$0] }) else { return nil }
        let c = item.cues[item.index]
        let file = d.flatMap { durations[$0] > 0 ? durations[$0] : nil } ?? fileSeconds[c.path]
        let at = d.map { c.kind == .still ? (running ? CACurrentMediaTime() - startedAt[$0] : 0) : positions[$0] - c.inPoint } ?? 0
        let length = c.length(file: file), ended = d != nil && d == live && !running
        return Transport(item: item, running: running, paused: running && livePaused, offset: ended ? length ?? max(0, at) : max(0, at),
                         clipLength: length, clipEnded: ended)
    }

    private var nextIsItem: Bool { list.cues.indices.contains(selected) && list.group(of: list.cues[selected])?.item == true }

    /// The next item waits on its first frame, unless something plays or the input is on air.
    func readyItem() { if live == nil, nextIsItem, Self.offAir(self) { arm() } }

    /// Cue `index` is next; off air it also shows its first frame. What plays, plays on.
    func prepare(_ index: Int) {
        select(index)
        guard !liveRunning, Self.offAir(self) else { return }
        if live != nil { stop() }       // ended on its last frame
        arm()
    }

    /// The Play key: pause / play what is on, else GO; past the end of the list the last item again.
    func transportPlay() {
        if liveRunning { togglePause() }
        else if list.cues.indices.contains(selected) { go() }
        else if let t = transport { jump(t, to: 0); if !liveRunning { go() } }
    }
    /// Ended and on air, jump() plays again by itself; off air it only readies, so GO follows here.
    func transportRestart() { if let t = transport { jump(t, to: 0); if t.clipEnded, Self.offAir(self) { go() } } }
    func transportNext() { if let t = transport, t.item.index + 1 < t.item.cues.count { jump(t, to: t.item.index + 1) } }
    /// Back to the clip's start; in its first two seconds to the clip before it.
    func transportPrevious() { if let t = transport { jump(t, to: max(0, t.item.index - (t.offset < 2 ? 1 : 0))) } }
    func transportSeek(_ seconds: Double) {
        guard let t = transport else { return }
        if let p = t.item.place(at: seconds) { jump(t, to: p.index, offset: p.offset) } else { jump(t, to: t.item.index, offset: seconds) }
    }

    private func jump(_ t: Transport, to k: Int, offset: Double = 0) {
        let c = t.item.cues[k]
        func seek(_ d: Int?) { if let d, c.kind != .still { decks[d]?.seek(seconds: c.inPoint + offset) } }
        if t.running, liveCue?.id == c.id, c.kind != .still { seek(live); return }
        guard let i = list.cues.firstIndex(where: { $0.id == c.id }) else { return }   // it came from another playlist
        // ended and held on air: nothing can be readied there, so it plays again from that place
        guard t.running || (t.clipEnded && !Self.offAir(self)) else {
            prepare(i)
            if offset > 0 { seek(machine.armed) }
            return
        }
        let wasPaused = livePaused
        select(i); go()
        guard liveCue?.id == c.id else { return }       // refused: an unusable file
        if wasPaused { togglePause() }
        if offset > 0 { seek(live) }
    }

    // MARK: Playlists

    /// Show playlist `index`: GO plays from it. What plays keeps playing. Background and frames are shared.
    func showList(_ index: Int) {
        guard lists.indices.contains(index), index != shown else { return }
        storeShown()
        var new = lists[index]
        new.background = list.background
        new.frames = list.frames
        switchSelection = listSelection.indices.contains(index) ? listSelection[index] : 0
        switchingList = true
        shown = index
        list = new
        switchingList = false
    }

    func addList(name: String) {
        storeShown()
        var l = VideoCueList(); l.name = name
        lists.append(l)
        listSelection.append(0)
        showList(lists.count - 1)
    }

    func renameList(_ index: Int, _ name: String) {
        guard lists.indices.contains(index) else { return }
        if index == shown { list.name = name } else { lists[index].name = name }
        storeShown()
    }

    /// Delete a playlist (at least one stays). A cue from it that plays, plays on.
    func removeList(_ index: Int) {
        guard lists.count > 1, lists.indices.contains(index) else { return }
        storeShown()
        let showing = shown
        lists.remove(at: index)
        tabIDs.remove(at: index)
        listSelection.remove(at: index)
        if index == showing {
            let to = min(index, lists.count - 1)
            shown = -1
            showList(to)
        } else if index < showing {
            shown = showing - 1
        }
    }

    /// Every playlist with the shown one's current state (for saving).
    var allLists: [VideoCueList] {
        var l = lists
        if l.indices.contains(shown) { l[shown] = list }
        return l
    }

    /// A file that a playlist here plays must not be deleted.
    func uses(path: String) -> Bool { ([list] + lists).contains { $0.cues.contains { $0.path == path } } }

    private func storeShown() {
        guard lists.indices.contains(shown) else { return }
        lists[shown] = list
        if listSelection.indices.contains(shown) { listSelection[shown] = machine.selected }
    }

    /// Save playlist `index` as a file (cues, groups, settings; the media stay where they are).
    func saveList(_ index: Int, to url: URL) throws {
        let l = allLists.indices.contains(index) ? allLists[index] : list
        var out = l.forFile
        if (out.name ?? "").isEmpty { out.name = listName(index) }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(out).write(to: url)
    }

    /// Load a saved cue list as a new playlist (shown). Returns how many of its media files are missing here.
    @discardableResult
    func loadList(from url: URL) throws -> Int {
        let (l, missing) = try VideoCueEngine.readList(from: url)
        addLoadedList(l, from: url)
        return missing
    }

    /// Any thread: read a saved cue list and count its media files missing on this Mac. Missing media are
    /// looked for next to the file first (a package: the list and its Media folder).
    static func readList(from url: URL) throws -> (VideoCueList, Int) {
        let l = try VideoCueList.read(from: url)
        return (l, l.missingFiles.count)
    }

    /// Main thread: point missing media in every playlist at same-named files in `files` (see `relink`).
    /// `gone`: the media that is missing, looked up off the main thread. Returns (relinked, still missing).
    func relink(using files: [String], gone: Set<String>) -> (Int, Int) {
        storeShown()
        var all = lists, n = 0
        for i in all.indices { n += all[i].relink(using: files, exists: { !gone.contains($0) }) }
        lists = all
        if lists.indices.contains(shown) { list = lists[shown] }
        return (n, lists.reduce(0) { $0 + $1.cues.filter { gone.contains($0.path) }.count })
    }

    /// Any thread: playlist `l` as a package (see `VideoCueList.package`).
    static func package(_ l: VideoCueList, name: String, into folder: URL) throws -> Int {
        try l.package(name: name, into: folder)
    }

    /// Main thread: files (replay clips) at the end of the playlist `name`, made when there is none.
    /// The shown playlist stays shown; nothing plays by itself.
    func addClips(_ paths: [String], toList name: String, note: String = "") {
        guard !paths.isEmpty else { return }
        storeShown()
        let (all, k) = VideoCueList.adding(paths.map { var c = VideoCue(path: $0); c.note = note; return c }, toListNamed: name, in: lists)
        while listSelection.count < all.count { listSelection.append(0) }
        lists = all
        if k == shown { list = lists[k] }
    }

    /// Main thread: clips as an item in the playlist `list` (Clip Studio), or added to the item `group`. What was next
    /// stays next: the director's pick doesn't change when the operator prepares another item.
    func addItem(_ clips: [VideoCue], named name: String, to group: UUID?, startOnAir: Bool, toList list: String) {
        guard !clips.isEmpty else { return }
        storeShown()
        let (all, k) = VideoCueList.addingItem(clips, named: name, to: group, startOnAir: startOnAir, toListNamed: list, in: lists)
        while listSelection.count < all.count { listSelection.append(0) }
        lists = all
        if k == shown { self.list = lists[k]; readyItem() }
    }

    /// Main thread: add a list read by `readList` as a new playlist (shown).
    func addLoadedList(_ l: VideoCueList, from url: URL) {
        storeShown()
        var new = l
        if (new.name ?? "").isEmpty { new.name = url.deletingPathExtension().lastPathComponent }
        lists.append(new)
        listSelection.append(0)
        showList(lists.count - 1)
    }

    func listName(_ index: Int) -> String {
        let n = (index == shown ? list.name : lists[index].name) ?? ""
        return n.isEmpty ? "Cue List \(index + 1)" : n
    }

    /// Opening a project: its own playlists (the first shown), everything off, its first cue next.
    func load(_ new: VideoCueList, lists more: [VideoCueList]? = nil, shown show: Int = 0) {
        let all = (more?.isEmpty == false) ? more! : [new]
        let idx = min(max(0, show), all.count - 1)
        var first = all[idx]
        first.background = new.background
        first.frames = new.frames
        let cmds = machine.replaceList(first.cues)
        let same = list.background == first.background, sameFrames = list.frames == first.frames
        pausedBySwitch = false
        tabIDs = []         // another project: none of them is an old one
        lists = all
        listSelection = Array(repeating: 0, count: all.count)
        shown = idx
        list = first
        if same { applyBackground() }     // the standard background also shows when nothing was chosen
        if sameFrames { applyFrames() }
        run(cmds)
    }

    /// API: VideoCueGo, VideoCueStop, VideoCuePanic, VideoCuePause, VideoCueNext, VideoCuePrevious, VideoCueSelect (Value = cue
    /// number), VideoCueList (Value = playlist), VideoCueGroupGo (Value = group), VideoCueAdd (Value = file path), VideoCueBackground. Returns an error text, nil = done.
    /// The Video Cue inputs (outputs), in input order (set by SwitcherEngine).
    static var inputs: () -> [VideoCueInput] = { [] }
    /// This player's outputs, in input order.
    var outputs: [VideoCueInput] { Self.inputs().filter { $0.player === self } }
    var title: String { VideoCueList.playerTitle(number, input: outputs.first?.name) }

    private func apiGroup(_ value: String) -> CueGroup? {
        let gs = list.groups ?? [], v = value.trimmingCharacters(in: .whitespaces)
        return apiInt(v).flatMap { gs.indices.contains($0 - 1) ? gs[$0 - 1] : nil }
            ?? gs.first { $0.name.caseInsensitiveCompare(v) == .orderedSame }
    }

    func api(_ fn: String, _ value: String) -> String? {
        // the HTTP/TCP API calls in on its own queues; the machine and the decks belong to the main thread
        guard Thread.isMainThread else { return DispatchQueue.main.sync { api(fn, value) } }
        switch fn {
        case "videocuego": return go()
        case "videocuestop": stop()
        case "videocuepanic": panic()
        case "videocuenext": next()
        case "videocueprevious": previous()
        case "videocueselect":
            guard let n = apiInt(value), list.cues.indices.contains(n - 1) else { return "Value=1…\(list.cues.count)" }
            select(n - 1)
        case "videocuebackground":     // Value = none | color,#RRGGBB | image,path | video,path
            let parts = value.split(separator: ",", maxSplits: 1).map(String.init)
            guard let k = parts.first?.lowercased() else { return "Value=none|color,#RRGGBB|image,path|video,path" }
            if k == "none" { list.background = nil; return nil }
            guard parts.count == 2, let kind = CueBackground.Kind(rawValue: k) else { return "Value=none|color,#RRGGBB|image,path|video,path" }
            var b = CueBackground(kind: kind)
            if kind == .color { b.color = parts[1] } else {
                guard APIProcessor.remotePathOK(parts[1]) else { return "From another device only files in Movies, Pictures, Music, Desktop, Downloads or an external disk" }
                if let e = Self.fileCheck(parts[1]) { return e }
                b.path = parts[1]
            }
            list.background = b
        case "videocueframe":          // Value = output number (1 = first Video Cue input),path | output,none
            let parts = value.split(separator: ",", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
            let outs = outputs.map(\.id)
            guard parts.count == 2, let n = apiInt(parts[0]), outs.indices.contains(n - 1) else { return "Value=output,path|none" }
            if parts[1].lowercased() == "none" { list.setFrame(nil, for: outs[n - 1]); return nil }
            guard APIProcessor.remotePathOK(parts[1]) else { return "From another device only files in Movies, Pictures, Music, Desktop, Downloads or an external disk" }
            if let e = Self.fileCheck(parts[1]) { return e }
            // 3.0.1: the frame's transparent area is found by decoding the PNG — beside main, bounded
            let p = parts[1]
            guard let f = SlowDisk.run(key: "frame:" + p, timeout: 1, { CueFrame.detect(p) }) else { return Self.diskSlow }
            list.setFrame(f, for: outs[n - 1])
        case "videocuepause":       // pause / play the live cue
            guard liveCue != nil else { return "Nothing playing" }
            togglePause()
        case "videocuelist":        // Value = playlist number or name
            let v = value.trimmingCharacters(in: .whitespaces)
            guard let k = apiInt(v).map({ $0 - 1 }).flatMap({ lists.indices.contains($0) ? $0 : nil })
                    ?? lists.indices.first(where: { listName($0).caseInsensitiveCompare(v) == .orderedSame }) else {
                return "Value=1…\(lists.count) or a playlist name"
            }
            showList(k)
        case "videocuelistsave":    // Value = file path (.hmcues) — the shown playlist
            guard !value.isEmpty else { return "Value=file path" }
            guard APIProcessor.remotePathOK(value) else { return "From another device only files in Movies, Pictures, Music, Desktop, Downloads or an external disk" }
            // 2.9.4: from another device only a cue list file (.hmcues) — any other file in the media folders
            // (a video, a photo) was overwritten with the list
            if APIProcessor.isRemoteCall, (value as NSString).pathExtension.lowercased() != "hmcues" {
                return "From another device only a .hmcues file"
            }
            do { try saveList(shown, to: URL(fileURLWithPath: (value as NSString).expandingTildeInPath)) } catch { return error.localizedDescription }
        case "videocuelistload":    // Value = file path — a saved cue list as a new playlist
            guard APIProcessor.remotePathOK(value) else { return "From another device only files in Movies, Pictures, Music, Desktop, Downloads or an external disk" }
            guard !value.isEmpty else { return "File not found" }
            let url = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
            let remote = APIProcessor.isRemoteCall
            // 3.0.1: the list file and the check of every cue's media are read beside main (a NAS that stopped
            // answering froze the whole app). Usually in within 1 s, as before; a slower disk adds the playlist
            // when the read is done (logged), instead of holding main.
            typealias Read = Result<(VideoCueList, Int), Error>?
            func finish(_ read: Read) -> String? {
                guard let result = read else { return "File not found" }
                guard let (l, missing) = try? result.get() else { return "Not a cue list file" }
                // 2.9.4: from another device the media inside the list must pass the same check as VideoCueAdd
                if remote {
                    let paths = l.cues.map(\.path) + [l.background?.path ?? ""] + (l.frames ?? [:]).values.map(\.path)
                    guard paths.filter({ !$0.isEmpty }).allSatisfy({ APIProcessor.remotePathOK($0, remote: true) }) else { return "From another device only files in Movies, Pictures, Music, Desktop, Downloads or an external disk" }
                }
                addLoadedList(l, from: url)
                return missing > 0 ? "Loaded; \(missing) media file(s) not found on this Mac" : nil
            }
            let read = SlowDisk.run(key: "list:" + url.path, timeout: 1, late: { (r: Read) in
                if let e = finish(r) { AppLog.warn("VideoCueListLoad (slow disk): \(e)") }
                else { AppLog.info("VideoCueListLoad (slow disk): \(url.lastPathComponent) loaded") }
            }) { () -> Read in
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                return Result { try VideoCueEngine.readList(from: url) }
            }
            guard let read else {
                AppLog.info("VideoCueListLoad: \(url.lastPathComponent) is on a slow disk — added when read")
                return nil
            }
            return finish(read)
        case "videocuelistadd":     // Value = name (shows the new playlist)
            addList(name: value.isEmpty ? "Cue List \(lists.count + 1)" : value)
        case "videocuegroupadd":    // Value = name,first-last (cue numbers in the shown playlist, e.g. Ads,2-4) [,through=0]
            let parts = value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 2 else { return "Value=name,first-last[,0 = no play-through]" }
            let r = parts[1].split(separator: "-").compactMap { apiInt($0) }
            guard let a = r.first, let b = r.last, a >= 1, b >= a, b <= list.cues.count else { return "Cues 1…\(list.cues.count)" }
            let id = addGroup(name: parts[0], cues: list.cues[(a - 1)...(b - 1)].map(\.id))
            if parts.count > 2, parts[2] == "0" { updateGroup(id) { $0.playThrough = false } }
        case "videocueswitch":      // Value = start,on|off  or  leave,nothing|pause|stop — for every cue of the shown list
            let parts = value.lowercased().split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { return "Value=start,on|off or leave,nothing|pause|stop" }
            if parts[0] == "start" { applySwitchSettings(goOnAir: parts[1] == "on" || parts[1] == "1") }
            else if parts[0] == "leave", let o = VideoCue.OffAction(rawValue: parts[1]) { applySwitchSettings(offAction: o) }
            else { return "Value=start,on|off or leave,nothing|pause|stop" }
        case "videocuegroupgo":     // Value = group name (or number) in the shown playlist
            guard let g = apiGroup(value) else { return "Group not found" }
            return goGroup(g.id)
        case "videocueready":       // Value = group name (or number) in the shown playlist: next, on its first frame
            guard let g = apiGroup(value), let i = list.cues.firstIndex(where: { $0.group == g.id }) else { return "Group not found" }
            prepare(i)
        case "videocueadd":
            // 2.9.4: the path check first, so another device can't learn which files exist elsewhere
            guard !value.isEmpty, APIProcessor.remotePathOK(value) else { return value.isEmpty ? "Value=file path" : "From another device only files in Movies, Pictures, Music, Desktop, Downloads or an external disk" }
            guard SlowDisk.exists(value) != false else { return "Value=file path" }   // 3.0.1: bounded; no answer = the loader reports it
            add(paths: [value])
        default: return "Unknown Video Cue function"
        }
        return nil
    }

    /// Remaining seconds of the live cue (nil = nothing live, or a still that holds).
    var remaining: Double? {
        guard let d = live, let cue = machine.deckCue[d] else { return nil }
        if cue.kind == .still { return cue.stillSeconds > 0 ? max(0, cue.stillSeconds - (CACurrentMediaTime() - startedAt[d])) : nil }
        let end = cue.outPoint > 0 ? cue.outPoint : durations[d]
        return end > 0 ? max(0, end - positions[d]) : nil
    }

    /// Playing length of the live cue (out minus in point), for a progress bar next to `remaining`.
    var liveLength: Double? {
        guard let d = live, let cue = machine.deckCue[d] else { return nil }     // decks hold the cue itself (2.6.x)
        if cue.kind == .still { return cue.stillSeconds > 0 ? cue.stillSeconds : nil }
        let end = cue.outPoint > 0 ? cue.outPoint : durations[d]
        return end > 0 ? end - max(0, cue.inPoint) : nil
    }

    // MARK: Running the machine's commands

    private func run(_ cmds: [DeckCommand]) {
        let now = CACurrentMediaTime()
        for c in cmds {
            switch c {
            case let .load(d, c): load(deck: d, cue: c)
            case let .play(d):
                decks[d]?.playing = true
                startedAt[d] = now
                wasPlaying[d] = true
            case let .fade(d, to, seconds):
                lock.lock()
                fades[d] = Fade(from: fades[d]?.level(at: now) ?? 0, to: to, start: now, seconds: seconds)
                lock.unlock()
                fadeOpen[d] = true
            case let .stop(d): close(deck: d)
            }
        }
        if timer == nil {
            let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        publish()
    }

    private func load(deck d: Int, cue: VideoCue) {
        close(deck: d)
        // checked in a separate process: a file that failed (crashes or hangs the decoder) stays out of HongMix.
        // Not checked yet: load at once as before (GO never waits for a check), the check runs in the background.
        if cue.kind != .still {
            switch MediaProbe.cached(cue.path) {
            case .unusable(let why)?:
                AppLog.warn("Video Cue: \(cue.displayName) skipped: \(why)")
                return
            case nil:
                let path = cue.path
                MediaProbe.check(path) { [weak self] v in if self?.checks[path] != v { self?.checks[path] = v } }
            default: break
            }
        }
        var cfg = InputConfig(kind: cue.kind == .still ? .image : .media, name: "Video Cue \(d + 1)")
        cfg.url = cue.path
        cfg.uprightFile = false          // cues have no switch for it and stay as they looked
        cfg.imagePath = cue.path
        cfg.loop = cue.endAction == .loop
        cfg.markIn = cue.inPoint > 0 ? cue.inPoint : -1
        cfg.markOut = cue.outPoint > 0 ? cue.outPoint : -1
        let deck: InputSource = cue.kind == .still ? ImageInput(config: cfg) : FFmpegInput(config: cfg)
        (deck as? ImageInput)?.loadsSynchronously = true     // ready before .play / .fade in the same pass
        deck.playing = false                 // opens on its first frame; .play starts it
        deck.start()
        if cue.inPoint > 0 { deck.seek(seconds: cue.inPoint) }   // marks reach the decoder after it opened
        lock.lock(); decks[d] = deck; fades[d] = nil; looks[d] = cue; lock.unlock()
        fadeOpen[d] = false
        wasPlaying[d] = false
        positions[d] = 0; durations[d] = 0
    }

    /// Black and silent at once; the decoder closes off the main thread (it can block).
    private func close(deck d: Int) {
        paused[d] = false
        lock.lock(); let old = decks[d]; decks[d] = nil; fades[d] = nil; looks[d] = nil; lock.unlock()
        fadeOpen[d] = false
        wasPlaying[d] = false
        if let old { closeQueue.async { old.stop() } }
    }

    func setTestCard(_ on: Bool, output: UUID) {
        if on && bars == nil {
            var cfg = InputConfig(kind: .color, name: "Video Cue test card"); cfg.color = "bars"
            let b = ColorInput(config: cfg); b.start()
            lock.lock(); bars = b; lock.unlock()
        }
        if on { testCard.insert(output) } else { testCard.remove(output) }
        lock.lock(); testCardShown = testCard; lock.unlock()
    }

    /// 3.0.1: the API's file check, bounded (see SlowDisk): nil = there; else the answer for the caller.
    static let diskSlow = "The disk didn't answer in time — try again"
    static func fileCheck(_ path: String) -> String? {
        switch SlowDisk.exists(path) {
        case true?: return nil
        case false?: return "File not found"
        case nil: return diskSlow
        }
    }

    /// (Re)open the background deck: a colour, a still or a looping silent video.
    /// One still per output that has a frame (PNG with transparency, drawn over everything).
    private func applyFrames() {
        lock.lock(); let old = frameDecks; frameDecks = [:]; frameAreas = [:]; lock.unlock()
        closeQueue.async { old.values.forEach { $0.stop() } }
        var fresh: [UUID: InputSource] = [:], areas: [UUID: CGRect] = [:]
        for (k, f) in list.frames ?? [:] {
            // 3.0.1: bounded check (a stuck disk: open it anyway, the loader reports it beside main)
            guard let id = UUID(uuidString: k), SlowDisk.exists(f.path) != false else { continue }
            var cfg = InputConfig(kind: .image, name: "Video Cue frame"); cfg.imagePath = f.path
            let d = ImageInput(config: cfg)
            d.loadsSynchronously = true          // as in 2.6.0: no gap while frames / backgrounds change on air
            d.start()
            fresh[id] = d
            areas[id] = f.area
        }
        lock.lock(); frameDecks = fresh; frameAreas = areas; lock.unlock()
    }

    private func applyBackground() {
        lock.lock(); let old = background; background = nil; lock.unlock()
        if let old { closeQueue.async { old.stop() } }
        // no background chosen: the HongMix mark on a dark gradient (like the launch screen)
        guard let b = list.background ?? MainActor.assumeIsolated({ VideoCueBackdrop.path() }).map({ CueBackground(kind: .image, color: "#000000", path: $0) })
        else { return }
        let deck: InputSource
        switch b.kind {
        case .color:
            var cfg = InputConfig(kind: .color, name: "Video Cue background"); cfg.color = b.color
            deck = ColorInput(config: cfg)
        case .image:
            guard SlowDisk.exists(b.path) != false else { return }
            var cfg = InputConfig(kind: .image, name: "Video Cue background"); cfg.imagePath = b.path
            let img = ImageInput(config: cfg)
            img.loadsSynchronously = true
            deck = img
        case .video:
            guard SlowDisk.exists(b.path) != false else { return }
            var cfg = InputConfig(kind: .media, name: "Video Cue background"); cfg.url = b.path; cfg.loop = true; cfg.uprightFile = false
            deck = FFmpegInput(config: cfg)
        }
        deck.start()
        if b.kind == .video { deck.playing = true }     // media inputs start paused; the tick may not be running
        lock.lock(); background = deck; lock.unlock()
    }

    /// 20×/s: fade ends, deck positions, early fade-out before the end, end of a cue.
    private func tick() {
        let now = CACurrentMediaTime()
        for d in 0..<2 {
            lock.lock(); let deck = decks[d], fade = fades[d]; lock.unlock()
            if fadeOpen[d], let fade, fade.done(at: now) {
                fadeOpen[d] = false
                run(machine.fadeFinished(deck: d))
            }
            guard let deck, let cue = machine.deckCue[d] else { continue }
            if cue.kind == .still {
                if let lead = machine.fadeOutLead(deck: d), cue.stillSeconds > 0, now - startedAt[d] >= cue.stillSeconds - lead {
                    run(machine.nearEnd(deck: d))
                }
                if wasPlaying[d], cue.stillSeconds > 0, now - startedAt[d] >= cue.stillSeconds {
                    wasPlaying[d] = false
                    run(machine.deckEnded(deck: d))
                }
                continue
            }
            deck.pollPosition()
            if positions[d] != deck.position { positions[d] = deck.position }
            if durations[d] != deck.duration { durations[d] = deck.duration }
            let end = cue.outPoint > 0 ? cue.outPoint : deck.duration
            if let lead = machine.fadeOutLead(deck: d), end > 0, end - deck.position <= lead {
                run(machine.nearEnd(deck: d))
            }
            if wasPlaying[d] && !deck.playing && !paused[d] {   // reached the out point / end of the file (not paused)
                wasPlaying[d] = false
                run(machine.deckEnded(deck: d))
            }
        }
        // a background video behind a cue that fills the picture at full level isn't seen: don't decode it
        lock.lock(); let bg = background; lock.unlock()
        if let bg, list.background?.kind == .video {
            let covered = (0..<2).contains { d in
                guard decks[d] != nil, let f = fades[d], f.to == 1, f.done(at: now), let c = looks[d] else { return false }
                return c.kind != .audio && c.hiddenOn.isEmpty && c.fit != .fit && c.zoom >= 1 && c.panX == 0 && c.panY == 0
                    && c.cropL + c.cropT + c.cropR + c.cropB == 0
            }
            if bg.playing == covered { bg.playing = !covered }
        }
        if decks.allSatisfy({ $0 == nil }) {
            bg?.playing = true
            timer?.invalidate(); timer = nil
        }
    }

    /// ME 2: a cue with an ME went on air / ended (set by SwitcherEngine; main thread).
    static var cueStarted: (VideoCueEngine, VideoCue) -> Void = { _, _ in }
    static var cueEnded: (_ player: VideoCueEngine, _ ended: VideoCue, _ next: VideoCue?) -> Void = { _, _, _ in }

    /// The live cue as last published (the machine has already moved on when publish() runs).
    private var publishedLive: VideoCue?

    private func publish() {
        let before = publishedLive
        if selected != machine.selected { selected = machine.selected }
        if live != machine.live { live = machine.live }
        let ids = machine.deckCue.map { $0?.id }
        if deckCue != ids { deckCue = ids }
        let p = machine.live.map { paused[$0] } ?? false
        if livePaused != p { livePaused = p }
        // ME 2: a cue with an ME went on air / ended
        let now = liveCue
        publishedLive = now
        if now?.id != before?.id {
            if let b = before, !b.me.isEmpty { VideoCueEngine.cueEnded(self, b, now) }
            if let n = now, !n.me.isEmpty { VideoCueEngine.cueStarted(self, n) }
        }
        let r = machine.live.map { paused[$0] || wasPlaying[$0] } ?? false
        if liveRunning != r { liveRunning = r }
    }

    // MARK: Render thread

    /// One Video Cue output's picture: black, the background, then each deck shown there, at its fade level,
    /// framed by its cue's picture settings.
    func layers(width W: CGFloat, height H: CGFloat, output: UUID) -> [ComposeLayer] {
        let now = CACurrentMediaTime()
        lock.lock(); let ds = decks, fs = fades, ls = looks, bg = panicked ? nil : background
        let frame = panicked ? nil : frameDecks[output]
        let area = frame == nil ? nil : frameAreas[output]
        let card = testCardShown.contains(output) ? bars?.video.latest() : nil; lock.unlock()
        let full = CGRect(x: 0, y: 0, width: W, height: H)
        var p = LayerParams(); p.premul = 0
        if let card {
            var cp = LayerParams(); cp.premul = 1; cp.fitMode = 2
            return [ComposeLayer(buffer: card, params: cp, rect: full)]
        }
        var parts = [ComposeLayer(buffer: Slates.black, params: p, rect: full)]
        // with a frame, everything that plays goes into the frame's opening
        let inner = area.map { CGRect(x: $0.minX * W, y: $0.minY * H, width: $0.width * W, height: $0.height * H) } ?? full
        if let bg, let buf = bg.video.latest() {
            var bp = LayerParams(); bp.premul = bg.alphaPremultiplied ? 1 : 0; bp.fitMode = 1    // fill
            parts.append(ComposeLayer(buffer: buf, params: bp, rect: inner))
        }
        for d in 0..<2 {
            guard let deck = ds[d], let look = ls[d], look.shows(on: output), let buf = deck.video.latest() else { continue }
            let level = fs[d]?.level(at: now) ?? 0
            guard level > 0.001 else { continue }
            var lp = deck.videoAdjust.layerParams(premultiplied: deck.alphaPremultiplied)
            lp.fitMode = Int32(look.fit.rawValue)
            lp.zoom = Float(look.zoom); lp.zoomX = 1; lp.zoomY = 1
            lp.panX = Float(look.panX); lp.panY = Float(look.panY)
            lp.cropL = Float(look.cropL); lp.cropT = Float(look.cropT); lp.cropR = Float(look.cropR); lp.cropB = Float(look.cropB)
            lp.mixAlpha = Float(level)
            parts.append(ComposeLayer(buffer: buf, params: lp, rect: inner))
        }
        if let frame, let buf = frame.video.latest() {
            var fp = LayerParams(); fp.premul = frame.alphaPremultiplied ? 1 : 0; fp.fitMode = 1
            parts.append(ComposeLayer(buffer: buf, params: fp, rect: full))
        }
        return parts
    }

    // sized up front (1 s of stereo) so the audio thread doesn't allocate; grows only for a larger block
    private var deckBuf = [[Float]](repeating: [Float](repeating: 0, count: AudioMixer.rate * 2), count: 2)
    private var mixBuf = [Float](repeating: 0, count: AudioMixer.rate * 2)
    // the cue gain each deck is heard at (audio thread only): a gain changed on air glides there in ~50 ms
    // like a fade instead of stepping (a click); a new cue on the deck starts at its own gain
    private var heardGain: [Float] = [1, 1]
    private var heardCue: [UUID?] = [nil, nil]

    /// Each Video Cue output's sound: the decks shown there, each ramped across the block by its fade level.
    /// Always exactly `frames` per ring, silence when idle, so the mixer channels never starve.
    func pumpAudio(into rings: [(output: UUID, ring: AudioRing)], frames: Int) {
        guard frames > 0 else { return }
        let now = CACurrentMediaTime(), dt = Double(frames) / Double(AudioMixer.rate)
        lock.lock(); let ds = decks, fs = fades, ls = looks; lock.unlock()
        if mixBuf.count < frames * 2 {
            mixBuf = [Float](repeating: 0, count: frames * 2)
            deckBuf = [mixBuf, mixBuf]
        }
        // 2.9.5: SIMD2 values live on the stack (small arrays here were heap allocations on the audio thread)
        var got = SIMD2<Int>(0, 0)
        for d in 0..<2 {      // read each deck once, whatever the number of outputs
            guard let deck = ds[d] else { continue }
            got[d] = deckBuf[d].withUnsafeMutableBufferPointer { deck.audio.read(into: $0.baseAddress!, frames: frames, diagnose: false) }
        }
        var g0 = SIMD2<Float>(1, 1), g1 = SIMD2<Float>(1, 1)
        for d in 0..<2 {
            let target = ls[d]?.gain ?? 1          // the cue's own gain (+dB for a quiet clip)
            if ls[d]?.id != heardCue[d] { heardCue[d] = ls[d]?.id; heardGain[d] = target }
            g0[d] = heardGain[d]
            let step = (target - g0[d]) * Float(min(1, dt / 0.05))
            g1[d] = abs(target - g0[d] - step) < 0.0005 ? target : g0[d] + step
            heardGain[d] = g1[d]
        }
        for (output, ring) in rings {
            for k in 0..<(frames * 2) { mixBuf[k] = 0 }
            for d in 0..<2 where got[d] > 0 && ls[d]?.shows(on: output) == true {
                let a = Float(fs[d]?.level(at: now) ?? 0), b = Float(fs[d]?.level(at: now + dt) ?? 0)
                guard a > 0 || b > 0 else { continue }
                for k in 0..<got[d] {
                    let t = Float(k) / Float(frames)
                    let g = (a + (b - a) * t) * (g0[d] + (g1[d] - g0[d]) * t)
                    mixBuf[2 * k] += deckBuf[d][2 * k] * g
                    mixBuf[2 * k + 1] += deckBuf[d][2 * k + 1] * g
                }
            }
            mixBuf.withUnsafeBufferPointer { ring.write($0.baseAddress!, frames: frames) }
        }
    }
}

/// The switcher input "Video Cue": shows and sounds whatever the cue list plays.
final class VideoCueInput: InputSource {
    /// The cue player this input shows (fixed for the input's life: a new player = a new input).
    let player: VideoCueEngine
    override init(config: InputConfig) {
        player = VideoCueEngine.player(config.cuePlayer)
        super.init(config: config)
    }
    // always a mixer strip: its sound comes from whichever cue plays, often nothing until the first GO
    override func start() { postStatus(Int32(MC_STATE_RUNNING), "Video Cue"); noteAudioTrack(true) }
    override func stop() {
        video.clear()
        audio.clear()
    }
}

import CoreGraphics
import ImageIO

extension CueFrame {
    /// A frame for `path` whose opening is the transparent hole around the picture's centre (found by walking
    /// out from the centre until the frame is opaque); the whole picture when the centre isn't transparent.
    static func detect(_ path: String) -> CueFrame {
        var f = CueFrame(path: path)
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return f }
        let W = 640, H = max(1, Int(Double(img.height) / Double(img.width) * 640))
        var px = [UInt8](repeating: 0, count: W * H * 4)
        guard let ctx = CGContext(data: &px, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return f }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
        // CG rows run bottom-up; alpha at (x, y-from-top)
        func clear(_ x: Int, _ y: Int) -> Bool { px[((H - 1 - y) * W + x) * 4 + 3] < 128 }
        let cx = W / 2, cy = H / 2
        guard clear(cx, cy) else { return f }
        var l = cx, r = cx, t = cy, b = cy
        while l > 0 && clear(l - 1, cy) { l -= 1 }
        while r < W - 1 && clear(r + 1, cy) { r += 1 }
        while t > 0 && clear(cx, t - 1) { t -= 1 }
        while b < H - 1 && clear(cx, b + 1) { b += 1 }
        f.x = Double(l) / Double(W); f.w = Double(r - l + 1) / Double(W)
        f.y = Double(t) / Double(H); f.h = Double(b - t + 1) / Double(H)
        return f
    }
}

extension SwitcherEngine {
    /// A click on a cue: it becomes next. With the "click readies" option, while none of the player's inputs is on
    /// air, no transition runs and nothing plays, it is also readied (still on its first frame) and that input goes
    /// to Preview. Otherwise only the selection changes.
    func readyVideoCue(_ player: VideoCueEngine, _ index: Int) {
        player.select(index)
        guard VideoCueEngine.clickReadies else { return }
        let outs = inputs.filter { ($0 as? VideoCueInput)?.player === player }
        // any output of this player on air (Program, overlays, MultiLayout box, virtual input): the deck it would
        // load is what the audience sees; mid-transition / T-bar the Preview swap would cut into the mix
        guard let input = outs.first, !outs.contains(where: { goesOut($0.id) }), !transitioning, stingerActive == nil,
              tbar <= 0 || tbar >= 1 else { return }
        player.arm()
        if previewID != input.id { setPreview(input.id) }
    }
}
