#!/usr/bin/env python3
"""3.0.2: a disk that stands still for longer, with more files, and stop / quit / pulling the disk in the middle of it.
  qc302_diskblock.py <out-dir> <label> <c1,c2,c3,c4> what=block|stop|quit|detach slow=<ms> [rec=1 mc=1 codec=prores fmt=1920x1080@60000/1001 once=0 stream=0 sec=30 kbps=20000]
what=net net=hold|slow|cut slow=<ms>: the receiver of the stream stops reading, takes 3 Mb/s of the 6, or hangs up; judged by everything but the stream.
rcodec=<Replay format> pgm=<codec of the Program recording, else codec> rq=<65|72|80 Replay HEVC quality> box=mov|mp4 strict=1 (any picture an encoder lost, Replay too, is a FAIL)
once=1: every file stands still one time; else about every 5 s. Compared: what is missing in the files with what the app counted."""
import glob, json, os, re, shutil, signal, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=", 1) for x in sys.argv[4:]); WHAT, MS, REC, MC, C, SEC, ONCE, NET = K["what"], int(K["slow"]), int(K.get("rec", 1)), int(K.get("mc", 1)), K.get("codec", "prores"), float(K.get("sec", 30)), K.get("once") == "1", K.get("stream") == "1"
FMT = K.get("fmt", "1920x1080@60000/1001"); W, H, NUM, DEN = [int(x) for x in re.split("[x@/]", FMT)]; R = NUM / DEN
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
D = os.path.join(tlib.T, "diskblock"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); V = "/Volumes/hmblock"; IMG = None
PORT = 19381; NETK = K.get("net") if WHAT == "net" else None
if NETK:      # a receiver between the app and ffmpeg that can misbehave, on this Mac only
    import socket, threading
    PORT = 19382; bad_until = [0.0]; kind = [None]; conns = []
    def pump(a, b, up):
        try:
            while True:
                while up and kind[0] == "hold" and time.time() < bad_until[0]: time.sleep(.01)
                x = a.recv(16384 if up else 65536)
                if not x: break
                b.sendall(x)
                if up and kind[0] == "slow" and time.time() < bad_until[0]: time.sleep(len(x) * 8 / 3e6)
        except OSError: pass
        for z in (a, b):
            try: z.close()
            except OSError: pass
    def serve():
        l = socket.socket(); l.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); l.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 65536); l.bind(("127.0.0.1", 19381)); l.listen(4)
        while True:
            a, _ = l.accept()
            for _ in range(50):
                try: b = socket.create_connection(("127.0.0.1", 19382), 2); break
                except OSError: time.sleep(.1)
            else: a.close(); continue
            conns.append((a, b)); threading.Thread(target=pump, args=(a, b, True), daemon=True).start(); threading.Thread(target=pump, args=(b, a, False), daemon=True).start()
    threading.Thread(target=serve, daemon=True).start()
assert shutil.disk_usage(os.path.expanduser("~")).free > 55e9, "Error: less than 55 GB free"; assert not os.path.exists(V), "Error: the image is already there"
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); BEGAN = time.time(); UNIT = {"B": 1e-6, "KB": 1 / 1024, "MB": 1, "GB": 1024}
def mem(pid):      # whole app, and the part that is picture buffers and GPU memory
    t = subprocess.run(["/usr/bin/footprint", str(pid)], capture_output=True, text=True).stdout; m = re.search(r"Footprint: +([\d.]+) +([KMG]?B)", t)
    return (round(float(m.group(1)) * UNIT[m.group(2)]) if m else None, round(sum(float(a) * UNIT[u] for a, u in re.findall(r"^ *([\d.]+) +([KMG]?B) .*(?:IOSurface|IOAccelerator|Owned physical footprint \(unmapped\) \(graphics\))", t, re.M))))
def state():
    t = tlib.state(); m = re.search(r"<encoderLoss[^>]*>", t); r = q.hs.state()["render"]
    return {"loss": {k: int(v) for k, v in re.findall(r'(\w+)="(\d+)"', m.group(0) if m else "") if int(v)}, "outputs": {f"{a} {k}": int(b) for k, a, b in re.findall(r'<outputLoss kind="(\w+)" output="([^"]*)"[^>]*? total="(\d+)"', t)}, "waiting_mb": round(sum(int(x) for x in re.findall(r'<fileWriting[^>]* waitingBytes="(\d+)"', t)) / 1e6), "drops": r.get("dropped"), "max_ms": r.get("maxMs")}
