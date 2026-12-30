// A very small TURN server (UDP) for tests, a process of its own so it can be frozen: node turn.mjs <address>  → prints its port
// DELAY = ms of ping it adds, LOSS = % of packets lost, RATE = kbit/s towards the phones (to peers), with up to 1 s of waiting
import dgram from 'node:dgram'; import { createHmac, createHash, randomBytes } from 'node:crypto'
const ip = process.argv[2], REALM = 'test', NONCE = randomBytes(8).toString('hex'), KEY = createHash('md5').update(`u:${REALM}:p`).digest(), MAGIC = 0x2112A442
const sock = dgram.createSocket('udp4'), clients = new Map()
const crc = b => { let c = ~0; for (const x of b) { c ^= x; for (let k = 0; k < 8; k++) c = c & 1 ? c >>> 1 ^ 0xEDB88320 : c >>> 1 } return ~c >>> 0 }
const attr = (t, v) => { const b = Buffer.alloc(4 + Math.ceil(v.length / 4) * 4); b.writeUInt16BE(t, 0); b.writeUInt16BE(v.length, 2); v.copy(b, 4); return b }
const xaddr = (a, p) => { const b = Buffer.alloc(8); b[1] = 1; b.writeUInt16BE(p ^ MAGIC >>> 16, 2); a.split('.').forEach((x, i) => b[4 + i] = +x ^ (MAGIC >>> 24 - 8 * i & 255)); return b }
const unx = b => [[4, 5, 6, 7].map((j, i) => b[j] ^ (MAGIC >>> 24 - 8 * i & 255)).join('.'), b.readUInt16BE(2) ^ MAGIC >>> 16]
function msg(type, tid, attrs, sign) {
  let body = Buffer.concat(attrs); const head = n => { const h = Buffer.alloc(20); h.writeUInt16BE(type, 0); h.writeUInt16BE(n, 2); h.writeUInt32BE(MAGIC, 4); tid.copy(h, 8); return h }
  if (sign) body = Buffer.concat([body, attr(8, createHmac('sha1', KEY).update(Buffer.concat([head(body.length + 24), body])).digest())])
  const all = Buffer.concat([head(body.length + 8), body]), f = Buffer.alloc(4); f.writeUInt32BE((crc(all) ^ 0x5354554e) >>> 0); return Buffer.concat([all, attr(0x8028, f)])
}
const HOLD = +(process.env.DELAY || 0) / 2, LOSS = +(process.env.LOSS || 0) / 100, RATE = +(process.env.RATE || 0); let free = 0
const late = f => (...a) => { if (LOSS && a[0].length > 40 && Math.random() < LOSS) return; let d = HOLD; if (RATE && a[0].length > 40) { const t = performance.now(); if (free - t > 1000) return; free = Math.max(free, t) + a[0].length * 8 / RATE; d += free - t } d ? setTimeout(f, d, ...a) : f(...a) }
sock.on('message', late((m, r) => {
  const id = r.address + ':' + r.port, c = clients.get(id), out = b => sock.send(b, r.port, r.address)
  if (m[0] >= 0x40 && m[0] < 0x80) { const to = c && c.ch.get(m.readUInt16BE(0)); if (to) c.s.send(m.subarray(4, 4 + m.readUInt16BE(2)), to[1], to[0]); return }
  if (m.length < 20) return
  const type = m.readUInt16BE(0), tid = Buffer.from(m.subarray(8, 20)), A = new Map(); for (let i = 20; i + 4 <= m.length;) { const t = m.readUInt16BE(i), n = m.readUInt16BE(i + 2); if (!A.has(t)) A.set(t, m.subarray(i + 4, i + 4 + n)); i += 4 + Math.ceil(n / 4) * 4 }
  if (type === 1) return out(msg(0x101, tid, [attr(0x20, xaddr(r.address, r.port))]))
  if (type === 0x16) { if (c && A.has(0x12)) { const [a, p] = unx(A.get(0x12)); c.s.send(A.get(0x13), p, a) } return }
  if (!A.has(6)) return out(msg(type | 0x110, tid, [attr(9, Buffer.from([0, 0, 4, 1, 78, 111])), attr(0x14, Buffer.from(REALM)), attr(0x15, Buffer.from(NONCE))]))
  if (type === 3) {
    const done = c => out(msg(0x103, tid, [attr(0x16, xaddr(ip, c.s.address().port)), attr(0x20, xaddr(r.address, r.port)), attr(0xD, Buffer.from([0, 0, 2, 88]))], true))
    if (c) return done(c)
    const n = { s: dgram.createSocket('udp4'), ch: new Map(), at: new Map() }; clients.set(id, n)
    n.s.on('message', late((d, p) => { const ch = n.at.get(p.address + ':' + p.port); if (ch) { const b = Buffer.alloc(4 + d.length); b.writeUInt16BE(ch, 0); b.writeUInt16BE(d.length, 2); d.copy(b, 4); out(b) } else out(msg(0x17, randomBytes(12), [attr(0x12, xaddr(p.address, p.port)), attr(0x13, d)])) }))
    n.s.on('error', () => {}); n.s.bind(0, ip, () => done(n)); return }
  if (type === 4) { const life = A.get(0xD); out(msg(0x104, tid, [attr(0xD, life || Buffer.from([0, 0, 2, 88]))], true)); if (life && !life.readUInt32BE(0) && c) { c.s.close(); clients.delete(id) } return }
  if (type === 8) return out(msg(0x108, tid, [], true))
  if (type === 9 && c) { const ch = A.get(0xC).readUInt16BE(0), p = unx(A.get(0x12)); c.ch.set(ch, p); c.at.set(p.join(':'), ch); return out(msg(0x109, tid, [], true)) }
}))
sock.on('error', () => {}); sock.bind(0, ip, () => console.log(sock.address().port))
