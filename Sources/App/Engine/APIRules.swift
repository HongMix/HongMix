import Foundation

/// The one parser for whole numbers that come from outside (API, link pages, web remote): nil when the text is not
/// a whole number or is outside ±1,000,000,000, so sums and conversions made with the result can't overflow.
func apiInt<S: StringProtocol>(_ s: S) -> Int? {
    guard let n = Int(s), n >= -1_000_000_000, n <= 1_000_000_000 else { return nil }
    return n
}

/// The same for decimal numbers: finite and within ±1,000,000,000 (no NaN, no infinity), else nil.
func apiDouble<S: StringProtocol>(_ s: S) -> Double? {
    guard let d = Double(s), d.isFinite, abs(d) <= 1_000_000_000 else { return nil }
    return d
}

/// A stored or measured number as a whole number: NaN → 0, too large → the limit (±10^15). Int(_:) stops the app there.
func safeInt(_ d: Double) -> Int { d.isNaN ? 0 : Int(max(-1e15, min(1e15, d))) }

/// Who may do what over the control API. Free of app types so tests/apirules checks it on its own.
///  - mode "links": other devices reach only the key-protected links (Talent Cue, Video Cue, Audio Mixer) and
///    the view-only tally; the full API (functions, XML, web remote, TCP 8099) stays on this Mac.
enum APIRules {
    static func isLoopback(_ h: String) -> Bool { h == "127.0.0.1" || h == "::1" || h.hasPrefix("127.") }

    /// 3.0.2: HTTP from this Mac has this Mac's rights (test functions, files anywhere) only with the header
    /// `X-HongMix-Local: 1`; without it the rules for another device apply. Never for a browser request (Origin, fetch metadata,
    /// browser User-Agent), and the web-page option's preflight does not list this header.
    static let localHeader = "x-hongmix-local"
    static func localRights(peer: String, headers h: [String: String]) -> Bool {
        isLoopback(peer) && h[localHeader] == "1" && h["origin"] == nil && h["referer"] == nil
            && h["sec-fetch-site"] == nil && !isBrowser(h["user-agent"])
    }

    /// A web browser by its engine name. "Mozilla" alone is not enough: PowerShell and WinHTTP scripts say it too.
    static func isBrowser(_ userAgent: String?) -> Bool {
        guard let u = userAgent, u.contains("Mozilla/") else { return false }
        return ["AppleWebKit", "Gecko/", "Trident/", "MSIE "].contains { u.contains($0) }
    }

    /// 3.0.2: a browser's API command (/api/?Function=…) has to show that it comes from HongMix's own page: fetch
    /// metadata (already checked by the caller), the web remote's client header, or a Referer / Origin of this very
    /// address. Browsers leave fetch metadata out on plain http addresses. Everything that is not a browser passes.
    static func browserCommandAllowed(_ h: [String: String], hasClientToken: Bool) -> Bool {
        guard isBrowser(h["user-agent"]), h["sec-fetch-site"] == nil else { return true }
        if hasClientToken { return true }
        guard let host = h["host"]?.lowercased(), !host.isEmpty else { return false }
        if let o = h["origin"]?.lowercased(), o == "http://" + host { return true }
        if let r = h["referer"]?.lowercased(), r == "http://" + host || r.hasPrefix("http://" + host + "/") { return true }
        return false
    }

    /// An address text as typed: no line breaks or other control characters.
    static func plainText(_ s: String) -> Bool {
        !s.unicodeScalars.contains { $0.value < 0x20 || ($0.value >= 0x7F && $0.value < 0xA0) || $0.value == 0x2028 || $0.value == 0x2029 }
    }

