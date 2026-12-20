#!/usr/bin/env python3
"""3.0.2: what Replay says it needs per hour against what it really writes. All 7 formats, 1-4 CAMs. Hidden QC copy, 1080p59.94.
  qc302_size.py <out-dir> <label> <clips,comma> [fmts=hevc:65,prores_lt cams=1,2,3,4 sec=25 measured=1]
measured=1: 80 s instead, to see the measured value take over. Needs 25 GB free."""
import glob, json, os, re, shutil, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=") for x in sys.argv[4:]); R = 60000 / 1001
FM = K.get("fmts", "hevc:65,hevc:72,hevc:80,h264:100000,h264:60000,prores_proxy,prores_lt").split(","); CS = [int(x) for x in K.get("cams", "1,2,3,4").split(",")]; MEAS = K.get("measured") == "1"; SEC = 80 if MEAS else float(K.get("sec", 25))
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib
from tlib import api
D = os.path.join(tlib.T, "size"); S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); os.makedirs(OUT, exist_ok=True); res = []
def size(): return {k: float(v) for k, v in re.findall(r"(\w+)=(-?[\d.e+]+)", api("TestReplayTrace", value="size")[1])}
for fm in FM:
    for c in CS:
        assert shutil.disk_usage(os.path.expanduser("~")).free > 35e9, "less than 35 GB free: stopped"
        shutil.rmtree(D, ignore_errors=True); os.makedirs(D); q.setlang(); q.project(D, CLIPS, c, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=0.0)
        p = json.load(open(S)); p["formatID"] = "1080p5994"; p["replay"]["codec"] = fm.split(":")[0]
        if ":" in fm: p["replay"]["hevcQuality" if fm.startswith("hevc") else "quality"] = int(fm.split(":")[1])
        assert all(x["kind"] in ("media", "replay") for x in p["inputs"]); json.dump(p, open(S, "w"))
        if tlib.pid(): tlib.quit_app(); time.sleep(2)
        assert tlib.launch(), "launch failed"
        used = lambda: sum(os.path.getsize(f) for f in glob.glob(os.path.join(D, "replay", "**", "*.bin"), recursive=True))
        try:
            time.sleep(3); [(api("LoopOn", input=f"Code{k + 1}"), api("Play", input=f"Code{k + 1}")) for k in range(c)]
            time.sleep(1); api("ReplayStartRecording"); time.sleep(4); s0 = size(); a, t = used(), time.time(); time.sleep(SEC); b, dt = used(), time.time() - t; s1 = size()
        finally: tlib.quit_app(); time.sleep(1)
        real = (b - a) / dt * 3600 / 1e9; x = {"fmt": fm, "cams": c, "real_gb_h": round(real, 1), "app_start_gb_h": round(s0.get("perHour", 0) / 1e9, 1), "app_end_gb_h": round(s1.get("perHour", 0) / 1e9, 1), "measured_mbps": round(s1.get("measured", 0) * 8 / 1e6, 1), "mbps_per_cam": round(((b - a) / dt - 384000 * (c + 1)) * 8 / 1e6 / c, 1), "delay_max_min": round(s1.get("delayMax", 0) / 60, 1), "free_gb": round(s1.get("free", 0) / 1e9, 1)}
        res.append(x); est = x["app_end_gb_h"] if MEAS else x["app_start_gb_h"]; print("PASS" if est and real <= est * 1.03 else "FAIL", LABEL, x, flush=True)
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); shutil.rmtree(D, ignore_errors=True)
