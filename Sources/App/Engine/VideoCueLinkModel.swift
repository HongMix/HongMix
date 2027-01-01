import Foundation
import Combine

/// 3.0.8 Mac link, Video Cue: what travels between the Macs, the command checks and the sub Mac's copy of a player.
/// No AppKit/engine here, so tests/videocuelink can run host and mirror against each other.

/// What one GO plays (CueTransportBar).
struct CueTransportState {
    var item: CueItem
    var running: Bool
    var paused: Bool
    /// Seconds into the clip.
    var offset: Double
    var clipLength: Double?
    var elapsed: Double? { item.starts.map { $0[item.index] + min(offset, clipLength ?? offset) } }
    /// To the end of the item; of the clip while a length isn't known.
    var remaining: Double? { item.total.flatMap { t in elapsed.map { max(0, t - $0) } } ?? clipLength.map { max(0, $0 - offset) } }
    var clipEnded: Bool
}

/// A cue player as the window sees it: this Mac's VideoCueEngine, or the copy of the main Mac's.
protocol CuePlayerControl: ObservableObject {
    var number: Int { get }
    var list: VideoCueList { get }
    var selected: Int { get }
    var live: Int? { get }
    var liveCue: VideoCue? { get }
    var liveRunning: Bool { get }
    var livePaused: Bool { get }
    var remaining: Double? { get }
    var deckCue: [UUID?] { get }
    var shown: Int { get }
    var testCard: Set<UUID> { get }
    var transport: CueTransportState? { get }
    var tabCount: Int { get }
    func listName(_ index: Int) -> String
    func listCueCount(_ index: Int) -> Int
    /// The file check of a cue (nil = not checked yet).
    func checkText(_ cue: VideoCue) -> (ok: Bool, text: String)?

    @discardableResult func go() -> String?
    func stop()
    func panic()
    func next()
    func previous()
    func togglePause()
    func select(_ index: Int)
    func prepare(_ index: Int)
    func transportPlay()
    func transportRestart()
    func transportNext()
    func transportPrevious()
    func transportSeek(_ seconds: Double)
    @discardableResult func addGroup(name: String, cues ids: [UUID]) -> UUID
    func updateGroup(_ id: UUID, _ change: (inout CueGroup) -> Void)
    func removeGroup(_ id: UUID)
    @discardableResult func goGroup(_ id: UUID) -> String?
    func setGroupStart(_ id: UUID, onAir: Bool)
    func applySwitchSettings(goOnAir: Bool?, offAction: VideoCue.OffAction?)
    func move(_ ids: [UUID], before: UUID?, group: UUID?)
    func move(_ ids: [UUID], after anchor: UUID)
    func remove(id: UUID)
    func showList(_ index: Int)
    func addList(name: String)
    func renameList(_ index: Int, _ name: String)
    func removeList(_ index: Int)
    func update(_ cue: VideoCue)
    func setBackground(_ background: CueBackground?)
}

extension CuePlayerControl {
    /// Where the live cue is in the shown playlist (nil = nothing live, or it comes from another playlist).
    var liveIndex: Int? { liveCue.flatMap { c in list.cues.firstIndex { $0.id == c.id } } }
    @discardableResult func addGroup(name: String) -> UUID { addGroup(name: name, cues: []) }
    func applySwitchSettings(goOnAir: Bool) { applySwitchSettings(goOnAir: goOnAir, offAction: nil) }
    func applySwitchSettings(offAction: VideoCue.OffAction) { applySwitchSettings(goOnAir: nil, offAction: offAction) }
}

// MARK: - Wire

/// One command of the sub Mac: the name says which fields count.
struct CueCommand: Codable, Sendable {
    var p = 1
    var id: UUID? = nil
    var ids: [UUID]? = nil
    var before: UUID? = nil
    var after: UUID? = nil
    var group: UUID? = nil
    var i: Int? = nil
    var on: Bool? = nil
    var name: String? = nil
    var value: String? = nil
    var path: String? = nil
    var paths: [String]? = nil
    /// A monitor of the main Mac (MonitorIdentity key).
    var screen: String? = nil
    var seconds: Double? = nil
    /// Changed fields of a cue, as JSON.
    var patch: String? = nil
    /// The question the main Mac's click asks was answered with yes on the sub Mac.
    var confirmed: Bool? = nil
}