def look(f):
    F = lag.decode(f); G = lag.grid(F, R); n = [c for _, c in G]; e = subprocess.run([q.FF, "-v", "error", "-i", f, "-f", "null", "-"], capture_output=True, text=True).stderr.strip(); z = list(zip(G, G[1:]))
    skipped = sum(b[1] - a[1] - 1 for a, b in z if isinstance(a[1], int) and isinstance(b[1], int) and a[1] != lag.LOST and 1 < b[1] - a[1] < 1200)
    odd = [round(b[0], 2) for a, b in z if b[1] == lag.LOST or (isinstance(a[1], int) and isinstance(b[1], int) and b[1] - a[1] != 1 and abs(b[1] - a[1]) < 1200)]
    real = [c for c in n if isinstance(c, int) and c != lag.LOST]; ahead = [(round(a[0], 3), a[1], b[1]) for a, b in z if isinstance(a[1], int) and isinstance(b[1], int) and a[1] != lag.LOST and b[1] != lag.LOST and b[1] - a[1] not in (0, 1) and abs(b[1] - a[1]) < 1200][:4]
    absent = sum(b - a - 1 for a, b in zip(real, real[1:]) if 1 < b - a < 1200)      # source pictures that are nowhere in the file
    return {"repeats": sum(a[1] == b[1] and isinstance(a[1], int) and a[1] != lag.LOST for a, b in z), "absent": absent, "jumps": ahead, "frames": len(F), "lost": sum(c == lag.LOST for c in n), "skipped": skipped, "first_odd": odd[:1], "last_odd": odd[-1:], "seconds": round(F[-1][0], 2) if F else 0, "errors": len(e.split("\n")) if e else 0, "codes": [c for _, c in F if isinstance(c, int)]}
