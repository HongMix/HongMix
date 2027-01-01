import Foundation
import CoreGraphics

/// Video Cue (cue-list playback, VideoCue.swift): the parts without AppKit/engine, so tests/videocue can run them.

/// Listening to the inspector's preview: only on the mixer's Headphones output, when it is on, has a device and
/// uses its first pair (AVPlayer plays on channels 1/2). Never the Mac's default output: often the hall or stream.
enum CueListen {
    static func device(enabled: Bool, uid: String, firstChannel: Int) -> String? {
        enabled && !uid.isEmpty && firstChannel == 0 ? uid : nil
    }
}

/// One line of the cue list.
struct VideoCue: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case video, still, audio }
    /// What happens when the cue reaches its out point.
    enum EndAction: String, Codable, CaseIterable { case hold, black, loop, next }

    var id = UUID()
    var path: String
    var name = ""
    var kind: Kind
    var inPoint = 0.0           // seconds
    var outPoint = 0.0          // seconds, 0 = end of file
    var fadeIn = 0.0            // seconds, picture and sound together
    var fadeOut = 0.0
    var endAction = EndAction.hold
    var stillSeconds = 0.0      // stills: 0 = until the next GO
    // picture: same meaning as an input's position settings
    enum Fit: Int, Codable, CaseIterable { case fit, fill, stretch }
    var fit = Fit.fit
    var zoom = 1.0
    var panX = 0.0, panY = 0.0                          // -2…2
    var cropL = 0.0, cropT = 0.0, cropR = 0.0, cropB = 0.0  // 0…0.9 of the picture
    /// Video Cue outputs this cue is left off (empty = shows everywhere, also on outputs added later).
    var hiddenOn: [UUID] = []
    /// Start by itself when the Video Cue input is switched to Program while this cue is next.
    var goOnAir = false
    /// When the Video Cue input leaves Program while this cue plays: nothing, pause (it plays on when the input is
    /// back on Program), or stop it so the next cue is ready.
    enum OffAction: String, Codable, CaseIterable { case nothing, pause, stop }
    var offAction = OffAction.nothing
    /// Internal note for the director (e.g. from an editor's upload); never on air.
    var note = ""
    /// Sound level of this cue in dB (−24…+18): boosts a quiet clip, on air and in the preview.
    var gainDB = 0.0
    static let gainRange = -24.0...18.0
    var gain: Float { Float(pow(10, min(max(gainDB, Self.gainRange.lowerBound), Self.gainRange.upperBound) / 20)) }
    /// Older name of `offAction == .stop` (still read from and written to projects).
    var nextOnLeave: Bool {
        get { offAction == .stop }
        set { offAction = newValue ? .stop : (offAction == .stop ? .nothing : offAction) }
    }
    /// The group this cue is in (nil = none); a group's cues stay together in the list.
    var group: UUID? = nil
    /// ME 2: where GO puts the Video Cue input — "" = nowhere (as before), else an InputDestination raw value
    /// ("normal" = Program on ME 1, ME 2 along while it follows; "me1Only"; "me2Only" = stream only, ME 2
    /// follows ME 1 again when the cue ends; "both").
    var me = ""

    func shows(on output: UUID) -> Bool { !hiddenOn.contains(output) }

    init(path: String) {
        self.path = path
        kind = VideoCue.kind(of: path)
    }

    private enum K: String, CodingKey { case id, path, name, kind, inPoint, outPoint, fadeIn, fadeOut, endAction, stillSeconds,
                                        fit, zoom, panX, panY, cropL, cropT, cropR, cropB, hiddenOn,
                                        goOnAir, nextOnLeave, offAction, group, note, gainDB }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        path = try c.decode(String.self, forKey: .path)
        kind = (try? c.decode(Kind.self, forKey: .kind)) ?? VideoCue.kind(of: path)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        inPoint = (try? c.decode(Double.self, forKey: .inPoint)) ?? 0
        outPoint = (try? c.decode(Double.self, forKey: .outPoint)) ?? 0
        fadeIn = (try? c.decode(Double.self, forKey: .fadeIn)) ?? 0
        fadeOut = (try? c.decode(Double.self, forKey: .fadeOut)) ?? 0
        endAction = (try? c.decode(EndAction.self, forKey: .endAction)) ?? .hold
        stillSeconds = (try? c.decode(Double.self, forKey: .stillSeconds)) ?? 0
        fit = (try? c.decode(Fit.self, forKey: .fit)) ?? .fit
        zoom = (try? c.decode(Double.self, forKey: .zoom)) ?? 1
        panX = (try? c.decode(Double.self, forKey: .panX)) ?? 0
        panY = (try? c.decode(Double.self, forKey: .panY)) ?? 0
        cropL = (try? c.decode(Double.self, forKey: .cropL)) ?? 0
        cropT = (try? c.decode(Double.self, forKey: .cropT)) ?? 0
        cropR = (try? c.decode(Double.self, forKey: .cropR)) ?? 0
        cropB = (try? c.decode(Double.self, forKey: .cropB)) ?? 0
        hiddenOn = (try? c.decode([UUID].self, forKey: .hiddenOn)) ?? []
        goOnAir = (try? c.decode(Bool.self, forKey: .goOnAir)) ?? false
        offAction = (try? c.decode(OffAction.self, forKey: .offAction))
            ?? (((try? c.decode(Bool.self, forKey: .nextOnLeave)) ?? false) ? .stop : .nothing)
        group = try? c.decode(UUID.self, forKey: .group)
        note = (try? c.decode(String.self, forKey: .note)) ?? ""
        gainDB = (try? c.decode(Double.self, forKey: .gainDB)) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(id, forKey: .id); try c.encode(path, forKey: .path); try c.encode(name, forKey: .name)
        try c.encode(kind, forKey: .kind); try c.encode(inPoint, forKey: .inPoint); try c.encode(outPoint, forKey: .outPoint)
        try c.encode(fadeIn, forKey: .fadeIn); try c.encode(fadeOut, forKey: .fadeOut); try c.encode(endAction, forKey: .endAction)
        try c.encode(stillSeconds, forKey: .stillSeconds); try c.encode(fit, forKey: .fit); try c.encode(zoom, forKey: .zoom)
        try c.encode(panX, forKey: .panX); try c.encode(panY, forKey: .panY)
        try c.encode(cropL, forKey: .cropL); try c.encode(cropT, forKey: .cropT); try c.encode(cropR, forKey: .cropR); try c.encode(cropB, forKey: .cropB)
        try c.encode(hiddenOn, forKey: .hiddenOn); try c.encode(goOnAir, forKey: .goOnAir)
        try c.encode(nextOnLeave, forKey: .nextOnLeave)     // older builds read this
        try c.encode(offAction, forKey: .offAction)
        try c.encodeIfPresent(group, forKey: .group)
        if !note.isEmpty { try c.encode(note, forKey: .note) }
        if gainDB != 0 { try c.encode(gainDB, forKey: .gainDB) }
    }

    /// Show a still for `s` seconds; a set time with "hold last frame" makes no sense, so that end becomes "to black".
    mutating func setStillSeconds(_ s: Double) {
        stillSeconds = max(0, s)
        if stillSeconds > 0 && endAction == .hold { endAction = .black }
    }

    var displayName: String {
        name.isEmpty ? ((path as NSString).lastPathComponent as NSString).deletingPathExtension : name
    }

    static func kind(of path: String) -> Kind {
        switch (path as NSString).pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "heic", "tif", "tiff", "gif", "bmp", "webp": return .still
        case "mp3", "wav", "aif", "aiff", "m4a", "aac", "flac", "caf", "ogg": return .audio
        default: return .video
        }
    }
}