struct CueRemoteState: Codable, Sendable {
    struct Output: Codable, Sendable, Identifiable {
        var id: UUID
        var name: String
        var screen: String? = nil          // monitor key it shows on
        var testCard = false
        var frame: CueFrame? = nil         // path = file name only
    }
    struct Screen: Codable, Sendable { var key: String; var title: String }
    struct Tab: Codable, Sendable { var name: String; var count: Int }
    struct Check: Codable, Sendable { var id: UUID; var ok: Bool; var text: String }
    struct Player: Codable, Sendable {
        var number: Int
        var title = ""
        var list = VideoCueList()          // media paths = file names only
        var selected = 0
        var live: Int? = nil
        var liveCue: VideoCue? = nil
        var liveRunning = false
        var livePaused = false
        var deckCue: [UUID?] = [nil, nil]
        var shown = 0
        var tabs: [Tab] = []
        var outputs: [Output] = []
        var checks: [Check] = []
        var itemName: String? = nil
        var itemIndex = 0
        var itemCues: [VideoCue] = []
        var itemLengths: [Double?] = []
    }
    var players: [Player] = []
    var screens: [Screen] = []
    var width = 1920, height = 1080
    var clickReadies = false, monitorBar = false, inbox = false
}

struct CueRemoteFast: Codable, Sendable {
    struct Player: Codable, Sendable {
        var number: Int
        var remaining: Double? = nil
        var running = false, paused = false, ended = false
        var offset = 0.0
        var clipLength: Double? = nil
    }
    var players: [Player] = []
}

enum CueWire {
    static func fileName(_ path: String) -> String { (path as NSString).lastPathComponent }

    /// A cue without the main Mac's folders.
    static func strip(_ c: VideoCue) -> VideoCue { var c = c; c.path = fileName(c.path); return c }

    static func strip(_ l: VideoCueList) -> VideoCueList {
        var l = l
        l.cues = l.cues.map(strip)
        if let path = l.background?.path { l.background?.path = fileName(path) }
        l.frames = nil                     // per output, in CueRemoteState.Output
        return l
    }

    /// Everything of a player the window shows (the app adds title, outputs and checks).
    static func state<P: CuePlayerControl>(_ p: P) -> CueRemoteState.Player {
        var s = CueRemoteState.Player(number: p.number)
        s.list = strip(p.list)
        s.selected = p.selected; s.live = p.live; s.liveCue = p.liveCue.map(strip)
        s.liveRunning = p.liveRunning; s.livePaused = p.livePaused
        s.deckCue = p.deckCue; s.shown = p.shown
        s.tabs = (0..<p.tabCount).map { .init(name: p.listName($0), count: p.listCueCount($0)) }
        if let t = p.transport {
            s.itemName = t.item.name; s.itemIndex = t.item.index
            s.itemCues = t.item.cues.map(strip); s.itemLengths = t.item.lengths
        }
        return s
    }

    static func fast<P: CuePlayerControl>(_ p: P) -> CueRemoteFast.Player {
        var f = CueRemoteFast.Player(number: p.number)
        f.remaining = p.remaining.flatMap { $0.isFinite ? $0 : nil }
        if let t = p.transport {
            f.running = t.running; f.paused = t.paused; f.ended = t.clipEnded
            f.offset = t.offset.isFinite ? t.offset : 0
            f.clipLength = t.clipLength.flatMap { $0.isFinite ? $0 : nil }
        }
        return f
    }

    // MARK: Cue settings

