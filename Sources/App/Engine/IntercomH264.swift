import Foundation

/// H.264 parameters that let a phone show a picture at once. An encoder that never reorders may forget to say so; a decoder then
/// holds back as many pictures as the level allows, just in case: 5 at 720p (333 ms at 15 a second), more at 360p. No I/O, unit-tested.
enum IntercomH264 {
    /// An Annex B full picture (or its parameters) with the line "no reordering" in its sequence parameters. Anything not understood stays as it is.
    static func lowDelay(_ d: Data) -> Data {
        let b = [UInt8](d.prefix(512))
        var i = 0
        while i + 4 < b.count {
            guard b[i] == 0, b[i + 1] == 0, b[i + 2] == 1 else { i += 1; continue }
            let from = i + 3
            guard b[from] & 31 == 7 else { i = from; continue }
            var to = from
            while to + 2 < b.count, !(b[to] == 0 && b[to + 1] == 0 && b[to + 2] <= 1) { to += 1 }
            if to + 2 >= b.count { guard d.count == b.count else { return d }; to = b.count }        // parameters alone may end here
            guard let s = sps(Array(b[from..<to])) else { return d }
            return d.prefix(from) + Data(s) + d.dropFirst(to)
        }
        return d
    }

    private struct Bits {
        var l: [UInt8] = [], at = 0, ok = true                       // one bit each
        init() {}
        init(_ bytes: [UInt8]) { l = bytes.flatMap { b in (0..<8).map { b >> (7 - $0) & 1 } } }
        mutating func u(_ n: Int) -> Int {
            guard at + n <= l.count else { ok = false; return 0 }
            var v = 0; for _ in 0..<n { v = v << 1 | Int(l[at]); at += 1 }; return v
        }
        mutating func ue() -> Int {
            var z = 0; while ok, u(1) == 0 { z += 1; if z > 31 { ok = false } }
            return ok ? (1 << z) - 1 + u(z) : 0
        }
        mutating func put(_ v: Int, _ n: Int) { for i in stride(from: n - 1, through: 0, by: -1) { l.append(UInt8(v >> i & 1)) } }
        mutating func putUE(_ v: Int) { let n = Int.bitWidth - (v + 1).leadingZeroBitCount; put(0, n - 1); put(v + 1, n) }
    }

    /// One sequence parameter set (with its first byte). nil = not understood, or it says already how many pictures may wait.
    static func sps(_ nal: [UInt8]) -> [UInt8]? {
        guard nal.count > 4, nal.count < 400 else { return nil }
        var raw: [UInt8] = [], zeros = 0                              // without the bytes put in against false start codes
        for x in nal { if zeros >= 2, x == 3 { zeros = 0; continue }; raw.append(x); zeros = x == 0 ? zeros + 1 : 0 }
        var r = Bits(raw)
        _ = r.u(8); let profile = r.u(8); _ = r.u(16); _ = r.ue()
        if [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135].contains(profile) {
            if r.ue() == 3 { _ = r.u(1) }
            _ = r.ue(); _ = r.ue(); _ = r.u(1)
            if r.u(1) == 1 { return nil }                             // own scaling lists: nobody here makes them
        }
        _ = r.ue()
        switch r.ue() {
        case 0: _ = r.ue()
        case 1: _ = r.u(1); _ = r.ue(); _ = r.ue(); for _ in 0..<min(256, r.ue()) { _ = r.ue() }
        default: break
        }
        let refs = r.ue(); _ = r.u(1); _ = r.ue(); _ = r.ue()
        if r.u(1) == 0 { _ = r.u(1) }
        _ = r.u(1)
        if r.u(1) == 1 { for _ in 0..<4 { _ = r.ue() } }
        let vui = r.at, has = r.u(1) == 1
        guard r.ok, refs <= 16 else { return nil }
        var w = Bits()
        if has {
            if r.u(1) == 1, r.u(8) == 255 { _ = r.u(32) }             // shape of the picture points
            if r.u(1) == 1 { _ = r.u(1) }
            if r.u(1) == 1 { _ = r.u(4); if r.u(1) == 1 { _ = r.u(24) } }
            if r.u(1) == 1 { _ = r.ue(); _ = r.ue() }
            if r.u(1) == 1 { _ = r.u(32); _ = r.u(32); _ = r.u(1) }
            var hrd = false
            for _ in 0..<2 where r.u(1) == 1 {
                hrd = true
                let n = r.ue(); guard n < 32 else { return nil }
                _ = r.u(8); for _ in 0...n { _ = r.ue(); _ = r.ue(); _ = r.u(1) }; _ = r.u(20)
            }
            if hrd { _ = r.u(1) }
            _ = r.u(1)
            let at = r.at
            guard r.u(1) == 0, r.ok else { return nil }
            w.l = Array(r.l[..<at])
        } else {
            w.l = Array(r.l[..<vui]); w.put(1, 1); w.put(0, 8)        // nothing else to say: shape, overscan, signal, chroma, timing, two buffers, pic_struct
        }
        w.put(1, 1); w.put(1, 1); w.putUE(0); w.putUE(0); w.putUE(16); w.putUE(16); w.putUE(0); w.putUE(max(1, refs))
        w.put(1, 1); while w.l.count % 8 != 0 { w.put(0, 1) }
        var out: [UInt8] = []; zeros = 0
        for i in stride(from: 0, to: w.l.count, by: 8) {
            let x = w.l[i..<(i + 8)].reduce(0) { $0 << 1 | $1 }
            if zeros >= 2, x <= 3 { out.append(3); zeros = 0 }
            out.append(x); zeros = x == 0 ? zeros + 1 : 0
        }
        return out
    }
}
