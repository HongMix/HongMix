#!/usr/bin/env python3
"""3.0.2 (#142) functional QC: the start window's one-time Turn On Features note, and Settings › "Open Turn On
Features after [New]" (off by default). The app runs hidden (HONGMIX_HIDDEN=1): no window shows on screen; windows
are checked with the TestWindowIDs hook. Run with the QC copy (own bundle id, HONGMIX_BUNDLE) and HONGMIX_FAKE_HOME.
Usage: qc302_142.py <results.md>"""
import os, sys, time, subprocess
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api

OUT = sys.argv[1]
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
rows = []

def rec(name, ok, detail=""):
    rows.append((name, ok, detail)); print(("PASS " if ok else "FAIL ") + name, detail)

def dw(k, t, v): subprocess.run(["defaults", "write", B, k, "-" + t, str(v)])
def dd(k): subprocess.run(["defaults", "delete", B, k], capture_output=True)
def dr(k):
    r = subprocess.run(["defaults", "read", B, k], capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else None

def ids():
    return api("TestWindowIDs")[1]

def features_open():
    return any(x.lstrip("+-").startswith("features") for x in ids().split(";", 1)[-1].split(",") if x)

def relaunch(option):
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    if option: dw("openFeaturesAfterNew", "bool", "true")
    else: dd("openFeaturesAfterNew")
    tlib.launch()
    time.sleep(1)

def new(answer=None):
    s = api("TestMenu", value="File/New Project…")
    time.sleep(1.0)
    if answer:
        s = api("NonModalPress", value="newProject," + answer)
    time.sleep(2.0)       # the window opens on the next main-queue turn
    return s

def add_input():
    api("AddInput", value="Title|Logo"); time.sleep(1)

dw("appLanguage", "string", "en"); dw("AppleLanguages", "array", "en")
for k in ("featuresHintShown", "recentProjects", "recentProjectsPinned", "openFeaturesAfterNew"): dd(k)

# --- A. one-time note
relaunch(False)
rec("A1 not shown before first look", dr("featuresHintShown") is None)
shot = os.path.join(tlib.T, "hint1.png"); api("SnapshotView", value=f"startup,{shot}"); time.sleep(3)
rec("A2 remembered once shown", dr("featuresHintShown") == "1", "featuresHintShown=" + str(dr("featuresHintShown")))
tlib.quit_app(); time.sleep(2)
dd("featuresHintShown"); dw("recentProjects", "string", "/tmp/old-show.bmix")
tlib.launch(); time.sleep(1)
api("SnapshotView", value=f"startup,{os.path.join(tlib.T, 'hint-existing.png')}"); time.sleep(3)
rec("A3 existing user: key set without a note", dr("featuresHintShown") == "1")
dd("recentProjects")

# --- B. option off (default)
relaunch(False)
rec("B0 option off by default", dr("openFeaturesAfterNew") is None)
new()
rec("B1 off + [New] (empty project): no window", not features_open(), ids())
add_input(); new("2")
rec("B2 off + [New] → New Without Saving: no window", not features_open(), ids())

# --- C. option on
relaunch(True)
add_input(); new("3")
rec("C1 on + [New] → Cancel: no window", not features_open(), ids())
new("2")
rec("C2 on + [New] → New Without Saving: window opens", features_open(), ids())
# note: the [New] question (3.0.1, non-modal with focus) brings the app forward, so C1/C2 show the test copy
# on screen for a moment; the no-question paths (B1, C4, D1) stay hidden
relaunch(True)
new()
rec("C4 on + [New] on an empty project (no question): window opens", features_open(), ids())

# --- D. a project from the API (not [New]) never opens it
relaunch(True)
p = os.path.join(tlib.T, "qc142.bmix")
add_input(); api("TestSaveProject", value=p); time.sleep(1)
s = api("TestOpenProject", value=p); time.sleep(1)
api("NonModalPress", value="replaceGuard,1"); time.sleep(2)
rec("D1 on + project opened from the API: no window", not features_open(), s[1] + " · " + ids())
tlib.quit_app(); time.sleep(2)
dd("openFeaturesAfterNew")

with open(OUT, "w") as f:
    f.write("| # | 확인 / Check | 결과 | 세부 |\n|---|---|---|---|\n")
    for n, ok, d in rows:
        f.write(f"| {n.split()[0]} | {' '.join(n.split()[1:])} | {'✅' if ok else '❌'} | {d[:120]} |\n")
print("done", sum(1 for r in rows if r[1]), "/", len(rows))
