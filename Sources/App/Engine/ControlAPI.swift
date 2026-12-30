import Foundation
import Network
import Combine
import CoreImage
import CoreVideo
import os

// MARK: - Access control (Settings › Network › Remote control)

/// Who may use the HTTP (8088) / TCP (8099) control API.
///  - enabled (Settings › Network › Remote control): off = both ports stay closed. Off by default from
///    2.1.3 — turned on only by those who use Companion / Stream Deck / the web remote.
///  - mode "lan" (like vMix): any device on the network, optionally only the listed IPs
///  - mode "links": other devices only reach the key-protected links and the tally (APIRules)
///  - mode "local": only this Mac  ·  mode "off" (older versions): nobody
///  - HTTP password (optional): HTTP Basic auth, any user name (like vMix's Web Controller password);
///    TCP 8099 then only from this Mac or the listed IPs
enum APIAccess {
    static let modeKey = "apiAccessMode", passwordKey = "apiPassword", allowKey = "apiAllowedIPs"
    static let enabledKey = "apiEnabled"
    /// Not set yet: on only if an earlier version's mode was chosen on purpose (lan/local), else off.
    static var enabled: Bool {
        let d = UserDefaults.standard
        if d.object(forKey: enabledKey) != nil { return d.bool(forKey: enabledKey) }
        if let m = d.string(forKey: modeKey) { return m != "off" }
        return false
    }
    static var mode: String { UserDefaults.standard.string(forKey: modeKey) ?? "lan" }
    /// Option (off): a web page in a browser on this Mac may use the API with the password (APIRules.webPageAllowed).
    static let webPagesKey = "apiWebPages"
    static var webPages: Bool { UserDefaults.standard.bool(forKey: webPagesKey) }
    /// 3.0.2 option (off): commands typed into a browser's address bar, bookmarks and plain links run too
    /// (as before 3.0.2). Off = a browser sends commands only from HongMix's own pages (APIRules.browserCommandAllowed).
    static let typedCommandsKey = "apiBrowserTypedCommands"
    static var typedCommands: Bool { UserDefaults.standard.bool(forKey: typedCommandsKey) }
    static var password: String { UserDefaults.standard.string(forKey: passwordKey) ?? "" }
    static var allowed: [String] {
        (UserDefaults.standard.string(forKey: allowKey) ?? "").split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func host(of conn: NWConnection) -> String? {
        if case let .hostPort(h, _) = conn.endpoint {
            var s = "\(h)"
            if let pct = s.firstIndex(of: "%") { s = String(s[..<pct]) }       // fe80::1%en0
            if s.hasPrefix("::ffff:") { s = String(s.dropFirst(7)) }          // IPv4-mapped
            return s
        }
        return nil
    }

    static func isLoopback(_ h: String) -> Bool { APIRules.isLoopback(h) }

    /// The remote-link buttons (Talent Cue, Video Cue, Audio Mixer, Teleprompter): turn remote control on. after 3.0.2: used
    /// for the first time, only the links open ("links"); a mode that was in use stays (APIRules.modeForLinkButton).
    static func enableForLinks() {
        let d = UserDefaults.standard
        if let m = linkButtonMode { d.set(m, forKey: modeKey) }
        d.set(true, forKey: enabledKey)
    }
    private static var linkButtonMode: String? {
        let d = UserDefaults.standard
        return APIRules.modeForLinkButton(stored: d.string(forKey: modeKey), usedBefore: d.object(forKey: enabledKey) != nil)
    }
    /// What that button is about to open (said under it): only the links, or everything as set before.
    static var linkButtonOpensLinksOnly: Bool { (linkButtonMode ?? mode) == "links" }

    /// With a password set, TCP 8099 only from this Mac and the listed IPs. after 3.0.2: on unless switched off; a setup
    /// from an earlier version stays as it was (keepEarlierTCP). Off = TCP follows the mode / IP list only.
    static let tcpNeedsListKey = "apiTCPPasswordRule"
    static var tcpNeedsList: Bool {
        APIRules.tcpNeedsList(option: UserDefaults.standard.object(forKey: tcpNeedsListKey) as? Bool, authRequired: tcpAuthRequired)
    }
    private static let tcpRuleSeenKey = "apiTCPRuleSeen"
    /// Before the servers start: APIRules.keepTCPOpen.
    static func keepEarlierTCP() {
        let d = UserDefaults.standard
        let seen = d.bool(forKey: tcpRuleSeenKey)
        if APIRules.keepTCPOpen(seen: seen, password: password, option: d.object(forKey: tcpNeedsListKey) as? Bool) {
            d.set(false, forKey: tcpNeedsListKey)
        }
        if !seen { d.set(true, forKey: tcpRuleSeenKey) }
    }

    static func fullAccess(_ conn: NWConnection) -> Bool {
        guard let h = host(of: conn) else { return false }
        return APIRules.fullAccess(peer: h, mode: mode)
    }

    static func tcpPermits(_ conn: NWConnection) -> Bool {
        guard permits(conn), let h = host(of: conn) else { return false }
        guard tcpNeedsList else { return APIRules.fullAccess(peer: h, mode: mode) }
        return APIRules.tcpAllowed(peer: h, mode: mode, password: password, allowed: allowed + tcpAllowed)
    }

    /// 2.9.4: devices allowed on TCP 8099 only (the "allow the devices connected now" button), so the web
    /// remote's IP list stays as it is.
    static let tcpAllowKey = "apiTCPAllowedIPs"
    /// 2.9.4: "Keep as it is" on the TCP warning (hides the top-bar chip)
    static let tcpWarnKeptKey = "apiTCPWarnKept"
    static var tcpAllowed: [String] {
        (UserDefaults.standard.string(forKey: tcpAllowKey) ?? "").split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    /// 2.9.4: a password is set but TCP 8099 still takes any device on the network without one.
    static var tcpOpenWithPassword: Bool {
        enabled && mode == "lan" && !password.isEmpty && !tcpNeedsList && allowed.isEmpty && !tcpAuthRequired
    }

    /// 2.9.4 option (off): TCP 8099 clients sign in first with "AUTH <password or token>" — also from this Mac
    /// (a web page in a browser here can reach 8099). Off = as before, no sign-in.
    static let tcpRequirePasswordKey = "apiTCPRequirePassword"
    static var tcpRequirePassword: Bool { UserDefaults.standard.bool(forKey: tcpRequirePasswordKey) }
    /// 2.9.4: TCP tokens [{name, token, scope: "switch" | "full"}] (APIRules.TCPToken). Never logged.
    static let tcpTokensKey = "apiTCPTokens"
    static var tcpTokens: [APIRules.TCPToken] {
        get { APIRules.tcpTokens(from: UserDefaults.standard.array(forKey: tcpTokensKey)) }
        set { UserDefaults.standard.set(APIRules.plist(newValue), forKey: tcpTokensKey) }
    }
    /// Makes, stores and returns a new token (for the Settings "Add token" button).
    @discardableResult
    static func addTCPToken(name: String, scope: APIRules.TCPScope) -> APIRules.TCPToken {
        let t = APIRules.TCPToken(name: name, token: APIRules.newTCPToken(), scope: scope)
        tcpTokens = tcpTokens + [t]
        return t
    }
    static func removeTCPToken(_ token: String) { tcpTokens = tcpTokens.filter { $0.token != token } }
    static var tcpAuthRequired: Bool {
        APIRules.tcpAuthRequired(option: tcpRequirePassword, password: password, tokens: tcpTokens)
    }

    /// Paths that check their own link key, plus the view-only tally.
    static func isLinkPath(_ p: String) -> Bool {
        WebRemote.isPublic(p) || TalentRemote.isTalentPath(p) || VideoCueRemote.isPath(p) || AudioMixerRemote.isPath(p)
            || VideoCueInbox.isPath(p)
            || PrompterRemote.isPath(p)
    }

    /// true = this connection may talk to the API.
    static func permits(_ conn: NWConnection) -> Bool {
        guard enabled, let h = host(of: conn) else { return false }
        if isLoopback(h) { return mode != "off" }
        switch mode {
        case "off", "local": return false
        default:
            let list = allowed
            return list.isEmpty || list.contains(h)
        }
    }
}

// MARK: - HTTP (port 8088): /api/?Function=...  and a touch web controller at /

final class HTTPAPIServer {
    weak var engine: SwitcherEngine?
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "HongMix.http")
    private let thumbQueue = DispatchQueue(label: "HongMix.http.thumbs", qos: .utility)   // JPEG work never delays commands
    private var webGuard = APIRules.WebPageGuard()   // queue
    /// 2.9.4: wrong web/HTTP passwords: 5 in a minute → that device waits a minute; after 3.0.2 also all together (queue)
    private var basicGuard = APIRules.GuessGuard()

    /// 3.0.2: open requests per device (queue). A request takes milliseconds; the live picture, push updates and
    /// WebSocket have limits of their own and leave this count when they take their connection over.
    private var slots = APIRules.ConnectionSlots()
    /// 3.0.2: a reply the other side has not taken after this many seconds is dropped.
    static let replyTimeout: Double = 30

    var isRunning: Bool { listener != nil }
    /// Only the Talent Cue paths answer (the Backstage helper) — 2.8.5.
    var talentOnly = false
    /// The satellites' own port: only SatelliteWeb answers, with its own keys (remote control may be off).
    var satellites = false

    func start(port: UInt16) -> Bool {
        // 2.8.10: TCP keepalive + a 15-s drop for unacknowledged data, so a phone that left the Wi-Fi frees its
        // push / picture connection in seconds instead of minutes (short requests never notice)
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        tcp.connectionDropTime = 15
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true      // turning remote control off → on re-binds at once
        guard let p = NWEndpoint.Port(rawValue: port), let l = try? NWListener(using: params, on: p) else { return false }
        l.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
        l.start(queue: queue)
        listener = l
        return true
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    /// Reads until the end of the HTTP headers (requests can arrive in several TCP segments), max 16 KB.
    private func readRequest(_ conn: NWConnection, _ buf: Data, _ done: @escaping (Data?) -> Void) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            var b = buf
            if let d = data { b.append(d) }
            if b.range(of: Data("\r\n\r\n".utf8)) != nil || b.count >= 16384 { done(b); return }
            if isComplete || error != nil || data == nil { done(nil); return }   // never route a cut-off request
            self?.readRequest(conn, b, done)
        }
    }

