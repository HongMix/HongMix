#!/usr/bin/env python3
"""3.0.1 QC: PR #141 top-bar update badge in a QC copy whose version is lowered (2.9.0) and whose cached
"latest" is 3.0.1, with outside connections off (no request). On/off, KO/EN, hidden while recording.
Usage: qc_badge301.py <evidence folder>"""
import os, sys, time, subprocess
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api, rec
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
B = tlib.BUNDLE; TOOLS = "/private/tmp/claude-501/s/289255294981/scratchpad/tools"; A = "Update badge (#141)"
def dw(k, t, v): subprocess.run(["defaults", "write", B, k, "-" + t, str(v)])
def main_shot(path):
    time.sleep(1.5)
    if os.path.exists(path): os.remove(path)
    print("snap", api("SnapshotWindow", value=path), flush=True)
    for _ in range(50):
        if os.path.exists(path) and os.path.getsize(path) > 0: time.sleep(0.2); return True
        time.sleep(0.1)
    print("no snapshot", path, flush=True); return False
def found(src, dst, text):
    return subprocess.run([TOOLS + "/cropat", src, dst, text, "40", "40"], capture_output=True).returncode == 0
dw("startupCheckShow", "bool", "false"); dw("startupCheckInternet", "bool", "false"); dw("updateCheckEnabled", "bool", "true")
dw("updateCheckLatest", "string", "3.0.1"); dw("updateCheckURL", "string", "https://github.com/HongMix/HongMix/releases/latest")
dw("updateCheckLastOK", "bool", "true"); dw("updateCheckLastAttempt", "float", time.time())
subprocess.run(["defaults", "delete", B, "updateCheckDismissed"], capture_output=True)
T = os.path.join(tlib.T, "badge"); os.makedirs(T, exist_ok=True)
for on in (False, True):
    dw("updateBadgeInTopBar", "bool", "true" if on else "false")
    print("launch", tlib.launch(), flush=True); time.sleep(3)
    for lg, txt in (("ko", "업데이트 있음"), ("en", "Update available")):
        api("SetLanguage", value=lg); time.sleep(1.5)
        p = os.path.join(T, f"main-{'on' if on else 'off'}-{lg}.png"); main_shot(p)
        dst = os.path.join(OUT, f"0{2 if on else 1}-badge-{'on' if on else 'off'}-{lg}.png")
        f = found(p, dst, txt)
        if not on:
            found(p, dst, "HongMix") or subprocess.run(["cp", p, dst])
        rec(A, f"option {'on' if on else 'off'} ({lg}): badge {'shown' if on else 'hidden'}", f == on, dst)
    if on:
        api("SetLanguage", value="ko"); time.sleep(1)
        api("StartRecording"); time.sleep(3)
        p = os.path.join(T, "main-rec.png"); main_shot(p)
        f = found(p, os.path.join(OUT, "03-badge-hidden-recording-ko.png"), "업데이트 있음")
        if not f: subprocess.run([TOOLS + "/cropat", p, os.path.join(OUT, "03-badge-hidden-recording-ko.png"), "REC", "40", "40"], capture_output=True)
        rec(A, "hidden while recording", not f, p)
        api("StopRecording"); time.sleep(3)
        p = os.path.join(T, "main-after.png"); main_shot(p)
        rec(A, "back after recording stops", found(p, os.path.join(T, "after.png"), "업데이트 있음"), p)
    tlib.quit_app()
rec(A, "no crash", not tlib.crashes(), str(tlib.crashes()))
