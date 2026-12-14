import Foundation

// 2.9.6 CCU v7: the camera protocols beyond the classic VISCA set and the Sony Camera Remote SDK — what each
// control is called on the wire, its values and labels. Pure (no network, no UI): tested by tests/ccu, and by the
// mock cameras in tests/ccu/mocks. Sources (see "HongMix CCU 카메라 API 조사.md"):
//  · Blackmagic Camera Control REST API + SDI camera control protocol v1.6.2 ("Blackmagic Camera Control", 2025-08)
//  · Sony ILME-FR7 VISCA Command List v1.10 (pro.sony, 2022) — the FR7 / BRC extensions
//  · Panasonic AW-UE150/HE145 Interface Specification (aw_cam / aw_ptz CGI)
//  · Canon XC (PTZ) HTTP: /-wvhttp-01-/control.cgi parameter names as used by public control software (unverified)
//  · ATEM network protocol: the "CCmd" command wrapping the SDI camera control message (community documented)

/// One thing that goes to a camera.
enum CCUWire: Equatable {
    /// HTTP request on the camera's address; `path` starts with "/" (query included), `body` is JSON or nil.
    case http(method: String, path: String, body: String?)
    /// A VISCA message on the camera's PTZ link (header byte 8x is filled in by the sender's address).
    case visca([UInt8])
    /// An SDI camera control message for the ATEM ("CCmd"): category.parameter, data type, values.
    case atem(category: UInt8, parameter: UInt8, type: UInt8, values: [Double])
    /// Wait before the next one (tally blinks).
    case pause(Double)
}

/// The panel's buttons that do something once (not a value).
enum CCUAction: String, CaseIterable {
    case awb, abb, af, call
}

/// Values a camera reports it accepts (Blackmagic: supportedGains / supportedShutters / supportedNDFilters).
struct CCULists: Equatable {
    var gains: [Int64] = [-12, -6, 0, 6, 12, 18, 24, 30, 36]
    var shutters: [Int64] = [24, 25, 30, 48, 50, 60, 100, 120, 125, 200, 250, 500, 1000, 2000]
    var nds: [Int64] = [0, 2, 4, 6]
}

/// A control's values on one protocol.
struct CCUSpec {
    var values: [Int64]
    var label: (Int64) -> String
    /// What the panel shows before anything was read or sent.
    var initial: Int64
    /// Built from public documents but never checked on a camera: shown with "experimental" in the tooltip.
    var experimental = false
}

enum CCUNet {
    // MARK: units shared by the network protocols (the panel shows these numbers; the API takes them too)

    /// Iris as f-number × 10, closed → open.
    static let irisValues: [Int64] = [220, 200, 180, 160, 140, 130, 110, 100, 90, 80, 71, 63, 56, 50, 45, 40, 35, 32, 28, 25, 22, 20, 18, 16, 14]
    static let kelvinValues: [Int64] = Array(stride(from: 2500, through: 10000, by: 100))
    static let tintValues: [Int64] = Array(-50...50)
    /// Paint (black / gamma / white R G B, master black, saturation, contrast, hue): −100 … +100, 0 = the camera's default.
    static let paintValues: [Int64] = Array(-100...100)
    static let onOff: [Int64] = [0, 1]

    static func irisLabel(_ v: Int64) -> String { v % 10 == 0 ? "F\(v / 10)" : String(format: "F%.1f", Double(v) / 10) }
    static func signed(_ v: Int64) -> String { v > 0 ? "+\(v)" : "\(v)" }
    static func dB(_ v: Int64) -> String { v > 0 ? "+\(v) dB" : "\(v) dB" }
    static func onOffLabel(_ v: Int64) -> String { v != 0 ? "ON" : "OFF" }
    static func ndLabel(_ v: Int64) -> String { v == 0 ? "CLEAR" : "ND \(v)" }

