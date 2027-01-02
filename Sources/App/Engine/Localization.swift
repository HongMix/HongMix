import Foundation

/// App language. Korean is the source language (strings in code); English comes from Resources/en.json, the other
/// languages from Resources/<code>.json with the same keys. A text one of those lacks is shown in English.
/// Switchable at runtime from Settings › General — views rebuild, no restart needed.
enum AppLanguage: String, CaseIterable, Identifiable {
    case ko, en, nl, fr, es, pl, hi
    var id: String { rawValue }
    var label: String {
        switch self {
        case .ko: return L("한국어")
        case .en: return "English"
        case .nl: return "Nederlands"
        case .fr: return "Français"
        case .es: return "Español"
        case .pl: return "Polski"
        case .hi: return "हिन्दी"
        }
    }
    /// For dates and names of languages.
    var locale: Locale {
        Locale(identifier: [.ko: "ko_KR", .en: "en_US", .nl: "nl_NL", .fr: "fr_FR", .es: "es_ES", .pl: "pl_PL", .hi: "hi_IN@numbers=latn"][self] ?? "en_US")
    }

    static let defaultsKey = "appLanguage"

    /// Current language (UserDefaults; first launch follows the Mac's language).
    static var current: AppLanguage = {
        if let s = UserDefaults.standard.string(forKey: defaultsKey), let l = AppLanguage(rawValue: s) { return l }
        return firstLaunch(Locale.preferredLanguages)
    }()
    /// Korean if Korean is anywhere in the Mac's language list, otherwise the first one HongMix speaks, otherwise English.
    static func firstLaunch(_ mac: [String]) -> AppLanguage {
        if mac.contains(where: { $0.hasPrefix("ko") }) { return .ko }
        return mac.lazy.compactMap { AppLanguage(rawValue: String($0.prefix { $0 != "-" && $0 != "_" })) }.first ?? .en
    }

    static func set(_ l: AppLanguage) {
        current = l
        UserDefaults.standard.set(l.rawValue, forKey: defaultsKey)
        syncSystemLanguage()
        // 2.9.0: strings the engine composed earlier (remote-control status) follow the new language
        NotificationCenter.default.post(name: .hongMixLanguageChanged, object: nil)
    }

    /// macOS's own parts of the app (Edit / Window / Services menus, open & save panels) follow
    /// "AppleLanguages"; keep it on the HongMix language so they match the rest (from the next launch).
    static func syncSystemLanguage() {
        let d = UserDefaults.standard
        if (d.array(forKey: "AppleLanguages") as? [String])?.first != current.rawValue {
            d.set([current.rawValue], forKey: "AppleLanguages")
        }
    }

