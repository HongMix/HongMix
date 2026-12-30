# Runs recpause_test case by case and reads the files. See run.sh.
import array, glob, os, subprocess, sys
W, cases = sys.argv[1], sys.argv[2:]
FF = os.environ.get("FFBIN", "/opt/homebrew/bin")
bad = 0

def run(*a): return subprocess.run(a, capture_output=True, text=True)
def check(ok, text):
    global bad
    print(("  ok    " if ok else "  FAIL  ") + text)
    bad += not ok
def times(p, kind):                 # (pts, duration) of every packet
    out = run(FF + "/ffprobe", "-v", "error", "-select_streams", kind, "-show_entries", "packet=pts_time,duration_time", "-of", "csv=p=0", p).stdout
    return [(float(r[0]), float(r[1])) for r in (l.split(",") for l in out.split() if l) if len(r) > 1 and "N/A" not in r[:2]]
def length(p, kind):
    v = run(FF + "/ffprobe", "-v", "error", "-select_streams", kind, "-show_entries", "stream=duration", "-of", "csv=p=0", p).stdout.strip().split("\n")[0].strip(",")
    try: return float(v)
    except ValueError: return -1
def numbers(p):                     # the number each decoded picture carries
    d = subprocess.run([FF + "/ffmpeg", "-v", "error", "-i", p, "-map", "0:v", "-fps_mode", "passthrough", "-vf", "crop=iw:ih/8:0:ih*5/16,scale=16:1:flags=area,format=gray", "-f", "rawvideo", "-"], capture_output=True).stdout
    return [sum((d[i + b] > 127) << b for b in range(16)) for i in range(0, len(d) - 15, 16)]
def clicks(p):                      # when the clicks are, in seconds of the file
    a = array.array("h", subprocess.run([FF + "/ffmpeg", "-v", "error", "-i", p, "-map", "0:a:0", "-ac", "1", "-af", "aresample=async=1:first_pts=0", "-ar", "48000", "-f", "s16le", "-"], capture_output=True).stdout)
    at, i = [], 0
    while i < len(a):
        if abs(a[i]) > 8000: at.append(i / 48000); i += 480         # two clicks can be close together: the time between them was paused
        else: i += 1
    return at

def file(p, name, cuts, last, frame, shared, first=0):
    """`cuts` = [(first picture paused, first picture after)], `last` = pictures handed over. Own encoder: exactly those are gone."""
    n = numbers(p)
    if not n: return check(False, f"{name}: no pictures")
    check(all(b > a for a, b in zip(n, n[1:])), f"{name}: {len(n)} pictures, {n[0]}-{n[-1]}, none twice or out of order")
    # the sound of a picture or two can be in already when the pause comes: that picture is recorded too; a shared encoder goes on with a keyframe (1 s at most)
    slack = 2; wait = round(1 / frame) + 5 if shared else 3
    have = set(n); inside = [k for a, b in cuts for k in range(a + slack, b) if k in have]
    check(not inside, f"{name}: no picture of a pause is in the file {inside[:5]}")
    must = [k for k in range(first, last) if not any(a <= k < b + wait for a, b in cuts)]
    gone = [k for k in must if k not in have and k >= n[0]]
    check(not gone and n[0] <= first + (5 if not shared else 65), f"{name}: nothing else is missing {gone[:5]}")
    v, a = times(p, "v"), times(p, "a")
    t = sorted(x[0] for x in v)
    hole = max([abs(y - x - frame) for x, y in zip(t, t[1:])] or [9])
    check(len(t) == len(n) and hole < 0.0015, f"{name}: picture times without a hole (off by {hole * 1000:.2f} ms at most)")
    hole = max([abs(y[0] - x[0] - x[1]) for x, y in zip(a, a[1:])] or [9])
    check(hole < 0.0015, f"{name}: sound times without a hole (off by {hole * 1000:.2f} ms at most)")
    lv, la = length(p, "v"), length(p, "a:0")
    check(abs(lv - len(n) * frame) < 0.002, f"{name}: picture {lv:.3f} s = {len(n)} pictures")
    check(abs(lv - la) <= frame + 0.0005, f"{name}: sound {la:.3f} s, picture {lv:.3f} s: within one picture")
    want = {k: i * frame for i, k in enumerate(n) if k % 60 == 0}; at = clicks(p)
    # beside a cut a click can be a sample or two short, never in another place
    far = [min([abs(c - x) for x in at] or [9]) for k, c in want.items()]
    check(max(far or [0]) < 0.004, f"{name}: {len(far)} clicks with their pictures after every pause (off by {max(far or [0]) * 1000:.1f} ms at most)")
    stray = [x for x in at if min([abs(c - x) for c in want.values()] or [9]) > 0.004]
    check(not stray, f"{name}: no click of a pause {stray[:3]}")
    e = run(FF + "/ffmpeg", "-v", "error", "-i", p, "-f", "null", "-").stderr.strip()
    check(not e, f"{name}: decodes without an error {e[:160]}")

