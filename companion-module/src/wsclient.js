// A small RFC 6455 WebSocket client on node:net, for HongMix's state push (ws://<Mac>:8088/api/ws).
// Own code instead of a package: no extra dependency to bundle, and it can send the Basic-auth header
// HongMix asks for. Text and ping/pong/close frames only; HongMix sends one JSON object per text frame.

import net from 'node:net'
import { createHash, randomBytes } from 'node:crypto'
import { EventEmitter } from 'node:events'

const GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11'
const MAX_MESSAGE = 32 * 1024 * 1024 // a whole state is a few hundred kB at most

/** Client → server frame (always masked, FIN set). */
export function encodeFrame(opcode, payload = Buffer.alloc(0), mask = randomBytes(4)) {
	const n = payload.length
	const head = n < 126 ? Buffer.from([0x80 | opcode, 0x80 | n])
		: n <= 0xffff ? Buffer.from([0x80 | opcode, 0x80 | 126, n >> 8, n & 0xff])
		: Buffer.concat([Buffer.from([0x80 | opcode, 0x80 | 127]), bigLen(n)])
	const body = Buffer.alloc(n)
	for (let i = 0; i < n; i++) body[i] = payload[i] ^ mask[i & 3]
	return Buffer.concat([head, mask, body])
}

function bigLen(n) {
	const b = Buffer.alloc(8)
	b.writeBigUInt64BE(BigInt(n))
	return b
}

/** One frame from the start of `buf`: { fin, opcode, payload, length } or null (not complete yet). */
export function decodeFrame(buf) {
	if (buf.length < 2) return null
	const fin = (buf[0] & 0x80) !== 0
	const opcode = buf[0] & 0x0f
	const masked = (buf[1] & 0x80) !== 0
	let len = buf[1] & 0x7f
	let at = 2
	if (len === 126) {
		if (buf.length < 4) return null
		len = buf.readUInt16BE(2)
		at = 4
	} else if (len === 127) {
		if (buf.length < 10) return null
		const big = buf.readBigUInt64BE(2)
		if (big > BigInt(MAX_MESSAGE)) return { tooBig: true }
		len = Number(big)
		at = 10
	}
	if (len > MAX_MESSAGE) return { tooBig: true }
	let mask = null
	if (masked) {
		if (buf.length < at + 4) return null
		mask = buf.subarray(at, at + 4)
		at += 4
	}
	if (buf.length < at + len) return null
	let payload = buf.subarray(at, at + len)
	if (mask) {
		payload = Buffer.from(payload)
		for (let i = 0; i < len; i++) payload[i] ^= mask[i & 3]
	}
	return { fin, opcode, payload, length: at + len }
}

export function acceptKey(key) {
	return createHash('sha1').update(key + GUID).digest('base64')
}

/**
 * Events: 'open', 'message' (string), 'close' (reason string). Never throws to the caller; every failure
 * ends in exactly one 'close'.
 * Options: host, port, path, headers, timeout (ms to open), pingEvery (ms), deadAfter (ms without any frame).
 */
export class WSClient extends EventEmitter {
	constructor({ host, port, path = '/', headers = {}, timeout = 3000, pingEvery = 5000, deadAfter = 12000 }) {
		super()
		Object.assign(this, { host, port, path, headers, timeout, pingEvery, deadAfter })
		this.buf = Buffer.alloc(0)
		this.parts = []
		this.open = false
		this.closed = false
	}

	connect() {
		const key = randomBytes(16).toString('base64')
		const sock = (this.sock = net.connect({ host: this.host, port: this.port }))
		sock.setNoDelay(true)
		const openTimer = setTimeout(() => this.end('timeout'), this.timeout)
		let handshake = Buffer.alloc(0)
		sock.on('connect', () => {
			const lines = [
				`GET ${this.path} HTTP/1.1`,
				`Host: ${this.host}:${this.port}`,
				'Upgrade: websocket',
				'Connection: Upgrade',
				`Sec-WebSocket-Key: ${key}`,
				'Sec-WebSocket-Version: 13',
				...Object.entries(this.headers).map(([k, v]) => `${k}: ${v}`),
			]
			sock.write(lines.join('\r\n') + '\r\n\r\n')
		})
		sock.on('data', (d) => {
			if (!this.open) {
				handshake = Buffer.concat([handshake, d])
				const end = handshake.indexOf('\r\n\r\n')
				if (end < 0) {
					if (handshake.length > 16384) this.end('bad handshake')
					return
				}
				const head = handshake.subarray(0, end).toString('latin1').split('\r\n')
				const status = head[0].split(' ')[1]
				if (status !== '101') {
					clearTimeout(openTimer)
					return this.end(status === '401' ? 'Wrong password' : status === '403' ? 'Not allowed (Links only?)' : `HTTP ${status}`)
				}
				const accept = head.find((l) => /^sec-websocket-accept:/i.test(l))?.split(':')[1]?.trim()
				if (accept !== acceptKey(key)) return this.end('bad handshake')
				clearTimeout(openTimer)
				this.open = true
				this.lastSeen = Date.now()
				this.ping = setInterval(() => this.keepAlive(), this.pingEvery)
				this.emit('open')
				d = handshake.subarray(end + 4)
				if (!d.length) return
			}
			this.lastSeen = Date.now()
			this.buf = this.buf.length ? Buffer.concat([this.buf, d]) : d
			this.drain()
		})
		sock.on('error', (e) => this.end(e.code === 'ECONNREFUSED' ? 'HongMix not reachable' : e.message))
		sock.on('close', () => {
			clearTimeout(openTimer)
			this.end('closed')
		})
		return this
	}

	drain() {
		for (;;) {
			const f = decodeFrame(this.buf)
			if (!f) return
			if (f.tooBig) return this.end('message too big')
			this.buf = this.buf.subarray(f.length)
			switch (f.opcode) {
				case 0x0: // continuation
				case 0x1: // text
					this.parts.push(f.payload)
					if (f.fin) {
						const msg = Buffer.concat(this.parts).toString('utf8')
						this.parts = []
						this.emit('message', msg)
					}
					break
				case 0x8:
					return this.end('closed by HongMix')
				case 0x9:
					this.send(0xa, f.payload)
					break
				default: // pong, binary: ignored
					break
			}
			if (this.closed) return
		}
	}

	keepAlive() {
		if (Date.now() - this.lastSeen > this.deadAfter) return this.end('no answer')
		this.send(0x9, Buffer.from('hm'))
	}

	send(opcode, payload) {
		if (this.closed || !this.sock?.writable) return
		this.sock.write(encodeFrame(opcode, payload))
	}

	/** Ends the connection once; 'close' fires once. */
	end(reason = 'closed') {
		if (this.closed) return
		this.closed = true
		clearInterval(this.ping)
		if (this.open && this.sock?.writable) {
			try {
				this.sock.write(encodeFrame(0x8))
			} catch {}
		}
		this.open = false
		this.sock?.destroy()
		this.emit('close', reason)
	}
}
