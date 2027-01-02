import Foundation

/// 3.0.8 Mac link: the moving picture of the main Mac's Video Cue player in the sub Mac's window (a receiver outside the project,
/// like the combined Replay picture). Without one the window shows the still it always has.
@MainActor final class MacCueLive: ObservableObject {
    static let shared = MacCueLive()
    /// The player whose picture is moving here now; nil = show the still.
    @Published private(set) var live: Int?
    /// The picture stands: no new one for `frozenAfter`. It stays a moment longer (`live`), marked.
    @Published private(set) var frozen = false { didSet { if frozen { froze += 1 } } }
    private(set) var froze = 0          // how often (TestMacLink state)
    /// The main Mac sends at least 24 pictures a second, also of a paused player; short gaps on a busy network are no news.
    static let frozenAfter = 0.3, lostAfter = 1.0
    /// The player the window shows.
    private(set) var watched: Int?
    var slot: VideoSlot? { input?.video }

    private var input: InputSource?, stream: MacStream?, asked: MacStream?, finding = false
    private var timer: Timer?, heard = 0.0, turn = 0
    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// The window shows player `n`, or no longer. Covered or closed: a moment later, it may only be another player's turn.
    func watch(_ n: Int, _ on: Bool) {
        guard on || watched == n else { return }
        turn += 1
        if on { return set(n) }
        let t = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { if self.turn == t { self.set(nil) } } }
    }
    private func set(_ n: Int?) {
        guard watched != n else { return }
        watched = n
        MacMedia.shared.sub.refresh()
    }

    /// Once a second and at every change.
    func apply(_ want: Int?, _ main: MacMediaState?, _ via: MacVia?) {
        guard let want, let main, let via, let s = main.sending.first(where: { $0.key == MacStream.cue(want) && $0.via == via }) else { return close() }
        // silent for long: that Mac may have another name on the network now, so look again
        if stream != s || Self.now - heard > 6 { drop() }
        asked = s
        guard input == nil, !finding else { return }
        finding = true
        MacInputs.find(s.via, name: s.name, host: main.host) { [weak self] src in
            guard let self else { return }
            self.finding = false
            guard let src, self.asked == s, self.input == nil else { return }
            var c = MacInputs.config(s.via, name: s.name, source: src)
            c.neverOnAir = true
            let i = InputSource.make(c)
            i.start()
            self.input = i; self.stream = s; self.heard = Self.now
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
            RunLoop.main.add(t, forMode: .common)
            self.timer = t
        }
    }
    /// The main Mac sends every picture, also of a paused player: none for a second = lost.
    private func look() {
        let age = input?.video.age ?? .infinity, ok = age < Self.lostAfter
        if ok { heard = Self.now }
        if watched == nil { return close() }
        let n = ok ? stream?.cuePlayer : nil
        if live != n { live = n }
        let f = n != nil && age >= Self.frozenAfter
        if frozen != f { frozen = f }
    }
    func close() { asked = nil; drop() }
    private func drop() {
        timer?.invalidate(); timer = nil
        stream = nil
        if live != nil { live = nil }
        if frozen { frozen = false }
        guard let old = input else { return }
        input = nil
        old.willStop()
        DispatchQueue.global(qos: .userInitiated).async { old.stop() }
    }
}
