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
}

@MainActor final class ClipHost: MacToolHost {
    private let state: () -> ClipLinkState
    private let take: (ClipItemFile, @escaping (_ error: String?) -> Void) -> Void
    init(state: @escaping () -> ClipLinkState, take: @escaping (ClipItemFile, @escaping (_ error: String?) -> Void) -> Void) {
        self.state = state; self.take = take
    }
    func macState() -> any Codable & Sendable { state() }
    func macCommand(_ name: String, _ body: Data, reply: @escaping (Data?, String?) -> Void) {
        guard name == "item", let item = ClipItemFile.read(body) else { return reply(nil, L("메인 맥이 요청을 읽지 못했습니다")) }
        take(item) { reply(nil, $0) }
    }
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
    func macLink(up on: Bool) { guard up != on else { return }; objectWillChange.send(); up = on; if on { look(now: true) } }
    func macReset() { state = ClipLinkState(); found = [:] }

    /// Looks for the recordings that were not found yet: at once, or every 5 s (less often where looking takes long).
    func look(now: Bool = false) {
        let clock = ProcessInfo.processInfo.systemUptime
        let want = state.recordings.map(\.file).filter { found[$0] == nil }
        guard up, !want.isEmpty, !looking, now || clock >= nextLook else { return }
        looking = true
        let known = found.values.map { $0.deletingLastPathComponent().path } + [UserDefaults.standard.string(forKey: Self.folderKey)].compactMap { $0 }
        disk.async { [root] in
            let hits = ClipShare.find(want, known: known, root: root).mapValues { ClipMath.realFile($0) ?? $0 }      // as Clip Studio names its files
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.looking = false
                let end = ProcessInfo.processInfo.systemUptime
                self.nextLook = end + max(5, (end - clock) * 10)
                for (f, u) in hits where self.found[f] != u { self.found[f] = u }
                // it changed while we looked
                if self.state.recordings.contains(where: { !want.contains($0.file) && self.found[$0.file] == nil }) { self.look(now: true) }
            } }
        }
    }
    func use(folder: URL) { UserDefaults.standard.set(folder.path, forKey: Self.folderKey); look(now: true) }

    func send(_ item: ClipItemFile, done: @escaping (_ error: String?) -> Void) { link.ask(.clips, "item", item) { _, e in done(e) } }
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
        var level = below(root)
        for depth in 0...2 {
            if search(level) { return out }
            if depth < 2 { level = level.flatMap(below) }
        }
        return out
    }

    /// The first folder in which all the clips of an item are ordinary files (not links to somewhere else).
    static func folder(of item: ClipItemFile, in folders: [String]) -> String? {
        folders.first { f in item.clips.allSatisfy {
            (try? FileManager.default.attributesOfItem(atPath: f + "/" + $0.file))?[.type] as? FileAttributeType == .typeRegular
        } }
    }
}