extension VideoCue {
    /// Playing time in seconds; nil = not known yet, or no end (a still that holds, a loop). `file` = the file's length.
    func length(file: Double?) -> Double? {
        if endAction == .loop { return nil }
        if kind == .still { return stillSeconds > 0 ? stillSeconds : nil }
        guard let end = outPoint > 0 ? outPoint : file, end > inPoint else { return nil }
        return end - max(0, inPoint)
    }
}

/// Clips that play as one, seen as one video: where each begins, the whole length, the clip at a time.
struct CueItem {
    var name: String
    var cues: [VideoCue]
    var index: Int                  // the clip that plays or is next
    var lengths: [Double?]

    /// nil = a clip's length isn't known.
    var total: Double? { starts.map { $0.last! + lengths.last!! } }
    /// When each clip begins, in the item's time (nil = a length isn't known).
    var starts: [Double]? {
        guard !lengths.isEmpty, !lengths.contains(where: { $0 == nil }) else { return nil }
        var t = 0.0
        return lengths.map { l in defer { t += l! }; return t }
    }
    /// The clip at time `t` of the item, and the time inside it.
    func place(at t: Double) -> (index: Int, offset: Double)? {
        guard let s = starts, let k = s.lastIndex(where: { $0 <= max(0, t) }) else { return nil }
        return (k, min(max(0, t) - s[k], lengths[k]!))
    }
}

/// The project's cue list (saved in the project file).
struct VideoCueList: Codable, Equatable {
    /// What a player is called: its (first) input's name; without one, or with player 1's default name, its number.
    static func playerTitle(_ number: Int, input: String?) -> String {
        guard let input, !input.isEmpty, input != "Video Cue" else { return "Video Cue \(number)" }
        return input
    }

    var cues: [VideoCue] = []
    /// Playlist name (the tab); groups of cues inside it.
    var name: String? = nil
    var groups: [CueGroup]? = nil
    /// The list's switch settings: new cues get them; "apply to all" sets every cue (one can still differ).
    var goOnAirDefault: Bool? = nil
    var offActionDefault: VideoCue.OffAction? = nil
    /// What shows when no cue does (nil = black).
    var background: CueBackground? = nil
    /// A frame (overlay picture, PNG with transparency) per output: Video Cue input id → frame.
    var frames: [String: CueFrame]? = nil

