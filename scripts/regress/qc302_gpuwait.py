#!/usr/bin/env python3
"""3.0.2 QC: the same picture with one GPU wait per frame as with a wait after every pass?
  qc302_gpuwait.py record <out-dir> <label> <c1.mov> <c2.mov>     (mode = HONGMIX_QC_GPUWAIT in HONGMIX_LAUNCH_ENV)
  qc302_gpuwait.py compare <a-label> <b-label> <out-dir>
  qc302_gpuwait.py gpu <file-gpu.txt>...                           what the slow pictures waited for
Scene A: moving clip with colour correction under a small still overlay. Scene B: a half-way dissolve of two still clips."""
import collections, json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); ARG = sys.argv[1:]
if ARG[0] == "gpu":
    for f in ARG[1:]:
        kinds = collections.Counter(); rows = []; usual = []; cur = None
        for l in open(f):
            if l.startswith(("SLOW", "USUAL")): x = l.split(); cur = (x[0], float(x[4]), []); (rows if x[0] == "SLOW" else usual).append(cur)
            elif l.startswith(" job"): cur[2].append([float(v) for v in l.split()[2:8]])
        def parts(j): return {"to_kernel": j[1] - j[0], "kernel": j[2] - j[1], "waited_to_start": j[3] - j[2], "gpu_work": j[4] - j[3], "woken": j[5] - j[4]}
        for _, d, J in rows:
            t = collections.Counter()
            for j in J: t.update(parts(j))
            t["app_itself"] = d - sum(max(0, j[5] - j[0]) for j in J); big = max(t, key=t.get); kinds[big] += 1; print("  %.1f ms, %d jobs, longest part %s %s" % (d, len(J), big, {k: round(v, 2) for k, v in t.items()}))
        u = [sum(j[4] - j[3] for j in J) for _, _, J in usual]; print(os.path.basename(f), "slow", len(rows), dict(kinds), "| usual GPU work ms %.2f, jobs %s" % (sum(u) / max(1, len(u)), sorted({len(J) for _, _, J in usual})))
    sys.exit(0)
if ARG[0] == "compare":
    A, B = [json.load(open(os.path.join(ARG[3], x + "-pixels.json"))) for x in ARG[1:3]]; bad = 0
    for k in ("A", "B"):
        a, b = A[k], B[k]; both = sorted(set(a) & set(b)); diff = [c for c in both if a[c] != b[c]]; bad += bool(diff) or len(both) < (200 if k == "A" else 1); print("scene", k, "pictures in both", len(both), "different", len(diff), diff[:5])
    print("PASS" if not bad else "FAIL", "same pixels", ARG[1], ARG[2]); sys.exit(0)
_, OUT, LABEL, C1, C2 = ARG; sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
D = os.path.join(tlib.T, "gpuwait"); shutil.rmtree(D, ignore_errors=True); os.makedirs(os.path.join(D, "P")); os.makedirs(OUT, exist_ok=True); S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix")
q.setlang(); q.project(D, [C1, C2], 2, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5.0, program_replay=False); p = json.load(open(S)); p["formatID"] = "1080p5994"; assert all(x["kind"] in ("media", "replay") for x in p["inputs"])
p["outputs"] = [dict(p["outputs"][0], name="P", recordFolder=os.path.join(D, "P"), videoCodec="prores", videoKbps=20000)]; json.dump(p, open(S, "w"))
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"; ans = []
def do(*a, **k): r = api(*a, **k); ans.append((a, k, r)); assert r[0] == 200, r
def rec(sec): do("StartRecording"); time.sleep(sec); do("StopRecording"); time.sleep(4); return q.newest(D, "P")
try:
    time.sleep(3); MODE = api("TestReplayTrace", value="stallcount")[1].split(" ", 8)[-1]; do("LoopOn", input="Code1"); do("AutoPauseOff", input="Code1"); do("AutoPauseOff", input="Code2"); do("CutDirect", input="Code1")
    do("SetCCSaturation", input="Code1", value="0.6"); do("SetCCContrast", input="Code1", value="1.2"); do("SetZoom", input="Code2", value="0.4"); do("SetPanY", input="Code2", value="-0.4"); do("OverlayInput1In", input="Code2"); do("Play", input="Code1"); time.sleep(2); a = rec(8)
    do("OverlayInput1Out"); time.sleep(2); do("Pause", input="Code1"); do("SetPosition", input="Code1", value="1001"); do("SetZoom", input="Code2", value="1"); do("SetPanY", input="Code2", value="0"); do("PreviewInput", input="Code2"); do("SetFader", value="128"); time.sleep(2); b = rec(2)
finally: tlib.quit_app(); time.sleep(1)
def md5(f): return [l.split(",")[-1].strip() for l in subprocess.run([q.FF, "-v", "error", "-i", f, "-map", "0:v", "-fps_mode", "passthrough", "-f", "framemd5", "-"], capture_output=True, text=True).stdout.split("\n") if l and l[0] != "#"]
ca = lag.decode(a); ma = md5(a); mb = md5(b); assert len(ca) == len(ma), (len(ca), len(ma)); res = {"mode": MODE, "A": {str(c): m for (t, c), m in zip(ca, ma) if c not in (None, lag.LOST)}, "B": {str(i): m for i, m in enumerate(sorted(set(mb)))}}
json.dump(res, open(os.path.join(OUT, LABEL + "-pixels.json"), "w")); print("DONE", LABEL, MODE, "scene A", len(res["A"]), "scene B", len(mb), "pictures,", len(res["B"]), "kinds", flush=True)
subprocess.run([q.FF, "-v", "error", "-y", "-ss", "3", "-i", a, "-frames:v", "1", "-vf", "scale=960:-1", os.path.join(OUT, LABEL + "-A.png")]); subprocess.run([q.FF, "-v", "error", "-y", "-i", b, "-frames:v", "1", "-vf", "scale=960:-1", os.path.join(OUT, LABEL + "-B.png")]); shutil.rmtree(D, ignore_errors=True)
