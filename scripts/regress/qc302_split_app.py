#!/usr/bin/env python3
"""3.0.2: one recording starts a new file every minute: does that delay another recording, a MultiCorder file, Replay? And is a Replay export whole?
  qc302_split_app.py <out-dir> <label> <clips,comma> [codec=prores pgm=<codec of the recordings> box=mov|mp4 sec=190]        hidden QC copy, 1080p59.94, 2 recordings + 1 MultiCorder + 2 Replay cameras"""
import glob, json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=") for x in sys.argv[4:]); C, SEC, R = K.get("codec", "prores"), float(K.get("sec", 190)), 60000 / 1001
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
assert shutil.disk_usage(os.path.expanduser("~")).free > 60e9, "Error: less than 60 GB free"
D = os.path.join(tlib.T, "split-app"); shutil.rmtree(D, ignore_errors=True); [os.makedirs(os.path.join(D, x)) for x in ("SPLIT", "WHOLE", "MC")]; os.makedirs(OUT, exist_ok=True)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); q.setlang(); q.project(D, CLIPS[:2], 2, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=10.0, program_replay=False)
p = json.load(open(S)); p["formatID"] = "1080p5994"; assert all(x["kind"] in ("media", "replay") for x in p["inputs"]); b = p["outputs"][0]
p["outputs"] = [dict(b, name=n, recordFolder=os.path.join(D, n), videoCodec=K.get("pgm", C), recordContainer=K.get("box", "mov"), videoKbps=20000, splitMinutes=m) for n, m in (("SPLIT", 1), ("WHOLE", 0))]; p["inputs"][0]["multiCorder"] = True; p["multiCorder"] = {"folder": os.path.join(D, "MC"), "videoCodec": C, "container": K.get("box", "mov"), "videoKbps": 20000}; json.dump(p, open(S, "w"))
if tlib.pid(): tlib.quit_app(); time.sleep(2)
t_start = time.time(); assert tlib.launch(), "launch failed"; mem = []; rss = lambda: (re.findall(r"footprint: +([\d.]+ ?[KMG]?B?)", subprocess.run(["/usr/bin/footprint", str((tlib.pid() or [0])[0])], capture_output=True, text=True).stdout, re.I) or ["?"])[0]
try:
    time.sleep(3)
    for k in (1, 2): api("LoopOn", input=f"Code{k}"); api("AutoPauseOff", input=f"Code{k}"); api("Play", input=f"Code{k}")
    api("CutDirect", input="1"); time.sleep(2); api("ReplayStartRecording"); api("StartRecording"); api("StartMultiCorder"); tlib.must_write({n: os.path.join(D, n) for n in ("SPLIT", "WHOLE", "MC")}); t0 = time.time()
    while time.time() - t0 < SEC: time.sleep(10); mem.append(rss())
    api("ReplayMarkInOut", value="8"); time.sleep(1); exp = api("ReplayExportLastEvent", value="horizontal"); time.sleep(3)
    for _ in range(60):
        e = re.search(r"<hmReplay[^>]*>", tlib.state())
        if e and 'exporting="0"' in e.group(0): break
        time.sleep(1)
    a = time.time(); api("StopRecording"); api("StopMultiCorder"); stop = round(time.time() - a, 2); time.sleep(5); drops = q.hs.state()["render"].get("dropped", 0); alive = tlib.alive()
finally: tlib.quit_app(); time.sleep(1)
def nums(fs): return [c for f in fs for _, c in lag.grid(lag.decode(f), R)]
def odd(n):
    LP = max([c for c in n if c not in (None, lag.LOST)] or [0]); r = [(k, b - a) for k, (a, b) in enumerate(zip(n, n[1:])) if None not in (a, b) and lag.LOST not in (a, b) and b - a != 1 and not (a > 1000 and b < 60)]; return {"pictures": len(n), "lost": sum(c == lag.LOST for c in n), "repeats_or_skips": r[:12], "n": len(r)}
res = {"label": LABEL, "codec": C, "render_drops": drops, "alive": alive, "stop_call_s": stop, "memory_mb": mem, "export_call": str(exp)[:120], "files": {}}
for n in ("SPLIT", "WHOLE", "MC"):
    fs = sorted(glob.glob(os.path.join(D, n, "**", "*." + K.get("box", "mov")), recursive=True)); x = nums(fs); seams = []; at = 0
    for f in fs[:-1]: at += len(lag.grid(lag.decode(f), R)); seams.append(at)
    res["files"][n] = dict(odd(x), files=len(fs), seams_at_picture=seams)
new = [f for d in (D, os.path.join(q.FAKE, "Movies")) for f in glob.glob(os.path.join(d, "**", "*"), recursive=True) if f.lower().endswith((".mp4", ".mov")) and os.path.getmtime(f) > t_start and "/SPLIT/" not in f and "/WHOLE/" not in f and "/MC/" not in f and not re.search(r"/(cam|CAM|seg|A|B)[^/]*/[^/]*$", f)]
res["exports"] = sorted(new, key=os.path.getmtime)[-3:]; ok = alive and not drops and all(v["n"] == 0 and v["lost"] == 0 for v in res["files"].values()) and res["files"]["SPLIT"]["files"] > 2 and bool(new)
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1, default=str); print("PASS" if ok else "FAIL", LABEL, json.dumps(res, default=str), flush=True)
