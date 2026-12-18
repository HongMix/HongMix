#!/usr/bin/env python3
"""3.0.2: the Replay window at its minimum size (1360 x 820) with a Simple Delay question box on screen, KO and EN.
Hidden launch, offscreen pictures (SnapshotView). The whole column must still fit: the top line (HONGMIX REPLAY) and
the clip list's header (CLIP BIN) inside the picture.
Usage: qc302_minfit.py <out dir> <cam1.mp4> <cam2.mp4>"""
import os, re, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.argv, ARGS = [sys.argv[0], "lib"], sys.argv[1:]
import qc302_simple_delay as q
import tlib
from tlib import api
assert os.environ.get("HONGMIX_HIDDEN") == "1", "hidden launch only"
OUT, C1, C2 = ARGS[:3]
os.makedirs(OUT, exist_ok=True)
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
OCR = os.environ["OCR_BIN"]


def dw(key, typ, val): subprocess.run(["defaults", "write", B, key, "-" + typ, str(val)])


def boxes(path):
    out = []
    for l in subprocess.run([OCR, path], capture_output=True, text=True).stdout.splitlines():
        if "\t" in l:
            b, t = l.split("\t", 1); out.append((*map(float, b.split(",")), t.strip()))
    return out


# the third: a 1 GB buffer, so the "buffer room is getting short" warning shows too
CASES = [("a-delay", [True, False], 0.0), ("both-delay", [True, True], 0.0), ("both-warn", [True, True], 1.0)]
for lang in ("ko", "en"):
    dw("appLanguage", "string", lang); dw("AppleLanguages", "array", lang)
    for case, modes, gb in CASES:
        d = os.path.join(tlib.T, "minfit")
        q.project(d, [C1, C2], 2, modes, [600, 600], os.path.join(d, "replay"), max_gb=gb)
        tlib.launch(); time.sleep(3)
        for k in (1, 2): api("LoopOn", input=f"Code{k}"); api("Play", input=f"Code{k}")
        api("ReplayStartRecording"); time.sleep(8)
        for c, on in zip("AB", modes):
            if on: api("ReplayDelaySet", channel=c, value="5")
        time.sleep(6)
        if gb: q.rec(f"F {lang} {case}: the buffer warning is on", bool(q.dstate().get("A", {}).get("warning")), str(q.dstate().get("A")))
        for pend in ("none", "change", "live", "toobig"):
            for c in "AB": api("TestReplayDelayPending", value=f"{c},{'clear' if pend == 'none' else pend}")
            time.sleep(0.5)
            for view in ("replaymin", "replaymonitormin"):
                p = os.path.join(OUT, f"{lang}-{case}-{view}-{pend}.png")
                if os.path.exists(p): os.remove(p)
                api("SnapshotView", value=f"{view},{p}", timeout=30)
                for _ in range(24):
                    if os.path.exists(p) and os.path.getsize(p) > 0: break
                    time.sleep(0.25)
                H = int(subprocess.run(["sips", "-g", "pixelHeight", p], capture_output=True, text=True).stdout.split()[-1])
                bs = boxes(p)
                top = [b for b in bs if "HONGMIX" in b[4].upper() and b[1] < H * 0.2]
                low = [b for b in bs if "CLIP BIN" in b[4].upper()]
                # inside = where the top line stands in a picture that fits (12 pt padding); a column that is too tall
                # is centred and pushes it up, cutting the header's timecode boxes (268: 40 -> 28 px)
                ok = bool(top) and top[0][1] >= 37 and bool(low) and low[0][1] + low[0][3] < H - 4
                cut = [b[4] for b in bs if re.search(r"\d\d:\d\d.*(…|\.\.)$", b[4])]       # a timecode ending in "…"
                ok = ok and not cut
                q.rec(f"F {lang} {case} {view} question={pend}: top line and clip list inside", ok,
                      f"HONGMIX REPLAY y {top[0][1]:.0f} · CLIP BIN y {low[0][1]:.0f} of {H} · cut timecodes {cut}" if top and low
                      else f"top {bool(top)} clip bin {bool(low)}")
        tlib.quit_app(); time.sleep(2)
dw("appLanguage", "string", "en"); dw("AppleLanguages", "array", "en")
subprocess.run(["defaults", "delete", B, "replayMonitorTab"], capture_output=True)
q.rec("no crash", not tlib.crashes(), tlib.crashes())
q.write_md(os.path.join(OUT, "결과.md"), "리플레이 최소 창 + 질문 상자")
