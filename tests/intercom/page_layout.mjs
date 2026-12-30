// The phone page in every window size, drawn from made-up states: no app, no network (everything but the page itself is blocked).
//   node tests/intercom/page_layout.mjs [--shots dir] [--picture file.png] [--only 1024x768] [--quick] [--net] [--idle]
// --quick: only the behavior and safety checks. --net: also a real connection between two pages of this Chrome through the
// public handshake server with a random room: shows that the page works under its own Content-Security-Policy.
// --idle: what the page costs a browser while nothing happens (30 s each). --picture: shown as the Program picture.
// Needs Node 22 or later and Google Chrome. One headless Chrome, one page at a time. See phone_sim.md.
import { spawn } from 'node:child_process'
import { createServer } from 'node:http'
import { mkdtempSync, rmSync, writeFileSync, mkdirSync, readFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const arg = (n) => { const i = process.argv.indexOf('--' + n); return i < 0 ? '' : (process.argv[i + 1] ?? '--').startsWith('--') ? true : process.argv[i + 1] }
const SHOTS = arg('shots'), ONLY = arg('only'), CHROME = process.env.CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
const PICTURE = arg('picture') ? readFileSync(String(arg('picture'))).toString('base64') : ''
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const VERBOSE = arg('verbose')
let failed = 0, passed = 0
const check = (ok, what) => { if (ok) { passed++; if (VERBOSE) console.log('PASS  ' + what) } else { failed++; console.log('FAIL  ' + what) } }
const page = readFileSync(new URL('../../Resources/intercom-phone.html', import.meta.url), 'utf8')
const sdk = page.match(/<script src="https:\/\/cdn[^>]*><\/script>/)[0]

// ---- the other end of --net: a page that plays HongMix with the same messages (INTERCOM-PROTOCOL.md)
const hub = `<!DOCTYPE html>${sdk}<script>
const H = new URLSearchParams(location.hash.slice(1)), hex = b => [...new Uint8Array(b)].map(x => x.toString(16).padStart(2, '0')).join(''), te = new TextEncoder(), got = [];
const mac = async s => hex(await crypto.subtle.sign('HMAC', await crypto.subtle.importKey('raw', te.encode(H.get('t')), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']), te.encode(s)));
let pc, hm, n = 0; const state = ${JSON.stringify({ t: 'state', me: { seat: 'X', num: 2, role: 'Cam', name: 'A', dir: false, tally: 'p' }, seats: [], rows: { dir: { on: true, vol: 100 }, all: { on: true, vol: 100 }, pgm: { on: false, vol: 60 } }, who: [], ask: [], macName: 'HongMix', pic: true })};
(async () => { const v = window.v = new VDONinjaSDK({ password: H.get('k'), salt: 'vdo.ninja' }); await v.connect();
  const say = (u, m) => v.sendData(m, { uuid: u, type: 'publisher' });
  v.addEventListener('dataChannelOpen', e => { window.mn = 'n' + Math.random(); say(e.detail.uuid, { t: 'hi', v: +H.get('v') || 1, n: mn }); });
  v.addEventListener('dataReceived', async e => { const m = e.detail.data, u = e.detail.uuid; got.push(m);
    if (m.t === 'hello') { const cert = d => /a=fingerprint:(\\S+ [0-9A-Fa-f:]+)/.exec(d.sdp)[1].toLowerCase(), k = v.connections.get(u).publisher.pc, f = cert(k.localDescription) + '|' + cert(k.remoteDescription);
      if (m.p !== await mac('p|' + mn + '|' + m.n + '|' + m.dev + '|' + f)) return got.push({ t: 'BADPROOF' });
      say(u, { t: 'welcome', p: await mac('m|' + m.n + '|' + mn + '|' + f) }); say(u, { ...state, n: ++n });
      pc = new RTCPeerConnection(); const c = new AudioContext(), o = c.createOscillator(), d = c.createMediaStreamDestination(); o.connect(d); o.start(); pc.addTrack(d.stream.getAudioTracks()[0], d.stream);
      hm = pc.createDataChannel('hm'); hm.onmessage = x => { const y = JSON.parse(x.data); got.push(y); if (y.t === 'ping') hm.send(JSON.stringify({ t: 'pong', i: y.i })); };
      pc.onicecandidate = x => x.candidate && say(u, { t: 'ice', pc: 'm', c: x.candidate.toJSON() });
      await pc.setLocalDescription(); say(u, { t: 'sdp', pc: 'm', d: { type: 'offer', sdp: pc.localDescription.sdp } }); }
    if (m.t === 'sdp') await pc.setRemoteDescription(m.d); if (m.t === 'ice' && m.c) pc.addIceCandidate(m.c).catch(() => {}); });
  await v.announce({ streamID: H.get('r'), audio: false, video: false }); window.ready = true; })();
</script>`
const asked = []
const server = createServer((q, r) => { asked.push(q.url); r.writeHead(200, { 'content-type': 'text/html; charset=utf-8' }); r.end(q.url.startsWith('/hub') ? hub : q.url.startsWith('/frame') ? `<iframe src="/${q.url.slice(6)}#${LINK}" width=600 height=500></iframe>` : page) })
await new Promise((r) => server.listen(0, '127.0.0.1', r))
const base = `http://localhost:${server.address().port}/`

// ---- Chrome
const dir = mkdtempSync(join(tmpdir(), 'hm-layout-'))
const chrome = spawn(CHROME, ['--headless=new', '--remote-debugging-port=0', '--user-data-dir=' + dir, '--no-first-run', '--mute-audio', '--hide-scrollbars',
	'--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', '--disable-features=AudioServiceOutOfProcess,AudioServiceSandbox', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] })
const wsURL = await new Promise((ok, no) => { let s = ''; chrome.stderr.on('data', (d) => { s += d; const m = s.match(/ws:\/\/\S+/); if (m) ok(m[0]) }); chrome.on('exit', () => no(new Error('Chrome ended'))) })
const ws = new WebSocket(wsURL); await new Promise((r) => { ws.onopen = r })
for (const q of ['SIGINT', 'SIGTERM']) process.on(q, () => { chrome.kill(); process.exit(1) })
let id = 0; const waiting = new Map(), problems = [], requests = []
ws.onmessage = (e) => {
	const m = JSON.parse(e.data), w = waiting.get(m.id)
	if (w) { waiting.delete(m.id); m.error ? w[1](new Error(m.error.message)) : w[0](m.result) }
	else if (m.method === 'Runtime.exceptionThrown') problems.push(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text)
	else if (m.method === 'Network.requestWillBeSent') requests.push(m.params.request.url)
}
const cdp = (method, params = {}, sessionId) => new Promise((ok, no) => { const n = ++id, late = setTimeout(() => { if (waiting.delete(n)) no(new Error('no answer to ' + method + ' ' + (params.expression ?? '').slice(0, 200))) }, 25000)
	waiting.set(n, [(x) => { clearTimeout(late); ok(x) }, (x) => { clearTimeout(late); no(x) }]); ws.send(JSON.stringify({ id: n, method, params, sessionId })) })
const LINK = 'r=roomroomroomroomroomroom&k=keykeykeykeykeykeykeykey&s=open&t=SECRETSECRETSECRETSECRET'

class Page {
	static async open(url, { w = 390, h = 844, touch = true, font = 16, net = false } = {}) {
		const p = new Page(); p.ctx = (await cdp('Target.createBrowserContext')).browserContextId
		p.id = (await cdp('Target.createTarget', { url: 'about:blank', browserContextId: p.ctx })).targetId
		p.s = (await cdp('Target.attachToTarget', { targetId: p.id, flatten: true })).sessionId
		for (const d of ['Page', 'Runtime', 'Network']) await cdp(d + '.enable', {}, p.s)
		if (!net) await cdp('Network.setBlockedURLs', { urls: ['*cdn.jsdelivr.net*', '*vdo.ninja*'] }, p.s)
		if (font !== 16) await cdp('Page.setFontSizes', { fontSizes: { standard: font, fixed: font } }, p.s)
		await cdp('Page.addScriptToEvaluateOnNewDocument', { source: `window.__csp = []; document.addEventListener('securitypolicyviolation', e => __csp.push(e.violatedDirective + ' ' + e.blockedURI));
			window.__mic = 0; const g = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices); navigator.mediaDevices.getUserMedia = c => { __mic++; window.__asked = c; return g(c); };` }, p.s)
		await p.size(w, h, touch); await cdp('Page.navigate', { url }, p.s); await p.until('document.readyState === "complete"'); return p
	}
	async size(w, h, touch = true) {
		await cdp('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: 1, mobile: touch }, this.s)
		await cdp('Emulation.setTouchEmulationEnabled', { enabled: touch, maxTouchPoints: touch ? 5 : 1 }, this.s)
		await sleep(60)
	}
	async run(expression) {
		const r = await cdp('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true, userGesture: true }, this.s)
		if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text)
		return r.result.value
	}
	async until(x, ms = 8000) { const t = Date.now(); while (Date.now() - t < ms) { if (await this.run(x).catch(() => false)) return true; await sleep(60) } return false }
	async at(i) { return this.run(`(() => { const r = E('${i}').getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 } })()`) }
	mouse(type, p, buttons = 0) { return cdp('Input.dispatchMouseEvent', { type, x: p.x, y: p.y, button: type === 'mouseMoved' ? (buttons ? 'left' : 'none') : 'left', buttons, clickCount: 1 }, this.s) }
	touch(type, p) { return cdp('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' || type === 'touchCancel' ? [] : [p] }, this.s) }
	key(type, key, code = key, extra = {}) { return cdp('Input.dispatchKeyEvent', { type, key, code, windowsVirtualKeyCode: key === ' ' ? 32 : key === 'Escape' ? 27 : key === 'Enter' ? 13 : key === 'Tab' ? 9 : key.charCodeAt(0), ...(type === 'keyDown' && key.length === 1 ? { text: key } : {}), ...extra }, this.s) }
	async press(k, code) { await this.key('keyDown', k, code); await this.key('keyUp', k, code) }
	async shot(n) { if (!SHOTS) return; mkdirSync(String(SHOTS), { recursive: true }); const r = await cdp('Page.captureScreenshot', { format: 'png' }, this.s); writeFileSync(join(String(SHOTS), n + '.png'), Buffer.from(r.data, 'base64')) }
	async close() { await cdp('Target.disposeBrowserContext', { browserContextId: this.ctx }) }
}

// ---- made-up people
const ROLE = { ko: ['지미집', '스테디캠', '무선 카메라', '풀샷', '객석', '핸드헬드', '레일'], en: ['Jib', 'Steadicam', 'Wireless', 'Wide shot', 'Audience', 'Handheld', 'Rail'] }
function state(dirSeat, n, lang, o = {}) {
	const long = lang === 'ko' ? '아주긴역할이름열여섯글자까지됩니' : 'WWWWWWWWWWWWWWWW'
	const seats = [...Array(n)].map((_, i) => ({ id: 's' + i, num: o.long && i === 1 ? null : i + 1, role: o.long ? long : ROLE[lang][i % 7], name: o.long ? long : (lang === 'ko' ? '사람' : 'Person ') + (i + 1), dir: false,
		tally: 'pniii'[i % 5], on: i % 6 !== 5, talk: i === 2 && !o.quiet, free: i % 6 === 5, lost: i === 3 }))
	const director = { id: 'd', num: null, role: lang === 'ko' ? '감독' : 'Director', name: lang === 'ko' ? '감독님' : 'Dana', dir: true, tally: 'u', on: true, talk: false, free: false }
	const all = dirSeat ? [director, ...seats] : seats, me = dirSeat ? director : seats[0], rows = { dir: { on: true, vol: 100 }, all: { on: true, vol: 80 }, pgm: { on: false, vol: 40 } }
	for (const s of all) rows['s:' + s.id] = { on: true, vol: 100 }
	if (o.tally) me.tally = o.tally
	return { t: 'state', n: 1, me: { seat: me.id, num: me.num, role: me.role, name: me.name, dir: dirSeat, tally: me.tally, wait: false }, seats: all, rows, mic: false, snd: false,
		who: o.quiet ? [] : n === 20 && dirSeat ? seats.slice(1, 6).map((x) => x.name) : [dirSeat ? (seats[2] ?? seats[0]).name : director.name], call: (dirSeat || o.call) && !o.quiet ? { id: 's0', k: 's:s0', name: seats[0].name, num: 1, all: false } : null, macName: 'HongMix', pic: o.pic !== false, edit: o.edit !== false,
		ask: o.ask ? [{ id: 'a', name: seats[0].name, from: '3', to: '5' }] : [] }
}
/** The page as it is during a show: connected, microphone there, everything it sends kept in __sent. */
const draw = (s, extra = '') => `(() => { window.__sent ??= []; link.ok = true; link.send = m => __sent.push(m); up = true; link.rtt = 42; link.path = 'direct';
	if (!mic) { ac ??= new AudioContext(); level ??= ac.createAnalyser(); mic = ac.createMediaStreamDestination().stream.getAudioTracks()[0]; Object.defineProperty(mic, 'label', { value: ${JSON.stringify(/[가-힣]/.test(s.me.role) ? '블루투스 이어폰' : 'Bluetooth earphones')} }); }
	gotState(${JSON.stringify(s)}); if (page !== 'Air') show('Air'); ${extra}; draw(); return st.seats.length })()`

/** Everything a person could complain about, by measuring. */
const look = `(() => {
	const bad = [], W = innerWidth, H = innerHeight, seen = e => e.checkVisibility({ visibilityProperty: true }) && !e.closest('svg');
	const label = e => (e.id ? '#' + e.id : e.tagName.toLowerCase() + '.' + e.className) + ' "' + (e.textContent || '').trim().slice(0, 18) + '"';
	if (document.scrollingElement.scrollWidth > W) bad.push('sideways scroll ' + document.scrollingElement.scrollWidth);
	for (const e of document.querySelectorAll('.rows,.a,#sAir,#aAsk,.sheet')) if (seen(e) && e.scrollWidth > e.clientWidth + 1) bad.push('scrolls sideways ' + label(e));
	const texts = [];
	for (const e of document.querySelectorAll('main *')) {
		if (!seen(e) || e.tagName === 'OPTION' || e.tagName === 'SELECT') continue;
		const own = [...e.childNodes].filter(n => n.nodeType === 3 && n.textContent.trim()); if (!own.length) continue;
		const box = (e.closest('.cam .my') ? e.closest('.a') : e.closest('button') || e.closest('.k,.v,.card,.note') || e).getBoundingClientRect();
		for (const n of own) { const r = document.createRange(); r.selectNodeContents(n); for (const q of r.getClientRects()) {
			if (!q.width) continue; const air = q.height * 0.13; texts.push([e, { left: q.left, right: q.right, top: q.top + air, bottom: q.bottom - air }]);   // the letters, not the space above and below them
			if (q.left < -1 || q.right > W + 1) bad.push('text outside the window ' + label(e));
			if (q.left < box.left - 1 || q.right > box.right + 1 || q.top < box.top - 3 || q.bottom > box.bottom + 3) bad.push('text outside its box ' + label(e)); } }
	}
	for (let i = 0; i < texts.length; i++) for (let j = i + 1; j < texts.length; j++) { const [a, p] = texts[i], [b, q] = texts[j];
		if (a === b || !!a.closest('.foot,.wf') !== !!b.closest('.foot,.wf') || a.closest('.a,.rows,.foot,.bar,.rp,.note') !== b.closest('.a,.rows,.foot,.bar,.rp,.note')) continue;
		if (Math.min(p.right, q.right) - Math.max(p.left, q.left) > 2 && Math.min(p.bottom, q.bottom) - Math.max(p.top, q.top) > 4) bad.push('text over text ' + label(a) + ' / ' + label(b)); }
	for (const e of document.querySelectorAll('button,select,summary,input')) { if (!seen(e)) continue; const r = e.getBoundingClientRect();
		if (r.height < 43.9 || r.width < 43.9) bad.push('small target ' + Math.round(r.width) + 'x' + Math.round(r.height) + ' ' + label(e)); }
	for (const e of document.querySelectorAll('button,input,select')) { if (!seen(e)) continue;
		e.scrollIntoView({ block: 'center' }); const r = e.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2, t = document.elementFromPoint(x, y);
		if (r.top < -1 || r.bottom > H + 1 && r.height < H || !(t === e || e.contains(t))) bad.push('cannot be reached ' + label(e) + ' covered by ' + (t ? label(t) : 'nothing')); }
	for (const e of document.querySelectorAll('.rows,.a,#sAir,#aAsk,.sheet')) e.scrollTop = 0; scrollTo(0, 0);
	return [...new Set(bad)];
})()`
const always = (ids) => `${JSON.stringify(ids)}.filter(i => { const r = E(i).getBoundingClientRect(); return r.top < -1 || r.bottom > innerHeight + 1 })`

const SIZES = [[320, 568], [390, 844], [430, 932], [844, 390], [507, 1024], [768, 1024], [834, 1194], [1024, 768], [1194, 834], [1366, 1024], [1440, 900], [1920, 1080]]
async function layout(name, w, h, dirSeat, lang, n, o = {}) {
	const p = await Page.open(`${base}?x#${LINK}&lang=${lang}`, { w, h, touch: w < 1440 && !o.mouse, font: o.font })
	await p.run(draw(state(dirSeat, n, lang, o), `view.want = ${!o.off}; others = ${!!o.others}; ${o.lost ? "up = false; st.me.tally = 'u'" : ''}`))
	if (o.pic !== false && !o.off) await p.run(PICTURE ? `new Promise((ok) => { const m = new Image(); m.onload = () => { const c = E('aC'); c.width = m.width; c.height = m.height; c.getContext('2d').drawImage(m, 0, 0); ok() }; m.src = 'data:image/png;base64,${PICTURE}' })`
		: `(() => { const c = E('aC'); c.width = 640; c.height = 360; const x = c.getContext('2d'); x.fillStyle = '#35506b'; x.fillRect(0, 0, 640, 360); x.fillStyle = '#c9b48a'; x.fillRect(200, 90, 240, 270) })()`)
	await sleep(40)
	for (const b of await p.run(look)) check(false, `${name}: ${b}`)
	if (!dirSeat) { const c = await p.run(`getComputedStyle(document.body).backgroundColor`), want = { p: 'rgb(224, 36, 41)', n: 'rgb(18, 153, 79)', i: 'rgb(28, 35, 44)', u: 'rgb(74, 82, 94)', x: 'rgb(201, 105, 26)' }[o.lost ? 'x' : o.tally ?? 'p']; check(c === want, `${name}: the color of the tally (${c})`) }
	const lost = await p.run(always(dirSeat ? (w >= 600 || h < 500 ? ['aAll'] : []).concat(o.quiet ? [] : 'aRp') : o.others ? ['aNum', 'aSt'] : ['aBig', 'aNum', 'aSt']))
	if (!(o.font > 16)) check(!lost.length, `${name}: not in sight without scrolling: ${lost}`)
	check((await p.run('__csp')).length === 0, `${name}: policy ${await p.run('__csp')}`)
	await p.shot(name); await p.close()
}

try {
	if (!arg('quick') || arg('keyboard')) {
		for (const [w, h] of SIZES) { if (arg('keyboard') || ONLY && ONLY !== `${w}x${h}`) continue
			for (const d of [true, false]) for (const lang of ['ko', 'en']) for (const n of [4, 20]) await layout(`${w}x${h}-${d ? 'director' : 'camera'}-${lang}-${n}`, w, h, d, lang, n)
			for (const d of [true, false]) { const who = d ? 'director' : 'camera'
				for (const n of [1, 8]) await layout(`x-${w}x${h}-${who}-ko-${n}`, w, h, d, 'ko', n, { quiet: true })
				for (const lang of ['ko', 'en']) await layout(`x-${w}x${h}-${who}-${lang}-long`, w, h, d, lang, 8, { long: true, ask: d })
				await layout(`x-${w}x${h}-${who}-ko-text200`, w, h, d, 'ko', 8, { font: 32 }) }
			for (const lang of ['ko', 'en']) {
				for (const t of ['n', 'i', 'u']) await layout(`t-${w}x${h}-camera-${lang}-${t}${t === 'n' ? '' : '-off'}`, w, h, false, lang, 4, { tally: t, off: t !== 'n', quiet: t === 'i' })
				await layout(`t-${w}x${h}-camera-${lang}-lost`, w, h, false, lang, 4, { lost: true, off: true, quiet: true }); await layout(`t-${w}x${h}-camera-${lang}-call`, w, h, false, lang, 4, { call: true })
				if (w < 600 || h < 500) for (const [n, o] of [[4, { call: true }], [20, {}], [8, { long: true }], [8, { font: 32 }]]) await layout(`o-${w}x${h}-camera-${lang}-${n}${o.long ? '-long' : o.font ? '-text200' : ''}`, w, h, false, lang, n, { others: true, tally: 'n', ...o }) }
			await layout(`x-${w}x${h}-camera-ko-nopic`, w, h, false, 'ko', 4, { pic: false })
			await layout(`x-${w}x${h}-director-ko-nopic`, w, h, true, 'ko', 8, { pic: false })
			await layout(`x-${w}x${h}-director-ko-picoff`, w, h, true, 'ko', 8, { off: true })
			// the pages before the show
			for (const lang of ['ko', 'en']) for (const s of ['First', 'Who', 'Test']) {
				const p = await Page.open(`${base}?x#${LINK}&lang=${lang}`, { w, h, touch: w < 1440 })
				if (s !== 'First') await p.run(draw(state(false, 8, lang), s === 'Who' ? `st.me.seat = null; page = 'First'; who(); picked = 's5'; fillSeats(); fields()` : `show('Test'); devices()`))
				else await p.run(`document.querySelector('details').open = true`)
				for (const b of await p.run(look)) check(false, `${w}x${h} ${s} ${lang}: ${b}`); check(true); await p.shot(`y-${w}x${h}-${s}-${lang}`); await p.close()
			}
			console.log(`      ${w}x${h}: ${passed} passed, ${failed} failed so far`)
		}
		// a name being changed on a phone held sideways, the keyboard takes most of the height
		const p = await Page.open(`${base}?x#${LINK}&lang=ko`, { w: 844, h: 170 })
		await p.run(draw(state(false, 8, 'ko'), 'who()'))
		for (const i of ['wNum', 'wRole', 'wName']) { await p.run(`E('${i}').focus(); E('${i}').scrollIntoView({ block: 'nearest' })`); check(await p.run(`(() => { const r = E('${i}').getBoundingClientRect(); return r.height > 40 && r.top >= -1 && r.bottom <= innerHeight + 1 })()`), `keyboard open: ${i} in sight ${await p.run(`JSON.stringify([E('${i}').getBoundingClientRect(), innerHeight, scrollY, document.activeElement.id])`)}`) }
		await p.close()
	}

	// ---- talking
	const url = `${base}?x#${LINK}&lang=en`, talk = (p) => p.run('[...talk].join()')
	{	const p = await Page.open(url, { w: 834, h: 1194 }); await p.run(draw(state(true, 8, 'en')))
		const c = await p.at('aAll')
		await p.touch('touchStart', c); check(await talk(p) === 'all', 'finger down on Talk to everyone talks')
		await p.run('window.__n = __sent.length'); await sleep(400)
		for (const [w, h] of [[1194, 834], [834, 1194], [507, 1194], [844, 390], [834, 1194]]) { await p.size(w, h); check(await talk(p) === 'all', `still talking after turning to ${w}x${h}`) }
		await p.run(draw({ ...state(true, 7, 'en'), n: 2 })); check(await talk(p) === 'all', 'still talking after a new state')
		check(await p.run('__sent.slice(__n).filter(m => m.t === "talk").length') === 0, 'no talk message while turning')
		await p.touch('touchEnd', c); check(await talk(p) === '', 'finger up after turning ends the talk')
		await p.touch('touchStart', c); await sleep(300); await p.size(1194, 834); await p.touch('touchEnd', c); check(await talk(p) === '', 'finger up in the other direction ends the talk')
		await p.size(834, 1194); await p.touch('touchStart', c); await sleep(300); await p.touch('touchCancel', c); check(await talk(p) === '', 'a finger the system takes away ends the talk')
		await p.touch('touchStart', c); await p.touch('touchEnd', c); check(await talk(p) === 'all', 'a tap keeps it open'); await p.touch('touchStart', c); await p.touch('touchEnd', c); check(await talk(p) === '', 'a second tap ends it')
		check(!(await p.run(`E('aKeys').checkVisibility()`)), 'no key hint on a touch screen'); await p.close() }
	{	const p = await Page.open(url, { w: 1440, h: 900, touch: false }); await p.run(draw(state(true, 20, 'en')))
		const c = await p.at('aAll')
		check(await p.run(`E('aKeys').checkVisibility()`), 'key hint with a mouse')
		await p.mouse('mouseMoved', c); await p.mouse('mousePressed', c, 1); check(await talk(p) === 'all', 'mouse down talks'); await sleep(300)
		await p.mouse('mouseReleased', c); check(await talk(p) === '', 'mouse up ends it')
		await p.mouse('mousePressed', c, 1); await p.mouse('mouseMoved', { x: 5, y: 5 }, 1); await p.mouse('mouseReleased', { x: 5, y: 5 }); check(await talk(p) === '', 'a quick release outside does not keep it open')
		await p.mouse('mousePressed', c, 1); await p.mouse('mouseReleased', c); check(await talk(p) === 'all', 'a click keeps it open'); await p.press('Escape'); check(await talk(p) === '', 'Esc ends it')
		await p.mouse('mousePressed', c, 1); await sleep(300); await p.run(`dispatchEvent(new Event('blur'))`); check(await talk(p) === '', 'leaving the window while the mouse is held ends it'); await p.mouse('mouseReleased', c); check(await talk(p) === '', '… and stays ended')
		await p.mouse('mousePressed', c, 1); await sleep(300); await p.run(`Object.defineProperty(document, 'hidden', { value: true, configurable: true }); document.dispatchEvent(new Event('visibilitychange'))`); check(await talk(p) === '', 'a hidden tab ends it'); await p.run('delete document.hidden'); await p.mouse('mouseReleased', c)
		await p.key('keyDown', ' ', 'Space'); check(await talk(p) === 'all', 'Space talks to everyone at first'); await p.key('keyDown', ' ', 'Space', { autoRepeat: true }); await p.key('keyUp', ' ', 'Space'); check(await talk(p) === '', 'Space up ends it')
		await p.press('3', 'Digit3'); check(await p.run('chosen()') === 's:s2', '3 chooses number 3'); await sleep(1000)
		await p.press('1', 'Digit1'); await p.press('2', 'Digit2'); check(await p.run('chosen()') === 's:s11', '1 2 chooses number 12')
		check(await p.run(`document.querySelectorAll('.k.sel').length`) === 1, 'the chosen row is marked')
		await p.key('keyDown', ' ', 'Space'); check(await talk(p) === 's:s11', 'Space talks to number 12'); await p.run(`dispatchEvent(new Event('blur'))`); check(await talk(p) === '', 'leaving the window while Space is held ends it'); await p.key('keyUp', ' ', 'Space')
		await p.key('keyDown', ' ', 'Space'); await p.press('Escape'); check(await talk(p) === '', 'Esc while Space is held ends it'); await p.key('keyUp', ' ', 'Space'); check(await talk(p) === '', '… and stays ended')
		await sleep(1000); await p.press('0', 'Digit0'); check(await p.run('chosen()') === 'all', '0 chooses everyone')
		await p.mouse('mousePressed', await p.at('aMic'), 1); await p.mouse('mouseReleased', await p.at('aMic')); check(await p.run('micOff'), 'microphone off'); await p.key('keyDown', ' ', 'Space'); check(await talk(p) === '' && await p.run('micOff'), 'Space neither talks nor presses the microphone button again'); await p.key('keyUp', ' ', 'Space')
		await p.run(`E('aMic').click(); who(); E('wName').focus()`); await p.run(`E('wName').value = ''`); await p.press(' ', 'Space'); await p.press('3', 'Digit3'); check(await p.run(`E('wName').value`) === ' 3' && await talk(p) === '', 'keys only type while a text field has the focus'); await p.close() }
	{	const p = await Page.open(url, { w: 1440, h: 900, touch: false }); await p.run(draw(state(false, 8, 'en')))
		await p.key('keyDown', ' ', 'Space'); check(await talk(p) === 'dir', 'camera: Space talks to the director'); await p.key('keyUp', ' ', 'Space')
		await p.press('4', 'Digit4'); check(await p.run('chosen()') === 's:s3', 'camera: 4 chooses number 4'); await p.key('keyDown', ' ', 'Space'); check(await talk(p) === 's:s3', 'camera: Space talks to number 4'); await p.key('keyUp', ' ', 'Space'); await sleep(1000); await p.press('0', 'Digit0'); check(await p.run('chosen()') === 'all', 'camera: 0 chooses everyone'); await p.close() }

	// ---- what is on the talk screen
	{	const p = await Page.open(url); await p.run(draw(state(true, 8, 'en', { quiet: true })))
		check(await p.run(`E('aRp').hidden && !/No call/.test(document.body.innerText)`), 'no answer bar without a call')
		check(await p.run(`/no number/.test(E('aMy').innerText) && !/UNKNOWN|STANDBY/.test(E('aMy').innerText)`), 'a director without a number: a strip with the pencil, no tally'); check(!(await p.run(`/earphones|MediaStream/i.test(document.body.innerText)`)), 'no device name on the talk screen')
		await p.run(draw(state(true, 8, 'en'))); check(await p.run(`!E('aRp').hidden && /is calling/.test(E('aRp').innerText)`), 'the answer bar comes with a call')
		check(await p.run(`devName('', 'audioinput', 2) + '|' + devName('MediaStreamAudioDestinationNode', 'audioinput', 1) + '|' + devName('USB Mic (05ac:8104)', 'audioinput', 1)`) === 'Microphone 2|Microphone 1|USB Mic', 'technical device names become numbers')
		for (const [w, h] of [[390, 844], [844, 390], [834, 1194], [1194, 834]]) { await p.size(w, h); const y = []; for (const call of [null, { id: 'd', k: 'dir', name: 'Dana', num: null, all: false }]) { await p.run(draw({ ...state(false, 4, 'en'), call })); y.push(await p.run(`Math.round(E('aBig').getBoundingClientRect().top)`)) }
			check(y[0] === y[1], `a call does not move the camera's talk key (${w}x${h}: ${y})`) }
		// everything of the owner's list, by role
		for (const [d, num] of [[true, null], [true, 9], [false, 1]]) { const s = { ...state(d, 4, 'en') }; s.me.num = num; if (d && num) s.me.tally = 'p'; await p.run(`rows.forEach((r) => r.e.remove()); rows.clear(); ` + draw(s, 'view.want = true; others = true'))
			const has = await p.run(`(() => { const vis = (q) => [...document.querySelectorAll(q)].filter((e) => e.checkVisibility()).length, R = [...rows].map(([k, r]) => [k, vis('.k') && [r.L, r.v, r.c, r.t].map((e) => !!e).join()]); return { R, my: E('aMy').innerText, big: E('aBig').checkVisibility(), all: E('aAll').checkVisibility(), call: E('aCall').checkVisibility(), pic: E('aOff').checkVisibility(), next: /Preview|다음 화면/.test(document.body.innerText), mic: ['aMic', 'aSnd', 'aHead'].every((i) => E(i).checkVisibility()), ans: E('aRp').checkVisibility(), net: E('aLink').innerText, pen: vis('.pen,#aEd'), logo: vis('.bar img') } })()`)
			const full = has.R.filter(([k]) => k !== 'pgm' && !(d && k === 'all')), who = d ? 'director' + (num ? ' with a number' : '') : 'camera'
			check(full.length === (d ? 5 : 5) && full.every(([, x]) => x === 'true,true,true,true'), who + ': listen, volume, call and talk on every row ' + JSON.stringify(has.R)); check(has.R.some(([k, x]) => k === 'pgm' && x === 'true,true,false,false'), who + ': Program sound')
			check(d ? has.all && has.call && has.pic && has.ans && !has.big : has.R.map((x) => x[0]).join() === 'dir,all,s:s1,s:s2,s:s3,pgm', who + ': talk and call everyone, picture key, answer / the rows in order'); check(has.mic && has.pen === 1 && has.logo === 1 && /42ms/.test(has.net) && !has.next, who + ': both mutes, earphones, pencil, logo, connection')
			check(num ? has.my.includes(String(num)) && /ON AIR/.test(has.my) : true, who + ': own number and tally') }
		// the camera's two pages, picture, being lost
		await p.size(390, 844); const top = (i) => p.run(`(() => { const e = E('${i}'); return e.checkVisibility() })()`)
		await p.run(draw(state(false, 4, 'en'), 'others = false; view.want = true')); check(await top('aBig') && await top('aOff') && !(await top('aEd')) && await p.run(`[...document.querySelectorAll('.k')].filter((e) => e.checkVisibility()).length`) === 1, 'camera: tally, picture, the big key and the director')
		await p.run(`E('aOth').click()`); check(!(await top('aBig')) && await top('aEd') && await p.run(`[...document.querySelectorAll('.k')].every((e) => e.checkVisibility())`), 'the key opens everyone else'); await p.run(`E('aOth').click()`); check(await top('aBig'), 'and back')
		const sw = async (a, b) => { await p.touch('touchStart', { x: 80, y: a }); for (let i = 1; i < 6; i++) await p.touch('touchMove', { x: 80, y: a + (b - a) * i / 5 }); await p.touch('touchEnd'); await sleep(80) }
		const y0 = await p.run(`E('aOth').getBoundingClientRect().top + 10`); await sw(y0, y0 - 160); check(await p.run('others'), 'a swipe up opens them too'); const y1 = await p.run(`E('aOth').getBoundingClientRect().top - 40`); await sw(y1 - 100, y1); check(!(await p.run('others')), 'a swipe down goes back')
		await p.run(`__sent = []; applyTalk(new Set(['s:s2']))`); check(await p.run(`[...document.querySelectorAll('.k.hot')].filter((e) => e.checkVisibility()).length`) === 1, 'an open key to another number stays in sight on the first page')
		await p.run(`E('aOff').click()`); check(await p.run(`!view.want && E('aOn').checkVisibility() && JSON.parse(localStorage['hm-intercom']).pic === false`), 'video off, remembered'); const big = await p.run(`parseFloat(getComputedStyle(E('aNum')).fontSize)`); await p.run(`E('aOn').click()`); check(big > 200 && await p.run(`parseFloat(getComputedStyle(E('aNum')).fontSize)`) < 180, `without it the number is huge (${Math.round(big)} px)`)
		await p.run(`link.close(); draw()`); check(await p.run(`document.documentElement.dataset.tally === 'x' && /DISCONNECTED/.test(E('aSt').textContent) && talk.size === 0 && E('aBig').disabled && /Connecting/.test(E('aLink').textContent) && st.me.tally === 'u'`), 'lost: orange, no old tally, no open key, keys dimmed'); await p.close() }
	// ---- choosing a number
	{	const p = await Page.open(url), s = state(false, 4, 'en', { quiet: true }), show = (x) => p.run(`gotState(${JSON.stringify(x)})`); s.me = { seat: null, num: null, role: '', name: '', dir: false, wait: false }
		for (const x of s.seats) x.free = x.id !== 's0'
		await p.run(`window.__sent = []; link.ok = true; link.send = m => __sent.push(m); page = 'First'; show('Who')`); await show(s)
		check(await p.run(`document.querySelectorAll('.pk').length === 4 && E('wGo').disabled && document.querySelector('.pk').disabled && /In use/.test(document.querySelector('.pk').innerText)`), 'the list: large rows, one in use')
		await p.run(`document.querySelectorAll('.pk')[1].click()`); check(await p.run(`!E('wGo').disabled && picked === 's1' && __sent.length === 0`), 'a tap chooses, nothing is sent yet')
		s.seats[1].free = false; s.n = 2; await show(s); check(await p.run(`picked === '' && E('wGo').disabled && /just taken/.test(E('wErr').textContent)`), 'someone else was faster: said at once')
		await p.run(`document.querySelectorAll('.pk')[2].click(); E('wName').value = 'Kim'; E('wGo').click()`); check(await p.run(`__sent.some((m) => m.t === 'me' && m.seat === 's2' && m.name === 'Kim')`), 'then the number and name go out')
		// the line breaks right now: nobody has to press again
		await p.run(`__sent = []; link.ok = false; link.fresh = true; clearTimeout(meTimer)`); await p.run(`link.ok = true`); s.n = 3; await show(s); check(await p.run(`__sent.some((m) => m.t === 'me' && m.seat === 's2')`), 'connection lost at that moment: sent again by itself')
		s.me = { seat: 's2', num: 3, role: 'Wireless', name: 'Kim', dir: false, wait: false, tally: 'i' }; s.n = 4; await show(s); check(await p.run(`page === 'Test'`), 'accepted: on to the earphones')
		await p.run(`E('tGo').click()`); check(await p.run(`page === 'Air' && __sent.some((m) => m.t === 'enter')`), 'and in')
		await p.run(`E('aHead').click()`); check(await p.run(`page === 'Test' && /Back/.test(E('tGo').textContent)`), 'the headphone key opens the same page'); await p.run(`E('tGo').click()`); check(await p.run(`page === 'Air'`), 'and back')
		s.edit = false; s.n = 5; await show(s); await p.run('who()'); check(await p.run(`E('wPick').hidden && E('wGo').hidden && /only be changed in HongMix/.test(E('wSub').textContent)`), 'changing locked in HongMix: says so'); await p.close() }

	// ---- microphone and output remembered on this device
	{	const p = await Page.open(url, { w: 1440, h: 900, touch: false })
		check(await p.run('__mic') === 0, 'no microphone question before a tap')
		await p.run(`link.start = () => {}; startAudio(); link.ok = true; up = true; link.send = () => {}`)
		await p.run('openMic().then(devices)'); const n = await p.run(`[E('tMic').children.length, E('tOut').children.length]`); check(n[0] > 1, `several microphones offered (${n[0]})`)
		await p.run(`(() => { const b = E('tMic').lastElementChild, l = b.textContent; b.click(); return l })()`); await sleep(500)
		check(await p.run(`!!JSON.parse(localStorage['hm-intercom']).mic && /Chosen/.test(E('tMic').lastElementChild.textContent) && document.querySelectorAll('#tMic [aria-pressed=true]').length === 1`), 'the chosen microphone is remembered')
		if (n[1] > 1) { await p.run(`(() => { E('tOut').lastElementChild.click() })()`); await sleep(500)
			check(await p.run(`JSON.parse(localStorage['hm-intercom']).out === E('ear').sinkId && E('ear').sinkId !== ''`), 'the chosen output is used and remembered') } else console.log('SKIP  output choice: this Chrome shows ' + n[1] + ' output')
		await p.run(`HTMLMediaElement.prototype.setSinkId = undefined; devices()`); await sleep(200); check(await p.run(`E('tOut').hidden && /Control Center/.test(E('tHint').textContent)`), 'no output choice where the browser has none, and where to change it')
		await p.close() }

	// ---- a public page: links, texts of others, secrets
	const first = async (hash, what, words) => { const p = await Page.open(base + '?x' + (hash ? '#' + hash : ''), {}); const t = await p.run(`E('fSub').textContent + ' ' + E('fHint').textContent`)
		check(await p.run(`E('fGo').checkVisibility()`) === false && words.test(t), `${what}: "${t}"`); check(await p.run('__mic') === 0 && (await p.run('Object.keys(localStorage).length')) === 0, `${what}: no microphone, nothing stored`); await p.shot('z-' + what.replace(/\W+/g, '-')); await p.close() }
	await first('lang=en', 'without an invitation', /show crew.*invitation/); await first('', 'without anything', /./)
	await first('r=abc&k=1&lang=en', 'cut link', /incomplete/); await first(LINK.replace('s=open', 's=<b>') + '&lang=en', 'broken link', /incomplete/)
	{	const p = await Page.open(url); await p.run(`E('fGo').click()`); await sleep(200)
		check(/connection script/.test(await p.run(`E('fHint').textContent`)) && await p.run('__mic') === 0, 'SDK not reachable: says so, no microphone question'); await p.run(`window.__again = 0; { const f = document.head.append; document.head.append = function (...n) { if (n[0]?.integrity) __again++; return f.apply(this, n) } }`); await sleep(5000)
		check(await p.run('__again') >= 2, '… and the page fetches it again by itself, nobody has to press Start'); check(await p.run('link.run && starting') && await p.run('__mic') === 0, '… still trying, still no microphone question')
		await p.run(`link.run = true; window.VDONinjaSDK = 1; link.got({ t: 'hi', v: 2, n: 'x' })`); check(/version 1\).*version 2\).*Reload/.test(await p.run(`E('fSub').textContent`)), 'newer HongMix: says both versions')
		await p.run(`link.got({ t: 'hi', v: 0.5, n: 'x' })`); check(/Update HongMix/.test(await p.run(`E('fSub').textContent`)), 'older HongMix: says what to update')
		await p.run(`link.got({ t: 'no', why: 'link' })`); check(/no longer works/.test(await p.run(`E('fSub').textContent`)) && await p.run('__mic') === 0, 'old invitation: says so, no microphone question')
		await p.run(`mem.name = 'A'; keep(); localStorage.turnlist = 'x'; E('fLeave').click()`); check(await p.run('!!localStorage["hm-intercom"]'), 'leave asks once'); await p.run(`setTimeout(() => E('fLeave').click(), 0)`); await sleep(500)
		check(await p.until(`Object.keys(localStorage).length === 0 && !location.href.includes('SECRET') && /forgotten/.test(E('fSub').textContent)`), 'leave: nothing stored, the link is gone from the address: ' + await p.run(`JSON.stringify([{ ...localStorage }, location.href, E('fSub').textContent, E('fLeave').textContent])`)); await p.close() }
	{	const evil = '<img src=x onerror=window.__hit=1>', p = await Page.open(url), s = state(true, 4, 'en', { ask: true })
		for (const x of [...s.seats, s.me, s.call, s.ask[0]]) for (const k of ['name', 'role', 'from', 'to']) if (k in x) x[k] = evil
		s.macName = evil; await p.run(draw(s)); await p.run(`note({ t: 'call', name: ${JSON.stringify(evil)}, from: ${JSON.stringify(evil)}, k: 's:s0' }); say(${JSON.stringify(evil)}); flash(${JSON.stringify(evil)})`); await p.run('who()'); await sleep(200)
		check(await p.run(`!window.__hit && !document.querySelector('img[src=x]')`), 'a name with HTML in it stays text'); check((await p.run(`document.body.textContent`)).includes('<img src=x'), '… and is shown as typed'); await p.close() }
	{	const p = await Page.open(`${base}frame?x`); await sleep(500); const t = (await cdp('Page.getFrameTree', {}, p.s)).frameTree.childFrames[0].frame.id, w = (await cdp('Page.createIsolatedWorld', { frameId: t }, p.s)).executionContextId
		check((await cdp('Runtime.evaluate', { contextId: w, expression: `document.getElementById('fGo').checkVisibility()`, returnByValue: true }, p.s)).result.value === false, 'inside another website: no Start button'); await p.close() }

	if (arg('idle')) for (const [w, h, d, n] of [[390, 844, false, 8], [390, 844, true, 8], [1440, 900, true, 20]]) {
		const p = await Page.open(url, { w, h, touch: w < 1440 }); await p.run(draw(state(d, n, 'en', { quiet: true }), 'view.want = true')); await sleep(1000); await cdp('Performance.enable', {}, p.s)
		const m = async () => Object.fromEntries((await cdp('Performance.getMetrics', {}, p.s)).metrics.map((x) => [x.name, x.value])), a = await m()
		await p.run(`window.__i = 0; window.__t = setInterval(() => { link.rtt = 40 + __i++ % 3; draw() }, 1000)`); await sleep(30000); const b = await m()     // a ping comes back every second, as in a show
		const ms = (b.TaskDuration - a.TaskDuration) * 1000
		console.log(`      idle ${d ? 'director' : 'camera'} ${w}x${h}, ${n} people: ${ms.toFixed(1)} ms work in 30 s = ${(ms / 300).toFixed(3)} % of one core, ${b.LayoutCount - a.LayoutCount} layouts, ${b.RecalcStyleCount - a.RecalcStyleCount} style passes`)
		check(ms < 300, `idle page under 1 % of a core (${ms.toFixed(0)} ms in 30 s)`)
		await p.run(`window.__m = 0; new MutationObserver((l) => { __m += l.length }).observe(document.querySelector('main'), { subtree: true, childList: true, attributes: true, characterData: true }); draw(); draw()`); await sleep(50); check(await p.run('__m') === 0, 'drawing the same state again writes nothing'); await p.close() }

	if (arg('net')) {
		const rnd = () => [...crypto.getRandomValues(new Uint8Array(12))].map((b) => b.toString(16).padStart(2, '0')).join(''), l = `r=${rnd()}&k=${rnd()}&s=open&t=${rnd()}`
		const h = await Page.open(`${base}hub#${l}`, { net: true, touch: false, w: 800, h: 600 }); check(await h.until('window.ready', 20000), 'net: the other end is ready')
		const p = await Page.open(`${base}?x#${l}&lang=en`, { net: true })
		check(await p.run('__mic') === 0, 'net: no microphone question before a tap'); await p.run(`E('fGo').click()`)
		check(await p.until(`link.ok && page === 'Who'`, 30000), 'net: connected and accepted'); check(await p.run('__mic === 1 && !!mic'), 'net: then the microphone')
		check(await p.until(`!!link.hm && link.pc.connectionState === 'connected'`, 20000), 'net: sound connection'); await p.run('enter()'); await sleep(2500)
		check(await p.run(`E('ear').srcObject.getAudioTracks().length === 1 && link.rtt != null`), 'net: sound and ping'); await p.run(`applyTalk(new Set(['dir']))`); await sleep(300)
		check(await h.run(`got.some(m => m.t === 'talk' && m.to[0] === 'dir') && !got.some(m => m.t === 'BADPROOF')`), 'net: a talk key arrives')
		const csp = await p.run('__csp'); check(!csp.length, 'net: nothing blocked by the policy: ' + csp); check(!(await h.run('JSON.stringify(got)')).includes(new URLSearchParams(l).get('t')), 'net: the secret is not sent')
		await p.close(); await h.close()
		console.log('      hosts asked: ' + [...new Set(requests.map((u) => u.startsWith('http') ? new URL(u).host.replace(/:\d+/, '') : u.slice(0, 5)))].join(', '))
	}
	check(!requests.concat(asked).some((u) => /SECRET|keykey|roomroom/.test(u.split('#')[0])), 'no part of the invitation in any request')
	check(!problems.length, 'no script errors: ' + [...new Set(problems)].slice(0, 5).join(' | '))
} catch (e) { failed++; console.log('FAIL  ' + (e.stack ?? e)) } finally {
	console.log(`${failed ? 'FAILED' : 'PASS'}: ${passed} checks passed, ${failed} failed`)
	process.exitCode = 1; ws.close(); const over = new Promise((r) => chrome.on('exit', r)); chrome.kill(); await over; server.close(); await sleep(200)
	rmSync(dir, { recursive: true, force: true, maxRetries: 5 }); process.exit(failed ? 1 : 0)
}
