import Foundation

// CCU (camera control): the values a camera's picture is shaded with — iris, gain, shutter, white balance — their
// labels, the VISCA messages that set and read them, and the camera wall's tiles. Pure: tested by tests/ccu.
// Values and messages: Sony EVI-H100S/V Technical Manual, "Command List" and "VISCA Command Setting Values"
// (the classic Sony set, also used by SRG / BRC and most VISCA PTZ cameras). Models that differ show the raw step.

/// The camera's make / protocol, set per camera input: the CCU talks to it in that protocol.
enum CameraBrand: String, Codable, CaseIterable, Identifiable {
    case visca          // PTZ cameras over VISCA (Sony SRG/BRC, Panasonic AW in VISCA mode, BirdDog, PTZOptics, OBSBOT …)
    case blackmagic     // Blackmagic cameras: REST API / Bluetooth
    case panasonicPTZ   // Panasonic AW PTZ: HTTP commands
    case lumix          // Panasonic LUMIX
    case canon          // Canon Cinema EOS / PTZ (where Canon allows remote control)
    case sony           // Sony Alpha / Cinema Line: Camera Remote SDK
    case zcam           // Z CAM: HTTP API
    case none           // no camera control (a fixed camera: picture only)

    var id: String { rawValue }

    /// Built and working in this version (the others are chosen ahead and connect in a later version).
    var works: Bool { self == .visca || self == .sony }

    /// What the camera's make is when nobody chose one: a PTZ link with VISCA, else nothing.
    static func effective(chosen: CameraBrand?, ptzSpeaksVISCA: Bool) -> CameraBrand {
        chosen ?? (ptzSpeaksVISCA ? .visca : .none)
    }
}

enum CCUParam: String, Codable, CaseIterable, Hashable {
    case iris, gain, shutter, redGain, blueGain
}

enum CCUExposureMode: UInt8, Codable, CaseIterable {
    case auto = 0x00, manual = 0x03, shutterPriority = 0x0A, irisPriority = 0x0B, bright = 0x0D
}

enum CCUWhiteBalance: UInt8, Codable, CaseIterable {
    case auto = 0x00, indoor = 0x01, outdoor = 0x02, onePush = 0x03, manual = 0x05
}

/// What a camera is asked for.
enum CCUInquiry: Hashable {
    case exposure, whiteBalance
    case value(CCUParam)

    /// Everything the CCU reads, in polling order.
    static let all: [CCUInquiry] = [.exposure, .whiteBalance] + CCUParam.allCases.map { .value($0) }
}

/// A mode the camera must be in before a value can be set by hand.
enum CCUModeChange: Equatable {
    case exposure(CCUExposureMode)
    case whiteBalance(CCUWhiteBalance)
}

/// What the camera last reported. A value it never answered is not supported (its control is hidden).
struct CCUState: Equatable {
    var exposure: CCUExposureMode?
    var whiteBalance: CCUWhiteBalance?
    var values: [CCUParam: Int] = [:]

    func supports(_ p: CCUParam) -> Bool { values[p] != nil }

    /// A reply's data (the bytes between "y0 50" and FF). False = not a valid answer to `q`.
    @discardableResult
    mutating func apply(_ q: CCUInquiry, data: [UInt8]) -> Bool {
        switch q {
        case .exposure:
            guard data.count == 1, let m = CCUExposureMode(rawValue: data[0]) else { return false }
            exposure = m
        case .whiteBalance:
            guard data.count == 1, let m = CCUWhiteBalance(rawValue: data[0]) else { return false }
            whiteBalance = m
        case .value(let p):
            guard data.count == 4 else { return false }   // 00 00 0p 0q
            values[p] = Int(data[2] & 0x0F) << 4 | Int(data[3] & 0x0F)
        }
        return true
    }
}

