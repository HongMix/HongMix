import Foundation
import CoreImage
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

// MARK: - SRT link monitor

/// Per-link SRT history (last 2 minutes) + advice, sampled once a second.
final class SRTMonitor: ObservableObject {
    struct Link: Identifiable {
        let id: String              // "in:<uuid>" / "out:<uuid>"
        var name: String
        var sending: Bool
        var stats: SRTStats
        var rtt: [Double] = []
        var loss: [Double] = []
        var rate: [Double] = []
        /// packets dropped (not recovered in time) per sample, last 2 minutes
        var drops: [Int64] = []
        /// libsrt receive / send buffer (ms) and, for inputs, the frames HongMix took per second
        var buffer: [Int] = []
        var latency: [Int] = []
        /// cumulative retransmitted packets per sample (deltas tell whether the sender resends)
        var retrans: [Int64] = []
        var fps: [Double] = []
        var times: [Date] = []
        /// last figures while connected (a disconnect zeroes the live ones)
        var lastGood: SRTStats?
        var events: [String] = []
        var worstLoss: Double = 0

        /// Suggested latency: ≥ 4×RTT (SRT guideline), more when the line loses packets.
        var recommendedLatency: Int {
            let rttMax = rtt.suffix(30).max() ?? stats.rttMs
            let lossMax = loss.suffix(30).max() ?? stats.lossPercent
            var l = max(120, rttMax * 4)
            if lossMax > 0.5 { l = max(l, rttMax * 6) }
            if lossMax > 3 { l = max(l, rttMax * 10) }
            // packets were dropped at the current latency: it is too short for this link, whatever the
            // RTT says (the sender may be further away than the address we reach, or lose in bursts)
            if recentDrops > 0 { l = max(l, Double(stats.latencyMs) * 2, rttMax * 8) }
            return min(8000, Int((l / 10).rounded(.up) * 10))
        }
        /// dropped packets in the last 30 s
        var recentDrops: Int64 { drops.suffix(30).reduce(0, +) }
        /// retransmitted packets in the last 30 s
        var recentRetrans: Int64 {
            guard let last = retrans.last, let first = retrans.suffix(31).first else { return 0 }
            return max(0, last - first)
        }

        /// Likely cause from the numbers at this moment (written into the blackbox with every SRT incident).
        var verdict: String {
            let lat = stats.latencyMs
            if !stats.connected { return L("연결 끊김 — 보내는 쪽이나 네트워크가 연결을 닫음") }
            if stats.rateMbps < 0.05 { return L("데이터가 안 들어옴 — 보내는 쪽이 멈췄거나 경로가 막힘") }
            if !sending, lat > 0, stats.bufferMs > lat + max(1000, lat) {
                return L("HongMix가 늦게 읽음 — 수신 버퍼가 Latency보다 크게 쌓임 (HongMix 문제)")
            }
            let rttMax = rtt.suffix(30).max() ?? stats.rttMs
            // RTT too long for the latency: retransmissions can't arrive in time
            if lat > 0, rttMax * 4 > Double(lat) {
                return L("회선 문제 — RTT·손실에 비해 Latency가 짧음 (Latency를 올리세요)")
            }
            // Packets missing although there was time to resend them: the sender didn't (it dropped them —
            // bandwidth limit, overload, its own buffer) — retransmissions stayed at 0 or far below the loss.
            if recentDrops > 0 && recentRetrans * 4 < recentDrops {
                return L("보내는 쪽 드롭 — 재전송 없이 패킷이 빠짐 (송신기 대역폭 제한·과부하·설정 확인)")
            }
            if recentDrops > 0 {
                return L("회선 손실 — 재전송으로도 다 못 살림 (회선 상태 확인, Latency를 올리면 도움)")
            }
            if stats.lossPercent > 1 { return L("회선 손실 — 재전송으로 복구 중 (아직 화면 영향 없음)") }
            return L("뚜렷한 원인 없음 — 첨부된 기록 참조")
        }

        /// One line with the numbers that matter (just before a disconnect, if it is one).
        var snapshot: String {
            let st = stats.connected ? stats : (lastGood ?? stats)
            return (stats.connected ? "" : L("끊기기 직전") + ": ")
                + String(format: "buffer %d ms / latency %d ms · RTT %.1f ms · loss %.2f%% · drops %lld (30 s) · %.2f Mbps",
                         st.bufferMs, st.latencyMs, st.rttMs, st.lossPercent, recentDrops, st.rateMbps)
                + (fps.last.map { String(format: " · %.1f fps", $0) } ?? "")
        }