    /// The kinds that are a value (everything on the panel except the push buttons).
    static let valueKinds: [RCPKind] = RCPKind.allCases.filter { $0 != .exposure && $0 != .wb }

    // MARK: what each protocol has

    /// nil = this protocol has no such control (the panel dims it).
    static func spec(_ b: CameraBrand, _ k: RCPKind, lists: CCULists = CCULists()) -> CCUSpec? {
        func paint(_ exp: Bool = false) -> CCUSpec { CCUSpec(values: paintValues, label: signed, initial: 0, experimental: exp) }
        func toggle(_ exp: Bool = false) -> CCUSpec { CCUSpec(values: onOff, label: onOffLabel, initial: 0, experimental: exp) }
        switch b {
        case .blackmagic, .atem:
            let exp = b == .atem
            switch k {
            case .iris: return CCUSpec(values: irisValues, label: irisLabel, initial: 40, experimental: exp)
            case .gain: return CCUSpec(values: lists.gains, label: dB, initial: 0, experimental: exp)
            case .shutter: return CCUSpec(values: lists.shutters, label: { "1/\($0)" }, initial: 50, experimental: exp)
            case .nd: return b == .atem ? nil : CCUSpec(values: lists.nds, label: ndLabel, initial: 0)
            case .kelvin: return CCUSpec(values: kelvinValues, label: { "\($0)K" }, initial: 5600, experimental: exp)
            case .tint: return CCUSpec(values: tintValues, label: signed, initial: 0, experimental: exp)
            case .masterBlack, .whiteR, .whiteG, .whiteB, .gammaR, .gammaG, .gammaB, .blackR, .blackG, .blackB,
                 .saturation, .contrast, .hue: return paint(exp)
            case .detail, .bars, .autoIris: return toggle(exp)
            case .knee, .exposure, .wb: return nil
            }
        case .panasonicPTZ:
            switch k {
            case .iris: return CCUSpec(values: irisValues, label: irisLabel, initial: 40, experimental: true)
            case .gain: return CCUSpec(values: Array(stride(from: -3, through: 36, by: 3)), label: dB, initial: 0, experimental: true)
            case .nd: return CCUSpec(values: [0, 2, 4, 6], label: ndLabel, initial: 0, experimental: true)
            case .kelvin: return CCUSpec(values: kelvinValues, label: { "\($0)K" }, initial: 5600, experimental: true)
            case .masterBlack, .whiteR, .whiteB, .blackR, .blackG, .blackB, .saturation, .hue: return paint(true)
            case .detail, .knee, .bars, .autoIris: return toggle(true)
            default: return nil
            }
        case .canon:
            switch k {
            case .iris: return CCUSpec(values: irisValues, label: irisLabel, initial: 40, experimental: true)
            case .gain: return CCUSpec(values: Array(stride(from: -6, through: 36, by: 3)), label: dB, initial: 0, experimental: true)
            case .shutter: return CCUSpec(values: lists.shutters, label: { "1/\($0)" }, initial: 50, experimental: true)
            case .nd: return CCUSpec(values: [0, 2, 4, 6], label: ndLabel, initial: 0, experimental: true)
            case .kelvin: return CCUSpec(values: kelvinValues, label: { "\($0)K" }, initial: 5600, experimental: true)
            case .masterBlack, .whiteR, .whiteB: return paint(true)
            case .bars, .autoIris: return toggle(true)
            default: return nil
            }
        case .sonyVISCA:
            // FR7 / BRC extensions; iris / gain / shutter / WB mode stay on the classic VISCA path (CCUVISCA)
            switch k {
            case .masterBlack, .blackR, .blackB, .whiteR, .whiteB:
                return CCUSpec(values: Array(-99...99), label: signed, initial: 0, experimental: true)
            case .tint: return CCUSpec(values: Array(-99...99), label: signed, initial: 0, experimental: true)
            case .kelvin: return CCUSpec(values: Array(stride(from: 2000, through: 15000, by: 100)), label: { "\($0)K" }, initial: 5600, experimental: true)
            case .nd: return CCUSpec(values: Array(0...20), label: { $0 == 0 ? "1/4" : "ND +\($0)" }, initial: 0, experimental: true)
            case .detail, .knee, .bars, .autoIris: return toggle(true)
            default: return nil
            }
        default:
            return nil
        }
    }