    /// Nothing anyone set up: only such a list may be replaced by an automatic one.
    var isBlank: Bool { cues.isEmpty && (name ?? "").isEmpty && (groups ?? []).isEmpty && background == nil && (frames ?? [:]).isEmpty }

    func frame(for output: UUID) -> CueFrame? { frames?[output.uuidString] }
    mutating func setFrame(_ frame: CueFrame?, for output: UUID) {
        var f = frames ?? [:]
        f[output.uuidString] = frame
        frames = f.isEmpty ? nil : f
    }
}

/// A group of cues in a list: a folder with a name and colour. With `playThrough` one GO plays its cues one
/// after another (the last one ends with its own end action).
struct CueGroup: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = "Group"
    var color = "#5B8DEF"
    var playThrough = true
    var collapsed = false
    /// An item for the director (made by Clip Studio): while it is next it waits still on its first frame, and once
    /// it has played to its end, taking the input off Program frees it for the next item.
    var item = false

    init(name: String = "Group") { self.name = name }

    private enum K: String, CodingKey { case id, name, color, playThrough, collapsed, item }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Group"
        color = (try? c.decode(String.self, forKey: .color)) ?? "#5B8DEF"
        playThrough = (try? c.decode(Bool.self, forKey: .playThrough)) ?? true
        collapsed = (try? c.decode(Bool.self, forKey: .collapsed)) ?? false
        item = (try? c.decode(Bool.self, forKey: .item)) ?? false
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(color, forKey: .color)
        try c.encode(playThrough, forKey: .playThrough); try c.encode(collapsed, forKey: .collapsed)
        if item { try c.encode(item, forKey: .item) }
    }
}

/// An output's frame: the picture drawn over everything, and the opening (0…1 of the picture) that the
/// cues and the background are scaled into, so the frame sits around the media instead of over it.
struct CueFrame: Codable, Equatable {
    var path: String
    var x = 0.0, y = 0.0, w = 1.0, h = 1.0

    /// The opening, kept inside the picture (and never empty).
    var area: CGRect {
        let x0 = min(max(x, 0), 1), y0 = min(max(y, 0), 1)
        let x1 = min(max(x + w, x0 + 0.01), 1), y1 = min(max(y + h, y0 + 0.01), 1)
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

/// The list's fallback picture: a colour, a still or a looping video (silent).
struct CueBackground: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case color, image, video }
    var kind = Kind.color
    var color = "#000000"
    var path = ""
}

/// A linear fade of one deck's level (opacity and volume), on a seconds clock.
struct Fade: Equatable {
    var from: Double, to: Double, start: Double, seconds: Double

    func level(at t: Double) -> Double {
        guard seconds > 0 else { return to }
        let p = min(1, max(0, (t - start) / seconds))
        return from + (to - from) * p
    }

    func done(at t: Double) -> Bool { t >= start + seconds }
}

/// What the playback engine must do with its two decks.
enum DeckCommand: Equatable {
    case load(deck: Int, cue: VideoCue)               // open the cue's file at its in point, paused
    case play(deck: Int)
    case fade(deck: Int, to: Double, seconds: Double) // level = opacity and volume
    case stop(deck: Int)                              // close at once: black and silent
}

/// The show logic of the cue list: GO / STOP / PANIC / end of a cue → deck commands.
/// Two decks: the live cue and the one fading out, so a GO can crossfade into the next cue.
/// A deck holds its own copy of the cue, so the list can be reordered, edited or swapped for another playlist
/// while it plays.
struct CueMachine {
    var cues: [VideoCue]
    /// The cue the next GO starts (cues.count = past the last one).
    private(set) var selected = 0
    /// The deck whose cue is on (nil = nothing, or fading out after STOP).
    private(set) var live: Int?
    /// Which cue each deck holds.
    private(set) var deckCue: [VideoCue?] = [nil, nil]
    /// The deck holding a readied cue: loaded and shown on its first frame, not playing (nil = none).
    private(set) var armed: Int?
    /// Groups whose cues play one after another.
    var playThrough: Set<UUID> = []
    /// The playlist a deck's cue came from (to play its group on after a switch to another playlist).
    private var listToken = UUID()
    private var deckSource: [(token: UUID, cues: [VideoCue], through: Set<UUID>)?] = [nil, nil]
    /// Cues GO passes over (their file failed the media check): never black on air for an unusable file.
    var skip: (VideoCue) -> Bool = { _ in false }

    init(cues: [VideoCue]) { self.cues = cues }