    private static func object(_ c: VideoCue) -> [String: Any] {
        (try? JSONEncoder().encode(c)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    /// The fields that differ (a field that went back to empty = null); nil = none.
    static func patch(_ old: VideoCue, _ new: VideoCue) -> String? {
        let a = object(old), b = object(new)
        var out: [String: Any] = [:]
        for k in Set(a.keys).union(b.keys) {
            if let v = b[k] { if (a[k] as? NSObject) != (v as? NSObject) { out[k] = v } } else { out[k] = NSNull() }
        }
        guard !out.isEmpty, let d = try? JSONSerialization.data(withJSONObject: out, options: .sortedKeys) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// `patch` on the main Mac's cue. The file, its kind, the id and the group never change this way; numbers
    /// are kept in the range of the inspector. nil = not readable.
    static func merged(_ c: VideoCue, _ patch: String) -> VideoCue? {
        guard patch.utf8.count <= 20_000,
              let changes = try? JSONSerialization.jsonObject(with: Data(patch.utf8)) as? [String: Any] else { return nil }
        var o = object(c)
        for (k, v) in changes where !["id", "path", "kind", "group"].contains(k) { o[k] = v is NSNull ? nil : v }
        // older name of offAction: the new field wins
        o["nextOnLeave"] = nil
        guard JSONSerialization.isValidJSONObject(o), let d = try? JSONSerialization.data(withJSONObject: o),
              var n = try? JSONDecoder().decode(VideoCue.self, from: d) else { return nil }
        func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { v.isFinite ? min(max(v, lo), hi) : lo }
        n.inPoint = clamp(n.inPoint, 0, 86_400); n.outPoint = clamp(n.outPoint, 0, 86_400)
        n.fadeIn = clamp(n.fadeIn, 0, 30); n.fadeOut = clamp(n.fadeOut, 0, 30)
        n.stillSeconds = clamp(n.stillSeconds, 0, 3600)
        n.zoom = clamp(n.zoom, 0.1, 5); n.panX = clamp(n.panX, -2, 2); n.panY = clamp(n.panY, -2, 2)
        n.cropL = clamp(n.cropL, 0, 0.9); n.cropT = clamp(n.cropT, 0, 0.9)
        n.cropR = clamp(n.cropR, 0, 0.9); n.cropB = clamp(n.cropB, 0, 0.9)
        n.gainDB = clamp(n.gainDB, VideoCue.gainRange.lowerBound, VideoCue.gainRange.upperBound)
        n.name = String(n.name.prefix(200)); n.note = String(n.note.prefix(2000))
        n.hiddenOn = Array(n.hiddenOn.prefix(64))
        if !["", "normal", "me1Only", "me2Only", "both"].contains(n.me) { n.me = c.me }
        return n
    }

    // MARK: Questions

    /// An error that is the question of the main Mac's click: "confirm:<kind>\n<detail>".
    /// Off the main thread: the question before something that is there is replaced, as the save panel asks it on the main Mac.
    static func replaces(_ target: String, package: Bool, confirmed: Bool) -> String? {
        guard !confirmed, FileManager.default.fileExists(atPath: target) else { return nil }
        return question(package ? "package" : "overwrite", (target as NSString).lastPathComponent)
    }
    static func question(_ kind: String, _ detail: String = "") -> String { "confirm:\(kind)\n\(detail)" }
    static func parseQuestion(_ error: String) -> (kind: String, detail: String)? {
        guard error.hasPrefix("confirm:") else { return nil }
        let parts = error.dropFirst(8).split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        return (String(parts.first ?? ""), parts.count > 1 ? String(parts[1]) : "")
    }

    static func text(_ s: String?) -> String? {
        s.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)) }.flatMap { $0.isEmpty ? nil : $0 }
    }
}

// MARK: - Main Mac: player commands

/// Commands that need a disk, one after another: a disk that sleeps or hangs holds up only them, never the main thread, and
/// never GO or stop. Everything but `work` runs on the main thread.
final class CueDiskLine {
    static let most = 64
    private var line: [() -> Void] = [], busy = false
    private let disk = DispatchQueue(label: "videocue.link.disk", qos: .userInitiated)

