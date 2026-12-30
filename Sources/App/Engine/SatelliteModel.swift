import Foundation
import CryptoKit

/// A satellite: a second Mac with HongMix that does a few jobs for the Mac that runs the show (the "host").
/// This file is the part without app types (tests/satellite): the messages, pairing with a code, who may do what.
/// The link carries status only; clips go through the shared recording folder, Program comes over NDI, and the other
/// tools are the host's own web pages on `webPort` (SatelliteWeb).
enum SatelliteLink {
    static let port: UInt16 = 8097
    static let webPort: UInt16 = 8096
    static let service = "_hongmix-sat._tcp"
    /// Raised when the messages change: both Macs need the same.
    static let version = 1
    static let maxSatellites = 4
    static let maxTools = 4
    static let maxLine = 64 * 1024

    static func random(_ n: Int) -> String { Data((0..<n).map { _ in UInt8.random(in: 0...255) }).base64EncodedString() }

    /// NDI name of the Program picture a host makes for its satellites: its own, so two hosts on a network can't be mixed up.
    static func newProgramName() -> String { "HongMix Satellite " + String(format: "%04X", Int.random(in: 0...0xFFFF)) }
    /// That name in the list of NDI sources ("MACHINE (name)").
    static func programSource(_ sources: [String], name: String) -> String? { sources.first { $0.hasSuffix("(\(name))") } }
}

/// One line of JSON on the link. `t` = hello, pair, auth, ok, no, state, ping.
struct SatMessage: Codable, Equatable {
    var t: String
    var v: Int? = nil
    var name: String? = nil
    var id: String? = nil
    var nonce: String? = nil
    var pub: String? = nil
    var mac: String? = nil
    /// "no": why (SatRefusal)
    var why: String? = nil
    var state: SatHostState? = nil

    var line: Data { ((try? JSONEncoder().encode(self)) ?? Data()) + Data([10]) }

    /// Takes the complete lines out of `buffer`. nil = not our protocol (a line too long or unreadable): close.
    static func take(_ buffer: inout Data) -> [SatMessage]? {
        var out: [SatMessage] = []
        while let i = buffer.firstIndex(of: 10) {
            guard i - buffer.startIndex <= SatelliteLink.maxLine,
                  let m = try? JSONDecoder().decode(SatMessage.self, from: Data(buffer[buffer.startIndex..<i])) else { return nil }
            out.append(m)
            buffer = Data(buffer[(i + 1)...])
        }
        return buffer.count > SatelliteLink.maxLine ? nil : out
    }
}

/// What the host tells its satellites every second.
struct SatHostState: Codable, Equatable {
    var recording: Double? = nil            // seconds, nil = not recording
    var live = false                        // a stream runs
    var program: String? = nil              // NDI name of the Program picture, nil = off
    var files: [String] = []                // names of the recordings running now
    var items: [String: Bool] = [:]         // this satellite's item files: true = in Video Cue, false = refused
    var paused = false
    // step 2; nil from a host that doesn't have them
    var tools: [String]? = nil              // SatTool, what this satellite may open
    var operate: Bool? = nil                // its pages may change things
    var web: String? = nil                  // "address:port" of the pages, as seen from this satellite
}

/// What a satellite can do. Switching is not among them: CUT, inputs and outputs stay on the host.
enum SatTool: String, CaseIterable {
    case clip, stats, talent, prompter, videocue, mixer

    /// The page to open; clip is the app's own window.
    var page: String? {
        switch self {
        case .clip: nil
        case .stats: "/stats"
        case .talent: "/talent"
        case .prompter: "/prompter/control"
        case .videocue: "/videocue"
        case .mixer: "/mixer"
        }
    }
    /// Which tool a request belongs to, and whether it changes something. nil = not for satellites.
    static func of(_ path: String) -> (tool: SatTool, changes: Bool)? {
        switch path {
        case "/stats", "/stats.json": (.stats, false)
        case "/talent", "/talent.json": (.talent, false)
        case "/talent/cmd": (.talent, true)
        case "/prompter/control", "/prompter/state": (.prompter, false)
        case "/prompter/cmd", "/prompter/edit": (.prompter, true)
        case "/videocue", "/videocue.json", "/videocue/thumb": (.videocue, false)
        case "/videocue/cmd": (.videocue, true)
        case "/mixer", "/mixer.json": (.mixer, false)
        case "/mixer/cmd": (.mixer, true)
        default: nil
        }
    }
}

enum SatRefusal: String { case version, code, expired, full, unknown }

/// A paired satellite, as the host keeps it.
struct Satellite: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var key: String
    var paused = false
    /// nil: paired before there was a choice, or never chosen
    var tools: [String]? = nil
    var operate: Bool? = nil

    var can: [SatTool] { tools.map { t in SatTool.allCases.filter { t.contains($0.rawValue) } } ?? [.clip] }
    var operates: Bool { operate == true && !paused }

    /// On or off; at most `maxTools`.
    mutating func set(_ t: SatTool, _ on: Bool) {
        var c = can.filter { $0 != t }
        if on, c.count < SatelliteLink.maxTools { c.append(t) }
        tools = c.map(\.rawValue)
    }
    func may(_ path: String) -> Bool {
        guard let (t, changes) = SatTool.of(path) else { return false }
        return can.contains(t) && (operates || !changes)
    }
}

