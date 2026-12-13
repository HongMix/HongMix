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
}
