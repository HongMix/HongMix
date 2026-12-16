#!/usr/bin/env python3
"""A dummy HyperDeck on 127.0.0.1 only (default port 19993) for QC without real gear: answers the Ethernet
protocol lines HongMix sends (notify, clips get, transport info, play/record/stop, ping) and reports transport
changes like a deck does (508 transport info). Usage: hd_dummy.py [port]"""
import socket, sys, threading

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 19993
state = {"status": "stopped"}

def transport(code):
    return (f"{code} transport info:\r\nstatus: {state['status']}\r\nclip id: 1\r\n"
            "timecode: 00:00:01:00\r\ndisplay timecode: 00:00:01:00\r\n\r\n")

def serve(c):
    c.sendall(b"500 connection info:\r\nprotocol version: 1.11\r\nmodel: HyperDeck Dummy\r\n\r\n")
    buf = b""
    with c:
        while True:
            d = c.recv(4096)
            if not d: return
            buf += d
            while b"\n" in buf:
                line, buf = buf.split(b"\n", 1)
                cmd = line.decode(errors="ignore").strip().lower()
                if not cmd: continue
                if cmd.startswith("clips get"):
                    out = "205 clips info:\r\nclip count: 1\r\n1: Dummy Clip.mov 00:00:00:00 00:01:00:00\r\n\r\n"
                elif cmd.startswith("transport info"):
                    out = transport(208)
                elif cmd.split(":")[0] in ("play", "record", "stop"):
                    state["status"] = {"play": "play", "record": "record", "stop": "stopped"}[cmd.split(":")[0]]
                    out = "200 ok\r\n" + transport(508)
                elif cmd.startswith("device info"):
                    out = "204 device info:\r\nmodel: HyperDeck Dummy\r\n\r\n"
                else:
                    out = "200 ok\r\n"
                c.sendall(out.encode())

s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", PORT)); s.listen(4)
print(f"dummy HyperDeck on 127.0.0.1:{PORT}", flush=True)
while True:
    conn, _ = s.accept()
    threading.Thread(target=serve, args=(conn,), daemon=True).start()
