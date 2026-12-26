import Foundation

/// Blackmagic HyperDeck Ethernet Protocol (TCP 9993, plain text). A message is "NNN text" on one line, or
/// "NNN name:" followed by "key: value" lines and an empty line. Pure: parsing, the deck's state and the
/// commands (tests/hyperdeck). HyperDeck.swift does the network.
struct HyperDeckMessage: Equatable {
    var code: Int
    var text: String                  // "ok", "transport info", …
    var lines: [String] = []          // the lines after a "name:" header
}

struct HyperDeckClip: Equatable, Identifiable {
    var id: Int
    var name: String
    var duration: String              // "hh:mm:ss:ff", "" when the deck didn't say
    var start = ""                    // where it begins on the deck's timeline, "" when the deck didn't say
}

struct HyperDeckState: Equatable {
    var model = ""
    var clips: [HyperDeckClip] = []
    var status = ""                   // stopped, play, record, preview, jog, shuttle
    var clipID: Int?
    var timecode = ""
    var lastError = ""

    mutating func apply(_ m: HyperDeckMessage) {
        if (100..<200).contains(m.code) { lastError = m.text; return }
        var f: [String: String] = [:]
        for l in m.lines {
            let p = l.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if p.count == 2 { f[p[0]] = p[1] }
        }
        switch m.text {
        case "connection info", "device info": if let v = f["model"] { model = v }
        case "transport info":
            if let v = f["status"] { status = v }
            if let v = f["clip id"] { clipID = Int(v) }
            if let v = f["timecode"] ?? f["display timecode"] { timecode = v }
        case "clips info":
            clips = m.lines.compactMap(Self.clip)
        default: break
        }
    }

    /// "2: Interview Anna.mov 00:00:10:00 00:02:00:12" → id 2, the name, the duration (the last timecode).
    static func clip(_ line: String) -> HyperDeckClip? {
        let p = line.split(separator: ":", maxSplits: 1)
        guard p.count == 2, let id = Int(p[0].trimmingCharacters(in: .whitespaces)) else { return nil }
        var words = p[1].split(separator: " ").map(String.init)
        let isTC = { (s: String) in s.count == 11 && s.filter { $0 == ":" }.count == 3 && s.replacingOccurrences(of: ":", with: "").allSatisfy(\.isNumber) }
        var tcs: [String] = []
        while let w = words.last, isTC(w), tcs.count < 2 { tcs.insert(w, at: 0); words.removeLast() }
        return HyperDeckClip(id: id, name: words.joined(separator: " "), duration: tcs.last ?? "",
                             start: tcs.count == 2 ? tcs[0] : "")
    }
}

enum HyperDeckLogic {
    static let port: UInt16 = 9993
    static let play = "play\n"
    static let stop = "stop\n"
    static let record = "record\n"
    static let ping = "ping\n"
    static let gotoClipStart = "goto: clip: start\n"
    static let transportInfo = "transport info\n"
    static func goto(clip id: Int) -> String { "goto: clip id: \(id)\n" }
    /// Sent after connecting: live transport changes, the clip list, where it is now.
    static let hello = "notify: transport: true slot: true\nclips get\ntransport info\n"

    /// "192.168.1.10" → port 9993; "192.168.1.10:9994" → that port (a deck behind a port forward, tests).
    /// The typed address is not the one the link was opened with (Return not pressed yet).
    static func notApplied(typed: String, connected: String?) -> Bool {
        guard let connected else { return false }
        return address(typed) != address(connected)
    }
    static func address(_ s: String) -> (host: String, port: UInt16) {
        let t = s.trimmingCharacters(in: .whitespaces)
        let p = t.split(separator: ":")
        if p.count == 2, let n = UInt16(p[1]) { return (String(p[0]), n) }
        return (t, port)
    }

    /// "01:02:03:04" → 3723 s (frames dropped); nil if it isn't a timecode.
    static func seconds(_ tc: String) -> Int? {
        let p = tc.split(separator: ":").compactMap { Int($0) }
        guard p.count == 4 else { return nil }
        return p[0] * 3600 + p[1] * 60 + p[2]
    }

    /// Seconds left in `clip` with the deck at timeline `timecode`; nil when it can't tell.
    static func remaining(of clip: HyperDeckClip, at timecode: String) -> Int? {
        guard let d = seconds(clip.duration) else { return nil }
        guard let s = seconds(clip.start), let now = seconds(timecode), now >= s else { return d }
        return max(0, d - (now - s))
    }

    /// "-0:32", "12:05" (minutes:seconds, hours when needed).
    static func clock(_ seconds: Int) -> String {
        let h = seconds / 3600, m = seconds / 60 % 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// What a linked deck does when its HongMix input leaves Program. (On a HyperDeck "stop" while playing = pause.)
    enum OffAction: String, CaseIterable, Codable { case nothing, stop, rewind }
    /// What is on Program (ME 1, ME 2) went from `old` to `new`: true = the linked input went on air on some ME,
    /// false = it left the last one, nil = no change for the deck (also when it only moved from one ME to the other).
    static func onAirChange(linked l: UUID, from old: [UUID?], to new: [UUID?]) -> Bool? {
        let was = old.contains(l), now = new.contains(l)
        return was == now ? nil : now
    }

    /// The commands for the linked input going on air (play) or leaving it.
    static func commands(onAir: Bool, off: OffAction) -> [String] {
        if onAir { return [play] }
        switch off {
        case .nothing: return []
        case .stop: return [stop]
        case .rewind: return [stop, gotoClipStart]
        }
    }

    /// Takes every complete message out of `buffer`; a partial one stays.
    static func messages(from buffer: inout String) -> [HyperDeckMessage] {
        buffer = buffer.replacingOccurrences(of: "\r\n", with: "\n")
        var out: [HyperDeckMessage] = []
        while true {
            while buffer.hasPrefix("\n") { buffer.removeFirst() }
            guard let nl = buffer.firstIndex(of: "\n") else { break }
            let first = String(buffer[..<nl])
            let sp = first.split(separator: " ", maxSplits: 1)
            guard let code = Int(sp.first ?? "") else { buffer.removeSubrange(...nl); continue }   // junk line
            var text = sp.count > 1 ? String(sp[1]) : ""
            if text.hasSuffix(":") {
                guard let end = buffer.range(of: "\n\n", range: nl..<buffer.endIndex) else { break }   // wait for the rest
                text.removeLast()
                let body = end.lowerBound > nl ? buffer[buffer.index(after: nl)..<end.lowerBound] : ""   // empty block: no lines
                out.append(HyperDeckMessage(code: code, text: text, lines: body.split(separator: "\n").map(String.init)))
                buffer.removeSubrange(..<end.upperBound)
            } else {
                out.append(HyperDeckMessage(code: code, text: text))
                buffer.removeSubrange(...nl)
            }
        }
        return out
    }
}