/// Labels and steps of the camera's value codes.
enum CCUScale {
    static let iris: [Int: String] = [0x11: "F1.6", 0x10: "F2", 0x0F: "F2.4", 0x0E: "F2.8", 0x0D: "F3.4", 0x0C: "F4", 0x0B: "F4.8",
                                      0x0A: "F5.6", 0x09: "F6.8", 0x08: "F8", 0x07: "F9.6", 0x06: "F11", 0x05: "F14", 0x00: "CLOSE"]
    static let shutter60 = ["1/1", "1/2", "1/4", "1/8", "1/15", "1/30", "1/60", "1/90", "1/100", "1/125", "1/180", "1/250",
                            "1/350", "1/500", "1/725", "1/1000", "1/1500", "1/2000", "1/3000", "1/4000", "1/6000", "1/10000"]
    static let shutter50 = ["1/1", "1/2", "1/3", "1/6", "1/12", "1/25", "1/50", "1/75", "1/100", "1/120", "1/150", "1/215",
                            "1/300", "1/425", "1/600", "1/1000", "1/1250", "1/1750", "1/2500", "1/3500", "1/6000", "1/10000"]

    /// The codes a value can take, low to high (iris: closed … widest).
    static func codes(_ p: CCUParam) -> [Int] {
        switch p {
        case .iris: return iris.keys.sorted()
        case .gain: return Array(0...0x0F)
        case .shutter: return Array(0...0x15)
        case .redGain, .blueGain: return Array(0...0xFF)
        }
    }

    /// `fifty`: the camera runs at 25 / 50 Hz (the shutter table differs).
    static func label(_ p: CCUParam, _ v: Int, fifty: Bool = true) -> String {
        switch p {
        case .iris: return iris[v] ?? "\(v)"
        case .gain:
            guard (0...0x0F).contains(v) else { return "\(v)" }
            let db = v == 0 ? -3 : (v - 1) * 2
            return db > 0 ? "+\(db) dB" : "\(db) dB"
        case .shutter:
            let t = fifty ? shutter50 : shutter60
            return t.indices.contains(v) ? t[v] : "\(v)"
        case .redGain, .blueGain:
            let d = v - 0x80
            return d > 0 ? "+\(d)" : "\(d)"
        }
    }

    /// One step up (iris: more open) or down, staying inside the table.
    static func next(_ p: CCUParam, from v: Int, up: Bool) -> Int {
        let c = codes(p)
        // above the table (a code this list doesn't know): the top of the table either way — never a jump to the
        // bottom (iris down from an unknown wide code must not close the iris)
        guard let i = c.firstIndex(of: v) ?? c.firstIndex(where: { $0 > v }).map({ up ? $0 - 1 : $0 }) else {
            return c.last!
        }
        return c[max(0, min(c.count - 1, i + (up ? 1 : -1)))]
    }
}

/// The VISCA messages.
enum CCUVISCA {
    private static func header(_ address: Int) -> UInt8 { UInt8(0x80 | (max(1, min(7, address)) & 0x07)) }

    private static func code(_ p: CCUParam) -> UInt8 {
        switch p {
        case .iris: return 0x4B
        case .gain: return 0x4C
        case .shutter: return 0x4A
        case .redGain: return 0x43
        case .blueGain: return 0x44
        }
    }

    /// Direct: 8x 01 04 cc 00 00 0p 0q FF.
    static func direct(_ p: CCUParam, _ v: Int, address: Int) -> [UInt8] {
        let b = UInt8(clamping: max(0, min(0xFF, v)))
        return [header(address), 0x01, 0x04, code(p), 0x00, 0x00, b >> 4, b & 0x0F, 0xFF]
    }

    static func exposure(_ m: CCUExposureMode, address: Int) -> [UInt8] { [header(address), 0x01, 0x04, 0x39, m.rawValue, 0xFF] }
    static func whiteBalance(_ m: CCUWhiteBalance, address: Int) -> [UInt8] { [header(address), 0x01, 0x04, 0x35, m.rawValue, 0xFF] }
    static func onePushTrigger(address: Int) -> [UInt8] { [header(address), 0x01, 0x04, 0x10, 0x05, 0xFF] }

