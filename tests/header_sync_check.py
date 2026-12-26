"""3.0.2: is the sound where the picture is, for ffmpeg AND for Apple's players, at the start, in the middle and at the end (within 1 ms)?
Called by tests/header_sync.sh: header_sync_check.py <work folder with ./t> <label> [other disk]"""
import array, glob, json, os, re, subprocess, sys
W, LABEL, DISK = sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else None; B = os.environ["FFBIN"]; AV = os.environ["AVSYNC"]; P = 1001 / 60; bad = 0
def sh(*a): return subprocess.run(a, capture_output=True, text=True)
def ff(f):
    v = sorted(float(x.strip(",")) for x in sh(B + "/ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "packet=pts_time", "-of", "csv=p=0", f).stdout.split())
    l = [(float(a), float(b)) for a, b in re.findall(r"pts_time:([\d.-]+)\s+.*?YAVG=([\d.]+)", sh(B + "/ffmpeg", "-v", "error", "-copyts", "-i", f, "-vf", "format=yuv420p,signalstats,metadata=print:key=lavfi.signalstats.YAVG:file=-", "-an", "-f", "null", "-").stdout, re.S)]
    fl = ([l[0][0]] if l and l[0][1] > 120 else []) + [b[0] for a, b in zip(l, l[1:]) if a[1] < 120 < b[1]]
    s = array.array("h"); s.frombytes(subprocess.run([B + "/ffmpeg", "-v", "error", "-copyts", "-i", f, "-vn", "-af", "aresample=async=1:first_pts=0", "-ac", "1", "-ar", "48000", "-f", "s16le", "-"], capture_output=True).stdout); on = []; last = -99999
    for i, x in enumerate(s):
        if abs(x) > 3000:
            if i - last > 9600: on.append(i / 48000)
            last = i
    return v, fl, on
def pairs(fl, on): return [round((min(on, key=lambda t: abs(t - m)) - m) * 1000, 1) for m in fl if m > .1 and on and min(abs(t - m) for t in on) < .2]      # not the one at 0: sound that is too early is cut off there
def three(d): return [d[0], d[len(d) // 2], d[-1]] if d else None
def look(name, f, frames=None, want_av=True, want_gap=True):
    global bad
    v, fl, on = ff(f); a = json.loads(sh(AV, f).stdout or "{}") if not f.endswith(".ts") else None; gaps = [(y - x) * 1000 for x, y in zip(v, v[1:])]; x, y = pairs(fl, on), pairs(a.get("flash", []), a.get("beep", [])) if a is not None else None
    sec = len(v) * P / 1000; heard = min(len(on), len(a.get("beep", [])) if a is not None else 99); full = not want_av or heard >= int(sec / .5005)       # a beep every half second: none may be missing
    ok = full and len(v) > 0 and (frames is None or len(v) == frames) and (a is None or a.get("pictures") == len(v)) and all(abs(d) <= 1 for d in x + (y or [])) and (not want_av or (bool(x) and (y is None or bool(y)))) and (not want_gap or not gaps or abs(gaps[0] - P) < 1)
    bad += not ok; print("PASS" if ok else "FAIL", LABEL, name, "pictures", len(v), "apple", a and (a.get("pictures"), a.get("error")), "first gap", gaps and round(gaps[0], 1), "ffmpeg", three(x), "apple", three(y) if y is not None else "-", "beeps", len(on), len(a.get("beep", [])) if a is not None else "-", flush=True); return len(v)
def extra(name, f):       # says which picture one reader has and the other has not (no judgement)
    v = ff(f)[0]; a = json.loads(sh(AV, f).stdout or "{}").get("pts", [])
    if len(a) == len(v): return
    twice = [round(y, 4) for x, y in zip(a, a[1:]) if y - x < P / 2000]; alone = [round(t, 4) for t in a if not v or min(abs(t - u) for u in v) > P / 2000]; miss = [round(u, 4) for u in v if not a or min(abs(t - u) for t in a) > P / 2000]
    long = [(round(x, 4), round((y - x) * 1000, 2)) for x, y in zip(v, v[1:]) if abs((y - x) * 1000 - P) > .5]
    print("     ", name, "apple only:", alone, "apple twice within half a picture:", twice, "ffmpeg only:", miss, "uneven steps (ffmpeg):", long, "last", round(v[-1], 4) if v else None, round(a[-1], 4) if a else None, flush=True)
def rec(pat, codec, sec, *o): return {k: int(float(v)) for k, v in re.findall(r"(\w+)=([\d.-]+)", sh(W + "/t", pat, codec, str(sec), *o).stdout)}
for box, cs in (("mov", ("h264", "hevc", "prores")), ("mp4", ("h264", "hevc")), ("ts", ("h264",))):
    for c in cs:
        p = f"{W}/a%d.{box}"; n = rec(p, c, 20); look(f"{c}-{box} 20 s", f"{W}/a0.{box}", n["pushed"])
        for s in (.2, .5, .9): n = rec(p, c, s); look(f"{c}-{box} stopped after {s} s", f"{W}/a0.{box}", n["pushed"], want_av=s > .6)
for box in ("mov", "mp4"):       # new file every 3 s: each part, then all of them joined again
    for f in glob.glob(W + "/s*"): os.remove(f)
    n = rec(f"{W}/s%d.{box}", "h264", 12, "split=3"); fs = sorted(glob.glob(f"{W}/s*.{box}")); tot = sum(look(f"h264-{box} part {k + 1} of {len(fs)}", f) for k, f in enumerate(fs))
    if tot != n["pushed"]: bad += 1; print("FAIL", LABEL, "parts hold", tot, "of", n["pushed"])
    open(W + "/list", "w").write("".join(f"file '{f}'\n" for f in fs)); j = f"{W}/joined.{box}"; sh(B + "/ffmpeg", "-y", "-v", "error", "-f", "concat", "-safe", "0", "-i", W + "/list", "-c", "copy", j); look(f"h264-{box} parts joined", j, n["pushed"]); extra(f"h264-{box} parts joined", j)
    # laid end to end as an editing program does (every part decoded on its own): this one says whether the parts themselves fit together
    e = f"{W}/edited.mov"; m = "".join(f"[{k}:v][{k}:a]" for k in range(len(fs)))
    sh(B + "/ffmpeg", "-y", "-v", "error", *[x for f in fs for x in ("-i", f)], "-filter_complex", f"{m}concat=n={len(fs)}:v=1:a=1[v][a]", "-map", "[v]", "-map", "[a]", "-fps_mode", "passthrough", "-video_track_timescale", "60000", "-c:v", "prores_ks", "-profile:v", "0", "-c:a", "pcm_s16le", e)
    look(f"h264-{box} parts edited together", e, n["pushed"]); extra(f"h264-{box} parts edited together", e)
if DISK:                        # the backup file is written by the same code, on another disk
    for c in ("h264", "hevc"): n = rec(f"{W}/m%d.mov", c, 6, f"mirror={DISK}/b"); [look(f"{c}-mov backup file", f, n["pushed"]) for f in glob.glob(DISK + "/b/*.mov")] or print("FAIL", LABEL, "no backup file"); [os.remove(f) for f in glob.glob(DISK + "/b/*.mov")]
print("header sync:", LABEL, "PASS" if not bad else f"FAIL {bad}"); sys.exit(bad > 0)
