// The parts that listen: the phone page's server, the temporary address, TSL. Loopback only.
//   net_test                 all checks       net_test serve <page>   the page server alone, prints its port
//   net_test slowname        2.5 min: an address whose name is not public yet is kept (asks the public name services for a name that does not exist)
import Foundation
import Network
enum AppLog { static func info(_ s: String) {} }
func L(_ s: String) -> String { s }
var bad = 0
func check(_ ok: Bool, _ what: String) { if !ok { bad += 1 }; print((ok ? "PASS  " : "FAIL  ") + what) }
/// Runs the main loop until it is so.
@discardableResult func wait(_ s: Double, _ f: () -> Bool = { false }) -> Bool { let t = Date(); while -t.timeIntervalSinceNow < s { if f() { return true }; RunLoop.main.run(until: Date() + 0.01) }; return f() }
signal(SIGPIPE, SIG_IGN)
let args = CommandLine.arguments
let html = args.count > 2 ? try! String(contentsOfFile: args[2], encoding: .utf8) : "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'\">" + String(repeating: "page of the phones ", count: 6400)

let way = "Abcdefgh12345678"        // where the page is
/// One plain request on a socket of its own; the whole answer.
func ask(_ port: UInt16, _ head: String = "", from: String = "", at: String = "/" + way) -> Data {
    let s = socket(AF_INET, SOCK_STREAM, 0); defer { close(s) }
    var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
    var tv = timeval(tv_sec: 6, tv_usec: 0); setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, 16)
    guard withUnsafePointer(to: &a, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, 16) } }) == 0 else { return Data() }
    let q = "GET \(at) HTTP/1.1\r\nHost: x\r\n\(head)\(from.isEmpty ? "" : "CF-Connecting-IP: \(from)\r\n")\r\n"
    _ = q.withCString { send(s, $0, strlen($0), 0) }
    var out = Data(), b = [UInt8](repeating: 0, count: 65536)
    while case let n = recv(s, &b, b.count, 0), n > 0 { out.append(contentsOf: b[0..<n]) }
    return out
}
func code(_ d: Data) -> Int { Int(String(decoding: d.prefix(12).suffix(3), as: UTF8.self)) ?? 0 }
func server() -> (IntercomPageServer, UInt16) {
    let s = IntercomPageServer(html: html, path: way)!; var p: UInt16?
    s.start { p = $0 }; wait(5) { p != nil }; return (s, p ?? 0)
}

if args.count > 2, args[1] == "serve" { let s = server(); print(s.1); fflush(stdout); withExtendedLifetime(s) { RunLoop.main.run() } }

/// A stand-in for the helper: says `words`, then ends or stays. No real address is made.
func helper(_ words: String, stay: Bool, _ use: (IntercomTunnel, () -> Int) -> Void) {
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("hm-helper-\(getpid())"), mark = f.path + ".runs"
    try? FileManager.default.removeItem(atPath: mark)
    try! "#!/bin/sh\necho \"$*\" >> \(mark)\necho '\(words)' >&2\n\(stay ? "exec sleep 600" : "exit 1")\n".write(to: f, atomically: true, encoding: .utf8)
    chmod(f.path, 0o755); IntercomTunnel.useForTests(f)
    let t = IntercomTunnel(html: html, path: way)
    use(t) { (try? String(contentsOfFile: mark, encoding: .utf8))?.split(separator: "\n").count ?? 0 }
    if let a = try? String(contentsOfFile: mark, encoding: .utf8) { check(a.contains("--config") && a.contains("config.yml"), "the helper gets its own empty settings file") }
    t.stop(); wait(0.5); for x in [f.path, mark] { try? FileManager.default.removeItem(atPath: x) }
}
if args.count > 1, args[1] == "slowname" {
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("hm-helper-\(getpid())")
    let mark = f.path + ".runs"
    try! "#!/bin/sh\necho run >> \(mark)\necho 'https://no-such-name-hongmix-test.trycloudflare.com Registered tunnel connection' >&2\nexec sleep 600\n".write(to: f, atomically: true, encoding: .utf8)
    chmod(f.path, 0o755); IntercomTunnel.useForTests(f)
    let t = IntercomTunnel(html: html, path: way); t.start()
    var seen: [String] = []; t.onChange = { seen.append("\(t.state)") }
    wait(150)
    let runs = (try? String(contentsOfFile: mark, encoding: .utf8))?.split(separator: "\n").count ?? 0
    check(runs == 1 && t.state == .making, "an address not known yet after 2.5 min is kept: helper started \(runs) time(s), \(t.state) \(seen)")
    t.stop(); wait(3); for x in [f.path, mark] { try? FileManager.default.removeItem(atPath: x) }
    exit(bad == 0 ? 0 : 1)
}

