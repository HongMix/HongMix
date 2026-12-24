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