    /// Push buttons the protocol has.
    static func has(_ b: CameraBrand, _ a: CCUAction) -> Bool { !(action(b, a, address: 1).isEmpty) }

    // MARK: wire messages

    private static func g(_ d: Double) -> String {
        let r = (d * 1000).rounded() / 1000
        return r == r.rounded() ? String(Int(r)) : String(format: "%g", r)
    }
    private static func hex(_ v: Int, _ digits: Int) -> String { String(format: "%0\(digits)X", max(0, v)) }
    private static func aw(_ cmd: String) -> CCUWire { .http(method: "GET", path: "/cgi-bin/aw_cam?cmd=\(cmd)&res=1", body: nil) }
    private static func awPTZ(_ cmd: String) -> CCUWire { .http(method: "GET", path: "/cgi-bin/aw_ptz?cmd=%23\(cmd)&res=1", body: nil) }
    private static func canon(_ q: String) -> CCUWire { .http(method: "GET", path: "/-wvhttp-01-/control.cgi?\(q)", body: nil) }
    private static func bmd(_ path: String, _ json: String) -> CCUWire { .http(method: "PUT", path: "/control/api/v1" + path, body: json) }
    private static func vm(_ header: UInt8, _ rest: [UInt8]) -> CCUWire { .visca([header] + rest) }
    private static func nibbles4(_ v: Int) -> [UInt8] {
        let x = max(0, min(0xFFFF, v))
        return [UInt8(x >> 12 & 0xF), UInt8(x >> 8 & 0xF), UInt8(x >> 4 & 0xF), UInt8(x & 0xF)]
    }

    /// Fixed-point AV value of an f-number (SDI 0.2: f = sqrt(2^AV)).
    static func av(f: Double) -> Double { 2 * log2(max(0.5, f)) }

