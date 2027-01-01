import Foundation
setvbuf(stdout, nil, _IOLBF, 0)      // a test that ends early still shows how far it came
// The router's part (IntercomDoors) against pretend routers on this Mac: what is asked, what is closed, and what a bad answer may do. Nothing leaves this Mac.
var bad = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "PASS: " : "FAIL: ") + what); if !ok { bad += 1 } }
/// Main thread keeps answering while it waits.
func until(_ s: Double, _ f: () -> Bool) -> Bool { let e = Date().addingTimeInterval(s); while Date() < e { if f() { return true }; RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }; return f() }

final class Router {
    var outside = "203.0.113.7", taken = Set<Int>(), refuse = 0, place = "", control = "/ctl", keepOpen = false
    private(set) var asked: [String] = [], maps: [Int: String] = [:], port: UInt16 = 0
    private var udp: Int32 = -1, tcp: Int32 = -1; private let lock = NSLock()
    init() {
        // one number for both sides: if another program has it on the TCP side, the next one
        for _ in 0..<50 {
            udp = socket(AF_INET, SOCK_DGRAM, 0); tcp = socket(AF_INET, SOCK_STREAM, 0); port = 0; var ok = true
            for s in [udp, tcp] {
                var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1"); a.sin_port = port.bigEndian
                withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { ok = bind(s, $0, 16) == 0 && ok } }
                var l = socklen_t(16); withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(s, $0, &l) } }
                port = UInt16(bigEndian: a.sin_port)
            }
            if ok { break }; close(udp); close(tcp); port = 0
        }
        guard port != 0 else { print("FAIL: no free port for the pretend router"); exit(1) }
        listen(tcp, 8)
        Thread.detachNewThread { [self] in while true { var b = [UInt8](repeating: 0, count: 2048), a = sockaddr(), l = socklen_t(16)
            guard recvfrom(udp, &b, 2048, 0, &a, &l) > 0 else { return }
            let r = Array("HTTP/1.1 200 OK\r\nLOCATION: \(place.isEmpty ? "http://127.0.0.1:\(port)/d.xml" : place)\r\n\r\n".utf8); sendto(udp, r, r.count, 0, &a, l) } }
        Thread.detachNewThread { [self] in while true { let c = accept(tcp, nil, nil); guard c >= 0 else { return }; answer(c); if !keepOpen { close(c) } } }
    }
    private func answer(_ c: Int32) {
        var t = "", b = [UInt8](repeating: 0, count: 8192)
        while !t.contains("\r\n\r\n") || t.hasPrefix("POST") && !t.contains("</s:Envelope>") { let n = recv(c, &b, 8192, 0); if n <= 0 { return }; t += String(decoding: b[0..<n], as: UTF8.self) }
        func v(_ k: String) -> String { IntercomDoors.between(t, "<\(k)>", "</\(k)>") ?? "" }
        var code = 200, body = ""
        lock.lock(); defer { lock.unlock() }
        if t.hasPrefix("GET") { body = "<root><service><serviceType>urn:schemas-upnp-org:service:Layer3Forwarding:1</serviceType><controlURL>/no</controlURL></service><service><serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType><controlURL>\(control)</controlURL></service></root>" }
        else if t.contains("#GetExternalIPAddress") { body = "<NewExternalIPAddress>\(outside)</NewExternalIPAddress>" }
        else if t.contains("#AddPortMapping") {
            asked.append(v("NewInternalPort") + ">" + v("NewExternalPort") + " " + v("NewLeaseDuration") + " " + v("NewProtocol")); let o = Int(v("NewExternalPort")) ?? 0
            if refuse > 0 || taken.contains(o) { code = 500; body = "<errorCode>\(refuse > 0 ? refuse : 718)</errorCode>" } else { maps[o] = v("NewInternalClient") + ":" + v("NewInternalPort") }
        } else if t.contains("#DeletePortMapping") { maps[Int(v("NewExternalPort")) ?? 0] = nil }
        let r = Array("HTTP/1.1 \(code) X\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8); send(c, r, r.count, 0)
    }
    func now() -> ([Int: String], [String]) { lock.lock(); defer { lock.unlock() }; return (maps, asked) }
}
func make(_ r: Router) -> (IntercomDoors, () -> IntercomDoors.State, () -> [String]) {
    let d = IntercomDoors(pretend: ("127.0.0.1", r.port)); var s = IntercomDoors.State.off, o: [String] = []
    d.onChange = { s = $0 }; d.onOpen = { o.append("\($0) \($1) \($2)") }; d.start(); return (d, { s }, { o })
}

do { let r = Router(); r.taken = [41002]; let (d, s, o) = make(r)
    check(until(3) { s() == .open }, "a router that answers is ready")
    d.open("a", port: 41001); d.open("b", port: 41002); d.open("low", port: 80); d.open("a", port: 41009)
    check(until(3) { o().count == 2 } && r.now().0.count == 2, "two ways, a low port and a second one of the same name are not asked for")
    guard o().count == 2 else { print("FAIL: ways opened: \(o()), state \(s()), asked \(r.now().1)"); exit(1) }
    check(o()[0] == "a 203.0.113.7 41001" && r.now().0[41001] == "127.0.0.1:41001", "the same number outside, only to this Mac")
    let other = Int(o()[1].split(separator: " ")[2]) ?? 0
    check(other != 41002 && r.now().0[other] == "127.0.0.1:41002", "a number that is taken: another one, and the phone gets to know it")
    check(r.now().1.allSatisfy { $0.hasSuffix(" 3600 UDP") }, "only UDP, and the router forgets it after an hour")
    d.close("a"); check(until(3) { r.now().0.count == 1 }, "closed with its connection")
    d.open("c", port: 41003); _ = until(3) { r.now().0.count == 2 }
    d.stop(wait: true); check(r.now().0.isEmpty, "quitting closes every way"); check(until(1) { s() == .off }, "off") }
do { let r = Router(); r.outside = "100.70.1.2"; let (d, s, _) = make(r); check(until(3) { s() == .inside }, "another router in front: said so"); d.open("a", port: 41001); usleep(300_000); check(r.now().1.isEmpty, "and nothing is opened there"); d.stop() }
do { let r = Router(); r.refuse = 725; let (d, s, o) = make(r); _ = until(3) { s() == .open }; for i in 0..<7 { d.open("\(i)", port: 41000 + i) }
    check(until(3) { s() == .silent } && o().isEmpty && r.now().1.count == 5, "only ways that stay for ever: none is opened, and it is not asked again and again (\(r.now().1.count))"); d.stop() }
do { let r = Router(); r.place = "http://203.0.113.9/d.xml"; let (d, s, _) = make(r); check(until(5) { s() == .silent }, "a description somewhere else is not opened"); d.stop() }
do { let r = Router(); r.control = "http://203.0.113.9/ctl"; let (d, s, _) = make(r); check(until(3) { s() == .silent }, "a control address somewhere else is not used"); d.stop() }
do { let r = Router(); r.keepOpen = true; let t = Date(); let (d, s, _) = make(r); check(until(3) { s() == .open } && Date().timeIntervalSince(t) < 1, "a router that keeps the line open costs no time"); d.stop() }
do { let r = Router(); r.outside = "<x>"; let (d, s, _) = make(r); check(until(3) { s() == .silent }, "nonsense for an address"); d.stop() }
for (a, want) in ["8.8.8.8": true, "10.0.0.1": false, "192.168.0.1": false, "172.20.1.1": false, "172.32.1.1": true, "100.64.0.1": false, "100.128.0.1": true, "169.254.1.1": false, "0.0.0.0": false, "1.2.3": false, "224.0.0.1": false] { if IntercomDoors.isPublic(a) != want { check(false, "public \(a)") } }
if let g = IntercomDoors.gateway() { check(IntercomDoors.isAddress(g) && IntercomDoors.address(toward: g) != nil, "the system knows its router and this Mac's address there") }
print(bad == 0 ? "PASS: doors" : "FAILED: \(bad)"); exit(bad == 0 ? 0 : 1)