    /// Host of a server address in lower case ("rtmp://a.example/live" → "a.example"); nil when it can't be read.
    static func serverHost(_ s: String) -> String? {
        guard let h = URLComponents(string: s.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased(), !h.isEmpty else { return nil }
        return h
    }

    /// Full API (functions, state, web remote) for a peer.
    static func fullAccess(peer: String, mode: String) -> Bool { isLoopback(peer) || mode == "lan" }

    /// TCP 8099 has no password exchange: once a password is set, other devices need to be on the IP list.
    static func tcpAllowed(peer: String, mode: String, password: String, allowed: [String]) -> Bool {
        if isLoopback(peer) { return true }
        return mode == "lan" && (password.isEmpty || allowed.contains(peer))
    }

    /// after 3.0.2: the mode the "turn on" button next to a link sets. Remote control never used before: only the links open
    /// ("links"). Used before (or a mode was chosen): nothing changes, so a Companion that already works keeps working.
    static func modeForLinkButton(stored: String?, usedBefore: Bool) -> String? {
        if stored == "off" { return "links" }
        return stored == nil && !usedBefore ? "links" : nil
    }

    /// after 3.0.2: with a password set, TCP 8099 opens only for this Mac and the listed devices, unless the option was
    /// switched off, or TCP asks for the password itself (sign-in option).
    static func tcpNeedsList(option: Bool?, authRequired: Bool) -> Bool { option ?? !authRequired }

    /// after 3.0.2, once per Mac: a setup made with an earlier version (password set, option never touched) stays open as it
    /// was, so nothing is cut off by an update. Settings keeps showing its warning. True = store the option as off.
    static func keepTCPOpen(seen: Bool, password: String, option: Bool?) -> Bool { !seen && !password.isEmpty && option == nil }

    /// A browser request must name this Mac by IP address, localhost or a .local (Bonjour) name. Any other
    /// host name in a browser request is a DNS-rebinding page that only looks same-origin.
    /// Web pages (Settings › Network › "Web pages may connect"): a page from another site, in a browser on this
    /// Mac, may use the API with the password — like obs-websocket's key. Never from another device, never
    /// without a password, never with a foreign Host header (DNS rebinding).
    static func webPageAllowed(option: Bool, password: String, peer: String, origin: String?, host: String?) -> Bool {
        guard option, !password.isEmpty, isLoopback(peer), let origin, !origin.isEmpty, let host, safeHostHeader(host) else { return false }
        let o = origin.replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: "https://", with: "")
        return o != host                                   // same origin = the built-in pages, handled as before
    }

    /// Password guessing by a web page: after 5 wrong passwords within a minute, web pages wait a minute.
    struct WebPageGuard {
        private var failures: [Double] = []
        private var blockedUntil = 0.0
        func blocked(now: Double) -> Bool { now < blockedUntil }
        mutating func failed(now: Double) {
            failures = failures.filter { now - $0 < 60 } + [now]
            if failures.count >= 5 { blockedUntil = now + 60; failures = [] }
        }
        mutating func succeeded() { failures = [] }
    }

    /// after 3.0.2: wrong passwords from the network. Each device: 5 in a minute, then it waits a minute. All devices
    /// together: `total` in a minute, then only devices that were right before may try (somebody with many addresses
    /// can't keep guessing, and can't lock out the operator's own Companion or tablet either).
    struct GuessGuard {
        static let total = 60
        private var devices: [String: WebPageGuard] = [:]
        private var all: [Double] = []
        private var good: Set<String> = []
        /// `known`: a device the operator listed (Settings › Network): the limit of all devices together is not for it.
        func blocked(peer: String, now: Double, known: Bool = false) -> Bool {
            if devices[peer]?.blocked(now: now) == true { return true }
            return !known && !good.contains(peer) && !APIRules.isLoopback(peer) && all.reduce(0) { $0 + (now - $1 < 60 ? 1 : 0) } >= Self.total
        }
        mutating func failed(peer: String, now: Double) {
            if devices.count > 256 { devices = devices.filter { $0.value.blocked(now: now) } }
            devices[peer, default: WebPageGuard()].failed(now: now)
            all = all.filter { now - $0 < 60 } + [now]
        }
        mutating func succeeded(peer: String) {
            devices[peer]?.succeeded()
            if !good.contains(peer) {
                if good.count >= 256 { good.removeAll() }
                good.insert(peer)
            }
        }
    }