do {        // the page server
    let (s, p) = server()
    let one = ask(p), z = ask(p, "Accept-Encoding: gzip\r\n")
    check(code(one) == 200 && one.count > html.utf8.count, "the page comes")
    check([way, "", way + "/", way.lowercased(), "index.html", "favicon.ico"].map { code(ask(p, at: "/" + $0)) } == [200, 404, 404, 404, 404, 404] && code(ask(p, at: "/\(way)?utm=1")) == 200, "only at its own path")
    let text = String(decoding: z.prefix(900), as: UTF8.self)
    check(code(z) == 200 && text.contains("Content-Encoding: gzip") && z.count < one.count / 2, "packed when the browser takes it: \(z.count) instead of \(one.count) bytes")
    if text.contains("gzip"), let r = z.range(of: Data("\r\n\r\n".utf8)) {
        let u = Process(), i = Pipe(), o = Pipe(); u.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip"); u.standardInput = i; u.standardOutput = o; try! u.run()
        DispatchQueue.global().async { i.fileHandleForWriting.write(z[r.upperBound...]); try? i.fileHandleForWriting.close() }
        check(o.fileHandleForReading.readDataToEndOfFile() == Data(html.utf8), "and it unpacks to the same page")
    }
    // a flood from one place
    let lock = NSLock(); var pages = 0, bytes = 0, tries = 0; let t = Date()
    DispatchQueue.concurrentPerform(iterations: 8) { _ in
        while -t.timeIntervalSinceNow < 5 { let d = ask(p, from: "192.0.2.1"); lock.withLock { tries += 1; bytes += d.count; if code(d) == 200 { pages += 1 } } }
    }
    check(pages <= 32 && bytes < 32 * one.count + tries * 1500, "a flood for 5 s: \(tries) questions, \(pages) pages, \(bytes / 1024) KB")
    // in the middle of such a flood 20 people open the link
    let q = DispatchQueue(label: "crowd", attributes: .concurrent), g = DispatchGroup(); var inAfter: [Double] = [], on = true; let t2 = Date()
    q.async { while lock.withLock({ on }) { _ = ask(p, from: "192.0.2.1") } }
    for i in 0..<20 { q.async(group: g) {
        while -t2.timeIntervalSinceNow < 60 { if code(ask(p, from: "198.51.100.\(i)")) == 200 { lock.withLock { inAfter.append(-t2.timeIntervalSinceNow) }; return }; Thread.sleep(forTimeInterval: .random(in: 1.5...4.5)) } } }
    g.wait(); lock.withLock { on = false }
    check(inAfter.count == 20, "20 people during a flood: \(inAfter.count) have the page, the last after \(Int(inAfter.max() ?? 0)) s")
    wait(0.3); s.stop()
    let (s2, p2) = server(); let t3 = Date(); inAfter = []
    for _ in 0..<20 { q.async(group: g) {
        while -t3.timeIntervalSinceNow < 60 { if code(ask(p2, from: "203.0.113.7")) == 200 { lock.withLock { inAfter.append(-t3.timeIntervalSinceNow) }; return }; Thread.sleep(forTimeInterval: .random(in: 1.5...4.5)) } } }
    g.wait(); check(inAfter.count == 20 && inAfter.max()! < 20, "20 people behind one router at the same moment: \(inAfter.count) have it, the last after \(Int(inAfter.max() ?? 0)) s"); s2.stop()
}

