import AppKit
import QuartzCore

/// 2.9.5 test hook: scrolls the input grid up and down and measures how the main thread and the render keep up
/// (tile thumbnail A/B, `tileLayerThumbs`). Started only by `scripts/stress/scroll_bench.py`: the distributed
/// notification below does nothing unless `defaults … scrollBenchHook` is true (the script sets and removes it).
/// No window is brought forward; the grid scrolls where it is. Result: $TMPDIR/HongMix-scrollbench.json + the log.
enum ScrollBench {
    static let notification = Notification.Name("com.hongseunghoon.HongMix.scrollBench")
    static let hookKey = "scrollBenchHook"
    private static var observer: NSObjectProtocol?
    private static var running = false

    static func install() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(forName: notification, object: nil, queue: .main) { n in
            guard UserDefaults.standard.bool(forKey: hookKey), !running else { return }
            let secs = (n.object as? String).flatMap(Double.init) ?? 20
            start(seconds: max(5, min(120, secs)))
        }
    }

    static var resultURL: URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("HongMix-scrollbench.json") }

    private static func gridScrollView() -> NSScrollView? {
        for v in MonitorLayerView.tileViews.allObjects where v.window != nil {
            if let s = v.enclosingScrollView { return s }
        }
        return nil
    }

    private static func start(seconds: Double) {
        try? FileManager.default.removeItem(at: resultURL)
        guard let scroll = gridScrollView(), let doc = scroll.documentView else {
            write(["error": "input grid not found"]); return
        }
        running = true
        let tiles = MonitorLayerView.tileViews.allObjects.filter { $0.window != nil }.count
        let range = max(0, doc.frame.height - scroll.contentView.bounds.height)
        let startY = scroll.contentView.bounds.origin.y
        let t0 = CACurrentMediaTime()
        let engine = SwitcherEngine.main
        let dropped0 = engine?.droppedTicks ?? 0
        var renderAvg: [Double] = [], renderMax = 0.0

        // main-thread latency probe: every 8 ms a background thread asks main to run a block and times it
        let lat = Latencies()
        let probe = Thread {
            while CACurrentMediaTime() - t0 < seconds {
                let sent = CACurrentMediaTime()
                DispatchQueue.main.async { lat.add(CACurrentMediaTime() - sent) }
                usleep(8000)
            }
        }
        probe.qualityOfService = .userInitiated
        probe.start()

        // 60 Hz scroll: a triangle wave over the whole grid, 4 s down and up
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { t in
            let el = CACurrentMediaTime() - t0
            if let e = engine { renderAvg.append(e.renderMs); renderMax = max(renderMax, e.renderMsPeak) }
            if el >= seconds {
                t.invalidate()
                scroll.contentView.scroll(to: NSPoint(x: 0, y: startY))
                scroll.reflectScrolledClipView(scroll.contentView)
                running = false
                let ms = lat.sorted().map { $0 * 1000 }
                func pct(_ p: Double) -> Double { ms.isEmpty ? 0 : ms[min(ms.count - 1, Int(Double(ms.count) * p))] }
                let r: [String: Any] = [
                    "seconds": seconds, "tiles": tiles, "scrollRangePt": range, "layerThumbs": TileThumbs.enabled,
                    "mainLatencyMs": ["p50": pct(0.5), "p95": pct(0.95), "p99": pct(0.99), "max": ms.last ?? 0],
                    "hitches": ms.filter { $0 > 16.7 }.count, "samples": ms.count,
                    "renderAvgMs": renderAvg.isEmpty ? 0 : renderAvg.reduce(0, +) / Double(renderAvg.count),
                    "renderMaxMs": renderMax, "dropped": (engine?.droppedTicks ?? 0) - dropped0,
                ]
                write(r)
                return
            }
            let phase = el.truncatingRemainder(dividingBy: 8) / 4          // 0…2
            let y = range * (phase <= 1 ? phase : 2 - phase)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private static func write(_ r: [String: Any]) {
        if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: resultURL, options: .atomic)
            AppLog.info("Scroll benchmark: \(String(data: d, encoding: .utf8) ?? "")")
        }
    }

    private final class Latencies: @unchecked Sendable {
        private var list: [Double] = []
        private let lock = NSLock()
        func add(_ v: Double) { lock.lock(); list.append(v); lock.unlock() }
        func sorted() -> [Double] { lock.lock(); defer { lock.unlock() }; return list.sorted() }
    }
}
