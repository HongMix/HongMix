#!/usr/bin/env python3
"""3.0.2 Replay: per-channel CAM 1–4 buttons under each picture (Deck A·B and Monitor tabs).
Buttons are pressed through accessibility in the real Replay window (TestPressButton: what a click does), so the
QC copy runs with its windows on screen behind the others (open -g, never activated); it quits at the end.
Checks: one click switches that channel only (Replay and Simple Delay), the delayed Program picture follows (code
clips: CAM 2 frames carry bit 22), Lock and an empty CAM do nothing; the old paths still work: [A]/[B] + ReplayCamera,
ReplayACamera / ReplayBCamera.
Usage: qc302_cam_buttons.py <results.md> <cam1.mp4> <cam2.mp4>"""
import os, sys, time, re, shutil, subprocess
if os.environ.get("HONGMIX_VISIBLE_OK") != "1":    # 3.0.2 (승훈): no test window on his screen without his OK
    sys.exit("This test needs visible windows: run only with 승훈's OK (HONGMIX_VISIBLE_OK=1)")
os.environ.pop("HONGMIX_HIDDEN", None)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.argv, ARGS = [sys.argv[0], "lib"], sys.argv[1:]
import qc302_simple_delay as q
import tlib
from tlib import api

MD, C1, C2 = ARGS
D = os.path.join(tlib.T, "cambuttons"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D)
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
rows = q.rows


def cams():
    s = q.dstate()
    return s["A"]["camera"], s["B"]["camera"]


def press(label, n=1):
    """A button found by its accessibility label (tabs)."""
    r = api("TestPressButton", value=f"replay|{label}|{n}")[1]
    time.sleep(0.6)
    return r


def frames():
    out = {}
    for part in api("TestReplayCamFrames")[1].split(";"):
        if "=" in part:
            k, v = part.split("=", 1); out[k] = [int(x) for x in v.split(",")]
    return out


def click(key):
    """A mouse click (down/up events) at the centre of CAM button `key` ("A2", "B1" …) in the Replay window."""
    f = frames().get(key)
    if not f: return f"{key}: not on screen"
    api("ClickWindow", value=f"Replay,{f[0]},{f[1]}")
    time.sleep(0.6)
    return f"clicked {key} at {f[0]},{f[1]}"


subprocess.run(["defaults", "write", B, "replayMonitorTab", "-bool", "false"])
q.setlang()
q.start(D, [C1, C2], 2, [False, False], [3, 3], os.path.join(D, "replay"))
api("ReplayStartRecording"); time.sleep(3)
api("OpenWindow", value="replay"); time.sleep(2)
labels = press("zzz-list")
fr = frames()
q.rec("B0 every deck has its own CAM 1–4 buttons on screen", all(f"{c}{k}" in fr for c in "AB" for k in range(1, 5)),
      "; ".join(f"{k} {v[2]}×{v[3]}" for k, v in sorted(fr.items())))

# Replay mode: deck A's row comes first in the window, deck B's second
api("ReplaySelectChannelA")
r = click("A2"); a, b = cams()
q.rec("B1 Replay: deck A's CAM 2 → A on CAM 2, B unchanged", (a, b) == ("2", "1"), f"{r[:80]} → A {a}, B {b}")
r = click("B2"); a, b = cams()
q.rec("B2 Replay: deck B's CAM 2 without selecting B first → B on CAM 2", (a, b) == ("2", "2"), f"{r[:80]} → A {a}, B {b}")
r = click("A1"); a, b = cams()
q.rec("B3 Replay: deck A back to CAM 1, B stays", (a, b) == ("1", "2"), f"A {a}, B {b}")
r = click("A3"); a, b = cams()
q.rec("B4 empty CAM 3 does nothing (dimmed, off)", (a, b) == ("1", "2"), f"{r[:60]} → A {a}, B {b}")

