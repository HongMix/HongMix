#!/usr/bin/env python3
"""3.0.2 #150: W A S D · Q E · U keys in PTZ Control drive a Virtual PTZ (night run: visible QC copy, activated
so the PTZ Control window is the key window — HONGMIX_VISIBLE_OK=1 only). Keys go in through the KeyWindow test
hook (down / up halves: a held key), never the real keyboard.
  K1 D held 1 s: box moves right; A: left · K2 W / S: up / down · K3 Q / E: zoom in / out · K4 U recalls preset 1
Usage: qc302_150_keys.py <results.md> <cam1.mp4> <cam2.mp4>"""
import os, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.argv, ARGS = [sys.argv[0], "lib"], sys.argv[1:]
import qc302_simple_delay as q
import tlib
from tlib import api

assert os.environ.get("HONGMIX_VISIBLE_OK") == "1", "visible night run only"
os.environ.pop("HONGMIX_HIDDEN", None)
MD, C1, C2 = ARGS[:3]
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
import atexit
atexit.register(lambda: tlib.ours_only() and tlib.quit_app())


def box():
    time.sleep(0.1)
    try: return [float(x) for x in (api("TestVPTZBox")[1] or "").split(",")]
    except ValueError: return None


def hold(code, secs):
    api("KeyWindow", value=f"PTZ,{code},down"); time.sleep(secs); api("KeyWindow", value=f"PTZ,{code},up"); time.sleep(0.8)


d = os.path.join(tlib.T, "q150k")
q.project(d, [C1, C2], 2, [False, False], [0, 0], os.path.join(d, "replay"), program_replay=False)
tlib.launch(); time.sleep(4)
api("VirtualPTZCreate", input="Code1", value="Wide,start=center"); time.sleep(1)
api("CutDirect", input="Wide"); api("VirtualPTZSelect", input="Wide")
api("OpenWindow", value="ptz"); time.sleep(2)
subprocess.run(["open", tlib.APP])                     # activate the QC copy only (its own path: open -b did not find it)
time.sleep(1.5)
names = [w["name"] for w in tlib.windows()]
ptzwin = next((n for n in names if "PTZ" in n.upper()), None)
front = subprocess.run(["lsappinfo", "info", "-only", "bundleid", subprocess.run(["lsappinfo", "front"], capture_output=True,
                       text=True).stdout.strip()], capture_output=True, text=True).stdout
q.rec("K0 PTZ Control window open, QC copy in front", ptzwin is not None and B in front, f"{names}; front {front.strip()}")
api("VirtualPTZSetBox", input="Wide", value="0.3,0.3,0.4"); time.sleep(0.5)
b0 = box(); hold(2, 1.0); b1 = box(); hold(0, 1.0); b2 = box()
q.rec("K1 D held: right; A held: left", b0 and b1 and b2 and b1[0] > b0[0] + 0.01 and b2[0] < b1[0] - 0.01, f"{b0} → {b1} → {b2}")
b0 = box(); hold(1, 1.0); b1 = box(); hold(13, 1.0); b2 = box()
q.rec("K2 S held: down; W held: up", b0 and b1 and b2 and b1[1] > b0[1] + 0.01 and b2[1] < b1[1] - 0.01, f"{b0} → {b1} → {b2}")
b0 = box(); hold(12, 1.0); b1 = box(); hold(14, 1.0); b2 = box()
q.rec("K3 Q held: zoom in (box smaller); E: out", b0 and b1 and b2 and b1[2] < b0[2] - 0.01 and b2[2] > b1[2] + 0.01, f"{b0} → {b1} → {b2}")
api("VirtualPTZSetBox", input="Wide", value="0.1,0.1,0.3"); time.sleep(0.5)
api("VirtualPTZSavePreset", input="Wide", value="1"); time.sleep(0.3)
api("VirtualPTZSetBox", input="Wide", value="0.5,0.5,0.4"); time.sleep(0.5)
api("KeyWindow", value="PTZ,32"); time.sleep(2.5)
b = box()
# TestVPTZBox reports the centre: preset 1 saved at x 0.1, w 0.3 → centre 0.25
q.rec("K4 U recalls preset 1 (centre 0.25, width 0.3)", b and abs(b[0] - 0.25) < 0.03 and abs(b[1] - 0.25) < 0.03
      and abs(b[2] - 0.3) < 0.03, str(b))
tlib.quit_app()
q.write_md(MD, "3.0.2 #150 — W A S D · Q E · U keys (visible QC copy, night run)")
