import Foundation
enum InputKind { case title, color; var labelKey: String { "" } }
enum TitleTemplate { case x; var labelKey: String { "" } }
var failures = 0
func check(_ ok: Bool, _ n: String) { print(ok ? "ok   \(n)" : "FAIL \(n)"); if !ok { failures += 1 } }
let en = AppLanguage.english
check(en.count > 3000, "en.json is there (\(en.count))")
func from(_ s: String, _ l: AppLanguage) -> String { AppLanguage.current = l; return AppLanguage.fromOtherMac(s) }
// every fixed text the main Mac can send
let keys = CommandLine.arguments.dropFirst().flatMap { f -> [String] in
    let s = try! String(contentsOfFile: f, encoding: .utf8), re = try! NSRegularExpression(pattern: #"L\("([^"\\]+)"\)"#)
    return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range(at: 1), in: s)!]) }
}
var wrong = 0
for k in Set(keys) { guard let e = en[k] else { wrong += 1; print("no English: \(k)"); continue }
    if from(k, .en) != e { wrong += 1; print("ko>en \(k)") }
    let back = from(e, .ko); if en[back] != e { wrong += 1; print("en>ko \(e) = \(back)") }
    if from(k, .ko) != k || from(e, .en) != e { wrong += 1; print("same language \(k)") } }
check(wrong == 0 && Set(keys).count > 20, "\(Set(keys).count) texts of the main Mac, both ways")
let t = "Stinger %@: 미디어 입력이 지정되지 않음"; AppLanguage.current = .en; let filled = Lf(t, "2")
check(from(filled, .ko) == t.replacingOccurrences(of: "%@", with: "2"), "a text with a number in it: \(from(filled, .ko))")
check(from(filled.replacingOccurrences(of: "2", with: "카메라 둘"), .ko) == "Stinger 카메라 둘: 미디어 입력이 지정되지 않음", "a Korean name inside an English text")
check(from(filled.replacingOccurrences(of: "2", with: "Recording"), .ko) == "Stinger Recording: 미디어 입력이 지정되지 않음", "a name that is also a word of the app stays")
check(from("Operation not permitted xyz", .ko) == "Operation not permitted xyz", "a text of macOS stays as it came")
check(from("", .ko) == "" && from("카메라", .ko) == "카메라", "empty and own language stay")
// the other languages
for l in AppLanguage.allCases where l != .ko && l != .en {
    let own = l.table, lost = keys.filter { k in en[k] != nil && (from(en[k]!, l) != own[k] || from(k, l) != own[k] || from(own[k]!, l) != own[k] || en[from(own[k]!, .ko)] == nil) }
    check(own.count == en.count && own["취소"] != "Cancel" && own["취소"] != nil, "\(l.rawValue): \(own.count) texts")
    check(lost.isEmpty, "\(l.rawValue): texts of the main Mac, from and to Korean and English \(lost.prefix(3))")
    AppLanguage.current = l
    check(L(t.replacingOccurrences(of: "%@", with: "2")) == Lf(t, "2") && from(filled, l) == Lf(t, "2"), "\(l.rawValue): a status with a number in it: \(Lf(t, "2"))")
    check(L("없는 문장") == "없는 문장", "\(l.rawValue): an unknown text stays")
}
AppLanguage.current = .nl; _ = L("연결 실패: x"); AppLanguage.current = .en; check(!L("Stinger 7: 미디어 입력이 지정되지 않음").contains("미디어"), "a status follows the switch")
check(Lf("연결 %@의 %@%%", "1 Gb/s", "70") == "70% of the 1 Gb/s link", "parts in another order: \(Lf("연결 %@의 %@%%", "1 Gb/s", "70"))")
check(AppLanguage.firstLaunch(["nl-NL", "en-GB"]) == .nl && AppLanguage.firstLaunch(["de-DE", "fr-CH"]) == .fr && AppLanguage.firstLaunch(["en-US", "nl"]) == .en
      && AppLanguage.firstLaunch(["es_MX", "ko-KR"]) == .ko && AppLanguage.firstLaunch(["ja-JP"]) == .en, "first launch follows the Mac")
let a = Date(); for i in 0..<300 { _ = from("unknown text number \(i)", .ko) }
let ms = Date().timeIntervalSince(a) * 1000; check(ms < 1500, String(format: "300 unknown texts %.0f ms", ms))
print(failures == 0 ? "ALL PASS" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