# Simple Delay on A (Program = Replay A): the delayed picture follows the button
api("ReplayDelayMode", channel="A", value="On"); time.sleep(1)
api("ReplayDelaySet", channel="A", value="3"); time.sleep(5)
api("StartRecording"); t0 = time.time(); time.sleep(4)
t_click = time.time() - t0
r = click("A2"); a, b = cams()
q.rec("B5 Simple Delay: deck A's CAM 2 → A on CAM 2 (delayed picture)", a == "2" and b == "2", f"{r[:80]} → A {a}, B {b}")
time.sleep(9)
api("ReplayDelayLock", channel="A", value="On"); time.sleep(0.5)
r = click("A1"); a, _ = cams()
q.rec("B6 Simple Delay: locked channel ignores its CAM buttons", a == "2", f"{r[:60]} → A {a}")
api("ReplayDelayLock", channel="A", value="Off")
api("StopRecording"); time.sleep(2)

# Monitor tab: the same buttons, per channel
r = press("모니터" if "모니터" in labels else "Monitor", 1); time.sleep(1)
labels_m = press("zzz-list")
q.rec("B7a Monitor tab shows both channels' CAM buttons", all(f"{c}{k}" in frames() for c in "AB" for k in (1, 2)), str(sorted(frames())))
r = click("B1"); a, b = cams()
q.rec("B7 Monitor tab: channel B's CAM 1 → B on CAM 1, A stays", (a, b) == ("2", "1"), f"{r[:80]} → A {a}, B {b}")
r = click("A1"); a, b = cams()
q.rec("B8 Monitor tab: channel A's CAM 1 (Simple Delay) → A on CAM 1", (a, b) == ("1", "1"), f"{r[:80]} → A {a}, B {b}")
press("덱 A·B" if "덱 A·B" in labels_m else "Decks A·B", 1)

# The old paths, unchanged
api("ReplayDelayMode", channel="A", value="Off"); time.sleep(1)
api("ReplaySelectChannelB"); api("ReplayCamera2"); a, b = cams()
q.rec("R1 old path: [B] + ReplayCamera2 → only B", (a, b) == ("1", "2"), f"A {a}, B {b}")
api("ReplayACamera2"); api("ReplayBCamera1"); a, b = cams()
q.rec("R2 old path: ReplayACamera2 / ReplayBCamera1", (a, b) == ("2", "1"), f"A {a}, B {b}")
api("ReplaySelectChannelAB"); api("ReplayCamera1"); a, b = cams()
q.rec("R3 old path: [A+B] + ReplayCamera1 → both", (a, b) == ("1", "1"), f"A {a}, B {b}")


def shrink(name, small):
    """Window wide, then back to `small`: every CAM button must lie inside the window (3.0.2 regression: the deck row
    kept its old width and the window clipped both sides)."""
    api("MainWindowSize", value="1640,1100,replay"); time.sleep(3)
    api("MainWindowSize", value=f"{small[0]},{small[1]},replay"); time.sleep(3)
    fr = frames()
    edges = [(v[0] - v[2] / 2, v[0] + v[2] / 2) for v in fr.values()]
    ok = len(fr) == 8 and min(l for l, _ in edges) >= 0 and max(r for _, r in edges) <= small[0]
    q.rec(name, ok, f"{small[0]}×{small[1]}: buttons x {min(l for l, _ in edges):.0f}…{max(r for _, r in edges):.0f}" if edges else "none")


shrink("B10 window 1640 → 1200 (both Replay): decks follow, nothing clipped", (1200, 820))
api("ReplayDelayMode", channel="A", value="On"); time.sleep(1)
shrink("B11 window 1640 → 1440 (A Simple Delay): decks follow, nothing clipped", (1440, 860))
api("ReplayDelayMode", channel="A", value="Off"); time.sleep(1)
api("ReplayStopRecording"); time.sleep(2)
q.finish()
subprocess.run(["defaults", "delete", B, "replayMonitorTab"], capture_output=True)

# the delayed Program picture switched to CAM 2 within delay + 1 s of the click, and stayed there until the lock test
fp = q.decode(q.newest(D, "REC-PGM"))
a0, b0 = t_click + 3 + 1.5, t_click + 3 + 7
codes = [q.code_at(fp, a0 + k * 0.25) for k in range(int((b0 - a0) / 0.25))]
cam2 = sum(1 for c in codes if c is not None and c & q.CAM2_BIT)
q.rec("B9 Program (Replay A, 3 s delay) shows CAM 2 after the click", codes and cam2 >= 0.9 * len(codes),
      f"CAM 2 frames {cam2}/{len(codes)} (t {a0:.1f}–{b0:.1f} s)")
q.write_md(MD, "리플레이 채널별 CAM 버튼 (cam buttons)")
