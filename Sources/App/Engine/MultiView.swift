import Foundation
import CoreGraphics

/// Ready-made MultiView layouts. Every cell keeps the canvas aspect ratio (16:9 on a 16:9 canvas).
enum MultiViewLayoutKind: String, Codable, CaseIterable, Identifiable {
    case bigTop          // 2 large on top, 8 small below (the classic layout)
    case bigBottom       // 8 small on top, 2 large below
    case bigLeft         // 2 large stacked on the left, 8 small on the right
    case bigRight        // 8 small on the left, 2 large stacked on the right
    case fourBig         // 2 × 2
    case grid9           // 3 × 3
    case grid16          // 4 × 4
    /// 2.9.6: ME 2 — ME 2 Program large (top left), ME 2 Preview and ME 1 Program on the right, 3 inputs below.
    /// Listed only while ME 2 is on (`available(me2:)`); an older build reads it as `.bigTop`.
    case me2
    /// 3.0.8: Replay — deck A and B large, CAM 1–4 small, a black border above and below. Older builds read it as `.bigTop`.
    case replay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bigTop: return L("2 크게 위 + 8 작게 아래")
        case .bigBottom: return L("8 작게 위 + 2 크게 아래")
        case .bigLeft: return L("2 크게 왼쪽 + 8 작게 오른쪽")
        case .bigRight: return L("8 작게 왼쪽 + 2 크게 오른쪽")
        case .fourBig: return L("4 크게 (2×2)")
        case .grid9: return "3×3"
        case .grid16: return "4×4"
        case .me2: return L("ME 2 PGM 크게 + PVW + ME 1")
        case .replay: return L("리플레이: 덱 A·B 크게 + CAM 1–4")
        }
    }

    /// Layouts to offer: the ME 2 layout only while ME 2 is on (or when this MultiView already uses it).
    static func available(me2: Bool, current: MultiViewLayoutKind? = nil) -> [MultiViewLayoutKind] {
        allCases.filter { $0 != .me2 || me2 || current == .me2 }
    }

    /// Number of large cells (they come first in `rects`).
    var bigCount: Int {
        switch self {
        case .bigTop, .bigBottom, .bigLeft, .bigRight, .replay: return 2
        case .fourBig: return 4
        case .grid9, .grid16: return 0
        case .me2: return 1
        }
    }

    /// Cell rectangles on a W × H canvas (top-left origin): large cells first, then small, reading order.
    func rects(width: CGFloat, height: CGFloat) -> [CGRect] {
        let W = width, H = height
        func grid(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, cols: Int, rows: Int) -> [CGRect] {
            let cw = w / CGFloat(cols), ch = h / CGFloat(rows)
            var out: [CGRect] = []
            for r in 0..<rows { for c in 0..<cols {
                out.append(CGRect(x: x + CGFloat(c) * cw, y: y + CGFloat(r) * ch, width: cw, height: ch))
            } }
            return out
        }
        switch self {
        case .bigTop:
            return grid(x: 0, y: 0, w: W, h: H / 2, cols: 2, rows: 1) + grid(x: 0, y: H / 2, w: W, h: H / 2, cols: 4, rows: 2)
        case .bigBottom:
            return grid(x: 0, y: H / 2, w: W, h: H / 2, cols: 2, rows: 1) + grid(x: 0, y: 0, w: W, h: H / 2, cols: 4, rows: 2)
        case .bigLeft:
            return grid(x: 0, y: 0, w: W / 2, h: H, cols: 1, rows: 2) + grid(x: W / 2, y: 0, w: W / 2, h: H, cols: 2, rows: 4)
        case .bigRight:
            return grid(x: W / 2, y: 0, w: W / 2, h: H, cols: 1, rows: 2) + grid(x: 0, y: 0, w: W / 2, h: H, cols: 2, rows: 4)
        case .fourBig:
            return grid(x: 0, y: 0, w: W, h: H, cols: 2, rows: 2)
        case .grid9:
            return grid(x: 0, y: 0, w: W, h: H, cols: 3, rows: 3)
        case .grid16:
            return grid(x: 0, y: 0, w: W, h: H, cols: 4, rows: 4)
        case .me2:
            // every cell keeps the canvas aspect: big = 2/3 × 2/3, the rest 1/3 × 1/3
            return [CGRect(x: 0, y: 0, width: W * 2 / 3, height: H * 2 / 3)]
                + grid(x: W * 2 / 3, y: 0, w: W / 3, h: H * 2 / 3, cols: 1, rows: 2)
                + grid(x: 0, y: H * 2 / 3, w: W, h: H / 3, cols: 3, rows: 1)
        case .replay:
            return grid(x: 0, y: H / 8, w: W, h: H / 2, cols: 2, rows: 1) + grid(x: 0, y: H * 5 / 8, w: W, h: H / 4, cols: 4, rows: 1)
        }
    }

    var cellCount: Int { rects(width: 16, height: 9).count }

    /// What a fresh cell shows: Preview + Output in the first two large cells, inputs in order after that.
    func defaultSlot(_ index: Int) -> MultiViewSlot {
        if self == .me2 {
            switch index { case 0: return .me2; case 1: return .me2Preview; case 2: return .program; default: return .auto }
        }
        if self == .replay { return .empty }
        return index == 0 ? .preview : (index == 1 ? .program : .auto)
    }

    /// The Replay layout's cells are specials.
    var defaultSpecials: [MultiViewSpecial?] {
        self == .replay ? MultiViewSpecial.replayTargets.map { MultiViewSpecial(kind: .replay, target: $0) } : []
    }
}

