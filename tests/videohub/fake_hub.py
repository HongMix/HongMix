# A fake Blackmagic Videohub 40×40 (Videohub Ethernet Protocol) for tests: python3 -I fake_hub.py <port>
# Output 3 (index 2) is locked by another client: routing it gets NAK.
import socket, sys, threading
N = 40
inputs = ["CAM %d" % (i + 1) for i in range(N)]
outputs = ["OUT %d" % (i + 1) for i in range(N)]
routing = list(range(N))
clients = []
lock = threading.Lock()
def block(h, lines): return h + "\n" + "".join(l + "\n" for l in lines) + "\n"
def prelude():
    return ("PROTOCOL PREAMBLE:\nVersion: 2.8\n\n"
            + block("VIDEOHUB DEVICE:", ["Device present: true", "Model name: Fake Videohub 40x40", "Video inputs: %d" % N, "Video outputs: %d" % N])
            + block("INPUT LABELS:", ["%d %s" % (i, s) for i, s in enumerate(inputs)])
            + block("OUTPUT LABELS:", ["%d %s" % (i, s) for i, s in enumerate(outputs)])
            + block("VIDEO OUTPUT LOCKS:", ["%d %s" % (i, "L" if i == 2 else "U") for i in range(N)])
            + block("VIDEO OUTPUT ROUTING:", ["%d %d" % (o, i) for o, i in enumerate(routing)])
            + "END PRELUDE:\n\n")
def serve(c):
    c.sendall(prelude().encode()); buf = ""
    while True:
        d = c.recv(4096)
        if not d: break
        buf += d.decode()
        while "\n\n" in buf:
            b, buf = buf.split("\n\n", 1); lines = b.split("\n")
            if lines[0] == "PING:": c.sendall(b"ACK\n\n")
            elif lines[0] == "VIDEO OUTPUT ROUTING:":
                o, i = map(int, lines[1].split())
                if o == 2: c.sendall(b"NAK\n\n"); continue
                c.sendall(b"ACK\n\n"); routing[o] = i
                with lock:
                    for x in clients: x.sendall(block("VIDEO OUTPUT ROUTING:", ["%d %d" % (o, i)]).encode())
            elif lines[0] in ("INPUT LABELS:", "OUTPUT LABELS:"):
                n, name = lines[1].split(" ", 1); n = int(n)
                (inputs if lines[0][0] == "I" else outputs)[n] = name
                c.sendall(b"ACK\n\n")
                with lock:
                    for x in clients: x.sendall(block(lines[0], ["%d %s" % (n, name)]).encode())
            else: c.sendall(b"NAK\n\n")
    with lock: clients.remove(c)
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(); print("ready", flush=True)
while True:
    c, _ = s.accept()
    with lock: clients.append(c)
    threading.Thread(target=serve, args=(c,), daemon=True).start()
