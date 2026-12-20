#!/usr/bin/env python3
"""3.0.2: opening a recording file takes long (a disk that stands still just then): at a split, at the start; a folder that refuses; and how long
three waits really take (stream reconnect, upscaler switched off).
  qc302_openblock.py <out-dir> <label> <clip> what=split|refuse|start|reconnect|upscale [open=<ms> codec=h264 backup=0 fmt=1920x1080@60000/1001 kbps=20000]
split / refuse: 1-minute files; PGM and MultiCorder. Checked: no picture missing or twice inside a file or between two, sound as long as the picture."""
import glob, json, os, re, shutil, signal, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIP = sys.argv[1:4]; K = dict(x.split("=", 1) for x in sys.argv[4:]); WHAT, MS, C = K["what"], int(K.get("open", 0)), K.get("codec", "h264")
FMT = K.get("fmt", "1920x1080@60000/1001"); W, H, NUM, DEN = [int(x) for x in re.split("[x@/]", FMT)]; R = NUM / DEN
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
D = os.path.join(tlib.T, "openblock"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); BEGAN = time.time()
assert shutil.disk_usage(os.path.expanduser("~")).free > 55e9, "Error: less than 55 GB free"
PROBE = os.path.join(os.path.dirname(q.FF), "ffprobe"); FL = [os.path.join(D, f"s{i}.flv") for i in (1, 2)]; rc = []; res = {"label": LABEL, "args": K}; alive = False
def recv(k): rc.append(subprocess.Popen([q.FF, "-v", "quiet", "-y", "-listen", "1", "-i", "rtmp://127.0.0.1:19381/live/t", "-c", "copy", "-f", "flv", FL[k]], stdin=subprocess.DEVNULL))
def state():
    t = tlib.state(); m = re.search(r"<encoderLoss[^>]*>", t); r = q.hs.state()["render"]
    return {"loss": {k: int(v) for k, v in re.findall(r'(\w+)="(\d+)"', m.group(0) if m else "") if int(v)}, "drops": r.get("dropped"), "max_ms": float(r.get("maxMs") or 0)}
def sound(f):      # sound minus picture, ms
    o = subprocess.run([PROBE, "-v", "error", "-show_entries", "stream=codec_type,duration", "-of", "csv=p=0", f], capture_output=True, text=True).stdout; d = {a: float(b) for a, b in re.findall(r"(video|audio),([\d.]+)", o)}; return round((d["audio"] - d["video"]) * 1000, 1) if len(d) == 2 else None
def look(f):
    F = lag.decode(f); n = [c for _, c in lag.grid(F, R)]; z = list(zip(n, n[1:])); num = [c for c in n if isinstance(c, int)]
    return {"frames": len(F), "lost": sum(c == lag.LOST for c in n), "odd": sum(isinstance(a, int) and isinstance(b, int) and b - a != 1 and abs(b - a) < 2000 for a, b in z), "from": num[0] if num else None, "to": num[-1] if num else None, "sound_ms": sound(f)}
def folder(w):
    fs = sorted((f for e in ("mov", "mp4") for f in glob.glob(os.path.join(w, "**", "*." + e), recursive=True) if os.path.getmtime(f) > BEGAN), key=lambda f: os.stat(f).st_birthtime); L = [look(f) for f in fs]
    return {"files": L, "missing": sum(x["lost"] for x in L), "odd": sum(x["odd"] for x in L), "joins": [b["from"] - a["to"] - 1 for a, b in zip(L, L[1:]) if a["to"] is not None and b["from"] is not None]}      # joins: > 0 missing between two files, < 0 there twice
marks = []; t0 = time.time()
def watch(sec):
    e = time.time() + sec
    while time.time() < e: marks.append(dict(state(), t=round(time.time() - t0, 1))); time.sleep(.5)
