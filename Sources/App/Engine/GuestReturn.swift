import Foundation
import Network
import CoreImage
import CoreVideo
import WebKit

/// Video Call return feed: what the guests see and hear. A small server on this Mac only (127.0.0.1, its own
/// random port, independent of the remote-control API) gives a hidden WebKit page (ReturnWebPage) three things:
///   /return.html   the page: draws the picture on a canvas, plays the PCM through an AudioWorklet and
///                  publishes both into the room with the VDO.Ninja SDK (MPL-2.0, loaded from its CDN)
///   /video.mjpg    the chosen picture (Program, Preview or an input) as MJPEG
///   /audio.pcm     the chosen sound (mix-minus or a bus) as raw float32 stereo 48 kHz
final class GuestReturnServer {
    static let shared = GuestReturnServer()
    weak var engine: SwitcherEngine?

    private var listener: NWListener?                                                // main
    private let queue = DispatchQueue(label: "HongMix.guestreturn", qos: .userInitiated)
    private(set) var port: UInt16 = 0                                                // main
    private var waiting: [(UInt16?) -> Void] = []                                    // main
    /// The listener failed after it was ready (e.g. the network stack reset after sleep): main thread.
    var onFailure: (() -> Void)?
    /// Secret first path part: other programs on this Mac (or a web page via DNS rebinding) can't guess the
    /// URLs of Program's picture and sound. New per run.
    let token = GuestRoom.random(24)
    /// The picture to send (set on the main thread when the choice changes; called on the encode queue).
    var frameSource: (() -> CVPixelBuffer?)? {
        get { srcLock.lock(); defer { srcLock.unlock() }; return _frameSource }
        set { srcLock.lock(); _frameSource = newValue; srcLock.unlock() }
    }
    private var _frameSource: (() -> CVPixelBuffer?)?
    private let srcLock = NSLock()
    var hd: Bool {
        get { srcLock.lock(); defer { srcLock.unlock() }; return _hd }
        set { srcLock.lock(); _hd = newValue; srcLock.unlock() }
    }
    private var _hd = false
    /// Names of the guests who are on air now (picture on Program or sound open): the return page draws a bar.
    var onAir: [String] {
        get { srcLock.lock(); defer { srcLock.unlock() }; return _onAir }
        set { srcLock.lock(); _onAir = newValue; srcLock.unlock() }
    }
    private var _onAir: [String] = []

