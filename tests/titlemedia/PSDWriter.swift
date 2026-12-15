import Foundation

// Test-only PSD writer: builds layered 8-bit RGB Photoshop files (raw + RLE channels, groups, hidden layers,
// type layers with a 'TySh' descriptor and EngineData), so the reader is checked without any third-party file.

struct TestPSDLayer {
    var name: String
    var left: Int, top: Int, width: Int, height: Int
    var rgba: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)
    var opacity: UInt8 = 255
    var hidden = false
    var rle = true
    var section = 0                 // 0 normal, 1 group header, 3 group end
    var text: (String, String, Double, (Double, Double, Double), Int)? = nil   // text, font, size, rgb, justification
    var effects = false
}

final class BE {
    var d = Data()
    func u8(_ v: UInt8) { d.append(v) }
    func u16(_ v: Int) { d.append(UInt8((v >> 8) & 255)); d.append(UInt8(v & 255)) }
    func u32(_ v: Int) { u16((v >> 16) & 0xFFFF); u16(v & 0xFFFF) }
    func i32(_ v: Int) { u32(Int(UInt32(bitPattern: Int32(v)))) }
    func f64(_ v: Double) { let b = v.bitPattern; u32(Int(b >> 32)); u32(Int(b & 0xFFFF_FFFF)) }
    func ascii(_ s: String) { d.append(contentsOf: Array(s.utf8)) }
    func unicode(_ s: String) { let u = Array(s.utf16) + [0]; u32(u.count); for c in u { u16(Int(c)) } }
    func key(_ k: String) { if k.utf8.count == 4 { u32(0) } else { u32(k.utf8.count) }; ascii(k) }
}

enum PSDWriter {
    static func packBits(_ row: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        var i = 0
        while i < row.count {
            var run = 1
            while i + run < row.count, row[i + run] == row[i], run < 128 { run += 1 }
            if run >= 2 {
                out.append(UInt8(bitPattern: Int8(1 - run))); out.append(row[i]); i += run
            } else {
                var lit = 1
                while i + lit < row.count, lit < 128,
                      !(i + lit + 1 < row.count && row[i + lit] == row[i + lit + 1]) { lit += 1 }
                out.append(UInt8(lit - 1)); out.append(contentsOf: row[i..<(i + lit)]); i += lit
            }
        }
        return out
    }

    static func typeTool(_ t: (String, String, Double, (Double, Double, Double), Int), scale: Double) -> Data {
        let b = BE()
        b.u16(1)
        for v in [scale, 0, 0, scale, 100, 200] { b.f64(v) }
        b.u16(50); b.u32(16)
        // descriptor
        b.unicode(""); b.key("TxLr"); b.u32(2)
        b.key("Txt "); b.ascii("TEXT"); b.unicode(t.0)
        b.key("EngineData"); b.ascii("tdta")
        var ed = Data("\n\n<<\n\t/EngineDict\n\t<<\n\t\t/StyleRun\n\t\t<<\n\t\t\t/RunArray [\n\t\t\t<<\n\t\t\t\t/StyleSheet\n\t\t\t\t<<\n\t\t\t\t\t/StyleSheetData\n\t\t\t\t\t<<\n\t\t\t\t\t\t/Font 0\n\t\t\t\t\t\t/FontSize \(t.2)\n\t\t\t\t\t\t/FauxBold false\n\t\t\t\t\t\t/FillColor\n\t\t\t\t\t\t<<\n\t\t\t\t\t\t\t/Type 1\n\t\t\t\t\t\t\t/Values [ 1.0 \(t.3.0) \(t.3.1) \(t.3.2) ]\n\t\t\t\t\t\t>>\n\t\t\t\t\t>>\n\t\t\t\t>>\n\t\t\t>>\n\t\t\t]\n\t\t>>\n\t\t/ParagraphRun << /RunArray [ << /ParagraphSheet << /Properties << /Justification \(t.4) >> >> >> ] >>\n\t>>\n\t/ResourceDict\n\t<<\n\t\t/FontSet [\n\t\t<<\n\t\t\t/Name (".utf8)
        ed.append(contentsOf: [0xFE, 0xFF])
        for c in t.1.utf16 { ed.append(UInt8(c >> 8)); ed.append(UInt8(c & 255)) }
        ed.append(contentsOf: Array(")\n\t\t\t/Type 1\n\t\t>>\n\t\t]\n\t>>\n>>".utf8))
        b.u32(ed.count); b.d.append(ed)
        b.u16(1); b.u32(16)
        b.unicode(""); b.key("warp"); b.u32(0)
        for _ in 0..<4 { b.f64(0) }
        return b.d
    }