    private func handle(_ conn: NWConnection) {
        guard satellites || APIAccess.permits(conn) else { conn.cancel(); return }
        let full = APIAccess.fullAccess(conn)
        let peer = APIAccess.host(of: conn) ?? ""
        let slot = ObjectIdentifier(conn)
        guard slots.take(slot, peer: peer) else { conn.cancel(); return }
        conn.stateUpdateHandler = { [weak self] st in      // on `queue`
            switch st {
            case .failed: conn.cancel()
            case .cancelled:
                self?.slots.release(slot)
                conn.stateUpdateHandler = nil
            default: break
            }
        }
        conn.start(queue: queue)
        var got = false
        queue.asyncAfter(deadline: .now() + 10) { if !got { conn.cancel() } }   // never sent a request: close
        readRequest(conn, Data()) { [weak self] data in
            got = true
            // only the headers are text: an upload's body (binary) may follow them in the same read
            let head = data.flatMap { d in d.range(of: Data("\r\n\r\n".utf8)).map { d[..<$0.lowerBound] } ?? d }
            guard let self = self, let data = data, let head, let text = String(data: head, encoding: .utf8) else {
                conn.cancel()
                return
            }
            let lines = text.components(separatedBy: "\r\n")
            let firstLine = lines.first ?? ""
            let parts = firstLine.split(separator: " ")
            let target = parts.count > 1 ? String(parts[1]) : "/"
            var headers: [String: String] = [:]
            for l in lines.dropFirst() {
                guard let i = l.firstIndex(of: ":") else { continue }
                headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
            }
            let local = APIRules.localRights(peer: peer, headers: headers)      // 3.0.2: the header, not the address alone
            let path = target.split(separator: "?", maxSplits: 1).first.map(String.init)?.lowercased() ?? "/"
            if self.satellites {
                SatelliteWeb.answer(conn, path, APIProcessor.parseQuery(HTTPAPIServer.queryPart(target)), headers: headers,
                                    body: data.range(of: Data("\r\n\r\n".utf8)).map { Data(data[$0.upperBound...]) } ?? Data(),
                                    engine: self.engine) { self.reply(conn, $0, $1, $2, extra: "Cache-Control: no-store\r\n") }
                return
            }
            // 2.8.10: push updates (/events?page=remote|tally) are let in exactly like the JSON that page would poll
            let ssePage = path == "/events" ? (APIProcessor.parseQuery(HTTPAPIServer.queryPart(target))["page"] ?? "").lowercased() : ""
            let authPath = path == "/events" ? (WebEvents.jsonPath(ssePage) ?? path) : path
            // Backstage (port 8089) serves the moderator link only: uploads, Video Cue, teleprompter etc. would run on
            // engines that exist only inside the helper — 2.8.5
            if self.talentOnly && !TalentAccess.isTalentPath(authPath) {
                self.reply(conn, "404 Not Found", "text/plain; charset=utf-8", Data("not found".utf8))
                return
            }
            if !full && !APIAccess.isLinkPath(authPath) {
                self.reply(conn, "403 Forbidden", "text/plain; charset=utf-8",
                           Data("only the remote links are open (Settings › Web server)".utf8))
                return
            }
            var cors = ""
            if let origin = headers["origin"], APIRules.webPageAllowed(option: APIAccess.webPages, password: APIAccess.password,
                                                                       peer: peer, origin: origin, host: headers["host"]) {
                // a web page on this Mac with the password (like an obs-websocket key); everything else cross-site stays blocked
                cors = "Access-Control-Allow-Origin: \(origin)\r\nVary: Origin\r\n"
                if parts.first == "OPTIONS" {   // preflight, incl. Chrome's local-network check
                    self.reply(conn, "204 No Content", "text/plain", Data(), extra: cors
                        + "Access-Control-Allow-Methods: GET\r\nAccess-Control-Allow-Headers: X-HongMix-Key\r\n"
                        + "Access-Control-Allow-Private-Network: true\r\nAccess-Control-Max-Age: 600\r\n")
                    return
                }
                let now = ProcessInfo.processInfo.systemUptime
                if self.webGuard.blocked(now: now) {
                    self.reply(conn, "429 Too Many Requests", "text/plain; charset=utf-8", Data("too many wrong passwords, wait a minute".utf8), extra: cors)
                    return
                }
                // the key only from the page's own header: a browser adds cached Basic credentials (from the web remote)
                // to a cross-site fetch by itself, so Authorization here would let any site send commands
                guard let pw = headers["x-hongmix-key"], TalentAccess.keyMatches(pw, token: APIAccess.password) else {
                    self.webGuard.failed(now: now)
                    self.reply(conn, "401 Unauthorized", "text/plain; charset=utf-8", Data("password required".utf8), extra: cors)
                    return
                }
                self.webGuard.succeeded()
            } else {
                let now = ProcessInfo.processInfo.systemUptime
                if self.basicGuard.blocked(peer: peer, now: now, known: APIAccess.allowed.contains(peer)), !APIAccess.password.isEmpty, !APIAccess.isLinkPath(authPath) {
                    self.reply(conn, "429 Too Many Requests", "text/plain; charset=utf-8", Data("too many wrong passwords, wait a minute".utf8))
                    return
                }
                if let deny = HTTPAPIServer.reject(headers, path: authPath) {
                    if deny.0.hasPrefix("401"), headers["authorization"] != nil {     // a password was sent, and it was wrong
                        self.basicGuard.failed(peer: peer, now: now)
                    }
                    self.reply(conn, deny.0, "text/plain; charset=utf-8", Data(deny.1.utf8), extra: deny.2)
                    return
                }
                if !APIAccess.password.isEmpty, headers["authorization"] != nil, !APIAccess.isLinkPath(authPath) {
                    self.basicGuard.succeeded(peer: peer)
                }
                if path == "/api" || path == "/api/", !APIAccess.typedCommands,
                   !(APIProcessor.parseQuery(HTTPAPIServer.queryPart(target))["function"] ?? "").isEmpty,
                   !APIRules.browserCommandAllowed(headers, hasClientToken: RemoteClients.token(headers) != nil) {
                    self.reply(conn, "403 Forbidden", "text/plain; charset=utf-8",
                               Data("a browser can send commands only from the web remote (option: Settings › Web server)".utf8))
                    return
                }
            }
            // 2.8.10: web remote status badge — which other remotes are open / just sent a command (tokens only, in memory)
            if let tok = RemoteClients.token(headers) {
                if path == "/remote/ping" || path == "/remote.json" { RemoteClients.shared.touch(tok) }
                else if path == "/api" || path == "/api/",
                        !(APIProcessor.parseQuery(HTTPAPIServer.queryPart(target))["function"] ?? "").isEmpty {
                    RemoteClients.shared.touch(tok, command: true)
                }
            }
            if path == "/remote/ping" {   // answered here on the HTTP queue: no main thread, also the badge's latency probe
                self.reply(conn, "200 OK", "application/json; charset=utf-8",
                           Data(RemoteClients.shared.status(RemoteClients.token(headers)).utf8), extra: "Cache-Control: no-store\r\n")
                return
            }
            if path == "/api/ping-bg" {   // 2.9.6: answered on the HTTP queue, so a tool can tell "main hung" from "slow"
                let body = (try? JSONSerialization.data(withJSONObject: ["ok": true, "mainHangs": HangWatchdog.snapshot()],
                                                        options: [.sortedKeys])) ?? Data("{}".utf8)
                self.reply(conn, "200 OK", "application/json; charset=utf-8", body, extra: "Cache-Control: no-store\r\n")
                return
            }
            if let size = WebRemote.iconSize(path) {   // 2.8.10: home-screen app icon (public, no state), made once and cached
                self.thumbQueue.async {
                    if let png = WebRemote.icon(size) {
                        self.reply(conn, "200 OK", "image/png", png, extra: "Cache-Control: max-age=86400\r\n")
                    } else {
                        self.reply(conn, "404 Not Found", "text/plain", Data("no icon".utf8))
                    }
                }
                return
            }
            if path == "/videocue/upload" {
                // an editor's file (its own link key): the body goes to disk in pieces, never into memory whole
                guard parts.first == "POST", let end = data.range(of: Data("\r\n\r\n".utf8)) else {
                    self.reply(conn, "405 Method Not Allowed", "text/plain; charset=utf-8", Data("POST a file".utf8)); return
                }
                let q = APIProcessor.parseQuery(HTTPAPIServer.queryPart(target))
                VideoCueInbox.upload(conn, first: Data(data[end.upperBound...]), headers: headers, query: q) { st, msg in
                    self.reply(conn, st, "text/plain; charset=utf-8", Data(msg.utf8))
                }
                return
            }
            if path == "/prompter/edit" {
                // teleprompter control page: a block's new text (the paired session only), as the request body
                guard parts.first == "POST", let end = data.range(of: Data("\r\n\r\n".utf8)) else {
                    self.reply(conn, "405 Method Not Allowed", "text/plain; charset=utf-8", Data("POST the text".utf8)); return
                }
                let q = APIProcessor.parseQuery(HTTPAPIServer.queryPart(target))
                PrompterRemote.edit(conn, first: Data(data[end.upperBound...]), headers: headers, query: q) { st, msg in
                    self.reply(conn, st, "text/plain; charset=utf-8", Data(msg.utf8))
                }
                return
            }
            if path == "/api/ws" {
                // 2.9.5: state push (APIState). Past the checks above (addresses, cross-site, password); the upgrade
                // itself asks for full access and the password again, so a "links only" device can't open it.
                switch APIRules.webSocket(headers, fullAccess: full, password: APIAccess.password) {
                case .accept:
                    guard let engine = self.engine, let key = headers["sec-websocket-key"] else { conn.cancel(); return }
                    self.handOver(conn)
                    StateWebSocket(conn, queue: self.queue).start(key: key, engine: engine)
                case .notUpgrade:
                    self.reply(conn, "426 Upgrade Required", "text/plain; charset=utf-8", Data("WebSocket only".utf8), extra: "Upgrade: websocket\r\n")
                case .forbidden:
                    self.reply(conn, "403 Forbidden", "text/plain; charset=utf-8", Data("forbidden".utf8))
                case .unauthorized:
                    self.reply(conn, "401 Unauthorized", "text/plain; charset=utf-8", Data("password required".utf8),
                               extra: "WWW-Authenticate: Basic realm=\"HongMix\"\r\n")
                }
                return
            }
            if path == "/events" {
                // 2.8.10: push updates (option, off by default) — the connection stays open on WebEvents' own queue;
                // off, unknown page or too many clients → an error reply and the page keeps polling
                guard let engine = self.engine, WebEvents.jsonPath(ssePage) != nil else {
                    self.reply(conn, "404 Not Found", "text/plain; charset=utf-8", Data("not found".utf8)); return
                }
                self.handOver(conn)
                WebEvents.shared.attach(conn, page: ssePage, engine: engine)
                return
            }
            if path == "/stream.mjpg" {
                // live PREVIEW / PROGRAM for the web remote (WebStream.swift) — the connection stays open
                let queryPart = HTTPAPIServer.queryPart(target)
                self.handOver(conn)
                WebStreamHub.shared.attach(conn, query: APIProcessor.parseQuery(queryPart))
                return
            }
            if path == "/videocue/thumb" {
                // Video Cue remote: a cue's thumbnail (Quick Look, cached) — off the command queue
                let queryPart = HTTPAPIServer.queryPart(target)
                let q = APIProcessor.parseQuery(queryPart)
                self.thumbQueue.async {
                    if let jpg = VideoCueRemote.thumb(q) {
                        self.reply(conn, "200 OK", "image/jpeg", jpg, extra: "Cache-Control: max-age=300\r\n")
                    } else {
                        self.reply(conn, "404 Not Found", "text/plain", Data("no thumbnail".utf8))
                    }
                }
                return
            }
            if path == "/thumb" || path == "/thumbnail" {
                // picture on the main thread, JPEG encoding here (keeps the switcher UI free)
                let queryPart = HTTPAPIServer.queryPart(target)
                let q = APIProcessor.parseQuery(queryPart)
                DispatchQueue.main.async {
                    let pb = self.engine.flatMap { WebRemote.thumbBuffer(q, $0) }
                    self.thumbQueue.async {
                        if let pb = pb, let jpg = self.thumbnail(pb, width: apiInt(q["width"] ?? "") ?? 320) {
                            self.reply(conn, "200 OK", "image/jpeg", jpg, extra: "Cache-Control: no-store\r\n" + cors)
                        } else {
                            self.reply(conn, "404 Not Found", "text/plain", Data("no picture".utf8))
                        }
                    }
                }
                return
            }
            DispatchQueue.main.async {
                let (status, contentType, bodyData) = self.routeData(target, local: local, peer: peer)
                self.reply(conn, status, contentType, bodyData, extra: cors)
            }
        }
    }

