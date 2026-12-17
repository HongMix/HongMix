#!/usr/bin/env python3
"""3.0.2 Simple Delay close-ups, KO and EN (offscreen SnapshotView renders, hidden QC copy, fake home).
States: both decks Replay (delay unused); A Simple Delay on Program with recording on (decks, Monitor tab, and the
window's minimum size); A's confirmations (change on air, LIVE on air, too big for the buffer); Simple Delay with
Replay recording off; Replay settings with "Simple Delay max".
Usage: shoot302_delay.py <out dir> <cam1.mp4> <cam2.mp4>"""
import os, sys, time, subprocess
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.argv, ARGS = [sys.argv[0], "lib"], sys.argv[1:]
import qc302_simple_delay as q
import tlib
from tlib import api

OUT, C1, C2 = ARGS[0], ARGS[1], ARGS[2]
os.makedirs(OUT, exist_ok=True)
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
D = os.path.join(tlib.T, "sdelay-shots")


def wait(p, t=15):
    for _ in range(t * 10):
        if os.path.exists(p) and os.path.getsize(p) > 0:
            time.sleep(0.2); return True
        time.sleep(0.1)
    return False


def view(name, path):
    if os.path.exists(path): os.remove(path)
    ok = False
    for _ in range(2):
        api("SnapshotView", value=f"{name},{path}")
        ok = wait(path)
        if ok: break
    print(os.path.basename(path), "ok" if ok else "MISSING")


def dw(key, typ, val): subprocess.run(["defaults", "write", B, key, "-" + typ, str(val)])


def run(lang, delay, rec_on, shots):
    dw("appLanguage", "string", lang); dw("AppleLanguages", "array", lang)
    q.project(D, [C1, C2], 2, delay, [600, 600], os.path.join(D, "replay"))
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    tlib.launch(); time.sleep(3)
    for k in range(2):
        n = f"Code{k + 1}"
        api("LoopOn", input=n); api("AutoPauseOff", input=n); api("Play", input=n)
    if rec_on:
        api("ReplayStartRecording"); time.sleep(4)
        if delay[0]: api("ReplayDelaySet", channel="A", value="5")
        if delay[1]: api("ReplayDelaySet", channel="B", value="8")
        if any(delay): time.sleep(10)
    for name, file, pending in shots:
        if pending: api("TestReplayDelayPending", value=pending); time.sleep(0.5)
        view(name, f"{OUT}/{file}-{lang}.png")
        if pending: api("TestReplayDelayPending", value="A,clear")
    if rec_on: api("ReplayStopRecording"); time.sleep(2)
    tlib.quit_app(); time.sleep(2)


for lang in ("ko", "en"):
    run(lang, [False, False], True, [("replaydecks", "01-replay-only", None)])
    run(lang, [True, False], True, [("replaydecks", "02-delay-decks", None), ("replaymonitor", "03-delay-monitor", None),
                                    ("replaymin", "04-delay-min", None), ("replaymonitormin", "05-monitor-min", None),
                                    ("replaydecks", "06-pending-change", "A,change"),
                                    ("replaydecks", "07-pending-live", "A,live"),
                                    ("replaydecks", "08-pending-toobig", "A,toobig"),
                                    ("replaysettings", "09-settings-max", None)])
    run(lang, [True, True], True, [("replaymonitor", "10-monitor-both", None), ("replaydecks", "12-decks-both-delay", None)])
    run(lang, [False, True], True, [("replaydecks", "13-decks-a-replay-b-delay", None)])
    run(lang, [True, False], False, [("replaydecks", "11-recording-off", None)])
subprocess.run(["defaults", "delete", B, "replayMonitorTab"], capture_output=True)
