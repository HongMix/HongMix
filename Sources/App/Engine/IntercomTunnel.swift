import CryptoKit
import Darwin
import Foundation
import Network

/// The phone page for the outside: a listener of its own on 127.0.0.1 that knows one page and nothing else. Only this
/// port is given to the helper, so whoever knows the address reaches no hub, no control and no picture.
final class IntercomPageServer {
    private static let maxRequest = 8192, maxConnections = 64, patience = 5.0
    private let queue = DispatchQueue(label: "HongMix.intercom.page", qos: .utility)
    private var listener: NWListener?
    private var open: [ObjectIdentifier: NWConnection] = [:]       // queue
    private let page: Data, small: Data                            // small = gzip
    private var gate = IntercomPageGate()                          // queue
    private var path: String                                       // queue

    init?(html: String, path: String) {
        self.path = path
        guard let policy = Self.policy(html) else { return nil }
        let body = Data(html.utf8), extra = "Vary: Accept-Encoding\r\nContent-Security-Policy: \(policy); frame-ancestors 'none'\r\n"
        page = Self.answer("200 OK", "text/html; charset=utf-8", body, extra: extra)
        small = Self.gzip(body).map { Self.answer("200 OK", "text/html; charset=utf-8", $0, extra: "Content-Encoding: gzip\r\n" + extra) } ?? page
    }

    static func gzip(_ d: Data) -> Data? {
        guard let z = try? (d as NSData).compressed(using: .zlib) as Data else { return nil }          // the bare deflate stream
        var crc = ~UInt32(0)
        for b in d { crc ^= UInt32(b); for _ in 0..<8 { crc = crc >> 1 ^ (crc & 1 == 0 ? 0 : 0xEDB8_8320) } }
        let tail = [~crc, UInt32(truncatingIfNeeded: d.count)].flatMap { v in (0..<4).map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) } }
        return Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF]) + z + Data(tail)
    }

    /// The page brings its own policy; as a header it also forbids showing the page inside another one.
    static func policy(_ html: String) -> String? {
        guard let a = html.range(of: "http-equiv=\"Content-Security-Policy\" content=\""), let b = html.range(of: "\">", range: a.upperBound..<html.endIndex) else { return nil }
        let p = String(html[a.upperBound..<b.lowerBound])
        return p.contains("default-src 'none'") && !p.contains("\n") && !p.contains("\r") ? p : nil
    }

    private static func answer(_ code: String, _ type: String, _ body: Data, extra: String = "") -> Data {
        Data(("HTTP/1.1 \(code)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n"
            + "X-Content-Type-Options: nosniff\r\nX-Robots-Tag: noindex\r\n\(extra)Connection: close\r\n\r\n").utf8) + body
    }
    private static let notFound = answer("404 Not Found", "text/plain", Data("not found".utf8))
    /// Too many at once: a few words that ask again by themselves. The link's secret behind # stays in the browser and is kept.
    private static let later: Data = {
        let js = "setTimeout(()=>location.reload(),1500+Math.random()*3000)"
        let sum = Data(SHA256.hash(data: Data(js.utf8))).base64EncodedString()
        let body = "<!doctype html><meta charset=utf-8><meta name=viewport content=\"width=device-width\"><title>HongMix</title>"
            + "<body style=\"background:#0b0d10;color:#e8ebf0;font:18px system-ui;text-align:center;padding:30vh 16px\">잠시만 기다려 주세요<br>One moment, please<script>\(js)</script>"
        return answer("429 Too Many Requests", "text/html; charset=utf-8", Data(body.utf8),
                      extra: "Retry-After: 3\r\nContent-Security-Policy: default-src 'none'; script-src 'sha256-\(sum)'; style-src 'unsafe-inline'; frame-ancestors 'none'\r\n")
    }()

    private static let no = answer("429 Too Many Requests", "text/plain", Data(), extra: "Retry-After: 5\r\n")

    /// `ready` on the main thread: the port, nil = it cannot listen.
    func start(_ ready: @escaping (UInt16?) -> Void) {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let l = try? NWListener(using: params) else { DispatchQueue.main.async { ready(nil) }; return }
        listener = l
        l.stateUpdateHandler = { [weak l] s in
            switch s {
            case .ready: let p = l?.port?.rawValue; DispatchQueue.main.async { ready(p) }
            case .failed: DispatchQueue.main.async { ready(nil) }
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.start(queue: queue)
    }

    /// The page is at this path only. Changing it makes every link sent before dead here too.
    func move(_ to: String) { queue.async { self.path = to } }

    func stop() {
        listener?.cancel(); listener = nil
        queue.async { for c in self.open.values { c.cancel() }; self.open = [:] }
    }

    private func accept(_ c: NWConnection) {
        guard open.count < Self.maxConnections else { c.cancel(); return }
        let key = ObjectIdentifier(c)
        open[key] = c
        c.stateUpdateHandler = { [weak self] s in
            switch s { case .failed, .cancelled: self?.open[key] = nil; default: break }
        }
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.patience) { [weak c] in c?.cancel() }
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ have: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: Self.maxRequest) { [weak self] d, _, end, err in
            guard let self else { c.cancel(); return }
            let all = have + (d ?? Data())
            guard all.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if end || err != nil || all.count > Self.maxRequest { c.cancel() } else { self.read(c, all) }
                return
            }
            var reply = Self.notFound
            if Self.wantsPage(all, self.path) {
                switch self.gate.ask(Self.header("cf-connecting-ip", all), now: ProcessInfo.processInfo.systemUptime) {
                case .page: reply = Self.header("accept-encoding", all).contains("gzip") ? self.small : self.page
                case .later: reply = Self.later
                case .no: reply = Self.no
                }
            }
            c.send(content: reply, completion: .contentProcessed { _ in c.cancel() })
        }
    }

    static func header(_ name: String, _ request: Data) -> String {
        for l in String(decoding: request, as: UTF8.self).components(separatedBy: "\r\n").dropFirst() {
            if l.isEmpty { break }
            if let i = l.firstIndex(of: ":"), l[..<i].lowercased() == name { return l[l.index(after: i)...].trimmingCharacters(in: .whitespaces).lowercased() }
        }
        return ""
    }
    /// Exactly `GET /<path>`, with or without a question mark and what follows (mail and chat programs add things). Whoever has no
    /// invitation does not know the path and costs a line of text, never a place in the queue for the page.
    static func wantsPage(_ request: Data, _ path: String) -> Bool {
        let line = request.prefix { $0 != 13 && $0 != 10 }
        return path.count >= 16 && (line == Data("GET /\(path) HTTP/1.1".utf8) || line.starts(with: Data("GET /\(path)?".utf8)) && line.suffix(9) == Data(" HTTP/1.1".utf8))
    }
}

