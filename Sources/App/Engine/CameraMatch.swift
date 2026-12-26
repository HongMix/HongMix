import Foundation

/// Which connected camera an input means. macOS names a USB camera by its USB port, vendor and product ("0x" + location + vendor +
/// product), not by the camera: with two of one model, swapped cables swap the pictures. The USB serial number tells them apart where
/// the maker gave each camera its own (many give all the same one). No app types here: tests/cameramatch.
enum CameraMatch {
    /// `serial` "" = not known.
    struct Camera: Equatable { var id: String, serial = "" }
    enum Found: Equatable {
        case at(String)             // where it was saved
        case moved(String)          // the same serial number at another port
        case likely(String)         // no serial number: the only one of its model that nobody else uses
        case other(String)          // at its port, but another serial number (a spare put in its place)
        case missing
        case several                // more than one may be it, or another input waits for the same model
        case taken                  // the camera at its port is another input's
    }

    /// Vendor + product in AVFoundation's id. nil = no USB camera (built in, virtual, iPhone).
    static func model(_ id: String) -> String? {
        guard id.hasPrefix("0x") else { return nil }
        let hex = id.dropFirst(2)
        return hex.count > 8 && hex.allSatisfy(\.isHexDigit) ? hex.suffix(8).lowercased() : nil
    }
    static func sameModel(_ a: String, _ b: String) -> Bool { model(a).map { $0 == model(b) } ?? false }

    /// "" for a number that names no camera: a placeholder ("123456789ABCDEF" on every DJI Action 2) or one character repeated.
    static func realSerial(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)), u = t.uppercased()
        if Set(u).count < 2 || "0123456789ABCDEF".contains(u) || "01234567890".contains(u) { return "" }
        return t
    }

    /// `others`: what the project's other camera inputs were saved with. `opened`: cameras that inputs without a chosen one have open.
    /// `strangers`: cameras that were connected together with the right one, so they are not it.
    static func find(_ saved: Camera, others: [Camera], opened: Set<String> = [], strangers: Set<String> = [], present: [Camera]) -> Found {
        let here = present.first { $0.id == saved.id }
        guard model(saved.id) != nil else { return here.map { .at($0.id) } ?? .missing }
        let same = present.filter { sameModel($0.id, saved.id) }
        let rivals = others.filter { $0.id != saved.id && sameModel($0.id, saved.id) }
        /// The one camera with this number; nil when two of them (or two inputs) have it.
        func only(_ serial: String, among inputs: [Camera]) -> Camera? {
            guard !serial.isEmpty, !inputs.contains(where: { $0.serial == serial }) else { return nil }
            let m = same.filter { $0.serial == serial }
            return m.count == 1 ? m[0] : nil
        }
        if let m = only(saved.serial, among: rivals) { return m.id == saved.id ? .at(m.id) : .moved(m.id) }
        let shared = saved.serial.isEmpty || rivals.contains { $0.serial == saved.serial } || same.filter { $0.serial == saved.serial }.count > 1
        if let here {
            if shared || here.serial.isEmpty { return .at(here.id) }
            return rivals.contains { $0.serial == here.serial } ? .taken : .other(here.id)
        }
        var used = opened.union(strangers), waiting = false
        for r in rivals {
            let at = present.contains { $0.id == r.id }
            let byNumber = only(r.serial, among: rivals.filter { $0.id != r.id } + [saved])
            if at { used.insert(r.id) }
            if let byNumber { used.insert(byNumber.id) }
            if !at && byNumber == nil { waiting = true }
        }
        let free = same.filter { !used.contains($0.id) && (shared || $0.serial.isEmpty) }
        if free.isEmpty { return .missing }
        return free.count == 1 && !waiting ? .likely(free[0].id) : .several
    }

    /// The sound device of a camera found at another port. Without a serial number its CoreAudio id holds the port too
    /// ("AppleUSBAudioEngine:Vendor:Model:1100000:3"): the same id at the new port. Anything else stays as it is.
    static func audioID(_ uid: String, from old: String, to new: String) -> String {
        func port(_ id: String) -> String? {
            guard model(id) != nil, let n = UInt32(id.dropFirst(2).dropLast(8), radix: 16) else { return nil }
            return String(n, radix: 16)
        }
        guard let a = port(old), let b = port(new), a != b else { return uid }
        return uid.split(separator: ":", omittingEmptySubsequences: false)
            .map { UInt32($0, radix: 16).map { String($0, radix: 16) } == a && $0.count >= 6 ? b : String($0) }.joined(separator: ":")
    }
}

/// A camera that is let go of keeps running for a moment, for the next input that wants it in the same way (another project, changed
/// settings): some cameras stop answering on USB when they are stopped and started quickly, until they are plugged in again.
struct CameraUse: Equatable {
    var device: String
    var mode: String        // the format it runs in
    var audio: String       // the sound device in its session, "" = none

    /// `format`: the chosen one, "" = automatic, which goes by the program's rate.
    static func mode(format: String, fps: Double) -> String { format.isEmpty ? "auto@\(Int((fps * 100).rounded()))" : format }
    static let keepFor = 2.0

    /// Of the cameras kept: the one this input takes over, and those it must close first (the same device in another way).
    static func take(_ want: CameraUse, kept: [CameraUse]) -> (use: Int?, close: [Int]) {
        if let i = kept.firstIndex(of: want) { return (i, []) }
        return (nil, kept.indices.filter { kept[$0].device == want.device })
    }
}

/// When a camera may be started (again). One per device, for all inputs that use it.
struct CameraPace {
    var closing = 0                             // stops under way
    var closedAt = -Double.infinity
    private(set) var failures = 0, failedAt = -Double.infinity
    /// It let a start hang. Each further try can stop the pictures of all other cameras for up to 10 s (macOS has one service for all).
    private(set) var hung = false

    static let settle = 0.5                     // from the end of a stop to the next start
    static let pauses = [1.0, 3, 10, 30, 60]    // before the next try by itself
    static let hungOpen = 3.0                   // an open that took longer hung
    enum Next: Equatable { case now, wait(Double), giveUp }

    /// `delivered`: how long its pictures had come before that. 10 s or more: a new fault, not the old one again.
    mutating func failed(at now: Double, openSeconds: Double, delivered: Double = 0) {
        if openSeconds > Self.hungOpen { hung = true }
        if now - failedAt > 1 {                            // two inputs of one camera report the same failure
            failures = delivered >= 10 || now - failedAt > 180 ? 1 : failures + 1
        }
        failedAt = now
    }
    mutating func delivers() { hung = false }

    /// `anyway`: a stop that never ends is not waited for any longer. `retry`: by itself, not for an input that was just made. giveUp: only plugging the camera in again (or a new input later) helps.
    func next(now: Double, retry: Bool, othersRun: Bool, anyway: Bool = false) -> Next {
        if closing > 0 && !anyway { return .wait(0.05) }
        var from = closedAt + Self.settle
        if hung && (retry || now - failedAt < 30) {
            if othersRun { return .giveUp }
            from = max(from, failedAt + max(10, pause))
        } else if retry {
            from = max(from, failedAt + pause)
        }
        return from > now ? .wait(from - now) : .now
    }
    private var pause: Double { failures == 0 ? 0 : Self.pauses[min(failures, Self.pauses.count) - 1] }
}
