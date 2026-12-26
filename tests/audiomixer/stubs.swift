import Foundation

// What AudioDSP.swift needs from the app.
final class RealtimeAudioRing { init(seconds: Double) {}; func write(_ p: UnsafeMutablePointer<Float>, frames: Int) {} }
struct AudioFX {
    var channelMode = 0
    var eqOn = false, eq = ParametricEQ()
    var compOn = false, compThreshold: Float = -18, compRatio: Float = 4
    var gateOn = false, gateThreshold: Float = -50
    var denoiseOn = false, denoiseAmount: Float = 12
}
extension KeyedDecodingContainer {
    func value<T: Decodable>(_ k: Key, _ d: T) -> T { (try? decodeIfPresent(T.self, forKey: k)) ?? d }
}
