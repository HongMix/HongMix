#!/usr/bin/env python3
"""3.0.1 QC of titles in the real app, measured on the Program output (API Snapshot):
AE hold-play vs IN freeze (+ TAKE→OUT clip), PSD text colour pixel, GT ticker + group In/Out, PSD/AI/AE beside their sources.
Run with the QC copy + HONGMIX_FAKE_HOME (see qcenv). Usage: qc_titles301.py <evidence dir> <test files dir>"""
import os, sys, time, json, subprocess, hashlib, shutil
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api

EV, SRC = sys.argv[1], sys.argv[2]
OUT = os.path.join(tlib.T, "titles"); os.makedirs(OUT, exist_ok=True)
D = {k: os.path.join(EV, k) for k in ("AE", "텍스트색", "GT", "PSD-AI")}
for d in D.values(): os.makedirs(d, exist_ok=True)
PX = "/private/tmp/claude-501/s/289255294981/scratchpad/px"

def wait_file(p, t=10):
    for _ in range(int(t * 10)):
        if os.path.exists(p) and os.path.getsize(p) > 0: time.sleep(0.1); return True
        time.sleep(0.1)
    return False

def imp(path):
    out = os.path.join(OUT, os.path.basename(path) + ".json")
    if os.path.exists(out): os.remove(out)
    api("TitleImportTest", value=path, selectedName=out)
    for _ in range(300):
        if os.path.exists(out):
            try: return json.load(open(out))
            except Exception: pass
        time.sleep(0.1)
    return {}

def snap(name):
    p = os.path.join(OUT, name + ".png")
    if os.path.exists(p): os.remove(p)
    api("Snapshot", value=p)
    return p if wait_file(p) else None

def md5(p): return hashlib.md5(open(p, "rb").read()).hexdigest() if p else None

def gray(p):
    import numpy as np
    r = subprocess.run(["ffmpeg", "-v", "error", "-i", p, "-vf", "scale=480:270,format=gray", "-f", "rawvideo", "-"], capture_output=True)
    return np.frombuffer(r.stdout, dtype=np.uint8).astype(int)

def diff(a, b):
    """share of pixels that differ by more than 8 levels (480×270 grayscale)"""
    if not a or not b: return -1
    x, y = gray(a), gray(b)
    return float(((abs(x - y)) > 8).mean()) if len(x) == len(y) and len(x) else -1

def strip(paths, out, h=360):
    paths = [p for p in paths if p]
    ins = sum([["-i", p] for p in paths], [])
    f = "".join(f"[{i}]scale=-1:{h},pad=iw+12:ih:0:0:color=0x222222[v{i}];" for i in range(len(paths)))
    f += "".join(f"[v{i}]" for i in range(len(paths))) + f"hstack=inputs={len(paths)}"
    subprocess.run(["ffmpeg", "-v", "error", "-y"] + ins + ["-filter_complex", f, out])
    return os.path.exists(out)

tlib.launch(); api("SetLanguage", value="ko"); time.sleep(1)

# ---------- 1. AE hold: play IN→OUT (default for new imports) vs freeze on IN ----------
ae = imp(os.path.join(SRC, "HM Complex AE.htitle")); n = ae.get("input")
tlib.rec("AE", "import .htitle", bool(n), f"input {n}")
res = {}
for mode in ("1", "0"):
    api("TitleHoldPlay", input=str(n), value=mode); time.sleep(0.5)
    api("OverlayInput1In", input=str(n)); t0 = time.time(); shots = {}
    for t in (0.6, 2.0, 3.0, 5.5, 8.0):
        time.sleep(max(0, t0 + t - time.time())); shots[t] = snap(f"ae-{mode}-{t}")
    api("OverlayInput1Out"); time.sleep(0.5); shots["out"] = snap(f"ae-{mode}-out"); time.sleep(2)
    res[mode] = shots
play, freeze = res["1"], res["0"]
tlib.rec("AE hold", "play mode: moves between IN and OUT", diff(play[2.0], play[3.0]) > 0.002, f"diff 2.0↔3.0 s {diff(play[2.0], play[3.0]):.3%}")
tlib.rec("AE hold", "play mode: longer stay stops just before OUT (5.5 s = 8.0 s)", diff(play[5.5], play[8.0]) < 0.0005, f"diff {diff(play[5.5], play[8.0]):.3%}")
tlib.rec("AE hold", "freeze mode: stays on the IN frame (2.0 = 3.0 = 8.0 s)", diff(freeze[2.0], freeze[3.0]) < 0.0005 and diff(freeze[3.0], freeze[8.0]) < 0.0005,
         f"diff {diff(freeze[2.0], freeze[3.0]):.3%} / {diff(freeze[3.0], freeze[8.0]):.3%}")