/// How many pages leave this Mac: all together 30 at once and 2 a second after that, so nobody can fill the venue's upload with them.
/// One sender (the helper names it; kept only in memory) gets 20 at once, a crew behind one router, and then one in 2.5 s: a few
/// that never stop leave most of it for the others.
struct IntercomPageGate {
    enum Answer { case page, later, no }
    struct Bucket { var left: Double, at: Double }
    static let burst = 30.0, rate = 2.0, ownBurst = 20.0, ownRate = 0.4, words = 50.0      // words = answers with text a second
    private var all = Bucket(left: burst, at: 0), own: [Data: Bucket] = [:], talk = Bucket(left: words, at: 0)

    /// The sender: an IPv4 address, or the network of an IPv6 one (whoever has one has all of it).
    static func sender(_ s: String) -> Data {
        guard !s.isEmpty else { return Data() }
        var four = in_addr(), six = in6_addr()
        if inet_pton(AF_INET, s, &four) == 1 { return withUnsafeBytes(of: four) { Data($0) } }
        guard inet_pton(AF_INET6, s, &six) == 1 else { return Data([0]) }        // not an address: all of these together
        let b = withUnsafeBytes(of: six) { Data($0) }
        return b.prefix(12) == Data([UInt8](repeating: 0, count: 10) + [255, 255]) ? Data(b.suffix(4)) : Data(b.prefix(8))
    }

    mutating func ask(_ name: String, now: Double) -> Answer {
        all.left = min(Self.burst, all.left + max(0, now - all.at) * Self.rate); all.at = now
        let who = Self.sender(name)
        var o = own[who] ?? Bucket(left: Self.ownBurst, at: now)
        o.left = min(Self.ownBurst, o.left + max(0, now - o.at) * Self.ownRate); o.at = now
        let ok = all.left >= 1 && (who.isEmpty || o.left >= 1)
        if ok { all.left -= 1; o.left -= 1 }
        if !who.isEmpty, ok || own[who] != nil {
            own[who] = o
            if own.count > 200 { own = own.filter { now - $0.value.at < Self.ownBurst / Self.ownRate } }      // the others' buckets are full again
        }
        if ok { return .page }
        talk.left = min(Self.words, talk.left + max(0, now - talk.at) * Self.words); talk.at = now
        if talk.left < 1 { return .no }
        talk.left -= 1
        return .later
    }
}

