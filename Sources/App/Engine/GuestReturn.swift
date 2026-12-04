import Foundation
import Network
import CoreImage
import CoreVideo

/// Video Call return feed: what the guests see and hear. A small server on this Mac only (127.0.0.1, its own
/// random port, independent of the remote-control API) gives a hidden embedded-browser page three things:
///   /return.html   the page: draws the picture on a canvas, plays the PCM through an AudioWorklet and
///                  publishes both into the room with the VDO.Ninja SDK (MPL-2.0, loaded from its CDN)
///   /video.mjpg    the chosen picture (Program, Preview or an input) as MJPEG
///   /audio.pcm     the chosen sound (mix-minus or a bus) as raw float32 stereo 48 kHz
final class GuestReturnServer {
    static let shared = GuestReturnServer()
    weak var engine: SwitcherEngine?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "HongMix.guestreturn", qos: .userInitiated)
    private(set) var port: UInt16 = 0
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
    var hd = false
    /// Names of the guests who are on air now (picture on Program or sound open): the return page draws a bar.
    var onAir: [String] {
        get { srcLock.lock(); defer { srcLock.unlock() }; return _onAir }
        set { srcLock.lock(); _onAir = newValue; srcLock.unlock() }
    }
    private var _onAir: [String] = []

    func start() -> UInt16? {
        if let l = listener, let p = l.port?.rawValue { return p }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let l = try? NWListener(using: params) else { return nil }
        let ready = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { s in if case .ready = s { ready.signal() } else if case .failed = s { ready.signal() } }
        l.newConnectionHandler = { [weak self] c in self?.handle(c) }
        l.start(queue: queue)
        // shortcut: waits on the main thread; a loopback listener is ready in ~1 ms, so 0.25 s only bounds a
        // listener stuck in .waiting (was 2 s of frozen UI). Make start() async if that ever shows up in the log.
        _ = ready.wait(timeout: .now() + 0.25)
        guard let p = l.port?.rawValue, p != 0 else { l.cancel(); return nil }
        listener = l
        port = p
        return p
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = 0
    }

    private func handle(_ c: NWConnection) {
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self, let d = data, let text = String(data: d, encoding: .utf8) else { c.cancel(); return }
            let target = text.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let full = target.split(separator: "?").first.map(String.init) ?? "/"
            let prefix = "/" + self.token
            guard full.hasPrefix(prefix + "/") else {
                self.reply(c, "text/plain", Data("not found".utf8), status: "404 Not Found"); return
            }
            let path = String(full.dropFirst(prefix.count))
            switch path {
            case "/return.html": self.reply(c, "text/html; charset=utf-8", Data(Self.page.utf8))
            case "/video.mjpg": self.streamVideo(c)
            case "/audio.pcm": self.streamAudio(c)
            case "/status.json":
                let d = (try? JSONSerialization.data(withJSONObject: ["onAir": self.onAir])) ?? Data("{}".utf8)
                self.reply(c, "application/json", d)
            default: self.reply(c, "text/plain", Data("not found".utf8), status: "404 Not Found")
            }
        }
    }

    private func reply(_ c: NWConnection, _ type: String, _ body: Data, status: String = "200 OK") {
        var r = Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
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
    private var lastBuffer: CVPixelBuffer?                                           // encodeQueue
    private var lastPart: Data?                                                      // queue: last frame sent

    private func streamVideo(_ c: NWConnection) {
        let head = "HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=hmret\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        // a reconnecting viewer gets the last frame at once: on a still Program no new frame may ever come
        var first = Data(head.utf8)
        if let p = lastPart { first.append(p) }
        c.send(content: first, completion: .contentProcessed { _ in })
        let key = ObjectIdentifier(c)
        viewers[key] = (c, false)
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: self?.queue.async { self?.viewers[key] = nil }
            default: break
            }
        }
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
                if let pb, pb === self.lastBuffer { self.queue.async { self.encoding = false }; return }
                self.lastBuffer = pb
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

    /// The one connection reading the return ring (queue). A reconnecting page opens a new one while the old one
    /// still drains: both would get every other chunk, so the newest wins.
    private var audioStream: (conn: NWConnection, timer: DispatchSourceTimer)?

    private func streamAudio(_ c: NWConnection) {
        guard let ring = engine?.audioMixer.returnRing else { c.cancel(); return }
        if let old = audioStream { old.timer.cancel(); old.conn.cancel() }
        let head = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
        _ = ring.skip(frames: ring.available)        // start from now, not from old sound
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 48000 * 2)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 0.01)
        t.setEventHandler {
            let n = min(ring.available, 48000)
            guard n > 0 else { return }
            let got = ring.read(into: buf, frames: n)
            guard got > 0 else { return }
            c.send(content: Data(bytes: buf, count: got * 2 * MemoryLayout<Float>.size), completion: .contentProcessed { err in
                if err != nil { t.cancel(); c.cancel() }
            })
        }
        t.setCancelHandler { buf.deallocate() }
        c.stateUpdateHandler = { s in
            switch s { case .failed, .cancelled: t.cancel(); default: break }
        }
        audioStream = (c, t)
        t.resume()
    }

    // MARK: Page

    /// Query: room, password, sid (stream ID), label, w, h, audio (1/0), wss (signaling host, optional).
    /// Reports its state in document.title: "hm:connecting", "hm:live", "hm:error <message>".
    static let page = #"""
    <!doctype html><html><head><meta charset="utf-8"><title>hm:loading</title>
    <style>html,body{margin:0;background:#000}</style>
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
      constructor() { super(); this.q = []; this.off = 0; this.size = 0;
        this.port.onmessage = e => { this.q.push(e.data); this.size += e.data.length / 2;
          while (this.size > 14400 && this.q.length > 1) { this.size -= (this.q[0].length / 2) - this.off / 2; this.q.shift(); this.off = 0; } }; }
      process(_, outs) { const L = outs[0][0], R = outs[0][1];
        for (let i = 0; i < L.length; i++) {
          if (!this.q.length) { L[i] = 0; R[i] = 0; continue; }
          const b = this.q[0]; L[i] = b[this.off]; R[i] = b[this.off + 1]; this.off += 2; this.size -= 1;
          if (this.off >= b.length) { this.q.shift(); this.off = 0; } }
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
        await vdo.publish(stream, { streamID: P.get('sid'), label: P.get('label') || 'HongMix' });
        document.title = 'hm:live';
      } catch (e) { document.title = 'hm:error ' + (e && e.message ? e.message : e); }
    })();
    </script></body></html>
    """#
}