tlib.rec("AE hold", "the two modes differ while on air", diff(play[3.0], freeze[3.0]) > 0.002, f"{diff(play[3.0], freeze[3.0]):.3%}")
strip([play[0.6], play[2.0], play[3.0], play[8.0], play["out"]], os.path.join(D["AE"], "10-hold-play-strip.png"))
strip([freeze[0.6], freeze[2.0], freeze[3.0], freeze[8.0], freeze["out"]], os.path.join(D["AE"], "11-hold-freeze-strip.png"))
# TAKE → OUT clip (Program snapshots, 8 fps)
api("TitleHoldPlay", input=str(n), value="1"); fr = os.path.join(OUT, "clip"); shutil.rmtree(fr, ignore_errors=True); os.makedirs(fr)
api("OverlayInput1In", input=str(n)); t0 = time.time(); k = 0
while time.time() - t0 < 9.5:
    if abs(time.time() - t0 - 6.5) < 0.07: api("OverlayInput1Out")
    p = os.path.join(fr, f"{k:04d}.png"); api("Snapshot", value=p); wait_file(p, 2); k += 1
    time.sleep(max(0, t0 + k / 8 - time.time()))
subprocess.run(["ffmpeg", "-v", "error", "-y", "-framerate", "8", "-i", os.path.join(fr, "%04d.png"), "-vf", "scale=1280:-2",
                "-pix_fmt", "yuv420p", os.path.join(D["AE"], "12-take-out-hold-play.mp4")])
tlib.rec("AE hold", "TAKE→OUT clip recorded", os.path.exists(os.path.join(D["AE"], "12-take-out-hold-play.mp4")), f"{k} frames")
api("RemoveInput", input=str(n)); time.sleep(1)

# ---------- 2. PSD: text colour on Program + beside the source ----------
psd = imp(os.path.join(SRC, "HM Complex Lower Third.psd")); n = psd.get("input")
api("OverlayInput1In", input=str(n)); time.sleep(2.5)
pg = snap("psd-program")
api("OverlayInput1Out"); time.sleep(1.5)
src_png = os.path.join(OUT, "psd-source.png")
subprocess.run(["sips", "-s", "format", "png", os.path.join(SRC, "HM Complex Lower Third.psd"), "--out", src_png], capture_output=True)
if pg: shutil.copy(pg, os.path.join(D["PSD-AI"], "10-psd-program-real-app.png"))
if pg and os.path.exists(src_png):
    strip([src_png, pg], os.path.join(D["PSD-AI"], "11-psd-source-vs-program.png"), 540)
    print("psd diff vs source:", f"{diff(src_png, pg):.2%}")
yellow = subprocess.run([PX, pg, "0", "0", "1", "1", "FDE68A"], capture_output=True, text=True).stdout if pg else ""
print("px:", yellow.strip()[:300])
api("RemoveInput", input=str(n)); time.sleep(1)

# ---------- 3. AI beside the source ----------
ai = imp(os.path.join(SRC, "HM Complex.ai")); n = ai.get("input")
api("OverlayInput1In", input=str(n)); time.sleep(2.5); pa = snap("ai-program"); api("OverlayInput1Out"); time.sleep(1.5)
ai_src = os.path.join(OUT, "ai-source.png")
subprocess.run(["sips", "-s", "format", "png", "-Z", "1920", os.path.join(SRC, "HM Complex.ai"), "--out", ai_src], capture_output=True)
if pa and os.path.exists(ai_src): strip([ai_src, pa], os.path.join(D["PSD-AI"], "12-ai-source-vs-program.png"), 540)
tlib.rec("AI", "on air", bool(pa), "")
api("RemoveInput", input=str(n)); time.sleep(1)

# ---------- 4. GT: group In/Out + ticker ----------
gt = imp(os.path.join(SRC, "Match Day.gtzip")); n = gt.get("input")
tlib.rec("GT", "import Match Day.gtzip", bool(n), f"notes {len(gt.get('notes', []))}")
api("OverlayInput1In", input=str(n)); t0 = time.time(); g = {}
for t in (0.15, 0.4, 1.5, 3.0, 6.0):
    time.sleep(max(0, t0 + t - time.time())); g[t] = snap(f"gt-{t}")
api("OverlayInput1Out"); time.sleep(0.25); g["out"] = snap("gt-out"); time.sleep(2)
tlib.rec("GT", "group In animates (0.15 s ≠ 1.5 s)", diff(g[0.15], g[1.5]) > 0.002, f"{diff(g[0.15], g[1.5]):.2%}")
tlib.rec("GT", "ticker moves (3.0 s ≠ 6.0 s)", diff(g[3.0], g[6.0]) > 0.0005, f"{diff(g[3.0], g[6.0]):.3%}")
tlib.rec("GT", "group Out animates", diff(g["out"], g[6.0]) > 0.002, f"{diff(g['out'], g[6.0]):.2%}")
strip([g[0.15], g[0.4], g[1.5], g[3.0], g[6.0], g["out"]], os.path.join(D["GT"], "10-match-day-in-ticker-out.png"))
if g[6.0]: shutil.copy(g[6.0], os.path.join(D["GT"], "11-match-day-on-air-6s.png"))
api("RemoveInput", input=str(n))
print("crash-free:", tlib.alive())
tlib.quit_app()