/// How often the helper may be started: every start asks Cloudflare for a new address, and too many from one place are refused for a while
/// ("status 429"). One set of these for the whole run of the app, whatever asks for an address.
struct IntercomHelperRules {
    static let most = 3, within = 600.0, pauses = [300.0, 600, 1200]
    private var starts: [Double] = [], until = -1e9
    private(set) var refused = 0
    /// Seconds until the next start is allowed.
    func wait(_ now: Double) -> Double {
        let l = starts.filter { now - $0 < Self.within }
        return max(0, until - now, l.count < Self.most ? 0 : l[l.count - Self.most] + Self.within - now)
    }
    mutating func started(_ now: Double) { starts = starts.filter { now - $0 < Self.within } + [now] }
    mutating func refuse(_ now: Double) { until = now + Self.pauses[min(refused, Self.pauses.count - 1)]; refused += 1 }
    mutating func worked() { refused = 0 }
}

/// A temporary https address for the phone page: a helper program (cloudflared, "quick tunnel") passes it on from this Mac.
/// Needed only to open the page: whoever is in stays in when it ends. Main thread.
final class IntercomTunnel {
    /// limited = Cloudflare takes no new address from here for a while.
    enum State: Equatable { case off, making, ready(String), failed, limited, noProgram }
    /// The one place that says where the helper program is: in the app, nowhere else.
    private(set) static var program: URL? = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/cloudflared")

    /// Only for tests: IntercomEngine.test asks whether HongMix was started for them.
    static func useForTests(_ u: URL) { program = u }

    private(set) var state = State.off { didSet { if state != oldValue { onChange?() } } }
    var onChange: (() -> Void)?

    private let html: String
    private var page: IntercomPageServer?
    private var port: UInt16 = 0
    private var run = 0                          // counts starts: late answers of an old one are ignored
    private var process: Process?
    private var leash: FileHandle?               // the helper lives as long as this end is open
    private var output = Data()
    private var host: String?
    private var tries = 0
    private var home: URL?
    /// Since when this Mac waits for an address, and when it asks for a new one if it may not yet.
    private(set) var since: Date?, next: Date?
    private var refused = false
    static var rules = IntercomHelperRules()
    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Where on the address the page is: a random word that only invitations know.
    var path: String { didSet { if path != oldValue { page?.move(path) } } }

    init(html: String, path: String) { self.html = html; self.path = path }

    func start() {
        guard state == .off else { return }
        guard let p = Self.program, FileManager.default.isExecutableFile(atPath: p.path) else { state = .noProgram; return }
        guard let s = IntercomPageServer(html: html, path: path) else { state = .failed; return }
        since = Date()
        state = .making
        page = s
        run += 1
        let mine = run
        s.start { [weak self] port in
            guard let self, self.run == mine, self.process == nil else { return }
            guard let port else { self.stop(); self.state = .failed; return }
            self.port = port
            self.launchSoon(p, 0)
        }
    }

    func stop() {
        run += 1
        end()
        page?.stop(); page = nil
        if let h = home { try? FileManager.default.removeItem(at: h) }
        home = nil; host = nil; tries = 0; since = nil; next = nil; refused = false
        state = .off
    }

    private func end() {
        try? leash?.close(); leash = nil         // the shell sees it and ends the helper
        process?.terminationHandler = nil
        process = nil
    }

    /// A small shell in between holds the helper on a leash: when HongMix ends in any way, a crash too, the pipe closes
    /// and the helper is ended.
    private static let shell = """
    "$0" "$@" </dev/null 3<&- & p=$!
    ( read -r x <&3; kill $p 2>/dev/null; sleep 2; kill -9 $p 2>/dev/null ) >/dev/null 2>&1 & w=$!
    exec 3<&-
    wait $p; kill $w 2>/dev/null
    """

    /// Now, or as soon as the rules allow it.
    private func launchSoon(_ program: URL, _ pause: Double) {
        let w = max(pause, Self.rules.wait(Self.now)), mine = run
        if w <= 0 { launch(program); return }
        next = Date() + w
        if w > 60 { state = refused || Self.rules.refused > 0 ? .limited : .failed }
        DispatchQueue.main.asyncAfter(deadline: .now() + w) { [weak self] in
            if let self, self.run == mine, self.process == nil { self.launchSoon(program, 0) }
        }
    }