    /// Opens the server on 127.0.0.1 (a free port) without blocking: `done` gets the port, or nil, on the main
    /// thread. Main thread.
    func start(_ done: @escaping (UInt16?) -> Void) {
        if listener != nil {
            if port != 0 { done(port) } else { waiting.append(done) }
            return
        }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let l = try? NWListener(using: params) else { done(nil); return }
        listener = l
        waiting = [done]
        l.stateUpdateHandler = { [weak self, weak l] s in
            DispatchQueue.main.async {
                guard let self, let l, self.listener === l else { return }
                switch s {
                case .ready:
                    self.port = l.port?.rawValue ?? 0
                    let w = self.waiting; self.waiting = []
                    for f in w { f(self.port == 0 ? nil : self.port) }
                case .failed(let e):
                    AppLog.info("Remote Guests: return server failed: \(e)")
                    let wasReady = self.port != 0
                    self.stop()
                    let w = self.waiting; self.waiting = []
                    for f in w { f(nil) }
                    if wasReady { self.onFailure?() }
                default: break
                }
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.handle(c) }
        l.start(queue: queue)
    }

    /// Closes the server and every connection (main thread).
    func stop() {
        listener?.cancel()
        listener = nil
        port = 0
        let w = waiting; waiting = []
        for f in w { f(nil) }
        queue.async {
            for c in self.conns.values { c.cancel() }
            self.conns = [:]
            self.viewers = [:]
            self.videoTimer?.cancel(); self.videoTimer = nil
            self.lastPart = nil
            // a still picture never changes: forgotten, or the next start would send nothing (black)
            self.encodeQueue.async { self.lastPicture.forget() }
        }
    }

    // MARK: Requests

    private var conns: [ObjectIdentifier: NWConnection] = [:]                         // queue
    private var cleanups: [ObjectIdentifier: () -> Void] = [:]                        // queue
    private static let maxConnections = 32

    private func handle(_ c: NWConnection) {
        let key = ObjectIdentifier(c)
        // only this Mac (the listener is bound to 127.0.0.1; checked again), and never an unbounded number
        if case .hostPort(let host, _) = c.endpoint, !Self.isLoopback(host) { c.cancel(); return }
        guard conns.count < Self.maxConnections else { c.cancel(); return }
        conns[key] = c
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled:
                guard let self else { return }
                self.conns[key] = nil
                self.viewers[key] = nil
                self.cleanups.removeValue(forKey: key)?()
            default: break
            }
        }
        c.start(queue: queue)
        // a request that never completes is closed (no idle sockets piling up)
        queue.asyncAfter(deadline: .now() + 10) { [weak c] in
            if let c, self.conns[key] != nil, self.cleanups[key] == nil, self.viewers[key] == nil { c.cancel() }
        }
        receive(c, key, Data())
    }

    private static func isLoopback(_ h: NWEndpoint.Host) -> Bool {
        switch h {
        case .ipv4(let a): return a == .loopback
        case .ipv6(let a): return a == .loopback || a.asIPv4 == .loopback
        case .name(let n, _): return n == "localhost" || n == "127.0.0.1" || n == "::1"
        @unknown default: return false
        }
    }

    /// Reads until the request line is complete (at most `GuestReturnRoute.maxRequest` bytes).
    private func receive(_ c: NWConnection, _ key: ObjectIdentifier, _ have: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: GuestReturnRoute.maxRequest) { [weak self] data, _, complete, err in
            guard let self else { c.cancel(); return }
            var buf = have
            if let d = data { buf.append(d) }
            let route = GuestReturnRoute.parse(buf, token: self.token)
            if route == .incomplete {
                if complete || err != nil { c.cancel() } else { self.receive(c, key, buf) }
                return
            }
            switch route {
            case .page: self.reply(c, "text/html; charset=utf-8", Data(Self.page.utf8))
            case .video: self.streamVideo(c, key)
            case .audio: self.streamAudio(c, key)
            case .status:
                let d = (try? JSONSerialization.data(withJSONObject: ["onAir": self.onAir])) ?? Data("{}".utf8)
                self.reply(c, "application/json", d)
            case .notFound, .incomplete:
                self.reply(c, "text/plain", Data("not found".utf8), status: "404 Not Found")
            }
        }
    }

    private func reply(_ c: NWConnection, _ type: String, _ body: Data, status: String = "200 OK") {
        var r = Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n".utf8)
        r.append(body)
        c.send(content: r, completion: .contentProcessed { _ in c.cancel() })
    }

    // MARK: Picture
    // One encoder for every viewer: a frame is grabbed and JPEG-encoded once (on its own queue, so the sound
    // never waits for it) and sent to each connection that is ready; a busy connection skips frames.

    private let encodeQueue = DispatchQueue(label: "HongMix.guestreturn.jpeg", qos: .userInitiated)
    private var viewers: [ObjectIdentifier: (conn: NWConnection, busy: Bool)] = [:]   // queue
    private var videoTimer: DispatchSourceTimer?                                     // queue
    private var encoding = false                                                     // queue
    private(set) var framesSent = 0
    private var lastPicture = GuestReturnLastPicture()                               // encodeQueue
    private var lastPart: Data?                                                      // queue: last frame sent

    private func streamVideo(_ c: NWConnection, _ key: ObjectIdentifier) {
        let head = "HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=hmret\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        // a reconnecting viewer gets the last frame at once: on a still Program no new frame may ever come
        var first = Data(head.utf8)
        if let p = lastPart { first.append(p) }
        c.send(content: first, completion: .contentProcessed { _ in })
        viewers[key] = (c, false)
        if videoTimer == nil {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: 1.0 / 30, leeway: .milliseconds(2))
            t.setEventHandler { [weak self] in self?.videoTick() }
            t.resume()
            videoTimer = t
        }
    }

    private func videoTick() {
        if viewers.isEmpty { videoTimer?.cancel(); videoTimer = nil; return }
        guard !encoding, viewers.values.contains(where: { !$0.busy }) else { return }
        encoding = true
        let width = hd ? 1920 : 1280
        let grab = frameSource
        do {
            // straight from the slot / input (both lock-protected): no hop to the busy main thread
            self.encodeQueue.async {
                // the same buffer as last time (a still, a paused clip): nothing new to encode
                let pb = grab?()
                if let pb, !self.lastPicture.isNew(pb) { self.queue.async { self.encoding = false }; return }
                let jpg = pb.flatMap { self.jpeg($0, width: width) }
                self.queue.async {
                    self.encoding = false
                    guard let jpg else { return }
                    var part = Data("--hmret\r\nContent-Type: image/jpeg\r\nContent-Length: \(jpg.count)\r\n\r\n".utf8)
                    part.append(jpg)
                    part.append(Data("\r\n".utf8))
                    self.lastPart = part
                    self.framesSent += 1
                    for (k, v) in self.viewers where !v.busy {
                        self.viewers[k]?.busy = true
                        v.conn.send(content: part, completion: .contentProcessed { [weak self] err in
                            self?.queue.async {
                                if err != nil { v.conn.cancel(); self?.viewers[k] = nil } else { self?.viewers[k]?.busy = false }
                            }
                        })
                    }
                }
            }
        }
    }

    private lazy var gpu = CIContext(mtlDevice: MetalContext.shared.device, options: [.cacheIntermediates: false])

    private func jpeg(_ pb: CVPixelBuffer, width: Int) -> Data? {
        let img = CIImage(cvPixelBuffer: pb)
        let scale = min(1, CGFloat(width) / max(1, img.extent.width))
        let small = scale < 1 ? img.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) : img
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return gpu.jpegRepresentation(of: small, colorSpace: cs,
                                      options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7])
    }

    // MARK: Sound

    private func streamAudio(_ c: NWConnection, _ key: ObjectIdentifier) {
        guard let ring = engine?.audioMixer.returnRing else { c.cancel(); return }
        // one listener at a time: a reconnecting page replaces the old stream (two would split the sound)
        for (k, f) in cleanups where k != key { cleanups[k] = nil; f(); conns[k]?.cancel() }
        let head = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
        _ = ring.skip(frames: ring.available)        // start from now, not from old sound
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 48000 * 2)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 0.01)
        // bytes handed to the connection and not yet sent (queue): a page that stops reading must not make
        // them pile up for the rest of the show; past ~1 s the sound is dropped instead (the page then catches up)
        var pending = 0
        let maxPending = 48000 * 2 * MemoryLayout<Float>.size
        t.setEventHandler {
            let n = min(ring.available, 48000)
            guard n > 0 else { return }
            let got = ring.read(into: buf, frames: n)
            guard got > 0 else { return }
            let bytes = got * 2 * MemoryLayout<Float>.size
            guard pending + bytes <= maxPending else { return }
            pending += bytes
            c.send(content: Data(bytes: buf, count: bytes), completion: .contentProcessed { err in
                pending -= bytes
                if err != nil { t.cancel(); c.cancel() }
            })
        }
        t.setCancelHandler { buf.deallocate() }
        cleanups[key] = { t.cancel() }
        t.resume()
    }

    // MARK: Page

    /// Query: room, password, sid (stream ID), label, w, h, audio (1/0), wss (signaling host, optional).
    /// Reports its state in document.title: "hm:connecting", "hm:live", "hm:error <message>".
    static let page = #"""
    <!doctype html><html><head><meta charset="utf-8"><meta name="referrer" content="no-referrer"><title>hm:loading</title>
    <style>html,body{margin:0;background:#000}</style>
    <script>
    // diagnostics only (stats=1, WebKit page): every 5 s the encoder stats of each connection go to HongMix's log
    if (new URLSearchParams(location.search).get('stats') === '1' && window.webkit && webkit.messageHandlers.hmStats) {
      const PCS = [], O = window.RTCPeerConnection;
      window.RTCPeerConnection = class extends O { constructor(...a) { super(...a); PCS.push(this); } };
      setInterval(async () => {
        const out = [];
        for (const pc of PCS) { if (pc.connectionState === 'closed') continue; const s = await pc.getStats(); const codecs = {};
          s.forEach(r => { if (r.type === 'codec') codecs[r.id] = r.mimeType; });
          s.forEach(r => { if (r.type === 'outbound-rtp' && r.kind === 'video') out.push({ codec: codecs[r.codecId], w: r.frameWidth, h: r.frameHeight,
            fps: r.framesPerSecond, enc: r.encoderImplementation, qlr: r.qualityLimitationReason, n: r.framesEncoded,
            msPerFrame: r.framesEncoded ? +(r.totalEncodeTime / r.framesEncoded * 1000).toFixed(1) : null }); }); }
        webkit.messageHandlers.hmStats.postMessage(JSON.stringify(out));
      }, 5000);
    }
    </script>
    <script src="https://cdn.jsdelivr.net/npm/@vdoninja/sdk@1.6.2/vdoninja-sdk.min.js" integrity="sha384-iXIABSAjT3iB+DUdaYjt8O02v1Qnggw0AevOH7rex+pKdKkhGEpgK18V796ri4Tf" crossorigin="anonymous"></script></head>
    <body><canvas id="c" style="display:none"></canvas><img id="v" style="display:none">
    <script>
    const P = new URLSearchParams(location.search);
    const W = +P.get('w') || 1280, H = +P.get('h') || 720;
    const c = document.getElementById('c'); c.width = W; c.height = H;
    const g = c.getContext('2d'); g.fillStyle = '#000'; g.fillRect(0, 0, W, H);
    const img = document.getElementById('v');
    img.src = 'video.mjpg?t=' + Date.now();          // relative: under the secret path
    img.onerror = () => setTimeout(() => { img.src = 'video.mjpg?t=' + Date.now(); }, 1000);
    // ON AIR bar for the guests (only in this return picture, not on Program): who is in the broadcast now
    let onAir = [];
    setInterval(() => fetch('status.json?t=' + Date.now()).then(r => r.json()).then(j => { onAir = j.onAir || []; }).catch(() => {}), 400);
    function bar() {
      if (!onAir.length) return;
      const h = Math.round(H * 0.08);
      g.fillStyle = '#d00000'; g.fillRect(0, 0, W, h);
      g.fillStyle = '#fff'; g.font = 'bold ' + Math.round(h * 0.5) + 'px -apple-system, Helvetica, sans-serif';
      g.textBaseline = 'middle'; g.textAlign = 'center';
      g.fillText('\u25CF ON AIR  \u2014  ' + onAir.join(', '), W / 2, h / 2, W - 40);
    }
    setInterval(() => { if (img.naturalWidth) g.drawImage(img, 0, 0, W, H); bar(); }, 1000 / 30);

    const worklet = `class P extends AudioWorkletProcessor {
      constructor() { super(); this.q = []; this.off = 0; this.size = 0; this.f = 0; this.low = Infinity; this.n = 0; this.fast = false;
        this.port.onmessage = e => { this.q.push(e.data); this.size += e.data.length / 2;
          while (this.size > 14400 && this.q.length > 1) { this.size -= (this.q[0].length / 2) - this.off / 2; this.q.shift(); this.off = 0; } }; }
      process(_, outs) { const L = outs[0][0], R = outs[0][1];
        // after a hiccup the queue stayed long (up to 300 ms late): while its lowest point of the last second is over 50 ms it plays 0.5% faster
        this.low = Math.min(this.low, this.size);
        if (++this.n >= 375) { this.fast = this.low > 2400; this.low = Infinity; this.n = 0; }
        for (let i = 0; i < L.length; i++) {
          if (!this.q.length) { L[i] = 0; R[i] = 0; this.f = 0; continue; }
          const b = this.q[0], o = this.off; let go = 1; L[i] = b[o]; R[i] = b[o + 1];
          if (this.fast || this.f > 0) {
            const m = o + 2 < b.length ? b : this.q[1], k = m === b ? o + 2 : 0;
            if (m) { L[i] += (m[k] - b[o]) * this.f; R[i] += (m[k + 1] - b[o + 1]) * this.f; }
            this.f += 0.005; if (this.f >= 1) { this.f = 0; go = 2; } }
          while (go-- > 0 && this.q.length) { this.off += 2; this.size -= 1;
            if (this.off >= this.q[0].length) { this.q.shift(); this.off = 0; } } }
        return true; } }
      registerProcessor('pcm', P);`;

    async function audioTrack() {
      const ac = new AudioContext({ sampleRate: 48000 });
      await ac.audioWorklet.addModule(URL.createObjectURL(new Blob([worklet], { type: 'text/javascript' })));
      const node = new AudioWorkletNode(ac, 'pcm', { outputChannelCount: [2] });
      const dest = ac.createMediaStreamDestination();
      node.connect(dest);
      ac.resume();
      (async function pump() {
        for (;;) {
          try {
            const r = await fetch('audio.pcm?t=' + Date.now());
            const rd = r.body.getReader();
            let rest = new Uint8Array(0);
            for (;;) {
              const { value, done } = await rd.read();
              if (done) break;
              const all = new Uint8Array(rest.length + value.length); all.set(rest); all.set(value, rest.length);
              const usable = all.length - (all.length % 8);
              if (usable > 0) node.port.postMessage(new Float32Array(all.slice(0, usable).buffer));
              rest = all.slice(usable);
            }
          } catch (e) {}
          await new Promise(r => setTimeout(r, 1000));
        }
      })();
      return dest.stream.getAudioTracks()[0];
    }

    (async () => {
      try {
        document.title = 'hm:connecting';
        const stream = new MediaStream(c.captureStream(30).getVideoTracks());
        if (P.get('audio') === '1') stream.addTrack(await audioTrack());
        const opts = { salt: 'vdo.ninja' };
        if (P.get('wss')) opts.host = P.get('wss');
        const vdo = new VDONinjaSDK(opts);
        await vdo.connect();
        await vdo.joinRoom({ room: P.get('room'), password: P.get('password') || undefined });
        // h264: WebKit encodes it in hardware (VideoToolbox), once per viewer
        await vdo.publish(stream, { streamID: P.get('sid'), label: P.get('label') || 'HongMix', ...(P.get('codec') ? { videoCodec: P.get('codec') } : {}) });
        // Only with the Remote Guests option "groups" on (groups=1): in both guest groups (stage + green room), or
        // guests in a group would filter it out. The SDK has no group option, so the VDO.Ninja "group" message goes
        // out raw (private SDK call) to every viewer, again for viewers who join later. Option off: no group message.
        if (P.get('groups') === '1') {
          const groups = () => { try { vdo._sendDataInternal({ group: '1,2' }, null, 'publisher', 'publisher'); } catch (e) {} };
          groups(); setInterval(groups, 2000);
        }
        document.title = 'hm:live';
      } catch (e) { document.title = 'hm:error ' + (e && e.message ? e.message : e); }
    })();
    </script></body></html>
    """#
}

/// The return page runs in WebKit, not the embedded Chromium: WebKit encodes H.264 in hardware (VideoToolbox);
/// our CEF build has no H.264 encoder, and VP8 in software (once per viewer) took 1.5–4.5 cores at 1080p.
/// Nothing is captured from it: its picture only leaves through WebRTC. It sits in an invisible window (a
/// WKWebView outside a window is throttled). Main thread.
/// The page that sends the return feed: the embedded Chromium (BrowserInput, default) or WebKit (ReturnWebPage).
protocol ReturnPageHost: AnyObject {
    var pageTitle: String { get }
    func stop()
}
extension BrowserInput: ReturnPageHost {}

final class ReturnWebPage: NSObject, WKScriptMessageHandler, WKNavigationDelegate, ReturnPageHost {
    /// Diagnostics: the page logs its encoder stats every 5 s (env HONGMIX_RETURN_STATS=1).
    static var logStats: Bool { ProcessInfo.processInfo.environment["HONGMIX_RETURN_STATS"] == "1" }

    private(set) var pageTitle = ""
    private var web: WKWebView?
    private var window: NSWindow?
    private var titleWatch: NSKeyValueObservation?
    /// 3.0.2: a page process that keeps dying is reloaded at most this many times (1, 2, 4 s apart), then onGiveUp.
    static let maxReloads = 3
    private var reloads = 0
    private let onGiveUp: () -> Void

    init(url: URL, onGiveUp: @escaping () -> Void = {}) {
        self.onGiveUp = onGiveUp
        super.init()
        let cfg = WKWebViewConfiguration()
        cfg.mediaTypesRequiringUserActionForPlayback = []      // the AudioContext of the return sound starts by itself
        // 3.0.2: the page is never seen — WebKit must not suspend it as an inactive page
        cfg.preferences.inactiveSchedulingPolicy = .none
        if Self.logStats { cfg.userContentController.add(self, name: "hmStats") }
        let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 64, height: 36), configuration: cfg)
        let occl = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if w.responds(to: occl) { w.perform(occl, with: false as NSNumber) }
        titleWatch = w.observe(\.title, options: [.new]) { [weak self] v, _ in
            let t = v.title ?? ""
            DispatchQueue.main.async { self?.pageTitle = t }
        }
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 64, height: 36), styleMask: [.borderless],
                           backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = w
        win.alphaValue = 0
        win.ignoresMouseEvents = true
        win.hasShadow = false
        win.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        win.sharingType = .none          // 3.0.2: never in a screen recording or screenshot
        // 3.0.2: stays ordered in when HongMix is hidden (⌘H): an ordered-out page gets no rendering updates, and the
        // canvas capture it sends fell to ~1 fps. Transparent, below the desktop, not captured: still never seen.
        win.canHide = false
        // borderless: never key or main, so it can't take the keyboard focus from the operator
        win.orderFrontRegardless()
        window = win
        web = w
        w.navigationDelegate = self
        w.load(URLRequest(url: url))
    }

    /// WebKit's page process died (crash, memory pressure): the title would stay "hm:live" with nothing sent.
    /// 3.0.2: reloads are capped with a growing wait; after maxReloads the caller goes back to Chromium.
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        pageTitle = ""          // not "live" while nothing is sent
        reloads += 1
        guard reloads <= Self.maxReloads else {
            AppLog.info("Remote Guests: return page (WebKit) process ended \(reloads) times, giving up")
            onGiveUp()
            return
        }
        let wait = Double(1 << (reloads - 1))
        AppLog.info("Remote Guests: return page (WebKit) process ended, reloading in \(Int(wait)) s (\(reloads)/\(Self.maxReloads))")
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self, weak w] in
            guard let self, let w, self.web === w else { return }
            w.reload()
        }
    }

    /// QC: what a dying page process does (TestGuestReturn crash).
    func simulateProcessEnd() { if let w = web { webViewWebContentProcessDidTerminate(w) } }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        if let s = m.body as? String { AppLog.info("Remote Guests: return stats (WebKit) \(s)") }
    }

    func stop() {
        titleWatch = nil
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "hmStats")
        web?.load(URLRequest(url: URL(string: "about:blank")!))
        web = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
    }
}
