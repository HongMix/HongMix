#!/usr/bin/env python3
"""3.0.2 #150 (angeloruggieri) Virtual PTZ on the PTZ Control surface. Hidden QC launch only, offscreen shots.
  V1 a project written by 3.0.1 (258) with a Virtual PTZ input loads; Speed / Smooth take the defaults (0.6, 0.3 s)
  V2 defaults move it like 3.0.1: the surface (default Speed / Smooth) vs 3.0.1's engine joystick — same distance
  V3 Speed knob: 1.0 ≈ 1.67×, 0.3 ≈ 0.5× the default distance
  V4 Smooth knob: 0 s starts and stops at once; 1 s eases in (slow start) and out (glides on after release)
  V5 zoom fader: a full push at the default = 3.0.1's zoom buttons
  V6 VirtualPTZJoystickSpeed / VirtualPTZSmooth are saved with the input (project round trip); VirtualPTZSpeed
     (follow) unchanged
  V7 Program render time while the box moves (10 s of moves)
  V8 KO / EN: the panel at 1000 and 680 pt (offscreen) — Speed, Smooth, Home, presets 1–8, no Focus, nothing clipped
Usage: qc302_150.py <out dir> <cam1.mp4> <cam2.mp4> <3.0.1 app>   (env OCR_BIN)"""
import json, os, re, subprocess, sys, threading, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.argv, ARGS = [sys.argv[0], "lib"], sys.argv[1:]
import qc302_simple_delay as q
import tlib
import hongmix_stress as hs
from tlib import api

assert os.environ.get("HONGMIX_HIDDEN") == "1", "hidden launch only"
OUT, C1, C2, OLD = ARGS[:4]
os.makedirs(OUT, exist_ok=True)
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
OCR = os.environ["OCR_BIN"]
NEW = tlib.APP
SESSION = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix")
import atexit
atexit.register(lambda: tlib.ours_only() and tlib.quit_app())


def dw(key, typ, val): subprocess.run(["defaults", "write", B, key, "-" + typ, str(val)])


def box():
    time.sleep(0.06)
    r = api("TestVPTZBox")[1] or ""
    try: return [float(x) for x in r.split(",")]
    except ValueError: return None


def setbox(x, y, w):
    api("VirtualPTZSetBox", input="Wide", value=f"{x},{y},{w}"); time.sleep(0.4)


def drive(x, y, z, secs, raw=False, after=0.8):
    """Hold the stick for secs (the surface: one call; raw: kept alive every 0.2 s as 3.0.1's surface did),
    release, wait `after`; return (box at release, box after)."""
    pre = "raw:" if raw else ""
    t0 = time.time()
    api("TestVPTZDrive", value=f"{pre}{x},{y},{z}")
    while time.time() - t0 < secs:
        time.sleep(0.2)
        if raw: api("TestVPTZDrive", value=f"{pre}{x},{y},{z}")
    at = box()
    api("TestVPTZDrive", value=f"{pre}0,0,0")
    time.sleep(after)
    return at, box()


def vptz_cfg():
    p = json.load(open(SESSION))
    for i in p.get("inputs", []):
        if i.get("vptz") is not None: return i["vptz"], i.get("name")
    return None, None


# --- V1: 3.0.1 writes the project
d = os.path.join(tlib.T, "q150")
q.project(d, [C1, C2], 2, [False, False], [0, 0], os.path.join(d, "replay"), program_replay=False)
tlib.APP, tlib.EXE = OLD, OLD + "/Contents/MacOS/HongMix"
tlib.launch(); time.sleep(4)
r = api("VirtualPTZCreate", input="Code1", value="Wide,start=center")
time.sleep(2)
tlib.quit_app(); time.sleep(3)
cfg, name = vptz_cfg()
q.rec("V1a 3.0.1 (258) saved a project with a Virtual PTZ input", cfg is not None and "driveSpeed" not in cfg, f"{r}; input {name}; keys {sorted(cfg) if cfg else None}")
tlib.APP, tlib.EXE = NEW, NEW + "/Contents/MacOS/HongMix"
tlib.launch(); time.sleep(4)
st = tlib.state()
q.rec("V1b 3.0.2 opens it: the Virtual PTZ input is there", "Wide" in st, "")
api("CutDirect", input="Wide"); api("VirtualPTZSelect", input="Wide"); time.sleep(1)
b0 = box()
q.rec("V1c it is driven from the surface (TestVPTZDrive)", b0 is not None, str(b0))