    /// after 3.0.2: one open TCP 8099 connection, for `tcpSeat`. `heard`: when its last line came (nil = it never sent one).
    /// `listens`: it subscribed (a tally light or a button panel that only waits): never replaced. `signedIn`: may run commands.
    struct TCPPlace { var peer: String; var since: Double; var heard: Double?; var listens = false; var signedIn = true }
    enum TCPSeat: Equatable { case free, replace(Int), refuse }
    static let tcpPlaces = 32, tcpPerDevice = 16, tcpThisMac = 16, tcpKeptForThisMac = 4
    /// after 3.0.2: who gets one of the 32 places, the last 4 of them only this Mac. A device over its own share replaces its
    /// own quietest connection that does not listen and was silent for 10 s. When all are taken, one that has not signed in makes room at once, then
    /// one that never sent anything in 10 s. (Connections a dropped Wi-Fi left behind end by TCP keepalive.)
    static func tcpSeat(_ open: [TCPPlace], peer: String, now: Double) -> TCPSeat {
        func quietest(_ l: [Int]) -> Int? {
            l.min { a, b in
                let x = open[a], y = open[b]
                if (x.heard == nil) != (y.heard == nil) { return x.heard == nil }
                return (x.heard ?? x.since) < (y.heard ?? y.since)
            }
        }
        let own = open.indices.filter { open[$0].peer == peer }
        let mac = isLoopback(peer)
        if own.count >= (mac ? tcpThisMac : tcpPerDevice) { return quietest(own.filter { !open[$0].listens && now - (open[$0].heard ?? open[$0].since) >= 10 }).map { .replace($0) } ?? .refuse }
        if open.count < (mac ? tcpPlaces : tcpPlaces - tcpKeptForThisMac) { return .free }
        let stranger = open.indices.filter { !open[$0].signedIn && !isLoopback(open[$0].peer) }
        if let i = quietest(stranger) { return .replace(i) }
        return quietest(open.indices.filter { open[$0].heard == nil && !open[$0].listens && now - open[$0].since >= 10 }).map { .replace($0) } ?? .refuse
    }

    /// after 3.0.2: live pictures, push updates and state sockets one other device may keep open (each kind; 16 or 32 in all).
    static let livePerDevice = 8
    static func liveAllowed(peer: String, open peers: [String]) -> Bool {
        isLoopback(peer) || peers.reduce(0) { $0 + ($1 == peer ? 1 : 0) } < livePerDevice
    }

    /// 2.9.4: a line of an HTTP request (request line or header) arriving on the TCP API port.
    /// 3.0.2: also RTSP, and a request line without its version (it can arrive split). No TCP command has these names.
    static func looksLikeHTTP(_ line: String) -> Bool {
        let first = line.prefix { $0 != " " && $0 != "\t" }
        let methods: Set<String> = ["GET", "POST", "PUT", "HEAD", "OPTIONS", "DELETE", "PATCH", "CONNECT", "TRACE",
                                    "DESCRIBE", "ANNOUNCE", "SETUP", "TEARDOWN", "GET_PARAMETER", "SET_PARAMETER"]
        if methods.contains(first.uppercased()) { return true }
        if line.range(of: " RTSP/", options: .caseInsensitive) != nil, !first.uppercased().hasPrefix("FUNCTION") { return true }
        // "Host: …", "Origin: …", "Content-Type: …": a header name followed by ": " (no TCP command looks like that)
        if first.count > 1, first.hasSuffix(":"), first.dropLast().allSatisfy({ $0.isLetter || $0 == "-" }) { return true }
        return false
    }

    /// 3.0.2: a TCP line with control bytes (other than tab, CR and a stray NUL) is another protocol, not a command.
    static func isBinaryLine(_ d: Data) -> Bool {
        d.contains { $0 < 0x20 && $0 != 0x09 && $0 != 0x0D && $0 != 0x00 }
    }

