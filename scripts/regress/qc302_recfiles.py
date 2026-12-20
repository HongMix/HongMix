#!/usr/bin/env python3
"""3.0.2: every recording format there is, one PGM recording + one MultiCorder file each, and the files checked whole.
  qc302_recfiles.py <out-dir> <label> <clip.mov> codec=h264|hevc|prores [box=mov|mp4|ts hw=1 kbps=20000 fmt=1920x1080@60000/1001 sec=40 per=120 off=0 n=1 slow=<ms per write>,0,0,<every n-th write> watch=1 (QC builds: records what holds up the program picture) count=1 (slow pictures, no recorder) gpu=1 (times of every GPU job of a slow picture)]
Needs $AVCHECK (avcheck.swift compiled) for the Apple reader. Nothing is left out from the first picture on."""
import glob, json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import array
OUT, LABEL, CLIP = sys.argv[1:4]; K = dict(x.split("=", 1) for x in sys.argv[4:]); C, BOX, HW, KB, SEC = K["codec"], K.get("box", "mov"), K.get("hw", "1") == "1", int(K.get("kbps", 20000)), float(K.get("sec", 40))
FMT = K.get("fmt", "1920x1080@60000/1001"); W, H, NUM, DEN = [int(x) for x in re.split("[x@/]", FMT)]; R = NUM / DEN; PER = int(K.get("per", 120)); ONE = K.get("mc") == "0"; BOTH = [("PGM", "P"), ("MultiCorder", "MC")][:1 if ONE else 2]      # mc=0: the PGM recording alone
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib, qc302_lag as lag
OFF = int(K["off"]) if "off" in K else next(c for _, c in lag.decode(CLIP)[:5] if c is not None)      # the clip's first picture: its beeps count from there
from tlib import api
if "file" not in K:      # file=<recording>: only check a file that is there already
    D = os.path.join(tlib.T, "recfiles"); shutil.rmtree(D, ignore_errors=True); os.makedirs(os.path.join(D, "MC")); os.makedirs(os.path.join(D, "P")); os.makedirs(OUT, exist_ok=True)
    assert shutil.disk_usage(os.path.expanduser("~")).free > 40e9, "Error: less than 40 GB free"
    S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); q.setlang(); q.project(D, [CLIP], 1, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5.0, program_replay=False)
    p = json.load(open(S)); p["formatID"] = FMT if (W, H, NUM, DEN) != (1920, 1080, 60000, 1001) else "1080p5994"; assert all(x["kind"] in ("media", "replay") for x in p["inputs"])
    p["outputs"] = [dict(p["outputs"][0], name="P", recordFolder=os.path.join(D, "P"), recordContainer=BOX, videoCodec=C, videoKbps=KB, hardwareEncoder=HW)]; p["inputs"][0]["multiCorder"] = True
    p["multiCorder"] = {"folder": os.path.join(D, "MC"), "videoCodec": C, "container": BOX, "videoKbps": KB}; json.dump(p, open(S, "w"))
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    assert tlib.launch(), "launch failed"
    try:
        time.sleep(3)
        if "clock" in K: print("clip clock", str(api("TestClipClock", value=K["clock"]))[:60]); api("LoopOn", input="Code1"); api("Pause", input="Code1"); time.sleep(.5); api("Restart", input="Code1")      # clock=<mode,phase us,ppm>: how far the clip's pictures change from Program's tick
        api("Play", input="Code1"); api("AutoPauseOff", input="Code1"); time.sleep(2); t0 = time.time(); ("slow" in K) and api("TestReplayTrace", value="slowdisk=" + K["slow"]); WATCH = K.get("watch") == "1" and (time.time(), time.clock_gettime(time.CLOCK_UPTIME_RAW), api("TestReplayTrace", value="stallstart")[1]); assert not WATCH or "watching" in WATCH[2], "Error: this app has no stall recorder"; api("StartRecording"); ONE or api("StartMultiCorder"); tlib.must_write({n: os.path.join(D, d) for n, d in BOTH})
        if K.get("count") == "1": time.sleep(3); assert "pictures" in api("TestReplayTrace", value="stallcount0")[1], "Error: this app cannot count"; K.get("gpu") == "1" and api("TestReplayTrace", value="gpustart")      # without the start itself
        if K.get("left") == "1":      # the time left that the app shows, against what all files on this disk really take over 20 s
            size = lambda: sum(os.path.getsize(os.path.join(a, b)) for a, _, c in os.walk(D) for b in c); time.sleep(max(0, SEC - 24 - (time.time() - t0))); a, ta = size(), time.time(); time.sleep(20); rate = (size() - a) / (time.time() - ta); x = tlib.state()
            v = os.statvfs(D); free = v.f_bavail * v.f_frsize; shown = re.findall(r'<outputStats name="P"[^>]* remaining="(\d+)"', x); assert shown, "Error: no remaining time in the API"
            LEFT = f"TIMELEFT {LABEL}: really {free / rate / 60:.0f} min at {rate * 8 / 1e6:.0f} Mb/s written by all files; warning and Record window {int(shown[0]) / 60:.0f} min ({int(shown[0]) * rate / free:.2f} x)"; print(LEFT, flush=True)
        time.sleep(max(0, SEC - (time.time() - t0))); cpu = float(subprocess.run(["ps", "-o", "pcpu=", "-p", str(tlib.pid()[0])], capture_output=True, text=True).stdout or 0)
        COUNT = api("TestReplayTrace", value="stallcount")[1] if K.get("count") == "1" else ""; GPU = os.path.join(OUT, LABEL + "-gpu.txt")
        if K.get("gpu") == "1": api("TestReplayTrace", timeout=60, value="gpudump=" + GPU); assert os.path.exists(GPU), "Error: no GPU times"
        api("StopRecording"); api("StopMultiCorder"); time.sleep(5); render = q.hs.state()["render"]; assert "dropped" in render, "Error: no drop count"; drops = render["dropped"]; alive = tlib.alive()
        if K.get("tex") == "1": COUNT = str(COUNT) + " textures " + "".join(re.findall(r"made=\d+ most=\d+ mb=\d+", str(api("TestReplayTrace", value="textures")[1])))
        if WATCH:      # names for the stacks are looked up only here, after the recording
            sp = os.path.join(OUT, LABEL + "-stall.txt"); api("TestReplayTrace", timeout=60, value="stalldump=" + sp); assert os.path.exists(sp), "Error: no stall record"; open(sp, "a").write("recorder times + %.3f = clock time (Unix)\n" % (WATCH[0] - WATCH[1]))
    finally: tlib.quit_app(); time.sleep(1)
