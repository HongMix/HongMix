import Foundation

/// Blackmagic Videohub Ethernet Protocol (TCP 9990, plain text): blocks of "HEADER:\nline\nline\n\n".
/// Pure: the hub's state and the commands we send (tests/videohub). Videohub.swift does the network.
enum VideohubLock: Equatable { case unlocked, lockedByUs, lockedByOther }
enum VideohubReply: Equatable { case ack, nak }

struct VideohubState: Equatable {
    var model = ""
    var inputLabels: [String] = []
    var outputLabels: [String] = []
    var routing: [Int] = []           // output → input (0-based)
    var locks: [VideohubLock] = []
    var ready = false                 // END PRELUDE seen: the whole state is in

    /// Applies one block; returns ACK / NAK when the block is one.
    @discardableResult
    mutating func apply(_ block: String) -> VideohubReply? {
        let lines = block.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .init(charactersIn: "\r")) }
        guard let header = lines.first?.trimmingCharacters(in: .whitespaces) else { return nil }
        let body = lines.dropFirst().filter { !$0.isEmpty }
        func indexed(_ f: (Int, String) -> Void) {
            for l in body {
                let p = l.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
                if let i = Int(p[0]), i >= 0 { f(i, p.count > 1 ? String(p[1]) : "") }
            }
        }
        switch header {
        case "ACK": return .ack
        case "NAK": return .nak
        case "END PRELUDE:": ready = true
        case "VIDEOHUB DEVICE:":
            for l in body {
                let p = l.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard p.count == 2 else { continue }
                switch p[0] {
                case "Model name": model = p[1]
                case "Video inputs": if let n = Int(p[1]) { inputLabels = Self.sized(inputLabels, n, "Input") }
                case "Video outputs":
                    if let n = Int(p[1]) {
                        outputLabels = Self.sized(outputLabels, n, "Output")
                        routing = Array((routing + Array(repeating: 0, count: n)).prefix(n))
                        locks = Array((locks + Array(repeating: .unlocked, count: n)).prefix(n))
                    }
                default: break
                }
            }
        case "INPUT LABELS:": indexed { i, s in if inputLabels.indices.contains(i) { inputLabels[i] = s } }
        case "OUTPUT LABELS:": indexed { i, s in if outputLabels.indices.contains(i) { outputLabels[i] = s } }
        case "VIDEO OUTPUT ROUTING:":
            indexed { o, s in if routing.indices.contains(o), let i = Int(s), inputLabels.indices.contains(i) { routing[o] = i } }
        case "VIDEO OUTPUT LOCKS:":
            indexed { o, s in
                guard locks.indices.contains(o) else { return }
                locks[o] = s == "O" ? .lockedByUs : s == "L" ? .lockedByOther : .unlocked
            }
        default: break
        }
        return nil
    }

    private static func sized(_ a: [String], _ n: Int, _ name: String) -> [String] {
        (0..<max(0, min(n, 1024))).map { $0 < a.count ? a[$0] : "\(name) \($0 + 1)" }
    }

    /// "output,input": 1-based numbers or labels (any case). nil when unknown or out of range.
    func resolve(_ value: String) -> (output: Int, input: Int)? {
        let p = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard p.count == 2 else { return nil }
        func find(_ s: String, _ labels: [String]) -> Int? {
            if let n = Int(s) { return labels.indices.contains(n - 1) ? n - 1 : nil }
            return labels.firstIndex { $0.caseInsensitiveCompare(s) == .orderedSame }
        }
        guard let o = find(p[0], outputLabels), let i = find(p[1], inputLabels) else { return nil }
        return (o, i)
    }
}

enum VideohubLogic {
    static let port: UInt16 = 9990
    static let ping = "PING:\n\n"
    static func route(output: Int, input: Int) -> String { "VIDEO OUTPUT ROUTING:\n\(output) \(input)\n\n" }
    /// A new name for input or output `n` (0-based); one line, the protocol has no escaping.
    static func label(input: Bool, _ n: Int, _ name: String) -> String {
        let one = name.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        return (input ? "INPUT LABELS:\n" : "OUTPUT LABELS:\n") + "\(n) \(one)\n\n"
    }

    /// Takes every complete block (ended by an empty line) out of `buffer`; a partial block stays.
    static func blocks(from buffer: inout String) -> [String] {
        buffer = buffer.replacingOccurrences(of: "\r\n", with: "\n")
        var out: [String] = []
        while let r = buffer.range(of: "\n\n") {
            let b = String(buffer[..<r.lowerBound])
            buffer.removeSubrange(..<r.upperBound)
            if !b.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(b) }
        }
        if buffer.trimmingCharacters(in: .newlines).isEmpty { buffer = "" }
        return out
    }
}