    /// `auto` = the machine itself moves on (end action "next"): it passes over unusable cues. The operator's GO
    /// on an unusable cue does nothing (the selection stays; never a jump to some other cue, never black).
    mutating func go(auto: Bool = false) -> [DeckCommand] {
        if !auto, cues.indices.contains(selected), skip(cues[selected]) { return [] }
        while cues.indices.contains(selected), skip(cues[selected]) { selected += 1 }
        var out = disarm(keeping: cues.indices.contains(selected) ? cues[selected] : nil)
        if let d = armed {          // the readied cue: already loaded and shown, it only has to play
            armed = nil; live = d; deckSource[d] = (listToken, cues, playThrough); selected += 1
            // …with its fade-in, as an unreadied GO (readying showed it at full level)
            guard let f = deckCue[d]?.fadeIn, f > 0 else { return [.play(deck: d)] }
            return [.fade(deck: d, to: 0, seconds: 0), .play(deck: d), .fade(deck: d, to: 1, seconds: f)]
        }
        guard cues.indices.contains(selected) else { return out }
        out += start(cues[selected], source: (listToken, cues, playThrough))
        selected += 1
        return out
    }

    /// Readies the selected cue while nothing is live: loaded on a free deck, shown still on its first frame.
    /// (The operator clicked it; GO then only has to press play.) Nothing while a cue is live.
    mutating func arm() -> [DeckCommand] {
        guard live == nil, cues.indices.contains(selected), !skip(cues[selected]) else { return [] }
        let c = cues[selected]
        if let d = armed, deckCue[d]?.id == c.id { return [] }
        var out = disarm(keeping: nil)
        let deck = deckCue[0] == nil ? 0 : 1
        if deckCue[deck] != nil { out.append(.stop(deck: deck)) }
        out += [.load(deck: deck, cue: c), .fade(deck: deck, to: 1, seconds: 0)]
        deckCue[deck] = c
        armed = deck
        return out
    }

    /// Takes the readied cue away unless it is `keeping`.
    private mutating func disarm(keeping c: VideoCue?) -> [DeckCommand] {
        guard let d = armed, deckCue[d]?.id != c?.id else { return [] }
        armed = nil; deckCue[d] = nil; deckSource[d] = nil
        return [.stop(deck: d)]
    }

    /// Put `c` on the free deck and crossfade into it (from `source`, the playlist it belongs to).
    private mutating func start(_ c: VideoCue, source: (token: UUID, cues: [VideoCue], through: Set<UUID>)) -> [DeckCommand] {
        let deck = live.map { 1 - $0 } ?? (deckCue[0] == nil ? 0 : 1)
        var out: [DeckCommand] = deckCue[deck] == nil ? [] : [.stop(deck: deck)]       // still fading out: cut it
        out += [.load(deck: deck, cue: c), .play(deck: deck), .fade(deck: deck, to: 1, seconds: c.fadeIn)]
        if let old = live { out.append(.fade(deck: old, to: 0, seconds: c.fadeIn)) }     // crossfade
        deckCue[deck] = c
        deckSource[deck] = source
        live = deck
        return out
    }

    mutating func stop() -> [DeckCommand] {
        if live == nil { return disarm(keeping: nil) }
        guard let d = live, let c = deckCue[d] else { return [] }
        live = nil
        return [.fade(deck: d, to: 0, seconds: c.fadeOut)]
    }

    /// Everything off at once: black and silent. The selection stays.
    mutating func panic() -> [DeckCommand] {
        let out = (0..<2).filter { deckCue[$0] != nil }.map { DeckCommand.stop(deck: $0) }
        deckCue = [nil, nil]
        deckSource = [nil, nil]
        live = nil; armed = nil
        return out
    }

    mutating func next() { selected = min(cues.count, selected + 1) }
    mutating func previous() { selected = max(0, min(cues.count, selected) - 1) }
    mutating func select(_ index: Int) { if cues.indices.contains(index) { selected = index } }

    /// Another project's list: everything off, its first cue next (the old cue numbers mean nothing in it).
    mutating func replaceList(_ new: [VideoCue]) -> [DeckCommand] {
        let out = panic()
        listToken = UUID()
        cues = new
        selected = 0
        return out
    }

    /// Delete a cue (a deck playing it keeps its copy). The same cue stays next.
    mutating func remove(at index: Int) {
        guard cues.indices.contains(index) else { return }
        cues.remove(at: index)
        if index < selected { selected -= 1 }
    }

    /// The list changed (reordered, cues added or removed, edited): the cue that was next stays next; if it is gone,
    /// the selection keeps its position. Decks keep their cues.
    mutating func retarget(_ new: [VideoCue]) {
        let nextID = cues.indices.contains(selected) ? cues[selected].id : nil
        cues = new
        if let id = nextID, let i = new.firstIndex(where: { $0.id == id }) { selected = i }
        else { selected = min(selected, new.count) }
        // a deck's copy follows edits of its cue (picture, end action) while that cue is still in the list
        for d in 0..<2 { if let c = deckCue[d], let fresh = new.first(where: { $0.id == c.id }) { deckCue[d] = fresh } }
    }

    /// Another playlist: what plays, plays on (its deck keeps its cue); `selected` of the new list is next.
    mutating func switchList(_ new: [VideoCue], selected index: Int) {
        listToken = UUID()
        cues = new
        selected = min(max(0, index), new.count)
    }

