import Foundation
import CryptoKit

/// 2.9.5 push API (SUBSCRIBE STATE, ws://…:8088/api/ws): the JSON state flattened to "a.b.3.c" paths and the
/// changes between two of them. Pure (tests/apistate).
enum StateDiff {
    /// Leaves of a JSONSerialization object by path ("inputs.3.volume": array positions are 0-based, as in the
    /// JSON). Empty arrays / objects are kept as leaves so a list that empties is seen.
    static func flatten(_ obj: Any, prefix: String = "", into out: inout [String: Any]) {
        if let d = obj as? [String: Any] {
            if d.isEmpty, !prefix.isEmpty { out[prefix] = [String: Any](); return }
            for (k, v) in d { flatten(v, prefix: prefix.isEmpty ? k : prefix + "." + k, into: &out) }
        } else if let a = obj as? [Any] {
            if a.isEmpty { out[prefix] = [Any](); return }
            for (i, v) in a.enumerated() { flatten(v, prefix: prefix + "." + String(i), into: &out) }
        } else {
            out[prefix] = obj
        }
    }

    static func flatten(_ obj: Any) -> [String: Any] {
        var out: [String: Any] = [:]
        flatten(obj, into: &out)
        return out
    }

    /// Changed and new paths with their values; removed paths as NSNull.
    static func diff(_ old: [String: Any], _ new: [String: Any]) -> [String: Any] {
        var p: [String: Any] = [:]
        for (k, v) in new {
            if let o = old[k], same(o, v) { continue }
            p[k] = v
        }
        for k in old.keys where new[k] == nil { p[k] = NSNull() }
        return p
    }

    static func same(_ a: Any, _ b: Any) -> Bool {
        if let x = a as? NSObject, let y = b as? NSObject { return x.isEqual(y) }
        return false
    }

    /// One line of JSON (no newline inside: JSONSerialization escapes them); nil when not valid JSON.
    static func line(_ obj: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(obj),
              let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    /// Paths of audio meters: sent at 10 Hz at most (the rest at 15 Hz).
    static func isMeter(_ path: String) -> Bool {
        path.hasSuffix(".meterL") || path.hasSuffix(".meterR")
    }
}

/// RFC 6455 framing for the state WebSocket (server side: frames out unmasked, frames in masked).
enum WebSocketFrame {
    static func acceptKey(_ key: String) -> String {
        let magic = key.trimmingCharacters(in: .whitespaces) + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        return Data(Insecure.SHA1.hash(data: Data(magic.utf8))).base64EncodedString()
    }

    /// Server → client frame (FIN set).
    static func encode(opcode: UInt8, _ payload: Data) -> Data {
        var f = Data([0x80 | (opcode & 0x0F)])
        let n = payload.count
        if n < 126 { f.append(UInt8(n)) }
        else if n <= 0xFFFF { f.append(126); f.append(UInt8(n >> 8)); f.append(UInt8(n & 0xFF)) }
        else { f.append(127); for s in stride(from: 56, through: 0, by: -8) { f.append(UInt8((UInt64(n) >> UInt64(s)) & 0xFF)) } }
        f.append(payload)
        return f
    }

    static func text(_ s: String) -> Data { encode(opcode: 0x1, Data(s.utf8)) }

    struct Frame: Equatable { var opcode: UInt8; var payload: Data; var length: Int }

    /// One client frame from the start of `buf` (nil: not complete yet). `tooBig`: a frame over `limit` bytes.
    static func decode(_ buf: Data, limit: Int = 65536) -> (frame: Frame?, tooBig: Bool) {
        let b = [UInt8](buf.prefix(14))
        guard b.count >= 2 else { return (nil, false) }
        let opcode = b[0] & 0x0F, masked = b[1] & 0x80 != 0
        var len = Int(b[1] & 0x7F), at = 2
        if len == 126 { guard b.count >= 4 else { return (nil, false) }; len = Int(b[2]) << 8 | Int(b[3]); at = 4 }
        else if len == 127 {
            guard b.count >= 10 else { return (nil, false) }
            var v: UInt64 = 0
            for i in 2..<10 { v = v << 8 | UInt64(b[i]) }
            guard v <= UInt64(limit) else { return (nil, true) }
            len = Int(v); at = 10
        }
        guard len <= limit else { return (nil, true) }
        let maskAt = at
        if masked { at += 4 }
        guard buf.count >= at + len else { return (nil, false) }
        let start = buf.startIndex
        var payload = Data(buf[(start + at)..<(start + at + len)])
        if masked {
            let m = [UInt8](buf[(start + maskAt)..<(start + maskAt + 4)])
            payload.withUnsafeMutableBytes { p in for i in 0..<len { p[i] ^= m[i & 3] } }
        }
        return (Frame(opcode: opcode, payload: payload, length: at + len), false)
    }
}
