// 3.0.2: recording time left (DiskForecast.swift alone): swiftc tests/disk_forecast_test.swift <Sources>/App/Engine/DiskForecast.swift -parse-as-library
import Foundation
@main struct T {
    static var bad = 0
    static func eq(_ name: String, _ got: Double??, _ want: Double?, within: Double = 0.01) {
        let g = got ?? nil
        let ok = want == nil ? g == nil : g.map { abs($0 - want!) <= max(1, want! * within) } ?? false
        if !ok { bad += 1 }
        print(ok ? "ok  " : "FAIL", name, "got", g.map { String(format: "%.1f s", $0) } ?? "none", "want", want.map { "\($0) s" } ?? "none")
    }
    typealias W = DiskForecast.Writer
    static func main() {
        let G = 1e9
        func e(_ w: [W], _ f: [UInt64: Double]) -> [String: Double?] { DiskForecast.ends(w, free: f, reserve: 2 * G) }
        eq("one recording alone", e([W(id: "a", disk: 1, rate: 1e7)], [1: 100 * G])["a"], 10000)
        let four = e([W(id: "a", disk: 1, rate: 1e7), W(id: "mc", disk: 1, rate: 3e7)], [1: 100 * G])
        eq("PGM and MultiCorder share the disk", four["a"], 2500); eq("the same end for MultiCorder", four["mc"], 2500)
        let bk = e([W(id: "a", disk: 1, rate: 1e7), W(id: "b", disk: 2, rate: 1e7)], [1: 100 * G, 2: 20 * G])
        eq("backup on another disk counts by itself", bk["b"], 2000); eq("the main file is not shortened by it", bk["a"], 10000)
        eq("Replay stops growing at its size", e([W(id: "a", disk: 1, rate: 1e7), W(id: "r", disk: 1, rate: 4e7, most: 20 * G, isRecording: false)], [1: 100 * G])["a"], 8000)
        eq("Replay never takes the last 5 GB", e([W(id: "a", disk: 1, rate: 1e7), W(id: "r", disk: 1, rate: 4e7, keepsFree: 5 * G, isRecording: false)], [1: 55 * G])["a"], 1500)
        eq("a full Replay buffer takes nothing more", e([W(id: "a", disk: 1, rate: 1e7), W(id: "r", disk: 1, rate: 4e7, most: 0, isRecording: false)], [1: 100 * G])["a"], 10000)
        let sp = e([W(id: "a", disk: 1, rate: 1e7, spill: 2), W(id: "mc", disk: 1, rate: 3e7)], [1: 42 * G, 2: 10 * G])
        eq("PGM goes on on the other disk at 2 GB", sp["a"], 1000 + 1000); eq("MultiCorder gets the last 2 GB alone", sp["mc"], 1000 + 2 * G / 3e7)
        eq("the other disk is full too: to the end of the first", e([W(id: "a", disk: 1, rate: 1e7, spill: 2)], [1: 10 * G, 2: 1 * G])["a"], 1000)
        eq("the backup fills the other disk meanwhile", e([W(id: "a", disk: 1, rate: 1e7, spill: 2), W(id: "b", disk: 2, rate: 1e7)], [1: 12 * G, 2: 20 * G])["a"], 1000 + 500)
        eq("a disk that hangs reads 0 free", e([W(id: "a", disk: 1, rate: 1e7)], [1: 0])["a"], 0)
        eq("nothing written yet", e([W(id: "a", disk: 1, rate: 0)], [1: 100 * G])["a"], nil)
        eq("more than ten days", e([W(id: "a", disk: 1, rate: 1000)], [1: 100 * G])["a"], nil)
        // how it is shown: the rate swings by 30 % every 10 s, the figure must not go up or fall by more than 2 s beyond the clock
        var s = SteadyTimeLeft(), last = 0.0, worst = 0.0
        for i in 0..<600 { let raw = (7200.0 - Double(i)) * (i / 10 % 2 == 0 ? 1.15 : 0.85); let v = s.next(raw, at: Double(i))!; if i > 60 { worst = max(worst, abs(v - last + 1) / v * 100) }; last = v }
        print(worst < 2 ? "ok  " : "FAIL", String(format: "swinging rate: moves %.2f %% a second at most", worst)); if worst >= 2 { bad += 1 }
        let j = s.next(1000, at: 600)!; print(j == 1000 ? "ok  " : "FAIL", "a real change shows at once"); if j != 1000 { bad += 1 }
        print(bad == 0 ? "PASS disk_forecast" : "FAIL disk_forecast \(bad)"); exit(bad == 0 ? 0 : 1)
    }
}
