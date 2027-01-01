import Foundation
import Network
import CoreVideo
import os

// Loopback (port 18260): the page's live picture and drawing socket opened and closed 200 times give their request slot
// back; a new link and "off" close every open one; a clip download goes on from any byte. The real TelestratorRemote,
// TeleSocket, TeleDownload, WebStreamHub and ConnectionSlots; the small server here does what ControlAPI's does.

// MARK: stand-ins for the app
enum AppLog { static func info(_ s: String) {}; static func warn(_ s: String) {}; static func error(_ s: String) {} }
enum APIAccess {
    static func host(of c: NWConnection) -> String? { if case let .hostPort(h, _) = c.endpoint { return "\(h)" }; return nil }
    static func permits(_ c: NWConnection) -> Bool { true }
}
enum TalentAccess { static func keyMatches(_ a: String?, token: String) -> Bool { a == token } }
enum PrompterRemote { static func link(_ p: String) -> String { p } }
enum TelestratorPage { static func html() -> String { "page" } }
final class SwitcherEngine {}
enum WebRemote {
    static func thumbBuffer(_ q: [String: String], _ e: SwitcherEngine) -> CVPixelBuffer? {
        var b: CVPixelBuffer?; CVPixelBufferCreate(nil, 64, 36, kCVPixelFormatType_32BGRA, nil, &b); return b
    }
}
final class Telestrator {
    static let shared = Telestrator()
    static var clip = URL(fileURLWithPath: "/dev/null")
    static func files(_ id: UUID) -> TeleFiles { TeleFiles(dir: clip.deletingLastPathComponent()) }
    func take(_ s: TeleSocket) {}; func gone(_ s: TeleSocket) {}; func handle(_ m: TeleMessage) {}; func begin() {}
}
final class TelePlayer { static let shared = TelePlayer(); func apply(_ m: TeleMessage, hold: @escaping ([Double]) -> Void) {} }

// MARK: the server
let port: UInt16 = 18260, queue = DispatchQueue(label: "srv")
var slots = APIRules.ConnectionSlots(), taken = Set<ObjectIdentifier>()
func inUse() -> Int { queue.sync { taken.count } }
func release(_ id: ObjectIdentifier) { slots.release(id); taken.remove(id) }
let listener = try! NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
listener.newConnectionHandler = { conn in
    let slot = ObjectIdentifier(conn)
    guard slots.take(slot, peer: "test") else { conn.cancel(); return }      // "test": the 32 of another device
    taken.insert(slot)
    conn.stateUpdateHandler = { st in
        switch st {
        case .failed: conn.cancel()
        case .cancelled: release(slot); conn.stateUpdateHandler = nil
        default: break
        }
    }
    conn.start(queue: queue)
    conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { d, _, _, _ in
        guard let d, let text = String(data: d, encoding: .utf8) else { return conn.cancel() }
        let lines = text.components(separatedBy: "\r\n"), target = lines[0].split(separator: " ")[1]
        var h: [String: String] = [:]
        for l in lines.dropFirst() { if let i = l.firstIndex(of: ":") { h[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) } }
        let parts = target.split(separator: "?"), query = parts.count > 1 ? parts[1].split(separator: "&") : []
        let q = Dictionary(query.map { kv -> (String, String) in let p = kv.split(separator: "="); return (String(p[0]), p.count > 1 ? String(p[1]) : "") }, uniquingKeysWith: { a, _ in a })
        TelestratorRemote.handle(conn, String(parts[0]), q, headers: h, queue: queue,
                                 handOver: { release(slot); conn.stateUpdateHandler = nil }) { status, _, body, _ in
            conn.send(content: Data("HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body, completion: .contentProcessed { _ in conn.cancel() })
        }
    }
}

// MARK: the client
var failed = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failed += 1 } }
final class Client {
    let c = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
    let closed = DispatchSemaphore(value: 0)
    private let first = DispatchSemaphore(value: 0), q = DispatchQueue(label: "cli")
    private var got = Data()
    var data: Data { q.sync { got } }
    init(_ target: String, _ headers: String = "") {
        c.start(queue: q)
        c.send(content: Data("GET \(target) HTTP/1.1\r\n\(headers)\r\n".utf8), completion: .contentProcessed { _ in })
        read()
    }
    private func read() {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [self] d, _, done, err in
            if let d { if got.isEmpty { first.signal() }; got.append(d) }
            if done || err != nil { first.signal(); closed.signal(); c.cancel() } else { read() }
        }
    }
    func answer() -> String { _ = first.wait(timeout: .now() + 5); return String(decoding: data.prefix(15), as: UTF8.self) }
    func isClosed(_ s: Double = 3) -> Bool { closed.wait(timeout: .now() + s) == .success }
}
func settle(_ ok: () -> Bool) -> Bool { for _ in 0..<200 { if ok() { return true }; usleep(10_000) }; return ok() }

