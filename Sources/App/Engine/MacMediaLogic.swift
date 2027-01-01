import Foundation

// 3.0.8 Mac link, pictures and clips between the two Macs: the plain parts (tests/macmedia). No app types.
//
// The sub Mac says what it wants ("here", every 2 s and at every change); the main Mac sends exactly that and nothing else,
// for as long as it keeps hearing it. So nothing has to be undone when a Mac disappears, and everything comes back by itself.

enum MacVia: String, Codable, Sendable { case omt, ndi }
enum MacViaChoice: String, Codable, CaseIterable, Sendable { case auto, omt, ndi }

/// What this Mac can do. OMT and NDI are separate installs.
struct MacMediaCaps: Codable, Equatable, Sendable {
    var omtIn = false, omtOut = false, ndi = false
    /// OMT when both have it, else NDI, else nil.
    static func via(from: MacMediaCaps, to: MacMediaCaps, _ choice: MacViaChoice) -> MacVia? {
        let omt = from.omtOut && to.omtIn, ndi = from.ndi && to.ndi
        switch choice {
        case .auto: return omt ? .omt : (ndi ? .ndi : nil)
        case .omt: return omt ? .omt : nil
        case .ndi: return ndi ? .ndi : nil
        }
    }
}

enum MacMediaQuality: String, Codable, CaseIterable, Sendable {
    case high, normal, low
    /// OutputConfig.omtQuality
    var omt: Int { self == .high ? 100 : (self == .normal ? 50 : 1) }
    private var rank: Int { self == .high ? 2 : (self == .normal ? 1 : 0) }
    static func best(_ a: Self, _ b: Self) -> Self { a.rank >= b.rank ? a : b }

    /// About how much one picture needs. OMT: the project's own table (OutputEditor.omtRate); NDI has one quality, estimated.
    func megabits(_ via: MacVia, height: Int, fps: Double) -> Int {
        let k = height <= 720 ? 0 : (height <= 1080 ? 1 : 2)
        let at60: Double
        switch via {
        case .omt: at60 = [[136, 68, 45], [260, 200, 86], [600, 300, 200]][k][2 - rank]
        case .ndi: at60 = [90, 135, 250][k]
        }
        guard fps.isFinite, fps > 0 else { return 0 }
        return Int((at60 * min(fps, 240) / 60).rounded())
    }
}

/// One picture sent to the other Mac.
struct MacStream: Codable, Equatable, Hashable, Sendable {
    /// "cam:<input id>", "picture" (the combined Replay picture), "deck:0" / "deck:1"
    var key: String
    /// What the network shows: "MACHINE (name)".
    var name: String
    var via: MacVia
    var quality: MacMediaQuality
    static let picture = "picture"
    static func camera(_ id: UUID) -> String { "cam:" + id.uuidString }
    static func deck(_ k: Int) -> String { "deck:\(k)" }
    var cameraID: UUID? { key.hasPrefix("cam:") ? UUID(uuidString: String(key.dropFirst(4))) : nil }
    /// The picture of a Video Cue player, only to look at while the sub Mac's window operates it.
    static func cue(_ player: Int) -> String { "cue:\(player)" }
    var cuePlayer: Int? { key.hasPrefix("cue:") ? Int(key.dropFirst(4)) : nil }
    /// Its size and rate: at most 1280×720 and 30 a second (the window draws no more), the shape of the format.
    static func cueFormat(width: Int, height: Int, num: Int, den: Int) -> (width: Int, height: Int, num: Int, den: Int) {
        let k = min(1, 1280 / Double(max(1, width)), 720 / Double(max(1, height)))
        func even(_ v: Int) -> Int { max(16, Int((Double(v) * k).rounded()) & ~1) }
        var d = max(1, den)
        while Double(num) / Double(d) > 31 { d *= 2 }
        return (even(width), even(height), num, d)
    }
    var deckNumber: Int? { key == Self.deck(0) ? 0 : (key == Self.deck(1) ? 1 : nil) }
}