    /// `still`: is what the command was meant for unchanged? Asked when its turn comes and when the disk has answered; no =
    /// `changed`, nothing is applied. `start` reads what `work` needs. false = far too many wait, not taken.
    func add<I, O>(still: @escaping () -> Bool, start: @escaping () -> I, work: @escaping (I) -> O, apply: @escaping (O) -> Void,
                   changed: @escaping () -> Void) -> Bool {
        guard line.count < Self.most else { return false }
        line.append { [self] in
            guard still() else { changed(); return next() }
            let i = start()
            disk.async {
                let o = work(i)
                DispatchQueue.main.async {
                    if still() { apply(o) } else { changed() }
                    self.next()
                }
            }
        }
        if !busy { busy = true; next() }
        return true
    }
    private func next() {
        if line.isEmpty { busy = false } else { line.removeFirst()() }
    }
}

enum CueDispatch {
    static let gone = "cue gone"           // shown translated (CueLinkText)
    static let listChanged = "list changed"
    static let invalid = "invalid command"

    /// Commands that only need the player. `locked`: Show Lock holds and the player is on air.
    /// Returns nil when `name` isn't one of them; else the error ("" = done).
    static func run<P: CuePlayerControl>(_ name: String, _ c: CueCommand, _ p: P, locked: Bool) -> String? {
        func index() -> Int? { c.id.flatMap { id in p.list.cues.firstIndex { $0.id == id } } }
        func tab() -> Int? {       // by place and name: the lists may have changed since the sub Mac drew them
            guard let i = c.i, i >= 0, i < p.tabCount, c.value == nil || p.listName(i) == c.value else { return nil }
            return i
        }
        func groupOK(_ g: UUID?) -> Bool { g == nil || p.list.groups?.contains { $0.id == g } == true }
        var ids: [UUID] { Array((c.ids ?? []).prefix(2000)).filter { id in p.list.cues.contains { $0.id == id } } }
        let asks = locked && c.confirmed != true
        switch name {
        case "go": return p.go() ?? ""
        case "stop": p.stop()
        case "panic": p.panic()
        case "next": p.next()
        case "previous": p.previous()
        case "select": guard let i = index() else { return gone }; p.select(i)
        case "play": guard let i = index() else { return gone }; p.select(i); return p.go() ?? ""
        case "pause": guard let on = c.on else { return invalid }; if p.livePaused != on { p.togglePause() }
        case "prepare":
            guard let i = index() else { return gone }
            p.prepare(i)
        case "tplay": if asks { return CueWire.question("lock") }; p.transportPlay()
        case "trestart": if asks { return CueWire.question("lock") }; p.transportRestart()
        case "tnext": if asks { return CueWire.question("lock") }; p.transportNext()
        case "tprevious": if asks { return CueWire.question("lock") }; p.transportPrevious()
        case "tseek":
            guard let s = c.seconds, s.isFinite, s >= 0, s <= 1_000_000 else { return invalid }
            if asks { return CueWire.question("lock") }
            p.transportSeek(s)
        case "groupAdd":
            guard let n = CueWire.text(c.name), (p.list.groups?.count ?? 0) < 500 else { return invalid }
            p.addGroup(name: n, cues: ids)
        case "groupSet":
            guard let g = c.group, groupOK(g) else { return gone }
            let color = c.value.flatMap { v in v.count == 7 && v.hasPrefix("#") && v.dropFirst().allSatisfy(\.isHexDigit) ? v : nil }
            let collapsed = c.i.map { $0 != 0 }
            p.updateGroup(g) { x in
                if let n = CueWire.text(c.name) { x.name = n }
                if let color { x.color = color }
                if let on = c.on { x.playThrough = on }
                if let collapsed { x.collapsed = collapsed }
            }
        case "groupRemove": guard let g = c.group, groupOK(g) else { return gone }; p.removeGroup(g)
        case "groupGo": guard let g = c.group, groupOK(g) else { return gone }; return p.goGroup(g) ?? ""
        case "groupStart": guard let g = c.group, groupOK(g), let on = c.on else { return gone }; p.setGroupStart(g, onAir: on)
        case "switch":
            let off = c.value.flatMap(VideoCue.OffAction.init(rawValue:))
            guard c.on != nil || off != nil else { return invalid }
            p.applySwitchSettings(goOnAir: c.on, offAction: off)
        case "move":
            guard !ids.isEmpty, groupOK(c.group) else { return gone }
            if let a = c.after {
                guard p.list.cues.contains(where: { $0.id == a }) else { return gone }
                p.move(ids, after: a)
            } else {
                if let b = c.before, !p.list.cues.contains(where: { $0.id == b }) { return gone }
                p.move(ids, before: c.before, group: c.group)
            }
        case "remove": guard let i = index() else { return gone }; p.remove(id: p.list.cues[i].id)
        case "update":
            guard let i = index() else { return gone }
            guard let patch = c.patch, let n = CueWire.merged(p.list.cues[i], patch) else { return invalid }
            p.update(n)
        case "listShow": guard let i = tab() else { return listChanged }; p.showList(i)
        case "listAdd":
            guard let n = CueWire.text(c.name), p.tabCount < 200 else { return invalid }
            p.addList(name: n)
        case "listRename":
            guard let i = tab() else { return listChanged }
            guard let n = CueWire.text(c.name) else { return invalid }
            p.renameList(i, n)
        case "listRemove":
            guard let i = tab(), p.tabCount > 1 else { return listChanged }
            let n = p.listCueCount(i)
            if n > 0 && c.confirmed != true { return CueWire.question("list", "\(n)\n\(p.listName(i))") }
            p.removeList(i)
        default: return nil
        }
        return ""
    }
}