/// The code on the host's screen: 6 digits, 10 minutes, one satellite, 5 wrong tries.
struct SatPairCode: Equatable {
    let code: String
    let expires: Date
    var tries = 0
    static func new(now: Date) -> SatPairCode {
        SatPairCode(code: String(format: "%06d", Int.random(in: 0...999_999)), expires: now.addingTimeInterval(600))
    }
    func valid(_ now: Date) -> Bool { now < expires && tries < 5 }
    var shown: String { code.prefix(3) + " " + code.suffix(3) }
}

/// Neither the code nor the key ever goes over the network: both sides derive the key from a one-time key agreement
/// and the code, and prove they have it.
/// shortcut: a machine in the middle during the pairing could still guess the 6 digits, and after the sign-in the
/// lines are plain text; fine on the show's own network, use a PAKE + encryption before this goes over the internet.
enum SatAuth {
    static func key(mine: Curve25519.KeyAgreement.PrivateKey, theirs: String, code: String, nonces: String) -> String? {
        guard let d = Data(base64Encoded: theirs), let pub = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: d),
              let s = try? mine.sharedSecretFromKeyAgreement(with: pub) else { return nil }
        let k = s.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(nonces.utf8),
                                          sharedInfo: Data(("hongmix satellite " + code.filter(\.isNumber)).utf8), outputByteCount: 32)
        return k.withUnsafeBytes { Data($0) }.base64EncodedString()
    }
    static func proof(_ key: String, _ text: String) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: Data(key.utf8)))).base64EncodedString()
    }
    /// Opens the host's pages for as long as this connection lives; both sides know it, it is not sent on the link.
    static func webKey(_ key: String, _ nonces: String) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(("web" + nonces).utf8), using: SymmetricKey(data: Data(key.utf8)))
            .map { String(format: "%02x", $0) }.joined()
    }
    static func check(_ mac: String?, _ key: String, _ text: String) -> Bool {
        guard let mac, let d = Data(base64Encoded: mac) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(d, authenticating: Data(text.utf8), using: SymmetricKey(data: Data(key.utf8)))
    }
}

/// The host's side of a connection until it is signed in.
struct SatBook: Equatable {
    var list: [Satellite] = []
    var code: SatPairCode? = nil

    enum Answer: Equatable { case yes(Satellite, SatMessage), no(SatRefusal) }

    /// `mine`, `nonces` (host's + satellite's): made for this connection.
    mutating func answer(_ m: SatMessage, mine: Curve25519.KeyAgreement.PrivateKey, nonces: String, now: Date) -> Answer {
        switch m.t {
        case "auth":
            guard let i = list.firstIndex(where: { $0.id == m.id }), SatAuth.check(m.mac, list[i].key, "auth" + nonces) else { return .no(.unknown) }
            if let n = Self.clean(m.name) { list[i].name = n }
            return .yes(list[i], ok(list[i], nonces))
        case "pair":
            guard let c = code, c.valid(now) else { return .no(.expired) }
            guard let key = SatAuth.key(mine: mine, theirs: m.pub ?? "", code: c.code, nonces: nonces),
                  SatAuth.check(m.mac, key, "pair" + nonces) else {
                code?.tries += 1
                return .no(code?.valid(now) == true ? .code : .expired)
            }
            guard list.count < SatelliteLink.maxSatellites else { return .no(.full) }
            let s = Satellite(id: UUID().uuidString, name: Self.clean(m.name) ?? "Satellite", key: key)
            list.append(s)
            code = nil
            return .yes(s, ok(s, nonces))
        default: return .no(.unknown)
        }
    }

    private func ok(_ s: Satellite, _ nonces: String) -> SatMessage {
        SatMessage(t: "ok", id: s.id, mac: SatAuth.proof(s.key, "ok" + nonces))
    }
    private static func clean(_ s: String?) -> String? {
        let t = String((s ?? "").filter { !$0.isNewline }.trimmingCharacters(in: .whitespaces).prefix(40))
        return t.isEmpty ? nil : t
    }

    enum Decision: Equatable { case take, wait, refuse }
    /// May this item file go into Video Cue? Signed by a satellite: the satellite's rights count, not the
    /// "Receive from Other Mac" key, so a removed satellite can't get anything in.
    func decide(_ item: ClipItemFile, receiveOn: Bool) -> Decision {
        guard let from = item.from else { return receiveOn ? .take : .wait }
        guard let s = list.first(where: { $0.id == from }), SatAuth.check(item.mac, s.key, item.signedText),
              s.can.contains(.clip) else { return .refuse }
        return s.paused ? .wait : .take
    }
}

extension ClipItemFile {
    var signedText: String {
        var c = self
        c.mac = nil
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        return (try? e.encode(c)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    func signed(id: String, key: String) -> ClipItemFile {
        var c = self
        c.from = id
        c.mac = SatAuth.proof(key, c.signedText)
        return c
    }
}