enum MacMediaNames {
    /// Fit for a source name "MACHINE (name)": one line, no brackets, not too long.
    static func clean(_ s: String, or other: String = "HongMix") -> String {
        let t = String(s.unicodeScalars.filter { u in
            switch u.properties.generalCategory { case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate: return false; default: return true }
        }.map { "()[]\"\\".unicodeScalars.contains($0) ? " " : Character($0) })
        let one = t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return one.isEmpty ? other : String(one.prefix(60)).trimmingCharacters(in: .whitespaces)
    }
    /// The same for a name on the network: NDI makes a space of each of these and the other Mac would not find the source
    /// (measured with every ASCII sign; a stream input is named after its address).
    static func net(_ s: String, or other: String = "HongMix") -> String { clean(String(s.map { "\"*/:<>?\\|".contains($0) ? " " : $0 }), or: other) }
    /// A stream's name on the network. Found sources are called "HOST (name)", and OMT cuts that off after 63 bytes (Bonjour's limit;
    /// measured 2027-01-01, NDI goes around it): the end was missing and the other Mac never found it. Korean has 3 bytes a letter.
    /// Too long: the picture's own name without the Mac's. `sub`: several Macs may send the same one (decks) and even have the same name: a short sign of
    /// this Mac is always with it. `id`: cameras that share a name, or would when it is cut. The sign comes from the camera itself, never
    /// from who came first: after a restart two cameras would change places (nobody sees that before it is on air).
    static func stream(mac: String, _ base: String, host: String, sub: Bool = false, id: String? = nil) -> String {
        let room = max(12, 63 - host.utf8.count - 3), full = net(mac + " " + base)
        if id == nil, !sub, full.utf8.count <= room - 2 { return full }      // 2: " 2" when the name is taken
        func cut(_ t: String, _ n: Int) -> String { var t = t; while t.utf8.count > n { t.removeLast() }; return t.trimmingCharacters(in: .whitespaces) }
        let own = net(base)
        if let id { let s = " " + sign(id); return cut(full.utf8.count <= room - 2 - s.utf8.count ? full : own, room - 2 - s.utf8.count) + s }
        guard sub else { return cut(own, room - 2) }
        let sign = sign(mac + "|" + host), tail = " " + sign + " " + own, name = cut(net(mac), max(0, room - 2 - tail.utf8.count))
        return name.isEmpty ? own + " " + sign : name + tail
    }
    private static func sign(_ t: String) -> String {
        var h: UInt32 = 2_166_136_261
        for b in t.utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return String(h % 46_656, radix: 36)
    }
    /// The operator's own OMT output: a name that does not fit could be seen but not received.
    static func omt(_ name: String, host: String = thisHost, leave: Int = 0) -> String {
        let room = 63 - host.utf8.count - 3 - leave
        guard room > 0, name.utf8.count > room else { return name }
        var t = name
        while t.utf8.count > room { t.removeLast() }
        return t.trimmingCharacters(in: .whitespaces)
    }
    static let thisHost: String = { var b = [CChar](repeating: 0, count: 256); gethostname(&b, 255); return String(cString: b) }()
    /// OMT works only when enough of the 63 bytes is left for a name.
    static func fitsOMT(host: String) -> Bool { host.utf8.count <= 46 }
    static func free(_ base: String, _ used: Set<String>) -> String {
        guard used.contains(base) else { return base }
        var n = 2
        while used.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
    /// The found source "MACHINE (name)" with this name; two Macs with the same name: the one on `host`. nil = not there, or not
    /// clear which.
    /// Based on SatelliteLink.programSource of PR #162 by otiumvisuals.
    static func source(_ found: [String], name: String, host: String) -> String? {
        let hits = found.filter { $0.hasSuffix("(\(name))") }
        if hits.count <= 1 { return hits.first }
        func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let h = plain(host.split(separator: ".").first.map(String.init) ?? host)
        let mine = hits.filter { plain(String($0.dropLast(name.count + 2))) == h }
        return mine.count == 1 ? mine[0] : nil
    }
    /// An input's source ("MACHINE (name)") is this stream.
    static func isSource(_ source: String, of name: String) -> Bool { !name.isEmpty && source.hasSuffix("(\(name))") }

    /// A name for a file or folder: nothing that leaves the folder, hides the file or that a disk refuses.
    static func file(_ s: String, or other: String) -> String {
        var t = clean(s.map { "/:*?<>|".contains($0) ? "-" : String($0) }.joined(), or: "")
        while t.hasPrefix(".") || t.hasPrefix(" ") || t.hasPrefix("-") { t.removeFirst() }
        while t.hasSuffix(".") || t.hasSuffix(" ") { t.removeLast() }
        while t.utf8.count > 180 { t.removeLast() }          // 255 bytes with the number and the end
        return t.isEmpty ? other : t
    }
    /// "2026-12-31", else nil: it becomes a folder.
    static func day(_ s: String) -> String? {
        let c = Array(s.utf8)
        guard c.count == 10, c.enumerated().allSatisfy({ $0.offset == 4 || $0.offset == 7 ? $0.element == 45 : (48...57).contains($0.element) }) else { return nil }
        return s
    }
    static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
    /// "0004 CAM2 Title 05.41.47.mov"; sent again: "0004 CAM2 Title 05.41.47 2.mov"
    static func clipFile(number: Int, camera: Int, title: String, clock: String, copy: Int = 0) -> String {
        let at = String(clock.prefix(8)).replacingOccurrences(of: ":", with: ".")
        return file(String(format: "%04d CAM%d", number, camera + 1) + (title.isEmpty ? "" : " " + String(file(title, or: "").prefix(40))) + (at.contains("-") ? "" : " " + at), or: "Clip") + (copy > 0 ? " \(copy + 1)" : "") + ".mov"
    }
}

// MARK: - What the sub Mac wants

struct MacMediaHere: Codable, Equatable, Sendable {
    var client: UUID
    var name: String
    var caps = MacMediaCaps()
    var via = MacViaChoice.auto
    var quality = MacMediaQuality.normal
    /// The ticked cameras of the main Mac.
    var cameras: [UUID] = []
    /// Cameras that come another way than `via` (id: way).
    var vias: [String: MacViaChoice]?
    /// The combined Replay picture.
    var picture = false
    /// The Video Cue player its window operates now.
    var cue: Int?
    /// Its Replay decks, sent to the main Mac now.
    var decks: [MacStream] = []
    /// Cameras of the main Mac that are on air here.
    var airs: [UUID]?
    var host = ""
    /// It has clips to send.
    var clips = false
    static let most = 32