// MARK: - Main Mac: files

/// What the sub Mac may see of the main Mac's disk: the media places of RemotePaths, nothing else.
enum CueFiles {
    struct Entry: Codable, Sendable, Identifiable, Equatable {
        var name: String
        var path: String
        var folder: Bool
        var id: String { path }
    }
    struct Listing: Codable, Sendable {
        var path = ""                      // "" = the places
        var entries: [Entry] = []
    }
    enum Kind: String { case media, image, video, list, folder }

    static let extensions: [Kind: Set<String>] = {
        let video: Set = ["mp4", "mov", "m4v", "mkv", "avi", "mxf", "webm", "mpg", "mpeg", "ts", "mts", "m2ts", "flv", "wmv"]
        let image: Set = ["png", "jpg", "jpeg", "heic", "tif", "tiff", "gif", "bmp", "webp", "psd", "pdf"]
        let audio: Set = ["mp3", "wav", "aif", "aiff", "m4a", "aac", "flac", "caf", "ogg"]
        return [.media: video.union(image).union(audio), .image: image, .video: video, .list: ["hmcues", "json"], .folder: []]
    }()

    static func allowed(_ path: String, home: String) -> Bool {
        !path.isEmpty && path.utf8.count <= 4096 && RemotePaths.allowed(path, home: home)
    }

    /// The file name's ending alone, without a look at the disk.
    static func fits(_ path: String?, _ kind: Kind) -> Bool {
        path.map { extensions[kind]?.contains(($0 as NSString).pathExtension.lowercased()) == true } ?? false
    }

    /// A path of this kind in an allowed place, or nil. Asks the disk (symlinks): off the main thread.
    static func file(_ path: String?, _ kind: Kind, home: String) -> String? {
        guard let path, fits(path, kind), allowed(path, home: home) else { return nil }
        return path
    }

    static func places(home: String, volumes: [String]) -> [Entry] {
        (["Movies", "Pictures", "Music", "Desktop", "Downloads"].map { home + "/" + $0 } + volumes.map { "/Volumes/" + $0 })
            .filter { allowed($0, home: home) && FileManager.default.fileExists(atPath: $0) }
            .map { Entry(name: ($0 as NSString).lastPathComponent, path: $0, folder: true) }
    }

