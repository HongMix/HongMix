import Foundation
import QuartzCore

/// Pre-flight check before going on air (stream / record): signal, backups, SRT, destinations,
/// disk, audio, renderer. Each item is OK / warning / problem with a one-line explanation.
struct PreflightItem: Identifiable {
    enum Level: Int { case ok = 0, warn = 1, fail = 2 }
    /// 2.9.6: output rows (rebuilt every second) take a stable id from their output, so the list keeps its rows
    var id = UUID()
    var level: Level
    var title: String
    var detail: String
    /// 2.9.6: "outputs" = live output health (cheap, refreshed every second in Statistics; the rest is a snapshot)
    var group: String = ""
}

extension SwitcherEngine {
    func preflight() -> [PreflightItem] {
        var out: [PreflightItem] = []
        func add(_ l: PreflightItem.Level, _ t: String, _ d: String) { out.append(PreflightItem(level: l, title: t, detail: d)) }

        // 1. something on air
        if let p = input(withID: programID) {
            let st = p.video.stats
            if p.isLiveSource && (p.signalLost || st.fps == 0) {
                add(.fail, L("Output 화면"), Lf("%@ 신호 없음", "\(p.name)"))
            } else {
                add(.ok, L("Output 화면"), Lf("%@ 송출 준비", "\(p.name)"))
            }
        } else {
            add(.fail, L("Output 화면"), L("Output에 입력이 없습니다"))
        }

        // 2. live inputs
        let live = inputs.filter { $0.isLiveSource }
        let lost = live.filter { $0.signalLost }
        if !lost.isEmpty {
            add(.fail, L("라이브 입력 신호"), Lf("끊김: %@", lost.map { $0.name }.joined(separator: ", ")))
        } else if !live.isEmpty {
            add(.ok, L("라이브 입력 신호"), Lf("%@개 모두 정상", "\(live.count)"))
        }
        // 3. backup on the programme input
        if let p = input(withID: programID), p.isLiveSource, p.backupInputID == nil {
            add(.warn, L("백업 입력"), Lf("%@에 백업이 지정되지 않음 (속성 › 신호 끊김 / 페일오버)", "\(p.name)"))
        }

        // 4. SRT links
        for case let f as FFmpegInput in inputs {
            guard let s = f.srtStats() else { continue }
            if s.lossPercent > 1 || s.dropped > 0 && s.lossPercent > 0.3 {
                add(.fail, Lf("SRT · %@", "\(f.name)"), String(format: L("손실 %.2f%% · RTT %.0f ms — 회선 확인 필요"), s.lossPercent, s.rttMs))
            } else if s.latencyMs > 0 && s.rttMs * 4 > Double(s.latencyMs) {
                add(.warn, Lf("SRT · %@", "\(f.name)"), String(format: L("지연 %d ms < RTT×4 (%.0f ms) — Latency를 올리세요"), s.latencyMs, s.rttMs * 4))
            } else {
                add(.ok, Lf("SRT · %@", "\(f.name)"), String(format: L("RTT %.0f ms · 손실 %.2f%%"), s.rttMs, s.lossPercent))
            }
        }

        // 4b. NDI receive health (warning only, never blocking)
        var ndiTrouble: [String] = []
        for case let n as NDIInput in inputs {
            guard let s = n.ndiStats() else { continue }
            if !s.connected { ndiTrouble.append(Lf("%@ (연결 끊김)", n.name)) }
            else if s.recentDrops { ndiTrouble.append(Lf("%@ (최근 드롭)", n.name)) }
        }
        if !ndiTrouble.isEmpty {
            add(.warn, L("NDI 입력"), ndiTrouble.joined(separator: ", "))
        }

        // 5. destinations and live output health
        out += outputPreflightItems()

        // 6. recording disk
        let recs = outputs.filter { $0.config.kind == .record }
        let folder = ((recs.first?.config.recordFolder ?? "~/Movies") as NSString).expandingTildeInPath
        // 3.0.1: asked beside main, bounded — a recording disk that stopped answering froze GO LIVE (and the app)
        // (a sleeping disk may need a moment to wake: a warning, not a failure; checking again asks again)
        let answer = SlowDisk.run(key: "free:" + folder, timeout: 1) { DiskSpace.freeBytes(at: folder) }
        if answer == nil {
            add(.warn, L("녹화 디스크"), L("디스크가 응답하지 않습니다 (네트워크·외장 디스크 확인)"))
        }
        if let free = answer ?? nil {
            let kbps = max(1, recs.map { $0.config.videoKbps + $0.config.audioKbps }.reduce(0, +))
            let hours = Double(free) * 8 / 1000 / Double(kbps) / 3600
            let gb = Double(free) / 1e9
            let lvl: PreflightItem.Level = gb < 5 || (!recs.isEmpty && hours < 0.25) ? .fail : (!recs.isEmpty && hours < 1 ? .warn : .ok)
            add(lvl, L("녹화 디스크"), recs.isEmpty ? String(format: L("남은 공간 %.0f GB"), gb)
                                              : String(format: L("남은 공간 %.0f GB · 약 %.1f시간 녹화 가능"), gb, hours))
        }

        // 7. audio
        let m = audioMixer.master
        let peak = max(m.0, m.1)
        if peak < 0.003 {
            add(.warn, L("오디오"), L("Master에 소리가 없습니다 (마이크/입력 확인)"))
        } else if peak > 0.99 {
            add(.warn, L("오디오"), L("Master가 0 dBFS에 닿습니다 (클리핑)"))
        } else {
            add(.ok, L("오디오"), L("Master 신호 정상"))
        }

        // 8. renderer
        let budget = 1000 / max(1, format.fps)
        // Recent drops only: one hiccup while the project loads at launch is not a problem now.
        let recent = recentDrops(within: 300)
        if recent > 0 || renderMsPeak > budget {
            add(.warn, L("렌더러"), String(format: L("최대 %.1f ms / 예산 %.1f ms · 최근 5분 드롭 %d"), renderMsPeak, budget, recent))
        } else if droppedTicks > 0 {
            add(.ok, L("렌더러"), String(format: L("평균 %.1f ms · 최대 %.1f ms · 최근 5분 드롭 없음 (전체 %d)"), renderMs, renderMsPeak, droppedTicks))
        } else {
            add(.ok, L("렌더러"), String(format: L("평균 %.1f ms · 최대 %.1f ms"), renderMs, renderMsPeak))
        }
        if ftbOn { add(.warn, L("FTB"), L("Fade To Black이 켜져 있습니다")) }

        // 9. macOS turning light or dark by itself redraws the whole screen: 1–4 late pictures measured (3.0.6)
        if MacAppearance.changesByItself {
            out.append(PreflightItem(level: .warn, title: L("맥 화면 모드"), detail: L("'자동'이라 해가 뜨고 질 때 화면이 잠깐 멈출 수 있습니다. 시스템 설정 › 화면 모드에서 '다크'로 고정하세요"), group: "mac"))
        }
        return out
    }
}

