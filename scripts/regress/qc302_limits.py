#!/usr/bin/env python3
"""3.0.2: how many encodes run at once before a frame is lost, per format. Hidden QC copy, 1080p59.94, detailed clips.
  qc302_limits.py <out-dir> <clips,comma> [only=A,B,C,D,F] [sec=35]
A ladder is climbed by halving; the last good and the first bad step are run twice more. Results go to limits.csv; a run
that is there already is not repeated, so it can be stopped and started again."""
import csv, json, os, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__)); OUT, CLIPS = sys.argv[1:3]; K = dict(x.split("=") for x in sys.argv[3:]); SEC = K.get("sec", "35"); os.makedirs(OUT, exist_ok=True); F = os.path.join(OUT, "limits.csv")
COL = ["ladder", "step", "try", "replay", "rcams", "rec", "reccodec", "multicorder", "stream", "encodes", "lost_replay", "lost_recording", "lost_multicorder", "lost_stream", "pgm_repeats", "pgm_skips", "mc_repeats", "mc_skips", "render_drops", "cpu_avg", "gb_h_replay", "gb_h_recording", "gb_h_multicorder", "gb_h_stream", "load", "ok"]
done = {}
if os.path.exists(F):
    for x in csv.DictReader(open(F)): done[(x["ladder"], int(x["step"]), int(x["try"]))] = x["ok"] == "1"
else: csv.writer(open(F, "w")).writerow(COL)
def run(lad, step, n, replay, rcams, codec, rec, mc, stream, mccodec=None, kbps=20000):
    key = (lad, step, n)
    if key in done: return done[key]
    if subprocess.run(["bash", os.environ["S"] + "/hisapp.sh"], capture_output=True).returncode == 0: sys.exit("STOP: 승훈's HongMix is running")
    label = f"{lad}-{step}-{n}".replace(":", "")
    a = ["python3", HERE + "/qc302_encoders.py", OUT, label, CLIPS, "-", f"rec={rec}", f"stream={stream}", f"iso={mc}", f"rcams={rcams}", "codec=" + codec, "isocodec=" + (mccodec or codec), f"kbps={kbps}", f"isokbps={kbps}", "sec=" + SEC, "cut=10"] + ([f"rcodec={replay}"] if rcams else [])
    o = subprocess.run(a, capture_output=True, text=True); j = os.path.join(OUT, label + ".json"); line = [x for x in o.stdout.split("\n") if x.startswith(("PASS", "FAIL"))]
    if not line: print("ERROR", label, (o.stdout + o.stderr)[-400:], flush=True); sys.exit("stopped: no result")
    d = json.load(open(j)); L, g, p = d["lost_by"], d["gb_per_hour"], d["pgm"]; want = rec + stream + mc
    ok = not sum(L.values()) and d["files"] == want and d["alive"] and not sum(int(x.get("lost", 0)) for x in d["encoders"])
    csv.writer(open(F, "a")).writerow([lad, step, n, replay if rcams else "off", rcams, rec, f"{codec}+{mccodec or codec} {kbps // 1000}M", mc, stream, rcams + want, L["replay"], L["recording"], L["multicorder"], L["stream"], *((p["repeats"], p["skips"]) if p["frames"] else ("not checked",) * 2), sum(x[1] for x in d["multicorder_pictures"]) if mc else "-", sum(x[2] for x in d["multicorder_pictures"]) if mc else "-", d["render"]["dropped"], round(sum(d["cpu"]) / max(1, len(d["cpu"]))), g.get("replay", 0), g.get("recording", 0), g.get("multicorder", 0), g.get("stream", 0), d["load"], int(ok)])
    for e in ("-trace.csv", "-trace.csv.slow.csv"):
        try: os.remove(os.path.join(OUT, label + e))
        except OSError: pass
    print(("ok  " if ok else "LOST"), label, "encodes", rcams + want, L, "PGM", (p["repeats"], p["skips"]) if p["frames"] else "not checked", "MC", [x[1:3] for x in d["multicorder_pictures"]], "drops", d["render"]["dropped"], flush=True); done[key] = ok; return ok
def ladder(name, steps, **kw):
    """steps: list of (rec, mc), rising. Finds the last one without a loss in three runs."""
    lo, hi = -1, len(steps); go = lambda i, n: run(name, i, n, rec=steps[i][0], mc=steps[i][1], **kw)
    while hi - lo > 1:
        m = (len(steps) - 1) if lo == -1 and hi == len(steps) else (lo + hi) // 2
        if go(m, 1): lo = m
        else: hi = m
    while lo >= 0 and not (go(lo, 2) and go(lo, 3)): hi = lo; lo -= 1; lo >= 0 and go(lo, 1)
    f = lambda i: f"rec {steps[i][0]} + MultiCorder {steps[i][1]}" if 0 <= i < len(steps) else "-"
    print(f"RESULT {name}: three clean runs up to {f(lo)}; frames lost at {f(hi) if hi < len(steps) else 'nothing tried here'}", flush=True)
PG = [(n, 0) for n in range(1, 9)]; WITH = [(1, 1), (2, 2), (3, 3), (4, 4), (6, 4), (8, 4)]; MC = [(0, n) for n in range(1, 5)]; BOTH = [(0, 0), (1, 0), (2, 0), (3, 0), (4, 0), (4, 1), (4, 2), (4, 3), (4, 4)]; only = K.get("only", "A,B,C,H,M").split(",")
for c in ("h264", "hevc", "prores"):
    if "A" in only: ladder(f"A-pgm-{c}", PG, replay="", rcams=0, codec=c, stream=0)
    if "B" in only: ladder(f"B-multi-{c}", MC, replay="", rcams=0, codec=c, stream=0)
    if "C" in only: ladder(f"C-both-{c}", WITH, replay="", rcams=0, codec=c, stream=1)
    if "H" in only and c != "prores": ladder(f"H-both-50M-{c}", WITH, replay="", rcams=0, codec=c, stream=1, kbps=50000)
if "M" in only:          # different formats at once: Program one, MultiCorder the other
    for a, b in (("h264", "hevc"), ("hevc", "h264"), ("h264", "prores"), ("prores", "h264"), ("hevc", "prores"), ("prores", "hevc")): ladder(f"M-{a}+{b}", WITH[:4], replay="", rcams=0, codec=a, mccodec=b, stream=1)
if "D" in only:
    for cams, codecs in ((4, ("hevc", "h264", "prores")), (2, ("hevc", "h264", "prores")), (3, ("hevc",)), (1, ("hevc",))):
        for fm in ("prores_lt", "prores_proxy", "hevc:65", "h264:100000"):
            for c in codecs: ladder(f"D-{fm}-{cams}cam-{c}", BOTH, replay=fm, rcams=cams, codec=c, stream=1)
if "F" in only:
    for qn in (55, 65, 72, 80):
        for n in (1, 2, 3): run(f"F-hevc{qn}", 4, n, f"hevc:{qn}", 4, "h264", 4, 0, 1)
print("LIMITSDONE", flush=True)