    /// The messages for setting `k` to `v`. `state` = the camera's other values now (the SDI / ATEM colour
    /// messages carry all four of R G B Y, white balance carries Kelvin and tint).
    static func wires(_ b: CameraBrand, _ k: RCPKind, _ v: Int64, state: [RCPKind: Int64] = [:], address: Int = 1) -> [CCUWire] {
        let hdr = UInt8(0x80 | (max(1, min(7, address)) & 0x07))
        let p = Double(v) / 100
        switch b {
        case .blackmagic:
            switch k {
            case .iris: return [bmd("/lens/iris", "{\"apertureStop\":\(g(Double(v) / 10))}")]
            case .gain: return [bmd("/video/gain", "{\"gain\":\(v)}")]
            case .shutter: return [bmd("/video/shutter", "{\"shutterSpeed\":\(v)}")]
            case .nd: return [bmd("/video/ndFilter", "{\"stop\":\(v)}")]
            case .kelvin: return [bmd("/video/whiteBalance", "{\"whiteBalance\":\(v)}")]
            case .tint: return [bmd("/video/whiteBalanceTint", "{\"whiteBalanceTint\":\(v)}")]
            case .whiteR: return [bmd("/colorCorrection/gain", "{\"red\":\(g(1 + p))}")]
            case .whiteG: return [bmd("/colorCorrection/gain", "{\"green\":\(g(1 + p))}")]
            case .whiteB: return [bmd("/colorCorrection/gain", "{\"blue\":\(g(1 + p))}")]
            case .gammaR: return [bmd("/colorCorrection/gamma", "{\"red\":\(g(p))}")]
            case .gammaG: return [bmd("/colorCorrection/gamma", "{\"green\":\(g(p))}")]
            case .gammaB: return [bmd("/colorCorrection/gamma", "{\"blue\":\(g(p))}")]
            case .blackR: return [bmd("/colorCorrection/lift", "{\"red\":\(g(p))}")]
            case .blackG: return [bmd("/colorCorrection/lift", "{\"green\":\(g(p))}")]
            case .blackB: return [bmd("/colorCorrection/lift", "{\"blue\":\(g(p))}")]
            case .masterBlack: return [bmd("/colorCorrection/lift", "{\"luma\":\(g(p))}")]
            case .saturation: return [bmd("/colorCorrection/color", "{\"saturation\":\(g(1 + p))}")]
            case .hue: return [bmd("/colorCorrection/color", "{\"hue\":\(g(p))}")]
            case .contrast: return [bmd("/colorCorrection/contrast", "{\"adjust\":\(g(1 + p))}")]
            case .detail: return [bmd("/video/detailSharpening", "{\"enabled\":\(v != 0)}")]
            case .bars: return [bmd("/camera/colorBars", "{\"enabled\":\(v != 0)}")]
            case .autoIris: return [bmd("/video/autoExposure", v != 0 ? "{\"mode\":\"Continuous\",\"type\":\"Iris\"}" : "{\"mode\":\"Off\"}")]
            case .knee, .exposure, .wb: return []
            }
        case .atem:
            func color(_ param: UInt8, _ base: Double, _ order: [RCPKind]) -> [CCUWire] {
                // R G B Y: the changed one is `v`, the others as the panel has them
                let vals = order.map { kk -> Double in
                    let x = kk == k ? v : (state[kk] ?? 0)
                    return base + Double(x) / 100
                }
                return [.atem(category: 8, parameter: param, type: 0x80, values: vals)]
            }
            switch k {
            case .iris: return [.atem(category: 0, parameter: 2, type: 0x80, values: [av(f: Double(v) / 10)])]
            case .autoIris: return [.atem(category: 1, parameter: 10, type: 0x01, values: [v != 0 ? 1 : 0])]
            case .gain: return [.atem(category: 1, parameter: 13, type: 0x01, values: [Double(v)])]
            case .shutter: return [.atem(category: 1, parameter: 12, type: 0x03, values: [Double(v)])]
            case .kelvin, .tint:
                let kel = k == .kelvin ? v : (state[.kelvin] ?? 5600), tint = k == .tint ? v : (state[.tint] ?? 0)
                return [.atem(category: 1, parameter: 2, type: 0x02, values: [Double(kel), Double(tint)])]
            case .detail: return [.atem(category: 1, parameter: 8, type: 0x01, values: [v != 0 ? 2 : 0])]
            case .bars: return [.atem(category: 4, parameter: 4, type: 0x01, values: [v != 0 ? 30 : 0])]
            case .blackR, .blackG, .blackB, .masterBlack: return color(0, 0, [.blackR, .blackG, .blackB, .masterBlack])
            case .gammaR, .gammaG, .gammaB: return color(1, 0, [.gammaR, .gammaG, .gammaB, .gammaR]).map { w in
                // luma gamma stays 0
                if case .atem(let c, let pa, let t, var vals) = w { vals[3] = 0; return .atem(category: c, parameter: pa, type: t, values: vals) }
                return w
            }
            case .whiteR, .whiteG, .whiteB: return color(2, 1, [.whiteR, .whiteG, .whiteB, .whiteR]).map { w in
                if case .atem(let c, let pa, let t, var vals) = w { vals[3] = 1; return .atem(category: c, parameter: pa, type: t, values: vals) }
                return w
            }
            case .contrast: return [.atem(category: 8, parameter: 4, type: 0x80, values: [0.5, 1 + p])]
            case .hue, .saturation:
                let hue = Double(k == .hue ? v : (state[.hue] ?? 0)) / 100, sat = 1 + Double(k == .saturation ? v : (state[.saturation] ?? 0)) / 100
                return [.atem(category: 8, parameter: 6, type: 0x80, values: [hue, sat])]
            case .nd, .knee, .exposure, .wb: return []
            }
        case .panasonicPTZ:
            switch k {
            case .gain: return [aw("OGU:" + hex(0x08 + Int(v), 2))]
            case .iris:
                let i = irisValues.firstIndex(of: v) ?? 0
                return [awPTZ("AXI" + hex(0x555 + i * (0xFFF - 0x555) / (irisValues.count - 1), 3))]
            case .autoIris: return [aw("ORS:\(v != 0 ? 1 : 0)")]
            case .nd: return [aw("OFT:\(v / 2)")]
            case .kelvin: return [aw("OSI:20:" + hex(Int(v), 5) + ":0")]
            case .whiteR: return [aw("OSG:39:" + hex(0x800 + 2 * Int(v), 3))]
            case .whiteB: return [aw("OSG:3A:" + hex(0x800 + 2 * Int(v), 3))]
            case .masterBlack: return [aw("OSJ:0F:" + hex(0x800 + 2 * Int(v), 3))]
            case .blackR: return [aw("ORP:" + hex(0x96 + Int(v), 3))]
            case .blackG: return [aw("OSJ:10:" + hex(0x800 + 2 * Int(v), 3))]
            case .blackB: return [aw("OBP:" + hex(0x96 + Int(v), 3))]
            case .saturation: return [aw("OSD:B0:" + hex(0x80 + Int(v), 2))]
            case .hue: return [aw("OSJ:0B:" + hex(0x80 + Int(v) * 31 / 100, 2))]
            case .detail: return [aw("ODT:\(v != 0 ? 1 : 0)")]
            case .knee: return [aw("OSA:2D:\(v != 0 ? 1 : 0)")]
            case .bars: return [aw("DCB:\(v != 0 ? 1 : 0)")]
            default: return []
            }
        case .canon:
            switch k {
            case .gain: return [canon("c.1.me.gain.mode=manual&c.1.me.gain=\(v)")]
            case .iris: return [canon("c.1.me.diaphragm.mode=manual&c.1.me.diaphragm=\(v)")]
            case .autoIris: return [canon("c.1.me.diaphragm.mode=\(v != 0 ? "auto" : "manual")")]
            case .shutter: return [canon("c.1.me.shutter.mode=speed&c.1.me.shutter=\(v)")]
            case .nd: return [canon("c.1.nd.filter=\(v / 2)")]
            case .kelvin: return [canon("c.1.wb=manual&c.1.wb.kelvin=\(v)")]
            case .whiteR: return [canon("c.1.wb.shift.rgain=\(v)")]
            case .whiteB: return [canon("c.1.wb.shift.bgain=\(v)")]
            case .masterBlack: return [canon("c.1.blacklevel=\(v)")]
            case .bars: return [canon("c.1.colorbar=\(v != 0 ? "on" : "off")")]
            default: return []
            }
        case .sonyVISCA:
            let on: UInt8 = v != 0 ? 0x02 : 0x03
            switch k {
            case .masterBlack: return [vm(hdr, [0x01, 0x05, 0x48] + nibbles4(0x3DE + Int(v) * 10) + [0xFF])]
            case .blackR: return [vm(hdr, [0x01, 0x7E, 0x04, 0x43] + nibbles4(0x3DE + Int(v) * 10) + [0xFF])]
            case .blackB: return [vm(hdr, [0x01, 0x7E, 0x04, 0x44] + nibbles4(0x3DE + Int(v) * 10) + [0xFF])]
            case .whiteR: return [vm(hdr, [0x01, 0x7E, 0x04, 0x46, 0x02] + nibbles4(0x3DE + Int(v) * 10) + [0xFF])]
            case .whiteB: return [vm(hdr, [0x01, 0x7E, 0x04, 0x56, 0x02] + nibbles4(0x3DE + Int(v) * 10) + [0xFF])]
            case .kelvin: return [vm(hdr, [0x01, 0x05, 0x43, 0x02] + nibbles4(Int(v)) + [0xFF])]
            case .tint:
                let t = 0x63 + Int(v)
                return [vm(hdr, [0x01, 0x05, 0x44, 0x02, 0x00, 0x00, UInt8(t >> 4 & 0xF), UInt8(t & 0xF), 0xFF])]
            case .nd:
                let n = max(0, min(20, Int(v)))
                return [vm(hdr, [0x01, 0x7E, 0x04, 0x52, 0x01, 0xFF]),
                        vm(hdr, [0x01, 0x7E, 0x04, 0x42, 0x00, 0x00, UInt8(n >> 4), UInt8(n & 0xF), 0xFF])]
            case .autoIris: return [vm(hdr, [0x01, 0x05, 0x34, on, 0xFF])]
            case .bars: return [vm(hdr, [0x01, 0x04, 0x7D, on, 0xFF])]
            case .detail: return [vm(hdr, [0x01, 0x7E, 0x01, 0x60, on, 0xFF])]
            case .knee: return [vm(hdr, [0x01, 0x7E, 0x01, 0x6D, on, 0xFF])]
            default: return []
            }
        default:
            return []
        }
    }