/// What one MultiView cell shows.
enum MultiViewSlot: Codable, Hashable {
    /// The next input in input order (the n-th "auto" cell shows input n)
    case auto
    case preview
    case program
    case input(UUID)
    case empty
    /// The Talent Cue screen (TalentFrames)
    case talent
    /// ME 2's Program (black while ME 2 is off)
    case me2
    /// 2.9.6: ME 2's Preview input (black while ME 2 is off)
    case me2Preview
}

/// 2.8.7: a cell showing a scope or the audio meters instead of a picture. Saved apart from `slots` (where the
/// cell is `.empty`), so an older HongMix reads the file and shows that cell empty instead of losing every cell.
struct MultiViewSpecial: Codable, Hashable {
    enum Kind: String, Codable { case scope, audio, replay }
    enum Scope: String, Codable, CaseIterable { case waveform, parade, vector, histogram }
    var kind: Kind
    var scope: Scope = .waveform
    /// What the scope looks at: "program", "preview" or an input's UUID string. Replay: one of `replayTargets`.
    var target = "program"
    static let replayTargets = ["deckA", "deckB", "cam1", "cam2", "cam3", "cam4"]
    static func replayName(_ t: String) -> String { t == "deckA" ? "REPLAY A" : t == "deckB" ? "REPLAY B" : "REPLAY CAM \(t.suffix(1))" }

    init(kind: Kind, scope: Scope = .waveform, target: String = "program") {
        self.kind = kind; self.scope = scope; self.target = target
    }
    private enum K: String, CodingKey { case kind, scope, target }
    init(from decoder: Decoder) throws {   // an unknown kind fails (the cell stays empty); unknown fields keep defaults
        let c = try decoder.container(keyedBy: K.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        scope = (try? c.decode(Scope.self, forKey: .scope)) ?? .waveform
        target = (try? c.decode(String.self, forKey: .target)) ?? "program"
    }

    var scopeName: String {
        switch scope {
        case .waveform: "WAVEFORM"
        case .parade: "RGB PARADE"
        case .vector: "VECTORSCOPE"
        case .histogram: "HISTOGRAM"
        }
    }
}

/// Decodes one element on its own: a bad or unknown entry becomes nil instead of failing the whole list.
struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

/// One user-made MultiView: a layout plus what each cell shows.
struct MultiViewConfig: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var layout: MultiViewLayoutKind = .bigTop
    /// One entry per cell (missing entries fall back to the layout default).
    var slots: [MultiViewSlot] = []
    var showLabels = true
    var showTally = true
    /// Own label per cell ("" = automatic: PREVIEW, PROGRAM, "3  Cam 3" …)
    var labels: [String] = []
    /// Labels in a strip under each picture (pictures get a bit smaller, with room around them) instead of on it
    var labelsBelow = false
    /// Short automatic names: "PREVIEW" / "PROGRAM". Off (default): "PREVIEW  <input name>" / "OUTPUT" as before.
    var simpleLabels = false
    /// Cells shown without a label (right-click a cell in the editor › Hide label).
    var hiddenLabels: [Int] = []
    /// Labels on the picture centred at the bottom. Off (default): on the bottom-left corner, as in 2.5.1.
    var centerLabels = false
    /// 2.8.7: per cell, a scope or the audio meters (nil = the picture `slots` says). Only used while the slot is `.empty`.
    var specials: [MultiViewSpecial?] = []
    /// 2.8.7: cells with a level meter on their right edge (the input's sound; a Program cell: Master; a Preview cell: the Preview input).
    var meterCells: [Int] = []

