import Foundation
import Combine

// Mac link, Clip Studio: the sub Mac opens the main Mac's running recording in a folder both Macs share and sends
// finished items to the main Mac's Video Cue. Only names go over the link; the video stays in the shared folder.
//
//   ClipMirror (sub)  ◀═ names of the running recordings, items ═  ClipHost (main)
//   finds the file in a mounted folder                             looks for the clips in its own Clips folders only,
//   "item": clip file names, name, start   ═══════════════════▶    adds them to Video Cue and answers

struct ClipLinkState: Codable, Equatable, Sendable {
    struct Recording: Codable, Equatable, Sendable { var name: String; var file: String }
    var recordings: [Recording] = []
    /// Items in the "Clip Studio" list: clips sent with one of these names are added to it.
    var items: [String] = []
    /// Another one after the main Mac's HongMix started again: it no longer knows what it took.
    var run = ""
}

@MainActor final class ClipHost: MacToolHost {
    private let state: () -> ClipLinkState
    private let take: (ClipItemFile, @escaping (_ error: String?) -> Void) -> Void
    init(state: @escaping () -> ClipLinkState, take: @escaping (ClipItemFile, @escaping (_ error: String?) -> Void) -> Void) {
        self.state = state; self.take = take
    }
    private let run = UUID().uuidString
    func macState() -> any Codable & Sendable { var s = state(); s.run = run; return s }
    func macCommand(_ name: String, _ body: Data, reply: @escaping (Data?, String?) -> Void) {
        if name == "took", let id = try? JSONDecoder().decode(String.self, from: body) {
            switch items[id] {
            case nil:           // not here (yet): the sub Mac is told so, and that stays true when the item itself comes late
                remember(id, .done(false)); reply(taken(false), nil)
            case .done(let ok)?: reply(taken(ok), nil)
            case .working(let w)?: items[id] = .working(w + [{ [weak self] in reply(self?.taken($0), nil) }])
            }
            return
        }
        guard name == "item", let item = ClipItemFile.read(body) else { return reply(nil, L("메인 맥이 요청을 읽지 못했습니다")) }
        guard let id = item.id else { return take(item) { reply(nil, $0) } }
        guard items[id] == nil else { return reply(nil, L("메인 맥이 이 변경을 받지 않았습니다")) }
        remember(id, .working([]))
        take(item) { [weak self] e in
            reply(nil, e)
            guard let self, case .working(let waiting)? = self.items[id] else { return }
            self.items[id] = .done(e == nil)
            waiting.forEach { $0(e == nil) }
        }
    }
    /// What became of the last items: a sub Mac whose answer got lost with the link asks again ("took").
    private enum Fate { case working([(Bool) -> Void]), done(Bool) }
    private var items: [String: Fate] = [:], order: [String] = []
    private func remember(_ id: String, _ f: Fate) {
        items[id] = f; order.append(id)
        if order.count > 200 { items[order.removeFirst()] = nil }
    }
    struct Taken: Codable { var ok: Bool; var run: String }
    private func taken(_ ok: Bool) -> Data? { try? JSONEncoder().encode(Taken(ok: ok, run: run)) }
}

@MainActor final class ClipMirror: ObservableObject, MacToolMirror {
    @Published private(set) var state = ClipLinkState()
    /// The main Mac's running recordings as this Mac sees them, by file name.
    @Published private(set) var found: [String: URL] = [:]
    private(set) var up = false
    static let folderKey = "clipLinkFolder"
    private let link: any MacLinking, root: String
    private let disk = DispatchQueue(label: "clipstudio.link", qos: .utility)      // never the main thread: a share can hang
    private var looking = false, nextLook = -Double.infinity

    init(link: any MacLinking, root: String = "/Volumes") { self.link = link; self.root = root }

    var missing: Bool { up && state.recordings.contains { found[$0.file] == nil } }
    var first: URL? { state.recordings.lazy.compactMap { self.found[$0.file] }.first }
    /// The main Mac is writing this file now, also while it is paused.
    func records(_ u: URL) -> Bool { up && state.recordings.contains { found[$0.file] == u } }

    func macApply(state d: Data) {
        guard let s = try? JSONDecoder().decode(ClipLinkState.self, from: d), s != state else { return }
        let new = s.recordings != state.recordings
        state = s
        if new { look(now: true) }
    }
    func macLink(up on: Bool) {
        guard up != on else { return }
        objectWillChange.send(); up = on
        guard on else { return }
        look(now: true)
        let l = unsure; unsure = [:]
        for (id, f) in l { confirm(id, f.error, f.run, f.done) }
    }
    func macReset() {
        state = ClipLinkState(); found = [:]
        let l = unsure; unsure = [:]
        for f in l.values { f.done(Self.noAnswer) }
    }

