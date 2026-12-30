// A phone walks out of its Wi-Fi: the way to the Mac dies without a word and another one carries on.
// Real: both pages, the greeting, WebRTC, the public handshake server, the rules (IntercomLogic, room.swift). Two small relays on this
// Mac are the two networks; SIGSTOP on one makes its packets vanish with no close and no error. The phone's handshake socket goes dead
// with it. Not covered: a real modem, iOS, a changed address on the same socket.
//   swiftc … -o room Sources/App/Engine/IntercomLogic.swift tests/intercom/room.swift (as main.swift)
//   [DELAY=150] node tests/intercom/handover.mjs <room> [rounds]          DELAY = ms each relay holds every packet
import { spawn } from 'node:child_process'; import { mkdtempSync, readFileSync, rmSync } from 'node:fs'; import { createServer } from 'node:http'; import { createServer as tcp } from 'node:net'; import { networkInterfaces, tmpdir } from 'node:os'; import { join } from 'node:path'; import { createInterface } from 'node:readline'
const [bin, rounds = '20'] = process.argv.slice(2), R = new URL('../../Resources/', import.meta.url).pathname, sleep = ms => new Promise(r => setTimeout(r, ms))
const page = n => readFileSync(R + n, 'utf8').replace(/<meta http-equiv="Content-Security[^>]*>/, '')
const ip = Object.values(networkInterfaces()).flat().find(a => a.family === 'IPv4' && !a.internal)?.address; if (!ip) { console.log('no network'); process.exit(2) }
let bad = 0; const check = (ok, what) => { if (!ok) { bad++; console.log('FAIL  ' + what) } return ok }
const rnd = () => [...crypto.getRandomValues(new Uint8Array(12))].map(b => b.toString(16).padStart(2, '0')).join(''), ROOM = rnd(), KEY = rnd(), CREW = rnd(), DIR = rnd()
const nets = []; for (let i = 0; i < 2; i++) { const p = spawn('node', [new URL('turn.mjs', import.meta.url).pathname, ip], { stdio: ['ignore', 'pipe', 'inherit'] }); p.port = +await new Promise(k => p.stdout.once('data', d => k(String(d)))); nets.push(p) }
// the Mac's own relay address, never frozen or slowed: before the proof it tells no address of its own network
const home = spawn('node', [new URL('turn.mjs', import.meta.url).pathname, ip], { env: { ...process.env, DELAY: 0, LOSS: 0, RATE: 0 }, stdio: ['ignore', 'pipe', 'inherit'] }); home.port = +await new Promise(k => home.stdout.once('data', d => k(String(d))))
const hole = tcp(() => {}); await new Promise(r => hole.listen(0, '127.0.0.1', r))
const hubPre = `<script>{const Real=WebSocket,PC=RTCPeerConnection;class Fake{constructor(){this.readyState=1;this.bufferedAmount=0;window.HUB=this;setTimeout(()=>this.to({op:'start',stream:'${ROOM}',key:'${KEY}',relay:false,lab:false}),20)}to(m){this.onmessage&&this.onmessage({data:JSON.stringify(m)})}bin(b){this.onmessage&&this.onmessage({data:b})}send(d){if(typeof d!=='string')return;if(d.includes('"op":"key"'))window.KEY=true;toMac(d)}}
window.WebSocket=new Proxy(Real,{construct(t,a){return /\\/ws/.test(a[0])&&/127/.test(a[0])?new Fake():new t(...a)}});window.RTCPeerConnection=class extends PC{constructor(c){super({...c,iceServers:[{urls:'turn:${ip}:${home.port}?transport=udp',username:'u',credential:'p'}],iceTransportPolicy:'all'})}};
window.film=async()=>{const c=new OffscreenCanvas(640,360),x=c.getContext('2d');let n=0;const e=new VideoEncoder({output:k=>{const b=new Uint8Array(6+k.byteLength);b[0]=4;b[1]=k.type==='key'?1:0;new DataView(b.buffer).setUint32(2,k.timestamp/1000);k.copyTo(b.subarray(6));HUB.bin(b.buffer)},error:e=>{window.FILMERR=String(e)}});e.configure({codec:'avc1.42001f',width:640,height:360,bitrate:250000,framerate:15,latencyMode:'realtime',avc:{format:'annexb'}});setInterval(()=>{x.fillStyle='hsl('+n*3+',60%,40%)';x.fillRect(0,0,640,360);const f=new VideoFrame(c,{timestamp:n*66667});e.encode(f,{keyFrame:!!window.KEY||n%150===0});window.KEY=false;f.close();n++},67)}}</script>`
const phonePre = `<script>navigator.mediaDevices.getUserMedia=async()=>{const c=new AudioContext(),o=c.createOscillator(),d=c.createMediaStreamDestination();o.connect(d);o.start();return d.stream};
{const Real=WebSocket,PC=RTCPeerConnection;window.GEN=0;window.DEAD=false;window.WebSocket=class extends Real{constructor(u,p){super(window.DEAD?'ws://127.0.0.1:${hole.address().port}/':u,p);this.g=GEN;for(const t of ['message','close','error'])this.addEventListener(t,e=>{if(this.g<GEN)e.stopImmediatePropagation()})}send(d){if(this.g===GEN)super.send(d)}};
window.PORTS=[${nets.map(n => n.port)}];window.RTCPeerConnection=class extends PC{constructor(c){super({...c,iceServers:window.DIRECT?[]:PORTS.map(p=>({urls:'turn:${ip}:'+p+'?transport=udp',username:'u',credential:'p'})),iceTransportPolicy:window.DIRECT?'all':'relay'})}}}</script>`
const srv = createServer((q, r) => { r.writeHead(200, { 'content-type': 'text/html' }); r.end(q.url.startsWith('/hub') ? hubPre + page('intercom-hub.html') : phonePre + page('intercom-phone.html')) }); await new Promise(r => srv.listen(0, '127.0.0.1', r)); const port = srv.address().port
const ud = mkdtempSync(join(tmpdir(), 'hm-hand-')), c = spawn('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', ['--headless=new', '--remote-debugging-port=0', '--mute-audio', '--user-data-dir=' + ud, '--disable-features=AudioServiceOutOfProcess,AudioServiceSandbox,WebRtcHideLocalIpsWithMdns', '--autoplay-policy=no-user-gesture-required', '--disable-background-timer-throttling', '--disable-renderer-backgrounding', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] })
for (const x of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(x, () => { c.kill(); process.exit(1) })          // no browser of a stopped test goes on asking for its room
const u = await new Promise(k => { let s = ''; c.stderr.on('data', d => { s += d; const m = s.match(/ws:\S+/); if (m) k(m[0]) }) }), w = new WebSocket(u); await new Promise(r => w.onopen = r)
let id = 0; const W = new Map(), mac = spawn(bin, [ROOM, KEY, CREW, DIR], { stdio: ['pipe', 'pipe', 'inherit'] })
w.onmessage = e => { const m = JSON.parse(e.data); if (m.method === 'Runtime.bindingCalled') mac.stdin.write(m.params.payload + '\n'); W.get(m.id)?.(m); W.delete(m.id) }
const s = (method, params = {}, sessionId) => new Promise(k => { W.set(++id, k); w.send(JSON.stringify({ id, method, params, sessionId })) })
const open = async (url, bind) => { const x = (await s('Target.createBrowserContext')).result.browserContextId, t = (await s('Target.createTarget', { url: 'about:blank', browserContextId: x })).result.targetId, S = (await s('Target.attachToTarget', { targetId: t, flatten: true })).result.sessionId; await s('Runtime.enable', {}, S); if (bind) await s('Runtime.addBinding', { name: 'toMac' }, S); await s('Page.enable', {}, S); await s('Page.navigate', { url }, S); const f = async e => { const r = (await s('Runtime.evaluate', { expression: e, awaitPromise: true, returnByValue: true, userGesture: true }, S)).result; return r.exceptionDetails ? 'ERR ' + (r.exceptionDetails.exception?.description || '').slice(0, 200) : r.result?.value }; f.cdp = (m, p) => s(m, p, S); return f }
let view = null; const until = async (f, ms) => { const t = Date.now(); while (Date.now() - t < ms) { if ((await f()) === true) return Date.now() - t; await sleep(25) } return Infinity }
const hub = await open(`http://127.0.0.1:${port}/hub.html`, true)
createInterface({ input: mac.stdout }).on('line', l => { if (l.includes('"op":"room"')) { view?.(JSON.parse(l)); return } hub(`HUB.to(${l})`) })
const ask = () => new Promise(k => { view = k; mac.stdin.write('{"op":"ask"}\n') }), tally = (n, v) => mac.stdin.write(JSON.stringify({ op: 'tally', n, v }) + '\n')
const me = async () => (await ask()).people.filter(p => p.num === 1)
let up = 0                                                             // the network the phone uses now
const stop = i => nets[i].kill('SIGSTOP'), go = i => nets[i].kill('SIGCONT'), res = []
try {
  check(await until(() => hub('state==="ready"'), 30000) < 3e4, 'hub ready'); await hub('film()')
  const enter = async (direct, pick = direct ? 1 : 0) => { const p = await open(`http://localhost:${port}/?x#r=${ROOM}&k=${KEY}&s=open&t=${CREW}&lang=en`); await until(() => p('typeof link==="object"&&typeof VDONinjaSDK!=="undefined"'), 9000); if (direct) await p('window.DIRECT=true'); await p('E("fGo").click()'); await until(() => p('page==="Who"&&!!document.querySelector(".pk")'), 30000); await p(`document.querySelectorAll('.pk')[${pick}].click();E('wGo').click()`); await until(() => p('page==="Test"'), 30000); await until(() => p('!!link.hm'), 20000); await p('E("tGo").click()'); const pic = await until(() => p('!!view.seen'), 20000)
    console.log(`${direct ? 'direct' : 'relay'}: first picture ${pic} ms after entering | ${await p('link.steps.join(", ")')} | ping ${await p('link.rtt')}`); check(await until(() => p('up&&!!link.hm&&link.pc.connectionState==="connected"'), 20000) < 2e4, 'phone in'); return p }
  if (process.env.CROWD) {        // a whole crew loses the same network in the same moment
    stop(1); const l = [], n = +process.env.CROWD; for (let i = 0; i < n; i++) l.push(await enter(false, i)); await sleep(1500)
    for (let i = 0; i < +rounds; i++) {
      const next = 1 - up, was = await Promise.all(l.map(p => p('st.me.num'))); stop(up); const t0 = Date.now(); await Promise.all(l.map(p => p('GEN++;window.DEAD=false'))); go(next)
      await Promise.all(l.map(p => until(() => p('!(up&&link.ok)'), 9000)))
      const at = await Promise.all(l.map(async p => { const x = await until(() => p('up&&link.ok&&!!st'), 40000); return x < 4e4 ? Date.now() - t0 : Infinity })), snd = await Promise.all(l.map(async p => await until(() => p('!!link.hm&&link.pc.connectionState==="connected"'), 15000) < 15000)), now = await Promise.all(l.map(p => p('st.me.num')))
      check(at.every(x => x < 3e4), `round ${i + 1}: all back`); check(snd.every(x => x), `round ${i + 1}: all have sound`); check(String(was) === String(now), `round ${i + 1}: everybody has the own number (${was} / ${now})`)
      up = next; console.log(`round ${i + 1}: ${n} phones together, back after ${at.sort((a, b) => a - b).join(' ')} ms`); await sleep(1500)
    }
    await sleep(6000); const h = await hub('peers.size'); check(h === n, `no ghosts left in the hub (${h})`); throw 0
  }
  stop(1); const p = await enter(), other = await enter(true); await sleep(1500)
  check(await p('link.path') === 'relay' && await other('link.path') === 'local', 'phone 1 over the relay, phone 2 directly')
  const kinds = (process.env.KINDS || 'quiet,talking,call,gap,locked').split(',')
  for (let i = 0; i < +rounds; i++) {
    const kind = kinds[i % kinds.length], next = 1 - up, r = { round: i + 1, kind }
    tally(1, 'p'); await until(() => p('document.documentElement.dataset.tally==="p"'), 3000)
    if (kind === 'talking') { await p('applyTalk(new Set(["dir"]))'); check(await until(async () => (await ask()).heard === 1, 2000) < 2000, 'the Mac hears it') }
    if (kind === 'call') { await other('link.send({t:"call",to:"s:"+st.seats.find(s=>s.num===1).id})'); await until(() => p('!!st.call'), 2000) }
    if (kind === 'locked') await p.cdp('Page.setWebLifecycleState', { state: 'frozen' })
    // now: the old network is gone, silently, for sound, messages and handshake
    stop(up); const t0 = Date.now(); if (kind !== 'locked') await p(`GEN++;window.DEAD=${kind === 'gap'}`)
    tally(1, 'i'); let from = t0
    const closed = kind === 'talking' ? until(async () => (await ask()).heard === 0, 9000) : Promise.resolve(0)
    if (kind === 'locked') { await sleep(12000); go(next); await p.cdp('Page.setWebLifecycleState', { state: 'active' }); from = Date.now(); await p('GEN++'); r.stale = await until(() => p('document.documentElement.dataset.tally!=="p"'), 5000); check(r.stale < 900, `round ${i + 1}: after waking the old tally is gone at once (${r.stale} ms)`) }
    else { const seen = until(() => p('document.documentElement.dataset.tally==="x"'), 9000)
      if (kind === 'gap') { r.noticed = await seen; await sleep(6000); go(next); await p('window.DEAD=false'); from = Date.now() } else { go(next); r.noticed = await seen }
      check(r.noticed < 6000, `round ${i + 1}: orange, not the last tally (${r.noticed} ms)`) }
    const back = await until(() => p('up&&link.ok&&document.documentElement.dataset.tally==="i"'), 30000); r.back = Date.now() - from; const right = await until(() => p('document.documentElement.dataset.tally==="i"'), 2000); check(back < 3e4 && right < 2000, `round ${i + 1} ${kind}: back with the present tally`)
    await until(() => p('!!link.hm&&link.pc.connectionState==="connected"'), 15000); r.sound = Date.now() - from; await until(() => p('!!view.seen'), 15000); r.picture = Date.now() - from; r.micClosed = await closed
    check(await p('talk.size===0') && (await me()).every(x => x.talk === 0), `round ${i + 1}: talk is off`); if (kind === 'talking') check(r.micClosed < 4500, `round ${i + 1}: the Mac closed the microphone (${r.micClosed} ms)`)
    const l = (await me()).filter(x => !x.gone); check(l.length === 1, `round ${i + 1}: one phone on number 1, its own (${l.length})`); check(await p('st.me.num===1&&page==="Air"'), `round ${i + 1}: same number, no questions`)
    await p('applyTalk(new Set(["dir"]))'); check(await until(async () => (await ask()).heard === 1, 3000) < 3000, `round ${i + 1}: heard once, talking works again`); await p('applyTalk(new Set())'); check(await until(async () => (await ask()).heard === 0, 3000) < 3000, `round ${i + 1}: and closes`)
    check(await other('up&&link.ok'), `round ${i + 1}: the other phone noticed nothing`); up = next; res.push(r); console.log(JSON.stringify(r)); await sleep(500)
  }
  await sleep(6000); const n = await hub('peers.size'); check(n === 2, `no ghosts left in the hub (${n})`)
  const line = (k, t) => { const l = res.map(r => r[k]).filter(x => x > 0).sort((a, b) => a - b); if (l.length) console.log(`${t}: middle ${l[l.length >> 1]} ms, worst ${l[l.length - 1]} ms`) }
  line('noticed', 'noticed'); line('back', 'back (messages, tally) after the new network is there'); line('stale', 'old tally still shown after waking'); line('sound', 'sound'); line('picture', 'picture'); line('micClosed', 'microphone closed on the Mac')
} catch (e) { if (e !== 0) throw e } finally { home.kill(); for (const i of [0, 1]) { go(i); nets[i].kill() } mac.kill(); const end = new Promise(r => c.on('exit', r)); c.kill(); await end; rmSync(ud, { recursive: true, force: true, maxRetries: 5 }) }
console.log(bad ? `FAILED: ${bad}` : 'PASS: handover'); process.exit(bad ? 1 : 0)