    /// nil = not understood or too much.
    static func read(_ d: Data) -> MacMediaHere? {
        guard d.count <= 32_000, var h = try? JSONDecoder().decode(Self.self, from: d), h.cameras.count <= most, h.decks.count <= 2,
              h.decks.allSatisfy({ $0.deckNumber != nil }), Set(h.decks.map(\.key)).count == h.decks.count else { return nil }
        h.name = MacMediaNames.clean(h.name)
        h.host = String(h.host.prefix(200))
        for i in h.decks.indices { h.decks[i].name = MacMediaNames.net(h.decks[i].name) }
        var seen = Set<UUID>()
        h.cameras = h.cameras.filter { seen.insert($0).inserted }
        h.vias = h.vias?.filter { k, _ in UUID(uuidString: k).map(seen.contains) ?? false }
        return h
    }
}

struct MacCamera: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var number: Int
    var name: String
}

/// The main Mac's side: who is here and what they get.
struct MacMediaBook {
    struct Client: Equatable {
        var here: MacMediaHere
        var heard: Double
        /// Ticked (true) or unticked (false) on the main Mac; stays until the sub Mac's own list says the same.
        var asked: [UUID: Bool] = [:]
        var cameras: [UUID] { here.cameras.filter { asked[$0] != false } }
    }
    static let leaves = 10.0, most = 8
    /// The Video Cue picture is only to look at: it stops sooner.
    static let cueLeaves = 5.0
    private(set) var clients: [UUID: Client] = [:]
    /// A camera keeps its name while HongMix runs: ticked again, the sub Mac's input finds it again.
    private var names: [String: String] = [:]
    /// What runs: its quality and what each Mac that receives it asked for.
    private var held: [String: (quality: MacMediaQuality, wishes: [UUID: MacMediaQuality])] = [:]
    /// One transfer at a time, also with several sub Macs.
    private(set) var turn: UUID?

    var isEmpty: Bool { clients.isEmpty }

    @discardableResult mutating func hear(_ h: MacMediaHere, now: Double) -> Bool {
        guard clients[h.client] != nil || clients.count < Self.most else { return false }
        var c = clients[h.client] ?? Client(here: h, heard: now)
        c.here = h; c.heard = now
        c.asked = c.asked.filter { h.cameras.contains($0.key) != $0.value }
        clients[h.client] = c
        pass()
        return true
    }
    mutating func ask(_ camera: UUID, _ client: UUID, _ on: Bool) {
        guard var c = clients[client] else { return }
        c.asked[camera] = c.here.cameras.contains(camera) == on ? nil : on
        clients[client] = c
    }
    /// Who was not heard for 10 s is gone. Returns them.
    mutating func expire(now: Double) -> [UUID] {
        let gone = clients.filter { now - $0.value.heard >= Self.leaves }.map(\.key)
        for g in gone { clients[g] = nil }
        for (id, c) in clients where c.here.cue != nil && now - c.heard >= Self.cueLeaves { clients[id]?.here.cue = nil }
        if !gone.isEmpty { pass() }
        return gone
    }
    private mutating func pass() {
        if let t = turn, clients[t]?.here.clips == true { return }
        turn = clients.filter { $0.value.here.clips }.map(\.key).min { $0.uuidString < $1.uuidString }
    }

