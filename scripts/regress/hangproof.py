#!/usr/bin/env python3
"""3.0.1 QC: a stuck main thread / a stuck disk must not stop the program output or freeze the API.

  A. TestBlockMain 8000: main sleeps 8 s. /api/ping-bg (answered off main) is sampled every 100 ms:
     render frames must keep climbing at the program rate, drops stay flat, the watchdog writes a uiHang
     record that says the output kept running.
  B. TestSlowDisk 30000: every bounded file check takes 30 s. Video Cue / List / Preflight calls must answer
     within ~2.5 s ("disk didn't answer") while ping-bg's main lag stays low.

Writes <out>/hangproof.csv (t, frames, dropped, mainLagMs, phase) and <out>/hangproof.json. Run against a QC copy
(tlib's HONGMIX_APP / fake home). Usage: hangproof.py <out folder> <media folder>
"""
import json, os, sys, threading, time, urllib.request
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api

out, media = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
PING = tlib.hs.API + "ping-bg"
rows, phase = [], ["baseline"]
stop = threading.Event()

def ping():
    with urllib.request.urlopen(PING, timeout=2) as r:
        return json.loads(r.read())["mainHangs"]

def sampler():
    t0 = time.time()
    while not stop.is_set():
        try:
            h = ping(); r = h["render"]
            rows.append((round(time.time() - t0, 2), r["frames"], r["dropped"], h["mainLagMs"], phase[0]))
        except Exception:
            rows.append((round(time.time() - t0, 2), None, None, None, phase[0]))
        time.sleep(0.1)

res = {"launch": tlib.launch(wait=150)}
clip = os.path.join(media, "02_h264_720p5994.mp4")
api("AddInput", value="Video|" + clip); time.sleep(2)
api("PreviewInput", input="02_h264_720p5994.mp4"); api("Cut"); api("Play", input="02_h264_720p5994.mp4")
time.sleep(3)
th = threading.Thread(target=sampler, daemon=True); th.start()
time.sleep(3)

# A. main held for 8 s
phase[0] = "main blocked 8 s"
t = time.time(); res["blockReply"] = api("TestBlockMain", value="8000"); res["blockReplyMs"] = round((time.time() - t) * 1000)
time.sleep(9.5)
phase[0] = "after"
time.sleep(3)
a = [r for r in rows if r[4] == "main blocked 8 s" and r[1] is not None]
if a:
    lagged = [r for r in a if r[3] >= 1000]
    if lagged:
        f0, f1 = lagged[0], lagged[-1]
        secs = f1[0] - f0[0]
        res["A"] = {"blockedSamples": len(lagged), "maxMainLagMs": max(r[3] for r in a),
                    "framesDuringBlock": f1[1] - f0[1], "seconds": round(secs, 2),
                    "fpsDuringBlock": round((f1[1] - f0[1]) / secs, 2) if secs else None,
                    "droppedDuringBlock": f1[2] - f0[2]}
inc = os.path.join(os.environ["HONGMIX_FAKE_HOME"], "Movies/HongMix/Incidents")
hangs = sorted(d for d in os.listdir(inc) if d.endswith("uiHang")) if os.path.isdir(inc) else []
if hangs:
    p = os.path.join(inc, hangs[-1], "hangs.txt")
    res["watchdogRecord"] = open(p).read().strip().splitlines()[-2:] if os.path.exists(p) else None
    res["watchdogFolder"] = hangs[-1]

# B. a stuck disk (every bounded file check +30 s)
phase[0] = "slow disk 30 s"
res["slowDiskOn"] = api("TestSlowDisk", value="30000")
api("AddInput", value="VideoCue|"); time.sleep(1.5)
calls = [("VideoCueAdd", os.path.join(media, "31_png_alpha_corner_logo.png")),
         ("VideoCueBackground", "image," + os.path.join(media, "31_png_alpha_corner_logo.png")),
         ("VideoCueFrame", "1," + os.path.join(media, "31_png_alpha_corner_logo.png")),
         ("VideoCueListLoad", os.path.join(media, "missing.hmcues"))]
res["B"] = []
for fn, v in calls:
    t = time.time(); r = api(fn, value=v, timeout=40); ms = round((time.time() - t) * 1000)
    t = time.time(); s = api(timeout=40); sms = round((time.time() - t) * 1000)
    res["B"].append({"fn": fn, "status": r[0], "reply": r[1][:90], "ms": ms, "stateAfterMs": sms})
b = [r for r in rows if r[4] == "slow disk 30 s" and r[3] is not None]
res["BmaxMainLagMs"] = max((r[3] for r in b), default=None)
api("TestSlowDisk", value="0")
phase[0] = "end"; time.sleep(1)
stop.set(); th.join(2)
with open(os.path.join(out, "hangproof.csv"), "w") as f:
    f.write("t,frames,dropped,mainLagMs,phase\n")
    for r in rows: f.write(",".join("" if x is None else str(x) for x in r) + "\n")
res["crashes"] = tlib.crashes()
tlib.quit_app(); res["aliveAfterQuit"] = tlib.alive()
json.dump(res, open(os.path.join(out, "hangproof.json"), "w"), ensure_ascii=False, indent=1)
print(json.dumps(res, ensure_ascii=False, indent=1))
