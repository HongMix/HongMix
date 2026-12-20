#!/usr/bin/env python3
"""3.0.2: what does a Simple Delay on Program show when its volume runs short? A 14 GB image for Replay, recordings elsewhere.
  qc302_delay_short_disk.py <out-dir> <label> <clips,comma> [delay=30 left=2.5 short=100 codec=hevc]
At 60 s a filler file leaves `left` GB; it goes away `short` s later. Reported: wrong distance, standstills, unreadable (black)."""
import glob, json, os, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=") for x in sys.argv[4:]); DELAY, LEFT, SHORT, R = float(K.get("delay", 30)), float(K.get("left", 2.5)), float(K.get("short", 100)), 60000 / 1001
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
D = os.path.join(tlib.T, "delay-short"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); V = "/Volumes/hmshort"; IMG = os.path.join(D, "short.sparseimage")
assert shutil.disk_usage(os.path.expanduser("~")).free > 45e9 and not os.path.exists(V), "Error: less than 45 GB free, or the image is already there"
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); free = []
subprocess.run(["hdiutil", "create", "-quiet", "-size", "14g", "-type", "SPARSE", "-fs", "APFS", "-volname", "hmshort", IMG], check=True); subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", IMG], check=True)
try:
    q.setlang(); q.project(D, CLIPS, 4, [True, False], [DELAY, 5], os.path.join(V, "replay"), max_gb=8); p = json.load(open(S)); p["formatID"] = "1080p5994"; p["replay"].update(codec=K.get("codec", "hevc"), maxGB=8, autoDelete=True); p["outputs"] = [dict(x, videoKbps=8000) for x in p["outputs"][:2]]; json.dump(p, open(S, "w"))
    assert all(x["kind"] in ("media", "replay") for x in p["inputs"]) and ".qc" in tlib.BUNDLE
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    assert tlib.launch(), "launch failed"
    time.sleep(3); [(api("LoopOn", input=f"Code{k + 1}"), api("AutoPauseOff", input=f"Code{k + 1}"), api("Play", input=f"Code{k + 1}")) for k in range(len(CLIPS))]
    api("ReplayStartRecording"); time.sleep(DELAY + 5); print("delay", api("ReplayDelaySet", channel="A", value=str(DELAY))[1][:160]); api("StartRecording"); t0 = time.time(); tlib.must_write({"REC-PGM": os.path.join(D, "REC-PGM"), "Replay": os.path.join(V, "replay")})
    fill = None; END = 60 + SHORT + DELAY + 40
    while time.time() - t0 < END:
        t = time.time() - t0; f = shutil.disk_usage(V).free / 1e9; free.append((round(t), round(f, 1)))
        if fill is None and t > 60: fill = os.path.join(V, "filler"); n = max(0, int((f - LEFT) * 1000)); subprocess.run(["mkfile", "-n", f"{n}m", fill]); h = open(fill, "r+b"); [h.write(b"\1" * 8_000_000) for _ in range(n // 8)]; h.close()
        if fill and t > 60 + SHORT and os.path.exists(fill): os.remove(fill)
        time.sleep(1)
    state = tlib.state(); alive = tlib.alive(); api("StopRecording"); time.sleep(3)
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    subprocess.run(["hdiutil", "detach", "-quiet", "-force", V])
F = lag.grid(lag.decode(q.newest(D, "REC-PGM")), R); C = lag.grid(lag.decode(q.newest(D, "REC-SRC")), R); at = {}; [at.setdefault(c, []).append(t) for t, c in C if isinstance(c, int) and c != lag.LOST]
sec = {}
for (ta, a), (t, c) in zip(F, F[1:]):
    s = sec.setdefault(int(t // 5) * 5, {"still": 0, "jump": 0, "black": 0, "lag": []})
    if not isinstance(c, int): s["black"] += 1
    elif c == a: s["still"] += 1
    elif isinstance(a, int) and lag.LOST not in (a, c) and c - a != 1 and abs(c - a) < 6000: s["jump"] += 1
    u = [t - x for x in at.get(c, ()) if 0 <= t - x < DELAY + 200]
    if u: s["lag"].append(min(u, key=lambda x: abs(x - DELAY)))
T = [(k, v["still"], v["jump"], v["black"], round(sum(v["lag"]) / len(v["lag"]), 2) if v["lag"] else None) for k, v in sorted(sec.items())]
res = {"label": LABEL, "args": K, "alive": alive, "per_5s (start, still, jumps, black, delay s)": T, "free_gb": free, "missing_in_pgm": sum(1 for t, v in F if v == lag.LOST)}
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); print("PASS" if alive and not res["missing_in_pgm"] and not any(x[1] or x[2] or x[3] or x[4] is None or abs(x[4] - DELAY) > .05 for x in T if x[0] >= DELAY + 10) else "FAIL", LABEL, "not normal:", [x for x in T if x[1] or x[2] or x[3]][:30], "least free", min(f for _, f in free), flush=True); shutil.rmtree(D, ignore_errors=True)