        /// Per-second history (last 30 s) for the incident folder.
        var historyText: String {
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
            var t = "\(sending ? "SEND" : "RECEIVE") \(name) · mode \(stats.mode)\n\(L("판정")): \(verdict)\n\(snapshot)\n\n"
            t += "time      buffer_ms latency_ms rtt_ms loss_% drops retrans mbps fps\n"
            let n = min(30, times.count)
            for k in (times.count - n)..<times.count {
                let fv = k < fps.count ? String(format: "%.1f", fps[k]) : "-"
                let rt = k > 0 && k < retrans.count ? max(0, retrans[k] - retrans[k - 1]) : 0
                t += String(format: "%@ %9d %10d %6.1f %6.2f %5lld %7lld %5.2f %@\n", f.string(from: times[k]),
                            k < buffer.count ? buffer[k] : 0, k < latency.count ? latency[k] : 0, rtt[k], loss[k], drops[k], rt, rate[k], fv)
            }
            return t
        }
        var level: Int {   // 0 good, 1 warn, 2 bad
            if !stats.connected { return 2 }
            if stats.lossPercent > 1 || (stats.dropped > 0 && stats.lossPercent > 0.3) || recentDrops > 0 { return 2 }
            if stats.latencyMs > 0 && Double(stats.latencyMs) < Double(recommendedLatency) * 0.8 { return 1 }
            if stats.lossPercent > 0.2 { return 1 }
            return 0
        }
    }

    @Published private(set) var links: [Link] = []
    private var lastDropped: [String: Int64] = [:]

    func sample(_ e: SwitcherEngine, blackbox: Blackbox) {
        var now: [Link] = []
        func upd(_ id: String, _ name: String, _ s: SRTStats, sending: Bool, fps: Double? = nil) {
            var l = links.first { $0.id == id } ?? Link(id: id, name: name, sending: sending, stats: s)
            l.name = name; l.stats = s
            l.rtt.append(s.rttMs); l.loss.append(s.lossPercent); l.rate.append(s.rateMbps)
            if l.rtt.count > 120 { l.rtt.removeFirst(); l.loss.removeFirst(); l.rate.removeFirst() }
            l.drops.append(max(0, s.dropped - (lastDropped[id] ?? s.dropped)))
            if l.drops.count > 120 { l.drops.removeFirst() }
            l.buffer.append(s.bufferMs); l.latency.append(s.latencyMs); l.retrans.append(s.retransmitted); l.times.append(Date())
            if l.retrans.count > 120 { l.retrans.removeFirst() }
            if s.connected { l.lastGood = s }
            if l.latency.count > 120 { l.latency.removeFirst() }
            if let fps { l.fps.append(fps) }
            if l.buffer.count > 120 { l.buffer.removeFirst(); l.times.removeFirst() }
            if l.fps.count > 120 { l.fps.removeFirst() }
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
            if s.lossPercent > 1 && l.worstLoss <= 1 {
                l.events.insert("\(f.string(from: Date()))  " + String(format: L("손실 %.2f%%"), s.lossPercent), at: 0)
                blackbox.record(.srtLoss, Lf("SRT %@: 손실 %@%%", name, String(format: "%.2f", s.lossPercent))
                                + " · " + l.snapshot + " · " + l.verdict, attachment: ("srt.txt", l.historyText))
            }
            let d = s.dropped - (lastDropped[id] ?? s.dropped)
            if d > 0 {
                l.events.insert("\(f.string(from: Date()))  " + Lf("드롭 %@ 패킷 (화면 깨짐 가능)", "\(d)"), at: 0)
                l.drops[l.drops.count - 1] = d     // make this sample's drops visible in the snapshot
                blackbox.record(.srtLoss, Lf("SRT %@: 드롭 %@ 패킷", name, "\(d)")
                                + " · " + l.snapshot + " · " + l.verdict, attachment: ("srt.txt", l.historyText))
            }
            lastDropped[id] = s.dropped
            l.worstLoss = s.lossPercent
            if l.events.count > 50 { l.events.removeLast(l.events.count - 50) }
            now.append(l)
        }
        for case let f as FFmpegInput in e.inputs {
            if let s = f.srtStats() { upd("in:\(f.id)", f.name, s, sending: false, fps: f.video.stats.updateFPS) }
        }
        for o in e.outputs where o.running { if let s = o.srtStats() { upd("out:\(o.id)", o.config.name, s, sending: true) } }
        links = now
    }
}

// MARK: - Blackbox (incident recorder)