    func special(_ i: Int) -> MultiViewSpecial? {
        guard specials.indices.contains(i), slot(i) == .empty else { return nil }
        return specials[i]
    }
    mutating func setSpecial(_ sp: MultiViewSpecial?, at i: Int) {
        guard (0..<layout.cellCount).contains(i) else { return }
        if specials.count <= i { specials += Array(repeating: nil, count: i + 1 - specials.count) }
        specials[i] = sp
        while let last = specials.last, last == nil { specials.removeLast() }
    }
    func meterShown(_ i: Int) -> Bool { meterCells.contains(i) }
    mutating func toggleMeter(_ i: Int) {
        if meterCells.contains(i) { meterCells.removeAll { $0 == i } } else { meterCells.append(i) }
    }

    func labelShown(_ i: Int) -> Bool { showLabels && !hiddenLabels.contains(i) }
    mutating func toggleLabel(_ i: Int) {
        if hiddenLabels.contains(i) { hiddenLabels.removeAll { $0 == i } } else { hiddenLabels.append(i) }
    }

    init(id: UUID = UUID(), name: String, layout: MultiViewLayoutKind = .bigTop, slots: [MultiViewSlot] = [],
         showLabels: Bool = true, showTally: Bool = true, labels: [String] = [], labelsBelow: Bool = false,
         simpleLabels: Bool = false) {
        self.id = id; self.name = name; self.layout = layout; self.slots = slots
        self.showLabels = showLabels; self.showTally = showTally; self.labels = labels; self.labelsBelow = labelsBelow
        self.simpleLabels = simpleLabels
        if slots.isEmpty { specials = layout.defaultSpecials }
    }

    /// Every cell as the layout has it.
    mutating func resetCells() { slots = []; specials = layout.defaultSpecials; meterCells = [] }

    private enum K: String, CodingKey { case id, name, layout, slots, showLabels, showTally, labels, labelsBelow, simpleLabels, hiddenLabels, centerLabels, specials, meterCells }

    // Tolerant: MultiViews saved by an older HongMix miss the newer keys.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "MultiView"
        layout = (try? c.decode(MultiViewLayoutKind.self, forKey: .layout)) ?? .bigTop
        slots = (try? c.decode([MultiViewSlot].self, forKey: .slots)) ?? []
        showLabels = (try? c.decode(Bool.self, forKey: .showLabels)) ?? true
        showTally = (try? c.decode(Bool.self, forKey: .showTally)) ?? true
        labels = (try? c.decode([String].self, forKey: .labels)) ?? []
        labelsBelow = (try? c.decode(Bool.self, forKey: .labelsBelow)) ?? false
        simpleLabels = (try? c.decode(Bool.self, forKey: .simpleLabels)) ?? false
        hiddenLabels = (try? c.decode([Int].self, forKey: .hiddenLabels)) ?? []
        centerLabels = (try? c.decode(Bool.self, forKey: .centerLabels)) ?? false
        specials = ((try? c.decode([Lenient<MultiViewSpecial>].self, forKey: .specials)) ?? []).map(\.value)
        meterCells = (try? c.decode([Int].self, forKey: .meterCells)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(layout, forKey: .layout)
        try c.encode(slots, forKey: .slots); try c.encode(showLabels, forKey: .showLabels); try c.encode(showTally, forKey: .showTally)
        try c.encode(labels, forKey: .labels); try c.encode(labelsBelow, forKey: .labelsBelow)
        try c.encode(simpleLabels, forKey: .simpleLabels); try c.encode(hiddenLabels, forKey: .hiddenLabels)
        try c.encode(centerLabels, forKey: .centerLabels)
        // only when used, so a MultiView without them saves exactly as before
        if !specials.isEmpty { try c.encode(specials, forKey: .specials) }
        if !meterCells.isEmpty { try c.encode(meterCells, forKey: .meterCells) }
    }

    /// Labels below: the picture (cell aspect, centred, a margin all round) and the label strip right under it.
    static func labelBelowRects(cell r: CGRect, labelHeight: CGFloat) -> (picture: CGRect, label: CGRect) {
        let m = r.height * 0.04
        let h = max(1, r.height - 2 * m - labelHeight)
        let w = h * r.width / max(1, r.height)
        let pic = CGRect(x: r.midX - w / 2, y: r.minY + m, width: w, height: h)
        return (pic, CGRect(x: pic.minX, y: pic.maxY, width: w, height: labelHeight))
    }

