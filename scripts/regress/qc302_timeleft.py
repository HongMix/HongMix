#!/usr/bin/env python3
"""3.0.2: the recording time left that the app shows, against when a small disk is really full: PGM + MultiCorder + Replay on one image.
  qc302_timeleft.py <out-dir> <label> <clip.mov> [size=14 (GB) mc=4 kbps=100000 codec=h264 rep=3 (Replay size, GB; 0 = no limit) replay=1 spill=0|1 backup=0|1 most=900 (s)]
Needs an app with the test readout TestReplayTrace=timeleft. Prints shown / real at several moments, the largest jump, and what the files lost."""
import os, re, sys, json, time, glob, shutil, subprocess
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIP = sys.argv[1:4]; K = dict(x.split("=", 1) for x in sys.argv[4:]); MC = int(K.get("mc", 4)); KB = int(K.get("kbps", 100000)); SPILL, BACKUP, REPLAY = K.get("spill") == "1", K.get("backup") == "1", K.get("replay", "1") == "1"; R = 60000 / 1001
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
D = os.path.join(tlib.T, "timeleft"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); V = "/Volumes/hmleft"; IMG = os.path.join(D, "left.sparseimage"); GB = int(K.get("size", 14))
assert shutil.disk_usage(os.path.expanduser("~")).free > (45 + GB * 2) * 1e9, "Error: too little free space"; assert not os.path.exists(V), "Error: the image is already there"
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); rows = []
def free(): v = os.statvfs(V); return v.f_bavail * v.f_frsize
def size(*w): return sum(os.path.getsize(f) for d in w for f in glob.glob(os.path.join(d, "**", "*.mov"), recursive=True))
subprocess.run(["hdiutil", "create", "-quiet", "-size", f"{GB}g", "-type", "SPARSE", "-fs", "APFS", "-volname", "hmleft", IMG], check=True); subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", IMG], check=True)
P, M, SP, BK, RP = os.path.join(V, "PGM"), os.path.join(V, "MC"), os.path.join(D, "spill"), os.path.join(D, "backup"), os.path.join(V, "replay")
try:
    for d in (P, M, SP, BK): os.makedirs(d)
    q.setlang(); q.project(D, [CLIP], 4, [False, False], [5, 5], RP, max_gb=float(K.get("rep", 3)), program_replay=False); p = json.load(open(S)); p["formatID"] = "1080p5994"; assert all(x["kind"] in ("media", "replay") for x in p["inputs"])
    o = dict(p["outputs"][0], name="P", recordFolder=P, videoCodec=K.get("codec", "h264"), videoKbps=KB)
    if SPILL: o.update(spillToBackupWhenFull=True, spillFolder=SP)
    if BACKUP: o.update(backupFolder=BK)
    p["outputs"] = [o]; p["multiCorder"] = {"folder": M, "videoCodec": K.get("codec", "h264"), "videoKbps": KB}
    for k in range(MC): p["inputs"][k]["multiCorder"] = True
    json.dump(p, open(S, "w"))
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    assert tlib.launch(), "launch failed"; time.sleep(3)
    for k in range(4): api("LoopOn", input=f"Code{k + 1}"); api("AutoPauseOff", input=f"Code{k + 1}"); api("Play", input=f"Code{k + 1}")
    time.sleep(2); assert "main=" in str(api("TestReplayTrace", value="timeleft")[1]), "Error: this app has no readout"; REPLAY and api("ReplayStartRecording"); api("StartRecording"); MC and api("StartMultiCorder"); t0 = time.time(); over = {}; grew = {"pgm": 0.0, "mc": 0.0}; was = {"pgm": 0, "mc": 0}
    while time.time() - t0 < float(K.get("most", 900)):
        t = time.time() - t0; x = tlib.state(); r = str(api("TestReplayTrace", value="timeleft")[1]); m = re.search(r'<outputStats name="P"[^>]* remaining="(\d*)"', x); low = re.search(r"lowest=(-?\d+)", r); mc = re.search(r"multicorder=(-?\d+)", r)
        now = {"pgm": size(P), "mc": size(M)}
        for k in now:
            if now[k] > was[k]: grew[k] = t
        was = now; loss = re.search(r"<encoderLoss[^>]*>", x); drops = q.hs.state()["render"].get("dropped")
        rows.append({"t": round(t, 1), "free_gb": round(free() / 1e9, 2), "pgm": int(m.group(1)) if m and m.group(1) else None, "mc": int(mc.group(1)) if mc else None, "lowest": int(low.group(1)) if low else None, "main": re.search(r"main=(.*?) lowest", r).group(1), "warning": r.split("warning=")[-1][:90], "replay_gb": round(sum(os.path.getsize(os.path.join(a, b)) for a, _, c in os.walk(RP) for b in c) / 1e9, 2), "bytes": now, "loss": loss.group(0) if loss else "", "drops": drops})
        if t > 30 and t - grew["mc" if MC else "pgm"] > 12 and (SPILL or BACKUP or t - grew["pgm"] > 12): break      # nothing is written here any more
        time.sleep(2)
    if SPILL or BACKUP: time.sleep(15)
    last = api("Version"); api("StopRecording"); api("StopMultiCorder"); time.sleep(5); alive = tlib.alive()