/// When something goes wrong on air (signal loss, frame drops, silence, SRT loss, output error) this keeps a
/// record with the Output pictures from ~10 s before to ~10 s after, in ~/Movies/HongMix/Incidents.
final class Blackbox: ObservableObject {
    enum Kind: String { case signalLost, frameDrop, silence, srtLoss, outputError, systemSleep, systemCleanup, crashLoop, uiHang }
    struct Incident: Identifiable {
        let id = UUID()
        let time: Date
        let kind: Kind
        var detail: String
        var folder: String
    }

    @Published private(set) var incidents: [Incident] = []
    private var thumbs: [(Date, Data)] = []          // last ~12 s of Output thumbnails (JPEG, 1/s)
    private var pendingAfter: [(UUID, Int)] = []     // incidents still collecting "after" frames
    private let ci = CIContext()
    private let queue = DispatchQueue(label: "HongMix.blackbox", qos: .utility)
    private var lastOf: [Kind: Date] = [:]
    static var folder: String { ("~/Movies/HongMix/Incidents" as NSString).expandingTildeInPath }
    init() { Self.pruneSoon() }

    var kindLabel: (Kind) -> String = { k in
        switch k {
        case .signalLost: return L("신호 끊김")
        case .frameDrop: return L("프레임 드롭")
        case .silence: return L("무음")
        case .srtLoss: return L("SRT 손실")
        case .outputError: return L("출력 오류")
        case .systemSleep: return L("맥 잠자기")
        case .systemCleanup: return L("맥 정리")
        case .crashLoop: return L("충돌 반복")
        case .uiHang: return L("UI 멈춤")
        }
    }