    private func launch(_ program: URL) {
        let mine = run
        next = nil; refused = false
        if state != .making { state = .making }
        if home == nil {
            // left over from a crash
            let tmp = FileManager.default.temporaryDirectory
            for n in (try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? [] where n.hasPrefix("hongmix-tunnel-") { try? FileManager.default.removeItem(at: tmp.appendingPathComponent(n)) }
            // its own empty home: no settings of this Mac's user reach it
            let h = tmp.appendingPathComponent("hongmix-tunnel-" + UUID().uuidString)
            guard (try? FileManager.default.createDirectory(at: h, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil,
                  (try? Data().write(to: h.appendingPathComponent("config.yml"))) != nil else { state = .failed; return }
            home = h
        }
        let p = Process(), hold = Pipe(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "exec 3<&0; " + Self.shell, program.path, "tunnel", "--config", home!.appendingPathComponent("config.yml").path, "--no-autoupdate", "--url", "http://127.0.0.1:\(port)"]
        p.environment = ["HOME": home!.path, "PATH": "/usr/bin:/bin"]
        p.currentDirectoryURL = home
        p.standardInput = hold; p.standardOutput = FileHandle.nullDevice; p.standardError = out
        for h in [hold.fileHandleForWriting, out.fileHandleForReading] { _ = fcntl(h.fileDescriptor, F_SETFD, FD_CLOEXEC) }     // no other program may hold the leash
        output = Data(); host = nil
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { if let self, self.run == mine { self.heard(d, mine) } }
        }
        p.terminationHandler = { [weak self, weak p] _ in
            DispatchQueue.main.async { if let self, let p, self.run == mine, self.process === p { self.ended(program) } }
        }
        Self.rules.started(Self.now)
        do { try p.run() } catch { state = .failed; return }
        process = p; leash = hold.fileHandleForWriting
    }

    /// The helper ended by itself: again, slower each time. The next address is another one.
    private func ended(_ program: URL) {
        end(); host = nil
        tries += 1
        if case .ready = state { since = Date() }
        state = refused ? .limited : tries < 3 ? .making : .failed
        AppLog.info(refused ? "Intercom: no new page address from this network for now (429)" : "Intercom: page address lost (\(tries))")
        launchSoon(program, min(300, pow(2, Double(tries))))
    }

    private func heard(_ d: Data, _ mine: Int) {
        guard host == nil else { return }
        output.append(d)
        if output.count > 65536 { output = Data(output.suffix(16384)) }
        let text = String(decoding: output, as: UTF8.self)
        if !refused, Self.isRefused(text) {
            refused = true; Self.rules.refuse(Self.now)
            if let p = Self.program { ended(p) }                 // it may go on trying by itself: ended here, the next start is planned
            return
        }
        guard let h = Self.address(text), text.contains("Registered tunnel connection") else { return }
        host = h
        output = Data()
        ask(h, mine, 0, Date())
    }

    static func isRefused(_ text: String) -> Bool { text.range(of: #"status(?: code)?:? 429\b"#, options: [.regularExpression, .caseInsensitive]) != nil }
    /// The name in the helper's words: https://<words>.trycloudflare.com
    static func address(_ text: String) -> String? {
        guard let r = text.range(of: #"https://[a-z0-9]+(-[a-z0-9]+)+\.trycloudflare\.com(?![a-z0-9.-])"#, options: .regularExpression) else { return nil }
        return String(text[r].dropFirst(8))
    }

    /// Is the name public? Asked over https at public name services, never of this Mac: whoever asks too early gets "does not
    /// exist", and the Mac and every phone behind the same router would remember that. The services remember it too, for 60 s:
    /// two of them in turn, each asked about once in 70 s. It can take minutes until the name is known everywhere: a registered
    /// address is never thrown away for that. After 15 minutes the window says so and offers a new one; the looking goes on.
    static let services = ["https://cloudflare-dns.com/dns-query", "https://dns.google/resolve"], patience = 900.0
    /// Seconds after the helper registered.
    static func lookTime(_ n: Int) -> Double { n == 0 ? 6 : n == 1 ? 20 : n < 27 ? 41 + 35 * Double(n - 1) : 951 + 150 * Double(n - 26) }

    private func ask(_ h: String, _ mine: Int, _ n: Int, _ began: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, Self.lookTime(n) + began.timeIntervalSinceNow)) { [weak self] in
            guard let self, self.run == mine, self.host == h else { return }
            if -began.timeIntervalSinceNow > Self.patience { self.state = .failed }
            var r = URLRequest(url: URL(string: Self.services[n % 2] + "?type=A&name=\(h)")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            r.setValue("application/dns-json", forHTTPHeaderField: "accept")
            URLSession.shared.dataTask(with: r) { [weak self] data, _, _ in
                let there = data.map(Self.isPublic) ?? false
                DispatchQueue.main.async {
                    guard let self, self.run == mine, self.host == h else { return }
                    guard there else { self.ask(h, mine, n + 1, began); return }
                    AppLog.info("Intercom: page address known after \(Int(-began.timeIntervalSinceNow)) s")
                    self.tries = 0; Self.rules.worked(); self.state = .ready("https://\(h)/")
                }
            }.resume()
        }
    }
    static func isPublic(_ reply: Data) -> Bool {
        guard let j = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any], j["Status"] as? Int == 0, let a = j["Answer"] as? [[String: Any]] else { return false }
        return a.contains { $0["type"] as? Int == 1 }
    }
}