    func customLabel(_ i: Int) -> String? {
        guard labels.indices.contains(i) else { return nil }
        let t = labels[i].trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    /// Automatic label of a cell showing `target` (nil = no label). `simple`: "PREVIEW" / "PROGRAM";
    /// otherwise the names used before: "PREVIEW  <preview input>" / "OUTPUT".
    static func defaultLabel(_ target: MultiViewSlot, number: Int?, name: String?, simple: Bool = true) -> String? {
        switch target {
        case .preview: return simple || (name ?? "").isEmpty ? "PREVIEW" : "PREVIEW  \(name!)"
        case .program: return simple ? "PROGRAM" : "OUTPUT"
        case .talent: return "TALENT"
        case .me2: return "ME 2 PGM"
        case .me2Preview: return "ME 2 PVW"
        case .input: return number.map { "\($0)  \(name ?? "")" }
        case .empty, .auto: return nil
        }
    }

    func slot(_ i: Int) -> MultiViewSlot { slots.indices.contains(i) ? slots[i] : layout.defaultSlot(i) }

    /// Slots for every cell of the current layout.
    var resolvedSlots: [MultiViewSlot] { (0..<layout.cellCount).map(slot) }

    /// 3.0.0: whether any cell shows `target`, without building `resolvedSlots` (the render loop asks per frame).
    func shows(_ target: MultiViewSlot) -> Bool {
        for i in 0..<layout.cellCount where slot(i) == target { return true }
        return false
    }

    /// Slots with every Auto cell turned into the input it shows (the n-th Auto cell = input n), or .empty.
    /// The renderer and the editor labels both use this, so they always agree.
    func cellTargets(inputIDs: [UUID]) -> [MultiViewSlot] {
        var next = 0
        return resolvedSlots.map { s in
            guard s == .auto else { return s }
            defer { next += 1 }
            return next < inputIDs.count ? .input(inputIDs[next]) : .empty
        }
    }

    mutating func setLayout(_ l: MultiViewLayoutKind) {
        guard l != layout else { return }
        // keep what the user picked for cells that still exist, defaults for new ones
        let old = resolvedSlots
        let oldLayout = layout
        layout = l
        slots = (0..<l.cellCount).map { i in
            if i < old.count && old[i] != oldLayout.defaultSlot(i) { return old[i] }
            return l.defaultSlot(i)
        }
        labels = Array(labels.prefix(l.cellCount))     // labels stay with their cell number, like the slots
        let was = oldLayout.defaultSpecials, new = l.defaultSpecials
        specials = Array(specials.enumerated().map { i, s in was.indices.contains(i) && s == was[i] ? nil : s }.prefix(l.cellCount))
        for i in new.indices where slots[i] == .empty && special(i) == nil && !(i < old.count && old[i] == .empty && oldLayout.defaultSlot(i) != .empty) { setSpecial(new[i], at: i) }
        while let last = specials.last, last == nil { specials.removeLast() }
        meterCells.removeAll { $0 >= l.cellCount }
    }

    /// Own label for cell `i` ("" = automatic).
    mutating func setLabel(_ text: String, at i: Int) {
        guard (0..<layout.cellCount).contains(i) else { return }
        if labels.count <= i { labels += Array(repeating: "", count: i + 1 - labels.count) }
        labels[i] = text
    }

    /// Height of the label bar on a frame `frameHeight` px high (MetalMixer.drawLabels draws it; labels-below makes room for it).
    static func labelBarHeight(frameHeight: CGFloat) -> CGFloat { frameHeight / 45 * 1.5 }

    static func standard() -> MultiViewConfig { MultiViewConfig(name: "MultiView 1") }
}

/// When rendering gets tight, MultiViews drop frames first (render every n-th frame, repeat the last one in
/// between) so Program and the other live outputs keep full rate. Render thread only; `evaluate` once a second.
struct MultiViewThrottle {
    static let maxDivider = 8
    /// MultiViews render on every n-th frame
    private(set) var divider = 1
    private var sumMs = 0.0, count = 0, calmSeconds = 0

    mutating func add(ms: Double) { sumMs += ms; count += 1 }

    func renders(tick: Int64) -> Bool { tick % Int64(divider) == 0 }

    /// `active`: a MultiView was on a screen or output this second. Returns true when `divider` changed.
    mutating func evaluate(budgetMs: Double, dropped: Int, active: Bool) -> Bool {
        let avg = count > 0 ? sumMs / Double(count) : 0
        sumMs = 0; count = 0
        let old = divider
        if !active {
            divider = 1; calmSeconds = 0
        } else if dropped > 0 || avg > budgetMs * 0.7 {
            divider = min(Self.maxDivider, divider * 2); calmSeconds = 0
        } else if avg < budgetMs * 0.4 && divider > 1 {
            calmSeconds += 1
            // wait a few calm seconds before stepping back up, so it doesn't flip every second
            if calmSeconds >= 5 { divider /= 2; calmSeconds = 0 }
        } else {
            calmSeconds = 0
        }
        return divider != old
    }
}
