// JXA: loads test pages in WebKit with the script the app injects (taken from CaptureInputs.swift) and measures what
// reaches the mixer. Nothing is compiled; no window, no sound on the speakers.
ObjC.import('WebKit'); ObjC.import('Foundation'); ObjC.import('AppKit')
const read = p => ObjC.unwrap($.NSString.stringWithContentsOfFileEncodingError(p, 4, null))
function run(argv) {
  $.NSApplication.sharedApplication.setActivationPolicy(2)
  const bridge = argv[0] === '-' ? '' : read(argv[0])
  // stands in for the app: strength of each tone in what the script posts
  // the upper quarter of the last 60 blocks (2.6 s): at each repeat of a looping <audio> WebKit itself is silent for up to 0.6 s, and now and
  // then it stands still until the script starts it again after 1 s
  const mixer = `(() => { const g = {}, last = {}; let n = 0; window.__got = g;
    const post = m => { const b = atob(m.d), u = new Uint8Array(b.length); for (let i = 0; i < b.length; i++) u[i] = b.charCodeAt(i);
      const s = new Int16Array(u.buffer), f = s.length / 2; n++;
      for (const hz of [440, 1000, 2500]) { let c = 0, d = 0; for (let i = 0; i < f; i++) { const w = 2 * Math.PI * hz * i / m.r, x = s[2 * i] / 32768; c += x * Math.cos(w); d += x * Math.sin(w) }
        const q = last[hz] = last[hz] || []; q.push(2 * Math.hypot(c, d) / f); if (q.length > 60) q.shift(); g[hz] = [...q].sort((x, y) => x - y)[Math.floor(q.length * 0.75)] } g.n = n }
    Object.defineProperty(window, 'webkit', { value: { messageHandlers: { bmAudio: { postMessage: post } } }, configurable: true });
    setInterval(() => { document.title = JSON.stringify(Object.assign({ err: (window.__bmStats || {}).err, st: window.__bmCtx ? __bmCtx.state : '', calls: (window.__bmStats || {}).calls, page: window.pageErr || '' }, g)) }, 200) })()`
  const osc = (c, hz, v) => `{ const o = ${c}.createOscillator(), g = ${c}.createGain(); o.frequency.value = ${hz}; g.gain.value = ${v}; o.connect(g).connect(${c}.destination); o.start(); window.g${hz} = g }`
  const wav = `var wav = function (hz) {const r=48000,n=r*2,b=new DataView(new ArrayBuffer(44+n*2)),t=(o,s)=>[...s].forEach((c,i)=>b.setUint8(o+i,c.charCodeAt(0)));t(0,'RIFF');b.setUint32(4,36+n*2,true);t(8,'WAVEfmt ');b.setUint32(16,16,true);b.setUint16(20,1,true);b.setUint16(22,1,true);b.setUint32(24,r,true);b.setUint32(28,r*2,true);b.setUint16(32,2,true);b.setUint16(34,16,true);t(36,'data');b.setUint32(40,n*2,true);for(let i=0;i<n;i++)b.setInt16(44+i*2,Math.sin(2*Math.PI*hz*i/r)*9830,true);return URL.createObjectURL(new Blob([b.buffer],{type:'audio/wav'}))};`
  const el = `const a = document.createElement('audio'); a.loop = true; a.src = wav(1000); document.body.append(a); `
  const cases = [
    ['page AudioContext', `const c = new AudioContext(); ${osc('c', 440, .3)}`, { 440: 1, 1000: 0 }],
    ['page AudioContext at 44.1 kHz', `const c = new AudioContext({ sampleRate: 44100 }); ${osc('c', 440, .3)}`, { 440: 1 }],
    ['two contexts at once are mixed', `const c = new AudioContext(), d = new AudioContext(); ${osc('c', 440, .3)} ${osc('d', 2500, .3)}`, { 440: 1, 2500: 1 }],
    ['disconnect(destination) stops it', `const c = new AudioContext(); ${osc('c', 440, .3)} ${osc('c', 2500, .3)} setTimeout(() => g440.disconnect(c.destination), 1500)`, { 440: 0, 2500: 1 }],
    ['<audio> element as before', wav + el + `window.start = () => a.play()`, { 1000: 1 }],
    ['<audio> + page AudioContext', wav + el + `window.start = () => a.play(); const c = new AudioContext(); ${osc('c', 440, .3)}`, { 440: 1, 1000: 1 }],
    ['page uses the <audio> in its own context', wav + el + `window.start = () => a.play(); setTimeout(() => { const c = new AudioContext(); c.createMediaElementSource(a).connect(c.destination) }, 800)`, { 1000: 1 }],
    ['page took the <audio> first', wav + `const a = new Audio(wav(1000)); a.loop = true; const c = new AudioContext(); c.createMediaElementSource(a).connect(c.destination); window.start = () => a.play()`, { 1000: 1 }],
  ]
  cases.forEach(([n, js], k) => $.NSString.alloc.initWithUTF8String(`<!doctype html><meta charset=utf-8><body><script>window.onerror = m => { window.pageErr = String(m) }; window.onunhandledrejection = e => { window.pageErr = String(e.reason) }; try { ${js} } catch (e) { window.pageErr = String(e) }</script>`)
    .writeToFileAtomicallyEncodingError(argv[1] + '/' + k + '.html', true, 4, null))
  let bad = 0; const out = [], open = []
  for (const [name, js] of cases) {
    const cfg = $.WKWebViewConfiguration.alloc.init; cfg.mediaTypesRequiringUserActionForPlayback = 0
    const uc = $.WKUserContentController.alloc.init
    for (const src of [mixer, bridge]) uc.addUserScript($.WKUserScript.alloc.initWithSourceInjectionTimeForMainFrameOnly(src, 0, false))
    cfg.userContentController = uc
    const w = $.WKWebView.alloc.initWithFrameConfiguration($.NSMakeRect(0, 0, 320, 180), cfg)
    // like the app: a borderless window that is on screen but shows nothing and takes no focus
    const win = $.NSWindow.alloc.initWithContentRectStyleMaskBackingDefer($.NSMakeRect(0, 0, 320, 180), 0, 2, false)
    win.releasedWhenClosed = false; win.alphaValue = 0; win.ignoresMouseEvents = true; win.contentView = w; win.orderBack(null)
    w.loadFileURLAllowingReadAccessToURL($.NSURL.fileURLWithPath(argv[1] + '/' + open.length + '.html'), $.NSURL.fileURLWithPath(argv[1]))
    open.push([w, win])
  }
  $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(2.5))
  // a click stands in for the app's permission to play by itself, which WebKit does not take from this script
  for (const [w] of open) w.evaluateJavaScriptCompletionHandler('window.start && void start()', (r, e) => {})
  $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(5))
  cases.forEach(([name, js, want], k) => {
    let g = {}; try { g = JSON.parse(ObjC.unwrap(open[k][0].title)) } catch (e) {}
    const ok = !g.page && Object.keys(want).every(h => want[h] ? g[h] > .2 && g[h] < .4 : (g[h] || 0) < .02)
    if (!ok) bad++
    out.push((ok ? 'PASS ' : 'FAIL ') + name + '  ' + JSON.stringify(g, (k, v) => typeof v === 'number' ? Math.round(v * 1000) / 1000 : v))
    open[k][1].orderOut(null)
  })
  out.push(`webaudio: ${cases.length - bad} PASS ${bad} FAIL`)
  return out.join('\n')
}