do {        // two addresses that never stop
    let q = DispatchQueue(label: "two", attributes: .concurrent), g = DispatchGroup(), lock = NSLock()
    for (what, at) in [("without an invitation", "/"), ("with one", "/" + way)] {
        let (s, p) = server(); var on = true, n = 0, last = 0.0, inside = 0
        for a in ["192.0.2.1", "192.0.2.2"] { q.async { while lock.withLock({ on }) { _ = ask(p, from: a, at: at); lock.withLock { n += 1 }; usleep(20000) } } }
        wait(12); let t = Date()
        for i in 0..<8 { q.async(group: g) { while -t.timeIntervalSinceNow < 40 { if code(ask(p, from: "198.51.100.\(i)")) == 200 { lock.withLock { inside += 1; last = max(last, -t.timeIntervalSinceNow) }; return }; usleep(500_000) } } }
        g.wait(); lock.withLock { on = false }; wait(0.2); s.stop()
        check(inside == 8 && last < (at == "/" ? 1 : 12), "two addresses asking all the time \(what) (\(n) times): 8 phones have the page, the last after \(String(format: "%.1f", last)) s")
    }
    let (s, p) = server()
    let v6 = (0..<60).filter { code(ask(p, from: "2001:db8::\(String(1 + $0, radix: 16)):0:0:1")) == 200 }.count
    check(v6 <= 21, "one IPv6 network written with a zero group, 60 addresses: \(v6) pages"); check(code(ask(p, from: "2001:db8:0:1::1")) == 200, "the next network has its own")
    let K = IntercomPageGate.sender
    check(Set(["2001:db8::1", "2001:db8:0:0:5::1", "2001:db8::7:0:0:1", "2001:DB8:0::ffff"].map(K)).count == 1 && K("2001:db8:0:1::1") != K("2001:db8::1") && K("::ffff:192.0.2.1") == K("192.0.2.1") && K("192.0.2.2") != K("192.0.2.1") && K("x") == K("1.2.3.4.5"), "one network however it is written, others apart")
    var texts = 0, empty = 0; let t = Date()
    DispatchQueue.concurrentPerform(iterations: 8) { _ in while -t.timeIntervalSinceNow < 2 { let d = ask(p, from: "192.0.2.9"); if code(d) == 429 { lock.withLock { if d.range(of: Data("\r\n\r\n".utf8)).map({ $0.upperBound < d.endIndex }) == true { texts += 1 } else { empty += 1 } } } } }
    check(texts <= 160 && empty > 100, "far too many questions: \(texts) answers with text, \(empty) without")
    s.move("NewPath123456789"); wait(0.2); let old = code(ask(p)), first = code(ask(p, from: "203.0.113.1", at: "/NewPath123456789"))      // 429 while the flood above is still being paid for
    check(old == 404 && [200, 429].contains(first) && wait(3) { code(ask(p, from: "203.0.113.1", at: "/NewPath123456789")) == 200 }, "a new path: the old one is dead at once (\(old)), the new one answers (\(first)), the server stays"); s.stop()
}

