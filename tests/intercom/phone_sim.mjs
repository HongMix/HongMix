// Several phones against the running TEST build on this Mac: headless Chrome, one tone per phone instead of a microphone.
//   node tests/intercom/phone_sim.mjs [--phones 3] [--relay] [--keep 60] [--mobile-shots dir] [--lang en]
// See phone_sim.md. No packages needed (Node 22 or later). Talks only to 127.0.0.1 itself; Chrome and the app use the
// handshake server and SDK of the test chosen before (lab = none outside).
import { spawn } from 'node:child_process'
import { mkdtempSync, rmSync, writeFileSync, mkdirSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const arg = (n, d) => { const i = process.argv.indexOf('--' + n); return i < 0 ? d : (process.argv[i + 1] ?? '').startsWith('--') || process.argv[i + 1] === undefined ? true : process.argv[i + 1] }
const PHONES = Number(arg('phones', 3)), KEEP = Number(arg('keep', 0)), LANG = String(arg('lang', 'ko')), SHOTS = arg('mobile-shots', '')
const CHROME = process.env.CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
let failed = 0
const check = (ok, what) => { console.log((ok ? 'PASS  ' : 'FAIL  ') + what); if (!ok) failed++ }

async function api(fn, value) {
	const q = new URLSearchParams({ Function: fn }); if (value !== undefined) q.set('Value', value)
	const r = await fetch('http://127.0.0.1:8088/api/?' + q, { headers: { 'X-HongMix-Local': '1' } })
	return r.text()
}
const state = async () => JSON.parse((await api('TestIntercom', 'state')).match(/\{.*\}/s)[0])
async function until(what, f, ms = 40000) {
	const t = Date.now()
	while (Date.now() - t < ms) { try { if (await f()) return true } catch {} await sleep(150) }
	console.log('      timed out: ' + what); return false
}

// ---- Chrome over its debugging port
const dir = mkdtempSync(join(tmpdir(), 'hm-phones-'))
const chrome = spawn(CHROME, ['--headless=new', '--remote-debugging-port=0', '--user-data-dir=' + dir, '--no-first-run', '--mute-audio',
	'--autoplay-policy=no-user-gesture-required', '--disable-background-timer-throttling', '--disable-renderer-backgrounding', 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] })
