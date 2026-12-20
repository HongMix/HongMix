#!/usr/bin/env python3
"""3.0.2 (284-32): does the capture card's picture look the same in two builds? Hidden QC copy; the one card named in HONGMIX_QC_CARD is on Program and recorded.
  qc302_cardcolor.py <out-dir> record <label> [sec=25]      (the build = HONGMIX_APP; the card gets the numbered clip)
  qc302_cardcolor.py <out-dir> compare <label1> <label2>    pictures with the same number, side by side: Y, Cb, Cr as 96 x 54 block means (8 bit)"""
import glob, json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.environ.get("REGRESS", os.path.dirname(os.path.abspath(__file__))))
OUT, WHAT, *A = sys.argv[1:]; K = dict(x.split("=", 1) for x in A if "=" in x); L = [x for x in A if "=" not in x]; sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
F = lambda n: os.path.join(OUT, f"cardcolor-{n}.mp4"); os.makedirs(OUT, exist_ok=True)
if WHAT == "record":
    D = os.path.join(tlib.T, "cardcolor"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); q.setlang(); q.project(D, [os.environ["CLIP"]] * 4, 4, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5, program_replay=False)
    S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = "1080p5994"; p["programIndex"] = 0; c = q.card(q.U[0], "Card"); assert c, "the card is not there"
    p["inputs"] = [c]; p["replay"]["cameraIDs"] = ["", "", "", ""]; o = dict(p["outputs"][0], name="P", recordFolder=D, recordContainer="mp4", videoCodec="h264", videoKbps=40000); o.pop("source", None); p["outputs"] = [o]; json.dump(p, open(S, "w"))
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    try:
        assert tlib.launch(), "launch failed"
        time.sleep(6); pid = tlib.pid()[0]; cpu = lambda: sum(float(x) * 60 ** k for k, x in enumerate(reversed(subprocess.run(["ps", "-o", "time=", "-p", str(pid)], capture_output=True, text=True).stdout.strip().split(":"))))
        api("StartRecording"); a, t = cpu(), time.time(); time.sleep(float(K.get("sec", 25))); b, u = cpu(), time.time(); api("StopRecording"); time.sleep(3); x = q.card_runs(os.environ["HONGMIX_QC_CARD"].partition("|")[2], .1)[1]
        print("RECORDED", L[0], "CPU %.1f %%" % ((b - a) / (u - t) * 100), {k: x.get(k) for k in ("w", "h", "measuredFps", "maxGapMs", "late", "sourceDropped", "programReuseTicks")}, flush=True)
    finally:
        if tlib.pid(): tlib.quit_app(); time.sleep(1)
    shutil.move(glob.glob(D + "/**/*.mp4", recursive=True)[0], F(L[0]))
else:      # <label> or a file; the second may be a long recording of the card: only the part with the first one's numbers is read
    P = lambda n: n if os.path.exists(n) else F(n); Z = 96 * 54; C = os.path.join(OUT, "cardcolor-part.mp4")
    def read(f):
        raw = subprocess.run([q.FF, "-v", "error", "-i", f, "-map", "0:v", "-fps_mode", "passthrough", "-vf", "scale=96:54:flags=area,format=yuv444p", "-f", "rawvideo", "-"], capture_output=True).stdout
        return {c: [raw[(k * 3 + j) * Z:(k * 3 + j + 1) * Z] for j in range(3)] for k, (_, c) in enumerate(lag.decode(f)) if (k + 1) * 3 * Z <= len(raw) and isinstance(c, int) and c >= 0}
    a = read(P(L[0])); g = lag.decode(P(L[1])); m = sorted(a)[len(a) // 2]; t = next((t - g[0][0] for t, c in g if c == m), None)
    if t is None: sys.exit("FAIL no picture is in both")
    subprocess.run([q.FF, "-v", "error", "-y", "-ss", str(max(0, t - 14)), "-t", "28", "-i", P(L[1]), "-map", "0:v", "-c", "copy", "-avoid_negative_ts", "make_zero", C], check=True); b = read(C); os.remove(C); same = sorted(set(a) & set(b)); r = []
    for j, n in enumerate(("Y", "Cb", "Cr")):
        f = [y - x for c in same[::max(1, len(same) // 80)] for x, y in zip(a[c][j], b[c][j])]; r.append(f"{n} mean {sum(f) / len(f):+.3f}, over 2 levels {sum(abs(v) > 2 for v in f) / len(f) * 100:.2f} %, most {max(map(abs, f))}")
    print("COMPARED", *L, "pictures in both:", len(same), "|", " | ".join(r))