def movies(w): return sorted(f for e in ("mov", "mp4", "ts") for f in glob.glob(os.path.join(w, "**", "*." + e), recursive=True) if os.path.getmtime(f) > BEGAN)
res = {"label": LABEL, "args": K}; marks = []; rc = None; alive = True
try:
    q.setlang(); q.project(D, CLIPS, 4, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5.0, program_replay=False); p = json.load(open(S)); p["replay"].update({**({"codec": K["rcodec"]} if "rcodec" in K else {}), **({"hevcQuality": int(K["rq"])} if "rq" in K else {})}); p["formatID"] = FMT if (W, H, NUM, DEN) != (1920, 1080, 60000, 1001) else "1080p5994"; assert all(x["kind"] in ("media", "replay") for x in p["inputs"]); b = p["outputs"][0]; o = []
    if WHAT == "detach": IMG = os.path.join(D, "block.sparseimage"); subprocess.run(["hdiutil", "create", "-quiet", "-size", "14g", "-type", "SPARSE", "-fs", "APFS", "-volname", "hmblock", IMG], check=True); subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", IMG], check=True)
    for k in range(REC): f = os.path.join(V if WHAT == "detach" and k == 0 else D, f"R{k + 1}"); os.makedirs(f); o.append(dict(b, name=f"R{k + 1}", recordFolder=f, recordContainer=K.get("box", "mov"), videoCodec=K.get("pgm", C), videoKbps=int(K.get("kbps", 20000)), **({"spillToBackupWhenFull": True, "spillFolder": os.path.join(D, "spill")} if K.get("spill") == "1" else {})))
    if NET: o.append({"kind": "stream", "name": "RTMP", "proto": "rtmp", "platformID": "", "rtmpServer": "rtmp://127.0.0.1:19381/live", "streamKey": "t", "videoKbps": 6000, **({"delaySeconds": int(K["delay"]), "delayStorage": K.get("store", "disk"), "delayFolder": os.path.join(V if K.get("delayon") == "v" else D, "delay")} if "delay" in K else {})})
    os.makedirs(os.path.join(D, "MC")); p["multiCorder"] = {"folder": os.path.join(D, "MC"), "videoCodec": C, "container": K.get("box", "mov"), "videoKbps": int(K.get("kbps", 20000))}; p["outputs"] = o
    for k in range(MC): p["inputs"][k]["multiCorder"] = True
    json.dump(p, open(S, "w"))
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    if NET: fl = os.path.join(D, "stream.flv"); listen = lambda f: subprocess.Popen([q.FF, "-v", "quiet", "-y", "-listen", "1", "-i", f"rtmp://127.0.0.1:{PORT}/live/t", "-c", "copy", "-copyts", "-f", "flv", f], stdin=subprocess.DEVNULL); rc = listen(fl)
    assert tlib.launch(), "launch failed"; pid = int(tlib.pid()[0]); time.sleep(3)
    for k in range(4): api("LoopOn", input=f"Code{k + 1}"); api("AutoPauseOff", input=f"Code{k + 1}"); api("Play", input=f"Code{k + 1}")
    time.sleep(2)
    if NET: api("StartStreaming"); time.sleep(5)
    api("TestReplayTrace", value="stallstart") if K.get("watch") == "1" else None
    if not ONCE and WHAT == "block" and "mask" not in K: api("TestReplayTrace", value=f"slowdisk={MS},0,0,5")
    api("StartRecording"); MC and api("StartMultiCorder"); tlib.must_write(dict({f"R{k + 1}": o[k]["recordFolder"] for k in range(REC)}, **({"MC": os.path.join(D, "MC")} if MC else {}))); t0 = time.time()
    def watch(sec):
        e = time.time() + sec
        while time.time() < e: marks.append(dict(state(), t=round(time.time() - t0, 1), **(dict(zip(("mb", "gfx"), mem(pid))) if len(marks) % 3 == 0 else {}))); time.sleep(.5)
    if K.get("replay") == "1": api("ReplayStartRecording")
    if WHAT == "block" and not ONCE and "mask" not in K: watch(SEC)
    else:
        watch(float(K.get("before", 8)))
        if "mask" in K:      # everything named in mask stands still for exactly this long: 1 recordings, 2 stream delay, 4 Replay, 8 clips; the app's own free-space checks too
            if K.get("replay") == "1": api("ReplaySelectChannelA"); api("ReplayJumpSeconds", value="-6"); time.sleep(.5); api("ReplayPlay"); api("CutDirect", input="Replay A") if K.get("air") == "replay" else None; time.sleep(1)
            res["block_at_s"] = round(time.time() - t0, 2); api("TestReplayTrace", value=f"block={MS},{K['mask']}"); api("TestSlowDisk", value=str(min(MS, 60000))) if K.get("free", "1") == "1" else None
        elif NETK:
            res["net_at_s"] = round(time.time() - t0, 2); kind[0] = NETK; bad_until[0] = time.time() + MS / 1000
            if NETK == "cut":
                for a, b in conns:
                    for z in (a, b): z.shutdown(2)
                rc.wait(10); time.sleep(MS / 1000); rc = listen(os.path.join(D, "stream2.flv"))      # nobody answers for that long
            watch(MS / 1000 + 25 if NETK != "cut" else 35); res["stream_state"] = [" ".join(re.findall(r'(?:name|state|message)="[^"]*"', x)) for x in re.findall(r"<outputStats [^>]*>", tlib.state())][:4]
        else: api("TestReplayTrace", value=f"slowdisk={MS},0,0,1"); time.sleep(1.1 if C.startswith("prores") else 2.1); api("TestReplayTrace", value="slowdisk=0")      # each file checks in at its first keyframe after a second (2 s apart in H.264 and HEVC): one standstill each
        if WHAT == "block": watch(MS / 1000 + 20)
        elif WHAT == "detach": a = time.time(); subprocess.run(["hdiutil", "detach", "-quiet", "-force", V]); res["detach_s"] = round(time.time() - a, 1); watch(MS / 1000 + 8); res["after_detach"] = [" ".join(re.findall(r'(?:name|state|message)="[^"]*"', x)) for x in re.findall(r"<outputStats [^>]*>", tlib.state())][:3]; watch(12)
        elif WHAT == "stop":
            a = time.time(); api("StopRecording"); api("StopMultiCorder"); res["stop_call_s"] = round(time.time() - a, 2); res["render_after_stop"] = state(); time.sleep(1); a = time.time(); api("StartRecording"); res["start_call_s"] = round(time.time() - a, 2); watch(MS / 1000 + 8)
    if WHAT == "quit":
        a = time.time()
        if K.get("ask") == "1":      # as the operator does it: Quit, then the answer in the question window (hidden here)
            subprocess.run(["osascript", "-e", f'tell application id "{tlib.BUNDLE}" to quit'], capture_output=True, timeout=60); time.sleep(1.5)
            res["asked_still_running"] = tlib.alive(); w = os.environ.get("WINLIST"); res["windows_on_screen"] = sum(x["onscreen"] and "HongMix" in x["owner"] and x["layer"] >= 0 for x in json.loads(subprocess.run([w], capture_output=True, text=True).stdout)) if w else None
            a = time.time()
            try: res["answer"] = str(api("TestPressButton", value="quitWhileLive|Quit", timeout=8))[:120]
            except Exception as x: res["answer"] = "no reply (quitting): " + type(x).__name__
        else: os.kill(pid, signal.SIGTERM)      # the menu's Quit asks first while recording, and nobody answers a hidden window
        while subprocess.run(["kill", "-0", str(pid)], capture_output=True).returncode == 0 and time.time() - a < 60: time.sleep(.05)
        res["gone_after_s"] = round(time.time() - a, 1); alive = res["gone_after_s"] < 20
    else:
        res["end"] = state(); res["textures"] = "".join(re.findall(r"made=\d+ most=\d+ mb=\d+", str(api("TestReplayTrace", value="textures")[1]))) if K.get("tex") == "1" else None; NET and api("StopStreaming"); a = time.time(); api("StopRecording"); api("StopMultiCorder"); time.sleep(4); alive = tlib.alive() and int(tlib.pid()[0]) == pid
        if K.get("watch") == "1": api("TestReplayTrace", timeout=60, value="stalldump=" + os.path.join(OUT, LABEL + "-stall.txt"))
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    rc and rc.terminate()
res.update(alive=alive, most_mb=max([m.get("mb") or 0 for m in marks] or [0]), start_mb=marks[0]["mb"] if marks else None, last_mb=([m["mb"] for m in marks if "mb" in m] or [None])[-1], most_gfx_mb=max([m.get("gfx") or 0 for m in marks] or [0]), most_waiting_mb=max([m["waiting_mb"] for m in marks] or [0]), render_max_ms=max([float(m["max_ms"] or 0) for m in marks] or [0]), drops=max([m["drops"] or 0 for m in marks] or [0]), marks=marks)
files = {}; codes = {}
for f in movies(D): x = look(f); codes[f] = x.pop("codes"); files[os.path.relpath(f, D)] = x
if IMG:
    subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", IMG])
    for f in movies(V) + [f for f in movies(q.FAKE)]: x = look(f); codes[f] = x.pop("codes"); files[f] = x
    subprocess.run(["hdiutil", "detach", "-quiet", "-force", V])