extension SwitcherEngine {
    /// 2.9.6: stream destinations plus the live health of every output. Cheap (no disk or network query), so the
    /// Statistics window refreshes it every second: a stream that can't connect is never shown green.
    func outputPreflightItems() -> [PreflightItem] {
        var out: [PreflightItem] = []
        func add(_ l: PreflightItem.Level, _ t: String, _ d: String, _ id: UUID = SwitcherEngine.noStreamItemID) {
            var item = PreflightItem(level: l, title: t, detail: d, group: "outputs")
            item.id = id
            out.append(item)
        }
        let streams = outputs.filter { $0.config.kind == .stream }
        if streams.isEmpty {
            add(.warn, L("송출 대상"), L("Stream 출력이 설정되지 않았습니다"))
        }
        for o in streams {
            let c = o.config
            let empty = c.proto == .rtmp ? (c.rtmpServer.isEmpty || c.streamKey.isEmpty) : (c.proto == .custom ? c.customURL.isEmpty : c.srtHost.isEmpty && c.srtMode == "caller")
            let title = Lf("송출 · %@", "\(c.name)")
            if empty {
                add(.fail, title, L("서버 주소 또는 스트림 키가 비어 있음"), o.id)
                continue
            }
            switch o.health {
            case .failing:
                add(.fail, title, Lf("연결 안 됨 — %@", o.firstMessageLine.isEmpty ? L("오류") : o.firstMessageLine), o.id)
            case .connecting:
                add(.warn, title, L("연결 중…"), o.id)
            case .live, .idle:
                if let w = c.streamAddressWarnings().first { add(.warn, title, w, o.id); continue }
                add(.ok, title, Lf("%@ kbps · %@", "\(c.videoKbps)", c.delaySeconds > 0 ? Lf("딜레이 %@초", "\(c.delaySeconds)") : L("실시간")), o.id)
            }
        }
        // any other output in error (recording, NDI, DeckLink, …)
        for o in outputs where o.config.kind != .stream && o.health == .failing {
            add(.fail, Lf("출력 · %@", "\(o.config.name)"), o.firstMessageLine.isEmpty ? L("오류") : o.firstMessageLine, o.id)
        }
        return out
    }

