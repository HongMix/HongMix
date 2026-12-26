import CoreGraphics
import Foundation

// After 3.0.2: the parts of the Replay window that are plain rules (tests/replayrules).

/// What a CAM slot records as its sound. "" (own) follows the slot's source, also when that changes.
enum ReplayCamSound: Equatable, Hashable {
    case own, none
    case bus(Int)               // 0 = Master, 1…7 = A…G
    case input(UUID)

    init(_ s: String) {
        if s == "none" { self = .none }
        else if s.hasPrefix("bus:"), let b = Int(s.dropFirst(4)), (0..<8).contains(b) { self = .bus(b) }
        else if let u = UUID(uuidString: s) { self = .input(u) }
        else { self = .own }
    }
    var text: String {
        switch self {
        case .own: return ""
        case .none: return "none"
        case .bus(let b): return "bus:\(b)"
        case .input(let u): return u.uuidString
        }
    }

    /// The mixer feed (AudioMixer.iso) the slot records: nil = silence. A chosen input that is gone: the camera's own sound.
    func feed(camera: UUID?, exists: (UUID) -> Bool) -> UUID? {
        guard let camera else { return nil }
        switch self {
        case .own: return camera
        case .none: return nil
        case .bus(let b): return Self.busFeed(b)
        case .input(let u): return exists(u) ? u : camera
        }
    }

    /// A bus as a mixer feed: fixed IDs no input can have.
    static let busFeeds: [UUID] = (0..<8).map { UUID(uuidString: "00000000-0000-0000-0B05-00000000000\($0)")! }
    static func busFeed(_ b: Int) -> UUID { busFeeds[max(0, min(7, b))] }
    static func bus(of feed: UUID) -> Int? {
        let u = feed.uuid
        guard u.8 == 0x0B, u.9 == 0x05, u.0 == 0, u.1 == 0, u.2 == 0, u.3 == 0 else { return nil }
        return busFeeds.firstIndex(of: feed)
    }
}

/// New IN / OUT of a clip, typed or moved.
enum ReplayTrim {
    enum Entry: Equatable {
        case clock(Int, Int, Int, Int)      // hours, minutes, seconds, frame
        case shift(Double)                  // seconds: +2, -1.5
    }

    /// "02:05:21:08", "02:05:21", "+2", "-1.5". nil = not understood.
    static func parse(_ raw: String, rate: Int) -> Entry? {
        let s = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")
        if s.hasPrefix("+") || s.hasPrefix("-") {
            guard let v = Double(s.dropFirst()), v.isFinite, v < 1e6 else { return nil }
            return .shift(s.hasPrefix("-") ? -v : v)
        }
        let p = s.split(omittingEmptySubsequences: false, whereSeparator: { ":;.".contains($0) }).map { $0.count <= 2 ? Int($0) : nil }
        guard p.count == 3 || p.count == 4, !p.contains(nil) else { return nil }
        let n = p.compactMap { $0 }
        guard (0..<24).contains(n[0]), (0..<60).contains(n[1]), (0..<60).contains(n[2]), n.count == 3 || (0..<max(1, rate)).contains(n[3]) else { return nil }
        return .clock(n[0], n[1], n[2], n.count == 4 ? n[3] : 0)
    }

    /// The first frame recorded at or after `t` (`wall` rises with the frame).
    static func frame(at t: Double, from lo0: Int64, to hi0: Int64, wall: (Int64) -> Double?) -> Int64? {
        var lo = lo0, hi = hi0
        guard lo <= hi, let a = wall(lo), let b = wall(hi), t >= a - 0.5, t <= b + 0.5 else { return nil }
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            guard let w = wall(mid) else { return nil }
            if w >= t - 0.001 { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }

    enum Problem: Equatable { case order, notRecorded }
    static func check(_ i: Int64, _ o: Int64, first: Int64, head: Int64) -> Problem? {
        if first < 0 || i < first || o > head { return .notRecorded }
        return o > i ? nil : .order
    }
}

/// When Replay stops by itself, and sizes typed in GB.
enum ReplayRoom {
    static func bytes(gb: Double) -> Int64 { gb.isFinite && gb > 0 ? Int64(min(gb, 1_000_000) * 1e9) : 0 }      // at most 1000 TB

    enum Full: Equatable { case maximum, reserve }
    /// `maximum` 0 = none. nil = it goes on: with auto-delete the oldest footage goes, and a Delay must not lose its picture.
    static func full(autoDelete: Bool, delay: Bool, used: Int64, maximum: Int64, free: Int64, keep: Int64) -> Full? {
        if autoDelete || delay { return nil }
        if maximum > 0, used >= maximum { return .maximum }
        return free <= keep ? .reserve : nil
    }
}

/// Playing footage.
enum ReplayDeck {
    /// Nothing of a clip is left (`first` = oldest recorded frame, -1 = none).
    static func isGone(out: Int64, first: Int64) -> Bool { first < 0 || out <= first }

    /// A camera whose oldest picture is `first` (-1 = none) has one for a deck at `pos`. `soon`: frames a running deck may
    /// wait for it (a camera's first picture comes a little after the first sound).
    static func hasPicture(first: Int64, at pos: Double, soon: Double) -> Bool { first >= 0 && Double(first) <= pos.rounded(.down) + soon }