    /// Off the main thread. A folder outside the places = the places.
    static func listing(_ path: String, _ kind: Kind, home: String) -> Listing {
        let fm = FileManager.default
        guard allowed(path, home: home) else {
            return Listing(entries: places(home: home, volumes: (try? fm.contentsOfDirectory(atPath: "/Volumes")) ?? []))
        }
        var out: [Entry] = []
        for name in (try? fm.contentsOfDirectory(atPath: path)) ?? [] where !name.hasPrefix(".") {
            let p = (path as NSString).appendingPathComponent(name)
            var dir: ObjCBool = false
            guard allowed(p, home: home), fm.fileExists(atPath: p, isDirectory: &dir),
                  dir.boolValue || extensions[kind]?.contains((name as NSString).pathExtension.lowercased()) == true else { continue }
            out.append(Entry(name: name, path: p, folder: dir.boolValue))
            if out.count >= 2000 { break }
        }
        out.sort { $0.folder != $1.folder ? $0.folder : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Listing(path: path, entries: out)
    }
}

// MARK: - Sub Mac: the copy of one player

/// Shows what the main Mac says and sends what is clicked. Never opens a deck or a file, never saves.
/// Main thread.
final class RemoteCuePlayer: CuePlayerControl {
    let number: Int
    /// (name, command, answered)
    var send: (String, CueCommand, @escaping () -> Void) -> Void = { _, _, done in done() }
    /// Runs `body` a moment later (a test runs it when it wants to).
    var later: (@escaping () -> Void) -> Void = { body in DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: body) }

    @Published private(set) var state: CueRemoteState.Player
    private(set) var fast: CueRemoteFast.Player
    private var last: CueRemoteState.Player
    /// Edits not yet answered: shown as typed, so a field doesn't jump back while the main Mac is being asked.
    private var pending: [UUID: (cue: VideoCue, waiting: Int)] = [:]

    init(number: Int) {
        self.number = number
        state = .init(number: number); last = .init(number: number); fast = .init(number: number)
    }

    func apply(_ s: CueRemoteState.Player) { last = s; render() }
    func apply(_ f: CueRemoteFast.Player) {
        let changed = f.running != fast.running || f.paused != fast.paused || (f.remaining == nil) != (fast.remaining == nil)
        if changed { objectWillChange.send() }
        fast = f
    }
    private func render() {
        var s = last
        for i in s.list.cues.indices { if let e = pending[s.list.cues[i].id] { s.list.cues[i] = e.cue } }
        state = s
    }

    var list: VideoCueList {
        var l = state.list
        for o in state.outputs { if let f = o.frame { l.setFrame(f, for: o.id) } }
        return l
    }
    var title: String { state.title }
    var selected: Int { state.selected }
    var live: Int? { state.live }
    var liveCue: VideoCue? { state.liveCue }
    var liveRunning: Bool { state.liveRunning }
    var livePaused: Bool { state.livePaused }
    var remaining: Double? { fast.remaining }
    var deckCue: [UUID?] { state.deckCue }
    var shown: Int { state.shown }
    var testCard: Set<UUID> { Set(state.outputs.filter(\.testCard).map(\.id)) }
    var outputs: [CueRemoteState.Output] { state.outputs }
    var transport: CueTransportState? {
        guard let name = state.itemName, state.itemCues.indices.contains(state.itemIndex), state.itemCues.count == state.itemLengths.count else { return nil }
        return CueTransportState(item: CueItem(name: name, cues: state.itemCues, index: state.itemIndex, lengths: state.itemLengths),
                                 running: fast.running, paused: fast.paused, offset: fast.offset, clipLength: fast.clipLength, clipEnded: fast.ended)
    }
    var tabCount: Int { state.tabs.count }
    func listName(_ index: Int) -> String { state.tabs.indices.contains(index) ? state.tabs[index].name : "" }
    func listCueCount(_ index: Int) -> Int { state.tabs.indices.contains(index) ? state.tabs[index].count : 0 }
    func checkText(_ cue: VideoCue) -> (ok: Bool, text: String)? { state.checks.first { $0.id == cue.id }.map { ($0.ok, $0.text) } }