    /// Looks for the recordings that were not found yet and whether the found ones are still there (the share can come back
    /// at another place): at once, or every 5 s (less often where looking takes long).
    func look(now: Bool = false) {
        let clock = ProcessInfo.processInfo.systemUptime
        let want = state.recordings.map(\.file), had = found
        guard up, !want.isEmpty, !looking, now || clock >= nextLook else { return }
        looking = true
        let known = [UserDefaults.standard.string(forKey: Self.folderKey)].compactMap { $0 } + had.values.map { $0.deletingLastPathComponent().path }
        disk.async { [root] in
            let gone = want.filter { f in had[f].map { !FileManager.default.fileExists(atPath: $0.path) } ?? false }
            let hits = ClipShare.find(want.filter { had[$0] == nil || gone.contains($0) }, known: known, root: root).mapValues { ClipMath.realFile($0) ?? $0 }      // as Clip Studio names its files
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.looking = false
                let end = ProcessInfo.processInfo.systemUptime
                self.nextLook = end + max(5, (end - clock) * 10)
                for f in gone where hits[f] == nil && self.found[f] == had[f] { self.found[f] = nil }
                for (f, u) in hits where self.found[f] != u { self.found[f] = u }
                // it changed while we looked
                if self.state.recordings.contains(where: { !want.contains($0.file) && self.found[$0.file] == nil }) { self.look(now: true) }
            } }
        }
    }
    /// Looks there first, also for a recording that was found somewhere else (a copy with the same name).
    func use(folder: URL) { UserDefaults.standard.set(folder.path, forKey: Self.folderKey); found = [:]; look(now: true) }

    /// Sends an item. When the link drops before the answer, the item is not sent again: after the link is back the main Mac is
    /// asked whether it took it.
    func send(_ item: ClipItemFile, done: @escaping (_ error: String?) -> Void) {
        var item = item
        let id = UUID().uuidString
        item.id = id
        var open = true
        let finish: (String?) -> Void = { e in if open { open = false; done(e) } }
        let was = up, run = state.run
        link.ask(.clips, "item", item) { [weak self] _, e in
            guard let e, was, let self else { return finish(e) }       // not connected, not allowed, or an older main Mac: it was not sent
            self.confirm(id, e, run, finish)
        }
        if open { DispatchQueue.main.asyncAfter(deadline: .now() + patience) { [weak self] in
            MainActor.assumeIsolated { self?.unsure[id] = nil; finish(Self.noAnswer) }
        } }
    }
    static var noAnswer: String { L("메인 맥의 답을 받지 못했습니다. 메인 맥의 Video Cue에 들어갔는지 확인하세요.") }
    private var unsure: [String: (error: String, run: String, done: (String?) -> Void)] = [:]
    private func confirm(_ id: String, _ error: String, _ run: String, tries: Int = 3, _ done: @escaping (String?) -> Void) {
        guard up else { unsure[id] = (error, run, done); return }
        link.ask(.clips, "took", id) { [weak self] d, e in
            if e != nil, tries > 0 {        // the drop itself can be told a moment after the lost answer
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { self?.confirm(id, error, run, tries: tries - 1, done) } }
                return
            }
            guard let t = d.flatMap({ try? JSONDecoder().decode(ClipHost.Taken.self, from: $0) }) else { return done(error) }
            done(t.ok ? nil : t.run == run ? error : Self.noAnswer)
        }
    }
    var patience = 60.0
}

enum ClipShare {
    /// Files by name: in the folders known already, in a mounted volume, or up to two folders below it
    /// (a shared home folder: Movies/HongMix).
    static func find(_ files: [String], known: [String], root: String) -> [String: URL] {
        let fm = FileManager.default
        func below(_ d: String) -> [String] {
            ((try? fm.contentsOfDirectory(at: URL(fileURLWithPath: d), includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)) ?? [])
                .filter { let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]); return v?.isDirectory == true && v?.isSymbolicLink != true }
                .map(\.path)
        }
        var left = files.filter { !$0.isEmpty && !$0.contains("/") && !$0.hasPrefix(".") }, out: [String: URL] = [:]
        func search(_ dirs: [String]) -> Bool {
            for d in dirs {
                for f in left where fm.fileExists(atPath: d + "/" + f) { out[f] = URL(fileURLWithPath: d).appendingPathComponent(f) }
                left.removeAll { out[$0] != nil }
                if left.isEmpty { return true }
            }
            return false
        }
        if search(known) { return out }
        // the start disk is only a link here, so it is not searched
        var level = below(root).filter { shared($0) != false }
        for depth in 0...2 {
            if search(level) { return out }
            if depth < 2 { level = level.flatMap(below) }
        }
        return out
    }

    /// False for a disk of this Mac (an external drive): the main Mac's files are not there, and looking into it makes macOS ask
    /// the operator for permission and wait. True for a network share; nil: not a volume of its own.
    static func shared(_ volume: String) -> Bool? {
        var s = statfs(), here = stat()
        guard statfs(volume, &s) == 0, lstat(volume, &here) == 0 else { return nil }
        let at = withUnsafeBytes(of: &s.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return at == volume ? s.f_flags & UInt32(MNT_LOCAL) == 0 : nil
    }

    /// The first folder in which all the clips of an item are ordinary files (not links to somewhere else).
    static func folder(of item: ClipItemFile, in folders: [String]) -> String? {
        folders.first { f in item.clips.allSatisfy {
            (try? FileManager.default.attributesOfItem(atPath: f + "/" + $0.file))?[.type] as? FileAttributeType == .typeRegular
        } }
    }
}