    static let english = load("en")
    private static let dutch = complete("nl"), french = complete("fr"), spanish = complete("es"),
                       polish = complete("pl"), hindi = complete("hi")
    private static func complete(_ code: String) -> [String: String] { english.merging(load(code)) { $1 } }
    private static func load(_ code: String) -> [String: String] {
        guard let url = Bundle.main.url(forResource: code, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let d = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return d
    }
    /// Korean text → this language (empty for Korean itself). Each is read the first time it is needed.
    var table: [String: String] {
        switch self {
        case .ko: return [:]
        case .en: return Self.english
        case .nl: return Self.dutch
        case .fr: return Self.french
        case .es: return Self.spanish
        case .pl: return Self.polish
        case .hi: return Self.hindi
        }
    }
    func text(_ key: String) -> String { table[key] ?? key }
    /// For the few labels whose Korean already means something else in the string table.
    static func pick(ko: String, en: String, _ other: [AppLanguage: String] = [:]) -> String {
        current == .ko ? ko : other[current] ?? en
    }
}

extension AppLanguage {
    /// Status text that may come from the C core in Korean ("재생", "SRT 연결 실패: …"): translated
    /// unless HongMix is in Korean; text without Korean is left alone.
    static func localizedStatus(_ s: String) -> String {
        guard current != .ko, s.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) }) else { return s }
        if s.contains("\n") { return s.split(separator: "\n").map { L(String($0)) }.joined(separator: "\n") }   // 2.9.5: message + raw
        return L(s)
    }
    /// A text another Mac's HongMix made in its own language, in this one's: ours word for word, or one with parts filled in.
    /// Anything else (macOS, a plugin) stays as it came.
    static func fromOtherMac(_ s: String) -> String {
        let korean = s.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
        if korean, current != .ko { return localizedStatus(s) }
        guard !s.isEmpty, s.utf8.count < 2000 else { return s }       // (a Korean name may be filled into an English text)
        if s.contains("\n") { return s.components(separatedBy: "\n").map(fromOtherMac).joined(separator: "\n") }
        if current != .ko, Back.of(current).exact[s] != nil { return s }
        for l in allCases where l != .ko && l != current { if let t = Back.of(l).match(s) { return t } }
        return s
    }
    /// From a text in one language back to its Korean key, and from there to this Mac's language.
    private struct Back {
        static let en = Back(.en), nl = Back(.nl), fr = Back(.fr), es = Back(.es), pl = Back(.pl), hi = Back(.hi)
        static func of(_ l: AppLanguage) -> Back { switch l { case .nl: return nl; case .fr: return fr; case .es: return es; case .pl: return pl; case .hi: return hi; default: return en } }
        let exact: [String: String]
        /// Templates with enough text of their own to be told apart, the longest first.
        let filled: [(parts: [String], ko: String)]
        init(_ l: AppLanguage) {
          exact = Dictionary(l.table.map { ($0.value, $0.key) }, uniquingKeysWith: { min($0, $1) })
          filled = l.table.compactMap { k, v in
            let p = v.components(separatedBy: "%@")
            guard p.count > 1, p.count == k.components(separatedBy: "%@").count, p.reduce(0, { $0 + $1.count }) >= 12 else { return nil }
            return (p, k)
        }.sorted { a, b in
            let x = a.parts.reduce(0) { $0 + $1.count }, y = b.parts.reduce(0) { $0 + $1.count }
            return x != y ? x > y : a.ko < b.ko
          }
        }
        func match(_ s: String) -> String? {
            if let k = exact[s] { return L(k) }
            for t in filled { if let a = Self.args(s, t.parts) { return Self.fill(L(t.ko), a.map { x in      // a whole sentence inside it; one or two words are a name
                x.reduce(0, { $1 == " " ? $0 + 1 : $0 }) >= 2 ? exact[x].map(L) ?? x : x })  } }
            return nil
        }
        static func args(_ s: String, _ p: [String]) -> [String]? {
            guard s.hasPrefix(p[0]), s.hasSuffix(p[p.count - 1]), s.count >= p[0].count + p[p.count - 1].count else { return nil }
            var rest = s.dropFirst(p[0].count).dropLast(p[p.count - 1].count), out: [String] = []
            for m in p.dropFirst().dropLast() {
                guard !m.isEmpty, let r = rest.range(of: m) else { return nil }
                out.append(String(rest[..<r.lowerBound])); rest = rest[r.upperBound...]
            }
            return out + [String(rest)]
        }
        static func fill(_ t: String, _ a: [String]) -> String {
            let p = t.components(separatedBy: "%@")
            return p.enumerated().reduce("") { $0 + $1.element + ($1.offset < a.count ? a[$1.offset] : "") }.replacingOccurrences(of: "%%", with: "%")
        }
    }

    /// Default names HongMix gives an input of this kind, in Korean (key = the en.json key). A name still equal to
    /// one of them — in any language, optionally with a short " 2" number — was left as HongMix named it, so it
    /// follows the HongMix language (3.0.1: "기본 하단 자막" stayed after switching to English). Only the kind's own
    /// defaults count, so a video the operator called "Clock" keeps its name.
    static func defaultNameKeys(kind: InputKind, template: TitleTemplate?) -> [String] {
        var keys = [kind.labelKey]
        if kind == .title { keys += [template?.labelKey, "실시간 자막"].compactMap { $0 } }
        if kind == .color { keys += ["A/V 싱크 측정", "테스트 신호"] }
        return keys.filter { k in k.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }
    }

    /// `name` in the current language when it is an untouched default name of that input; nil otherwise.
    static func localizedDefaultName(_ name: String, kind: InputKind, template: TitleTemplate?) -> String? {
        var base = name, suffix = ""
        if let r = name.range(of: #" [0-9]{1,2}$"#, options: .regularExpression) {
            base = String(name[..<r.lowerBound]); suffix = String(name[r])
        }
        for k in defaultNameKeys(kind: kind, template: template) {
            guard english[k] != nil else { continue }
            if allCases.contains(where: { $0.text(k) == base }) {
                let want = L(k) + suffix
                return want == name ? nil : want
            }
        }
        return nil
    }

    /// The caption label left at its default ("AI 자막" / "AI Captions") follows the HongMix language.
    static func captionLabel(_ s: String) -> String {
        s == "AI Captions" || allCases.contains { $0.text("AI 자막") == s } ? L("AI 자막") : s
    }
}