    private func liveCue(_ deck: Int) -> VideoCue? {
        guard deck == live else { return nil }
        return deckCue[deck]
    }

    /// The cue after the one on `deck` in its play-through group (nil = none, or it is the group's last), looked up
    /// in the playlist it came from. `index` is its place in the shown list (nil when it came from another playlist).
    private func nextInGroup(deck: Int) -> (cue: VideoCue, index: Int?)? {
        guard let c = deckCue[deck], let g = c.group, let src = deckSource[deck] else { return nil }
        let current = src.token == listToken
        let list = current ? cues : src.cues
        guard (current ? playThrough : src.through).contains(g), let i = list.firstIndex(where: { $0.id == c.id }) else { return nil }
        var j = i + 1
        while list.indices.contains(j), list[j].group == g, skip(list[j]) { j += 1 }   // unusable files are passed over
        guard list.indices.contains(j), list[j].group == g else { return nil }
        return (list[j], current ? j : nil)
    }

    /// Seconds before its out point at which the live cue on `deck` must start fading out (end action "black").
    func fadeOutLead(deck: Int) -> Double? {
        guard let c = liveCue(deck), c.endAction == .black, c.fadeOut > 0, nextInGroup(deck: deck) == nil else { return nil }
        return c.fadeOut
    }

    /// The engine reached `fadeOutLead` before the out point.
    mutating func nearEnd(deck: Int) -> [DeckCommand] {
        fadeOutLead(deck: deck) == nil ? [] : stop()
    }

    /// The cue on `deck` reached its out point (or a still its time).
    mutating func deckEnded(deck: Int) -> [DeckCommand] {
        guard let c = liveCue(deck) else { return [] }
        // an unusable next cue in a play-through group: the group ends here (its end action), never black on air
        if c.endAction != .loop, let n = nextInGroup(deck: deck), !skip(n.cue) {
            // play-through group: the group's next cue. The selection moves past it only when it pointed at it
            // (the operator's own pick of what comes next stays).
            guard let idx = n.index else { return start(n.cue, source: deckSource[deck]!) }
            let keep = selected
            let out = start(n.cue, source: (listToken, cues, playThrough))
            selected = keep == idx ? idx + 1 : keep
            return out
        }
        switch c.endAction {
        case .hold, .loop: return []
        case .next: return go(auto: true)
        case .black:
            live = nil
            deckCue[deck] = nil
            return [.stop(deck: deck)]
        }
    }

    /// The engine finished a fade on `deck`. A deck that faded out (not the live one) is closed.
    mutating func fadeFinished(deck: Int) -> [DeckCommand] {
        guard deck != live, deck != armed, deckCue[deck] != nil else { return [] }
        deckCue[deck] = nil
        return [.stop(deck: deck)]
    }
}

/// Placing cues in a list (drop, drag): a group's cues stay together.
extension Array where Element == VideoCue {
    /// Where cues dropped before `before` (nil = at the end, or the end of `group`) go.
    func insertionIndex(before: UUID?, group: UUID?) -> Int {
        if let b = before, let i = firstIndex(where: { $0.id == b }) { return i }
        if let g = group, let last = lastIndex(where: { $0.group == g }) { return last + 1 }
        return count
    }

    /// New cues before the cue `before` (they join its group) or at the end of `group` / the list.
    mutating func insertCues(_ new: [VideoCue], before: UUID?, group: UUID?) {
        var add = new
        let target = before.flatMap { b in first { $0.id == b } }
        for i in add.indices { add[i].group = target != nil ? target!.group : group }
        insert(contentsOf: add, at: insertionIndex(before: target?.id, group: group))
    }

    /// New cues right after the cue `anchor`, in its group.
    mutating func insertCues(_ new: [VideoCue], after anchor: UUID) {
        guard let i = firstIndex(where: { $0.id == anchor }) else { insertCues(new, before: nil, group: nil); return }
        var add = new
        for k in add.indices { add[k].group = self[i].group }
        insert(contentsOf: add, at: i + 1)
    }

    /// Move cues (kept in list order) right after the cue `anchor`, into its group.
    mutating func moveCues(_ ids: [UUID], after anchor: UUID) {
        guard !ids.isEmpty, !ids.contains(anchor), let g = first(where: { $0.id == anchor }).map({ $0.group }) else { return }
        var moving = filter { ids.contains($0.id) }
        for k in moving.indices { moving[k].group = g }
        removeAll { ids.contains($0.id) }
        guard let i = firstIndex(where: { $0.id == anchor }) else { return }
        insert(contentsOf: moving, at: i + 1)
    }