finally: tlib.quit_app(); time.sleep(1)
def files(d): return sorted(glob.glob(os.path.join(d, "**", "*.mov"), recursive=True), key=os.path.getmtime)
def look(f):
    F = lag.decode(f); G = lag.grid(F, R); n = [c for _, c in G]; z = list(zip(n, n[1:])); err = subprocess.run([q.FF, "-v", "error", "-i", f, "-f", "null", "-"], capture_output=True, text=True).stderr.strip()
    return {"file": os.path.basename(f), "seconds": round(F[-1][0], 1) if F else 0, "lost": sum(c == lag.LOST for c in n), "skipped": sum(b - a - 1 for a, b in z if isinstance(a, int) and isinstance(b, int) and 1 < b - a < 1200), "errors": len(err.split("\n")) if err else 0, "first": next((c for c in n if isinstance(c, int)), None), "last": next((c for c in reversed(n) if isinstance(c, int)), None)}
res = {"label": LABEL, "args": K, "alive": alive, "ended": grew, "rows": rows, "files": {a: [look(f) for f in files(d)] for a, d in (("pgm", P), ("mc", M), ("spill", SP), ("backup", BK))}}
subprocess.run(["hdiutil", "detach", "-quiet", "-force", V]); json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), ensure_ascii=False, indent=1)
for who in (["mc"] if MC else []) + ([] if SPILL or BACKUP else ["pgm"]):
    end = grew[who]; said = [(r["t"], r[who], end - r["t"]) for r in rows if r[who] is not None and r[who] >= 0 and end - r["t"] > 20]; pick = [said[min(len(said) - 1, int(len(said) * f))] for f in (.1, .3, .5, .7, .9)] if said else []; jump = max([abs(b[1] - a[1] + (b[0] - a[0])) for a, b in zip(said, said[1:]) if a[0] > 40] or [0])
    print(f"{LABEL} {who}: full after {end:.0f} s; shown / real: " + ", ".join(f"{s}/{r:.0f} s ({s / r:.2f}x)" for _, s, r in pick) + f"; largest jump {jump:.0f} s", flush=True)
first = next((r for r in rows if r["warning"]), None); print(LABEL, "first warning", first and (first["t"], first["warning"]), "main text", [rows[int(len(rows) * f)]["main"] for f in (.1, .5, .9)], "Replay at the end", rows[-1]["replay_gb"], "GB; drops", rows[-1]["drops"], "alive", alive)
for a, l in res["files"].items():
    for f in l: print(LABEL, a, f)
if SPILL and res["files"]["pgm"] and res["files"]["spill"]: a, b = res["files"]["pgm"][-1]["last"], res["files"]["spill"][0]["first"]; print(LABEL, "from disk to disk:", a, "->", b, "ok" if b == a + 1 else "CHECK")
shutil.rmtree(D, ignore_errors=True)