# --- V2: defaults = 3.0.1 (steady speed while held, past the ease: box widths of the source per second)
W = 0.4
def rate(raw=False, span=0.6):
    setbox(0.0, 0.3, W)                     # left edge: room to move right
    pre = "raw:" if raw else ""
    api("TestVPTZDrive", value=f"{pre}1,0,0")
    t_end = time.time() + 0.5
    while time.time() < t_end:
        time.sleep(0.15)
        if raw: api("TestVPTZDrive", value=f"{pre}1,0,0")
    t1 = time.time(); b1 = box()
    t_end = time.time() + span              # V3 at Speed 1.0 uses 0.3 s: 0.6 s reached the right edge (cx 1 − W/2)
    while time.time() < t_end:
        time.sleep(0.15)
        if raw: api("TestVPTZDrive", value=f"{pre}1,0,0")
    t2 = time.time(); b2 = box()
    api("TestVPTZDrive", value=f"{pre}0,0,0"); time.sleep(0.5)
    LAST[:] = [round(b1[0], 3), round(b2[0], 3)]     # centre x at both reads (edge check: max 1 − W/2)
    return (b2[0] - b1[0]) / (t2 - t1)
LAST = []
raw_r, drv_r = rate(True), rate()
q.rec("V2 default Speed / Smooth: same speed as 3.0.1's joystick (±15 %)", raw_r > 0.05 and abs(drv_r / raw_r - 1) <= 0.15,
      f"3.0.1 {raw_r:.3f} · surface {drv_r:.3f} source widths / s")

# --- V3: Speed
res = {}
for sp in (1.0, 0.3):
    api("VirtualPTZJoystickSpeed", input="Wide", value=str(sp)); time.sleep(0.2)
    res[sp] = rate(span=0.3) / drv_r
    res[f"x{sp}"] = list(LAST)
api("VirtualPTZJoystickSpeed", input="Wide", value="0.6")
q.rec("V3 Speed knob: 1.0 ≈ 1.67×, 0.3 ≈ 0.5× the default (±15 %)", abs(res[1.0] / 1.667 - 1) < 0.15 and abs(res[0.3] / 0.5 - 1) < 0.15,
      f"1.0 → {res[1.0]:.2f}× (cx {res['x1.0']}), 0.3 → {res[0.3]:.2f}× (cx {res['x0.3']}); edge {1 - W / 2:.2f}")

# --- V4: Smooth
out = {}
for sm in (0.0, 1.0):
    api("VirtualPTZSmooth", input="Wide", value=str(sm)); time.sleep(0.2)
    setbox(0.5 - W / 2, 0.3, W); s = box()
    api("TestVPTZDrive", value="1,0,0"); time.sleep(0.3)
    early = box()[0] - s[0]
    time.sleep(0.4)
    at = box()[0]
    api("TestVPTZDrive", value="0,0,0"); time.sleep(1.4)
    glide = box()[0] - at
    out[sm] = (early, glide)
api("VirtualPTZSmooth", input="Wide", value="0.3")
q.rec("V4 Smooth: 0 s starts / stops at once, 1 s eases in and glides on after release",
      out[1.0][0] < 0.5 * out[0.0][0] and out[0.0][1] < 0.01 and out[1.0][1] > 0.02,
      f"first 0.3 s: {out[0.0][0]:.3f} (0 s) vs {out[1.0][0]:.3f} (1 s) · after release: {out[0.0][1]:.3f} vs {out[1.0][1]:.3f}")

# --- V5: zoom
setbox(0.3, 0.3, W); s = box()
_, e_raw = drive(0, 0, 0.6, 0.5, raw=True)
setbox(0.3, 0.3, W); s2 = box()
_, e_drv = drive(0, 0, 1, 0.5)
zr, zd = e_raw[2] / s[2], e_drv[2] / s2[2]
q.rec("V5 zoom fader full push (default) = 3.0.1's zoom button", abs(zr - zd) < 0.04 and zr < 0.95, f"width × {zr:.3f} (3.0.1) vs × {zd:.3f} (surface)")

# --- V7: render time while moving
samples, stop = [], threading.Event()
def sampler():
    while not stop.wait(0.5):
        try:
            rr = hs.state()["render"]; samples.append((float(rr.get("maxMs", 0)), int(rr.get("dropped", 0))))
        except Exception: pass
th = threading.Thread(target=sampler, daemon=True); th.start()
t0 = time.time(); k = 0
while time.time() - t0 < 10:
    x = [1, -1][k % 2]; k += 1
    setbox(0.3, 0.3, W)
    drive(x, 0.5, 0.5, 0.8, after=0.2)
