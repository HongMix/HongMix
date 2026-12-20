#!/usr/bin/env python3
"""3.0.2: how much does Replay's own compression cost, also in slow motion and after being recorded again?
  replay_quality.py <out-dir> <clip,clip,...> [sec=6 from=20]
Same encoder settings as the app (VideoToolbox): H.264 intra 100 Mb/s with the 1-s limit (what is really written is about 70 %) and
without it, HEVC intra quality 65 (no limit: constant quality), ProRes Proxy and LT. Then the recording of Program: HEVC / H.264
20 Mb/s with the limit, ProRes 422. Everything is compared with the clip itself; 'none' = the same recording without Replay before it."""
import json, os, re, shutil, statistics, subprocess, sys, tempfile
FF = "/opt/homebrew/opt/ffmpeg-full/bin/ffmpeg"; OUT, CLIPS = sys.argv[1], sys.argv[2].split(","); K = dict(x.split("=") for x in sys.argv[3:]); SEC, AT = float(K.get("sec", 6)), float(K.get("from", 20)); os.makedirs(OUT, exist_ok=True)
VT = "-realtime 0 -prio_speed 1 -allow_sw 0".split(); lim = lambda mb: ["-b:v", "%dM" % mb, "-maxrate", "%dM" % mb, "-bufsize", "%dM" % (2 * mb)]
FIRST = {"none": None, "h264_100": ["h264_videotoolbox", "-profile:v", "high", "-g", "1", *lim(100), *VT], "h264_100_nolimit": ["h264_videotoolbox", "-profile:v", "high", "-g", "1", "-b:v", "100M", *VT], "hevc_q65": ["hevc_videotoolbox", "-g", "1", "-q:v", "65", *VT], "proxy": ["prores_videotoolbox", "-profile:v", "proxy"], "lt": ["prores_videotoolbox", "-profile:v", "lt"]}
LAST = {"hevc20": ["hevc_videotoolbox", "-g", "120", *lim(20), *VT], "h264_20": ["h264_videotoolbox", "-profile:v", "high", "-g", "120", *lim(20), *VT], "prores422": ["prores_videotoolbox", "-profile:v", "standard"]}
def ff(*a):
    r = subprocess.run([FF, "-hide_banner", "-nostats", "-y", *map(str, a)], capture_output=True, text=True)
    if r.returncode: raise SystemExit("Error: ffmpeg " + " ".join(map(str, a))[:300] + "\n" + r.stderr[-600:])
    return r.stderr
def enc(src, dst, how, slow=1): ff("-i", src, "-an", *(["-vf", "setpts=%d*PTS,fps=60000/1001" % slow] if slow != 1 else []), "-fps_mode", "passthrough", "-c:v", *how, dst)
def compare(a, ref, d):
    log, vm = os.path.join(d, "p.log"), os.path.join(d, "v.json")
    e = ff("-i", a, "-i", ref, "-lavfi", f"[0:v]setpts=N,format=yuv420p,split=3[a][b][c];[1:v]setpts=N,format=yuv420p,split=3[x][y][z];[a][x]psnr=stats_file={log};[b][y]ssim;[c][z]libvmaf=n_threads=6:log_fmt=json:log_path={vm}", "-f", "null", "-"); y = [float(v) if v != "inf" else 99. for v in re.findall(r"psnr_y:(\S+)", open(log).read())]; v = [f["metrics"]["vmaf"] for f in json.load(open(vm))["frames"]]
    s = sorted(v); return {"pictures": len(y), "psnr": round(statistics.mean(y), 2), "psnr_worst": round(min(y), 2), "ssim": float(re.search(r"SSIM.*All:([\d.]+)", e).group(1)), "vmaf": round(statistics.mean(v), 2), "vmaf_worst_1pct": round(s[len(s) // 100], 2)}, y.index(min(y))
def crop(src, n, dst): ff("-i", src, "-vf", f"select=eq(n\\,{n}),crop=640:360:640:360,scale=1280:720:flags=neighbor", "-frames:v", "1", "-update", "1", dst)
ROWS = []
for clip in CLIPS:
    d = tempfile.mkdtemp(dir=os.environ.get("TMPDIR", "/tmp")); name = os.path.splitext(os.path.basename(clip))[0]
    try:
        ref, slow = os.path.join(d, "ref.mkv"), os.path.join(d, "slow.mkv"); ff("-ss", AT, "-t", SEC, "-i", clip, "-an", "-fps_mode", "passthrough", "-pix_fmt", "yuv420p", "-c:v", "ffv1", ref); ff("-i", ref, "-vf", "setpts=2*PTS,fps=60000/1001", "-c:v", "ffv1", slow); worst = None
        for f, how in FIRST.items():
            one = ref if how is None else os.path.join(d, f + ".mov")
            if how:
                enc(ref, one, how); m, at = compare(one, ref, d); worst = at if f == "h264_100" else worst; m.update(clip=name, replay=f, recorded="-", speed=1, mbps=round(os.path.getsize(one) * 8e-6 / (m["pictures"] * 1001 / 60000), 1)); ROWS.append(m); print(m, flush=True)
            for g, how2 in LAST.items():
                for sp, r in ((1, ref), (2, slow)):
                    two = os.path.join(d, "two.mov"); enc(one, two, how2, sp); m, _ = compare(two, r, d); m.update(clip=name, replay=f, recorded=g, speed=1 / sp); ROWS.append(m); print(m, flush=True)
                    if g == "hevc20" and sp == 1: shutil.copy(two, os.path.join(d, f + "-2.mov"))
        n = worst or 0; tiles = []
        for lab, src in [("source", ref)] + [(f, os.path.join(d, f + ".mov")) for f, h in FIRST.items() if h] + [(f + "+hevc20", os.path.join(d, f + "-2.mov")) for f in FIRST]:
            t = os.path.join(d, "t%02d.png" % len(tiles)); crop(src, n, t); tiles.append((lab, t))
        while len(tiles) % 4: tiles.append(tiles[0])
        ff(*[x for _, t in tiles for x in ("-i", t)], "-filter_complex", "".join("[%d:v]drawtext=text='%s':x=12:y=12:fontsize=40:fontcolor=white:box=1:boxcolor=black@0.7[q%d];" % (i, l, i) for i, (l, _) in enumerate(tiles)) + "".join("[q%d]" % i for i in range(len(tiles))) + "xstack=inputs=%d:layout=%s" % (len(tiles), "|".join("%d_%d" % (i % 4 * 1280, i // 4 * 720) for i in range(len(tiles)))), "-frames:v", "1", "-update", "1", os.path.join(OUT, "replay-quality-%s.png" % name))
    finally: shutil.rmtree(d, ignore_errors=True)
json.dump(ROWS, open(os.path.join(OUT, "replay-quality.json"), "w"), indent=1); print("REPLAYQUALITY", len(ROWS), "rows")