    /// How many frames it may wait. `runs`: the deck moves forward: a second. One that stands at the very oldest footage (`first`):
    /// 12, and it goes to that picture. A held Delay does not move: none.
    static func wait(runs: Bool, delay: Bool, pos: Double, first: Double, rate: Double) -> Double {
        runs ? rate : !delay && pos <= first ? 12 : 0
    }

    /// The camera's recording (`last` = its newest picture) stopped before this place: its last picture stands there.
    static func ended(last: Int64, at pos: Double, rate: Double) -> Bool { last >= 0 && Double(last) + rate < pos }

    /// A start inside a recording pause (`to` = the first frame after it) moves behind it.
    static func afterGap(_ f: Int64, _ gap: (from: Int64, to: Int64)?) -> Int64 {
        guard let g = gap, f >= g.from, f < g.to else { return f }
        return g.to
    }

    /// The largest part of a picture with this shape: full height, or full width of a picture that is narrower (vertical programs).
    static func crop(width w: CGFloat, height h: CGFloat, aspect: CGFloat, at x: CGFloat) -> CGRect {
        guard h * aspect > w else { return CGRect(x: max(0, min(w - h * aspect, (w - h * aspect) * x)), y: 0, width: h * aspect, height: h) }
        return CGRect(x: 0, y: (h - w / aspect) / 2, width: w, height: w / aspect)
    }
}

/// Render ticks → frames of footage. Whole frames; what is left over counts for the next tick.
struct ReplayPace {
    private var rest = 0.0
    mutating func steps(_ n: Int, footage: Double, program: Double) -> Int {
        guard footage > 0, program > 0, abs(footage / program - 1) > 0.0005 else { rest = 0; return n }
        rest += Double(n) * footage / program
        let whole = Int(rest + 1e-6)
        rest = max(0, rest - Double(whole))
        return whole
    }
}

/// Clip TAKE: the camera Program goes back to at the end of the clip. Once the operator has left the deck, none.
struct ReplayReturn {
    private(set) var target: UUID?
    private var deck: UUID?
    private var arrived = false

    init() {}
    mutating func take(deck: UUID, from: UUID?) { (self.deck, target, arrived) = (deck, from, false) }
    /// Program shows this now. The old camera until the transition to the deck is through.
    mutating func programIs(_ id: UUID?) {
        guard target != nil else { return }
        if id == deck { arrived = true } else if arrived || id != target { target = nil }
    }
}

/// Lower half of the Replay window: big source pictures left, the clip list right. A narrow window keeps the list below.
struct ReplayLowerLayout: Equatable {
    var sideBySide: Bool
    var card: CGFloat           // width of one used CAM
    var empty: CGFloat          // width of the column with the unused CAMs (0 = none)
    var sources: CGFloat
    var clips: CGFloat
    var wideRows: Bool          // the list has room for IN and OUT side by side and the angle keys
    var stackedMenus: Bool      // picture and sound menus under each other

    static let sideMin: CGFloat = 1320, clipsMin: CGFloat = 500, clipsWide: CGFloat = 770
    static let gap: CGFloat = 8, divider: CGFloat = 14
    static let chrome: CGFloat = 12 + 22 + 6 + 6 + 26        // of a card: padding, badges, gaps, one menu row
    static let menusBeside: CGFloat = 330

    static func make(width w: CGFloat, height h: CGFloat, used: Int) -> ReplayLowerLayout {
        let used = max(0, min(4, used)), side = w >= sideMin
        var room = side ? w - clipsMin - divider : w
        if used == 0 {
            let card = min((room - gap * 3) / 4, 240)
            return .init(sideBySide: side, card: card, empty: 0, sources: card * 4 + gap * 3, clips: side ? w - divider - card * 4 - gap * 3 : w,
                         wideRows: true, stackedMenus: true)
        }
        let empty: CGFloat = used == 4 ? 0 : 92
        func part(_ room: CGFloat) -> CGFloat { (room - (empty > 0 ? empty + gap : 0) - gap * CGFloat(used - 1)) / CGFloat(used) }
        if side, part(w - clipsWide - divider) >= 440 { room = w - clipsWide - divider }     // big pictures and the full list
        let share = part(room)
        /// No wider than its picture gets high: what is left goes to the clip list.
        func fit(_ stacked: Bool) -> CGFloat { max(150, (h - chrome - (stacked ? 30 : 0)) * 16 / 9 + 12) }
        var stacked = min(share, fit(false)) < menusBeside
        var card = min(share, fit(stacked))
        if !stacked, card < menusBeside { stacked = true; card = min(share, fit(true)) }
        let sources = card * CGFloat(used) + gap * CGFloat(used - 1) + (empty > 0 ? empty + gap : 0)
        let clips = side ? w - divider - sources : w
        return .init(sideBySide: side, card: card.rounded(.down), empty: empty, sources: sources, clips: clips, wideRows: clips >= clipsWide, stackedMenus: stacked)
    }
}