stop.set(); th.join()
mx = max((s[0] for s in samples), default=0)
drops = (samples[-1][1] - samples[0][1]) if len(samples) > 1 else -1
q.rec("V7 Program render while the box moves: max ≤ 33 ms, no dropped frames", mx <= 33 and drops == 0 and len(samples) > 10,
      f"render max {mx:.1f} ms, dropped {drops}, samples {len(samples)}")

# --- V6: saved with the input
api("VirtualPTZJoystickSpeed", input="Wide", value="0.8"); api("VirtualPTZSmooth", input="Wide", value="1.2"); api("VirtualPTZSpeed", input="Wide", value="0.25")
time.sleep(0.5)
tlib.quit_app(); time.sleep(3)
cfg, _ = vptz_cfg()
q.rec("V6a saved: driveSpeed 0.8, driveSmooth 1.2; follow speed separate (0.25)",
      cfg and abs(cfg.get("driveSpeed", 0) - 0.8) < 1e-6 and abs(cfg.get("driveSmooth", 0) - 1.2) < 1e-6
      and abs(cfg.get("follow", {}).get("speed", 0) - 0.25) < 1e-6, str({k: cfg.get(k) for k in ("driveSpeed", "driveSmooth")}) if cfg else "")
tlib.launch(); time.sleep(4)
tlib.quit_app(); time.sleep(3)
cfg2, _ = vptz_cfg()
q.rec("V6b round trip: values the same after another open / save", cfg2 and cfg2.get("driveSpeed") == cfg.get("driveSpeed")
      and cfg2.get("driveSmooth") == cfg.get("driveSmooth"), "")


# --- V8: KO / EN fit offscreen
def ocr(path):
    out = []
    for l in subprocess.run([OCR, path], capture_output=True, text=True).stdout.splitlines():
        if "\t" in l:
            b_, t = l.split("\t", 1); x, y, w, h = map(float, b_.split(",")); out.append((x, y, w, h, t.strip()))
    return out

def ocr2x(path, W):
    """OCR of the right half (the control surface) scaled 2×."""
    H = int(subprocess.run(["sips", "-g", "pixelHeight", path], capture_output=True, text=True).stdout.split()[-1])
    c = path[:-4] + "-right2x.png"
    subprocess.run(["sips", "-c", str(H), str(W - W // 2), "--cropOffset", "0", str(W // 2), path, "--out", c], capture_output=True)
    subprocess.run(["sips", "-z", str(H * 2), str((W - W // 2) * 2), c], capture_output=True)
    r = ocr(c); os.remove(c); return r


for lang in ("ko", "en"):
    dw("appLanguage", "string", lang); dw("AppleLanguages", "array", lang)
    tlib.launch(); time.sleep(4)
    for w in (1000, 680):
        p = os.path.join(OUT, f"ptzvirtual-{w}-{lang}.png")
        if os.path.exists(p): os.remove(p)
        api("SnapshotView", value=f"ptzvirtual-{w},{p}")
        for _ in range(40):
            if os.path.exists(p) and os.path.getsize(p) > 0: break
            time.sleep(0.25)
        time.sleep(0.3)
        words = ocr(p) if os.path.exists(p) else []
        Wpx = int(subprocess.run(["sips", "-g", "pixelWidth", p], capture_output=True, text=True).stdout.split()[-1]) if words else 0
        txt = " ".join(x[4] for x in words)
        want = ["속도", "부드럽게", "홈", "줌"] if lang == "ko" else ["Speed", "Smooth", "Home", "Zoom"]
        focus = "포커스" if lang == "ko" else "Focus"
        right = max((x[0] + x[2] for x in words), default=0)
        flat = txt.lower().replace(" ", "")          # labels are drawn in capitals (SPEED); OCR spaces Hangul
        miss = [x for x in want if x.lower().replace(" ", "") not in flat]
        if miss and words:      # small Hangul labels: OCR the control column again at 2× (the labels are drawn whole)
            flat += " ".join(x[4] for x in ocr2x(p, Wpx)).lower().replace(" ", "")
            miss = [x for x in want if x.lower().replace(" ", "") not in flat]
        presets = all(str(n) in txt for n in range(1, 9))
        q.rec(f"V8 {lang} {w} pt: Speed / Smooth / Home / Zoom, presets 1–8, no Focus, nothing past the edge",
              not miss and presets and focus.lower() not in flat and right <= Wpx - 4,
              f"missing {miss}; rightmost {right:.0f}/{Wpx} px")
    tlib.quit_app(); time.sleep(2)
dw("appLanguage", "string", "en"); dw("AppleLanguages", "array", "en")
q.rec("#150: no crash", not tlib.crashes(), tlib.crashes())
q.write_md(os.path.join(OUT, "결과.md"), "#150 Virtual PTZ를 PTZ Control 조종판으로")