    /// 3.0.2: a long-lived connection moves to its own server part, which has its own limit (HTTP queue).
    private func handOver(_ conn: NWConnection) {
        slots.release(ObjectIdentifier(conn))
        conn.stateUpdateHandler = nil
    }

    /// Blocks other websites from driving the switcher through the operator's browser (cross-site
    /// requests), and asks for the password when one is set.
    static func reject(_ h: [String: String], path: String = "/") -> (String, String, String)? {
        // only this page itself (same-origin) or a typed address / Companion (none or no header) may send
        if let site = h["sec-fetch-site"], site != "same-origin", site != "none",
           !TalentAccess.allowsCrossSiteNavigation(path: path, fetchMode: h["sec-fetch-mode"]),
           !((path == "/videocue" || path == "/videocue/" || path == "/mixer" || path == "/mixer/" || path == "/prompter/control"
              || path.hasPrefix("/prompter/view/")) && h["sec-fetch-mode"] == "navigate") {
            return ("403 Forbidden", "cross-site request blocked", "")
        }
        // a browser naming this Mac by some other host name: DNS rebinding (the key links check their own key;
        // the teleprompter's PIN/session routes have no key in the URL, so they need a safe host too)
        // 2.8.5: also browsers without fetch metadata (Safari before 16.4) — a browser by its User-Agent; Companion and
        // scripts don't say "Mozilla", so a host name typed into them keeps working
        let browser = h["sec-fetch-site"] != nil || (h["user-agent"] ?? "").contains("Mozilla")
        if browser, let host = h["host"], !APIRules.safeHostHeader(host),
           !APIAccess.isLinkPath(path) || PrompterRemote.needsSafeHost(path) {
            return ("403 Forbidden", "use this Mac's IP address", "")
        }
        // 2.8.5: a page of another site that loads a command as a picture (<img src=…/api/?Function=Cut>) in a browser
        // without fetch metadata still names itself in Referer
        if browser, h["sec-fetch-site"] == nil, let ref = h["referer"], let host = h["host"], !APIAccess.isLinkPath(path),
           let rh = URL(string: ref).flatMap({ u in u.host.map { $0 + (u.port.map { ":\($0)" } ?? "") } }), rh.lowercased() != host.lowercased().replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "") {
            return ("403 Forbidden", "cross-site request blocked", "")
        }
        if let origin = h["origin"], let host = h["host"] {
            let o = origin.replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: "https://", with: "")
            if o != host { return ("403 Forbidden", "cross-origin request blocked", "") }
        }
        let pw = APIAccess.password
        // the tally is view-only: no password · Talent Cue paths check their own link key (TalentRemote)
        if !pw.isEmpty && !WebRemote.isPublic(path) && !TalentRemote.isTalentPath(path) && !VideoCueRemote.isPath(path) && !AudioMixerRemote.isPath(path)
            && !VideoCueInbox.isPath(path)
            && !PrompterRemote.isPath(path) {
            if !(APIRules.basicPassword(h["authorization"]).map { TalentAccess.keyMatches($0, token: pw) } ?? false) { return ("401 Unauthorized", "password required", "WWW-Authenticate: Basic realm=\"HongMix\"\r\n") }
        }
        return nil
    }

    private func reply(_ conn: NWConnection, _ status: String, _ contentType: String, _ bodyData: Data, extra: String = "") {
                var head = "HTTP/1.1 \(status)\r\n"
                head += "Content-Type: \(contentType)\r\n"
                head += "Content-Length: \(bodyData.count)\r\n"
                head += extra
                head += "Connection: close\r\n\r\n"
                var resp = Data(head.utf8)
                resp.append(bodyData)
                conn.send(content: resp, completion: .contentProcessed { [weak self] _ in self?.closeAfterReply(conn) })
                queue.asyncAfter(deadline: .now() + HTTPAPIServer.replyTimeout) { [weak conn] in conn?.cancel() }   // not taken: drop it
    }

    /// The side that closes first keeps the connection's port pair for 30 s (TIME_WAIT). When that was this Mac and a PC used
    /// the same port again in that time, macOS ignored the new connection: the PC waited 5 to 20 s. So another device closes
    /// first (it has the whole answer: Content-Length); this Mac does when it has not after `closeWait`.
    static let closeWait = 0.5
    private func closeAfterReply(_ conn: NWConnection) {
        guard let peer = APIAccess.host(of: conn), !APIRules.isLoopback(peer) else { conn.cancel(); return }
        queue.asyncAfter(deadline: .now() + HTTPAPIServer.closeWait) { [weak conn] in conn?.cancel() }
        waitForClose(conn)
    }

    private func waitForClose(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] _, _, isComplete, error in
            if isComplete || error != nil || self == nil { conn.cancel(); return }
            self?.waitForClose(conn)      // the rest of an upload that was refused: read and dropped
        }
    }

    private let ciContext = CIContext(options: [.cacheIntermediates: false])

    private func routeData(_ target: String, local: Bool, peer: String) -> (String, String, Data) {
        let (st, ct, body) = route(target, local: local, peer: peer)
        return (st, ct, Data(body.utf8))
    }

    /// Small JPEG of an input's latest frame (works for BGRA and NV12 sources).
    private func thumbnail(_ pb: CVPixelBuffer, width: Int) -> Data? {
        let img = CIImage(cvPixelBuffer: pb)
        let w = max(64, min(960, width))
        let scale = CGFloat(w) / max(1, img.extent.width)
        let small = img.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return ciContext.jpegRepresentation(of: small, colorSpace: cs,
                                            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.6])
    }

    /// What follows the first "?" ("" when none). Not split(…)[1]: "/api/?" has nothing after the "?" and crashed.
    static func queryPart(_ target: String) -> String {
        target.firstIndex(of: "?").map { String(target[target.index(after: $0)...]) } ?? ""
    }

    private func route(_ target: String, local: Bool, peer: String) -> (String, String, String) {
        let pathPart = target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
        let queryPart = HTTPAPIServer.queryPart(target)
        let path = pathPart.lowercased()
        let q = APIProcessor.parseQuery(queryPart)
        defer { if path.hasSuffix("/cmd") { APIState.invalidate() } }   // remote pages' commands (they skip perform)
        if let r = TalentRemote.route(path, q) { return r }     // also served by Backstage, which has no engine
        if let r = VideoCueRemote.route(path, q) { return r }   // Video Cue remote link (its own key)
        if let r = VideoCueInbox.route(path, q) { return r }    // Video Cue inbox link for editors (its own key)
        if let r = PrompterRemote.route(path, q, client: peer) { return r }   // teleprompter views (own key) and control (PIN)
        guard let engine = engine else { return ("500 Internal Server Error", "text/plain", "engine unavailable") }
        if let r = AudioMixerRemote.route(path, q, engine) { return r }   // Audio Mixer link (its own key)
        if path == "/manifest.webmanifest" {   // 2.8.10: home-screen app (public, no state)
            return ("200 OK", "application/manifest+json; charset=utf-8", WebRemote.manifest(q))
        }
        if path == "/" || path == "/index.html" {
            return ("200 OK", "text/html; charset=utf-8", WebRemote.remotePage())
        }
        if path == "/remote.json" {
            return ("200 OK", "application/json; charset=utf-8", WebRemote.remoteState(engine))
        }
        if path == "/companion.json" {     // state for the HongMix Companion module (CompanionState)
            return ("200 OK", "application/json; charset=utf-8", CompanionState.json(engine))
        }
        if path == "/tally.json" {
            return ("200 OK", "application/json; charset=utf-8", WebRemote.tallyState(engine))
        }
        if path == "/api/state" {          // 2.9.5: /companion.json's fields + more (APIState)
            return ("200 OK", "application/json; charset=utf-8", APIState.stateJSON(engine))
        }
        if path == "/api/info" {
            return ("200 OK", "application/json; charset=utf-8", StateDiff.line(APIState.info()) ?? "{}")
        }
        if path == "/api" || path == "/api/" {
            if let fn = q["function"], !fn.isEmpty {
                if let err = APIProcessor.performRemote(fn, q, engine, local: local) {
                    // 2.9.6: 400 bad argument / 403 not from here / 409 state doesn't allow it; 500 = real fault only
                    // 3.0.2: a script on this Mac without the header is told about it
                    let hint = !local && APIRules.isLoopback(peer) && APIRules.isDeviceRefusal(err)
                        ? " (a script on this Mac: send the header X-HongMix-Local: 1)" : ""
                    return (APIRules.functionErrorStatus(err), "text/plain; charset=utf-8", err + hint)
                }
                let note = APIProcessor.takeNote().map { " " + $0 } ?? ""
                return ("200 OK", "text/plain; charset=utf-8", "Function completed successfully." + note)
            }
            return ("200 OK", "text/xml; charset=utf-8", APIState.xml(engine))
        }
        if (path == "/tally" || path == "/tally/" || path == "/tally.txt") && !WebFeature.tally.isOn {
            return ("404 Not Found", "text/plain; charset=utf-8", "the tally page is off (HongMix › Settings › Web server)")
        }
        if path == "/tally" || path == "/tally/" {
            // vMix-style phone tally light (pick an input, the whole screen turns red/green)
            return ("200 OK", "text/html; charset=utf-8", WebRemote.tallyPage())
        }
        if path == "/tally.txt" {
            return ("200 OK", "text/plain", APIProcessor.tallyString(engine))
        }
        return ("404 Not Found", "text/plain", "not found")
    }

    /// First non-loopback IPv4 address (for display).
    static func localIPAddress() -> String? {
        var addr: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let flags = Int32(p.pointee.ifa_flags)
            if let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
               (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    addr = String(cString: host)
                    let name = String(cString: p.pointee.ifa_name)
                    if name.hasPrefix("en") { break }
                }
            }
            ptr = p.pointee.ifa_next
        }
        return addr
    }
}