    static func inquiry(_ q: CCUInquiry, address: Int) -> [UInt8] {
        let c: UInt8
        switch q {
        case .exposure: c = 0x39
        case .whiteBalance: c = 0x35
        case .value(let p): c = code(p)
        }
        return [header(address), 0x09, 0x04, c, 0xFF]
    }

    /// An error answer to an inquiry that means "this camera doesn't have it" (syntax error). Others — command
    /// buffer full, cancelled, not executable now — are passing: the value is asked again next cycle.
    static func meansNotSupported(errorCode: UInt8) -> Bool { errorCode == 0x02 }

    /// Setting `p` by hand needs this mode first (nil = it can be set now, or the mode isn't known yet).
    static func needsMode(_ p: CCUParam, _ s: CCUState) -> CCUModeChange? {
        switch p {
        case .iris:
            guard let m = s.exposure, m != .manual, m != .irisPriority else { return nil }
            return .exposure(.manual)
        case .shutter:
            guard let m = s.exposure, m != .manual, m != .shutterPriority else { return nil }
            return .exposure(.manual)
        case .gain:
            guard let m = s.exposure, m != .manual else { return nil }
            return .exposure(.manual)
        case .redGain, .blueGain:
            guard let m = s.whiteBalance, m != .manual else { return nil }
            return .whiteBalance(.manual)
        }
    }
}

/// The camera wall: which camera input each tile shows. A camera is never on two tiles.
struct CCUWall: Codable, Equatable {
    var slots: [UUID]

    /// `count` tiles from `cameras` (the inputs with camera control, in input order): the tiles kept as they are,
    /// removed cameras dropped, empty tiles filled with cameras not shown yet.
    mutating func fill(count: Int, cameras: [UUID]) {
        var s = slots.filter { cameras.contains($0) }
        s = Array(s.prefix(max(0, count)))
        for c in cameras where s.count < count && !s.contains(c) { s.append(c) }
        slots = s
    }

    mutating func swap(_ a: Int, _ b: Int) {
        guard slots.indices.contains(a), slots.indices.contains(b) else { return }
        slots.swapAt(a, b)
    }

    /// Show `id` on tile `i`; if it is on another tile, the two tiles swap.
    mutating func set(_ i: Int, to id: UUID) {
        guard slots.indices.contains(i) else { return }
        if let j = slots.firstIndex(of: id) { slots.swapAt(i, j) } else { slots[i] = id }
    }
}

/// Sony Camera Remote SDK values (mc_sony.h) as an operator reads them. Raw values stay as the camera sends them.
enum SonyParam: Int32, CaseIterable {
    case exposureMode, iris, iso, shutter, whiteBalance, kelvin, tint, recording   // order = MC_SONY_* in mc_sony.h

    func label(_ v: Int64) -> String {
        switch self {
        case .exposureMode:
            switch v {
            case 0x1, 0x8053: return "M"
            case 0x2, 0x8050: return "P"
            case 0x3, 0x8051: return "A"
            case 0x4, 0x8052: return "S"
            case 0x8000, 0x8054: return "AUTO"
            default: return String(format: "0x%llX", v)
            }
        case .iris:
            if v == 0 || v >= 0xFFFE { return "--" }
            return v % 100 == 0 ? "f\(v / 100)" : String(format: "f%.1f", Double(v) / 100)
        case .iso:
            let iso = v & 0xFFFFFF
            return iso == 0xFFFFFF ? "ISO AUTO" : "ISO \(iso)"
        case .shutter:
            if v == 0 { return "Bulb" }
            if v == 0xFFFFFFFF { return "--" }
            let n = (v >> 16) & 0xFFFF, d = v & 0xFFFF
            guard d > 0 else { return "--" }
            if n == 1 { return "1/\(d)" }
            return n % d == 0 ? "\(n / d)\"" : String(format: "%.1f\"", Double(n) / Double(d))
        case .whiteBalance:
            switch v {
            case 0x00: return "AWB"
            case 0x01: return "AWB UW"
            case 0x11: return "Daylight"
            case 0x12: return "Shade"
            case 0x13: return "Cloudy"
            case 0x14: return "Tungsten"
            case 0x20...0x24: return "Fluor."
            case 0x30: return "Flash"
            case 0x100: return "K"
            case 0x101...0x103: return "Custom \(v - 0x100)"
            case 0x104: return "Custom"
            default: return String(format: "0x%llX", v)
            }
        case .kelvin: return "\(v)K"
        case .tint: return v == 0 ? "0" : String(format: "%+lld", v)
        case .recording: return v == 1 ? "REC" : v == 2 ? "REC ERR" : "STBY"
        }
    }

