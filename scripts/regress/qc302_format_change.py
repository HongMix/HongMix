#!/usr/bin/env python3
"""3.0.2: changing the program format again and again: memory of the whole app and of its picture buffers, and nothing crashes.
  qc302_format_change.py <out-dir> <label> <clip> [n=6]        1080p59.94 -> 2160p59.94 -> 720p59.94 -> ... ; ends at 1080p, as it began"""
import json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIP = sys.argv[1:4]; N = int(dict(x.split("=") for x in sys.argv[4:]).get("n", 6))
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib
from tlib import api
D = os.path.join(tlib.T, "formatchange"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); UNIT = {"B": 1e-6, "KB": 1 / 1024, "MB": 1, "GB": 1024}; rows = []; alive = False
def mem(pid):
    t = subprocess.run(["/usr/bin/footprint", str(pid)], capture_output=True, text=True).stdout; m = re.search(r"Footprint: +([\d.]+) +([KMG]?B)", t)
    return round(float(m.group(1)) * UNIT[m.group(2)]), round(sum(float(a) * UNIT[u] for a, u in re.findall(r"^ *([\d.]+) +([KMG]?B) .*(?:IOSurface|IOAccelerator|\(graphics\))", t, re.M)))
try:
    q.setlang(); q.project(D, [CLIP], 1, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5.0, program_replay=False)
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    assert tlib.launch(), "launch failed"; pid = int(tlib.pid()[0]); time.sleep(3); api("LoopOn", input="Code1"); api("Play", input="Code1"); time.sleep(8)
    for k in range(N):
        for f in ("1920x1080@60000/1001", "3840x2160@60000/1001", "1280x720@60000/1001"):
            a = api("setcanvas", value=f); time.sleep(1); most = [0, 0]
            for _ in range(4): m = mem(pid); most = [max(x, y) for x, y in zip(most, m)]; time.sleep(2)
            rows.append({"round": k + 1, "format": f, "answer": str(a)[:80], "most_mb": most[0], "most_gfx": most[1], "end_mb": m[0], "end_gfx": m[1], "size": re.findall(r'<(?:format|video)[^>]*>', tlib.state())[:1]})
    api("setcanvas", value="1920x1080@60000/1001"); time.sleep(8); end = mem(pid); alive = tlib.alive() and int(tlib.pid()[0]) == pid
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
json.dump({"rows": rows, "end": end, "alive": alive}, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); shutil.rmtree(D, ignore_errors=True)
for f in ("1920x1080", "3840x2160", "1280x720"): r = [x for x in rows if x["format"].startswith(f)]; print(LABEL, f, "whole app most", [x["most_mb"] for x in r], "| buffers and GPU most", [x["most_gfx"] for x in r], r[0]["answer"], r[0]["size"], flush=True)
print("PASS" if alive else "FAIL", LABEL, "alive", alive, "at the end", end, flush=True)
