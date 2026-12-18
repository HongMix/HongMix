#!/usr/bin/env python3
"""3.0.2 Simple Delay README shots with live pictures: the real Replay window, captured by window id
(screencapture -l: no activation, no focus change), KO and EN. Offscreen renders (shoot302_delay.py) cannot show the
Metal monitors, so these are the ones with pictures. The QC copy is launched in the background (open -g, not hidden:
a hidden app's windows are not on screen to capture), the window is sized, shot and the app quit right away.
Usage: shoot302_delay_win.py <out dir> <cam1.mp4> <cam2.mp4>"""
import os, sys, time, subprocess
if os.environ.get("HONGMIX_VISIBLE_OK") != "1":    # 3.0.2 (승훈): no test window on his screen without his OK
    sys.exit("This test needs visible windows: run only with 승훈's OK (HONGMIX_VISIBLE_OK=1)")
os.environ.pop("HONGMIX_HIDDEN", None)          # window-id capture needs the window on screen (still never activated)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.argv, ARGS = [sys.argv[0], "lib"], sys.argv[1:]
import qc302_simple_delay as q
import tlib
from tlib import api

OUT, C1, C2 = ARGS[0], ARGS[1], ARGS[2]
os.makedirs(OUT, exist_ok=True)
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
D = os.path.join(tlib.T, "sdelay-win")


def dw(key, typ, val): subprocess.run(["defaults", "write", B, key, "-" + typ, str(val)])


def replay_window():
    for _ in range(30):
        ws = [w for w in tlib.windows() if "eplay" in w["name"] or "리플레이" in w["name"]]
        if ws: return ws[0]["id"]
        time.sleep(0.3)
    return None


def run(lang, delay, monitor, file, size=(1640, 1100)):
    dw("appLanguage", "string", lang); dw("AppleLanguages", "array", lang)
    dw("replayMonitorTab", "bool", "true" if monitor else "false")
    q.project(D, [C1, C2], 2, delay, [600, 600], os.path.join(D, "replay"))
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    tlib.launch(); time.sleep(3)
    for k in range(2):
        n = f"Code{k + 1}"
        api("LoopOn", input=n); api("AutoPauseOff", input=n); api("Play", input=n)
    api("ReplayStartRecording"); time.sleep(3)
    if delay[0]: api("ReplayDelaySet", channel="A", value="5")
    if delay[1]: api("ReplayDelaySet", channel="B", value="8")
    api("OpenWindow", value="replay"); time.sleep(2)
    api("MainWindowSize", value=f"{size[0]},{size[1]},replay"); time.sleep(12)    # delays reached, pictures running
    wid = replay_window()
    path = f"{OUT}/{file}-{lang}.png"
    ok = wid is not None and tlib.shot(wid, path)
    print(os.path.basename(path), "ok" if ok else "MISSING", wid)
    api("ReplayStopRecording"); time.sleep(1)
    tlib.quit_app(); time.sleep(2)


for lang in ("ko", "en"):
    run(lang, [True, False], False, "w1-decks-a-delay")
    run(lang, [True, True], False, "w2-decks-both-delay")
    run(lang, [False, True], False, "w3-decks-a-replay-b-delay")
    run(lang, [True, True], True, "w4-monitor-both")
    run(lang, [True, False], False, "w5-decks-a-delay-min", size=(1440, 860))
subprocess.run(["defaults", "delete", B, "replayMonitorTab"], capture_output=True)
