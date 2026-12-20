import glob, json, os, re, subprocess, sys
W, B = sys.argv[1], os.environ["FFBIN"]; bad = 0; P = 1001 / 60000
def sh(*a): return subprocess.run(a, capture_output=True, text=True)
def look(f):
    d = {"file": os.path.basename(f), "kb": os.path.getsize(f) // 1000}
    v = [float(x.strip(",")) for x in sh(B + "/ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "packet=pts_time", "-of", "csv=p=0", f).stdout.split()]; v.sort()
    d["frames"] = len(v); g = [(b - a) * 1000 for a, b in zip(v, v[1:])]; d["first_ms"] = round(g[0], 1) if g else None; d["gap_ms"] = [round(min(g[1:]), 1), round(max(g[1:]), 1)] if len(g) > 1 else None
    d["holes"] = sum(max(0, round(x / 1000 / P) - 1) for x in g); d["errors"] = len(sh(B + "/ffmpeg", "-v", "error", "-i", f, "-f", "null", "-").stderr.split("\n")) - 1
    lum = [(float(a), float(b)) for a, b in re.findall(r"pts_time:([\d.-]+)\s+.*?YAVG=([\d.]+)", sh(B + "/ffmpeg", "-v", "error", "-copyts", "-i", f, "-vf", "signalstats,metadata=print:key=lavfi.signalstats.YAVG:file=-", "-an", "-f", "null", "-").stdout, re.S)]
    flash = [b[0] for a, b in zip(lum, lum[1:]) if a[1] < 120 < b[1]] + ([lum[0][0]] if lum and lum[0][1] > 120 else []); flash.sort()
    raw = subprocess.run([B + "/ffmpeg", "-v", "error", "-copyts", "-i", f, "-vn", "-af", "aresample=async=1:first_pts=0", "-ac", "1", "-ar", "48000", "-f", "s16le", "-"], capture_output=True).stdout
    import array; s = array.array("h"); s.frombytes(raw[:len(raw) // 2 * 2]); on = []; last = -9999
    for i, x in enumerate(s):
        if abs(x) > 3000:
            if i - last > 9600: on.append(i / 48000)
            last = i
    off = [(min(on, key=lambda t: abs(t - m)) - m) * 1000 for m in flash if on and min(abs(t - m) for t in on) < .2]
    d["av_first_ms"], d["av_last_ms"], d["av_n"] = (round(off[0], 1), round(off[-1], 1), len(off)) if off else (None, None, 0); return d
def run(name, pat, codec, sec, *o, want="whole"):
    global bad
    r = sh(W + "/t", pat, codec, str(sec), *o); c = {k: float(v) for k, v in re.findall(r"(\w+)=([\d.-]+)", r.stdout)}; fs = sorted(glob.glob(pat.replace("%d", "*")), key=lambda f: int(re.findall(r"(\d+)\.\w+$", f)[0])); L = [look(f) for f in fs]
    n = sum(x["frames"] for x in L); pushed = int(c.get("pushed", 0)); first = all(x["first_ms"] is None or abs(x["first_ms"] - P * 1000) < 1.5 for x in L); av = all(x["av_first_ms"] is None or (abs(x["av_first_ms"]) < 5 and abs(x["av_last_ms"]) < 5) for x in L); clean = not any(x["errors"] for x in L)
    if want == "whole": ok = n == pushed and len(L) == c.get("parts") and not c.get("lost") and not c.get("close_errors") and first and av and clean
    elif want == "killed": ok = bool(c.get("killed")) and (float(o[0].split("=")[1]) < 2300 or (n > 0 and clean and pushed - n <= 135 and first and av))      # up to two fragments (2 s)
    elif want == "full": ok = (c.get("close_errors", 0) > 0 or c.get("state") == 3 or c.get("warnings", 0) > 0) and n > 0 and clean
    else: ok = pushed - n == int(c.get("lost", -1)) and clean                                                                   # slow: every missing picture is counted
    bad += not ok; print("PASS" if ok else "FAIL", name, "pushed", pushed, "in files", n, {k: v for k, v in c.items() if k not in ("pushed",)}, L if len(L) < 3 else L[:2] + [f"… {len(L)} files"], flush=True)
    for f in fs: os.remove(f)
for box, cs in (("mov", ("h264", "hevc", "prores")), ("mp4", ("h264", "hevc")), ("ts", ("h264", "hevc"))):
    for c in cs:
        for s in (0.1, 0.5, 1, 1.1, 5): run(f"{c}-{box} {s} s", f"{W}/a%d.{box}", c, s)
        for ms in (200, 700, 1300, 2500, 4000): run(f"{c}-{box} killed after {ms} ms", f"{W}/k%d.{box}", c, 20, f"kill={ms}", want="killed")
        run(f"{c}-{box} split every 0.5 s, slow clean-up", f"{W}/s%d.{box}", c, 8, "split=0.5", "clean=300")
for ms in (200, 400, 600, 1000, 2000):
    for ev in (1, 10): run(f"disk stands {ms} ms every {ev} s", f"{W}/w%d.mov", "h264", 25 if ev > 1 else 12, f"write={ms},{ev}", want="slow")
if os.path.isdir("/Volumes/hmfull"): run("disk full", "/Volumes/hmfull/f%d.mov", "prores", 12, want="full")
print("output files:", "PASS" if not bad else f"FAIL {bad}"); sys.exit(bad > 0)
