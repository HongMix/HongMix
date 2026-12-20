#!/usr/bin/env python3
"""3.0.2: where do pictures of the capture card get shown twice or left out? Needs the QC build that writes HONGMIX_QC_CARDLOG.
  qc302_cardlog.py <out-dir> <label> [sec=60 sync=0|1 lip=0|1]   (HONGMIX_QC_CARD="<listcap>|<name>")
in = each picture the card handed over (when, its own time stamp, its number); pick = each one the render took (which). 1: twice / left out already in what came in. 2: added by the taking."""
import collections, json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL = sys.argv[1:3]; K = dict(x.split("=", 1) for x in sys.argv[3:]); sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"); N = 35964
D = os.path.join(tlib.T, "cardlog"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); LOG = os.path.join(D, "log.csv")
q.setlang(); q.project(D, ["x"], 1, [False, False], [5, 5], os.path.join(D, "r"), max_gb=5, program_replay=False); S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = K.get("project", "1080p5994"); p["inputs"][0] = q.card(q.U[0], "Code1"); p["outputs"] = []; json.dump(p, open(S, "w"))
for k, v in (("inputFrameSync", K.get("sync", "0")), ("inputFrameSyncCapture", K.get("sync", "0")), ("liveLipSyncCapture", K.get("lip", "0"))): subprocess.run(["defaults", "write", tlib.BUNDLE, k, "-bool", "YES" if v == "1" else "NO"])
old = os.environ.get("HONGMIX_LAUNCH_ENV", ""); os.environ["HONGMIX_LAUNCH_ENV"] = (old + " HONGMIX_QC_CARDLOG=" + LOG).strip()
try:
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    assert tlib.launch(); api("CutDirect", input="Code1"); ok, st = q.card_runs(os.environ["HONGMIX_QC_CARD"].partition("|")[2]); assert ok, st
    time.sleep(5 + float(K.get("sec", 60)))
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    for k in ("inputFrameSync", "inputFrameSyncCapture", "liveLipSyncCapture"): subprocess.run(["defaults", "delete", tlib.BUNDLE, k], capture_output=True)
L = [x.split(",") for x in open(LOG) if x.count(",") == 4]; t0 = float(L[0][2]) + 5; I = [(float(a), float(b), int(c)) for w, n, a, b, c in L if w == "in" and float(a) > t0]; P = {}
for w, n, a, b, c in L:
    if w == "pick" and float(a) > t0: P.setdefault(int(n), (float(a), float(b)))
P = [P[k] for k in sorted(P)]; shutil.copy(LOG, os.path.join(OUT, LABEL + ".csv")); num = {round(a, 5): c for a, _, c in I}
def count(z):
    r = collections.Counter()
    for a, b in zip(z, z[1:]):
        d = (b - a) % N if a >= 0 and b >= 0 else None; r["unreadable" if d is None else "next" if d == 1 else "twice" if d == 0 else "left out"] += 1 if d is None or d < 2 or d > N // 2 else d - 1
    return dict(r)
gap = sorted((b[0] - a[0]) * 1000 for a, b in zip(I, I[1:])); stamp = sorted((b[1] - a[1]) * 1000 for a, b in zip(I, I[1:])); late = sorted((a - b) * 1000 for a, b, _ in I); pc = lambda z, f: round(z[min(len(z) - 1, int(len(z) * f))], 2)
pos = {round(a, 5): k for k, (a, _, _) in enumerate(I)}; w = [pos.get(round(b, 5)) for _, b in P]; st2 = collections.Counter("same" if b == a else "next" if b == a + 1 else "passed over" for a, b in zip(w, w[1:]) if a is not None and b is not None)
same = [x[0] - t0 for x, a, b in zip(P[1:], w, w[1:]) if a is not None and a == b]; beat = collections.Counter(int(x % 16.7 / 16.7 * 8) for x in same)
age = sorted((a - b) * 1000 for a, b in P if b); print("ROW", LABEL, {"seconds": round(I[-1][0] - I[0][0], 1), "in": len(I), "per_second": round(len(I) / (I[-1][0] - I[0][0]), 3), "1_numbers_in": count([c for *_, c in I]), "2_numbers_taken": count([num.get(round(b, 5), -1) for _, b in P]), "taken": dict(st2), "gap_in_ms": {f: pc(gap, f) for f in (0, .01, .5, .99, 1)}, "time_stamps_ms": {f: pc(stamp, f) for f in (0, .01, .5, .99, 1)}, "handed_over_after_stamp_ms": {f: pc(late, f) for f in (0, .5, .99, 1)}, "age_when_taken_ms": {f: pc(age, f) for f in (.01, .5, .99)}, "same_by_eighth_of_16.7s": [beat[k] for k in range(8)], "status": st.get("status")}, flush=True)
shutil.rmtree(D, ignore_errors=True)