    /// The next value the camera accepts, one step up or down its list (stays at the ends; current not in the
    /// list: the nearest one).
    static func step(_ values: [Int64], from current: Int64, up: Bool) -> Int64? {
        guard !values.isEmpty else { return nil }
        guard let i = values.firstIndex(of: current) else {
            return values.min { abs($0 - current) < abs($1 - current) }
        }
        return values[max(0, min(values.count - 1, i + (up ? 1 : -1)))]
    }
}

// MARK: - 2.9.6 RCP panel (pure parts, tested by tests/ccu)

/// Every control on the RCP panel, whatever the camera speaks. Unsupported ones are shown greyed with a reason.
enum RCPKind: String, Codable, CaseIterable, Hashable {
    case exposure, iris, masterBlack, gain, shutter, nd, wb, whiteR, whiteG, whiteB, blackR, blackG, blackB

    /// Mode changes go out before values (a value set by hand needs its mode first).
    var order: Int { self == .exposure ? 0 : self == .wb ? 1 : 2 }
    /// Stored in a scene file.
    var inScene: Bool { ![.masterBlack, .nd, .whiteG, .blackR, .blackG, .blackB].contains(self) }
}

/// Value changes while dragging: the latest value per control wins, and at most one command goes out every
/// `interval` (0.075 s ≈ 13 / s), modes first. Pure: the time is passed in.
struct CCUCoalescer {
    var interval: TimeInterval = 0.075
    private(set) var pending: [(kind: RCPKind, value: Int64)] = []
    private(set) var lastSent: TimeInterval = -1_000_000

    mutating func push(_ k: RCPKind, _ v: Int64) {
        if let i = pending.firstIndex(where: { $0.kind == k }) { pending[i].value = v; return }
        let at = pending.firstIndex { $0.kind.order > k.order } ?? pending.count
        pending.insert((k, v), at: at)
    }

    /// The change to send now; nil = nothing waiting or too soon (`wait` says how long).
    mutating func next(now: TimeInterval) -> (kind: RCPKind, value: Int64)? {
        guard !pending.isEmpty, now - lastSent >= interval else { return nil }
        lastSent = now
        return pending.removeFirst()
    }

    func wait(now: TimeInterval) -> TimeInterval? { pending.isEmpty ? nil : max(0, interval - (now - lastSent)) }
}

enum RCPQuick {
    /// Direct step keys: the camera's values whose labels are in `prefer`, in that order (at most `max`).
    static func pick(_ values: [Int64], label: (Int64) -> String, prefer: [String], max: Int = 6) -> [Int64] {
        var out: [Int64] = []
        for want in prefer where out.count < max {
            if let v = values.first(where: { label($0) == want }), !out.contains(v) { out.append(v) }
        }
        return out
    }

    /// Sony f-numbers (×100) ordered closed → open, without the "no value" codes.
    static func sonyIrisOrder(_ v: [Int64]) -> [Int64] { v.filter { $0 > 0 && $0 < 0xFFFE }.sorted(by: >) }

    /// Sony shutter values ordered slow → fast (bulb first, "no value" left out).
    static func sonyShutterOrder(_ v: [Int64]) -> [Int64] {
        func seconds(_ x: Int64) -> Double {
            if x == 0 { return .infinity }
            let n = Double((x >> 16) & 0xFFFF), d = Double(x & 0xFFFF)
            return d > 0 ? n / d : 0
        }
        return v.filter { $0 != 0xFFFFFFFF }.sorted { seconds($0) > seconds($1) }
    }

