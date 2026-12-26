import Foundation

// The clock of the test: the app's files read this one instead of QuartzCore's.
nonisolated(unsafe) var testNow = 1000.0
func CACurrentMediaTime() -> Double { testNow }

func L(_ s: String) -> String { s }
func Lf(_ s: String, _ a: String...) -> String { s }
struct AUPluginSlot: Codable, Equatable {}
final class AUChainBox {
    static func beginTick(blockSeconds: Double) {}
    func process(_ p: UnsafeMutablePointer<Float>, frames: Int, sharedBudget: Bool = true) {}
    func skipBlock() {}
}
final class AUHost { static let shared = AUHost(), sampleRate = 48000.0; func sync(_ b: AUChainBox, _ s: [AUPluginSlot]) {} }
final class VirtualInput: InputSource {}
enum ReplayEngine { static let qcTimerOnly = false }
enum ReplayCamSound { static func bus(of id: UUID) -> Int? { nil } }
enum AppLog { nonisolated(unsafe) static var lines: [String] = []; static func info(_ s: String) { lines.append(s) }; static func warn(_ s: String) {}; static func error(_ s: String) {} }