    /// 3.0.2: how many requests may be open at once, in all and per device. A web remote opens up to 6, Companion 1–4,
    /// a polling tally 1. This Mac gets more: several tools share its one address.
    struct ConnectionSlots {
        static let total = 128, perDevice = 32, thisMac = 64
        private var owner: [ObjectIdentifier: String] = [:]
        private var count: [String: Int] = [:]
        mutating func take(_ id: ObjectIdentifier, peer: String) -> Bool {
            let n = count[peer] ?? 0
            guard owner.count < Self.total, n < (APIRules.isLoopback(peer) ? Self.thisMac : Self.perDevice) else { return false }
            owner[id] = peer
            count[peer] = n + 1
            return true
        }
        mutating func release(_ id: ObjectIdentifier) {
            guard let peer = owner.removeValue(forKey: id), let n = count[peer] else { return }
            count[peer] = n > 1 ? n - 1 : nil
        }
    }

    /// A refusal because of who asked, not because of the argument.
    static func isDeviceRefusal(_ err: String) -> Bool { err == "Only from this Mac" || err.hasPrefix("From another device") }

    /// The password from an "Authorization: Basic …" header (any user name).
    static func basicPassword(_ header: String?) -> String? {
        guard let a = header, a.lowercased().hasPrefix("basic "), let d = Data(base64Encoded: String(a.dropFirst(6))),
              let s = String(data: d, encoding: .utf8), let colon = s.firstIndex(of: ":") else { return nil }
        return String(s[s.index(after: colon)...])
    }

    /// How old a shared state document may be. What a command starts (an output, a fade) can show a moment later: for that long
    /// reads are not answered from before it.
    static func stateMaxAge(sinceCommand s: Double) -> Double { s < 0.3 ? 0.03 : 0.1 }

    static func safeHostHeader(_ host: String) -> Bool {
        var h = host.lowercased()
        if h.hasPrefix("[") { return h.contains("]") }                      // [IPv6]:port
        if let c = h.lastIndex(of: ":") { h = String(h[..<c]) }
        if h == "localhost" || h.hasSuffix(".local") { return true }
        if h == "0.0.0.0" { return false }                                  // reaches this Mac, but names no address: only a trick uses it
        let parts = h.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }

    // MARK: TCP 8099 sign-in (2.9.4): "AUTH <password or token>" and scoped tokens

    /// What a TCP connection may do. `switch`: switching, transitions, overlays, audio levels, rundown next —
    /// no files, settings, outputs start/stop or test hooks. `full`: everything (as before).
    enum TCPScope: String { case `switch`, full }

    /// A token from Settings › Network (defaults `apiTCPTokens`: [{name, token, scope}]).
    struct TCPToken: Equatable { var name: String; var token: String; var scope: TCPScope }

    /// Shorter stored tokens are ignored (a typed "1234" must not open the switcher).
    static let tcpTokenMinLength = 16

    /// The stored token list; an unknown scope counts as `switch` (the smaller right).
    static func tcpTokens(from plist: Any?) -> [TCPToken] {
        guard let list = plist as? [[String: Any]] else { return [] }
        return list.compactMap { d in
            guard let t = (d["token"] as? String)?.trimmingCharacters(in: .whitespaces), t.count >= tcpTokenMinLength else { return nil }
            let scope = TCPScope(rawValue: ((d["scope"] as? String) ?? "").lowercased()) ?? .switch
            return TCPToken(name: (d["name"] as? String) ?? "", token: t, scope: scope)
        }
    }
    static func plist(_ tokens: [TCPToken]) -> [[String: String]] {
        tokens.map { ["name": $0.name, "token": $0.token, "scope": $0.scope.rawValue] }
    }

    /// A new random token: 32 letters/digits (about 190 bits) from the system's secure generator.
    static func newTCPToken(length: Int = 32) -> String {
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        var rng = SystemRandomNumberGenerator()
        return String((0..<max(length, 24)).map { _ in chars[Int.random(in: 0..<chars.count, using: &rng)] })
    }

