#!/usr/bin/env python3
"""3.0.2 Simple Delay, operated on air. Hidden QC copy. Replay A (CAM 1, 5 s) on Program, Replay B (CAM 1, 8 s) recorded too.
Every frame of Program and of deck B is placed on the source by its number, so a jump, a freeze, a black frame or a wrong
delay shows wherever it happens, not only where a sample looks.   qc302_delay_ops.py <out-dir> <label> <cam1.mov> <cam2.mov (bit 22)>"""
import bisect, collections, json, os, shutil, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, C1, C2 = sys.argv[1:5]
sys.argv = ["x", "/tmp", "x", C1, "60", "1080p5994", "5"]
import importlib.util
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "qc302_delay_acc.py")).read().rsplit("\nmain()", 1)[0]
acc = {"__file__": __file__, "__name__": "acc"}; exec(compile(src, "qc302_delay_acc.py", "exec"), acc)
q, tlib, lag, api = acc["q"], acc["tlib"], acc["lag"], acc["api"]
R = 60000 / 1001; BIT = 1 << 22; rows = []


def rec(n, ok, d=""):
    rows.append((n, bool(ok), str(d))); print(("PASS " if ok else "FAIL ") + n, str(d)[:700], flush=True)


lost = collections.Counter()


def place(P, Q):
    """Lag of every PGM frame in frames (CAM 2 pictures: None-able separate list)."""
    where = collections.defaultdict(list)
    for j, (_, c) in enumerate(Q):
        if c is not None and c != lag.LOST: where[c].append(j)
    out, prev = [], None
    for i, (_, c) in enumerate(P):
        if c is None: out.append("black"); continue
        if c == lag.LOST: out.append(prev if prev is not None else out[-1] if out else "?"); lost["deck"] += 1; continue
        if c & BIT: out.append("cam2"); prev = None; continue
        js = where.get(c)
        if not js and prev is not None and 0 <= i - prev < len(Q) and Q[i - prev][1] == lag.LOST: out.append(prev); lost["source"] += 1; continue
        if not js: out.append("?"); continue
        l = min((i - j for j in js), key=lambda v: abs(v - prev) if prev is not None else abs(v)); out.append(l); prev = l
    return out


def plateaus(L):
    """[(from frame, count, lag)]: runs of the same lag."""
    r = []
    for i, l in enumerate(L):
        if r and r[-1][2] == l: r[-1][1] += 1
        else: r.append([i, 1, l])
    return r


D = os.path.join(tlib.T, "delay-ops"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True)
q.setlang(); q.project(D, [C1, C2], 2, [True, True], [5, 8], os.path.join(D, "replay"))
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix")
p = json.load(open(S)); p["formatID"] = "1080p5994"
p["outputs"].append(dict(p["outputs"][1], name="REC-B", recordFolder=os.path.join(D, "REC-B"), source={"input": {"_0": q.U[5]}})); os.makedirs(os.path.join(D, "REC-B"))
for o in p["outputs"]: o["videoKbps"] = 4000
json.dump(p, open(S, "w"))
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
time.sleep(3)
for n in ("Code1", "Code2"): api("LoopOn", input=n); api("AutoPauseOff", input=n); api("Play", input=n)
api("OpenWindow", value="replay"); time.sleep(1)
api("ReplayStartRecording"); time.sleep(1); api("StartRecording"); t0 = time.time()
acts = []
T = lambda: time.time() - t0
def at(s):
    if s > T(): time.sleep(s - T())
def do(label, fn, **k):
    acts.append((T(), label)); r = api(fn, **k)[1]; return r