// MARK: - TCP (port 8099): FUNCTION / XML / XMLTEXT / TALLY / ACTS / SUBSCRIBE / QUIT

final class TCPAPIServer {
    weak var engine: SwitcherEngine? {
        didSet { subscribeToEngine() }
    }
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "HongMix.tcp")
    private var clients: [ObjectIdentifier: TCPClient] = [:]   // main thread
    private var eventSub: AnyCancellable?
    private var lastActs: [String: String] = [:]                // activator key -> value
    /// 2.9.4: wrong AUTH lines: 5 in a minute → that device waits a minute; after 3.0.2 also all together (main thread)
    private var authGuard = APIRules.GuessGuard()

    var isRunning: Bool { listener != nil }
    /// 2.9.4: addresses of the devices connected now (not this Mac), for Settings › Network.
    var remotePeers: [String] {
        Array(Set(clients.values.compactMap { $0.local ? nil : APIAccess.host(of: $0.conn) })).sorted()
    }

    func start(port: UInt16) -> Bool {
        // after 3.0.2: keepalive as on the web port: a device that left the network frees its place in seconds. A connection
        // that only listens stays (its system answers the keepalive).
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true      // turning remote control off → on re-binds at once
        guard let p = NWEndpoint.Port(rawValue: port), let l = try? NWListener(using: params, on: p) else { return false }
        l.newConnectionHandler = { [weak self] conn in
            DispatchQueue.main.async { self?.accept(conn) }
        }
        l.start(queue: queue)
        listener = l
        return true
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for c in clients.values {
            if let id = c.stateSub { StatePush.shared.remove(id) }
            c.conn.cancel()
        }
        clients.removeAll()
    }

    /// 2.9.4: call after the TCP sign-in option, the password or the tokens change. Connections that didn't sign
    /// in are closed when sign-in is now needed (Companion reconnects and sends AUTH); signed-in ones are closed
    /// when their password / token no longer exists. With sign-in off, nothing is closed.
    func applyAuthSettings() {
        guard APIAccess.tcpAuthRequired else { return }
        for c in clients.values where !c.auth.signedIn || c.auth.secretGone(password: APIAccess.password, tokens: APIAccess.tcpTokens) {
            c.conn.cancel()
        }
    }

    private func subscribeToEngine() {
        eventSub = engine?.switchEvents
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.broadcastChanges() }
    }

    private func accept(_ conn: NWConnection) {
        guard APIAccess.tcpPermits(conn) else { conn.cancel(); return }
        let peer = APIAccess.host(of: conn) ?? "?", now = ProcessInfo.processInfo.systemUptime
        let keys = Array(clients.keys)
        switch APIRules.tcpSeat(keys.compactMap { clients[$0]?.seat }, peer: peer, now: now) {
        case .free: break
        case .refuse: conn.cancel(); return
        case .replace(let i):
            if let old = clients.removeValue(forKey: keys[i]) {
                if let id = old.stateSub { StatePush.shared.remove(id); old.stateSub = nil }
                old.closed = true
                old.conn.cancel()
            }
        }
        let client = TCPClient(conn: conn)
        client.place = APIRules.TCPPlace(peer: peer, since: now, heard: nil)
        client.local = APIAccess.host(of: conn).map(APIRules.isLoopback) ?? false
        client.auth = APIRules.TCPAuthSession(required: APIAccess.tcpAuthRequired)
        let key = ObjectIdentifier(client)
        clients[key] = client
        if client.auth.scope == nil {        // a client that never signs in doesn't keep one of the 32 places
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak client] in
                if let c = client, c.auth.scope == nil { c.conn.cancel() }
            }
        }
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                DispatchQueue.main.async {
                    if let id = self?.clients[key]?.stateSub { StatePush.shared.remove(id) }
                    self?.clients[key] = nil
                }
            default: break
            }
        }
        conn.start(queue: queue)
        receive(client)
    }

    private func receive(_ client: TCPClient) {
        client.conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            if let data = data, !data.isEmpty {
                DispatchQueue.main.async {
                    client.buffer.append(data)
                    self?.drainLines(client)
                    if client.buffer.count > 65536 { client.conn.cancel() }   // no newline in 64 KB: not a client
                }
            }
            if done || error != nil {
                client.conn.cancel()
                return
            }
            self?.receive(client)
        }
    }

    private func drainLines(_ client: TCPClient) {
        while let r = client.buffer.range(of: Data("\n".utf8)) {
            let lineData = client.buffer.subdata(in: client.buffer.startIndex..<r.lowerBound)
            client.buffer.removeSubrange(client.buffer.startIndex..<r.upperBound)
            let line = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            // 2.9.4: an HTTP request (a web page's fetch to 127.0.0.1:8099) is never a TCP API client: its body
            // lines would otherwise run as commands from this Mac. Close at the first request or header line.
            // 3.0.2: the same for lines of a binary protocol (TLS, RTMP).
            if APIRules.looksLikeHTTP(line) || APIRules.isBinaryLine(lineData) {
                client.buffer.removeAll()
                client.conn.cancel()
                return
            }
            if !line.isEmpty {
                client.place.heard = ProcessInfo.processInfo.systemUptime
                handle(line, client)
            }
            if client.closed { client.buffer.removeAll(); return }
        }
    }

    private func send(_ client: TCPClient, _ text: String) {
        // 2.9.5: a client that stopped reading (socket open, zero window) is closed instead of queuing pushes without end
        guard client.inFlight.withLock({ n in n += 1; return n }) <= 256 else { client.conn.cancel(); return }
        client.conn.send(content: Data(text.utf8), completion: .contentProcessed { [weak client] _ in
            client?.inFlight.withLock { $0 -= 1 }
        })
    }

    private func sendData(_ client: TCPClient, header: String, body: Data) {
        var d = Data(header.utf8)
        d.append(body)
        client.conn.send(content: d, completion: .contentProcessed { _ in })
    }

    private func close(_ client: TCPClient, after text: String) {
        client.closed = true
        client.conn.send(content: Data(text.utf8), completion: .contentProcessed { _ in client.conn.cancel() })
    }

    private func handle(_ line: String, _ client: TCPClient) {
        guard let e = engine, !client.closed else { return }
        let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
        let cmd = parts[0].uppercased()
        // 2.9.4: sign-in (APIRules.TCPAuthSession). The secret is the rest of the line; it is never logged.
        let secret = cmd == "AUTH" ? String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces) : ""
        let step: APIRules.TCPAuthSession.Step
        if cmd == "AUTH" {          // settings are read only here: polling lines (TALLY, XMLTEXT) stay cheap
            let peer = client.place.peer, now = ProcessInfo.processInfo.systemUptime
            if authGuard.blocked(peer: peer, now: now, known: (APIAccess.allowed + APIAccess.tcpAllowed).contains(peer)) {
                step = .authFailed("Too many wrong passwords, wait a minute")
            } else {
                var one = APIRules.WebPageGuard()       // the count is kept in authGuard
                step = client.auth.next(command: cmd, argument: secret, password: APIAccess.password, tokens: APIAccess.tcpTokens,
                                        guard: &one, now: now)
                if step == .authOK { authGuard.succeeded(peer: peer) } else { authGuard.failed(peer: peer, now: now) }
            }
        } else {
            var unused = APIRules.WebPageGuard()
            step = client.auth.next(command: cmd, argument: "", password: "", tokens: [], guard: &unused, now: 0)
        }
        let scope: APIRules.TCPScope
        switch step {
        case .authOK: send(client, "AUTH OK\r\n"); return
        case .authFailed(let why): close(client, after: "AUTH ER \(why)\r\n"); return
        case .refused(let why): close(client, after: "\(cmd) ER \(why)\r\n"); return
        case .run(let s): scope = s
        }
        switch cmd {
        case "FUNCTION":
            guard parts.count >= 2 else { send(client, "FUNCTION ER Missing function\r\n"); return }
            guard APIRules.tcpScopePermits(scope, function: parts[1]) else {
                send(client, "FUNCTION ER Not allowed with this token\r\n"); return
            }
            let q = parts.count > 2 ? APIProcessor.parseQuery(parts[2]) : [:]
            if let err = APIProcessor.performRemote(parts[1], q, e, local: client.local) {
                send(client, "FUNCTION ER \(err)\r\n")
            } else {
                send(client, "FUNCTION OK \(parts[1])\(APIProcessor.takeNote().map { " " + $0 } ?? "")\r\n")
            }
        case "XML":
            let body = Data(APIState.xml(e).utf8)
            sendData(client, header: "XML \(body.count)\r\n", body: body)
        case "XMLTEXT":
            guard parts.count >= 2 else { send(client, "XMLTEXT ER Missing path\r\n"); return }
            let path = parts.dropFirst().joined(separator: " ")
            if let v = xmlText(path, e) { send(client, "XMLTEXT OK \(v)\r\n") } else { send(client, "XMLTEXT ER Not found\r\n") }
        case "TALLY":
            send(client, "TALLY OK \(APIProcessor.tallyString(e))\r\n")
        case "ACTS":
            guard parts.count >= 2 else { send(client, "ACTS ER Missing activator\r\n"); return }
            let n = parts.count > 2 ? apiInt(parts[2].trimmingCharacters(in: .whitespaces)) : nil
            send(client, acts(parts[1], n, e))
        case "SUBSCRIBE", "UNSUBSCRIBE":
            guard parts.count >= 2 else { send(client, "\(cmd) ER Missing\r\n"); return }
            let what = parts[1].uppercased()
            guard what == "TALLY" || what == "ACTS" || what == "STATE" else { send(client, "\(cmd) ER Unknown\r\n"); return }
            if cmd == "SUBSCRIBE" { client.subs.insert(what) } else { client.subs.remove(what) }
            send(client, "\(cmd) OK \(what)\r\n")
            // 2.9.5: the whole state once ("STATE FULL {…}"), then the changed paths ("STATE PATCH {…}"), ≤ 15 Hz
            if what == "STATE" {
                if cmd == "SUBSCRIBE", client.stateSub == nil {
                    let sub = StatePush.Sub { [weak self, weak client] full, json in
                        guard let self, let client else { return }
                        self.send(client, (full ? "STATE FULL " : "STATE PATCH ") + json + "\r\n")
                    }
                    client.stateSub = sub.id
                    StatePush.shared.add(sub, engine: e)
                } else if cmd == "UNSUBSCRIBE", let id = client.stateSub {
                    StatePush.shared.remove(id)
                    client.stateSub = nil
                }
            }
            if cmd == "SUBSCRIBE" && what == "TALLY" { send(client, "TALLY OK \(APIProcessor.tallyString(e))\r\n") }
        case "VERSION":
            send(client, "VERSION OK 27.0.0.0\r\n")
        case "STATE":    // 2.9.5: the /api/state JSON on one line
            send(client, "STATE OK \(APIState.stateJSON(e))\r\n")
        case "HELLO":    // 2.9.5: what this HongMix offers (= GET /api/info)
            send(client, "HELLO OK \(StateDiff.line(APIState.info()) ?? "{}")\r\n")
        case "QUIT":
            close(client, after: "QUIT OK Bye\r\n")   // cancel once the reply is out
        default:
            send(client, "\(cmd) ER Unknown command\r\n")
        }
    }

    /// Minimal XPath support for the common Companion queries, e.g. vmix/inputs/input[1]/@title
    private func xmlText(_ path: String, _ e: SwitcherEngine) -> String? {
        let p = path.lowercased().trimmingCharacters(in: .whitespaces)
        switch p {
        case "vmix/active": return String(e.number(ofID: e.programID))
        case "vmix/preview": return String(e.number(ofID: e.previewID))
        case "vmix/version": return "27.0.0.0"
        case "vmix/streaming": return e.anyRunning(kind: .stream) ? "True" : "False"
        case "vmix/recording": return e.anyRunning(kind: .record) ? "True" : "False"
        default: break
        }
        if p.hasPrefix("vmix/inputs/input["), let close = p.firstIndex(of: "]") {
            let numStr = p[p.index(p.startIndex, offsetBy: "vmix/inputs/input[".count)..<close]
            guard let n = Int(numStr), n >= 1, n <= e.inputs.count else { return nil }
            let i = e.inputs[n - 1]
            let attr = p[p.index(after: close)...]
            switch attr {
            case "/@title", "": return i.name
            case "/@key": return i.id.uuidString.lowercased()
            case "/@type": return APIProcessor.typeName(i.kind)
            case "/@muted": return i.muted ? "True" : "False"
            case "/@volume": return String(Int((i.volume * 100).rounded()))
            default: return nil
            }
        }
        return nil
    }

    private func actsValues(_ e: SwitcherEngine) -> [String: String] {
        var v: [String: String] = [:]
        for (idx, i) in e.inputs.enumerated() {
            let n = idx + 1
            v["Input \(n)"] = i.id == e.programID ? "1" : "0"
            v["InputPreview \(n)"] = i.id == e.previewID ? "1" : "0"
            v["InputAudio \(n)"] = i.muted ? "0" : "1"
            for c in 0..<SwitcherEngine.overlayCount {
                v["Overlay\(c + 1) \(n)"] = (e.overlayOn[c] && e.overlayIDs[c] == i.id) ? "1" : "0"
            }
        }
        v["Streaming"] = e.anyRunning(kind: .stream) ? "1" : "0"
        v["Recording"] = e.anyRunning(kind: .record) ? "1" : "0"
        v["External"] = (e.anyRunning(kind: .ndi) || e.anyRunning(kind: .decklink)) ? "1" : "0"
        v["FadeToBlack"] = e.ftbOn ? "1" : "0"
        return v
    }

    private func acts(_ name: String, _ n: Int?, _ e: SwitcherEngine) -> String {
        let values = actsValues(e)
        let lname = name.lowercased()
        func canonical(_ s: String) -> String? {
            ["Input", "InputPreview", "InputAudio", "Overlay1", "Overlay2", "Overlay3", "Overlay4",
             "Streaming", "Recording", "External", "FadeToBlack"].first { $0.lowercased() == s }
        }
        guard let act = canonical(lname) else { return "ACTS ER Unknown activator\r\n" }
        if ["Streaming", "Recording", "External", "FadeToBlack"].contains(act) {
            return "ACTS OK \(act) \(values[act] ?? "0")\r\n"
        }
        var num = n
        if num == nil {
            switch act {
            case "Input": num = e.number(ofID: e.programID)
            case "InputPreview": num = e.number(ofID: e.previewID)
            case let o where o.hasPrefix("Overlay"):
                let c = Int(String(o.last!))! - 1
                num = e.overlayOn[c] ? e.number(ofID: e.overlayIDs[c]) : 0
            default: num = nil
            }
        }
        guard let k = num, k >= 1 else { return "ACTS ER No Input\r\n" }
        return "ACTS OK \(act) \(k) \(values["\(act) \(k)"] ?? "0")\r\n"
    }

    /// Push tally / activator changes to subscribed clients.
    private func broadcastChanges() {
        guard let e = engine, !clients.isEmpty else {
            if let e = engine { lastActs = actsValues(e) }
            return
        }
        let tally = "TALLY OK \(APIProcessor.tallyString(e))\r\n"
        let now = actsValues(e)
        var lines = ""
        for (k, v) in now where lastActs[k] != v {
            lines += "ACTS OK \(k) \(v)\r\n"
        }
        lastActs = now
        for c in clients.values {
            if c.subs.contains("TALLY") { send(c, tally) }
            if c.subs.contains("ACTS") && !lines.isEmpty { send(c, lines) }
        }
    }
}

final class TCPClient {
    let conn: NWConnection
    var buffer = Data()
    var subs = Set<String>()
    var local = false          // connected from this Mac (test hooks, file paths)
    var auth = APIRules.TCPAuthSession(required: false)   // 2.9.4: AUTH state and scope
    var closed = false         // an AUTH failure is closing it: ignore the lines after
    var stateSub: UUID?        // 2.9.5: SUBSCRIBE STATE (StatePush)
    var place = APIRules.TCPPlace(peer: "?", since: 0, heard: nil)   // after 3.0.2: who holds one of the 32 places (main)
    var seat: APIRules.TCPPlace {
        var p = place
        p.listens = !subs.isEmpty || stateSub != nil
        p.signedIn = auth.scope != nil
        return p
    }
    let inFlight = OSAllocatedUnfairLock(initialState: 0)   // 2.9.5: sends not yet taken by the network
    init(conn: NWConnection) { self.conn = conn }
}