    /// Push buttons. Empty = the protocol has none.
    static func action(_ b: CameraBrand, _ a: CCUAction, address: Int) -> [CCUWire] {
        let hdr = UInt8(0x80 | (max(1, min(7, address)) & 0x07))
        switch (b, a) {
        case (.blackmagic, .awb): return [.http(method: "PUT", path: "/control/api/v1/video/whiteBalance/doAuto", body: nil)]
        case (.blackmagic, .af): return [.http(method: "PUT", path: "/control/api/v1/lens/focus/doAutoFocus", body: "{\"position\":{\"x\":0.5,\"y\":0.5}}")]
        case (.atem, .awb): return [.atem(category: 1, parameter: 3, type: 0x00, values: [])]
        case (.atem, .af): return [.atem(category: 0, parameter: 1, type: 0x00, values: [])]
        case (.panasonicPTZ, .awb): return [aw("OWS")]
        case (.panasonicPTZ, .abb): return [aw("OAS")]
        case (.panasonicPTZ, .af): return [aw("OSE:69:1")]
        case (.panasonicPTZ, .call): return (0..<3).flatMap { _ in [aw("TLR:1"), .pause(0.3), aw("TLR:0"), .pause(0.3)] }
        case (.canon, .awb): return [canon("c.1.wb.action=one_shot")]
        case (.canon, .af): return [canon("c.1.focus.action=one_shot")]
        case (.canon, .call): return (0..<3).flatMap { _ in [canon("tally=on&tally.mode=program"), .pause(0.3), canon("tally=off&tally.mode=program"), .pause(0.3)] }
        case (.visca, .af): return [.visca([hdr, 0x01, 0x04, 0x18, 0x01, 0xFF])]
        case (.sonyVISCA, .af): return [.visca([hdr, 0x01, 0x7E, 0x04, 0x58, 0x01, 0xFF]), .pause(0.2), .visca([hdr, 0x01, 0x7E, 0x04, 0x58, 0x00, 0xFF])]
        case (.sonyVISCA, .call):
            return (0..<3).flatMap { _ in [.visca([hdr, 0x01, 0x7E, 0x01, 0x0A, 0x00, 0x02, 0xFF]), .pause(0.3),
                                           .visca([hdr, 0x01, 0x7E, 0x01, 0x0A, 0x00, 0x03, 0xFF]), .pause(0.3)] }
        default: return []
        }
    }