    static func write(width: Int, height: Int, layers: [TestPSDLayer]) -> Data {
        let b = BE()
        b.ascii("8BPS"); b.u16(1); b.d.append(Data(count: 6)); b.u16(3); b.u32(height); b.u32(width); b.u16(8); b.u16(3)
        b.u32(0); b.u32(0)
        // channel data first (needed for lengths)
        var chData: [[Data]] = []
        for l in layers {
            var chans: [Data] = []
            let w = l.section == 0 ? l.width : 0, h = l.section == 0 ? l.height : 0
            for c in [3, 0, 1, 2] {    // alpha(-1), R, G, B
                let cd = BE()
                if w == 0 || h == 0 { cd.u16(0); chans.append(cd.d); continue }
                var rows: [[UInt8]] = []
                for y in 0..<h {
                    var row: [UInt8] = []
                    for x in 0..<w { let p = l.rgba(x, y); row.append([p.0, p.1, p.2, p.3][c]) }
                    rows.append(row)
                }
                if l.rle {
                    cd.u16(1)
                    let packed = rows.map(packBits)
                    for p in packed { cd.u16(p.count) }
                    for p in packed { cd.d.append(contentsOf: p) }
                } else {
                    cd.u16(0)
                    for r in rows { cd.d.append(contentsOf: r) }
                }
                chans.append(cd.d)
            }
            chData.append(chans)
        }
        let li = BE()
        li.u16(layers.count)
        for (i, l) in layers.enumerated() {
            let w = l.section == 0 ? l.width : 0, h = l.section == 0 ? l.height : 0
            li.i32(l.top); li.i32(l.left); li.i32(l.top + h); li.i32(l.left + w)
            li.u16(4)
            for (k, id) in [-1, 0, 1, 2].enumerated() { li.u16(Int(UInt16(bitPattern: Int16(id)))); li.u32(chData[i][k].count) }
            li.ascii("8BIM"); li.ascii("norm"); li.u8(l.opacity); li.u8(0); li.u8(l.hidden ? 0x0A : 0x08); li.u8(0)
            let ex = BE()
            ex.u32(0); ex.u32(0)
            let nm = Array("x".utf8)
            ex.u8(UInt8(nm.count)); ex.d.append(contentsOf: nm)
            let pad = ((nm.count + 1 + 3) / 4) * 4 - nm.count - 1
            ex.d.append(Data(count: pad))
            func block(_ key: String, _ data: Data) {
                ex.ascii("8BIM"); ex.ascii(key)
                var dd = data; if dd.count % 2 == 1 { dd.append(0) }
                ex.u32(dd.count); ex.d.append(dd)
            }
            let un = BE(); un.unicode(l.name); block("luni", un.d)
            if l.section != 0 { let sc = BE(); sc.u32(l.section); block("lsct", sc.d) }
            if let t = l.text { block("TySh", typeTool(t, scale: 1)) }
            if l.effects { block("lfx2", Data(count: 8)) }
            li.u32(ex.d.count); li.d.append(ex.d)
        }
        for c in chData { for d in c { li.d.append(d) } }
        if li.d.count % 2 == 1 { li.u8(0) }
        b.u32(li.d.count + 4 + 4)
        b.u32(li.d.count); b.d.append(li.d)
        b.u32(0)                                   // global mask info
        // merged image: raw, white
        b.u16(0)
        b.d.append(Data(repeating: 255, count: width * height * 3))
        return b.d
    }
}
