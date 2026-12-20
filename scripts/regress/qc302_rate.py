#!/usr/bin/env python3
"""3.0.2: how much of the set bitrate VideoToolbox really writes, outside the app, with the options mc_output.c gives.
  qc302_rate.py <out.json> <detailed clip> [sec=12 only=cause,record,stream,sw]
share = written / set; peak_1s, low_1s = fullest / emptiest 1-s window / set; wait_ms = the longest a picture waits on a line of 1.0 / 1.2 x
the set rate (= buffer a receiver needs); psnr = luma against the source. Encoded in real time, one at a time."""
import json, os, re, resource, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); OUT, CLIP = sys.argv[1:3]; K = dict(x.split("=") for x in sys.argv[3:]); SEC = K.get("sec", "12"); ONLY = K.get("only", "cause,record,stream,sw").split(",")
sys.argv = ["x", "lib"]; import qc302_simple_delay as q
assert shutil.disk_usage(os.path.expanduser("~")).free > 40e9, "Error: less than 40 GB free"
D = OUT + ".tmp"; shutil.rmtree(D, ignore_errors=True); os.makedirs(D); T = os.path.join(D, "t.mov"); rows = []; R = "60000/1001"; SIZE = K.get("size", "1920x1080"); FIT = "scale=" + SIZE.replace("x", ":") + ":flags=lanczos"      # size=3840x2160 with only=uhd
def ff(*a): r = subprocess.run([q.FF, "-v", "error", "-y", *a], capture_output=True, text=True); return r
def mk(n, *a):
    f = os.path.join(D, n + ".mov"); r = ff(*a, "-t", SEC, "-an", "-r", R, "-c:v", "prores_ks", "-profile:v", "hq", "-pix_fmt", "yuv422p10le", f); assert not r.returncode, "Error: source " + n + " " + r.stderr[-200:]; return f
SRC = {"easy": mk("easy", "-f", "lavfi", "-i", f"smptehdbars=s={SIZE}:r={R}"),
       "detail": mk("detail", "-stream_loop", "-1", "-i", CLIP, "-map", "0:v:0", "-vf", FIT),
       "cuts": mk("cuts", "-stream_loop", "-1", "-i", CLIP, "-f", "lavfi", "-i", f"testsrc2=s={SIZE}:r={R}", "-filter_complex", "[0:v]" + FIT + ",setpts=N/(60000/1001)/TB,format=yuv422p[a];[1:v]negate,format=yuv422p[b];[a][b]overlay=enable='lt(mod(t,1),0.5)':format=yuv422")}      # a hard cut every half second
