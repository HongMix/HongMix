"""3.0.2: the index made after the stop (mc_movie.c) against the one ffmpeg makes while recording (hybrid_fragmented): the same movie, for ffmpeg and for Apple's players?
movie_index_check.py <work folder with mf, mi, mi-asan, avsync and pcm> <recording>...      $B = ffmpeg's bin folder; QUICK=1 leaves out the long damage run"""
import json, os, re, shutil, struct, subprocess, sys
X, SRC = sys.argv[1], sys.argv[2:]; B = os.environ["B"]; fail = 0
FR, HY = "+frag_custom+empty_moov+delay_moov+default_base_moof", "+frag_custom+empty_moov+delay_moov+default_base_moof+hybrid_fragmented"
def sh(*a, **e): return subprocess.run([str(x) for x in a], capture_output=True, text=True, env=dict(os.environ, **e))
def say(ok, *a): global fail; fail += not ok; print("PASS" if ok else "FAIL", *a, flush=True)
def make(i, o, tracks, flags, hours=.006): r = sh(X + "/mf", "long", i, o, hours, tracks, 0, FLAGS=flags); assert r.returncode == 0, (i, o, r.stdout[-300:], r.stderr[-300:])
def tree(f):     # every box of the index except where things lie in the file
    out = {}; h = open(f, "rb"); h.seek(0, 2); end = h.tell()
    def walk(a, e, path):
        seen = {}
        while a + 8 <= e:
            h.seek(a); b = h.read(16); n, t = struct.unpack(">I4s", b[:8]); t = t.decode("latin1"); k = 8
            if n == 1: n, k = struct.unpack(">Q", b[8:])[0], 16
            if n < k: n = e - a
            seen[t] = seen.get(t, 0) + 1; p = f"{path}/{t}{seen[t]}"
            if t in ("moov", "trak", "mdia", "minf", "stbl", "edts", "udta"): walk(a + k, a + n, p)
            elif path: h.seek(a + k); out[p] = h.read(n - k)
            a += n
    walk(0, end, ""); return out
def packets(f): r = sh(B + "/ffmpeg", "-v", "warning", "-i", f, "-map", "0", "-c", "copy", "-f", "framemd5", "-"); return [l for l in r.stdout.split("\n") if l and l[0] != "#"], [re.sub(r" @ 0x[0-9a-f]+", "", l) for l in r.stderr.split("\n") if l.strip()]
def probe(f):
    j = json.loads(sh(B + "/ffprobe", "-v", "error", "-show_streams", "-show_format", "-show_entries", "packet=stream_index,pts,dts,duration,size,flags", "-of", "json", f).stdout); j["format"].pop("filename"); j["format"].pop("size"); j["format"].pop("bit_rate"); return j
def apple(f): w = f + ".wav"; r = sh("afconvert", "-f", "WAVE", "-d", "LEI16", f, w); n = os.path.getsize(w) if os.path.exists(w) else -1; n > 0 and os.remove(w); return json.loads(sh(X + "/avsync", f).stdout or "{}"), re.sub(r"buffers \d+ ", "", sh(X + "/pcm", f).stdout.replace(f, "")), n
PLACE = ("stco1", "co641", "stsc1")
for i in SRC:
    name = os.path.basename(i).split(".")[0]; pro = "prores" in name
    for ext in ("mov",) if pro else ("mov", "mp4"):
        for tracks in (0, 1, 2, 8):
            a, h = f"{X}/a.{ext}", f"{X}/h.{ext}"; long = .0022 if pro or name[-1] == "b" else .006; make(i, a, tracks, FR, long); make(i, h, tracks, HY, long); shutil.copy(a, X + "/frag." + ext); r = sh(X + "/mi", "one", a); bad = []
            if "result=0" not in r.stdout: say(False, name, ext, tracks, "sound tracks: not finished", r.stdout.strip(), r.stderr[-200:]); continue
            ta, th = tree(a), tree(h); bad += [f"{k}: {ta.get(k, b'')[:60].hex()} / {th.get(k, b'')[:60].hex()}" for k in sorted(set(ta) | set(th)) if ta.get(k) != th.get(k) and not k.endswith(PLACE)]
            lab = [k for k in ta if k.endswith("stsd1") and ta[k] != th.get(k) and len(ta[k]) == len(th.get(k, b"")) and b"esds" in ta[k] and all(x == y or 10 <= n - ta[k].rfind(b"\x04\x80\x80\x80") < 18 or (b"btrt" in ta[k] and 8 <= n - ta[k].rfind(b"btrt") < 16) for n, (x, y) in enumerate(zip(ta[k], th[k])))]      # ffmpeg writes the measured AAC bitrate into this label, we leave the set one
            bad = [b for b in bad if b.split(":")[0] not in lab]; pa, ph = packets(a), packets(h); bad += ["packets"] * (pa[0] != ph[0]) + ["messages " + str(pa[1][:2])] * (pa[1] != ph[1]); bad += ["ffprobe"] * (probe(a) != probe(h)); qa, qh = apple(a), apple(h); bad += [f"Apple {k}: " + (str([(l1, l2) for l1, l2 in zip(x.split("\n"), y.split("\n")) if l1 != l2][:3] + [x.count("\n"), y.count("\n")]) if isinstance(x, str) else f"{str(x)[:200]} / {str(y)[:200]}") for k, x, y in zip(("reader", "sound", "afconvert"), qa, qh) if x != y]
            say(not bad, name, ext, tracks, "sound tracks: packets", len(pa[0]), "Apple", qa[1].split("\n")[0][:60], "afconvert bytes", qa[2], "| different:", bad[:6], "bitrate labels", len(lab), "|", r.stdout.strip()[:170])