try:
    q.setlang(); q.project(D, [CLIP], 1, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5.0, program_replay=False); p = json.load(open(S)); p["formatID"] = FMT if (W, H) != (1920, 1080) else "1080p5994"; assert all(x["kind"] in ("media", "replay") for x in p["inputs"]); b = p["outputs"][0]; SPLIT = 1 if WHAT in ("split", "refuse") else 0
    P, M = os.path.join(D, "P"), os.path.join(D, "MC"); os.makedirs(P); os.makedirs(M)
    p["outputs"] = [dict(b, name="P", recordFolder=P, videoCodec=C, videoKbps=int(K.get("kbps", 20000)), splitMinutes=SPLIT, **({"backupFolder": os.path.join(D, "backup")} if K.get("backup") == "1" else {}))]
    if WHAT == "reconnect": p["outputs"].append({"kind": "stream", "name": "RTMP", "proto": "rtmp", "platformID": "", "rtmpServer": "rtmp://127.0.0.1:19381/live", "streamKey": "t", "videoKbps": 20000})
    p["multiCorder"] = {"folder": M, "videoCodec": C, "videoKbps": int(K.get("kbps", 20000)), "splitMinutes": SPLIT}; p["inputs"][0]["multiCorder"] = True; json.dump(p, open(S, "w"))
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    if WHAT == "reconnect": recv(0)
    assert tlib.launch(), "launch failed"; pid = int(tlib.pid()[0]); time.sleep(3); api("LoopOn", input="Code1"); api("AutoPauseOff", input="Code1"); api("Play", input="Code1"); time.sleep(3); t0 = time.time()
    if WHAT == "start":
        api("TestReplayTrace", value=f"slowopen={MS}"); a = time.time(); api("StartRecording"); api("StartMultiCorder"); res["start_call_s"] = round(time.time() - a, 2)
        while time.time() - a < MS / 1000 + 10 and not glob.glob(P + "/**/*.m*", recursive=True): time.sleep(.02)
        res["first_file_after_s"] = round(time.time() - a, 2); api("TestReplayTrace", value="slowopen=0"); watch(MS / 1000 + 10)
    elif WHAT in ("split", "refuse"):
        api("StartRecording"); api("StartMultiCorder"); tlib.must_write({"P": P, "MC": M}); t0 = time.time(); watch(50); a = [glob.glob(w + "/**/*.m*", recursive=True) for w in (P, M)]
        if WHAT == "split": api("TestReplayTrace", value=f"slowopen={MS}")
        else: dirs = {os.path.dirname(f) for x in a for f in x}; [os.chmod(d, 0o500) for d in dirs]
        watch(20)
        if WHAT == "split": api("TestReplayTrace", value="slowopen=0")
        else: [os.chmod(d, 0o755) for d in dirs]
        watch(8 + MS / 1000)
    elif WHAT == "reconnect":
        api("StartRecording"); api("StartStreaming"); watch(8)
        for k in range(2): rc[-1].send_signal(signal.SIGSTOP); watch(6); rc[-1].send_signal(signal.SIGCONT); rc[-1].kill(); rc[-1].wait(); recv(1); watch(12)      # nobody reads: the queue fills; then the line breaks and comes back
        api("StopStreaming")
    elif WHAT == "upscale":
        api("StartRecording"); watch(3)
        for k in range(10): api("UpscaleOn", input="Code1"); watch(3); api("UpscaleOff", input="Code1"); watch(1.5)
    res["end"] = state(); res["times"] = re.sub(r"<[^>]*>", "", str(api("TestReplayTrace", value="times")[1]))[:400]; api("StopRecording"); api("StopMultiCorder"); time.sleep(5); alive = tlib.alive() and int(tlib.pid()[0]) == pid
finally:
    for f in (P, M): [os.chmod(d, 0o755) for d, _, _ in os.walk(f)]
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    [x.kill() for x in rc if x.poll() is None]
L = {"PGM": folder(P), "MC": folder(M)}
if K.get("backup") == "1": L["backup"] = folder(os.path.join(D, "backup"))
want = {"split": 2, "refuse": 1}.get(WHAT, 1); drops = max([m["drops"] or 0 for m in marks] or [0]); lost = sum(x["missing"] + x["odd"] + sum(abs(j) for j in x["joins"]) for x in L.values())
ok = alive and not drops and not lost and all(len(x["files"]) >= want for n, x in L.items() if n != "MC" or WHAT in ("split", "refuse", "start"))
res.update(files=L, alive=alive, drops=drops, render_max_ms=max([m["max_ms"] for m in marks] or [0]), marks=marks); json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1)
print("PASS" if ok else "FAIL", LABEL, {n: {"files": len(x["files"]), "missing": x["missing"], "odd": x["odd"], "joins": x["joins"], "sound_ms": [y["sound_ms"] for y in x["files"]]} for n, x in L.items()}, "counted", res.get("end", {}).get("loss"), "| drops", drops, "render max", res["render_max_ms"], "alive", alive, {k: res[k] for k in ("start_call_s", "first_file_after_s") if k in res}, "|", res.get("times"), flush=True)
shutil.rmtree(D, ignore_errors=True)