    // MARK: reading back (Blackmagic REST)

    /// GET paths read in turn while the window is shown.
    static let bmdReads: [String] = ["/lens/iris", "/video/gain", "/video/shutter", "/video/ndFilter", "/video/whiteBalance",
                                     "/video/whiteBalanceTint", "/video/autoExposure", "/camera/colorBars", "/video/detailSharpening",
                                     "/colorCorrection/lift", "/colorCorrection/gamma", "/colorCorrection/gain",
                                     "/colorCorrection/color", "/colorCorrection/contrast"]
    static let bmdListReads: [String] = ["/video/supportedGains", "/video/supportedShutters", "/video/supportedNDFilters"]

    /// The panel values in a Blackmagic GET answer.
    static func bmdParse(_ path: String, _ json: [String: Any]) -> [RCPKind: Int64] {
        func num(_ k: String) -> Double? { (json[k] as? NSNumber)?.doubleValue }
        func paint(_ d: Double?, base: Double = 0) -> Int64? { d.map { Int64(((($0 - base) * 100).rounded())) } }
        var out: [RCPKind: Int64] = [:]
        switch path {
        case "/lens/iris": if let f = num("apertureStop") { out[.iris] = Int64((f * 10).rounded()) }
        case "/video/gain": if let x = num("gain") { out[.gain] = Int64(x.rounded()) }
        case "/video/shutter": if let x = num("shutterSpeed") { out[.shutter] = Int64(x.rounded()) }
        case "/video/ndFilter": if let x = num("stop") { out[.nd] = Int64(x.rounded()) }
        case "/video/whiteBalance": if let x = num("whiteBalance") { out[.kelvin] = Int64(x.rounded()) }
        case "/video/whiteBalanceTint": if let x = num("whiteBalanceTint") { out[.tint] = Int64(x.rounded()) }
        case "/video/autoExposure": if let m = json["mode"] as? String { out[.autoIris] = m == "Off" ? 0 : 1 }
        case "/camera/colorBars": if let e = json["enabled"] as? Bool { out[.bars] = e ? 1 : 0 }
        case "/video/detailSharpening": if let e = json["enabled"] as? Bool { out[.detail] = e ? 1 : 0 }
        case "/colorCorrection/lift":
            out[.blackR] = paint(num("red")); out[.blackG] = paint(num("green")); out[.blackB] = paint(num("blue")); out[.masterBlack] = paint(num("luma"))
        case "/colorCorrection/gamma":
            out[.gammaR] = paint(num("red")); out[.gammaG] = paint(num("green")); out[.gammaB] = paint(num("blue"))
        case "/colorCorrection/gain":
            out[.whiteR] = paint(num("red"), base: 1); out[.whiteG] = paint(num("green"), base: 1); out[.whiteB] = paint(num("blue"), base: 1)
        case "/colorCorrection/color": out[.hue] = paint(num("hue")); out[.saturation] = paint(num("saturation"), base: 1)
        case "/colorCorrection/contrast": out[.contrast] = paint(num("adjust"), base: 1)
        default: break
        }
        return out.compactMapValues { $0 }
    }

