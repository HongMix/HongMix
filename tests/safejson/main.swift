import Foundation
struct In: Codable, Equatable { var x: Double; var f: Float; var c: CGFloat; var t: String; var a: [Double] }
var bad = 0
func check(_ n: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", n); if !ok { bad += 1 } }
let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
let good = In(x: 1.5, f: 2, c: 3, t: "NaN \"inf\" 한글", a: [1, 2])
check("normal data: byte for byte as before", try! SafeJSON.encode(good, enc) == enc.encode(good))
let odd = In(x: .nan, f: .infinity, c: -.infinity, t: good.t, a: [1, .nan, 3, .nan, .infinity])
check("plain JSONEncoder refuses it (the test can see it)", (try? enc.encode(odd)) == nil)
let back = try? JSONDecoder().decode(In.self, from: SafeJSON.encode(odd, enc))
check("saved, read back: 0 in their place, the rest untouched", back == In(x: 0, f: 0, c: 0, t: good.t, a: [1, 0, 3, 0, 0]))
check("the encoder is as before afterwards", (try? enc.encode(odd)) == nil)
exit(bad == 0 ? 0 : 1)
