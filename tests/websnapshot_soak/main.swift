// 2.9.5: minimal repro of the Browser input's WebKit snapshot fallback (no screen-recording permission / no CEF).
// One busy page, snapshots at 30 fps, the same path as BrowserInput.capture(): takeSnapshot → CGImage → draw on a
// serial queue into a pooled CVPixelBuffer, one snapshot in flight. phys_footprint must stay flat.
//   --old : the 2.9.5-before-fix shape (no autorelease pools, default queue), to see the difference
//   --seconds N (default 90)
import AppKit
import WebKit
import CoreVideo

let args = CommandLine.arguments
let old = args.contains("--old")
let seconds: Double = { if let i = args.firstIndex(of: "--seconds"), i + 1 < args.count, let v = Double(args[i + 1]) { return v }; return 90 }()

func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

final class Soak: NSObject, WKNavigationDelegate {
    let w = 1920, h = 1080
    var web: WKWebView!
    var win: NSWindow!
    var pool: CVPixelBufferPool!
    var busy = false
    var frames = 0
    var samples: [(Double, Double)] = []
    let t0 = CACurrentMediaTime()
    let queue = old ? DispatchQueue(label: "snap.draw", qos: .userInitiated)
                    : DispatchQueue(label: "snap.draw", qos: .userInitiated, autoreleaseFrequency: .workItem)

    func start() {
        let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                    kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
                                    kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey as String: 3] as CFDictionary, attrs as CFDictionary, &pool)
        let r = NSRect(x: 0, y: 0, width: w / 2, height: h / 2)
        web = WKWebView(frame: r, configuration: WKWebViewConfiguration())
        win = NSWindow(contentRect: r, styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = web
        win.ignoresMouseEvents = true
        win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)   // behind the desktop, like the app
        win.orderFrontRegardless()
        // a page that changes every frame (canvas noise + text), like a live graphics page
        web.loadHTMLString("""
        <html><body style="margin:0;background:#123"><canvas id=c width=1920 height=1080 style="width:100%;height:100%"></canvas>
        <script>const c=document.getElementById('c').getContext('2d');let n=0;
        function f(){n++;for(let i=0;i<200;i++){c.fillStyle='hsl('+((n*7+i*13)%360)+',80%,50%)';
        c.fillRect(Math.random()*1920,Math.random()*1080,120,80);}c.fillStyle='#fff';c.font='96px sans-serif';
        c.fillText('frame '+n,60,140);requestAnimationFrame(f);}f();</script></body></html>
        """, baseURL: nil)
        Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.capture() }
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.sample() }
        sample()
    }

    func capture() {
        guard !busy else { return }
        busy = true
        let cfg = WKSnapshotConfiguration()
        cfg.afterScreenUpdates = false
        cfg.snapshotWidth = NSNumber(value: Double(web.bounds.width))
        web.takeSnapshot(with: cfg) { [weak self] image, _ in
            guard let self else { return }
            let cg: CGImage? = old ? image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                                   : autoreleasepool { image?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
            guard let cg else { self.busy = false; return }
            self.queue.async {
                defer { DispatchQueue.main.async { self.busy = false } }
                let work = {
                    var pb: CVPixelBuffer?
                    CVPixelBufferPoolCreatePixelBuffer(nil, self.pool, &pb)
                    guard let pb else { return }
                    CVPixelBufferLockBaseAddress(pb, [])
                    if let base = CVPixelBufferGetBaseAddress(pb) {
                        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                        if let ctx = CGContext(data: base, width: self.w, height: self.h, bitsPerComponent: 8,
                                               bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) {
                            ctx.interpolationQuality = .high
                            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: self.w, height: self.h))
                        }
                    }
                    CVPixelBufferUnlockBaseAddress(pb, [])
                    self.frames += 1
                }
                if old { work() } else { autoreleasepool(invoking: work) }
            }
        }
    }

    func sample() {
        let t = CACurrentMediaTime() - t0
        let mb = footprintMB()
        samples.append((t, mb))
        print(String(format: "t=%5.1f s  footprint %7.1f MB  frames %d", t, mb, frames))
        if t >= seconds { finish() }
    }

    func finish() {
        // growth after warm-up (first 20 s: WebKit, pools and caches settle)
        let warm = samples.first { $0.0 >= 19 }?.1 ?? samples.first!.1
        let peak = samples.map(\.1).max()!, end = samples.last!.1
        let fps = Double(frames) / (CACurrentMediaTime() - t0)
        print(String(format: "after warm-up %.0f MB → end %.0f MB (peak %.0f), %.1f snapshots/s%@", warm, end, peak, fps, old ? " [old]" : ""))
        var ok = true
        if fps < 5 { print("FAIL: snapshots not running (\(fps)/s)"); ok = false }
        if peak - warm > 300 { print(String(format: "FAIL: footprint grew %.0f MB after warm-up (limit 300)", peak - warm)); ok = false }
        print(ok ? "websnapshot_soak: passed" : "websnapshot_soak: failed")
        exit(ok ? 0 : 1)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)      // no Dock icon, never takes focus
let soak = Soak()
soak.start()
app.run()