    /// Put cues (kept in list order) in group `g`, at the place of the first one. If that place is inside another
    /// group, they go right after that group instead (a group's cues stay together).
    mutating func groupCues(_ ids: [UUID], into g: UUID) {
        guard let first = firstIndex(where: { ids.contains($0.id) }) else { return }
        var moving = filter { ids.contains($0.id) }
        for i in moving.indices { moving[i].group = g }
        let after = self[first...].first { !ids.contains($0.id) }?.id
        removeAll { ids.contains($0.id) }
        var at = after.flatMap { a in firstIndex { $0.id == a } } ?? count
        if at > 0, at < count, let og = self[at - 1].group, self[at].group == og, let last = lastIndex(where: { $0.group == og }) {
            at = last + 1
        }
        insert(contentsOf: moving, at: at)
    }

    /// Move cues (kept in list order) before the cue `before` (joining its group), or to the end of `group`
    /// (nil = the end of the list, outside any group). Moving a cue before itself does nothing.
    mutating func moveCues(_ ids: [UUID], before: UUID?, group: UUID?) {
        guard !ids.isEmpty, before.map({ !ids.contains($0) }) ?? true else { return }
        var moving = filter { ids.contains($0.id) }
        removeAll { ids.contains($0.id) }
        let target = before.flatMap { b in first { $0.id == b } }
        for i in moving.indices { moving[i].group = target != nil ? target!.group : group }
        insert(contentsOf: moving, at: insertionIndex(before: target?.id, group: target == nil ? group : nil))
    }
}

/// A cue list saved as a file (`.hmcues`), to load it in another production.
extension VideoCueList {
    static let fileExtension = "hmcues"

    /// What goes in the file: the cues, groups, name and switch settings (not the project's background and frames).
    var forFile: VideoCueList {
        var l = self
        l.background = nil
        l.frames = nil
        return l
    }

    /// A loaded list with new ids for its cues and groups (it can be loaded twice, or next to the list it came from).
    var freshCopy: VideoCueList {
        var l = forFile
        var map: [UUID: UUID] = [:]
        if var gs = l.groups {
            for i in gs.indices { let n = UUID(); map[gs[i].id] = n; gs[i].id = n }
            l.groups = gs
        }
        for i in l.cues.indices {
            l.cues[i].id = UUID()
            l.cues[i].group = l.cues[i].group.flatMap { map[$0] }
            l.cues[i].hiddenOn = []          // the outputs of the other production don't exist here
        }
        return l
    }

    /// Point missing media at files with the same name among `files` (a folder's contents, any depth).
    /// Same name more than once: the one whose folder is named like the old one, else the first.
    /// Returns how many cues were relinked.
    @discardableResult
    mutating func relink(using files: [String], exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Int {
        let byName = Dictionary(grouping: files) { ($0 as NSString).lastPathComponent.lowercased() }
        var n = 0
        for i in cues.indices where !exists(cues[i].path) {
            let old = cues[i].path as NSString
            guard let found = byName[old.lastPathComponent.lowercased()] else { continue }
            let folder = (old.deletingLastPathComponent as NSString).lastPathComponent.lowercased()
            cues[i].path = found.first { (($0 as NSString).deletingLastPathComponent as NSString).lastPathComponent.lowercased() == folder } ?? found[0]
            n += 1
        }
        return n
    }

    /// Every file in `folder` and its subfolders (for `relink`).
    static func files(in folder: URL) -> [String] {
        let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        return (e?.allObjects as? [URL] ?? []).map(\.path)
    }

    /// A package's file name in Media/ for each media path (each file once; same name → "name 2.ext").
    func packageNames() -> [String: String] {
        var out: [String: String] = [:], used = Set<String>()
        for path in cues.map(\.path) where out[path] == nil {
            let base = ((path as NSString).lastPathComponent as NSString)
            let stem = base.deletingPathExtension, ext = base.pathExtension
            var name = base as String, k = 2
            while used.contains(name.lowercased()) {
                name = "\(stem) \(k)" + (ext.isEmpty ? "" : ".\(ext)"); k += 1
            }
            used.insert(name.lowercased()); out[path] = name
        }
        return out
    }

    enum PackageError: Error { case holdsMedia, notPackage }

    /// This playlist as a package in `folder` (made here): `<name>.hmcues` + a Media folder with a copy
    /// of each file, so it can be sent on and loaded on another Mac. Returns how many media files were missing.
    func package(name: String, into folder: URL) throws -> Int {
        let fm = FileManager.default
        let inside = folder.standardizedFileURL.path + "/"
        if cues.contains(where: { URL(fileURLWithPath: $0.path).standardizedFileURL.path.hasPrefix(inside) }) { throw PackageError.holdsMedia }
        // the save panel already asked before replacing: the old folder goes to the Trash, but only an older
        // package (an .hmcues inside) or an empty folder: "replace" on a folder of other work must not bin it
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: folder.path, isDirectory: &isDir) {
            if isDir.boolValue {
                let inner = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                if !inner.isEmpty && !inner.contains(where: { $0.pathExtension.lowercased() == Self.fileExtension }) {
                    throw PackageError.notPackage
                }
            }
            try fm.trashItem(at: folder, resultingItemURL: nil)
        }
        let media = folder.appendingPathComponent("Media")
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        let names = packageNames()
        var out = forFile, missing = 0, copied = Set<String>()
        for (path, file) in names {
            let to = media.appendingPathComponent(file)
            guard fm.fileExists(atPath: path) else { missing += 1; continue }
            try fm.copyItem(at: URL(fileURLWithPath: path), to: to)   // APFS: a clone, instant
            copied.insert(path)
        }
        // a missing file keeps its old path (it may still turn up by relinking)
        for i in out.cues.indices where copied.contains(out.cues[i].path) {
            out.cues[i].path = media.appendingPathComponent(names[out.cues[i].path]!).path
        }
        if (out.name ?? "").isEmpty { out.name = name }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(out).write(to: folder.appendingPathComponent(name + "." + Self.fileExtension))
        return missing
    }