    /// The cameras' names outlive a restart: two cameras renamed to each other's name would change places on the sub Macs otherwise.
    /// `cameras`: the ones here now; of old projects only some are kept.
    func kept(cameras: [MacCamera]) -> [String: String] {
        let all = names.filter { $0.key != MacStream.picture }, now = Set(cameras.map { MacStream.camera($0.id) })
        return all.count <= 400 ? all : all.filter { now.contains($0.key) }
    }
    mutating func restore(_ n: [String: String]) { names.merge(n) { a, _ in a } }

    /// Exactly what has to go out now. One stream per picture and way, at the best quality anybody asked for.
    /// `used`: the names of the other outputs. `cues`: the Video Cue players that have an input.
    mutating func streams(mac: String, host: String = "", cameras: [MacCamera], caps: MacMediaCaps, used: Set<String>, cues: Set<Int> = []) -> [MacStream] {
        var out: [MacStream] = [], uses = [MacMediaNames.stream(mac: mac, "Replay", host: host): 1], now: [String: (quality: MacMediaQuality, wishes: [UUID: MacMediaQuality])] = [:], wishes: [String: [UUID: MacMediaQuality]] = [:]
        for c in cameras { uses[MacMediaNames.stream(mac: mac, c.name, host: host), default: 0] += 1 }
        /// A plain name only for a camera that has it alone and whole.
        func plain(_ key: String, _ base: String, _ taken: Set<String>) -> String {
            let n = MacMediaNames.stream(mac: mac, base, host: host)
            guard MacStream(key: key, name: "", via: .ndi, quality: .normal).cameraID != nil else { return n }
            return uses[n] ?? 0 <= 1 && !taken.contains(n) && n == MacMediaNames.net(mac + " " + base) ? n : MacMediaNames.stream(mac: mac, base, host: host, id: key)
        }
        func add(_ key: String, _ base: String, _ c: Client, _ book: inout MacMediaBook, _ way: MacViaChoice? = nil) {
            guard let via = MacMediaCaps.via(from: caps, to: c.here.caps, way ?? c.here.via) else { return }
            wishes[key + "|" + via.rawValue, default: [:]][c.here.client] = c.here.quality
            if let i = out.firstIndex(where: { $0.key == key && $0.via == via }) { out[i].quality = .best(out[i].quality, c.here.quality); return }
            let name = book.names[key] ?? { let t = used.union(book.names.values); return MacMediaNames.free(plain(key, base, t), t) }()
            book.names[key] = name
            out.append(MacStream(key: key, name: name, via: via, quality: c.here.quality))
        }
        for c in clients.values.sorted(by: { $0.here.client.uuidString < $1.here.client.uuidString }) {
            if c.here.picture { add(MacStream.picture, "Replay", c, &self) }
            if let n = c.here.cue, cues.contains(n) { add(MacStream.cue(n), "Video Cue \(n)", c, &self) }
            for cam in cameras where c.cameras.contains(cam.id) { add(MacStream.camera(cam.id), cam.name, c, &self, c.here.vias?[cam.id.uuidString]) }
        }
        // Another quality starts a stream again, and it may be on air on a sub Mac. So what runs stays when another Mac comes or goes;
        // it changes only when the one Mac that receives it asks for another. NDI has one quality.
        for i in out.indices {
            let slot = out[i].key + "|" + out[i].via.rawValue, w = wishes[slot] ?? [:]
            if out[i].cuePlayer != nil { out[i].quality = .low } else if out[i].via == .ndi { out[i].quality = .normal }
            else if let h = held[slot], w.count > 1 || w.first.map({ h.wishes[$0.key] == nil || h.wishes[$0.key] == $0.value }) == true { out[i].quality = h.quality }
            wishes[slot] = nil
            now[slot] = (out[i].quality, w)
        }
        held = now
        return out
    }

    /// The decks that come back from sub Macs: input name on this Mac and what it receives.
    func returns(caps: MacMediaCaps) -> [(input: String, stream: MacStream, host: String, client: UUID)] {
        let senders = clients.values.filter { !$0.here.decks.isEmpty }.sorted { $0.here.client.uuidString < $1.here.client.uuidString }
        return senders.enumerated().flatMap { n, c in
            c.here.decks.filter { $0.via == .omt ? caps.omtIn : caps.ndi }.map {
                ("Sub Replay " + ($0.deckNumber == 0 ? "A" : "B") + (n == 0 ? "" : " \(n + 1)"), $0, c.here.host, c.here.client)
            }
        }
    }
}

