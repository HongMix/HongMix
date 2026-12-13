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
    var works: Bool { self == .visca }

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
        guard let i = c.firstIndex(of: v) ?? c.firstIndex(where: { $0 > v }).map({ up ? $0 - 1 : $0 }) else {
            return up ? c.last! : c.first!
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