    func command(_ name: String, _ set: (inout CueCommand) -> Void = { _ in }, done: @escaping () -> Void = {}) {
        var c = CueCommand(p: number); set(&c)
        send(name, c, done)
    }
    private func id(at index: Int) -> UUID? { state.list.cues.indices.contains(index) ? state.list.cues[index].id : nil }

    @discardableResult func go() -> String? { command("go"); return nil }
    func stop() { command("stop") }
    func panic() { command("panic") }
    func next() { command("next") }
    func previous() { command("previous") }
    func togglePause() { let on = !livePaused; command("pause") { $0.on = on } }
    func select(_ index: Int) { if let id = id(at: index) { command("select") { $0.id = id } } }
    func play(_ id: UUID) { command("play") { $0.id = id } }
    func click(_ id: UUID) { command("click") { $0.id = id } }
    func prepare(_ index: Int) { if let id = id(at: index) { command("prepare") { $0.id = id } } }
    func transportPlay() { command("tplay") }
    func transportRestart() { command("trestart") }
    func transportNext() { command("tnext") }
    func transportPrevious() { command("tprevious") }
    func transportSeek(_ seconds: Double) { command("tseek") { $0.seconds = seconds } }
    /// The group gets its id on the main Mac: the one returned here names nothing.
    @discardableResult func addGroup(name: String, cues ids: [UUID]) -> UUID {
        command("groupAdd") { $0.name = name; $0.ids = ids }
        return UUID()
    }
    func updateGroup(_ id: UUID, _ change: (inout CueGroup) -> Void) {
        guard let old = state.list.groups?.first(where: { $0.id == id }) else { return }
        var new = old; change(&new)
        command("groupSet") {
            $0.group = id
            if new.name != old.name { $0.name = new.name }
            if new.color != old.color { $0.value = new.color }
            if new.playThrough != old.playThrough { $0.on = new.playThrough }
            if new.collapsed != old.collapsed { $0.i = new.collapsed ? 1 : 0 }
        }
    }
    func removeGroup(_ id: UUID) { command("groupRemove") { $0.group = id } }
    @discardableResult func goGroup(_ id: UUID) -> String? { command("groupGo") { $0.group = id }; return nil }
    func setGroupStart(_ id: UUID, onAir: Bool) { command("groupStart") { $0.group = id; $0.on = onAir } }
    func applySwitchSettings(goOnAir: Bool?, offAction: VideoCue.OffAction?) { command("switch") { $0.on = goOnAir; $0.value = offAction?.rawValue } }
    func move(_ ids: [UUID], before: UUID?, group: UUID?) { command("move") { $0.ids = ids; $0.before = before; $0.group = group } }
    func move(_ ids: [UUID], after anchor: UUID) { command("move") { $0.ids = ids; $0.after = anchor } }
    func remove(id: UUID) { command("remove") { $0.id = id } }
    func showList(_ index: Int) { let n = listName(index); command("listShow") { $0.i = index; $0.value = n } }
    func addList(name: String) { command("listAdd") { $0.name = name } }
    func renameList(_ index: Int, _ name: String) { let n = listName(index); command("listRename") { $0.i = index; $0.value = n; $0.name = name } }
    func removeList(_ index: Int) { let n = listName(index); command("listRemove") { $0.i = index; $0.value = n } }

    func update(_ cue: VideoCue) {
        guard let old = list.cues.first(where: { $0.id == cue.id }), let patch = CueWire.patch(old, cue) else { return }
        pending[cue.id] = (cue, (pending[cue.id]?.waiting ?? 0) + 1)
        render()
        command("update", { $0.id = cue.id; $0.patch = patch }) { [weak self] in
            self?.later {
                guard let self, let e = self.pending[cue.id] else { return }
                if e.waiting > 1 { self.pending[cue.id] = (e.cue, e.waiting - 1) } else { self.pending[cue.id] = nil; self.render() }
            }
        }
    }
    func setBackground(_ background: CueBackground?) {
        command("background") { $0.value = background?.kind.rawValue; $0.name = background?.color }
    }
}