    /// Fader position 0 (closed) … 1 (open) of `v` in `values` (closed → open); nil = not in the list.
    static func position(_ v: Int64, in values: [Int64]) -> Double? {
        guard values.count > 1, let i = values.firstIndex(of: v) else { return values.count == 1 ? 0.5 : nil }
        return Double(i) / Double(values.count - 1)
    }

    /// The list value nearest to fader position `t` (0…1).
    static func value(at t: Double, in values: [Int64]) -> Int64? {
        guard !values.isEmpty else { return nil }
        let i = Int((max(0, min(1, t)) * Double(values.count - 1)).rounded())
        return values[i]
    }
}

/// A scene file: the values a camera took, by control. Only what that camera accepts is stored and recalled.
struct CCUScene: Codable, Equatable {
    var savedAt: Date
    var values: [String: Int64]

    /// Recall: modes first, then the values (each through the coalescer).
    var recallOrder: [(RCPKind, Int64)] {
        values.compactMap { k, v in RCPKind(rawValue: k).map { ($0, v) } }
            .filter { $0.0.inScene }
            .sorted { ($0.0.order, RCPKind.allCases.firstIndex(of: $0.0)!) < ($1.0.order, RCPKind.allCases.firstIndex(of: $1.0)!) }
    }
}

/// Scenes 1–6 per camera input (key: the input's UUID).
struct CCUSceneBook: Codable, Equatable {
    var cameras: [String: [String: CCUScene]] = [:]

    func scene(_ n: Int, camera: UUID) -> CCUScene? { cameras[camera.uuidString]?[String(n)] }
    mutating func store(_ n: Int, camera: UUID, _ s: CCUScene) {
        guard (1...6).contains(n) else { return }
        cameras[camera.uuidString, default: [:]][String(n)] = s
    }
}

/// RCP view layout for a content width (points). Three columns when they fit; a narrower window shrinks the
/// picture column first (down to `leftMin`), then puts the right column (exposure · white, paint) under the
/// others, then one column. Fixed minimums keep every control whole; what doesn't fit vertically scrolls.
struct RCPLayout: Equatable {
    enum Mode: Equatable { case threeColumns, twoRows, oneColumn }
    static let pad = 14.0, gap = 14.0
    static let leftMin = 380.0, leftMax = 470.0     // picture + scopes, scene keys (6 × ≥ 40 + STORE ≥ 60), read-back
    static let iris = 270.0
    static let rightMin = 610.0                     // label 74 + ◀ LCD ▶ 196 + 6 direct keys (6 × 46 + gaps) + padding
    static let pictureMax = 450.0

    let mode: Mode
    let left: Double
    let right: Double
    let picture: Double

    static func plan(width: Double) -> RCPLayout {
        let w = max(0, width - 2 * pad)
        let threeLeft = w - iris - rightMin - 2 * gap
        if threeLeft >= leftMin {
            let left = min(leftMax, threeLeft)
            return RCPLayout(mode: .threeColumns, left: left, right: w - left - iris - 2 * gap, picture: min(pictureMax, left - 20))
        }
        let twoLeft = w - iris - gap
        if twoLeft >= leftMin {
            let left = min(leftMax + 120, twoLeft)
            return RCPLayout(mode: .twoRows, left: left, right: max(rightMin, w), picture: min(pictureMax, left - 20))
        }
        let left = max(leftMin, w)
        return RCPLayout(mode: .oneColumn, left: left, right: max(rightMin, w), picture: min(pictureMax, left - 20))
    }

    /// Content width the plan needs (the view scrolls sideways only if the window is smaller than this).
    var contentWidth: Double {
        switch mode {
        case .threeColumns: return left + Self.iris + right + 2 * Self.gap
        case .twoRows: return max(left + Self.iris + Self.gap, right)
        case .oneColumn: return max(left, Self.iris, right)
        }
    }
}