    /// A saved list as a fresh copy (new ids); missing media are looked for in the Media folder next to it
    /// (a package). Only there: a loose list in Downloads must not search, or link, the whole folder.
    static func read(from url: URL) throws -> VideoCueList {
        var l = try JSONDecoder().decode(VideoCueList.self, from: Data(contentsOf: url)).freshCopy
        if !l.missingFiles.isEmpty { l.relink(using: files(in: url.deletingLastPathComponent().appendingPathComponent("Media"))) }
        return l
    }

    /// `new` at the end of the playlist called `name` (any case), made at the end when there is none.
    /// The cues take that playlist's switch settings. Returns the playlists and the index of the one used.
    static func adding(_ new: [VideoCue], toListNamed name: String, in lists: [VideoCueList]) -> ([VideoCueList], Int) {
        var all = lists
        let k = all.firstIndex { ($0.name ?? "").caseInsensitiveCompare(name) == .orderedSame } ?? {
            var l = VideoCueList(); l.name = name; all.append(l); return all.count - 1
        }()
        all[k].cues += new.map { c in
            var c = c
            c.goOnAir = all[k].goOnAirDefault ?? false
            c.offAction = all[k].offActionDefault ?? .nothing
            return c
        }
        return (all, k)
    }

    /// Clips as an item for the director: at the end of the item `group`, or (nil, or that item is gone) as a new one
    /// at the end of the playlist `list` (made when there is none). `startOnAir`: a new item plays when the input goes
    /// on Program, else it waits there for GO. Leaving Program pauses it. Returns the playlists and the one used.
    static func addingItem(_ clips: [VideoCue], named name: String, to group: UUID? = nil, startOnAir: Bool,
                           toListNamed list: String, in lists: [VideoCueList]) -> ([VideoCueList], Int) {
        if let group, let k = lists.firstIndex(where: { $0.groups?.contains { $0.id == group } == true }) {
            var all = lists
            all[k].cues.insertCues(clips, before: nil, group: group)
            all[k].joinItems(clips.map(\.id), startOnAir: startOnAir)
            return (all, k)
        }
        var g = CueGroup(name: name)
        g.item = true
        var (all, k) = adding(clips, toListNamed: list, in: lists)
        for i in (all[k].cues.count - clips.count)..<all[k].cues.count {
            all[k].cues[i].group = g.id
            all[k].cues[i].goOnAir = startOnAir
            all[k].cues[i].offAction = .pause
        }
        all[k].groups = (all[k].groups ?? []) + [g]
        return (all, k)
    }

    func group(of c: VideoCue) -> CueGroup? { c.group.flatMap { id in groups?.first { $0.id == id } } }

    /// Cues that came into an item take its switch settings (from a clip already in it), so any order starts alike.
    mutating func joinItems(_ ids: [UUID], startOnAir: Bool = true) {
        for i in cues.indices where ids.contains(cues[i].id) {
            guard let g = group(of: cues[i]), g.item else { continue }
            let old = cues.first { $0.group == g.id && !ids.contains($0.id) }
            cues[i].goOnAir = old?.goOnAir ?? startOnAir
            cues[i].offAction = old?.offAction ?? .pause
        }
    }

    /// What one GO on cue `index` plays: its play-through group, else the cue alone. `seconds` = a file's length.
    func item(at index: Int, seconds: (String) -> Double?) -> CueItem? {
        guard cues.indices.contains(index) else { return nil }
        let c = cues[index], g = group(of: c)
        let run = g?.playThrough == true ? cues.filter { $0.group == g!.id } : [c]
        return CueItem(name: g?.name ?? c.displayName, cues: run, index: run.firstIndex { $0.id == c.id } ?? 0,
                       lengths: run.map { $0.length(file: seconds($0.path)) })
    }

    /// The list as the director picks from it: each group, and each cue outside a group, with its first cue.
    var pickable: [(name: String, first: Int)] {
        var out: [(name: String, first: Int)] = [], seen = Set<UUID>()
        for (i, c) in cues.enumerated() {
            if let g = group(of: c) {
                if seen.insert(g.id).inserted { out.append((name: g.name, first: i)) }
            } else { out.append((name: c.displayName, first: i)) }
        }
        return out
    }

