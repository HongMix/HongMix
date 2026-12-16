#!/usr/bin/env python3
"""3.0.1 (254) close-up screenshots for GitHub (KO/EN): Settings › General red-close-button option, the title editor's
'While on air' hold choice. Full-size offscreen render, then cropped around the feature (OCR-anchored).
Run with the QC copy (qcenv). Usage: shoot301b.py <docs/screenshots/3.0.1 dir> <AE .htitle>"""
import os, sys, time, json, subprocess
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api

OUTD, AE = sys.argv[1], sys.argv[2]
TOOLS = "/private/tmp/claude-501/s/289255294981/scratchpad/tools"
TMP = os.path.join(tlib.T, "shots"); os.makedirs(TMP, exist_ok=True)

def wait(p, t=15):
    for _ in range(t * 10):
        if os.path.exists(p) and os.path.getsize(p) > 0: time.sleep(0.2); return True
        time.sleep(0.1)
    return False

def view(name, path):
    if os.path.exists(path): os.remove(path)
    api("SnapshotView", value=f"{name},{path}")
    return wait(path)

def crop(src, dst, text, above, below):
    r = subprocess.run([TOOLS + "/cropat", src, dst, text, str(above), str(below)], capture_output=True, text=True)
    print(os.path.basename(dst), r.stdout.strip())
    return r.returncode == 0

tlib.launch()
j = os.path.join(TMP, "ae.json")
api("TitleImportTest", value=AE, selectedName=j)
for _ in range(200):
    if os.path.exists(j): break
    time.sleep(0.1)
n = json.load(open(j)).get("input")
dump = os.path.join(TMP, "dump.json"); api("TitleDump", input=str(n), value=dump); wait(dump)
d = json.load(open(dump)); fields = d if isinstance(d, list) else d.get("fields", [])
vid = next((f["id"] for f in fields if f.get("kind") == "video"), None)
print("title", n, "video field", vid)
for lang in ("ko", "en"):
    api("SetLanguage", value=lang); time.sleep(1.5)
    g = os.path.join(TMP, f"general-{lang}.png")
    if view("general-tall", g):
        crop(g, os.path.join(OUTD, f"close-button-option-{lang}.png"), "빨간 닫기" if lang == "ko" else "Red close button", 90, 110)
    e = os.path.join(TMP, f"editor-{lang}.png")
    if vid and view(f"titleeditor:{n}:{vid}", e):
        crop(e, os.path.join(OUTD, f"titles-hold-{lang}.png"), "송출 중 머무를 때" if lang == "ko" else "While on air", 40, 190)
api("SetLanguage", value="ko")
tlib.quit_app()