# a pause in the sound (the recorder dropped some) becomes silence: every sample before and after it stays at its own time, for ffmpeg and for Apple
for i in [x for x in SRC if "prores_standard" in x]:
    f, g = X + "/p.mov", X + "/pd.mov"; make(i, f, 1, FR); shutil.copy(f, g); r = sh(X + "/mi", "one", g); raw = lambda x: subprocess.run([B + "/ffmpeg", "-v", "error", "-i", x, "-map", "0:a:0", "-c", "copy", "-f", "s16le", "-"], capture_output=True).stdout
    d = raw(f); at = 0; want = bytearray(); gaps = []
    for l in sh(B + "/ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "packet=pts,size", "-of", "csv=p=0", f).stdout.split():
        pts, n = [int(x) for x in l.split(",")[:2]]
        if pts * 4 > len(want): gaps.append((round(len(want) / 192000, 3), pts - len(want) // 4)); want += bytes(pts * 4 - len(want))
        want[pts * 4:pts * 4 + n] = d[at:at + n]; at += n
    w = X + "/pd.wav"; sh("afconvert", "-f", "WAVE", "-d", "LEI16", g, w); a = open(w, "rb").read(); a = a[a.index(b"data") + 8:]; have = raw(g); n = len(packets(g)[0]); os.remove(w)
    say(bool(gaps) and have == bytes(want) and a == bytes(want) and n < 10 * len(packets(f)[0]), "pauses at (second, samples)", gaps, "filled with silence: every sample at its time, ffmpeg", have == bytes(want), "Apple", a == bytes(want), "| samples", len(want) // 4, "packets for ffmpeg", n, "|", r.stdout.strip()[:120])
# a kill or a full disk at any point of it: the recording is there, byte for byte, or finished
for i in SRC[:2]:
    f = f"{X}/frag2.mov"; make(i, f, 1, FR, .0022 if "prores" in i else .006); was = packets(f)[0]; size = os.path.getsize(f); raw = open(f, "rb").read(); g = X + "/k.mov"; shutil.copy(f, g); n = int(re.search(r"wrote=(\d+)", sh(X + "/mi", "one", g).stdout).group(1)); pts = sorted({0, 1, 4, 8, 12, 16, n - 17, n - 16, n - 15, n - 8, n - 1, n} | {n * k // 24 for k in range(1, 24)})
    for mode in ("cut", "full"):
        bad = []
        for c in pts:
            shutil.copy(f, g); sh(X + "/mi", mode, g, c); p, e = packets(g); d = open(g, "rb").read()
            if p != was or (mode == "full" and c < n and d != raw) or (mode == "cut" and c < n and d[:size] != raw): bad.append((c, len(p), e[:1]))
            if apple(g)[0].get("error") and c == n: bad.append((c, "Apple"))
        say(not bad, os.path.basename(i), {"cut": "killed", "full": "disk full"}[mode], "at", len(pts), "points of the finish (", n, "bytes ): all", len(was), "packets there every time; wrong at", bad[:5])
for i in SRC[:3]:
    f = f"{X}/frag3.mov"; make(i, f, 2, FR, .001); r = sh(X + "/mi-asan", "fuzz", f, 300 if os.environ.get("QUICK") else 5000, 7, X + "/z.mov"); say(r.returncode == 0 and not r.stderr, os.path.basename(i), r.stdout.strip()[-200:], r.stderr[:600])
print("movie index:", "PASS" if not fail else f"FAIL {fail}"); sys.exit(fail > 0)
