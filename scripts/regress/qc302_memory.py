#!/usr/bin/env python3
"""3.0.2: does HongMix's memory grow while it records? Low bitrate on purpose: an index grows with pictures and sound packets, not with their size.
  qc302_memory.py <out-dir> <label> <clip.mov> [min=60 warm=10 codec=h264 kbps=3000 tracks=8 every=30 limit=3 watch=0]
1 PGM recording with `tracks` sound tracks + 1 MultiCorder file, 1080p59.94. PASS: grows less than `limit` MB per hour after `warm` minutes, no picture lost."""
import glob, json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIP = sys.argv[1:4]; K = dict(x.split("=", 1) for x in sys.argv[4:]); MIN, WARM, C, KB, TR, EV, LIM = float(K.get("min", 60)), float(K.get("warm", 10)), K.get("codec", "h264"), int(K.get("kbps", 3000)), int(K.get("tracks", 8)), float(K.get("every", 30)), float(K.get("limit", 3))
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib
from tlib import api
HIS = lambda: any(l.startswith("/Applications/HongMix") for l in subprocess.run(["ps", "-axo", "comm="], capture_output=True, text=True).stdout.split("\n"))
free = lambda: shutil.disk_usage(os.path.expanduser("~")).free / 1e9
need = 2 * (KB + 200 * TR) * MIN * 60 / 8e6; assert free() > 35 + need, f"Error: needs {need:.0f} GB and 35 GB to spare"; assert not HIS(), "Error: his HongMix is running"
D = os.path.join(tlib.T, "memory"); shutil.rmtree(D, ignore_errors=True); os.makedirs(os.path.join(D, "MC")); os.makedirs(os.path.join(D, "P")); os.makedirs(OUT, exist_ok=True)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); q.setlang(); q.project(D, [CLIP], 1, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5.0, program_replay=False)
p = json.load(open(S)); p["formatID"] = "1080p5994"; assert all(x["kind"] in ("media", "replay") for x in p["inputs"])
p["outputs"] = [dict(p["outputs"][0], name="P", recordFolder=os.path.join(D, "P"), videoCodec=C, videoKbps=KB, extraAudioBuses="ABCDEFG"[:TR - 1])]; p["inputs"][0]["multiCorder"] = True
p["multiCorder"] = {"folder": os.path.join(D, "MC"), "videoCodec": C, "videoKbps": KB}; json.dump(p, open(S, "w"))
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"; UNIT = {"B": 1e-6, "KB": 1 / 1024, "MB": 1, "GB": 1024}; stop = ""
def mem():      # what Activity Monitor calls Memory; never a silent 0
    o = subprocess.run(["/usr/bin/footprint", str(tlib.pid()[0])], capture_output=True, text=True); m = re.search(r"Footprint: +([\d.]+) +([KMG]?B)", o.stdout)
    assert m, "Error: no memory value: " + (o.stderr or o.stdout)[:200]
    return round(float(m.group(1)) * UNIT[m.group(2)], 1)
rows = []; CPU = []
def cpu():      # seconds of processor time used so far
    t = subprocess.run(["ps", "-o", "time=", "-p", str(tlib.pid()[0])], capture_output=True, text=True).stdout.strip().replace("-", ":").split(":"); return sum(float(x) * k for x, k in zip(reversed(t), (1, 60, 3600, 86400)))
try:
    time.sleep(3); api("LoopOn", input="Code1"); api("AutoPauseOff", input="Code1"); api("Play", input="Code1"); time.sleep(5); idle = mem()
    WATCH = K.get("watch") == "1" and (time.time(), time.clock_gettime(time.CLOCK_UPTIME_RAW), api("TestReplayTrace", value="stallstart")[1]); assert not WATCH or "watching" in WATCH[2], "Error: this app has no stall recorder"
    api("StartRecording"); api("StartMultiCorder"); tlib.must_write({n: os.path.join(D, n) for n in ("P", "MC")}); t0 = time.time(); rows.append((0, mem())); CPU.append((0, cpu())); log = open(os.path.join(OUT, LABEL + "-memory.csv"), "w", buffering=1)
    while time.time() - t0 < MIN * 60:
        time.sleep(EV)
        if not tlib.alive(): stop = "the app is gone"; break
        rows.append(((time.time() - t0) / 60, mem())); CPU.append((rows[-1][0], cpu())); log.write("%.2f,%.1f,%.1f\n" % (*rows[-1], CPU[-1][1]))
        if HIS(): stop = "his HongMix started"; break
        if free() < 32: stop = "disk"; break
    before = rows[-1][1]; a = time.time(); api("StopRecording"); api("StopMultiCorder"); took = time.time() - a; high = before
    for _ in range(40): time.sleep(.5); high = max(high, mem())
    after = mem(); render = q.hs.state()["render"]; assert "dropped" in render, "Error: no drop count"; drops = render["dropped"]
    if WATCH: sp = os.path.join(OUT, LABEL + "-stall.txt"); api("TestReplayTrace", timeout=60, value="stalldump=" + sp); assert os.path.exists(sp), "Error: no stall record"; open(sp, "a").write("recorder times + %.3f = clock time (Unix)\n" % (WATCH[0] - WATCH[1]))