    /// The fixed id of the "no stream output" row.
    static let noStreamItemID = UUID(uuidString: "6F1C2E0A-2960-4B1E-9C55-000000000296")!
}

enum MacAppearance {
    static let settings = URL(string: "x-apple.systempreferences:com.apple.Appearance-Settings.extension")!
    /// System Settings › Appearance › Auto (read from the global domain, never changed by HongMix).
    static var changesByItself: Bool { UserDefaults.standard.bool(forKey: "AppleInterfaceStyleSwitchesAutomatically") }
    /// Main thread: as the only finding it opens the check before a stream once per launch, not at every start.
    static var shown = false
}

enum DiskSpace {
    /// Blocking: the volume query (`volumeAvailableCapacityForImportantUsage`) can take hundreds of ms on a busy,
    /// slow or network disk. Never call it per frame or in a SwiftUI body; use `cachedFreeBytes` there.
    static func freeBytes(at path: String) -> Int64? {
        var p = path
        let fm = FileManager.default
        while !fm.fileExists(atPath: p) && p != "/" { p = (p as NSString).deletingLastPathComponent }
        let url = URL(fileURLWithPath: p)
        if let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) {
            // exFAT / FAT / some network volumes report 0 for "important usage" while they have room: use plain free space
            if let c = v.volumeAvailableCapacityForImportantUsage, c > 0 { return c }
            if let c = v.volumeAvailableCapacity { return Int64(c) }
        }
        return (try? fm.attributesOfFileSystem(forPath: p)[.systemFreeSize] as? NSNumber)?.int64Value
    }

    /// Non-blocking: the last `freeBytes` measured for `path` (nil until the first one is in), refreshed in the
    /// background at most every 3 s. For the main thread: the 1 s stats timer (recording time left) and the
    /// Statistics window body used to run the volume query on the main thread while recording.
    static func cachedFreeBytes(at path: String) -> Int64? { Cache.shared.value(path) }

    private final class Cache: @unchecked Sendable {
        static let shared = Cache()
        private let lock = NSLock()
        private var values: [String: (bytes: Int64?, at: CFTimeInterval)] = [:]
        private var querying: Set<String> = []
        /// concurrent: one hung disk must not hold up the others (`querying` keeps one query per path)
        private let queue = DispatchQueue(label: "HongMix.diskspace", qos: .utility, attributes: .concurrent)

        func value(_ path: String) -> Int64? {
            lock.lock()
            let hit = values[path]
            let stale = hit.map { CACurrentMediaTime() - $0.at > 3 } ?? true
            let start = stale && !querying.contains(path)
            if start { querying.insert(path) }
            lock.unlock()
            if start {
                queue.async {
                    let bytes = DiskSpace.freeBytes(at: path)
                    self.lock.lock()
                    if self.values.count > 32 { self.values.removeAll() }   // paths come from settings: few
                    self.values[path] = (bytes, CACurrentMediaTime())
                    self.querying.remove(path)
                    self.lock.unlock()
                }
            }
            return hit?.bytes
        }
    }
}
