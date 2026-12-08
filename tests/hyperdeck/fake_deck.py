"""A fake Blackmagic HyperDeck (TCP) for tests/hyperdeck: three clips, play / stop / record / goto, transport
notifications. Usage: python3 -I fake_deck.py PORT"""
import socket, sys, threading

clips = [("Opening.mov", "00:00:10:00"), ("Interview Anna.mov", "00:02:00:12"), ("Closing.mov", "00:00:30:00")]
state = {"status": "stopped", "clip": 1, "tc": "00:00:00:00"}
lock = threading.Lock()

def transport(code):
    return (f"{code} transport info:\r\nstatus: {state['status']}\r\nspeed: {100 if state['status'] == 'play' else 0}\r\n"
            f"slot id: 1\r\nclip id: {state['clip']}\r\ntimecode: {state['tc']}\r\n\r\n")

def serve(conn):
    conn.sendall(b"500 connection info:\r\nprotocol version: 1.11\r\nmodel: Fake HyperDeck\r\n\r\n")
    notify = False
    buf = ""
    while True:
        data = conn.recv(4096)
        if not data: return
        buf += data.decode()
        while "\n" in buf:
            line, buf = buf.split("\n", 1)
            line = line.strip()
            if not line: continue
            out, changed = "200 ok\r\n", False
            with lock:
                if line.startswith("notify:"): notify = True
                elif line == "clips get":
                    out = "205 clips info:\r\nclip count: 3\r\n" + "".join(
                        f"{i + 1}: {n} 00:00:00:00 {d}\r\n" for i, (n, d) in enumerate(clips)) + "\r\n"
                elif line == "transport info": out = transport(208)
                elif line == "ping": pass
                elif line in ("play", "stop", "record"):
                    state["status"] = {"play": "play", "stop": "stopped", "record": "record"}[line]; changed = True
                elif line.startswith("goto: clip id:"):
                    n = int(line.split(":")[-1])
                    if 1 <= n <= len(clips): state["clip"] = n; state["tc"] = "00:00:00:00"; changed = True
                    else: out = "102 out of range\r\n"
                elif line == "goto: clip: start": state["tc"] = "00:00:00:00"; changed = True
                else: out = "100 syntax error\r\n"
                conn.sendall(out.encode())
                if changed and notify: conn.sendall(transport(508).encode())

s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(4)
print("ready", flush=True)
while True:
    c, _ = s.accept()
    threading.Thread(target=serve, args=(c,), daemon=True).start()
