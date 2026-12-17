#!/usr/bin/env python3
"""3.0.2 (#142) close-ups, KO and EN: the start window's one-time Turn On Features note (first launch) and the start
window without it, Settings › General › Extra Features with the new "Open Turn On Features after [New]" option.
Offscreen renders (SnapshotView). Run with the QC copy (own bundle id, HONGMIX_BUNDLE) and HONGMIX_FAKE_HOME.
Usage: shoot302_142.py <out dir>"""
import os, sys, time, subprocess
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api

OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"

def wait(p, t=15):
    for _ in range(t * 10):
        if os.path.exists(p) and os.path.getsize(p) > 0: time.sleep(0.2); return True
        time.sleep(0.1)
    return False

def view(name, path):
    if os.path.exists(path): os.remove(path)
    for _ in range(2):      # once more if the app was still busy right after launch
        api("SnapshotView", value=f"{name},{path}")
        ok = wait(path)
        if ok: break; print(os.path.basename(path), "ok" if ok else "MISSING"); return ok

def dw(key, typ, val): subprocess.run(["defaults", "write", B, key, "-" + typ, str(val)])

for lang in ("ko", "en"):
    for k in ("featuresHintShown", "recentProjects", "recentProjectsPinned", "openFeaturesAfterNew"):
        subprocess.run(["defaults", "delete", B, k], capture_output=True)
    dw("appLanguage", "string", lang); dw("AppleLanguages", "array", lang)
    tlib.launch()
    view("startup", f"{OUT}/01-start-hint-{lang}.png")          # first launch: note + highlighted button
    view("startup", f"{OUT}/02-start-after-{lang}.png")         # shown once: the next render has no note
    view("general", f"{OUT}/03-settings-off-{lang}.png")
    tlib.quit_app(); time.sleep(2)
    dw("openFeaturesAfterNew", "bool", "true")
    tlib.launch()
    view("general", f"{OUT}/04-settings-on-{lang}.png")
    tlib.quit_app(); time.sleep(2)
    subprocess.run(["defaults", "delete", B, "openFeaturesAfterNew"], capture_output=True)
