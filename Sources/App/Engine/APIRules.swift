import Foundation

/// Who may do what over the control API. Free of app types so tests/apirules checks it on its own.
///  - mode "links": other devices reach only the key-protected links (Talent Cue, Video Cue, Audio Mixer) and
///    the view-only tally; the full API (functions, XML, web remote, TCP 8099) stays on this Mac.
enum APIRules {
    static func isLoopback(_ h: String) -> Bool { h == "127.0.0.1" || h == "::1" || h.hasPrefix("127.") }

    /// Full API (functions, state, web remote) for a peer.
    static func fullAccess(peer: String, mode: String) -> Bool { isLoopback(peer) || mode == "lan" }

    /// TCP 8099 has no password exchange: once a password is set, other devices need to be on the IP list.
    static func tcpAllowed(peer: String, mode: String, password: String, allowed: [String]) -> Bool {
        if isLoopback(peer) { return true }
        return mode == "lan" && (password.isEmpty || allowed.contains(peer))
    }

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

    /// 2.9.4: a line of an HTTP request (request line or header) arriving on the TCP API port.
    static func looksLikeHTTP(_ line: String) -> Bool {
        let first = line.prefix { $0 != " " }
        let methods: Set<String> = ["GET", "POST", "PUT", "HEAD", "OPTIONS", "DELETE", "PATCH", "CONNECT", "TRACE"]
        if methods.contains(first.uppercased()), line.range(of: " HTTP/", options: .caseInsensitive) != nil { return true }
        // "Host: …", "Origin: …", "Content-Type: …": a header name followed by ": " (no TCP command looks like that)
        if first.count > 1, first.hasSuffix(":"), first.dropLast().allSatisfy({ $0.isLetter || $0 == "-" }) { return true }
        return false
    }

    /// The password from an "Authorization: Basic …" header (any user name).
    static func basicPassword(_ header: String?) -> String? {
        guard let a = header, a.lowercased().hasPrefix("basic "), let d = Data(base64Encoded: String(a.dropFirst(6))),
              let s = String(data: d, encoding: .utf8), let colon = s.firstIndex(of: ":") else { return nil }
        return String(s[s.index(after: colon)...])
    }

    static func safeHostHeader(_ host: String) -> Bool {
        var h = host.lowercased()
        if h.hasPrefix("[") { return h.contains("]") }                      // [IPv6]:port
        if let c = h.lastIndex(of: ":") { h = String(h[..<c]) }
        if h == "localhost" || h.hasSuffix(".local") { return true }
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
