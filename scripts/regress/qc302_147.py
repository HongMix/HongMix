#!/usr/bin/env python3
"""3.0.2 #147 (otiumvisuals) bottom-bar tool buttons, option (off by default). Hidden QC launch only, no window on
screen: the real BottomBar rendered offscreen (SnapshotView bottombar-<width>) and read by OCR.
  off (default)        → the bar as in 3.0.1
  on, all 7 pinned     → 2300 pt: names · 1600 pt: icons · 1280 pt (the minimum): one menu button;
                         every width: "⋯ Tools" still ends inside the bar
  Settings › General › Extra features has the switch (offscreen "general")
KO and EN. Usage: qc302_147.py <out dir>   (env OCR_BIN = the Vision OCR helper)"""
import os, re, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.argv, ARGS = [sys.argv[0], "lib"], sys.argv[1:]
import qc302_simple_delay as q
import tlib
from tlib import api

assert os.environ.get("HONGMIX_HIDDEN") == "1", "hidden launch only"
OUT = ARGS[0]
os.makedirs(OUT, exist_ok=True)
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
OCR = os.environ["OCR_BIN"]
ALL = "ptz,ccu,talentcue,videocue,titledesk,multilayouts,videocall"
NAMES = ["Talent Cue", "Video Cue", "H Title Desk", "MultiLayouts", "Remote Guests"]


def dw(key, typ, val): subprocess.run(["defaults", "write", B, key, "-" + typ, str(val)])


def ocr(path):
    out = []
    for l in subprocess.run([OCR, path], capture_output=True, text=True).stdout.splitlines():
        if "\t" in l:
            b, t = l.split("\t", 1); x, y, w, h = map(float, b.split(",")); out.append((x, y, w, h, t.strip()))
    return out


def norm(t):
    """OCR slips: case, 0/o, a dropped l ("MutiLayouts")"""
    return re.sub(r"[^a-z가-힣]", "", t.lower().replace("0", "o")).replace("ll", "l")


def has(txt, name):
    n = norm(name)
    return n in norm(txt) or n.replace("l", "", 1) in norm(txt)


def snap(name, path):
    if os.path.exists(path): os.remove(path)
    r = api("SnapshotView", value=f"{name},{path}")[1]
    for _ in range(40):
        if os.path.exists(path) and os.path.getsize(path) > 0: break
        time.sleep(0.25)
    time.sleep(0.3)
    return r


def px_width(p):
    return int(subprocess.run(["sips", "-g", "pixelWidth", p], capture_output=True, text=True).stdout.split()[-1])


for lang in ("ko", "en"):
    dw("appLanguage", "string", lang); dw("AppleLanguages", "array", lang)
    dw("remoteGuestsEnabled", "bool", "true"); dw("barTools", "string", ALL)
    for on in (False, True):
        dw("barToolsOn", "bool", "true" if on else "false")
        tlib.launch(); time.sleep(4)
        for w in ((2300, 1600, 1280) if on else (1600,)):
            p = os.path.join(OUT, f"bar-{'on' if on else 'off'}-{w}-{lang}.png")
            snap(f"bottombar-{w}", p)
            W = px_width(p) if os.path.exists(p) else 0
            words = ocr(p) if W else []
            txt = " ".join(x[4] for x in words)
            names = [n for n in NAMES if has(txt, n)]
            tl = [x for x in words if "tools" in norm(x[4]) or "tols" in norm(x[4]) or x[4].endswith("도구")]
            inside = bool(tl) and tl[-1][0] + tl[-1][2] <= W - 4
            where = f"⋯ Tools ends {tl[-1][0] + tl[-1][2]:.0f}/{W} px" if tl else "⋯ Tools not found"
            if not on:
                q.rec(f"T1 {lang} option off (default): no tool buttons", not names and inside, f"{where}; {txt[:120]}")
            elif w == 2300:
                q.rec(f"T2 {lang} on, 2300 pt: pinned tools with names", len(names) == len(NAMES) and inside, f"names {names}; {where}")
            elif w == 1600:
                q.rec(f"T3 {lang} on, 1600 pt: icons (names don't fit), nothing past the bar", not names and inside, f"names {names}; {where}")
            else:
                q.rec(f"T4 {lang} on, 1280 pt minimum: one menu button, nothing past the bar", not names and inside, f"names {names}; {where}")
        if on:
            sp = os.path.join(OUT, f"settings-general-{lang}.png")
            snap("general", sp)
            txt = " ".join(x[4] for x in ocr(sp)).replace(" ", "") if os.path.exists(sp) else ""
            want = ("사용한 도구를 아래 바에 표시" if lang == "ko" else "Show used tools on the bottom bar").replace(" ", "")
            q.rec(f"T5 {lang} Settings › General › Extra features has the switch", want in txt, "")
        tlib.quit_app(); time.sleep(2)
for k in ("barToolsOn", "barTools", "remoteGuestsEnabled"):
    subprocess.run(["defaults", "delete", B, k], capture_output=True)
dw("appLanguage", "string", "en"); dw("AppleLanguages", "array", "en")
q.rec("#147: no crash", not tlib.crashes(), tlib.crashes())
q.write_md(os.path.join(OUT, "결과.md"), "#147 아래 바 도구 버튼 (옵션)")
