#!/usr/bin/env python3
"""3.0.2 QC: do clips repeat or skip pictures on Program? A clip is started at a chosen distance from Program's tick (mode 1 = kept
there, as 3.0.1 could by chance; mode 2 = started there, then aligned; mode 0 = normal), with an optional clock error in ppm.
usage: qc302_clip_clock.py <out-dir> <label> <clips,comma> <mode,phase_us,ppm> [sec=20 fmt=1080p5994 fps=60000/1001 want=0]
Counts every step of the printed picture number in a recording of Program; `want` = the regular step (default 1)."""
import sys, os, json, time, glob, collections, re
from fractions import Fraction as Fr
OUT, LABEL, CLIPS, MODE = sys.argv[1:5]; ARGS = sys.argv[3:]; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); CLIPS = CLIPS.split(","); K = dict(x.split("=") for x in sys.argv[5:])
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib, qc302_lag as lag
SEC = float(K.get("sec", 20)); FMT, FPS = K.get("fmt", "1080p5994"), K.get("fps", "60000/1001"); R = float(Fr(FPS)); WANT = int(K.get("want", 1))
api = lambda fn, **k: tlib.api(fn, **k); D = os.path.join(tlib.T, "clipclock"); os.makedirs(OUT, exist_ok=True)
q.setlang(); q.project(D, CLIPS, len(CLIPS), [False, False], [0, 0], os.path.join(D, "replay"), max_gb=5.0)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = FMT
f = os.path.join(D, "R1"); os.makedirs(f, exist_ok=True); [os.remove(x) for x in glob.glob(f + "/*.mov")]
base = next(o for o in p["outputs"] if o["kind"] == "record"); p["outputs"] = [dict(base, name="R1", recordFolder=f, videoCodec="h264", videoKbps=20000)]
json.dump(p, open(S, "w"))
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
try:
    time.sleep(3); hk = api("TestClipClock", value=MODE); print("hook", str(hk)[:80])
    for k in range(len(CLIPS)): api("LoopOn", input=f"Code{k + 1}"); api("AutoPauseOff", input=f"Code{k + 1}"); api("Pause", input=f"Code{k + 1}")
    api("CutDirect", input="1"); time.sleep(.5)
    for k in range(len(CLIPS)): api("Restart", input=f"Code{k + 1}"); api("Play", input=f"Code{k + 1}")
    time.sleep(2); api("TestReplayTrace", value="start"); t0 = time.clock_gettime(time.CLOCK_UPTIME_RAW); api("StartRecording"); time.sleep(SEC / 2)
    if len(CLIPS) > 1: api("CutDirect", input="2")
    time.sleep(SEC / 2); tr = os.path.join(OUT, LABEL + "-trace.csv"); api("TestReplayTrace", value=tr); api("StopRecording"); time.sleep(2); r = q.hs.state()["render"]
finally: tlib.quit_app()
F = lag.grid(lag.decode(sorted(glob.glob(f + "/*.mov"))[-1]), R); steps = []; n = 0
for (ta, a), (tb, b) in zip(F[int(R):], F[int(R) + 1:]):
    if None in (a, b) or lag.LOST in (a, b) or abs(b - a) > 100: continue
    steps.append((round(tb, 2), b - a)); n += 1
c = collections.Counter(d for _, d in steps); bad = [x for x in steps if x[1] != WANT]
slow = [x.strip().split(",") for x in open(tr + ".slow.csv")]; slow = [(round(float(a) - t0, 2), k, round(int(us) / 1000, 1)) for a, k, us in slow]
os.remove(tr); json.dump({"slow": slow[:100], "load": os.getloadavg()[0], "label": LABEL, "args": ARGS, "steps": dict(c), "bad": bad[:200], "dropped": r.get("dropped")}, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1)
print("PASS" if n > SEC * R * .7 and not bad else "FAIL", LABEL, "frames", n, "steps", dict(c.most_common(5)), "irregular", len(bad), "render drops", r.get("dropped"), "where", bad[:4] if len(bad) < 20 else "", "slow near", [x for x in slow if any(abs(x[0] - b[0]) < .3 for b in bad[:6])][:6], flush=True)