    /// The first list of numbers in a JSON answer ("supportedGains": [...]).
    static func firstNumberList(_ json: Any) -> [Int64]? {
        if let a = json as? [Any] {
            let n = a.compactMap { ($0 as? NSNumber)?.doubleValue }
            if !n.isEmpty, n.count == a.count { return n.map { Int64($0.rounded()) } }
            for x in a { if let l = firstNumberList(x) { return l } }
        }
        if let d = json as? [String: Any] { for k in d.keys.sorted() { if let l = firstNumberList(d[k]!) { return l } } }
        return nil
    }

    // MARK: "Test" in the connection sheet

    static func probe(_ b: CameraBrand, address: Int = 1) -> CCUWire? {
        switch b {
        case .blackmagic: return .http(method: "GET", path: "/control/api/v1/system", body: nil)
        case .panasonicPTZ: return aw("QID")
        case .canon: return .http(method: "GET", path: "/-wvhttp-01-/info.cgi", body: nil)
        case .visca, .sonyVISCA: return .visca([UInt8(0x80 | (max(1, min(7, address)) & 7)), 0x09, 0x00, 0x02, 0xFF])
        default: return nil
        }
    }

    // MARK: API values

    /// The number a label shows ("F2.8" → 2.8, "+6 dB" → 6, "1/50" → 50, "5600K" → 5600, "CLEAR" → nil).
    static func number(_ label: String) -> Double? {
        let s = label.split(separator: "/").last.map(String.init) ?? label
        var t = ""
        for c in s where c.isNumber || c == "." || c == "-" || c == "+" { t.append(c) }
        if t.hasPrefix("+") { t.removeFirst() }
        return Double(t)
    }