for case in cases:
    d = f"{W}/{case}"; os.makedirs(d + "/backup")
    print("== " + case)
    os.makedirs(d + "/other")
    small = os.environ.get("SMALL", "")
    if case in ("disk", "backup", "empty") and not small: check(False, "no second disk"); continue
    r = run(W + "/t", case, d, *([small] if case in ("disk", "backup", "empty") else []))
    if r.returncode:
        check(False, f"the test ended with {r.returncode}: {r.stderr[-400:]}"); continue
    rows = [(l.split()[0], dict(x.split("=", 1) for x in l.split()[1:])) for l in r.stdout.split("\n") if l.startswith(("pause ", "resume ", "split ", "snap ", "run "))]
    outs = [dict(x.split("=", 1) for x in l.split()) for l in r.stdout.split("\n") if l.startswith("out=")]
    end = next(x for w, x in rows if w == "run"); count = int(end["count"]); frame = int(end["fps_den"]) / int(end["fps_num"])
    check(all(x["rc"] == "0" for w, x in rows if w in ("pause", "resume")), "every pause and resume was taken")
    split = next((int(x["k"]) for w, x in rows if w == "split"), None)
    for o in outs:
        i, cuts, since = o["out"], [], None
        for w, x in rows:
            if x.get("i") != i: continue
            if w == "pause": since = int(x["k"])
            elif w == "resume" and since is not None: cuts.append((since, int(x["k"]))); since = None
        if since is not None: cuts.append((since, count))
        check(o["lost"] == "0" and o["dropped"] == "0" and o["errors"] == "0", f"out{i}: lost {o['lost']}, dropped {o['dropped']}, errors {o['errors']}")
        shared, last = case.startswith("shared"), count
        if case == "empty":
            check(o["no_picture"] == "1" and not os.path.exists(o["file"]) and not [x for _, _, f in os.walk(small + "/backup-empty") for x in f], "ended without a picture: no empty file, no empty backup, and it is said")
            continue
        check(o["no_picture"] == "0", f"out{i}: it has pictures")
        for x in (x for w, x in rows if w == "snap" and x["i"] == i):       # everything up to the pause was in the file while it was paused
            at = int(x["k"]); early = [(a, min(b, at)) for a, b in cuts if a < at]; wait = 65 if shared else 3
            n = numbers(x["file"]); have = set(n)
            gone = [k for k in range(at) if k not in have and k >= (n[0] if n else 0) and not any(a <= k < b + wait for a, b in early)]
            check(bool(n) and not gone, f"out{i}: while paused the file has everything up to the pause ({n[-1:]}, pause at {early[-1][0]}, missing {len(gone)})")
        if case == "disk":
            two = glob.glob(d + "/other/*"); check(len(two) == 1, f"it went on in one file on the other disk ({len(two)})")
            one = numbers(o["file"]); second = numbers(two[0]) if two else []
            if one and second:
                check(one[-1] < cuts[0][1] and cuts[0][1] <= second[0] <= cuts[0][1] + 3, f"it moved at the first picture after the pause ({one[-1]}, {second[0]}, resumed at {cuts[0][1]})")
                file(o["file"], "part 1", cuts, one[-1] + 1, frame, shared)
                file(two[0], "part 2", cuts, last, frame, shared, first=second[0])
            else: check(False, "both files have pictures")
            continue
        if case == "sharedstop" and i == "0": last = 230; cuts = [(a, min(b, last)) for a, b in cuts if a < last]
        if split is not None:           # both parts together are the recording
            check(end["split_rc"] == "0", "the new file was opened")
            one, two = numbers(o["file"]), numbers(o["file"].replace("out0.", "out0b."))
            check(bool(one and two) and two[0] == one[-1] + 1, f"the second file goes on where the first ends ({one[-1:]}, {two[:1]})")
            if one and two:
                file(o["file"], "part 1", cuts, one[-1] + 1, frame, shared)
                file(o["file"].replace("out0.", "out0b."), "part 2", cuts, last, frame, shared, first=two[0])
            continue
        first = cuts[0][1] if case == "before" else 0
        file(o["file"], f"out{i}", cuts, last, frame, shared, first)
        if case == "backup":
            b = [x for x in glob.glob(small + "/backup-backup/*") if os.path.isfile(x)]
            check(len(b) == 1, f"one backup file ({len(b)})")
            if b: file(b[0], "backup", cuts, last, frame, shared); check(numbers(b[0]) == numbers(o["file"]), "the backup has the same pictures")
print("FAILED: %d" % bad if bad else "all passed")
sys.exit(1 if bad else 0)