/// The input that receives a picture, and the source HongMix gave it. Another source there now = the operator chose it: hands off.
struct MacPlace: Codable, Equatable {
    var input: UUID, source: String
    /// Sources HongMix gave it before: a project saved then has one of them.
    var past: [String] = []
    func now(_ s: String) -> MacPlace { s == source ? self : MacPlace(input: input, source: s, past: Array(([source] + past.filter { $0 != s && $0 != source }).prefix(6))) }
    /// The input for this picture among `inputs` (id, source). `mine`: HongMix set its source, so HongMix may correct it. An input that
    /// holds another picture is never taken, whatever its name says.
    static func find(_ key: String, name: String, places: [String: MacPlace], inputs: [(id: UUID, source: String)]) -> (id: UUID, mine: Bool)? {
        func holds(_ p: MacPlace) -> Bool { inputs.contains { $0.id == p.input && !$0.source.isEmpty && ($0.source == p.source || p.past.contains($0.source)) } }
        if let p = places[key], holds(p) { return (p.input, true) }
        let others = Set(places.filter { $0.key != key && holds($0.value) }.map(\.value.input))
        return inputs.first { MacMediaNames.isSource($0.source, of: name) && !others.contains($0.id) }.map { ($0.id, false) }
    }
}

/// Inputs that appear by themselves, once: not again after a reconnect, and not again when the operator deleted them.
struct MacInputBook {
    private var made: Set<String> = []
    private var senders: [String: UUID] = [:]
    /// `sources`: what the project's inputs receive. True = add it now (and it counts as added).
    mutating func wants(_ s: MacStream, sources: [String]) -> Bool {
        if sources.contains(where: { MacMediaNames.isSource($0, of: s.name) }) { made.insert(s.key); return false }
        return !made.contains(s.key)
    }
    mutating func added(_ s: MacStream) { made.insert(s.key) }
    /// No longer sent on purpose (unticked, "send to the main Mac" off): the next time counts as new.
    mutating func forget(_ key: String) { made.remove(key) }
    /// What is sent now, and by which Mac. Stopped by a Mac that is here: the next time counts as new. A Mac that is only out of reach
    /// has not stopped.
    mutating func sent(_ now: [String: UUID], here: Set<UUID>) {
        for (k, mac) in senders where now[k] == nil && here.contains(mac) { forget(k); senders[k] = nil }
        senders.merge(now) { $1 }
    }
    /// Another project: it gets them all once.
    mutating func newProject() { made = [] }
    var keys: Set<String> { get { made } set { made = newValue } }
}

/// What the main Mac shows a sub Mac.
struct MacMediaState: Codable, Equatable, Sendable {
    var name = "", host = ""
    var caps = MacMediaCaps()
    var height = 1080, fps = 60.0
    var cameras: [MacCamera] = []
    var sending: [MacStream] = []
    var asked: [String: [String: Bool]] = [:]       // client → camera → ticked there
    var here: [String] = []                         // clients
    var pictureProblem = false
    /// Did not start: key → text in that Mac's language
    var failed: [String: String] = [:]
    var airs: [UUID]?                               // clients whose deck is on air here
    var turn: UUID?
    var have: [UUID] = []                           // clips that arrived
    var again: [String: Int] = [:]                  // clip → how often "again" was pressed there

    static func read(_ d: Data) -> MacMediaState? {
        guard d.count < 1 << 20, var s = try? JSONDecoder().decode(Self.self, from: d), s.fps.isFinite else { return nil }
        s.cameras = Array(s.cameras.prefix(200)); s.name = MacMediaNames.clean(s.name)
        return s
    }
}

// MARK: - Clips

struct MacClip: Codable, Equatable, Identifiable, Sendable {
    enum Step: String, Codable, Sendable { case waiting, making, sending, done, failed }
    enum Why: String, Codable, Sendable { case footage, make, space, folder, refused, send, gone }
    var id: UUID
    var number: Int
    var name = ""
    var camera = 0
    var cameraName = ""
    var inText = "", outText = ""
    var seconds = 0.0
    var at = 0.0                        // OUT, seconds since 1970: where it stands in the list
    var day = ""
    var file = ""
    var bytes: Int64 = 0
    var picture: Data?                  // JPEG
    var step = Step.waiting
    var progress = 0.0
    var why: Why?
    var note = ""                       // what the link said
    /// Written into the shared folder: nothing is sent.
    var shared = false
    /// How often it was started again on the sub Mac: a higher number may take the place of a file that arrived.
    var copy: Int?
    static let tag = "clip"