/// Localised string (key = the Korean source text).
func L(_ s: String) -> String {
    guard AppLanguage.current != .ko else { return s }
    if let e = AppLanguage.current.table[s] { return e }
    return LocalizedTemplates.match(s) ?? s
}

/// Status text formatted in C ("연결 실패: Connection refused") has no exact key: match it against the
/// "%@" templates in en.json and fill the template of the language with the same parts. Results are cached.
private enum LocalizedTemplates {
    private static let lock = NSLock()
    private static var cache: [String: String?] = [:], cached = AppLanguage.ko
    private static let templates: [(NSRegularExpression, String)] = AppLanguage.english.keys.compactMap { k in
        guard k.contains("%@"), !k.hasPrefix("%@") || k.count > 2 else { return nil }
        let parts = k.components(separatedBy: "%@").map { NSRegularExpression.escapedPattern(for: $0) }
        guard let re = try? NSRegularExpression(pattern: "^" + parts.joined(separator: "(.*?)") + "$",
                                                options: [.dotMatchesLineSeparators]) else { return nil }
        return (re, k)
    }.sorted { $0.0.pattern.count > $1.0.pattern.count }   // most specific template first

    static func match(_ s: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        let language = AppLanguage.current, table = language.table
        if cached != language { cache.removeAll(); cached = language }
        if let c = cache[s] { return c }
        var out: String?
        let ns = s as NSString
        for (re, key) in templates {
            guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { continue }
            var args = (1..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }
            args = args.map { table[$0] ?? $0 }   // a translatable part (e.g. a nested status)
            var t = "", it = args.makeIterator(), rest = Substring(table[key] ?? key)
            while let r = rest.range(of: "%@") { t += rest[..<r.lowerBound] + (it.next() ?? ""); rest = rest[r.upperBound...] }
            out = t + rest
            break
        }
        if cache.count > 2000 { cache.removeAll() }
        cache[s] = out
        return out
    }
}

/// Localised template with `%@` placeholders filled in order, or `%2$@` = the second one (`%%` = literal percent).
func Lf(_ template: String, _ args: String...) -> String {
    let t = L(template)
    var out = ""
    var it = args.makeIterator()
    var chars = Array(t)
    var i = 0
    while i < chars.count {
        if chars[i] == "%", i + 1 < chars.count {
            if chars[i + 1] == "@" { out += it.next() ?? ""; i += 2; continue }
            if chars[i + 1] == "%" { out += "%"; i += 2; continue }
            if i + 3 < chars.count, let n = chars[i + 1].wholeNumberValue, args.indices.contains(n - 1), chars[i + 2] == "$", chars[i + 3] == "@" {
                out += args[n - 1]; i += 4; continue
            }
        }
        out.append(chars[i]); i += 1
    }
    chars.removeAll()
    return out
}


extension Notification.Name { static let hongMixLanguageChanged = Notification.Name("HongMixLanguageChanged") }

extension Date {
    /// The time as this Mac shows it (12 or 24 hours), with AM/PM in the app's language: macOS alone writes "오전" on a Korean Mac in the English app.
    var appTime: String { appTime(in: nil) }
    func appTime(in zone: TimeZone?) -> String {
        let mac = Locale.autoupdatingCurrent; var c = Locale.Components(locale: mac); c.hourCycle = mac.hourCycle
        c.languageComponents = Locale.Language.Components(identifier: AppLanguage.current.rawValue)
        var f = Date.FormatStyle(date: .omitted, time: .standard, locale: Locale(components: c))
        if let zone { f.timeZone = zone }
        return formatted(f)
    }
}
