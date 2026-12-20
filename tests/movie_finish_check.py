"""3.0.2: a kill or a full disk at any point while a recording is being finished must not lose what was recorded (tests/movie_finish_test.c).
movie_finish_check.py <folder with mf, pcm (Apple's reader) and the recordings k-h264.mov, k-prores.mov>; $B = ffmpeg's bin folder"""
import os, re, subprocess, sys
X = sys.argv[1]; B = os.environ["B"]; fail = 0
OLD = "+frag_custom+empty_moov+default_base_moof"      # 3.0.1: fragments to the end
def sh(*a): return subprocess.run(a, capture_output=True, text=True)
def cont(f):     # all that ffmpeg reads: checksum of every packet, in order, per track
    r = sh(B + "/ffmpeg", "-v", "error", "-i", f, "-map", "0", "-c", "copy", "-f", "framemd5", "-"); l = [x.split(",") for x in r.stdout.split("\n") if x and x[0] != "#"]
    return [[x[5].strip() for x in l if int(x[0]) == s] for s in (0, 1)], len([e for e in r.stderr.split("\n") if e.strip()])
def apple(f): return int((re.findall(r"samples (\d+)", sh(X + "/pcm", f).stdout) or [0])[0])
for src, ext in (("k-h264", "mov"), ("k-h264", "mp4"), ("k-prores", "mov")):
    i, o = f"{X}/{src}.mov", f"{X}/cut.{ext}"; ref, _ = cont(i)
    r = sh(X + "/mf", "cut", i, o, "-1").stdout; n = int(re.search(r"wrote (\d+)", r).group(1)); fl = int(re.search(r"fragments (\d+)", r).group(1)); g, e = cont(o); same = g == ref and not e; fail += not same
    print("PASS" if same else "FAIL", src, ext, "finished file: pictures", len(g[0]), "same", g[0] == ref[0], "sound packets", len(g[1]), "same", g[1] == ref[1], "errors", e, "Apple sound samples", apple(o), "|", r.strip())
    for mode in ("cut", "full"):
        pts = sorted({c for c in [0, 1, 7, 8, 9, 100] + [n * k // 12 for k in range(1, 12)] + [n - k for k in (200, 100, 60, 40, 33, 32, 25, 24, 17, 16, 15, 9, 8, 7, 4, 1)] if c >= 0}); bad = []; old = []; torn = []; low = 10 ** 9; es = 0
        for c in pts:
            sh(X + "/mf", mode, i, o, str(c)); g, e = cont(o); k = len(g[0]); low = min(low, k); es = max(es, e)
            whole = all(x[:-1] == y[:max(0, len(x) - 1)] for x, y in zip(g, ref))       # the very last packet may be torn, as ever
            if (k < fl or not whole) and n - 16 < c < n and mode == "cut": torn.append(c); continue      # inside the one 16-byte write at the front: a kill cannot split it
            if k < fl or not whole:                      # a half-written last fragment: is that new, or did 3.0.1's way of writing lose it too?
                os.environ["FLAGS"] = OLD; sh(X + "/mf", mode, i, o, str(c)); del os.environ["FLAGS"]; was, _ = cont(o)
                (old if len(was[0]) <= k and whole else bad).append((c, k, len(was[0])))
        fail += bool(bad); print("PASS" if not bad else "FAIL", src, ext, {"cut": "killed", "full": "disk full"}[mode], f"at {len(pts)} points: at least {low} of {len(ref[0])} pictures left (finished fragments: {fl}); worse than before at", bad, "torn fragment, as before, at", old, "inside the last write", torn, "most error lines", es, flush=True)
sys.exit(fail > 0)