    /// Called every second with the current Output frame (main thread; encoding happens off-thread).
    func tick(program pb: CVPixelBuffer?) {
        guard let pb = pb else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            let img = CIImage(cvPixelBuffer: pb)
            let scale = 480 / max(1, img.extent.width)
            let small = img.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            guard let cg = self.ci.createCGImage(small, from: small.extent) else { return }
            let data = NSMutableData()
            guard let dst = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
            CGImageDestinationFinalize(dst)
            let now = Date()
            DispatchQueue.main.async {
                self.thumbs.append((now, data as Data))
                if self.thumbs.count > 12 { self.thumbs.removeFirst(self.thumbs.count - 12) }
                // incidents waiting for "after" pictures
                for k in self.pendingAfter.indices.reversed() {
                    let (id, left) = self.pendingAfter[k]
                    if let inc = self.incidents.first(where: { $0.id == id }) {
                        let folder = inc.folder, d = data as Data
                        self.queue.async { Self.write(d, to: folder, name: String(format: "after_%02d.jpg", 11 - left)) }
                    }
                    if left <= 1 { self.pendingAfter.remove(at: k) } else { self.pendingAfter[k].1 = left - 1 }
                }
            }
        }
    }

    // MARK: continuing conditions (2.9.6)
    /// A problem that lasts (an output in error, Master silent): one incident per continuous condition, not one
    /// every 10 s. A condition that comes back within `conditionQuiet` adds to the same incident (count), so a
    /// flapping link makes at most one folder per condition per 5 min. When it ends, `summary.txt` and the log say
    /// how long and how often.
    static let conditionQuiet: TimeInterval = 300
    private struct Condition {
        var incidentID: UUID
        var folder: String
        var baseDetail: String
        var kind: Kind
        var firstStart: Date
        var start: Date?            // nil = not active now
        var lastEnd: Date?
        var count: Int              // times it started
        var activeSeconds: TimeInterval
    }
    private var conditions: [String: Condition] = [:]

    /// Main thread, once a second: every condition active now (key → kind, detail, optional attachment).
    /// Keys missing from `active` have ended.
    func conditionsTick(_ active: [String: (kind: Kind, detail: String, attachment: (String, String)?)], now: Date = Date()) {
        for (key, a) in active {
            if var c = conditions[key] {
                if c.start == nil {                                   // came back
                    c.start = now
                    c.count += 1
                    conditions[key] = c
                    updateDetail(c)
                }
                continue
            }
            guard let inc = record(a.kind, a.detail, attachment: a.attachment, force: true) else { continue }
            conditions[key] = Condition(incidentID: inc.id, folder: inc.folder, baseDetail: a.detail, kind: a.kind,
                                        firstStart: now, start: now, lastEnd: nil, count: 1, activeSeconds: 0)
        }
        for (key, var c) in conditions where active[key] == nil {
            if let st = c.start {                                     // just ended: summary
                c.activeSeconds += now.timeIntervalSince(st)
                c.start = nil
                c.lastEnd = now
                conditions[key] = c
                updateDetail(c)
                writeSummary(c, ended: now)
            } else if let end = c.lastEnd, now.timeIntervalSince(end) >= Self.conditionQuiet {
                conditions[key] = nil                                 // quiet for 5 min: the next one is a new incident
            }
        }
    }

    private static func durationText(_ t: TimeInterval) -> String {
        let s = Int(t.rounded())
        return s >= 60 ? Lf("%@분 %@초", "\(s / 60)", "\(s % 60)") : Lf("%@초", "\(s)")
    }

    private func updateDetail(_ c: Condition) {
        guard let k = incidents.firstIndex(where: { $0.id == c.incidentID }) else { return }
        var d = c.baseDetail
        if c.count > 1 { d += " · " + Lf("%@회", "\(c.count)") }
        if c.start == nil { d += " · " + Lf("끝남 (총 %@)", Self.durationText(c.activeSeconds)) }
        else if c.count > 1 { d += " · " + L("다시 발생") }
        incidents[k].detail = d
    }

    private func writeSummary(_ c: Condition, ended: Date) {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let text = """
            \(kindLabel(c.kind)): \(c.baseDetail)
            \(L("처음 발생")): \(f.string(from: c.firstStart))
            \(L("마지막 끝남")): \(f.string(from: ended))
            \(L("발생 횟수")): \(c.count)
            \(L("문제 지속 시간 합계")): \(Self.durationText(c.activeSeconds))

            """
        let line = "\(f.string(from: ended))\t\(kindLabel(c.kind))\t"
            + Lf("끝남 · %@회 · 총 %@", "\(c.count)", Self.durationText(c.activeSeconds))
            + "\t\((c.folder as NSString).lastPathComponent)\n"
        let folder = c.folder
        queue.async {
            if let d = text.data(using: .utf8) { Self.write(d, to: folder, name: "summary.txt") }
            Self.appendLog(line)
        }
    }

    /// `attachment`: a text file written into the incident folder (e.g. "srt.txt" — the link's last 30 s).
    /// `force`: skip the 10 s same-kind limit (a new continuing condition, see `conditionsTick`).
    /// `folder`: an incident folder that already exists (a UI hang: the watchdog wrote the stacks while main was stuck).
    @discardableResult
    func record(_ kind: Kind, _ detail: String, attachment: (String, String)? = nil, force: Bool = false,
                folder existing: String? = nil) -> Incident? {
        // the same kind of problem at most once every 10 s
        if !force, let t = lastOf[kind], Date().timeIntervalSince(t) < 10 { return nil }
        let now = Date()
        lastOf[kind] = now
        let folder = existing ?? Self.folderPath(kind, at: now)   // 2.9.3: pruning reads the name back
        // 2.9.5: the folder, pictures and log line are written on the blackbox queue (a signal drop is exactly when
        // the main thread must not wait on the disk); the data is taken here
        let before = thumbs.map(\.1)
        let inc = Incident(time: now, kind: kind, detail: detail, folder: folder)
        let line = logLine(inc)
        queue.async {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            for (k, d) in before.enumerated() { Self.write(d, to: folder, name: String(format: "before_%02d.jpg", k + 1)) }
            if let (name, text) = attachment, let d = text.data(using: .utf8) { Self.write(d, to: folder, name: name) }
            Self.appendLog(line)
        }
        AppLog.warn("\(kindLabel(kind)): \(detail)")
        incidents.insert(inc, at: 0)
        if incidents.count > 200 { incidents.removeLast() }
        pendingAfter.append((inc.id, 10))
        Self.pruneSoon()
        return inc
    }

    /// "<Incidents>/yyyy-MM-dd_HH-mm-ss_<kind>" (the name pruning reads back). Any thread.
    static func folderPath(_ kind: Kind, at date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian)
        return (folder as NSString).appendingPathComponent("\(f.string(from: date))_\(kind.rawValue)")
    }

    // MARK: UI hangs (2.9.6, HangWatchdog)
    private var hangIncident: (folder: String, id: UUID)?

    /// Main thread, when main answers again after a hang. One incident per hang episode (`HangWatchdog` groups hangs
    /// less than 5 min apart into one folder); later hangs of the same episode update its line and summary.txt.
    func hangEnded(folder: String, ms: UInt64, count: Int, longestMs: UInt64, totalMs: UInt64, firstStart: Date) {
        let sec = { (v: UInt64) in String(format: "%.1f", Double(v) / 1000) }
        let detail = count == 1 ? Lf("메인 스레드가 %@초 동안 응답 없음", sec(ms))
            : Lf("메인 스레드 응답 없음 · %@회 · 가장 긴 %@초 · 총 %@초", "\(count)", sec(longestMs), sec(totalMs))
        if let h = hangIncident, h.folder == folder, let k = incidents.firstIndex(where: { $0.id == h.id }) {
            incidents[k].detail = detail
            AppLog.warn("\(kindLabel(.uiHang)): \(detail)")
        } else if let inc = record(.uiHang, detail, force: true, folder: folder) {
            hangIncident = (folder, inc.id)
        }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let text = """
            \(kindLabel(.uiHang)): \(detail)
            \(L("처음 발생")): \(f.string(from: firstStart))
            \(L("마지막 끝남")): \(f.string(from: Date()))
            \(L("발생 횟수")): \(count)
            \(L("가장 긴 멈춤")): \(sec(longestMs)) s
            \(L("멈춤 시간 합계")): \(sec(totalMs)) s

            """
        queue.async { if let d = text.data(using: .utf8) { Self.write(d, to: folder, name: "summary.txt") } }
    }

    /// 2.9.3: the Incidents folder grew without end (a flapping link adds a folder every 10 s). Keeps the newest
    /// 1000 incident folders and none older than 60 days; only folders HongMix made ("yyyy-MM-dd_HH-mm-ss_kind").
    /// Off the main thread, at most once an hour (and once at start).
    private static var lastPrune: TimeInterval = -.infinity
    static func pruneSoon() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPrune > 3600 else { return }
        lastPrune = now
        DispatchQueue.global(qos: .utility).async { prune(folder, keep: 1000, maxAgeDays: 60, now: Date()) }
    }
    static func prune(_ dir: String, keep: Int, maxAgeDays: Int, now: Date) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HH-mm-ss"; f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        let ours = names.compactMap { n -> (String, Date)? in
            // 2.9.4: only "<date>_<kind>" with a kind HongMix writes — not a user's own dated folder
            guard n.count > 20, let d = f.date(from: String(n.prefix(19))), n[n.index(n.startIndex, offsetBy: 19)] == "_",
                  Kind(rawValue: String(n.dropFirst(20))) != nil else { return nil }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: (dir as NSString).appendingPathComponent(n), isDirectory: &isDir), isDir.boolValue
            else { return nil }
            return (n, d)
        }.sorted { $0.1 > $1.1 }
        let oldest = now.addingTimeInterval(-Double(maxAgeDays) * 86400)
        for (i, e) in ours.enumerated() where i >= keep || e.1 < oldest {
            try? fm.removeItem(atPath: (dir as NSString).appendingPathComponent(e.0))
        }
    }

    private static func write(_ data: Data, to folder: String, name: String) {
        try? data.write(to: URL(fileURLWithPath: (folder as NSString).appendingPathComponent(name)))
    }

    /// incidents.txt past 5 MB → incidents.1.txt (incidents.2.txt kept, older dropped), so it never grows forever.
    static func rotateLog(_ path: String) {
        let fm = FileManager.default
        guard let n = (try? fm.attributesOfItem(atPath: path))?[.size] as? NSNumber,
              n.int64Value > StorageRules.logRotateBytes else { return }
        let base = (path as NSString).deletingPathExtension
        try? fm.removeItem(atPath: base + ".2.txt")
        try? fm.moveItem(atPath: base + ".1.txt", toPath: base + ".2.txt")
        try? fm.moveItem(atPath: path, toPath: base + ".1.txt")
    }

    private func logLine(_ i: Incident) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        // 2.9.6: one line per incident (FFmpeg's multi-line log goes into the folder, not here)
        let detail = i.detail.replacingOccurrences(of: "\n", with: " | ")
        return "\(f.string(from: i.time))\t\(kindLabel(i.kind))\t\(detail)\t\((i.folder as NSString).lastPathComponent)\n"
    }

    /// Blackbox queue.
    private static func appendLog(_ line: String) {
        let path = (Blackbox.folder as NSString).appendingPathComponent("incidents.txt")
        Blackbox.rotateLog(path)
        if let fh = FileHandle(forWritingAtPath: path) {
            _ = try? fh.seekToEnd(); try? fh.write(contentsOf: Data(line.utf8)); try? fh.close()      // a full disk must not end the app
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    /// Plain-text report of this session's incidents.
    func report() -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        var s = L("HongMix 사고 기록") + "\n" + String(repeating: "=", count: 40) + "\n"
        if incidents.isEmpty { s += L("기록된 문제가 없습니다.") + "\n" }
        for i in incidents.reversed() {
            s += "\(f.string(from: i.time))  [\(kindLabel(i.kind))]  \(i.detail)\n    → \(i.folder)\n"
        }
        return s
    }
}