def one(part, codec, kb, cap, live=-1, cbr=False, pic="detail", fps="60000/1001", sw=False, psnr=False):
    g = 120 if fps.startswith("6") else 60
    a = ([] if sw else ["-re"]) + ["-i", SRC[pic], "-an", "-r", fps, "-pix_fmt", "nv12", "-c:v", codec + "_videotoolbox", "-b:v", f"{kb}k", "-g", str(g), "-bf", "0", "-realtime", str(live)]
    a += ["-require_sw", "1"] if sw else ["-allow_sw", "1"]
    if cap: a += ["-maxrate", f"{int(kb * cap)}k", "-bufsize", f"{kb * 2}k"]
    if live < 0 and not sw: a += ["-prio_speed", "1"]
    if codec == "h264": a += ["-profile:v", "high"]
    if cbr: a += ["-constant_bit_rate", "1"]
    c0 = resource.getrusage(resource.RUSAGE_CHILDREN); t0 = time.time(); r = ff(*a, T); t1 = time.time(); c1 = resource.getrusage(resource.RUSAGE_CHILDREN)
    row = {"part": part, "codec": codec, "fps": fps[:2], "set": kb, "cap": cap, "realtime": live, "cbr": cbr, "picture": pic}
    if r.returncode: row["error"] = r.stderr.strip()[-200:]
    else:
        P = sorted((float(x[0]), int(x[1])) for x in (l.split(",") for l in subprocess.run([q.FP, "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts_time,size", "-of", "csv=p=0", T], capture_output=True, text=True).stdout.split()) if len(x) > 1)
        iv = P[1][0] - P[0][0]; d = P[-1][0] - P[0][0] + iv; W = []; w = j = 0
        for t, n in P:
            w += n
            while P[j][0] <= t - 1 + iv / 2: w -= P[j][1]; j += 1
            if t - P[0][0] >= 1 - iv: W.append(w * 8 / kb / 1000)
        def wait(x):
            free = P[0][0]; m = 0
            for t, n in P: free = max(free, t) + n * 8 / (kb * 1000 * x); m = max(m, free - t)
            return round(m * 1000)
        row.update(share=round(sum(n for _, n in P) * 8 / d / kb / 1000, 3), peak_1s=round(max(W), 3), low_1s=round(min(W), 3), wait_ms_at_set=wait(1.0), wait_ms_at_1_2=wait(1.2), frames=len(P))
        if sw: row.update(speed_x=round(d / (t1 - t0), 2), cpu_s_per_s=round((c1.ru_utime + c1.ru_stime - c0.ru_utime - c0.ru_stime) / d, 2))
        if psnr:
            best = None      # at 29.97 the encoder got every other source picture: the even or the odd ones, whichever fit
            for sel in (("select='not(mod(n,2))',", "select='mod(n,2)',") if g == 60 else ("",)):
                e = subprocess.run([q.FF, "-y", "-i", T, "-i", SRC[pic], "-lavfi", "[0:v]setpts=N,format=yuv420p[a];[1:v]" + sel + "setpts=N,format=yuv420p[b];[a][b]psnr=shortest=1", "-f", "null", "-"], capture_output=True, text=True).stderr; m = re.search(r"PSNR y:([\d.inf]+).*min:([\d.inf]+)", e)
                if m and (best is None or float(m[1]) > float(best[0])): best = (m[1], m[2])
            row["psnr"], row["psnr_min"] = best or (None, None)
    rows.append(row); print(row, flush=True); json.dump(rows, open(OUT, "w"), indent=1)
N = ("h264", "hevc"); PICS = ("easy", "detail", "cuts")
if "cause" in ONLY: [one("cause", c, 20000, cap, live) for c in N for live in (-1, 1) for cap in (1, 1.1, 1.25, 1.5, 2, 0)]
if "record" in ONLY:
    [one("record", c, kb, cap, pic=p, psnr=kb in (8000, 20000)) for c in N for kb in (8000, 20000, 50000, 100000) for p in PICS for cap in (1, 1.5, 2, 0)]
    [one("record", c, 20000, cap, pic=p, fps="30000/1001", psnr=True) for c in N for p in PICS for cap in (1, 1.5, 0)]
if "r30" in ONLY: [one("record", c, 20000, cap, pic=p, fps="30000/1001", psnr=True) for c in N for p in PICS for cap in (1, 1.5, 0)]
if "uhd" in ONLY: [one("record", c, kb, cap, pic=p, psnr=True) for c in N for kb in (60000, 100000) for p in PICS for cap in (1, 1.5, 2, 0)]
if "stream" in ONLY:
    [one("stream", c, kb, cap, cbr=b, pic=p, psnr=kb == 6000 and not b) for c in N for kb in (3000, 6000, 9000, 12000) for p in PICS for cap, b in ((1, False), (1.1, False), (1.25, False), (1, True))]
    [one("stream", c, 6000, cap, cbr=b, pic=p, fps="30000/1001", psnr=not b) for c in N for p in PICS for cap, b in ((1, False), (1.25, False), (1, True))]
if "sw" in ONLY:      # Apple's own software encoder: is there one on this Mac, how fast, how much processor time
    [one("software", c, kb, 1, pic=p, sw=True, psnr=kb == 20000) for c in N for kb in (6000, 20000) for p in ("detail", "cuts")]
shutil.rmtree(D, ignore_errors=True)
