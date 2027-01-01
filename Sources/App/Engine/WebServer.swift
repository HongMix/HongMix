import Foundation
import Network

/// Link pages that can be switched off one by one (Settings › Web server) — 2.8.5. All on by default, as before.
/// Read on every request; the Backstage helper reads them from HongMix's settings (suite), never writes them.
enum WebFeature: String, CaseIterable {
    case talent, videoCue, mixer, tally, telestrator

    var key: String { "web.\(rawValue)" }
    var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    func set(_ on: Bool) { UserDefaults.standard.set(on, forKey: key) }
}

/// Self-check of everything HongMix serves on the network: asks this Mac's own servers (127.0.0.1) for each page
/// with its real key, the way a phone would, and sorts the answers. Changes nothing (pages and state only).
enum WebCheck {
    enum Result: Equatable {
        case ok, password, off(String), error(String)
    }

    /// GET http://127.0.0.1:<port><path>, 3 s at most.
    static func http(_ port: Int, _ path: String) async -> Result {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return .error("URL") }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        r.httpMethod = "GET"
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3
        cfg.timeoutIntervalForResource = 4
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, resp) = try await session.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let body = String(decoding: data.prefix(160), as: UTF8.self)
            switch code {
            case 200: return .ok
            case 401: return .password
            case 404 where body.contains(" is off") || body.contains(" off "): return .off(body)
            default: return .error("\(code) \(body.prefix(80))")
            }
        } catch {
            return .error(L("응답 없음"))
        }
    }

    /// vMix TCP: "TALLY" → "TALLY OK …".
    static func tcp(_ port: UInt16) async -> Result {
        await withCheckedContinuation { (cont: CheckedContinuation<Result, Never>) in
            let q = DispatchQueue(label: "HongMix.webcheck")
            let c = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            var done = false
            func finish(_ r: Result) { q.async { if !done { done = true; c.cancel(); cont.resume(returning: r) } } }
            c.stateUpdateHandler = { st in
                switch st {
                case .ready:
                    c.send(content: Data("TALLY\r\n".utf8), completion: .contentProcessed { _ in })
                    c.receive(minimumIncompleteLength: 1, maximumLength: 256) { d, _, _, _ in
                        let s = d.map { String(decoding: $0, as: UTF8.self) } ?? ""
                        finish(s.hasPrefix("TALLY OK") ? .ok : .error(String(s.prefix(60))))
                    }
                case .failed, .waiting: finish(.error(L("응답 없음")))
                default: break
                }
            }
            c.start(queue: q)
            q.asyncAfter(deadline: .now() + 3) { finish(.error(L("응답 없음"))) }
        }
    }
}