def run(*a): return subprocess.run(a, capture_output=True, text=True)
def check(f):
    r = {"size_mb": round(os.path.getsize(f) / 1e6, 1)}; i = json.loads(run(q.FP, "-v", "error", "-show_streams", "-show_format", "-of", "json", f).stdout); v = [s for s in i["streams"] if s["codec_type"] == "video"][0]; au = [s for s in i["streams"] if s["codec_type"] == "audio"]
    r["video"] = f"{v['codec_name']} {v.get('profile')} {v.get('codec_tag_string')} {v['width']}x{v['height']} {v.get('r_frame_rate')} {v.get('pix_fmt')}"; r["color"] = "/".join(str(v.get(k)) for k in ("color_range", "color_primaries", "color_transfer", "color_space")); r["audio_tracks"] = len(au)
    d = float(i["format"]["duration"]); r["seconds"] = round(d, 2); real = os.path.getsize(f) * 8 / d / 1e6; say = (147 * W * H / 2073600 * R / 29.97 if C == "prores" else KB / 1000) + 0.192; r["mbps"], r["app_mbps"], r["real_vs_app"] = round(real, 1), round(say, 1), round(real / say, 2)
    sec = {}      # the fullest second of pictures, beside the average: what a disk really has to take
    for l in run(q.FP, "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts_time,size", "-of", "csv=p=0", f).stdout.split():
        x = l.split(",")
        try: sec[int(float(x[0]))] = sec.get(int(float(x[0])), 0) + int(x[1]) * 8 / 1e6
        except (ValueError, IndexError): pass
    r["max_second_mbps"] = round(max(list(sec.values())[:-1] or [0]), 1)
    r["decode_errors"] = len([x for x in run(q.FF, "-v", "error", "-i", f, "-f", "null", "-").stderr.split("\n") if x.strip()])
    F = lag.decode(f); G = lag.grid(F, R); r["frames"] = len(F); r["lost"] = sum(c == lag.LOST for _, c in G); n = [c for _, c in G]; r["repeats"] = sum(a == b and a not in (None, lag.LOST) for a, b in zip(n, n[1:])); r["skips"] = sum(None not in (a, b) and lag.LOST not in (a, b) and 1 < b - a < 100 for a, b in zip(n, n[1:]))
    k = [c for c in n if c not in (None, lag.LOST)]; r["absent"] = sum(b - a - 1 for a, b in zip(k, k[1:]) if 1 < b - a < 1000)      # source pictures that are nowhere in the file, whatever the reason: the one figure to compare builds with
    json.dump([(round(t, 4), c if c is None or isinstance(c, int) else "lost") for t, c in G], open(f"{os.path.join(OUT, LABEL)}-{'MC' if '/MC/' in f else 'PGM'}.codes", "w"))
    g = [(b[0] - a[0]) * 1000 for a, b in zip(F, F[1:])]; r["first_gap_ms"] = round(g[0], 2); r["spacing_ms"] = [round(min(g[1:]), 2), round(max(g[1:]), 2)]      # the first picture is judged by itself
    r["where"] = [(round(G[k + 1][0], 2), n[k + 1] - n[k]) for k in range(len(n) - 1) if None not in (n[k], n[k + 1]) and lag.LOST not in (n[k], n[k + 1]) and n[k + 1] - n[k] != 1 and abs(n[k + 1] - n[k]) < 100][:20]
    raw = array.array("h"); raw.frombytes(subprocess.run([q.FF, "-v", "error", "-i", f, "-map", "0:a:0", "-af", "aresample=48000:async=1:first_pts=0,pan=mono|c0=c1,highpass=f=800,lowpass=f=1300", "-f", "s16le", "-"], capture_output=True).stdout); on = []; last = -48000; mx = max(max(raw, default=0), 1)
    for s in range(0, len(raw)):
        if abs(raw[s]) > mx * .3:
            if s - last > 24000: on.append(s / 48000)
            last = s
    t0_ = F[0][0]; off = []
    marks = [t for (t, c) in F if c not in (None, lag.LOST) and (c - OFF) % PER == 0]
    for b in on:
        m = min(marks, key=lambda t: abs(t - b), default=None)
        if m is not None and abs(m - b) < .5: off.append((b - m) * 1000)
    r["av_ms"] = [round(x, 1) for x in (min(off), sum(off) / len(off), max(off))] if off else None; k = max(1, len(off) // 4); r["av_drift_ms"] = round(sum(off[-k:]) / k - sum(off[:k]) / k, 1) if len(off) > 3 else None
    if BOX != "ts" and os.environ.get("AVCHECK"): a = run(os.environ["AVCHECK"], f); r["apple"] = (a.stdout + a.stderr).strip()[-120:]; r["apple_ok"] = r["apple"].startswith("ok") and abs(int((re.findall(r"frames (\d+)", r["apple"]) or [0])[0]) - len(F)) <= 1
    if BOX != "ts" and os.environ.get("AVSYNC"):      # the same beeps as Apple's reader places them (scripts/regress/avsync.swift)
        raw_f = os.path.join(OUT, LABEL + ".s16"); j = json.loads(run(os.environ["AVSYNC"], f, raw_f).stdout or "{}"); pts = j.get("pts", []); r["apple_av_ms"] = j.get("error", "no beeps")
        if len(pts) == len(F):
            x = array.array("h"); x.frombytes(subprocess.run([q.FF, "-v", "error", "-f", "s16le", "-ar", "48000", "-ac", "2", "-i", raw_f, "-af", "pan=mono|c0=c1,highpass=f=800,lowpass=f=1300", "-f", "s16le", "-"], capture_output=True).stdout); top = max(max(x, default=0), 1); last = -48000; heard = []
            for s in range(len(x)):
                if abs(x[s]) > top * .3:
                    if s - last > 24000: heard.append(s / 48000)
                    last = s
            shown = [p for p, (t, c) in zip(pts, F) if c not in (None, lag.LOST) and (c - OFF) % PER == 0]; av = [(b - min(shown, key=lambda t: abs(t - b))) * 1000 for b in heard if shown]; av = [z for z in av if abs(z) < 500]
            if av: r["apple_av_ms"] = [round(z, 1) for z in (av[0], av[len(av) // 2], av[-1])]
        if os.path.exists(raw_f): os.remove(raw_f)
    if "apple" in r: n = re.findall(r"audio (\d+)", r["apple"]); r["apple_sound_s"] = round(int(n[-1]) / 48000, 2) if n else 0; r["apple_ok"] = r["apple_ok"] and r["apple_sound_s"] > d - .3      # Apple must read all of the sound (ProRes up to 283: 1 sample of 1,024)
    if isinstance(r.get("apple_av_ms"), list) and max(map(abs, r["apple_av_ms"])) > 1: r["apple_ok"] = False
    per = 1000 / R; tol = 1.5 if BOX != "ts" else 1.5; r["start_ok"] = abs(r["first_gap_ms"] - per) < tol; r["ok"] = not (r["lost"] or r["repeats"] or r["skips"] or r["decode_errors"]) and r.get("apple_ok", True) and r["frames"] > SEC * R * .9 and abs(r["spacing_ms"][0] - per) < tol and abs(r["spacing_ms"][1] - per) < tol and r["av_ms"] is not None and abs(r["av_drift_ms"] or 0) < 5 and -45 < r["av_ms"][1] < 45 and "bt709/bt709/bt709" in r["color"]
    return r
if "file" in K:
    y = check(K["file"]); json.dump(y, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); print("PASS" if y["ok"] and y["start_ok"] else "FAIL", LABEL, y, flush=True); sys.exit(0)
res = {"label": LABEL, "args": K, "drops": drops, "recorder": "on" if WATCH else "off", "render": render, "count": COUNT, "alive": alive, "cpu": cpu, "load": os.getloadavg()[0], "files": {}}
for n, d in BOTH:
    x = [f for f in glob.glob(os.path.join(D, d, "**", "*." + BOX), recursive=True) + (glob.glob(os.path.join(D, d, "*.mov")) if C == "prores" and BOX != "mov" else [])]
    try: res["files"][n] = check(x[0]) if len(x) == 1 else {"ok": False, "problem": f"{len(x)} files"}
    except Exception as e: res["files"][n] = {"ok": False, "problem": f"could not be checked: {e!r}"}
    y = res["files"][n]; print("PASS" if y["ok"] and alive else "FAIL", LABEL, n, "" if y.get("start_ok", True) else "START-GAP-FAIL", {k: v for k, v in y.items() if k not in ("ok", "apple_ok")}, "drops", drops, "render_max_ms", render.get("maxMs"), "recorder", "on" if WATCH else "off", COUNT, "cpu", round(cpu), flush=True)
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); shutil.rmtree(D, ignore_errors=True)
