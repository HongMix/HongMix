// The push client against a tiny WebSocket server on 127.0.0.1 (no network, no HongMix).
import { test } from 'node:test'
import assert from 'node:assert/strict'
import net from 'node:net'
import { WSClient, acceptKey, decodeFrame, encodeFrame } from '../src/wsclient.js'

function serverFrame(opcode, text, fin = true) {
	const p = Buffer.from(text)
	const head = p.length < 126 ? Buffer.from([(fin ? 0x80 : 0) | opcode, p.length]) : Buffer.from([(fin ? 0x80 : 0) | opcode, 126, p.length >> 8, p.length & 0xff])
	return Buffer.concat([head, p])
}

function fakeHongMix({ status = 101, password } = {}) {
	const got = { headers: '', frames: [] }
	const server = net.createServer((sock) => {
		let buf = Buffer.alloc(0)
		let open = false
		sock.on('data', (d) => {
			buf = Buffer.concat([buf, d])
			if (!open) {
				const end = buf.indexOf('\r\n\r\n')
				if (end < 0) return
				got.headers = buf.subarray(0, end).toString()
				buf = buf.subarray(end + 4)
				const key = got.headers.match(/Sec-WebSocket-Key: (.+)/i)[1].trim()
				if (password && !got.headers.includes('Authorization: Basic ' + Buffer.from('companion:' + password).toString('base64'))) status = 401
				if (status !== 101) return sock.end(`HTTP/1.1 ${status} No\r\nContent-Length: 0\r\n\r\n`)
				open = true
				sock.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${acceptKey(key)}\r\n\r\n`)
				// a whole state, then a patch split over two frames and two TCP writes
				sock.write(serverFrame(1, JSON.stringify({ state: { program: 1 } })))
				const patch = serverFrame(0x1, '{"patch":', false)
				const rest = serverFrame(0x0, '{"program":2}}')
				sock.write(Buffer.concat([patch, rest.subarray(0, 3)]))
				setTimeout(() => sock.write(rest.subarray(3)), 20)
			}
			for (let f; (f = decodeFrame(buf)); ) {
				buf = buf.subarray(f.length)
				got.frames.push(f)
				if (f.opcode === 0x9) sock.write(serverFrame(0xa, f.payload.toString()))
			}
		})
		sock.on('error', () => {})
	})
	return new Promise((res) => server.listen(0, '127.0.0.1', () => res({ server, port: server.address().port, got })))
}

test('frames: client frames are masked and decode back', () => {
	const f = decodeFrame(encodeFrame(0x1, Buffer.from('hello')))
	assert.equal(f.opcode, 1)
	assert.equal(f.payload.toString(), 'hello')
	const big = Buffer.alloc(70000, 65)
	assert.equal(decodeFrame(encodeFrame(0x1, big)).payload.length, 70000)
	assert.equal(decodeFrame(Buffer.from([0x81])), null, 'not complete yet')
})

test('client: handshake with Basic auth, state then a fragmented patch, ping answered', async () => {
	const { server, port, got } = await fakeHongMix({ password: 'pw' })
	const ws = new WSClient({ host: '127.0.0.1', port, path: '/api/ws', pingEvery: 30,
		headers: { Authorization: 'Basic ' + Buffer.from('companion:pw').toString('base64') } })
	const msgs = []
	await new Promise((res, rej) => {
		ws.on('message', (m) => { msgs.push(JSON.parse(m)); if (msgs.length === 2) setTimeout(res, 80) })
		ws.on('close', (r) => rej(new Error(r)))
		ws.connect()
	})
	assert.deepEqual(msgs, [{ state: { program: 1 } }, { patch: { program: 2 } }])
	assert.match(got.headers, /^GET \/api\/ws HTTP\/1\.1/)
	assert.ok(got.frames.some((f) => f.opcode === 0x9), 'keep-alive ping sent')
	const closed = new Promise((res) => ws.on('close', res))
	ws.removeAllListeners('close')
	ws.on('close', () => {})
	ws.end('done')
	server.close()
	await Promise.race([closed, new Promise((r) => setTimeout(r, 50))])
})

test('client: wrong password and closed port end in one close with a reason', async () => {
	const { server, port } = await fakeHongMix({ password: 'pw' })
	const reason = await new Promise((res) => new WSClient({ host: '127.0.0.1', port }).on('close', res).connect())
	assert.equal(reason, 'Wrong password')
	server.close()
	const closes = []
	await new Promise((res) => {
		const c = new WSClient({ host: '127.0.0.1', port, timeout: 500 })
		c.on('close', (r) => { closes.push(r); setTimeout(res, 50) }).connect()
	})
	assert.equal(closes.length, 1)
})
