#!/usr/bin/env python3
"""Exact Replay / Simple Delay lag from two recordings that started together (REC-PGM = Replay A, REC-SRC = CAM 1).
Every picture carries its source frame number, and both files get one frame per render tick, so the files are compared
by frame INDEX, every frame, with no time rounding and no sampling:
  lag(i) = i − j, where SRC frame j shows the same number as PGM frame i.
A source that shows a number twice (its own clock against the render clock) gives several j: the lag is then a range,
and a PGM frame only counts as off when no j fits. The source's own repeats can't be mistaken for the delay's.
  qc302_lag.py <pgm.mov> <src.mov> [name:from_s:to_s:delay_s ...]     (default: the windows of qc302_simple_delay func)
Per window: lag histogram (frames over the delay), PGM repeats / skips that are NOT in the source, longest freeze."""
import collections, json, os, subprocess, sys, re
BREW = os.environ.get("HOMEBREW_PREFIX", "/opt/homebrew")
FF = next((p for p in (BREW + "/opt/ffmpeg-full/bin/ffmpeg", BREW + "/opt/ffmpeg/bin/ffmpeg") if os.access(p, os.X_OK)), "ffmpeg")


def decode_whole(path, head=()):
    """[(pts, code or None)] of every frame."""
    w, h = 480, 270
    r = subprocess.run([FF, "-v", "info", *head, "-i", path, "-map", "0:v", "-vf", f"scale={w}:{h},format=gray,crop={w}:1:0:{h // 36},showinfo",
                        "-fps_mode", "passthrough", "-f", "rawvideo", "-"], capture_output=True, timeout=20000)
    pts = [float(x) for x in re.findall(rb"pts_time:\s*([-\d.]+)", r.stderr)]
    raw, out = r.stdout, []
    for i in range(min(len(raw) // w, len(pts))):
        row = raw[i * w:(i + 1) * w]
        lum = [row[(2 * k + 1) * w // 48] for k in range(24)]
        v = 0
        for l in lum: v = (v << 1) | (1 if l >= 128 else 0)
        out.append((pts[i], v if max(lum) - min(lum) >= 40 else None))
    return out


ERRORS = {}      # file: lines of errors its decoder wrote (decode)


def decode(path, check=True):
    """[(pts, code or None)] of every frame: only the lines with the code are cut out and scaled (far quicker than whole pictures). The first 10 s are read both ways first; not the same → the old way."""
    def read(head=()):
        w = 480; r = subprocess.run([FF, "-v", "level+info", *head, "-i", path, "-map", "0:v", "-vf", "crop=iw:2*trunc(ih/540):0:2*trunc(ih*7/540),format=gray,scale=480:1,showinfo", "-fps_mode", "passthrough", "-f", "rawvideo", "-"], capture_output=True, timeout=20000)
        pts = [float(x) for x in re.findall(rb"pts_time:\s*([-\d.]+)", r.stderr)]; raw, out = r.stdout, []; at = [(2 * k + 1) * w // 48 for k in range(24)]
        for i in range(min(len(raw) // w, len(pts))):
            o = i * w; lum = [raw[o + x] for x in at]; v = 0
            for l in lum: v = (v << 1) | (1 if l >= 128 else 0)
            out.append((pts[i], v if max(lum) - min(lum) >= 40 else None))
        if not head: ERRORS[path] = sum(b"[error]" in x or b"[fatal]" in x for x in r.stderr.split(b"\n")) + (r.returncode != 0)
        return out
    if check:
        ten = ("-t", "10"); x, y = read(ten), decode_whole(path, ten)
        if x != y or len(x) < 100: print("the quick reader differs: the old way", path[-40:], len(x), len(y), sum(a != b for a, b in zip(x, y)), flush=True); return decode_whole(path)
    return read()


LOST = -1       # a frame the recorder itself dropped (a hole in the file's timestamps): not a delay fault, reported by name


def grid(frames, fps):
    """One entry per output frame, by timestamp, so a frame missing in the file does not shift everything after it."""
    if len(frames) < 3: return frames
    t1 = frames[1][0]; out = [frames[0]]
    for t, c in frames[1:]:
        k = 1 + round((t - t1) * fps)
        while len(out) < k: out.append((round(t1 + (len(out) - 1) / fps, 4), LOST))
        if len(out) == k: out.append((t, c))
    return out


def analyse(pgm, src, a, b, delay_frames, base=None, slack=8):
    """Frames a..b (indices) of pgm against src. lag = i − j − delay_frames; base = the constant lag (None: the mode)."""
    where = collections.defaultdict(list)
    for j, (_, c) in enumerate(src):
        if c is not None and c != LOST: where[c].append(j)
    ranges = []                                     # per PGM frame: the set of possible lags
    for i in range(a, min(b, len(pgm))):
        c = pgm[i][1]
        js = [i - j - delay_frames for j in where.get(c, ()) if abs(i - j - delay_frames) <= slack] if c is not None else []
        ranges.append(js)
    votes = collections.Counter(l for r in ranges for l in r)
    if not votes: return {"frames": len(ranges), "unmatched": len(ranges)}
    if base is None: base = votes.most_common(1)[0][0]
    hist = collections.Counter(); unmatched = lost = 0
    for k, r in enumerate(ranges):
        if not r:
            j = a + k - delay_frames - base
            if pgm[a + k][1] == LOST or (0 <= j < len(src) and src[j][1] == LOST): lost += 1
            else: unmatched += 1
            continue
        hist[min((l - base for l in r), key=abs)] += 1
    rep = skip = 0; run = best = 0
    for k in range(1, len(ranges)):
        i = a + k; j = i - delay_frames - base      # where this PGM frame should have come from
        if not (0 < j < len(src)): continue
        p0, p1, s0, s1 = pgm[i - 1][1], pgm[i][1], src[j - 1][1], src[j][1]
        if None in (p0, p1, s0, s1) or LOST in (p0, p1, s0, s1): continue
        if p1 == p0 and s1 != s0: rep += 1
        if p1 - p0 > max(1, s1 - s0): skip += 1
        run = run + 1 if p1 == p0 else 0
        best = max(best, run)
    return {"frames": len(ranges), "base_lag": base, "hist": dict(sorted(hist.items())), "unmatched": unmatched, "lost_by_recorder": lost,
            "added_repeats": rep, "added_skips": skip, "longest_freeze_frames": best}


FUNC = [("LIVE", 102, 109.5, 0), ("5s", 5.4, 19.5, 150), ("hold", 26, 39.5, 271), ("+10", 42, 54.5, 571), ("-10", 57, 69.5, 271),
        ("15s", 87, 99.5, 450), ("12s", 112, 124.5, 360), ("back", 142, 151.5, 360), ("both7", 156, 167.5, 210)]

if __name__ == "__main__":
    p, s = decode(sys.argv[1]), decode(sys.argv[2])
    fps = 30.0
    st = collections.Counter(b[1] - a[1] for a, b in zip(s, s[1:]) if a[1] is not None and b[1] is not None)
    print(f"SRC repeats {st[0]} skips {st[2]} of {sum(st.values())}")
    wins = [(n, float(a), float(b), round(float(d) * fps)) for n, a, b, d in (x.split(":") for x in sys.argv[3:])] or FUNC
    for n, a, b, d in wins:
        print(f"  {n:6s}", json.dumps(analyse(p, s, int(a * fps), int(b * fps), d)))
