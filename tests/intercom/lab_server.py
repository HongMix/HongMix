"""A stand-in for the VDO.Ninja handshake server, for tests without it: localhost only, no other package needed.
  python3 -I tests/intercom/lab_server.py [--port 8765]      then: TestIntercom Value=lab:ws://127.0.0.1:8765
Knows what the SDK needs: seed (a stream is there), play (someone wants it), and passing messages on by UUID.
Commands on stdin: down (closes everything and refuses for 10 s) | list"""
import argparse, asyncio, base64, hashlib, json, struct, sys, time, uuid
a = argparse.ArgumentParser(); a.add_argument("--port", type=int, default=8765); a = a.parse_args()
peers, streams, refuse = {}, {}, 0.0

async def frame(r):
    b0, b1 = await r.readexactly(2); n = b1 & 127
    if n == 126: n = struct.unpack(">H", await r.readexactly(2))[0]
    elif n == 127: n = struct.unpack(">Q", await r.readexactly(8))[0]
    if n > 1 << 20: raise ConnectionError("too big")
    mask = await r.readexactly(4) if b1 & 128 else bytes(4)
    d = bytearray(await r.readexactly(n))
    for i in range(n): d[i] ^= mask[i & 3]
    return b0 & 128, b0 & 15, bytes(d)
def send(w, d, op=1):
    n = len(d); w.write(bytes([128 | op]) + (bytes([n]) if n < 126 else struct.pack(">BH", 126, n) if n < 65536 else struct.pack(">BQ", 127, n)) + d)
def say(to, m):
    if to in peers: send(peers[to], json.dumps(m).encode())

async def client(r, w):
    me = uuid.uuid4().hex
    try:
        head = (await r.readuntil(b"\r\n\r\n")).decode("latin1")
        key = next((l.split(":", 1)[1].strip() for l in head.split("\r\n") if l.lower().startswith("sec-websocket-key:")), None)
        if not key or time.time() < refuse: return
        acc = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        w.write(f"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {acc}\r\n\r\n".encode())
        peers[me] = w; part = b""
        while True:
            fin, op, d = await frame(r)
            if op == 8: break
            if op == 9: send(w, d, 10); continue
            if op == 10: continue
            part += d
            if not fin: continue
            d, part = part, b""
            try: m = json.loads(d)
            except ValueError: continue
            if not isinstance(m, dict): continue
            q = m.get("request")
            if q == "seed":
                if streams.get(m.get("streamID"), me) != me: say(me, {"request": "alert", "message": "Stream ID is already in use."}); continue
                streams[m.get("streamID")] = me; print("stream there", flush=True)
            elif q == "play":
                to = streams.get(m.get("streamID"))
                if to: say(to, {**m, "UUID": me})
                print("asked for", "found" if to else "not there", flush=True)
            elif m.get("UUID") in peers: say(m["UUID"], {**m, "UUID": me})
            await w.drain()
    except (asyncio.IncompleteReadError, asyncio.LimitOverrunError, ConnectionError): pass
    finally:
        peers.pop(me, None)
        for s in [s for s, p in streams.items() if p == me]: del streams[s]
        w.close()

async def main():
    global refuse
    srv = await asyncio.start_server(client, "127.0.0.1", a.port)
    print(f"handshake server on ws://127.0.0.1:{a.port}", flush=True)
    loop = asyncio.get_running_loop()
    while True:
        l = (await loop.run_in_executor(None, sys.stdin.readline)).strip()
        if l == "down":
            refuse = time.time() + 10
            for w in list(peers.values()): w.close()
            print("down for 10 s: people already connected must go on talking", flush=True)
        elif l == "list": print(len(peers), "sockets", len(streams), "streams", flush=True)
        elif not l: await asyncio.sleep(3600)
asyncio.run(main())