    /// The value whose label is nearest to `x` (labels without a number count by their raw value).
    static func nearest(_ x: Double, in values: [Int64], label: (Int64) -> String) -> Int64? {
        values.min { a, b in abs((number(label(a)) ?? Double(a)) - x) < abs((number(label(b)) ?? Double(b)) - x) }
    }
}

/// The ATEM network protocol, as much as camera control needs (UDP, port 9910).
enum CCUATEM {
    static let port = 9910

    /// "CCmd": the SDI camera control message for camera `source` in the ATEM's command wrapping.
    static func ccmd(source: UInt8, category: UInt8, parameter: UInt8, type: UInt8, values: [Double]) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: 16)
        b[0] = source; b[1] = category; b[2] = parameter; b[3] = 0; b[4] = type
        var data: [UInt8] = []
        let n = UInt16(values.count)
        switch type {
        case 0x00, 0x01:   // bool / int8
            b[6] = UInt8(n >> 8); b[7] = UInt8(n & 0xFF)
            data = values.map { UInt8(bitPattern: Int8(clamping: Int($0.rounded()))) }
        case 0x02, 0x80:   // int16 / fixed16 (5.11)
            b[8] = UInt8(n >> 8); b[9] = UInt8(n & 0xFF)
            for x in values {
                let i = Int16(clamping: Int((type == 0x80 ? x * 2048 : x).rounded()))
                let u = UInt16(bitPattern: i)
                data += [UInt8(u >> 8), UInt8(u & 0xFF)]
            }
        case 0x03:         // int32
            b[10] = UInt8(n >> 8); b[11] = UInt8(n & 0xFF)
            for x in values {
                let u = UInt32(bitPattern: Int32(clamping: Int(x.rounded())))
                data += [UInt8(u >> 24), UInt8(u >> 16 & 0xFF), UInt8(u >> 8 & 0xFF), UInt8(u & 0xFF)]
            }
        default: break
        }
        var body = b + data
        while body.count % 8 != 0 { body.append(0) }
        let len = UInt16(body.count + 8)
        return [UInt8(len >> 8), UInt8(len & 0xFF), 0, 0] + Array("CCmd".utf8) + body
    }

    /// Packet header: flags (5 bits) and length (11 bits), session, ack id, 4 unused bytes, packet id.
    static func packet(flags: UInt8, session: UInt16, ack: UInt16 = 0, id: UInt16 = 0, payload: [UInt8] = []) -> [UInt8] {
        let len = UInt16(12 + payload.count)
        let w0 = UInt16(flags) << 11 | (len & 0x07FF)
        return [UInt8(w0 >> 8), UInt8(w0 & 0xFF), UInt8(session >> 8), UInt8(session & 0xFF), UInt8(ack >> 8), UInt8(ack & 0xFF),
                0, 0, 0, 0, UInt8(id >> 8), UInt8(id & 0xFF)] + payload
    }

    static let hello: [UInt8] = [0x10, 0x14, 0x53, 0xAB, 0, 0, 0, 0, 0, 0x3A, 0, 0, 0x01, 0, 0, 0, 0, 0, 0, 0]
    static let flagAckRequest: UInt8 = 0x01, flagHello: UInt8 = 0x02, flagAckReply: UInt8 = 0x10
}
