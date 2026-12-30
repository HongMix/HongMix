"""A small fake ATEM for the running app: localhost only, UDP. In HongMix enter 127.0.0.1:<port> as the ATEM address.
  python3 -I tests/intercom/fake_atem.py [--port 9911] [--full] [--script]
Commands on stdin: pgm <input> | pvw <input> | me <1|2> <pgm> <pvw> | silent | back | lose <n> (leave out n packets, then send again) | quit
--script cuts by itself every 3 s. Prints FAIL if HongMix ever sends anything but greeting and acknowledgements."""
import argparse, select, socket, struct, sys, time
a = argparse.ArgumentParser(); a.add_argument("--port", type=int, default=9911); a.add_argument("--full", action="store_true"); a.add_argument("--script", action="store_true")
a = a.parse_args()
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("127.0.0.1", a.port))
NAMES = {1: "Camera 1", 2: "Camera 2", 3: "Jib", 4: "Handheld", 1000: "Color Bars"}
me = {0: [1, 2], 1: [3, 4]}
clients, silent, lose, last_cut = {}, False, 0, time.time()

def pkt(flag, sid, body=b"", ack=0, pid=0): return struct.pack(">HHHHHH", flag << 11 | 12 + len(body), sid, ack, 0, 0, pid) + body
def cmd(n, b): return struct.pack(">HH4s", len(b) + 8, 0, n.encode()) + b
def tally():
    on, nx = {v[0] for v in me.values()}, {v[1] for v in me.values()}
    b = struct.pack(">H", len(NAMES)) + b"".join(struct.pack(">HB", i, (1 if i in on else 0) | (2 if i in nx else 0)) for i in NAMES)
    r = cmd("TlSr", b)
    for k, (p, v) in me.items(): r += cmd("PrgI", struct.pack(">BxH", k, p)) + cmd("PrvI", struct.pack(">BxHxxxx", k, v))
    return r
def reliable(c, body):
    global lose
    c["id"] = (c["id"] + 1) & 0x7FFF
    p = pkt(1, c["sid"], body, pid=c["id"]); c["open"][c["id"]] = [p, time.time()]
    if lose > 0: lose -= 1; print("left out packet", c["id"]); return
    if not silent: s.sendto(p, c["addr"])
def push():
    for c in clients.values(): reliable(c, tally())
    print("tally", me, flush=True)

print(f"fake ATEM on 127.0.0.1:{a.port}", flush=True)
stdin = [sys.stdin] if not a.script else []
while True:
    r, _, _ = select.select([s] + stdin, [], [], 0.1)
    now = time.time()
    if s in r:
        d, addr = s.recvfrom(2048)
        flag, n, sid, ack = d[0] >> 3, struct.unpack(">H", d[:2])[0] & 2047, *struct.unpack(">HH", d[2:6])
        if n != len(d): print("FAIL: wrong length from HongMix"); continue
        if silent: continue
        if flag & 2:
            if len(d) != 20: print("FAIL: odd greeting")
            s.sendto(pkt(2, sid, bytes([3 if a.full else 2]) + bytes(7)), addr)
            if not a.full:
                clients[addr] = {"addr": addr, "sid": 0x8001 + len(clients), "id": 0, "open": {}, "heard": now, "beat": now, "started": False}
                print("HongMix connects", flush=True)
        elif addr in clients:
            c = clients[addr]; c["heard"] = now
            if len(d) > 12: print("FAIL: HongMix sent a command:", d[12:].hex(), flush=True)
            if flag & 16:
                c["open"].pop(ack, None)
                if not c["started"]:
                    c["started"] = True
                    reliable(c, cmd("_ver", struct.pack(">HH", 2, 30)) + cmd("_top", bytes([2]) + bytes(19)))
                    for i, t in NAMES.items(): reliable(c, cmd("InPr", struct.pack(">H20s4s10x", i, t.encode(), t.encode()[:4])))
                    reliable(c, tally()); reliable(c, cmd("InCm", bytes(4)))
    for x in r:
        if x is s: continue
        line = sys.stdin.readline()
        if not line: stdin = []; continue
        w = line.split()
        try:
            if w[0] == "pgm": me[0][0] = int(w[1]); push()
            elif w[0] == "pvw": me[0][1] = int(w[1]); push()
            elif w[0] == "me": me[int(w[1]) - 1] = [int(w[2]), int(w[3])]; push()
            elif w[0] == "silent": silent = True; print("silent: HongMix must show 'tally unknown' after 5 s", flush=True)
            elif w[0] == "back": silent = False; clients.clear(); print("answers again", flush=True)
            elif w[0] == "lose": lose = int(w[1])
            elif w[0] == "quit": sys.exit(0)
        except (IndexError, ValueError, KeyError): print("?", line.strip())
    if a.script and now - last_cut > 3: last_cut = now; me[0].reverse(); push()
    for k, c in list(clients.items()):
        if silent: continue
        if now - c["heard"] > 5: print("HongMix is gone", flush=True); del clients[k]; continue
        for pid, o in c["open"].items():
            if now - o[1] > 0.3: o[1] = now; s.sendto(bytes([o[0][0] | 4 << 3]) + o[0][1:], c["addr"])      # sent again, marked so
        if now - c["beat"] > 0.5: c["beat"] = now; reliable(c, b"")
