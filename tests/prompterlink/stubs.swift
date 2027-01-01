import Foundation
import AppKit
import CoreVideo

// Just enough of the app for Prompter.swift and TalentCue.swift to compile alone.
func L(_ s: String) -> String { s }
func apiDouble(_ s: String) -> Double? { Double(s).flatMap { $0.isFinite ? $0 : nil } }
func apiInt(_ s: String) -> Int? { Int(s) }
let MC_STATE_RUNNING = 1
struct InputConfig { var prompterProfile: UUID? = nil }
final class Video { var followsProgramRate = false; func store(_ b: CVPixelBuffer) {} }
class InputSource {
    let video = Video()
    init(config: InputConfig) {}
    func start() {}
    func stop() {}
    func postStatus(_ s: Int32, _ t: String) {}
}
enum PixelBufferFactory {
    static func makePool(width: Int, height: Int, minimumCount: Int) -> CVPixelBufferPool? { nil }
    static func makeBuffer(pool: CVPixelBufferPool) -> CVPixelBuffer? { nil }
}
struct PrompterLayout { func y(_ p: PrompterPos) -> CGFloat { 0 } }
enum PrompterPainter {
    static func layout(_ s: PrompterScript, _ p: PrompterProfile, W: CGFloat, H: CGFloat, names: Bool) -> PrompterLayout { PrompterLayout() }
    static func paint(_ c: CGContext, W: CGFloat, H: CGFloat, profile: PrompterProfile, layout: PrompterLayout?, at: PrompterPos, black: Bool,
                      labels: (String, String)) {}
}
enum WebRemote {
    static func WL(_ s: String) -> [String] { [s, s] }
    static func fill(_ h: String, _ t: [String: [String]]) -> String { h }
    static func json(_ o: [String: Any]) -> String { "" }
}
enum APIAccess { static var mode = "local" }
enum HTTPAPIServer { static func localIPAddress() -> String? { nil } }
enum Backstage { static let flag = "--backstage"; static let mainBundleID = "test"; static var enabled = false }
enum TalentImages { static func reset() {} }

/// The link as a loop: what the mirror sends goes into the host object, as bytes.
@MainActor final class MacLink: ObservableObject, MacLinking {
    static let shared = MacLink()
    var connected = true, hasMain = true, mainName = "main"
    var hosts: [MacTool: MacToolHost] = [:], errors: [String] = [], sent: [String] = []
    func isRemote(_ t: MacTool) -> Bool { true }
    func setRemote(_ t: MacTool, _ on: Bool) {}
    func send(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable) -> Bool {
        guard connected else { return false }
        ask(t, name, body) { [self] _, e in if let e { errors.append(e) } }
        return true
    }
    func ask(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable, done: @escaping (Data?, String?) -> Void) {
        guard connected, let h = hosts[t] else { return done(nil, "down") }
        sent.append(name)
        h.macCommand(name, try! JSONEncoder().encode(body), reply: done)
    }
    func add(host: MacToolHost, for t: MacTool) { hosts[t] = host }
    func add(mirror: MacToolMirror, for t: MacTool) {}
}
