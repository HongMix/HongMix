import Foundation

/// Asks the router (UPnP) to let phones on other networks in directly. Mobile networks often change the port for every other end; then the two
/// ends never find each other and everything goes over a far relay: 600 ms and more there and back instead of 30 to 60 (measured over LTE).
/// Each way leads to one port of a connection that exists right now. It is closed with the connection, and the router forgets it by itself
/// after an hour if HongMix is gone. What comes through is still sealed, and useless without an invitation. A router that does not answer
/// changes nothing: the relay stays the second way.
final class IntercomDoors {
    enum State: String { case off, asking, open, silent, inside }        // silent = no answer or refused, inside = another router is in front of this one
    /// On the main thread.
    var onChange: ((State) -> Void)?
    /// The way is open: id, the address and the port the internet sees. On the main thread.
    var onOpen: ((String, String, Int) -> Void)?

    private struct Router { let gateway: String, me: String, control: URL, service: String, outside: String }
    private struct Way { let port: Int, outside: Int; var renewed: Date }
    private let q = DispatchQueue(label: "hongmix.intercom.doors", qos: .userInitiated)
    private var on = false, router: Router?, askedAt = Date.distantPast, ways: [String: Way] = [:], timer: DispatchSourceTimer?, refused = 0
    private var state = State.off { didSet { if state != oldValue { let s = state; DispatchQueue.main.async { self.onChange?(s) } } } }
    static let most = 240, lease = 3600
    /// Tests only: a pretend router (its address, the port of its search) instead of the real one.
    private let pretend: (address: String, port: UInt16)?

    init(pretend: (address: String, port: UInt16)? = nil) { self.pretend = pretend }

    func start() {
        q.async {
            guard !self.on else { return }
            self.on = true; self.refused = 0; self.askedAt = .distantPast
            self.find()
            let t = DispatchSource.makeTimerSource(queue: self.q)
            t.schedule(deadline: .now() + 60, repeating: 60, leeway: .seconds(5))
            t.setEventHandler { [weak self] in self?.minute() }
            t.resume(); self.timer = t
        }
    }

    /// Closes every way. `wait` only when the app quits: a second at most.
    func stop(wait: Bool = false) {
        let done = DispatchSemaphore(value: 0)
        q.async {
            defer { done.signal() }
            guard self.on else { return }
            self.on = false
            self.timer?.cancel(); self.timer = nil
            let until = Date().addingTimeInterval(wait ? 1 : 20)
            for id in Array(self.ways.keys) where Date() < until { self.shut(id, timeout: wait ? 0.3 : 2) }
            self.ways = [:]; self.router = nil; self.state = .off
        }
        if wait { _ = done.wait(timeout: .now() + 1.2) }
    }

    func open(_ id: String, port: Int) {
        guard (1024...65535).contains(port), id.count <= 64 else { return }
        q.async {
            guard self.on, self.ways[id] == nil, self.ways.count < Self.most else { return }
            if self.router == nil || self.moved() { self.find() }
            guard let r = self.router else { return }
            // the same number outside if it is free: that is the one the phone has been told already
            for out in [port, Int.random(in: 20000...60000), Int.random(in: 20000...60000)] {
                let code = self.map(r, port, out)
                if code == 0 {
                    self.refused = 0
                    self.ways[id] = Way(port: port, outside: out, renewed: Date())
                    DispatchQueue.main.async { self.onOpen?(id, r.outside, out) }
                    return
                }
                if code != 718 { break }                                  // 718 = somebody else has this number
            }
            self.refused += 1
            if self.refused >= 5 { self.router = nil; self.state = .silent }     // it says no every time: not asked again for ten minutes
        }
    }

    func networkChanged() { q.async { if self.on, self.router == nil || self.moved() { self.askedAt = .distantPast; self.minute() } } }

    func close(_ id: String) { q.async { self.shut(id, timeout: 2) } }

    // MARK: On the queue

    private func minute() {
        guard on else { return }
        if router == nil { find(); return }                                       // at most every ten minutes, or at once in another network
        if moved() { ways = [:]; askedAt = .distantPast; find(); return }        // another network: the old router is out of reach and forgets by itself
        for (id, w) in ways where Date().timeIntervalSince(w.renewed) > Double(Self.lease) / 2 {
            if let r = router, map(r, w.port, w.outside) == 0 { ways[id]?.renewed = Date() }
        }
    }

    private func shut(_ id: String, timeout: Double) {
        guard let w = ways.removeValue(forKey: id), let r = router else { return }
        _ = soap(r.control, r.service, "DeletePortMapping", [("NewRemoteHost", ""), ("NewExternalPort", "\(w.outside)"), ("NewProtocol", "UDP")], timeout)
    }

