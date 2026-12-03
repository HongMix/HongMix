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
    static func safeHostHeader(_ host: String) -> Bool {
        var h = host.lowercased()
        if h.hasPrefix("[") { return h.contains("]") }                      // [IPv6]:port
        if let c = h.lastIndex(of: ":") { h = String(h[..<c]) }
        if h == "localhost" || h.hasSuffix(".local") { return true }
        let parts = h.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }
}
