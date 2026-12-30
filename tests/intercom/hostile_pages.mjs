// The two real pages against someone hostile in between (Chrome without a window; the public handshake server is used, a small
// stand-in plays HongMix):   node tests/intercom/hostile_pages.mjs
import { spawn } from 'node:child_process'; import { mkdtempSync, readFileSync, rmSync } from 'node:fs'; import { createServer } from 'node:http'; import { tmpdir } from 'node:os'; import { join } from 'node:path'
let bad = 0; const check = (ok, what) => { if (!ok) bad++; console.log((ok ? 'PASS  ' : 'FAIL  ') + what) }
const R = new URL('../../Resources/', import.meta.url).pathname, file = n => readFileSync(R + n, 'utf8')
const noPolicy = s => s.replace(/<meta http-equiv="Content-Security[^>]*>/, '')       // the stand-in is a script of its own; the policy has its own check
const mac = `<script>{const Real=WebSocket,H=new URLSearchParams(location.hash.slice(1)),te=new TextEncoder(),hex=b=>[...new Uint8Array(b)].map(x=>x.toString(16).padStart(2,'0')).join('');
const hm=async s=>hex(await crypto.subtle.sign('HMAC',await crypto.subtle.importKey('raw',te.encode(H.get('t')),{name:'HMAC',hash:'SHA-256'},false,['sign']),te.encode(s)));
window.PCS=[];window.RTCPeerConnection=class extends RTCPeerConnection{constructor(c){super(c);PCS.push(this)}};window.P=new Map();window.FROM=[];window.OPEN=0;let n=0;
class Fake{constructor(){this.readyState=1;this.bufferedAmount=0;window.HUB=this;setTimeout(()=>this.to({op:'start',stream:H.get('r'),key:H.get('k'),relay:false,lab:false}),20)}
to(m){this.onmessage&&this.onmessage({data:JSON.stringify(m)})}
state(p,x){this.to({op:'to',p,m:Object.assign({t:'state',n:++n,me:{seat:'s1',num:1,role:'Cam',name:'',dir:false,tally:'i'},seats:[{id:'s1',num:1,role:'Cam',name:'',dir:false,on:true,free:true},{id:'s2',num:2,role:'Two',name:'',dir:false,on:true,free:false}],rows:{},who:[],lead:[],ask:[],macName:'M',pic:false,mic:false,snd:false},x||{})})}
async send(d){if(typeof d!=='string')return;const m=JSON.parse(d);if(m.op==='open'){OPEN++;const x={mn:'n'+Math.random(),f:m.f};P.set(m.p,x);if(window.EARLY)for(const p of ['-','',undefined,'0'.repeat(64)])this.to({op:'to',p:m.p,m:{t:'welcome',p}});this.to({op:'to',p:m.p,m:{t:'hi',v:1,n:x.mn}});if(window.EARLY)for(const p of ['-','',undefined])this.to({op:'to',p:m.p,m:{t:'welcome',p}})}
if(m.op==='from'){FROM.push(m.m);const x=P.get(m.p),q=m.m;if(q.t==='hello'&&!window.EARLY){x.hello=q;this.to({op:'to',p:m.p,m:{t:'welcome',p:await hm('m|'+q.n+'|'+x.mn+'|'+(window.OTHER||x.f))}});this.to({op:'join',p:m.p});this.state(m.p)}}}}
window.WebSocket=new Proxy(Real,{construct(t,a){return /\\/ws/.test(a[0])&&/127|localhost/.test(a[0])?new Fake():new t(...a)}});}</script>`
const tone = `<script>navigator.mediaDevices.getUserMedia=async()=>{const c=new AudioContext(),o=c.createOscillator(),d=c.createMediaStreamDestination();o.connect(d);o.start();return d.stream}</script>`
const srv = createServer((q, r) => { r.writeHead(200, { 'content-type': 'text/html' }); r.end(q.url.startsWith('/real') ? file('intercom-hub.html') : q.url.startsWith('/hub') ? noPolicy(file('intercom-hub.html')).replace('<!--sdk-->', mac + '<!--sdk-->') : tone + noPolicy(file('intercom-phone.html'))) }); await new Promise(r => srv.listen(0, '127.0.0.1', r)); const port = srv.address().port
const ud = mkdtempSync(join(tmpdir(), 'hm-host-'))
const c = spawn(process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', ['--headless=new', '--remote-debugging-port=0', '--mute-audio', '--user-data-dir=' + ud, '--disable-features=AudioServiceOutOfProcess,AudioServiceSandbox', '--autoplay-policy=no-user-gesture-required', '--disable-background-timer-throttling', '--disable-renderer-backgrounding', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] })
const u = await new Promise(k => { let s = ''; c.stderr.on('data', d => { s += d; const m = s.match(/ws:\S+/); if (m) k(m[0]) }) })
const w = new WebSocket(u); await new Promise(r => w.onopen = r); let i = 0; const W = new Map(), logs = []; w.onmessage = e => { const m = JSON.parse(e.data); if (m.method === 'Log.entryAdded') logs.push(m.params.entry.text); W.get(m.id)?.(m) }
const s = (method, params = {}, sessionId) => new Promise(k => { W.set(++i, k); w.send(JSON.stringify({ id: i, method, params, sessionId })) }), sleep = ms => new Promise(r => setTimeout(r, ms))
const open = async url => { const x = (await s('Target.createBrowserContext')).result.browserContextId, t = (await s('Target.createTarget', { url, browserContextId: x })).result.targetId, S = (await s('Target.attachToTarget', { targetId: t, flatten: true })).result.sessionId; await s('Log.enable', {}, S); const f = async e => { const r = (await s('Runtime.evaluate', { expression: e, awaitPromise: true, returnByValue: true, userGesture: true }, S)).result; return r.exceptionDetails ? 'ERR ' + (r.exceptionDetails.exception?.description || '').slice(0, 200) : r.result?.value }; f.close = () => s('Target.closeTarget', { targetId: t }); return f }
const until = async (f, ms) => { const t = Date.now(); while (Date.now() - t < ms) { if ((await f()) === true) return true; await sleep(40) } return false }
const rnd = () => [...crypto.getRandomValues(new Uint8Array(12))].map(b => b.toString(16).padStart(2, '0')).join('')
const room = async (set = '') => { const l = `r=${rnd()}&k=${rnd()}&s=open&t=${rnd()}&lang=en`, h = await open(`http://127.0.0.1:${port}/hub.html#${l}`); await until(() => h('typeof HUB==="object"'), 9000); await h(set); if (!await until(() => h('state==="ready"'), 20000)) check(false, 'hub ready'); const p = await open(`http://localhost:${port}/?x#${l}`); await until(() => p('typeof link==="object"&&typeof VDONinjaSDK!=="undefined"'), 9000); await p('E("fGo").click()'); return [h, p] }
try {
  {	const p = await open(`http://127.0.0.1:${port}/real/hub.html`); await sleep(1500); check(await p('typeof VDONinjaSDK==="function" && !!macSrc'), 'the hub page works under its own policy (script, sound worklet)'); check(!logs.some(x => /Content Security/i.test(x) && !/ws:\/\//.test(x)), 'nothing it needs is blocked ' + logs.join(' | ').slice(0, 200)); await p.close() }
  {	const [h, p] = await room('window.EARLY=true'); await until(() => h('OPEN>0'), 15000); await sleep(1500)
    check(await h('OPEN>0'), 'a false HongMix was reached'); check(!(await p('link.ok')) && await p('!mic && !st'), 'welcome without a proof, with "-", nothing or zeros: not in, no microphone asked'); await h.close(); await p.close() }
  {	const [h, p] = await room('window.OTHER="sha-256 aa|sha-256 bb"'); check(await until(() => p('/not the HongMix/.test(document.body.innerText)'), 15000), 'a proof made for another connection (someone in between): refused'); check(await p('!link.ok && !mic'), 'and no microphone'); await h.close(); await p.close() }
  {	const [h, p] = await room(); const inn = await until(() => p('link.ok && !!mic && page==="Who"'), 20000); check(inn, 'the real one gets in: ' + await p('link.steps.join(", ")')); await p('next()'); await until(() => p('!!link.pc && link.pc.connectionState==="connected"'), 15000)
    const track = 'link.pc.getTransceivers()[0].sender.track'
    check(await p(`page==="Test" && mic.enabled && ${track}===null`), 'sound page: the level bar has the microphone, the connection does not')
    await p('link.vdo&&0'); await p('E("tGo").click()'); check(await p(`${track}===null && !mic.enabled`), 'inside, no key open: no microphone in the connection')
    await p('up=true; applyTalk(new Set(["dir"]))'); await sleep(200); check(await p(`${track}===mic && mic.enabled`), 'talking: the microphone goes out')
    const heard = async () => h('(async()=>{const c=[...peers.values()][0];const r=await c.pc.getStats();let b=0;r.forEach(x=>{if(x.type==="inbound-rtp")b+=x.bytesReceived||0});return b})()'), a = await heard(); await sleep(700); const b = await heard(); check(b > a, `the Mac gets it (${b - a} bytes)`)
    await p('E("aHead").click()'); await sleep(300); check(await p(`page==="Test" && talk.size===0 && ${track}===null`), 'the headphone key closes it'); const x = await heard(); await sleep(700); check(await heard() - x < 200, 'nothing arrives any more'); await p('E("tGo").click()')
    // the Mac's addresses: none of its own network in the handshake, all of them after the proof
    const sdp = await p('link.vdo.connections.get(link.hub).viewer.pc.remoteDescription.sdp'), own = sdp.split('\n').filter(l => / typ host/.test(l) || / raddr (?!0\.0\.0\.0 )/.test(l))
    check(/ typ (srflx|relay)/.test(sdp) && !own.length, `before the proof: no address of the Mac's own network (${own.length} of ${sdp.split('a=candidate').length - 1})`)
    const again = await h(`(async()=>{const c=[...vdo.connections.values()].map(x=>x.publisher).find(x=>x&&x.pc),d=c.pc.localDescription,has=/ typ host/.test(d.sdp),r=await vdo._encryptMessage(JSON.stringify(d)),o=JSON.parse(await vdo._decryptMessage(r[0],r[1])).sdp;return JSON.stringify([has,/ typ host/.test(o)||/ raddr (?!0\\.0\\.0\\.0 )/.test(o),/a=fingerprint/.test(o)])})()`)
    check(again === '[true,false,true]', 'a description made later: its own network\'s addresses are taken out ' + again)
    await h(`window.LONG=0;{const f=JSON.parse;JSON.parse=(t,...a)=>{if(typeof t==='string'&&t.length>18000)LONG++;return f(t,...a)}}`)
    await p(`link.vdo.connections.get(link.hub).viewer.dataChannel.send(JSON.stringify({pipe:{t:'x'.repeat(40000)}}));link.hm.send('"'+'x'.repeat(40000)+'"')`); await sleep(700); check(await h('LONG') === 0 && await p('link.ok'), 'far too long messages are not even read (' + await h('LONG') + ')')
    await h('LONG=0;{const f=JSON.parse;window.BIN=0;JSON.parse=(t,...a)=>{if(typeof t!=="string")BIN++;return f(t,...a)}}'); await p(`link.vdo.connections.get(link.hub).viewer.dataChannel.send(new TextEncoder().encode('{"pipe":{"t":"x"}}'));link.hm.send(new Uint8Array(40000))`); await sleep(500)
    check(await h('BIN') === 0 && await p('link.ok'), 'binary messages are refused unread (' + await h('BIN') + ')')
    const kind = (a, b) => h(`(async()=>{const c={p:'x',pc:{getStats:async()=>new Map([['t',{id:'t',type:'transport',selectedCandidatePairId:'q'}],['q',{id:'q',localCandidateId:'a',remoteCandidateId:'b',currentRoundTripTime:.01}],['a',Object.assign({id:'a'},${JSON.stringify(a)})],['b',Object.assign({id:'b'},${JSON.stringify(b)})]])}};await way(c);return c.path})()`)
    const hid = { candidateType: 'prflx' }, ways = [await kind({ candidateType: 'host', address: '2001:db8::5' }, hid), await kind({ candidateType: 'host' }, hid), await kind({ candidateType: 'srflx', address: '192.0.2.1' }, hid), await kind({ candidateType: 'host', address: '10.0.0.2' }, hid), await kind({ candidateType: 'host', address: '10.0.0.2' }, { candidateType: 'host', address: '10.0.0.3' }), await kind({ candidateType: 'relay' }, hid)]
    check(ways.join() === 'direct,direct,direct,local,local,relay', 'a hidden address: local only from an address of this network (' + ways + ')')
    check(/ typ host/.test(await p('link.pc.remoteDescription.sdp')) && await p('new Promise(k=>setTimeout(async()=>{await link.ping();k(link.path)},1500))') !== 'relay', 'after it: all addresses, the direct way')
    check(await until(() => h('[...peers.values()].some(c=>c.path==="local"||c.path==="direct")'), 9000), 'the way is measured on the Mac')
    // words from the handshake server, not from the connection
    const n = await p('st.me.role'); await p(`link.vdo._handleFallbackData({UUID:link.hub,pipe:{t:'state',n:1e9,me:{seat:'s1',num:1,role:'EVIL',name:'',dir:true,tally:'p'},seats:[],rows:{}},__fallback:true})`); check(await p('st.me.role') === n, 'a message put in by the handshake server is not read')
    await h(`FROM.length=0; vdo._handleFallbackData({UUID:[...peers.keys()][0],pipe:{t:'talk',to:['all']},__fallback:true})`); check(await h('!FROM.some(m=>m.t==="talk"&&m.to[0]==="all")'), 'nor on the Mac')
    const k = await p('link.vdo.connections.size'); await p(`link.vdo._handleSDP({UUID:'evil',session:'x',streamID:Q.get('r'),description:{type:'offer',sdp:link.pc.localDescription.sdp}})`); check(await p('link.vdo.connections.size') === k, 'an unsealed offer is not answered')
    // texts and numbers of others
    const pwn = '<img src=x onerror=window.PWN=1>'
    await h(`HUB.state([...P.keys()][0],{me:{seat:'s1',num:1,role:'A',name:'B',dir:false,tally:'i'},seats:[{id:'s1',num:1,role:'A',name:'B',on:true},{id:'s2',num:'${pwn}',role:'${pwn}',name:'${pwn}',dir:false,on:true}],who:['${pwn}'],lead:[],call:{id:1,k:'s:s2',name:'${pwn}',num:'"><script>window.PWN=1</'+'script>',all:false,dir:false}})`)
    await sleep(500); check(await p(`!window.PWN && !document.querySelector('main img[onerror]') && !document.querySelector('main script') && document.querySelector('main').textContent.includes('<img')`), 'names, roles and numbers are text or nothing')
    await h(`HUB.state([...P.keys()][0],{seats:[{id:'s2',num:2,role:'Director',name:'Director',dir:false,on:true}],who:['Director'],lead:[]})`); await sleep(300); check(await p(`!/talking/.test(rows.get('dir').q.textContent)`), 'a camera called Director is not shown as the director')
    for (const m of ['null', '[]', '1', '"x"', '{"t":"state"}', '{"t":"state","n":1e12,"me":null,"seats":5}', '{"t":"sdp","d":null}', '{"t":"ice","c":{"candidate":5}}', '{"t":"pong","i":{}}']) await p(`link.got(${m}).catch(()=>{})`)
    check(await p('link.ok && page==="Air"'), 'broken messages change nothing')
    // more visitors than the hub holds
    await h(`for(let i=0;i<70;i++){vdo.dispatchEvent(new CustomEvent('dataChannelOpen',{detail:{type:'publisher',uuid:'f'+i}}))}`); check(await h('peers.size<=60 && [...peers.values()].some(c=>c.pc)'), 'a crowd: 60 at most, whoever is in stays in');
    // too long, too many
    await h('FROM.length=0'); await p(`link.hm.send(JSON.stringify({t:'talk',to:['s:'+'x'.repeat(2500)]}));link.hm.send(JSON.stringify({t:'talk',to:['mark']}))`); await sleep(500)
    check(await h(`FROM.some(m=>m.t==='talk'&&m.to[0]==='mark')&&!FROM.some(m=>m.t==='talk'&&m.to[0].length>2000)`), 'a message over 2 KB stops at the hub page')
    await h('FROM.length=0'); const t0 = Date.now(); await p(`for(let i=0;i<4000;i++){try{link.hm.send('{"t":"talk","to":["dir"]}')}catch(e){}}`); const out = await until(() => h('![...peers.values()].some(c=>c.pc)'), 8000)
    check(out && await h('FROM.length') <= 90, `4000 messages at once: ${await h('FROM.length')} reach HongMix, the sender is out after ${Date.now() - t0} ms`)
    // many who only ask
    await h('PCS.length=0'); await h(`Promise.all(Array.from({length:150},(_,i)=>vdo._handlePlayRequest({UUID:'q'+(i%2?i:0),streamID:vdo.state.streamID,session:'s'+i})))`)
    const alive = await h('PCS.filter(x=>x.signalingState!=="closed").length'); check(await h('PCS.length') >= 150 && alive <= 45, `150 who only ask: ${alive} connections are kept open`)
    await h.close(); await p.close() }
} finally { const end = new Promise(r => c.on('exit', r)); c.kill(); await end; rmSync(ud, { recursive: true, force: true, maxRetries: 5 }) }
console.log(bad ? `FAILED: ${bad}` : 'PASS: hostile pages'); process.exit(bad ? 1 : 0)