    /// Constant-time compare: the time taken doesn't tell how much of a guess was right.
    static func secretMatches(_ a: String, _ b: String) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        let x = Array(a.utf8), y = Array(b.utf8)
        var diff = x.count ^ y.count
        for i in 0..<max(x.count, y.count) { diff |= Int((i < x.count ? x[i] : 0) ^ (i < y.count ? y[i] : 0)) }
        return diff == 0
    }

    /// TCP needs "AUTH …" first only with the option on and something to check (a password or a token).
    /// Option off (default) = as before: no sign-in, full rights; a client may still AUTH with a token to narrow itself.
    static func tcpAuthRequired(option: Bool, password: String, tokens: [TCPToken]) -> Bool {
        option && (!password.isEmpty || !tokens.isEmpty)
    }

    /// The scope a secret opens: the API password = full, a token = its scope, anything else = nil.
    static func tcpScope(forSecret secret: String, password: String, tokens: [TCPToken]) -> TCPScope? {
        var found: TCPScope?
        if secretMatches(secret, password) { found = .full }
        for t in tokens where found == nil && secretMatches(secret, t.token) { found = t.scope }
        return found
    }

    /// One TCP connection's sign-in state. Every line goes through `next`; the server does what it says.
    struct TCPAuthSession {
        enum Step: Equatable {
            case authOK                  // reply "AUTH OK"
            case authFailed(String)      // reply "AUTH ER <why>" and close
            case refused(String)         // reply "<CMD> ER <why>" and close (a command before AUTH)
            case run(TCPScope)           // run the command with this scope
        }
        private(set) var scope: TCPScope?           // nil = not signed in yet
        private(set) var signedIn = false           // sent a right AUTH
        private var secret = ""                     // kept only to notice a removed token (never logged)
        init(required: Bool) { scope = required ? nil : .full }

        /// The password / token this connection signed in with no longer opens the same scope.
        func secretGone(password: String, tokens: [TCPToken]) -> Bool {
            signedIn && APIRules.tcpScope(forSecret: secret, password: password, tokens: tokens) != scope
        }

        mutating func next(command: String, argument: String, password: String, tokens: [TCPToken],
                           guard g: inout WebPageGuard, now: Double) -> Step {
            if command.uppercased() == "AUTH" {
                if g.blocked(now: now) { return .authFailed("Too many wrong passwords, wait a minute") }
                guard let s = APIRules.tcpScope(forSecret: argument, password: password, tokens: tokens) else {
                    g.failed(now: now)
                    return .authFailed("Wrong password")
                }
                g.succeeded()
                scope = s
                signedIn = true
                secret = argument
                return .authOK
            }
            guard let s = scope else { return .refused("Send AUTH <password> first") }
            return .run(s)
        }
    }

    /// Per-function scope table (the one place): functions a `switch` token may run. Everything else needs `full`.
    static let tcpSwitchFunctions: Set<String> = [
        // switching / transitions (by effect name: TransitionType labels)
        "cut", "cutdirect", "activeinput", "previewinput", "previewinputnext", "previewinputprevious", "quickplay",
        "fadetoblack", "ftb", "setfader",
        "fade", "merge", "wipe", "slide", "fly", "crosszoom", "zoom",
        // overlays
        "overlayinputalloff",
        // audio levels and mute
        "setvolume", "setvolumefade", "setbalance", "audio", "audioon", "audiooff",
        "setmastervolume", "setheadphonesvolume", "masteraudio", "masteraudioon", "masteraudiooff",
        // rundown
        "rundownnext", "rundownprevious",
    ]

    /// The scope a function needs; unknown functions need `full`.
    static func tcpRequiredScope(_ function: String) -> TCPScope {
        let fn = function.trimmingCharacters(in: .whitespaces).lowercased()
        if tcpSwitchFunctions.contains(fn) { return .switch }
        func digitSuffix(_ prefix: String) -> Bool {         // Transition1…4, Stinger1…4
            guard fn.hasPrefix(prefix) else { return false }
            let r = fn.dropFirst(prefix.count)
            return r.count == 1 && ("1"..."4").contains(String(r))
        }
        if digitSuffix("transition") || digitSuffix("stinger") { return .switch }
        if fn.hasPrefix("overlayinput") {                    // OverlayInput1…4[In|Out|Off|Last|Zoom]
            let r = fn.dropFirst("overlayinput".count)
            if let c = r.first, ("1"..."4").contains(String(c)), ["", "in", "out", "off", "last", "zoom"].contains(String(r.dropFirst())) {
                return .switch
            }
        }
        if fn.hasPrefix("setbus"), fn.hasSuffix("volume"), (1...2).contains(fn.count - 12) { return .switch }   // SetBusAVolume
        if fn.hasPrefix("bus"), fn.count > 3, ["audio", "audioon", "audiooff"].contains(String(fn.dropFirst(4))),
           fn.dropFirst(3).first?.isLetter == true { return .switch }                                            // BusAAudioOn
        return .full
    }

    static func tcpScopePermits(_ have: TCPScope, function: String) -> Bool {
        have == .full || tcpRequiredScope(function) == .switch
    }

    // MARK: 2.9.5 state WebSocket (ws://…:8088/api/ws)

    enum WebSocketDecision: Equatable { case accept, notUpgrade, forbidden, unauthorized }

    /// The upgrade request, after the HTTP server's own checks (addresses, cross-site, DNS rebinding): the same
    /// rules as /api — full access (not "links only"), and the HTTP password (Basic or X-HongMix-Key) when one is set.
    static func webSocket(_ h: [String: String], fullAccess: Bool, password: String) -> WebSocketDecision {
        guard fullAccess else { return .forbidden }
        guard (h["upgrade"] ?? "").lowercased() == "websocket", (h["connection"] ?? "").lowercased().contains("upgrade"),
              let key = h["sec-websocket-key"], !key.isEmpty, h["sec-websocket-version"] == "13" else { return .notUpgrade }
        if !password.isEmpty {
            let given = basicPassword(h["authorization"]) ?? h["x-hongmix-key"]
            guard let given, sameSecret(given, password) else { return .unauthorized }
        }
        return .accept
    }

    /// Constant time (the time taken doesn't tell how much of a guess was right).
    static func sameSecret(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var d = x.count ^ y.count
        for i in 0..<max(x.count, y.count) { d |= Int((i < x.count ? x[i] : 0) ^ (i < y.count ? y[i] : 0)) }
        return d == 0 && !b.isEmpty
    }

    // MARK: HTTP status of a refused function (2.9.6)
    /// A function call that HongMix refused is not a server fault: 400 = bad or missing argument (or unknown
    /// function), 403 = not allowed from this device, 409 = the state doesn't allow it now (no SRT output, window
    /// not open, nothing to export…). 500 only for a real fault (can't write, internal error). The body keeps the
    /// reason as before. Companion and scripts read `!ok` + the body, so only the number changes.
    static func functionErrorStatus(_ err: String) -> String {
        let e = err.trimmingCharacters(in: .whitespacesAndNewlines)
        let l = e.lowercased()
        let fault = ["internal", "can't write", "cannot write", "couldn't write", "out of memory", "engine unavailable"]
        if fault.contains(where: { l.contains($0) }) { return "500 Internal Server Error" }
        let forbidden = ["only from this mac", "from another device", "not allowed"]
        if forbidden.contains(where: { l.contains($0) }) { return "403 Forbidden" }
        let badPrefixes = ["value", "input=", "input,", "input /", "input +", "input = ", "row:", "target:", "plugin:",
                           "parameters:", "browser=", "gap ", "frame rate", "height ", "colour as", "color as", "unknown",
                           "unsupported", "bad ", "stinger 1", "overlays 1", "list input", "keycode", "function not found",
                           "not supported", "box outside", "input is not", "input is never"]
        let badWords = ["required", "not found", "out of range", "doesn't exist", "can't be its own", "no message ",
                        "no video cue player", "invalid", "missing", "expected", "must be"]
        if badPrefixes.contains(where: { l.hasPrefix($0) }) || badWords.contains(where: { l.contains($0) }) {
            return "400 Bad Request"
        }
        return "409 Conflict"
    }
}
