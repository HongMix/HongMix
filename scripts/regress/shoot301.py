"""3.0.1 manual / release shots at full screen size (2026-12-15 rule: never a small window — waveforms, meters
and text get clipped). Windows are sized with MainWindowSize (+ window id), shot by id (no focus change).
Crops for close-ups are made afterwards from these full-size images.
  python3 scripts/regress/shoot301.py OUTDIR [W H]   — needs dummy.py make and a running TEST build."""
import os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib, dummy
from tlib import api

S = sys.argv[1]
W, H = (sys.argv[2], sys.argv[3]) if len(sys.argv) > 3 else ("1728", "1040")


def win(*names):
    for w in tlib.windows():
        if w["name"] in names: return w["id"]
    return None


for lang in ("ko", "en"):
    api("SetLanguage", value=lang); time.sleep(1.5)
    api("MainWindowSize", value=f"{W},{H}"); time.sleep(1)
    # Help › Try a Demo Project… (fixed-size dialog: its own size is the full size)
    api("OpenWindow", value="demo"); time.sleep(2)
    i = win("체험 프로젝트", "Demo Project")
    if i: tlib.shot(i, f"{S}/demo-window-{lang}.png")
    api("CloseWindow", value="demo"); time.sleep(1)
    # Data Sources › Find Path… on a full-size Data Sources window
    api("OpenWindow", value="datasources"); time.sleep(1.5)
    api("MainWindowSize", value=f"{W},{H},datasources"); time.sleep(1)
    for f, tag, path in (("nested.json", "json", "data.games"), ("book.xlsx", "xlsx", "Scores")):
        n = "Scores " + tag.upper()
        api("DataSourceRemove", value=n); api("DataSourceAdd", value=f"{n},{dummy.D}/{f}")
        api("DataSourceSet", value=f"{n},path,{path}"); time.sleep(1.2)
        api("DataSourceFindPath", value=n); time.sleep(2.5)
        i = win("Data Sources")
        if i: tlib.shot(i, f"{S}/finder-{tag}-{lang}.png")
        api("DataSourceFindPath", value="close"); time.sleep(1)
        api("DataSourceRemove", value=n)
    api("CloseWindow", value="datasources"); time.sleep(1)
    # the main window, full size, with its live meters and waveforms
    i = win("HongMix")
    if i: tlib.shot(i, f"{S}/main-{lang}.png")
api("SetLanguage", value="ko")
print("shots in", S)