finally: tlib.quit_app(); time.sleep(1)
def slope(r):      # least squares, MB per hour
    n = len(r); mx = sum(x for x, _ in r) / n; my = sum(y for _, y in r) / n; return sum((x - mx) * (y - my) for x, y in r) / max(1e-9, sum((x - mx) ** 2 for x, _ in r)) * 60
def ordinary(f):      # only the outermost boxes count: a finished file still has the old fragment headers as plain bytes inside mdat
    kinds = []; at = 0; size = os.path.getsize(f)
    with open(f, "rb") as h:
        while at + 8 <= size:
            h.seek(at); b = h.read(16); n = int.from_bytes(b[:4], "big"); n = int.from_bytes(b[8:16], "big") if n == 1 else n or size - at
            if n < 8: return False
            kinds.append(b[4:8]); at += n
    return at == size and b"moof" not in kinds and kinds.count(b"moov") == 1
late = [r for r in rows if r[0] >= WARM]; res = {"label": LABEL, "minutes": round(rows[-1][0], 1), "tracks": TR, "codec": C, "stopped": stop, "idle_mb": idle, "at_min_mb": {k: min(rows, key=lambda r: abs(r[0] - k))[1] for k in range(0, int(MIN) + 1, 15)}, "cpu_percent": round((CPU[-1][1] - CPU[0][1]) / max(1, (CPU[-1][0] - CPU[0][0]) * 60) * 100, 1), "last_mb": before, "highest_mb": max(m for _, m in rows), "while_finishing_mb": high, "20s_after_stop_mb": after,
    "grows_mb_per_hour": round(slope(late), 2) if len(late) > 9 else None, "grows_first_second_half": [round(slope(h), 2) for h in (late[:len(late) // 2], late[len(late) // 2:])] if len(late) > 19 else None, "guess_12h_mb": round(before + slope(late) * (12 - rows[-1][0] / 60)) if len(late) > 9 else None, "stop_call_s": round(took, 2), "recorder": "on" if WATCH else "off", "render_drops": drops, "render_max_ms": render.get("maxMs"), "files": {}}
for n in ("P", "MC"):
    for f in glob.glob(os.path.join(D, n, "**", "*.mov"), recursive=True):
        st = json.loads(subprocess.run([q.FP, "-v", "error", "-show_streams", "-of", "json", f], capture_output=True, text=True).stdout)["streams"]; v = st[0]; last = None; gaps = 0; k = 0
        with subprocess.Popen([q.FP, "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=dts_time", "-of", "csv=p=0", f], stdout=subprocess.PIPE, text=True) as pr:
            for l in pr.stdout:
                try: t = float(l.strip().strip(","))
                except ValueError: continue
                if last is not None: gaps += max(0, round((t - last) * 60000 / 1001) - 1)
                last = t; k += 1
        res["files"][n] = {"mb": round(os.path.getsize(f) / 1e6), "pictures": k, "missing": gaps, "sound_tracks": len(st) - 1, "seconds": round(float(v["duration"]), 1), "ordinary_movie": ordinary(f)}
ok = not stop and not drops and res["grows_mb_per_hour"] is not None and res["grows_mb_per_hour"] < LIM and len(res["files"]) == 2 and all(x["missing"] == 0 for x in res["files"].values()) and res["files"]["P"]["sound_tracks"] == TR
json.dump(dict(res, rows=rows), open(os.path.join(OUT, LABEL + ".json"), "w")); print("PASS" if ok else "FAIL", LABEL, json.dumps(res), flush=True)
if ok: shutil.rmtree(D, ignore_errors=True)
elif os.path.isdir(D):      # unexplained: keep the recordings, the next test starts with an empty folder
    os.rename(D, D + "-kept-" + LABEL + time.strftime("-%H%M%S"))