    /// nil = refused.
    static func read(_ d: Data) -> MacClipNews? {
        guard d.count <= 200_000, var n = try? JSONDecoder().decode(MacClipNews.self, from: d) else { return nil }
        var c = n.clip
        guard (0...9_999_999).contains(c.number), (0..<4).contains(c.camera), c.seconds.isFinite, (0...86_400).contains(c.seconds),
              c.at.isFinite, abs(c.at) < 1e11, c.bytes >= 0, c.bytes < 1 << 44, (0...1_000_000).contains(c.copy ?? 0), (c.picture?.count ?? 0) <= 100_000 else { return nil }
        c.progress = c.progress.isFinite ? min(1, max(0, c.progress)) : 0
        c.name = String(MacMediaNames.clean(c.name, or: "").prefix(80)); c.cameraName = String(MacMediaNames.clean(c.cameraName, or: "").prefix(60))
        c.note = String(MacMediaNames.clean(c.note, or: "").prefix(120))
        c.inText = String(c.inText.prefix(16)); c.outText = String(c.outText.prefix(16))
        guard let day = MacMediaNames.day(c.day) else { return nil }
        c.day = day
        if !c.file.isEmpty { c.file = MacMediaNames.file(c.file, or: "Clip.mov"); guard c.file.lowercased().hasSuffix(".mov") || c.file.lowercased().hasSuffix(".mp4") else { return nil } }
        n.clip = c
        return n
    }
}
struct MacClipNews: Codable, Sendable { var client: UUID; var clip: MacClip }
struct MacClipIDs: Codable, Sendable { var client: UUID; var clips: [UUID] }

/// The sub Mac's clips on their way, one after the other.
struct MacClipQueue {
    static let most = 300
    private(set) var clips: [MacClip] = []
    private var againSeen: [UUID: Int] = [:]
    /// What of the recording a clip is made of.
    struct Cut: Equatable { var inFrame: Int64, outFrame: Int64, camera: Int }
    private var cuts: [UUID: Cut] = [:]
    private var edits: [UUID: (cut: Cut, since: Double)] = [:]

    subscript(id: UUID) -> MacClip? { clips.first { $0.id == id } }
    mutating func add(_ c: MacClip) {
        guard self[c.id] == nil else { return }
        clips.append(c)
        while clips.count > Self.most, let i = clips.firstIndex(where: { $0.step == .done || $0.step == .failed }) { cuts[clips.remove(at: i).id] = nil }
    }
    mutating func remove(_ id: UUID) { clips.removeAll { $0.id == id }; cuts[id] = nil }
    mutating func making(_ id: UUID, _ c: Cut) { change(id) { $0.step = .making }; cuts[id] = c }
    /// Sent with another IN, OUT or angle than the clip has `now`.
    func outdated(_ now: [UUID: Cut]) -> [UUID] { clips.filter { c in c.step == .done && now[c.id].map { $0 != cuts[c.id] } == true }.map(\.id) }
    /// The ones to send again by themselves: nobody has touched IN, OUT or angle for three seconds. The main Mac plays the old file until
    /// the new one is complete there.
    mutating func settled(_ now: [UUID: Cut], at t: Double) -> [UUID] {
        let old = outdated(now)
        edits = edits.filter { old.contains($0.key) }
        for id in old where edits[id]?.cut != now[id] { if let c = now[id] { edits[id] = (c, t) } }
        return old.filter { edits[$0].map { t - $0.since >= 3 } == true }
    }
    @discardableResult mutating func change(_ id: UUID, _ f: (inout MacClip) -> Void) -> MacClip? {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return nil }
        f(&clips[i]); return clips[i]
    }
    var waits: Bool { clips.contains { ![.done, .failed].contains($0.step) } }

    /// The next one to make into a file. Made also without a connection: the footage could be gone later. `kept`: at most this many
    /// finished files wait on the disk.
    func toMake(kept: Int = 20) -> UUID? {
        guard !clips.contains(where: { $0.step == .making }), clips.filter({ $0.step == .waiting && !$0.file.isEmpty }).count < kept else { return nil }
        return clips.first { $0.step == .waiting && $0.file.isEmpty }?.id
    }
    /// The next file to send: one at a time, when it is this Mac's turn.
    func toSend(up: Bool, turn: Bool) -> UUID? {
        guard up, turn, !clips.contains(where: { $0.step == .sending }) else { return nil }
        return clips.first { $0.step == .waiting && !$0.file.isEmpty }?.id
    }
    mutating func made(_ id: UUID, file: String, bytes: Int64) { change(id) { $0.step = .waiting; $0.file = file; $0.bytes = bytes; $0.progress = 0; $0.why = nil } }
    mutating func fail(_ id: UUID, _ why: MacClip.Why, _ note: String = "") { change(id) { $0.step = .failed; $0.why = why; $0.note = note } }
    /// From the start: the file is made again.
    mutating func again(_ id: UUID) { change(id) { if $0.step == .failed || $0.step == .done { $0.step = .waiting; $0.file = ""; $0.bytes = 0; $0.progress = 0; $0.why = nil; $0.note = ""; $0.copy = ($0.copy ?? 0) + 1 } } }
    /// "Again" on the main Mac: a count that went up. Returns the clips that start again. `have`: they are there (an old count, the
    /// connection was only lost).
    mutating func again(from main: [String: Int], have: [UUID] = []) -> [UUID] {
        var out: [UUID] = []
        for (k, n) in main { if let id = UUID(uuidString: k), self[id] != nil, n > againSeen[id] ?? 0 { againSeen[id] = n; if !have.contains(id) { again(id); out.append(id) } } }
        return out
    }
    /// The main Mac started new and counts from the beginning.
    mutating func newMain() { againSeen = [:] }
    /// It is another Mac: what the one before got is not its business, what was not sent yet goes to it.
    mutating func otherMain() {
        newMain()
        for c in clips { if c.step == .done || c.step == .failed { remove(c.id) } else if c.step == .sending, !c.shared { change(c.id) { $0.step = .waiting; $0.progress = 0 } } }
    }
}

