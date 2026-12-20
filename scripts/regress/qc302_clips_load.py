#!/usr/bin/env python3
"""3.0.2: N clips playing at once: is the render thread or the sound late? Hidden QC copy, clips only. HONGMIX_APP picks the app.
  qc302_clips_load.py <out-dir> <label> <clips,comma> n=4 sec=60"""
import collections, glob, json, os, subprocess, sys, time, uuid
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=") for x in sys.argv[4:]); N, SEC = int(K.get("n", 4)), float(K.get("sec", 60)); R = 60000 / 1001
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
import array
D = os.path.join(tlib.T, "clipsload"); f = os.path.join(D, "R1"); os.makedirs(f, exist_ok=True); os.makedirs(OUT, exist_ok=True); [os.remove(x) for x in glob.glob(f + "/*.mov")]
q.setlang(); q.project(D, CLIPS[:1], 1, [False, False], [0, 0], os.path.join(D, "replay"), max_gb=5.0)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = "1080p5994"
p["inputs"] = [{"id": str(uuid.uuid4()).upper(), "kind": "media", "name": f"Code{k + 1}", "url": CLIPS[k % len(CLIPS)], "loop": True} for k in range(N)]; p["programIndex"] = 0; p.pop("replay", None)
p["outputs"] = [dict(p["outputs"][0], name="R1", recordFolder=f, videoKbps=8000)]; json.dump(p, open(S, "w"))
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
smp = []
try:
    time.sleep(3)
    for k in range(N): api("LoopOn", input=f"Code{k + 1}"); api("AutoPauseOff", input=f"Code{k + 1}"); api("Play", input=f"Code{k + 1}")
    time.sleep(3); d0 = q.hs.state()["render"].get("dropped", 0); api("StartRecording"); t0 = time.time(); pid = str(tlib.pid()[0]); cpu = []
    while time.time() - t0 < SEC:
        r = q.hs.state()["render"]; smp.append((float(r.get("avgMs", 0)), float(r.get("maxMs", 0)))); cpu.append(float(subprocess.run(["ps", "-o", "pcpu=", "-p", pid], capture_output=True, text=True).stdout or 0)); time.sleep(1)
    drops = q.hs.state()["render"].get("dropped", 0) - d0; api("StopRecording"); time.sleep(2)
finally: tlib.quit_app()
mov = sorted(glob.glob(f + "/*.mov"))[-1]; F = lag.grid(lag.decode(mov), R); st = [b - a for (_, a), (_, b) in zip(F[int(R):], F[int(R) + 1:]) if isinstance(a, int) and isinstance(b, int) and abs(b - a) <= 100]
pcm = array.array("h", subprocess.run([q.FF, "-v", "error", "-i", mov, "-ac", "1", "-ar", "48000", "-f", "s16le", "-"], capture_output=True).stdout)
import math
w = 2 * math.cos(2 * math.pi * 440 / 48000); sil = run = 0
for v in pcm[48000:int((SEC - 1) * 48000)]:
    run = run + 1 if v == 0 else 0
    if run == 96: sil += 1
c = collections.Counter(st); bad = sum(v for k, v in c.items() if k != 1); m = sorted(x[1] for x in smp)
res = {"label": LABEL, "clips": N, "render_avg_ms": round(sum(x[0] for x in smp) / len(smp), 2), "render_max_p50": m[len(m) // 2], "render_max": m[-1], "drops": drops, "irregular": bad, "steps": dict(c.most_common(4)), "frames": len(st), "silent_gaps_2ms": sil, "audio_peak": max(map(abs, pcm), default=0), "cpu": round(sum(cpu) / len(cpu)), "load": round(os.getloadavg()[0], 1)}
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); print("PASS" if not drops and not bad and not sil and len(st) > SEC * R * .8 else "FAIL", res, flush=True)