let engine = SwitcherEngine()
WebStreamHub.shared.engine = engine
listener.start(queue: queue)
usleep(200_000)
let key = TelestratorRemote.newToken()
let ws = "Upgrade: websocket\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"
func live() -> Client { Client("/telestrator/live?key=\(TelestratorRemote.token)") }
func sock() -> Client { Client("/telestrator/ws?key=\(TelestratorRemote.token)", ws) }

WebFeature.telestrator.set(true)
check(Client("/telestrator?key=\(key)").answer().contains("404"), "no input and window never opened: the page does not answer")
let inputObject = NSObject(), input = ObjectIdentifier(inputObject)
TelestratorRemote.input(input, on: true)
check(Client("/telestrator?key=\(key)").answer().contains("200"), "with an input it answers")
TelestratorRemote.input(input, on: false)
check(Client("/telestrator?key=\(key)").answer().contains("404"), "input removed: off again")
TelestratorRemote.windowOpened()
check(Client("/telestrator?key=\(key)").answer().contains("200"), "window opened: answers")

for (name, make) in [("/live", live), ("/ws", sock)] {
    var good = 0
    for _ in 0..<200 {
        let c = make()
        if c.answer().contains(name == "/ws" ? "101" : "200") { good += 1 }
        c.c.cancel()
    }
    check(good == 200 && settle { inUse() == 0 }, "\(name) opened and closed 200 times: \(good) served, slots in use \(inUse())")
    check(settle { TelestratorRemote.openCount == 0 } && settle { WebStreamHub.shared.viewerCount == 0 }, "\(name): nothing left open")
}
for (what, act) in [("new link", { _ = TelestratorRemote.newToken() }), ("link off", { WebFeature.telestrator.set(false) })] {
    let open = [live(), sock(), sock()]        // the second socket stands for a displaced screen: never closed by the app before
    _ = open.map { $0.answer() }
    TelestratorRemote.sweep()
    check(TelestratorRemote.openCount == 3, "\(what): all stay open before it")
    act(); TelestratorRemote.sweep()
    check(open.allSatisfy { $0.isClosed() } && settle { inUse() == 0 && WebStreamHub.shared.viewerCount == 0 }, "\(what): every socket and live picture closed")
}
WebFeature.telestrator.set(true)

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tele-links-\(getpid())")
try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let bytes = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
Telestrator.clip = dir.appendingPathComponent("tablet.mp4"); try! bytes.write(to: Telestrator.clip)
func get(_ headers: String = "") -> (String, Data) {
    let c = Client("/telestrator/clip?key=\(TelestratorRemote.token)&id=\(UUID().uuidString)", headers)
    _ = c.isClosed(10)
    let d = c.data
    guard let r = d.range(of: Data("\r\n\r\n".utf8)) else { return ("", Data()) }
    return (String(decoding: d[..<r.lowerBound], as: UTF8.self), Data(d[r.upperBound...]))
}
let all = get(), rest = get("Range: bytes=1234567-\r\n"), past = get("Range: bytes=3000000-\r\n")
check(all.0.contains("200 OK") && all.1 == bytes, "clip download: whole file")
check(rest.0.contains("206") && rest.0.contains("Content-Range: bytes 1234567-2999999/3000000") && rest.1 == bytes.dropFirst(1_234_567), "clip download: goes on from any byte")
check(past.0.contains("416") && settle { inUse() == 0 }, "past the end refused; slots in use \(inUse())")
try? FileManager.default.removeItem(at: dir)
UserDefaults.standard.removeObject(forKey: TelestratorRemote.tokenKey); UserDefaults.standard.removeObject(forKey: WebFeature.telestrator.key)
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED"); exit(failed == 0 ? 0 : 1)