/// The main Mac's list of sub Mac clips.
struct MacClipShelf: Equatable {
    struct Item: Identifiable, Equatable {
        var clip: MacClip
        var client: UUID
        var mac: String
        /// On this Mac, whole.
        var path: String?
        /// Sent again while the earlier file is here: that one stays (it may be on a deck) until the new one has arrived.
        var next: MacClip?
        /// The clip whose file is still to come.
        var wanted: MacClip? { path == nil ? clip : next }
        var here = true                 // its Mac is connected
        /// The file is there but not seen yet (a shared folder shows it late).
        var looking = false
        var id: UUID { clip.id }
        enum Shown: Equatable { case announced, coming(Double), ready, lost, failed(MacClip.Why) }
        var shown: Shown {
            if path != nil { return .ready }
            if clip.step == .failed { return .failed(clip.why ?? .send) }
            if !here { return .lost }
            return clip.step == .sending ? .coming(clip.progress) : (clip.step == .done ? .coming(1) : .announced)
        }
    }
    static let most = 1000
    private(set) var items: [Item] = []
    private(set) var again: [UUID: Int] = [:]
    private var hidden: Set<UUID> = []

    subscript(id: UUID) -> Item? { items.first { $0.id == id } }

    /// News of a clip. A picture that is not sent again stays.
    mutating func take(_ c: MacClip, client: UUID, mac: String) {
        guard !hidden.contains(c.id) else { return }
        if let i = items.firstIndex(where: { $0.id == c.id }) {
            guard items[i].client == client else { return }
            var n = c
            n.picture = c.picture ?? items[i].next?.picture ?? items[i].clip.picture
            if items[i].path == nil { items[i].clip = n }
            else if c.copy ?? 0 > items[i].clip.copy ?? 0 { items[i].next = c.step == .failed ? nil : n; items[i].clip.name = c.name }
            else {
                n.file = items[i].clip.file; n.day = items[i].clip.day; n.bytes = items[i].clip.bytes; n.step = .done
                items[i].clip = n
            }
             items[i].mac = mac; items[i].here = true
        } else {
            items.append(Item(clip: c, client: client, mac: mac))
            if items.count > Self.most { items.removeFirst(items.count - Self.most) }
        }
    }
    /// A file is only taken when it was announced, with this size, and is not here yet.
    func accepts(_ id: UUID, bytes: Int64) -> Bool { self[id]?.wanted.map { !$0.shared && $0.bytes == bytes && bytes > 0 } ?? false }
    /// The announced clip a file belongs to: a Mac sends one at a time.
    func coming(file: String, bytes: Int64) -> UUID? {
        let c = items.filter { $0.wanted?.step == .sending && accepts($0.id, bytes: bytes) }
        return (c.first { $0.wanted?.file == file } ?? (c.count == 1 ? c[0] : nil))?.id
    }
    mutating func arrived(_ id: UUID, path: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        if let n = items[i].next { items[i].clip = n; items[i].next = nil }
        items[i].path = path; items[i].clip.step = .done; items[i].clip.why = nil; items[i].looking = false
    }
    mutating func set(_ id: UUID, _ f: (inout Item) -> Void) { if let i = items.firstIndex(where: { $0.id == id }) { f(&items[i]) } }
    /// Which clips that Mac still has. The others can't come any more (it was restarted).
    mutating func onlyComing(_ ids: Set<UUID>, client: UUID) {
        for i in items.indices where items[i].client == client && !ids.contains(items[i].id) {
            items[i].next = nil
            guard items[i].path == nil else { continue }
            items[i].clip.step = .failed; items[i].clip.why = .gone
        }
    }
    mutating func connected(_ clients: Set<UUID>) { for i in items.indices { let h = clients.contains(items[i].client); if items[i].here != h { items[i].here = h } } }
    mutating func askAgain(_ id: UUID) {
        guard self[id] != nil else { return }
        again[id, default: 0] += 1
        set(id) { $0.path = nil; $0.next = nil; $0.clip.step = .waiting; $0.clip.why = nil; $0.clip.progress = 0; $0.clip.file = "" }
    }
    /// Off the list; the file stays where it is.
    mutating func hide(_ id: UUID) { hidden.insert(id); items.removeAll { $0.id == id }; again[id] = nil }
    func have(_ client: UUID? = nil) -> [UUID] { items.filter { $0.path != nil }.map(\.id) }
}