for (const x of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(x, () => { chrome.kill(); process.exit(1) })          // no browser of a stopped test goes on asking for its room
const wsURL = await new Promise((ok, no) => { let s = ''; chrome.stderr.on('data', (d) => { s += d; const m = s.match(/ws:\/\/\S+/); if (m) ok(m[0]) }); chrome.on('exit', () => no(new Error('Chrome ended'))); chrome.on('error', no) })
const ws = new WebSocket(wsURL); await new Promise((r) => { ws.onopen = r })
let id = 0; const waiting = new Map()
ws.onmessage = (e) => { const m = JSON.parse(e.data); const w = waiting.get(m.id); if (w) { waiting.delete(m.id); m.error ? w[1](new Error(m.error.message)) : w[0](m.result) } }
const cdp = (method, params = {}, sessionId) => new Promise((ok, no) => { waiting.set(++id, [ok, no]); ws.send(JSON.stringify({ id, method, params, sessionId })) })

class Phone {
	static async open(name, link, hz) {
		const p = new Phone(); p.name = name; p.hz = hz
		const { browserContextId } = await cdp('Target.createBrowserContext')
		const { targetId } = await cdp('Target.createTarget', { url: 'about:blank', browserContextId })
		p.s = (await cdp('Target.attachToTarget', { targetId, flatten: true })).sessionId
		await cdp('Page.enable', {}, p.s)
		await cdp('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 2, mobile: true }, p.s)
		await cdp('Emulation.setLocaleOverride', { locale: LANG }, p.s).catch(() => {})
		// the "microphone": a steady tone of this phone's own
		await cdp('Page.addScriptToEvaluateOnNewDocument', { source: `
			navigator.mediaDevices.getUserMedia = async () => { const c = new AudioContext(), o = c.createOscillator(), g = c.createGain(), d = c.createMediaStreamDestination();
				o.frequency.value = ${hz}; g.gain.value = 0.3; o.connect(g); g.connect(d); o.start(); await c.resume(); return d.stream; };
			// how loud each phone's tone arrives here
			window.__hear = (hz) => { const el = document.getElementById('ear'); if (!el.srcObject) return 0;
				if (window.__src !== el.srcObject) { window.__src = el.srcObject; window.__ctx ??= new AudioContext(); window.__an = window.__ctx.createAnalyser(); window.__an.fftSize = 4096; window.__an.smoothingTimeConstant = 0;
					window.__ctx.createMediaStreamSource(el.srcObject).connect(window.__an); }
				const b = new Float32Array(window.__an.frequencyBinCount); window.__an.getFloatFrequencyData(b);
				const k = Math.round(hz / window.__ctx.sampleRate * window.__an.fftSize); return Math.max(b[k - 1], b[k], b[k + 1]); };` }, p.s)
		await cdp('Page.navigate', { url: link + '&lang=' + LANG }, p.s)
		await until(name + ' page', () => p.run('typeof link === "object" && page === "First"'))
		return p
	}
	async run(expression) {
		const r = await cdp('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true, userGesture: true }, this.s)
		if (r.exceptionDetails) throw new Error(this.name + ': ' + (r.exceptionDetails.exception?.description ?? r.exceptionDetails.text))
		return r.result.value
	}
	click(i) { return this.run(`document.getElementById('${i}').click()`) }
	talk(keys) { return this.run(`applyTalk(new Set(${JSON.stringify(keys)}))`) }
	hears(other) { return this.run(`__hear(${other.hz})`).then((db) => db > -60 && db !== 0) }
	async shot(n) { if (!SHOTS) return; mkdirSync(String(SHOTS), { recursive: true }); const r = await cdp('Page.captureScreenshot', { format: 'png' }, this.s); writeFileSync(join(String(SHOTS), `${n}-${LANG}.png`), Buffer.from(r.data, 'base64')) }
	/** Words cut off or wider than the phone. */
	clipped() { return this.run(`[...document.querySelectorAll('button,b,span,div,p,h1,h2,label')].filter(e => e.offsetParent && e.children.length === 0 && e.textContent.trim() && (e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).display !== 'inline' || e.getBoundingClientRect().right > innerWidth + 1)).map(e => e.textContent.trim().slice(0, 30))`) }
}

try {
	if (!(await state()).on) { console.log(await api('IntercomStart')); }
	await until('connection server', async () => (await state()).hub === 'ready')
	check((await state()).hub === 'ready', 'the Mac is at the handshake server')
	if (arg('relay', false)) { await api('TestIntercom', 'relay:on'); await sleep(3000); await until('again', async () => (await state()).hub === 'ready') }
	await api('TestIntercom', 'inputs')
	await api('TestIntercom', 'page:local')
	const numbers = (await state()).seats.map((s) => s.number).filter((n) => n > 0).slice(0, PHONES - 1)
	check(numbers.length === PHONES - 1, `${PHONES - 1} numbers (the project needs as many inputs)`)
	const phones = []
	const get = async (n) => (await api('TestIntercom', 'link:' + n)).match(/https?:\/\/\S+/)[0]
	const crew = await get('open')
	for (const n of ['director', ...numbers]) phones.push(await Phone.open('phone ' + n, n === 'director' ? await get(n) : crew, 500 + 200 * phones.length))
	for (const [i, p] of phones.entries()) {
		await p.shot(`1-first-${i}`)
		await p.click('fGo')
		if (i) {
			// one link for everybody: tap one's own number
			check(await until(p.name + ' connected', () => p.run('link.ok && page === "Who" && !!document.querySelector(".pk")')), p.name + ' comes in')
			await p.run(`[...document.querySelectorAll('.pk')].find(b => b.querySelector('.n').textContent === '${numbers[i - 1]}').click()`)
			await p.run(`document.getElementById('wName').value = 'P${i}'`)
			await p.shot(`2-who-${i}`); await p.click('wGo')
		}
		check(await until(p.name + ' sound test', () => p.run('link.ok && page === "Test"')), p.name + (i ? ' has a number and name' : ' comes in, straight to the sound test'))
		console.log(`      ${p.name}: ${await p.run('(link.failed ? "FIRST TRY FAILED: " + link.failed.join(", ") + " | " : "") + link.steps.join(", ")')}`)       // steps of the try, ms
		await p.shot(`3-sound-${i}`); await p.click('tGo'); const t = Date.now()
		if (await p.run('!!st.pic && view.can')) { const ok = await until(p.name + ' picture', () => p.run('!!view.seen'), 15000); check(ok, `${p.name}: first picture ${Date.now() - t} ms after entering`) }
		check(await until(p.name + ' sound', () => p.run('page === "Air" && !!link.hm && link.pc.connectionState === "connected"')), p.name + ' sound connection')
	}
	const [d, a, b] = phones
	await until('path and ping of everyone', async () => (await state()).people.every((x) => x.ping >= 0 && x.path), 15000)
	let s = await state()
	const slack = 700 + 3 * Math.max(...s.people.map((x) => x.ping))          // a word on its way over a far relay
	for (const x of s.people) console.log(`      number ${x.number}: ${x.path}, ${x.ping} ms`)
	check(s.people.length === PHONES && s.people.every((x) => x.ping >= 0 && x.path), 'path and ping are known')
	if (arg('relay', false)) check(s.people.every((x) => x.path === 'relay'), 'everyone goes over the relay')
	for (const p of phones) { const c = await p.clipped(); check(c.length === 0, `${p.name}: nothing cut off ${c.join(' | ')}`); await p.shot('4-air-' + phones.indexOf(p)) }
	for (const [i, n] of numbers.entries()) {
		const want = { program: 'p', preview: 'n', off: 'i', unknown: 'u' }[s.seats.find((x) => x.number === n).tally]
		check(await phones[i + 1].run('st.me.tally') === want, `number ${n} shows its tally (${want})`)
	}

	// who hears whom
	const t0 = Date.now(); await a.talk(['dir'])
	check(await until('voice', () => d.hears(a), 5000), `camera to director is heard, first sound after about ${Date.now() - t0} ms (includes this test's own steps)`)
	await sleep(500)
	check(!(await a.hears(a)), 'nobody hears themself')
	if (b) check(!(await b.hears(a)), 'another camera does not hear it')
	check((await state()).people.find((x) => x.number === 0)?.hears === 1, 'HongMix knows who speaks')
	if (b) { await a.talk(['all']); check(await until('all', () => b.hears(a), 5000), 'everyone: the other camera hears it') }
	await a.talk([]); await sleep(slack); check(!(await d.hears(a)), 'key closed: silent')
	if (b) {
		await d.talk([await d.run(`'s:' + st.seats.find(s => s.num === ${numbers[1]}).id`)])
		check(await until('one', () => b.hears(d), 5000) && !(await a.hears(d)), 'the director reaches one number only')
		await d.talk([])
	}
	await a.run('applyTalk(new Set(["dir"])); document.getElementById("aMic").click()'); await sleep(slack)
	check(!(await d.hears(a)) && !(await a.run('link.pc.getSenders()[0].track')), 'microphone off'); await a.click('aMic')

	// calls, both ways
	await a.run(`link.send({ t: 'call', to: 'dir' })`)
	check(await until('call', async () => (await state()).callingName === 'P1', 4000), 'a call reaches the window')
	check(await d.run('!document.getElementById("aRp").hidden'), 'and lights the answer key on the director\'s phone'); await d.shot('5-call')
	console.log('      ' + await api('IntercomReply'))
	check((await state()).seats.find((x) => x.number === numbers[0]).talk, 'answering opens the talk key'); await api('IntercomTalkOff')

	// hold to talk as Companion does it: open while renewed, closed by itself when the renewals stop
	const n1 = String(numbers[0]), talks = async () => (await state()).seats.find((x) => x.number === numbers[0]).talk
	await api('IntercomTalkHold', n1); await sleep(1500); await api('IntercomTalkHold', n1); await sleep(2200)
	check(await talks(), 'held key: open while it is renewed')
	check(await until('hold ends', async () => !(await talks()), 2500), 'renewals stop: the microphone closes by itself')
	await api('IntercomTalkHold', n1); await api('IntercomTalkOff', n1); check(!(await talks()), 'release closes it at once')
	await a.run(`link.send({ t: 'call', to: 'dir' })`)
	check(await until('call state', async () => (await state()).seats.find((x) => x.number === numbers[0]).calling, 4000), 'the state says which number calls')
	await api('IntercomCallClear', n1); check((await state()).calls === 0, 'and the call can be cleared')
	const text = JSON.stringify(await (await fetch('http://127.0.0.1:8088/api/state', { headers: { 'X-HongMix-Local': '1' } })).json())
	const secrets = (await a.run('location.hash') || '').slice(1).split('&').filter((x) => /^[krt]=/.test(x)).map((x) => x.slice(2)).filter((x) => x.length > 7)
	check(!secrets.some((x) => text.includes(x)), 'no link secret in /api/state')

	// changing the name, coming back
	const seat = await a.run('st.me.seat')
	await a.run('link.again(true)')
	check(await until('back', () => a.run(`link.ok && page === "Air" && st.me.seat === "${seat}" && !!link.hm`)), 'connection lost: back by itself on the same number')
	check(await a.run('talk.size') === 0, 'without an open microphone')

	// picture: how late, how many, and off / on
	const looking = []; for (const p of phones) if (await p.run('!!st.pic && view.can')) looking.push(p)
	if (looking.length) {
		await until('pictures', async () => (await Promise.all(looking.map((p) => p.run('!!view.seen')))).every(Boolean), 15000)
		for (const p of looking) await p.run('window.__t = []; if (!view.old) { view.old = view.paint; view.paint = function (f) { window.__t.push([Date.now(), f.timestamp / 1000]); return view.old(f); } }')
		const seconds = KEEP || 20
		if (KEEP) { console.log(`      staying ${KEEP} s for load measurement`); await a.talk(['all']) }
		await sleep(seconds * 1000)
		const t = Date.now(), now = (await state()).pictureClock, off = now - (t + Date.now()) / 2; s = await state()
		console.log(`      picture: ${s.pictureHeight}p, ${s.pictureKbps} kbit/s per phone, ${looking.length} looking${now < 0 ? ', packets of the running stream (no delay measured)' : ''}`)
		for (const p of looking) {
			const l = await p.run('window.__t'), late = l.map(([at, ms]) => at + off - ms).sort((x, y) => x - y), gaps = l.slice(1).map((x, i) => x[0] - l[i][0])
			check(l.length > seconds * 9, `${p.name}: ${(l.length / seconds).toFixed(1)} pictures a second, longest gap ${Math.max(0, ...gaps)} ms` + (now < 0 ? '' : `, delay ${Math.round(late[late.length >> 1])} ms, worst ${Math.round(late.at(-1))} ms`))
		}
		if (KEEP) { check((await state()).people.length === PHONES, 'all still there'); await a.talk([]) }
		await d.shot('6-picture'); await d.click('aOff'); check(await until('off', async () => !(await state()).people.find((x) => x.number === 0)?.picture, 4000 + slack), 'the director turns the picture off')
		await d.click('aOn'); check(await until('on', () => d.run('!!view.seen'), 8000), 'and on again')
	}
	await api('IntercomStop')
	check(await until('end', () => a.run('page === "First" && !!over'), 6000), 'the end is shown on the phone')
} catch (e) { check(false, String(e.message ?? e)) } finally {
	ws.close(); chrome.kill(); await sleep(500); rmSync(dir, { recursive: true, force: true })
	await api('TestIntercom', 'relay:off').catch(() => {})
}
console.log(failed ? `${failed} failed` : 'PASS: phones'); process.exit(failed ? 1 : 0)