at(20)                                                                  # both delays reached, source in the recording
d0 = q.dstate()
seg = [("start: A 5 s", 10, 19.5, 5.0)]
do("A 5→12 s (Apply)", "ReplayDelaySet", channel="A", value="12"); seg.append(("A 12 s", 22, 31.5, 12.0)); at(32)
do("A −10 s", "ReplayDelayNudge", channel="A", value="-10"); seg.append(("A after −10 s: 2 s", 34, 41.5, 2.0)); at(42)
do("A +10 s", "ReplayDelayNudge", channel="A", value="10"); seg.append(("A after +10 s: 12 s", 44, 53.5, 12.0)); at(54)
do("A Hold", "ReplayDelayHold", channel="A", value="On"); at(58)
do("A Hold off", "ReplayDelayHold", channel="A", value="Off"); time.sleep(0.4); dh = float(q.dstate()["A"]["delay"])
seg.append(("A after a 4 s Hold", 60, 69.5, dh)); at(70)
do("A CAM 2", "ReplayACamera2"); at(78)
do("A CAM 1", "ReplayACamera1"); seg.append(("A back on CAM 1", 80, 87.5, dh)); at(88)
do("A LIVE", "ReplayDelayLive", channel="A"); seg.append(("A LIVE", 90, 97.5, 0.0)); at(98)
do("A 5 s", "ReplayDelaySet", channel="A", value="5"); seg.append(("A 5 s again", 100, 109.5, 5.0)); at(110)
do("CAM 1 source removed", "ReplaySetSource", value="1", input=""); at(114)
do("CAM 1 source back", "ReplaySetSource", value="1", input="Code1"); seg.append(("A after the source came back", 122, 129.5, 5.0)); at(130)
# the questions: pressed in the Replay window like an operator
ask = {}
def st(): s = q.dstate()["A"]; return (s["delay"], s["mode"], s.get("onAir"))
before = st()
ask["-10 s at 5 s (would be LIVE)"] = api("ReplayDelayNudge", channel="A", value="-10")[1][:200]; time.sleep(1)     # what the window key calls; unconfirmed
ask["state"] = st()
after = st(); at(140)
do("Replay recording stopped while delayed", "ReplayStopRecording"); at(150)
s_stop = q.dstate()["A"]; api("StopRecording"); time.sleep(3)
alive = tlib.alive()
L0 = {"answers": ask, "before": before, "after": after}
# restart: the same project comes back in Simple Delay
tlib.quit_app(); time.sleep(3)
assert tlib.launch(), "relaunch failed"
time.sleep(4); api("LoopOn", input="Code1"); api("Play", input="Code1"); sr = q.dstate()
api("ReplayStartRecording"); time.sleep(1); api("StartRecording"); time.sleep(22); api("StopRecording"); time.sleep(3)
alive2 = tlib.alive(); tlib.quit_app(); time.sleep(1)
import glob
def files(n): return sorted(glob.glob(os.path.join(D, n, "*.mov")), key=os.path.getmtime)
P, Q, Bv = (lag.grid(lag.decode(files(n)[0]), R) for n in ("REC-PGM", "REC-SRC", "REC-B"))
left, right = acc["audio"](files("REC-PGM")[0])
L = place(P, Q); LB = place(Bv, Q)
shift = None
for n, a, b, d in seg:
    w = L[int(a * R):int(b * R)]; want = round(d * R); got = collections.Counter(w)
    top = got.most_common(1)[0][0]; ok = all(isinstance(l, int) for l in w) and len(got) == 1 and abs(top - want) <= 2
    sy = acc["sync"](P, right, a, b); ck, sil = acc["breaks"](left, a, b)
    rec(f"{n}", ok and abs(sy.get("median_ms", 999)) <= 25 and not ck and not sil, f"lag {dict(got)} want {want} · sound {sy} · clicks {ck[:4]} silences {sil}")
wb = LB[int(15 * R):int(138 * R)]; cb = collections.Counter(wb)
drop = (int(118 * R), int(124 * R))     # the 4 s without a source reach B 8 s later
wb2 = LB[int(15 * R):int(117.5 * R)]; rec("B keeps its own 8 s through everything done to A", len(set(wb2)) == 1 and abs(wb2[0] - round(8 * R)) <= 2, dict(collections.Counter(wb2)))
blk = [round(i / R, 2) for i, l in enumerate(L) if l == "black" and i > 12 * R]
src_gap = [t for t in blk if not (114 < t < 121)]
rec("no black frame on Program (except the source's own gap, 5 s later)", not src_gap, f"black at {src_gap[:6]} (source gap: {len(blk) - len(src_gap)} frames)")
pl = plateaus(L); tacts = [t for t, _ in acts]; stray = []
for a, n, l in pl[1:]:
    t = a / R
    if t < 12 or 54 < t < 59 or 114 < t < 121 or t > 139: continue
    if not any(-0.1 <= t - x <= 0.6 for x in tacts): stray.append((round(t, 2), n, l))
rec("no jump on Program that nobody asked for", not stray, stray[:8])
hold = L[int(54.5 * R):int(57.5 * R)]; hc = {P[i][1] for i in range(int(54.5 * R), int(57.5 * R))}
rec("Hold: the picture stands still", len(hc) == 1, f"{len(hc)} picture(s)")
cam = L[int(71 * R):int(77.5 * R)]; rec("CAM 2 on the delayed deck: only CAM 2 pictures", set(cam) == {"cam2"}, dict(collections.Counter(cam)))
tail = P[int(142 * R):int(149 * R)]; rec("recording stopped while delayed: a picture stays, no black", tail and all(c is not None for _, c in tail), f"{len({c for _, c in tail})} picture(s); state {s_stop}")
ck, sil = acc["breaks"](left, 12, 138)
rec("sound breaks outside operations", not [t for t in ck if not any(-0.1 <= t - x <= 0.6 for x in tacts) and not 114 < t < 121], f"all clicks {ck[:20]}, silent spans {sil}")
rec("−10 s that would end in LIVE asks on air: Program stays delayed until it is answered", before == after == ask["state"], L0)
PR, QR = (lag.grid(lag.decode(files(n)[-1]), R) for n in ("REC-PGM", "REC-SRC"))
x = lag.analyse(PR, QR, int(10 * R), int(20 * R), round(5 * R))
rec("after an app restart: still Simple Delay 5 s, exact", sr["A"]["mode"] == "delay" and list(x.get("hist", {})) == [0] and not x["unmatched"], x)
rec("no hang, no crash", alive and alive2 and not tlib.crashes(), tlib.crashes())
print("frames the recorder itself lost (counted apart):", dict(lost)); json.dump({"lost_by_recorder": dict(lost), "rows": rows, "acts": acts, "plateaus": [(round(a / R, 2), n, l) for a, n, l in pl if n > 2]}, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1, ensure_ascii=False)