/// Files the main Mac looks for: once a second, 20 times.
struct MacClipLooks {
    enum Step { case later, look, giveUp }
    static let most = 20
    private var tries: [UUID: Int] = [:]
    var ids: [UUID] { Array(tries.keys) }
    mutating func done(_ id: UUID) { tries[id] = nil }
    /// `free`: the disk can be asked now (while it is busy nothing counts). `folder`: it is known where to look.
    mutating func next(_ id: UUID, free: Bool, folder: Bool) -> Step {
        let n = tries[id] ?? 0
        tries[id] = n
        guard free else { return .later }
        guard n < Self.most else { done(id); return .giveUp }
        tries[id] = n + 1
        return folder ? .look : .later
    }
}

/// The clip list with both Macs' clips: `own` in its order (newest first), the others put in by the time of their OUT.
enum MacClipMerge {
    enum Row<A, B> { case own(A), sub(B) }
    static func rows<A, B>(_ own: [(A, Double?)], _ sub: [(B, Double)]) -> [Row<A, B>] {
        var out: [Row<A, B>] = [], rest = sub.sorted { $0.1 > $1.1 }[...]
        for (o, t) in own {
            if let t { while let s = rest.first, s.1 > t { out.append(.sub(s.0)); rest = rest.dropFirst() } }
            out.append(.own(o))
        }
        return out + rest.map { .sub($0.0) }
    }
}

// MARK: - Shared folder

enum MacShared {
    static let folder = "HongMix Sub Replay"
    static func marker(_ id: UUID) -> String { ".hongmix-link-" + id.uuidString }
    /// Where the sub Mac's folder may be on this Mac: the chosen one, the same path, the same path on any other disk of the same name.
    static func candidates(theirs: String, mine: String, volumes: [String]) -> [String] {
        var out: [String] = mine.isEmpty ? [] : [mine]
        guard theirs.hasPrefix("/"), theirs.utf8.count < 1000, !theirs.contains("\0"), !theirs.split(separator: "/").contains("..") else { return out }
        out.append(theirs)
        let p = theirs.split(separator: "/").map(String.init)
        if p.count >= 2, p[0] == "Volumes" {
            let rest = p.dropFirst(2)
            func base(_ s: String) -> String {      // "Show-1" is a second mount of "Show"
                guard let i = s.lastIndex(of: "-"), s[s.index(after: i)...].allSatisfy(\.isNumber), i > s.startIndex else { return s }
                return String(s[..<i])
            }
            for v in volumes where base(v).lowercased() == base(p[1]).lowercased() { out.append("/" + (["Volumes", v] + rest).joined(separator: "/")) }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }
}
struct MacFolderAsk: Codable, Sendable { var client: UUID; var path: String; var marker: UUID }