do {        // TSL from many senders
    let link = TSLLink(); var updates = 0; link.onChange = { updates += 1 }
    let port = 20000 + Int(getpid()) % 20000; link.start(port: port, redIsFirst: true); wait(0.5)
    func v31(_ a: Int, _ red: Bool) -> [UInt8] { [UInt8(0x80 + a), red ? 1 : 0] + Array("CAM".utf8) + [UInt8](repeating: 32, count: 13) }
    var socks: [Int32] = []
    func sender() -> Int32 {
        let s = socket(AF_INET, SOCK_DGRAM, 0); var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = in_port_t(port).bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, 16) } }; socks.append(s); return s
    }
    for i in 0..<32 { _ = send(sender(), v31(i, false), 18, 0); wait(0.01) }
    wait(0.5); check(link.tallies.count == 32, "32 senders: \(link.tallies.count) addresses")
    let late = sender(); _ = send(late, v31(99, true), 18, 0); wait(0.5)
    check(link.tallies[99]?.tally == .program, "the 33rd sender is heard")
    updates = 0; let t = Date(); var n = 0
    while -t.timeIntervalSinceNow < 2 { for _ in 0..<20 { n += 1; _ = send(late, v31(99, n % 2 == 1), 18, 0) }; RunLoop.main.run(until: Date() + 0.002) }
    if n % 2 == 0 { _ = send(late, v31(99, true), 18, 0) }
    wait(0.3); check(updates <= 62, "\(n) messages in 2 s: \(updates) updates of the window"); check(link.tallies[99]?.tally == .program, "and the last one counts")
    let t4 = Date(); updates = 0; _ = send(late, v31(99, false), 18, 0); wait(1) { updates > 0 }; check(-t4.timeIntervalSinceNow < 0.1, "a single change is there at once (\(Int(-t4.timeIntervalSinceNow * 1000)) ms)")
    // after half a minute of silence
    let peers = { () -> Int in (Mirror(reflecting: link).children.first { $0.label == "peers" }?.value as? any Collection)?.count ?? -1 }
    // on air by changes only (red, off, red), and never another word
    let quiet = sender(); for (i, r) in [true, false, true].enumerated() { _ = send(quiet, v31(50, r), 18, 0); wait(i == 2 ? 0 : 0.7) }
    // every camera's state again on each cut, seven cuts in 24 s, then nothing for 34 s
    let dump = sender(); for i in 0..<7 { _ = send(dump, v31(51, true), 18, 0); _ = send(dump, v31(52, i % 2 == 1), 18, 0); if i < 6 { wait(4) } }
    // TCP: closed properly after 6 idle seconds; cut and not back; cut and back
    func stream() -> Int32 {
        let s = socket(AF_INET, SOCK_STREAM, 0); var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = in_port_t(port).bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, 16) } }; return s
    }
    func cut(_ s: Int32) { var l = linger(l_onoff: 1, l_linger: 0); setsockopt(s, SOL_SOCKET, SO_LINGER, &l, socklen_t(MemoryLayout<linger>.size)); close(s) }
    let c1 = stream(); _ = send(c1, v31(60, true), 18, 0); wait(6); close(c1); wait(0.5); check(link.tallies[60]?.tally == .program, "TCP closed properly after 6 idle seconds: still on air (\(link.tallies[60]?.tally.rawValue ?? "-"))")
    let c2 = stream(); _ = send(c2, v31(61, true), 18, 0); wait(0.5); cut(c2); wait(2); let c3 = stream(); wait(5); check(link.tallies[61]?.tally == .program, "TCP cut, back in 2 s: still on air"); close(c3)
    let c4 = stream(); _ = send(c4, v31(62, true), 18, 0); wait(0.5); cut(c4); wait(3); let at3 = link.tallies[62]?.tally; wait(4); check(at3 == .program && link.tallies[62]?.tally == .unknown, "TCP cut and not back: red for 5 s, then unknown")
    let tt = Date(); while -tt.timeIntervalSinceNow < 34 { _ = send(late, v31(99, false), 18, 0); wait(1) }
    check(link.tallies[51]?.tally == .program, "every camera on each cut, then 34 s without a cut: still on air (\(link.tallies[51]?.tally.rawValue ?? "-"))"); check(link.tallies[60]?.tally == .program, "and the closed TCP one too")
    check(peers() == 1, "senders silent for 30 s are forgotten: \(peers()) left"); check(link.tallies[5]?.tally == .idle, "what one that only reports changes said stays"); check(link.tallies[50]?.tally == .program, "red, off, red, then 34 s without a word: still on air (\(link.tallies[50]?.tally.rawValue ?? "-"))")
    // the switch: per host, a new port for every packet
    link.unknownWhenSilent(true); let t5 = Date()
    while -t5.timeIntervalSinceNow < 33 { let s = sender(); _ = send(s, v31(70, true), 18, 0); wait(1); close(socks.removeLast()) }
    check(link.tallies[70]?.tally == .program && link.tallies[50]?.tally == .program, "switch on, a new port for every packet: on air after 33 s, and all others of this host")
    wait(27); let before = link.tallies[70]?.tally; wait(6); check(before == .program && link.tallies[70]?.tally == .unknown && link.tallies[50]?.tally == .unknown, "then silence: unknown after 30 s"); check(abs((link.quiet ?? 0) - 34) < 2, "last signal \(Int(link.quiet ?? -1)) s ago")
    link.stop(); wait(0.2); check(link.quiet == nil, "stopped: no last signal"); socks.forEach { close($0) }
}
do {        // the helper is started seldom
    var r = IntercomHelperRules(); var at: [Double] = []; var t = 0.0
    while t < 3600 { let w = r.wait(t); if w > 0 { t += w } else { r.started(t); at.append(t); t += 1 } }
    check(at.allSatisfy { a in at.filter { $0 >= a && $0 < a + 600 }.count <= 3 } && at.count == 18, "helper starts in an hour of failures: \(at.count), never more than 3 in 10 min")
    r = IntercomHelperRules(); var p: [Double] = []; for _ in 0..<4 { r.refuse(1000); p.append(r.wait(1000) / 60) }; check(p == [5, 10, 20, 20], "refused by Cloudflare: again after \(p) min")
    r.worked(); r.refuse(9000); check(r.wait(9000) == 300, "after one that worked it starts at 5 min again")
    check(IntercomTunnel.isRefused("ERR quick tunnel provisioning failed with status 429") && !IntercomTunnel.isRefused("status 200 id 4290"), "the refusal is recognised")
    IntercomTunnel.rules = .init()
    helper("quick tunnel provisioning failed with status 429", stay: false) { t, runs in
        t.start(); wait(12); check(runs() == 1 && t.state == .limited && abs((t.next?.timeIntervalSinceNow ?? 0) - 290) < 8, "refused: asked \(runs()) time(s) in 12 s, \(t.state), next in \(Int(t.next?.timeIntervalSinceNow ?? 0)) s")
        t.stop(); t.start(); wait(3); check(runs() == 1 && t.state == .limited, "pressing again does not get round it")
    }
    IntercomTunnel.rules = .init()
    helper("quick tunnel provisioning failed with status 429", stay: true) { t, runs in
        t.start(); wait(6); let l = Process(), o = Pipe(); l.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); l.arguments = ["-P", "\(getpid())", "sh"]; l.standardOutput = o; try! l.run(); l.waitUntilExit()
        let left = String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").count
        check(runs() == 1 && t.state == .limited && (t.next?.timeIntervalSinceNow ?? 0) > 200 && left == 0, "refused by a helper that does not end: \(t.state), \(left) still running, next in \(Int(t.next?.timeIntervalSinceNow ?? 0)) s")
    }
    IntercomTunnel.rules = .init()
    helper("starting", stay: true) { t, runs in for _ in 0..<5 { t.start(); wait(0.4) }; check(runs() == 1, "asked for an address 5 times: helper started \(runs()) time") }
    IntercomTunnel.rules = .init()
    helper("crash", stay: false) { t, runs in t.start(); wait(25); check(runs() == 3 && t.state == .failed && (t.next?.timeIntervalSinceNow ?? 0) > 400, "a helper that keeps ending: \(runs()) starts, then a pause of \(Int(t.next?.timeIntervalSinceNow ?? 0)) s") }
    IntercomTunnel.rules = .init()
}
print(bad == 0 ? "PASS: listening parts" : "FAILED: \(bad)"); exit(bad == 0 ? 0 : 1)