    private func map(_ r: Router, _ port: Int, _ out: Int) -> Int {
        let a = soap(r.control, r.service, "AddPortMapping", [("NewRemoteHost", ""), ("NewExternalPort", "\(out)"), ("NewProtocol", "UDP"), ("NewInternalPort", "\(port)"),
            ("NewInternalClient", r.me), ("NewEnabled", "1"), ("NewPortMappingDescription", "HongMix intercom"), ("NewLeaseDuration", "\(Self.lease)")], 3)
        if a.code == 200 { return 0 }
        // 725 = this router only knows ways that stay for ever. Not wanted: one would be left behind after a crash
        return Self.between(a.text, "<errorCode>", "</errorCode>").flatMap(Int.init) ?? -1
    }

    private var seen = ""
    private func moved() -> Bool { (pretend?.address ?? Self.gateway() ?? "") != seen }

    private func find() {
        guard on, moved() || Date().timeIntervalSince(askedAt) > 600 else { return }
        askedAt = Date(); router = nil
        seen = pretend?.address ?? Self.gateway() ?? ""
        guard !seen.isEmpty else { state = .silent; return }
        state = .asking
        guard let place = search(seen), let me = Self.address(toward: seen) else { state = .silent; return }
        let d = Self.http("GET", place, [], "", 4)
        guard d.code == 200, let found = Self.service(d.text), let control = URL(string: found.control, relativeTo: place)?.absoluteURL, control.host == seen, control.scheme == "http" else { state = .silent; return }
        let ip = Self.between(soap(control, found.type, "GetExternalIPAddress", [], 3).text, "<NewExternalIPAddress>", "</NewExternalIPAddress>") ?? ""
        guard Self.isAddress(ip) else { state = .silent; return }
        guard Self.isPublic(ip) || pretend != nil && ip == "127.0.0.1" else { state = .inside; return }
        router = Router(gateway: seen, me: me, control: control, service: found.type, outside: ip)
        state = .open
    }