NETF = look(os.path.join(D, "stream.flv")) if NET and os.path.exists(os.path.join(D, "stream.flv")) else None; NETF and NETF.pop("codes")
missing = sum(x["absent"] for x in files.values()); counted = sum(v for k, v in (res.get("end") or {}).get("loss", {}).items() if k in ("recording", "multicorder", "multiCorder")); res.update(files=files, stream=NETF, missing_in_files=missing, counted_all=(res.get("end") or {}).get("loss"), counted_by_output=(res.get("end") or {}).get("outputs"))
ok = alive and not res["drops"] and files and all(x["frames"] and not x["errors"] for x in files.values()) and (NETF is None or not (NETF["lost"] or NETF["skipped"])); reps = sum(x["repeats"] for x in files.values()) + (NETF["repeats"] if NETF else 0); res["repeats"] = reps; whole = ok and not missing and not reps and not (K.get("strict") == "1" and (res.get("end") or {}).get("loss"))
if NETK: rest = {k: v for k, v in (res.get("end") or {}).get("loss", {}).items() if "stream" not in k.lower()}; res["loss_besides_stream"] = rest; two = os.path.join(D, "stream2.flv"); res["stream_after_cut_frames"] = look(two)["frames"] if os.path.exists(two) else None; whole = bool(alive and not res["drops"] and files and all(x["frames"] and not x["errors"] for x in files.values()) and not missing and not rest)
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); print("PASS" if whole else "FAIL", LABEL, "missing in files", missing, "repeats", reps, "counted", res["counted_all"], res["counted_by_output"], "| alive", alive, "drops", res["drops"], "render max", res["render_max_ms"], "| MB", res["start_mb"], res["most_mb"], res["last_mb"], "gfx", res["most_gfx_mb"], "textures", res.get("textures"), "waiting", res["most_waiting_mb"], "|", {k: res[k] for k in ("stop_call_s", "start_call_s", "gone_after_s", "detach_s", "windows_on_screen", "answer", "asked_still_running", "after_detach", "loss_besides_stream", "stream_after_cut_frames", "stream_state") if k in res}, "stream", NETF, "|", {os.path.basename(os.path.dirname(k)) + "/" + os.path.basename(k): [v["frames"], v["absent"], v["lost"], v["skipped"], v["last_odd"], v["seconds"], v["errors"]] for k, v in files.items()}, flush=True)
if whole or K.get("keep") != "1": shutil.rmtree(D, ignore_errors=True)
