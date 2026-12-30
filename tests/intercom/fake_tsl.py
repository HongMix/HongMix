"""Sends TSL tally to HongMix on this Mac (localhost only).
  python3 -I tests/intercom/fake_tsl.py --port 5727 --version 3|5 [--tcp] [--addresses 1,2,3,4]
Every 2 s the next address is on air and the one after it next; all addresses are sent each time."""
import argparse, socket, struct, time
a = argparse.ArgumentParser(); a.add_argument("--port", type=int, default=5727); a.add_argument("--version", type=int, choices=(3, 5), default=3)
a.add_argument("--tcp", action="store_true"); a.add_argument("--addresses", default="1,2,3,4"); a = a.parse_args()
ids = [int(x) for x in a.addresses.split(",")]
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM if a.tcp else socket.SOCK_DGRAM); s.connect(("127.0.0.1", a.port))
def message(n, state):          # state: 1 on air, 2 next, 0 idle
    name = f"SRC {n}".encode()
    if a.version == 3: return bytes([0x80 + n, 0x30 | state]) + name.ljust(16)
    b = struct.pack("<BBH", 0, 0, 0) + struct.pack("<HHH", n, state | state << 2 | state << 4, len(name)) + name
    m = struct.pack("<H", len(b)) + b
    return b"\xfe\x02" + m.replace(b"\xfe", b"\xfe\xfe") if a.tcp else m
k = 0
while True:
    on, nx = ids[k % len(ids)], ids[(k + 1) % len(ids)]
    for n in ids: s.send(message(n, 1 if n == on else 2 if n == nx else 0))
    print("on air", on, "next", nx, flush=True); k += 1; time.sleep(2)