    /// Where the router describes itself. Only the router's own answer counts, and only an address on the router.
    private func search(_ gateway: String) -> URL? {
        let s = socket(AF_INET, SOCK_DGRAM, 0); guard s >= 0 else { return nil }; defer { Darwin.close(s) }
        var t = timeval(tv_sec: 0, tv_usec: 200_000); setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        let ends = pretend.map { [($0.address, $0.port)] } ?? [("239.255.255.250", UInt16(1900)), (gateway, UInt16(1900))]
        let end = Date().addingTimeInterval(3); var sent = 0
        while Date() < end {
            if sent < 2, Date() > end.addingTimeInterval(sent == 0 ? -4 : -2) {        // asked twice: a packet can get lost
                sent += 1
                for v in [1, 2] { for (h, p) in ends {
                    let m = Array("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: urn:schemas-upnp-org:device:InternetGatewayDevice:\(v)\r\n\r\n".utf8)
                    var a = Self.end(h, p); _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(s, m, m.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
                } }
            }
            var b = [UInt8](repeating: 0, count: 4096), from = sockaddr_in(), l = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(s, &b, b.count, 0, $0, &l) } }
            guard n > 0, String(cString: inet_ntoa(from.sin_addr)) == gateway else { continue }
            for line in String(decoding: b[0..<n], as: UTF8.self).components(separatedBy: "\r\n") where line.lowercased().hasPrefix("location:") {
                if let u = URL(string: line.dropFirst(9).trimmingCharacters(in: .whitespaces)), u.scheme == "http", u.host == gateway { return u }
            }
        }
        return nil
    }

    private func soap(_ u: URL, _ type: String, _ action: String, _ values: [(String, String)], _ timeout: Double) -> (code: Int, text: String) {
        let v = values.map { "<\($0.0)>\($0.1)</\($0.0)>" }.joined()
        return Self.http("POST", u, ["Content-Type: text/xml; charset=\"utf-8\"", "SOAPAction: \"\(type)#\(action)\""],
            "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:\(action) xmlns:u=\"\(type)\">\(v)</u:\(action)></s:Body></s:Envelope>", timeout)
    }

    // MARK: Small tools

    /// The service that opens ways, and where it listens.
    static func service(_ xml: String) -> (type: String, control: String)? {
        for part in xml.components(separatedBy: "<service>").dropFirst() {
            guard let t = between(part, "<serviceType>", "</serviceType>")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  t.range(of: #"^urn:schemas-upnp-org:service:WAN(IP|PPP)Connection:\d$"#, options: .regularExpression) != nil,
                  let c = between(part, "<controlURL>", "</controlURL>")?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty else { continue }
            return (t, c)
        }
        return nil
    }
    static func between(_ s: String, _ a: String, _ b: String) -> String? {
        guard let x = s.range(of: a), let y = s.range(of: b, range: x.upperBound..<s.endIndex) else { return nil }
        return String(s[x.upperBound..<y.lowerBound])
    }
    static func isAddress(_ s: String) -> Bool { var a = in_addr(); return inet_pton(AF_INET, s, &a) == 1 }
    /// Not behind yet another router (home, or the provider's own).
    static func isPublic(_ s: String) -> Bool {
        let p = s.split(separator: ".").compactMap { Int($0) }; guard p.count == 4, isAddress(s) else { return false }
        return !(p[0] == 0 || p[0] == 10 || p[0] == 127 || p[0] >= 224 || p[0] == 192 && p[1] == 168 || p[0] == 172 && (16...31).contains(p[1]) || p[0] == 169 && p[1] == 254 || p[0] == 100 && (64...127).contains(p[1]))
    }
    private static func end(_ h: String, _ p: UInt16) -> sockaddr_in {
        var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = p.bigEndian; inet_pton(AF_INET, h, &a.sin_addr); return a
    }
    /// This Mac's own address on the way to `h`.
    static func address(toward h: String) -> String? {
        let s = socket(AF_INET, SOCK_DGRAM, 0); guard s >= 0 else { return nil }; defer { Darwin.close(s) }
        var a = end(h, 9), l = socklen_t(MemoryLayout<sockaddr_in>.size)
        guard withUnsafePointer(to: &a, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, l) } }) == 0,
              withUnsafeMutablePointer(to: &a, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(s, $0, &l) } }) == 0 else { return nil }
        return String(cString: inet_ntoa(a.sin_addr))
    }
    /// The router of the network this Mac uses, from the system's own table.
    static func gateway() -> String? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, RTF_GATEWAY], n = 0
        guard sysctl(&mib, 6, nil, &n, nil, 0) == 0, n > 0 else { return nil }
        var b = [UInt8](repeating: 0, count: n + 1024); n = b.count
        guard sysctl(&mib, 6, &b, &n, nil, 0) == 0 else { return nil }
        return b.withUnsafeBytes { raw in
            var at = 0
            while at + MemoryLayout<rt_msghdr>.size <= n {
                let h = raw.loadUnaligned(fromByteOffset: at, as: rt_msghdr.self), len = Int(h.rtm_msglen); if len == 0 { break }
                let first = at + MemoryLayout<rt_msghdr>.size
                if h.rtm_flags & RTF_GATEWAY != 0, h.rtm_flags & RTF_IFSCOPE == 0, h.rtm_addrs & (RTA_DST | RTA_GATEWAY) == RTA_DST | RTA_GATEWAY, first + 16 <= n {
                    let dst = raw.loadUnaligned(fromByteOffset: first, as: sockaddr_in.self), step = max(4, (Int(raw[first]) + 3) & ~3)
                    if dst.sin_addr.s_addr == 0, first + step + 16 <= n, raw[first + step + 1] == UInt8(AF_INET) {
                        return String(cString: inet_ntoa(raw.loadUnaligned(fromByteOffset: first + step, as: sockaddr_in.self).sin_addr))
                    }
                }
                at += len
            }
            return nil
        }
    }
    /// One question to the router. A plain socket: macOS lets apps ask no unsealed addresses otherwise, and routers know no other.
    static func http(_ method: String, _ u: URL, _ head: [String], _ body: String, _ timeout: Double) -> (code: Int, text: String) {
        guard let h = u.host, isAddress(h) else { return (0, "") }
        let s = socket(AF_INET, SOCK_STREAM, 0); guard s >= 0 else { return (0, "") }; defer { Darwin.close(s) }
        let until = Date().addingTimeInterval(timeout); var one: Int32 = 1; setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, 4)
        _ = fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK)
        func ready(_ e: Int32) -> Bool { var p = pollfd(fd: s, events: Int16(e), revents: 0); return poll(&p, 1, Int32(max(0, until.timeIntervalSinceNow * 1000))) == 1 }
        var a = end(h, UInt16(exactly: u.port ?? 80) ?? 80)
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard ready(POLLOUT) else { return (0, "") }
        let path = (u.path.isEmpty ? "/" : u.path(percentEncoded: true)) + (u.query(percentEncoded: true).map { "?" + $0 } ?? "")
        var out = Array(([method + " " + path + " HTTP/1.1", "Host: \(h):\(u.port ?? 80)", "Connection: close", "Content-Length: \(body.utf8.count)"] + head).joined(separator: "\r\n").utf8) + Array("\r\n\r\n".utf8) + Array(body.utf8)
        while !out.isEmpty { guard ready(POLLOUT) else { return (0, "") }; let n = send(s, out, out.count, 0); if n > 0 { out.removeFirst(n) } else if errno != EAGAIN { return (0, "") } }
        var all = [UInt8](), b = [UInt8](repeating: 0, count: 16384)
        while all.count < 262_144, ready(POLLIN) {
            let n = recv(s, &b, b.count, 0); if n == 0 { break }; if n < 0 { if errno == EAGAIN { continue }; break }
            all += b[0..<n]
            // some routers keep the line open: enough when all that was announced is here
            if let e = Data(all).range(of: Data("\r\n\r\n".utf8)), let l = between(String(decoding: all[0..<e.upperBound], as: UTF8.self).lowercased() + "\r\n", "content-length:", "\r\n").flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }), all.count >= e.upperBound + l { break }
        }
        let t = String(decoding: all, as: UTF8.self), first = t.split(separator: "\r\n", maxSplits: 1).first?.split(separator: " ") ?? []
        return (first.count > 1 && first[0].hasPrefix("HTTP/") ? Int(first[1]) ?? 0 : 0, t)
    }
}