    /// Cues whose media file is missing on this Mac.
    var missingFiles: [VideoCue] { cues.filter { !FileManager.default.fileExists(atPath: $0.path) } }
}

/// A Video Cue player beyond the first, as saved in a project: its playlists and the one shown.
struct VideoCuePlayerFile: Codable, Equatable {
    var lists: [VideoCueList]
    var shown: Int

    /// Players 2, 3, … to save (`lists`, `shown`, has an input): up to the last one that has cues or an input,
    /// so an empty player in between keeps its number; nil when none.
    static func save(_ players: [(lists: [VideoCueList], shown: Int, hasInput: Bool)]) -> [VideoCuePlayerFile]? {
        guard let last = players.lastIndex(where: { $0.hasInput || $0.lists.contains { !$0.cues.isEmpty } }) else { return nil }
        return players[...last].map { VideoCuePlayerFile(lists: $0.lists, shown: $0.shown) }
    }
}

/// Editors' uploads (the Video Cue inbox link): safe names, only media files, the inbox playlist per editor.
enum CueInbox {
    static let mediaExtensions: Set<String> = ["mov", "mp4", "m4v", "mxf", "mkv", "webm", "avi", "mts", "m2ts",
                                               "jpg", "jpeg", "png", "heic", "tif", "tiff", "gif",
                                               "wav", "mp3", "m4a", "aif", "aiff", "aac"]

    /// A file name from the browser made safe: its last part, no path characters, no leading dots;
    /// nil when it isn't a media file.
    static func fileName(_ raw: String) -> String? {
        var n = (raw as NSString).lastPathComponent.replacingOccurrences(of: ":", with: "_")
        n = String(n.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init))
        while n.hasPrefix(".") { n.removeFirst() }
        let ext = (n as NSString).pathExtension.lowercased()
        return mediaExtensions.contains(ext) && n.count > ext.count + 1 ? n : nil
    }

    /// The editor's name as typed on the page: no path or control characters, trimmed, at most 40 characters.
    static func editorName(_ raw: String) -> String {
        let bad = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
        var n = String(raw.unicodeScalars.filter { !bad.contains($0) }.map(Character.init))
        n = n.replacingOccurrences(of: "..", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return String(n.prefix(40))
    }

    /// Room for an upload: the file plus the uploads already running must leave `floor` bytes free (no overflow
    /// with a silly Content-Length).
    static func fits(size: Int, free: Int64, reserved: Int64, floor: Int64) -> Bool {
        size >= 0 && Int64(size) <= free - floor - reserved
    }

    /// An editor's note for the director: control characters out (new lines kept), at most 500 characters.
    static func note(_ s: String) -> String {
        let kept = s.unicodeScalars.filter { $0 == "\n" || !CharacterSet.controlCharacters.contains($0) }
        return String(String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
    }

    static func listName(editor: String) -> String { editor.isEmpty ? "Inbox" : "Inbox – \(editor)" }

    /// Bytes per second an upload may take: 200 Mbit/s leaves a gigabit network ~800 Mbit/s for NDI;
    /// half while a stream / recording / other output runs (the network and the recording disk are the show's).
    static func limit(live: Bool) -> Double { live ? 12_500_000 : 25_000_000 }

    /// Seconds to wait before reading more, after `bytes` in `elapsed` seconds, to stay at `limit` on average.
    static func wait(bytes: Int, elapsed: Double, limit: Double) -> Double { max(0, Double(bytes) / limit - elapsed) }

    /// `name` in `folder`, or "name 2.ext", "name 3.ext" … when taken: an upload never overwrites a file.
    static func freePath(_ name: String, in folder: String, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String {
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var path = (folder as NSString).appendingPathComponent(name), k = 2
        while exists(path) || exists(path + ".part") {
            path = (folder as NSString).appendingPathComponent("\(stem) \(k)" + (ext.isEmpty ? "" : ".\(ext)")); k += 1
        }
        return path
    }
}

/// One upload arriving in pieces: written to `<path>.part`, renamed to `path` when all `size` bytes are there.
struct InboxFile {
    let path: String
    let size: Int
    private(set) var written = 0
    private let handle: FileHandle

    init(path: String, size: Int) throws {
        self.path = path; self.size = size
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: path + ".part", contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path + ".part"))
    }

    /// Returns true when the file is complete (and in place). Bytes past `size` are dropped.
    mutating func write(_ d: Data) throws -> Bool {
        let take = d.prefix(size - written)
        try handle.write(contentsOf: take)
        written += take.count
        guard written >= size else { return false }
        try handle.close()
        try FileManager.default.moveItem(atPath: path + ".part", toPath: path)
        return true
    }

    /// The upload was cut off: nothing stays behind.
    func cancel() {
        try? handle.close()
        try? FileManager.default.removeItem(atPath: path + ".part")
    }
}
