# Runs shared_encode_test case by case and reads the files. See run.sh.
import array, os, re, subprocess, sys
W, cases = sys.argv[1], sys.argv[2:]
FF = os.environ.get("FFBIN", "/opt/homebrew/bin")
bad = 0
join_late, slow_off = {}, {}
sound_at = {}                       # case -> when the sound of out0 starts

def run(*a): return subprocess.run(a, capture_output=True, text=True)
def check(ok, text):
    global bad
    print(("  ok    " if ok else "  FAIL  ") + text)
    bad += not ok
def packets(p):                     # [(pts_time, is keyframe)]
    out = run(FF + "/ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "packet=pts_time,flags", "-of", "csv=p=0", p).stdout
    rows = [l.split(",") for l in out.split() if l]
    return [(float(r[0]), "K" in r[1]) for r in rows if len(r) > 1 and r[0] != "N/A"]
def late(p):                        # how much later than its own time each picture arrived at the server, the first one = 0
    out = run(FF + "/ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "packet=pts_time,pos", "-of", "csv=p=0", p).stdout
    at = [tuple(map(int, l.split())) for l in open(p[:-2] + "at") if len(l.split()) == 2]; k = 0; res = []
    for r in (l.split(",") for l in out.split() if l):
        if len(r) < 2 or not r[1].isdigit(): continue
        while k < len(at) - 1 and at[k][1] <= int(r[1]): k += 1
        res.append(at[k][0] / 1e6 - float(r[0]))
    return [x - res[0] for x in res]
def decoded(p):
    r = run(FF + "/ffprobe", "-v", "error", "-count_frames", "-select_streams", "v", "-show_entries", "stream=nb_read_frames", "-of", "csv=p=0", p)
    n = r.stdout.strip().split("\n")[0].strip(",")
    return (int(n) if n.isdigit() else -1), r.stderr.strip()
def start(p, kind):
    v = run(FF + "/ffprobe", "-v", "error", "-select_streams", kind, "-show_entries", "stream=start_time", "-of", "csv=p=0", p).stdout.strip().split("\n")[0].strip(",")
    try: return float(v)
    except ValueError: return None
def pictures(p):                    # hash of every decoded picture
    out = run(FF + "/ffmpeg", "-v", "error", "-i", p, "-map", "0:v", "-f", "framemd5", "-").stdout
    return [l.split(",")[-1].strip() for l in out.split("\n") if l and l[0] != "#"]
def numbers(p):                     # the number each decoded picture carries
    r = subprocess.run([FF + "/ffmpeg", "-v", "error", "-i", p, "-map", "0:v", "-fps_mode", "passthrough", "-vf", "crop=iw:ih/8:0:ih*5/16,scale=16:1:flags=area,format=gray", "-f", "rawvideo", "-"], capture_output=True)
    d = r.stdout
    return [sum((d[i + b] > 127) << b for b in range(16)) for i in range(0, len(d) - 15, 16)]
def clicks(p):                      # when the clicks are, in seconds of the file
    a = array.array("h", subprocess.run([FF + "/ffmpeg", "-v", "error", "-i", p, "-map", "0:a:0", "-ac", "1", "-af", "aresample=async=1:first_pts=0", "-ar", "48000", "-f", "s16le", "-"], capture_output=True).stdout)
    at, i = [], 0
    while i < len(a):
        if abs(a[i]) > 8000: at.append(i / 48000); i += 24000
        else: i += 1
    return at
def order(p, name, lost=0, end=None):       # nothing missing (but `lost`), nothing twice, nothing out of order, the sound with its picture
    n, pk = numbers(p), packets(p)
    t = [x[0] for x in pk]
    back = sum(b <= a for a, b in zip(n, n[1:]))
    gone = sum(b - a - 1 for a, b in zip(n, n[1:]) if b > a)
    check(len(n) > 1 and back == 0 and all(b > a for a, b in zip(t, t[1:])), f"{name}: numbers {n[0] if n else '-'}-{n[-1] if n else '-'}, twice or out of order: {back}")
    check(gone <= lost, f"{name}: {gone} missing inside (at most {lost})")
    # a .mov shows the picture after a hole from where the hole begins (also without sharing): that one picture only, and only if pictures are missing
    hole = {i for i in range(1, min(len(n), len(t))) if n[i] > n[i - 1] + 1 and abs(t[i] - t[i - 1] - 1 / 60) < 0.002} if lost else set()
    off = [abs((t[i] - t[0]) - (n[i] - n[0]) / 60) for i in range(min(len(n), len(t))) if i not in hole]
    check(len(n) == len(t) and max(off or [9]) < 0.002, f"{name}: every picture at its time (off by {max(off or [9]) * 1000:.1f} ms at most)")
    if p.endswith(".mov"):
        have = {k: t[i] for i, k in enumerate(n) if k % 60 == 0 and i < len(t)}; at = clicks(p)
        far = [min(abs(c - x) for x in at) if at else 9 for k, c in have.items() if k != n[0]]
        check(bool(far) and max(far) < 0.004, f"{name}: {len(far)} clicks with their pictures (off by {max(far or [9]) * 1000:.1f} ms at most)")
    return n
def whole(p, name, want=None):
    n, err = decoded(p)
    pk = packets(p)
    check(n > 0 and not err, f"{name}: {n} pictures decode without an error" + (": " + err[:160] if err else ""))
    check(bool(pk) and pk[0][1], f"{name}: begins with a keyframe")
    if want is not None: check(n == want, f"{name}: {n} pictures, expected {want}")
    return n

for case in cases:
    d = f"{W}/{case}"; os.makedirs(d)
    print("== " + case)
    r = run(W + "/t", case, d)
    if r.returncode:
        check(False, f"the test ended with {r.returncode}: {r.stderr[-400:]}"); continue
    for l in r.stderr.split("\n"):
        if "mc_output:" in l: print("  log: " + l.strip()[-150:].replace(d, ""))
    if case in ("joins", "joinsoff"):
        rows = [dict(x.split("=", 1) for x in l.split()[1:]) for l in r.stdout.split("\n") if l.startswith("join ")]
        late = []
        for x in rows:
            n = numbers(x["file"]); x["late"] = (n[0] - int(x["opened"])) if n else 999
            if int(x["lost"]) or any(b != a + 1 for a, b in zip(n, n[1:])): check(False, f"round {x['round']} out{x['i']}: lost {x['lost']}, or numbers with a hole")
        first, later = [x["late"] for x in rows if x["i"] == "0"], [x["late"] for x in rows if x["i"] != "0"]
        print(f"  first picture, counted from the start: first output {min(first)}-{max(first)}, the others {min(later)}-{max(later)}, average {sum(later) / len(later):.1f}")
        join_late[case] = max(later)
        check(len(rows) == 70, f"{len(rows)} outputs in 20 rounds")
        if "joinsoff" in join_late: check(max(later) <= join_late["joinsoff"] + 8, f"nobody begins more than 8 pictures later than without sharing ({max(later)}, {join_late['joinsoff']})")
        continue
    o, info = {}, {}
    for l in r.stdout.split("\n"):
        kv = dict(x.split("=", 1) for x in l.split() if "=" in x)
        if l.startswith("out="): o[int(kv["out"])] = kv
        elif l.startswith("run "): info = kv
    I = lambda i, k: int(o[i][k])
    for i in sorted(o): print("  " + " ".join(f"{k}={o[i][k]}" for k in ("out", "pushed", "encoded", "lost", "dropped", "audio_lost", "offline", "ups", "shared_most", "shared_end", "left")))
    print(f"  longest hand-over of one picture and its sound: {info.get('push_max_ms')} ms, held at most {info.get('held_max_mb')} MB")
    five = case.startswith("five")
    files = [i for i in o if i < (2 if five else 3)]
    for i in files:
        check(I(i, "errors") == 0 and I(i, "close_errors") == 0 and I(i, "audio_lost") == 0, f"out{i}: no error, no sound lost")
    def exact(i):
        whole(o[i]["file"], f"out{i}", I(i, "pushed"))
        check(I(i, "lost") == 0, f"out{i}: lost {o[i]['lost']}")
        order(o[i]["file"], f"out{i}")

    if case == "off":
        for i in files: exact(i); check(I(i, "shared_most") == 0 and I(i, "left") == 0, f"out{i}: an encoder of its own")
    elif case == "three":
        for i in files: exact(i); check(I(i, "shared_most") == 3, f"out{i}: shared by {o[i]['shared_most']}")
        a, b, c = (pictures(o[i]["file"]) for i in files)
        check(len(a) > 0 and a == b == c, "the same pictures in all three")
    elif case in ("late", "lag"):
        for i in (0, 1): exact(i)
        n = whole(o[2]["file"], "out2")
        # "pushed" counts from when it said that it records, and that is not before its first picture
        check(0 <= n - I(2, "pushed") <= 30 and I(2, "lost") == 0, f"out2: {n} pictures, {o[2]['pushed']} of them since it says that it records, lost {o[2]['lost']}")
        check(150 < I(2, "up_at") <= 150 + 100, f"out2: records {I(2, 'up_at') - 150} pictures after its start (at most a second and the opening)")
        v, a = start(o[2]["file"], "v"), start(o[2]["file"], "a")
        check(v is not None and a is not None and abs(v) < 0.001 and abs(v - a) < 0.03, f"out2: picture starts at {v}, sound at {a}")
        check(I(2, "shared_most") == 3, "out2 joined the encoder of the others")
    elif case.startswith("joinrefused"):
        for i in (0, 1): exact(i)
        n = whole(o[2]["file"], "out2"); order(o[2]["file"], "out2"); t = packets(o[2]["file"])
        v, a = start(o[2]["file"], "v"), start(o[2]["file"], "a")
        check(I(2, "lost") == 0 and bool(t) and t[0][0] == 0 and v == 0 and a is not None and abs(a) < 0.03, f"out2: lost {o[2]['lost']}, picture starts at {v}, sound at {a}, no time before 0")
        check(150 < I(2, "up_at") <= 150 + 100, f"out2: records {I(2, 'up_at') - 150} pictures after its start")
    elif case == "stopfirst":
        for i in files: exact(i)
        check(I(1, "shared_end") == 2 and I(1, "left") == 0 and I(2, "left") == 0, "the other two stayed on the shared encoder")
        check(I(0, "pushed") < I(1, "pushed"), "the first one stopped earlier")
    elif case in ("split", "failsplit", "refusedsplit", "hangsplit"):
        exact(0); exact(2)
        x, y = whole(o[1]["file"], "out1 part 1"), whole(d + "/out1b.mov", "out1 part 2")
        check(info["split_rc"] == "0" and x + y == I(1, "pushed") and I(1, "lost") == 0, f"parts {x} + {y} = {o[1]['pushed']}, lost {o[1]['lost']}")
        s = start(d + "/out1b.mov", "a"); print(f"  sound of part 2 starts at {s}, of out0 at {start(o[0]['file'], 'a')}")
        check(s is not None and abs(s) < 0.03, "part 2: sound and picture begin together")
        a, b = order(o[1]["file"], "out1 part 1"), order(d + "/out1b.mov", "out1 part 2")
        check(bool(a) and bool(b) and b[0] == a[-1] + 1, f"part 2 goes on where part 1 ends ({a[-1:]} {b[:1]})")
        if case == "refusedsplit": check(all(I(k, "left") == 1 for k in files), "all with an encoder of their own")
        else: check(I(1, "left") == 0 and [I(k, "shared_end") for k in (0, 1, 2)] == [3, 2, 1], "still shared after the split (read just before each one closes: 3, 2, 1)")
    elif case == "differs":
        for i in files: exact(i)
        check(I(2, "left") == 1 and I(0, "left") == 0 and I(1, "left") == 0, "only the output with another picture got its own encoder")
        a, c = pictures(o[0]["file"]), pictures(o[2]["file"])
        check(a[:150] == c[:150] and a[-60:] != c[-60:], "same pictures before, its own ones after")
    elif case == "moved":
        for i in files: exact(i)
        check(I(0, "left") == 1 and I(1, "left") == 0 and I(2, "left") == 0, "only the output whose source was changed got its own encoder")
        a, b, c = (pictures(o[i]["file"]) for i in files)
        check(b == c and a[-60:] != b[-60:], "the other two go on with the same pictures")
    elif case == "slow":
        for i in files: exact(i); check(I(i, "left") == 0, f"out{i}: one second without a picture is no reason to leave")
    elif case == "rate":                            # 3.0.6: a stream sent 60-70 % of the bitrate that was set
        q = run(FF + "/ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "packet=pts_time,size", "-of", "csv=p=0", d + "/conn0.ts").stdout
        v = [(float(a), int(b) * 8 / 1000) for a, b in (l.split(",")[:2] for l in q.split()) if a != "N/A"]; t0 = v[0][0]; v = [x for x in v if x[0] >= t0 + 2]
        kbps = sum(z for _, z in v) / (v[-1][0] - v[0][0])
        check(kbps >= 12000 * 0.85, f"the stream makes {kbps:.0f} of the 12000 kbit/s that are set (at least 85 %)")
        check(I(3, "lost") == 0, f"the stream lost {o[3]['lost']}")
    elif case in ("throttled", "throttledoff"):
        sizes = []
        for i in files:
            exact(i)
            pk = packets(o[i]["file"]); keys = [k for k, x in enumerate(pk) if x[1]]; sizes.append(os.path.getsize(o[i]["file"]))
            gaps = [b - a for a, b in zip(keys, keys[1:]) if a > 90]
            check(bool(gaps) and all(g == 120 for g in gaps), f"out{i}: {len(keys)} keyframes, after the start one every {sorted(set(gaps))} pictures, {sizes[-1]} bytes")
            check(I(i, "left") == 0, f"out{i}: stays where it is")
        n = numbers(d + "/conn0.ts"); holes = [b - a - 1 for a, b in zip(n, n[1:]) if b > a + 1]
        back = sum(b <= a for a, b in zip(n, n[1:]))
        print(f"  the slow stream: lost {o[3]['lost']}, connected {o[3]['ups']} times, {len(n)} pictures arrived, {len(holes)} holes, longest {max(holes or [0])} pictures, left={o[3]['left']}, sound lost {o[3]['audio_lost']}")
        slow_off[case] = (sum(sizes), max(holes or [0]), I(3, "lost"))
        lower = r.stderr.count("a stream goes on with")
        if os.environ.get("HM_CBR"):                # CBR keeps its rate whatever the line does, and says that the line is too slow
            check(lower == 0 and r.stderr.count("mc_output: 인터넷이 이 스트림의 비트레이트보다 느립니다") == 1, f"CBR: made less {lower} times (0), said once that the line is too slow")
            continue
        check(lower > 0, f"the line was too slow for it, and the stream made less: {lower} steps")
        check(back == 0, f"the slow stream: twice or out of order: {back}")
        check(max(holes or [0]) <= 30 and I(3, "lost") <= 30 and I(3, "ups") == 1, f"the slow stream stood still for {max(holes or [0])} pictures at most (30), lost {o[3]['lost']} (30), connected once")
        if len(slow_off) == 2:
            a, b = slow_off["throttledoff"], slow_off["throttled"]
            check(abs(b[0] - a[0]) < a[0] * 0.03, f"the files of the others are as large as without sharing ({b[0]}, {a[0]})")
            check(b[1] <= a[1] + 15, f"longest hole of the slow one {b[1]}, without sharing {a[1]}; lost {b[2]}, without sharing {a[2]}")
    elif case.startswith("stands"):          # the line stands still for 4 s (11 s: the connection ends) and then goes on
        for i in files: exact(i); check(I(i, "left") == 0, f"out{i}: stays where it is")
        check(I(3, "ups") == 1 if case != "standslong" else I(3, "ups") >= 1, f"the stream connected {o[3]['ups']} times")
        w = float(re.search(r"longest write of the stream: ([\d.]+)", r.stdout)[1]); check(w > 2000, f"it really stood still: one write took {w:.0f} ms")
        if case != "standslong": n = order(d + "/conn0.ts", "the stream at the server")
        else:                                       # the connection ended in the middle of a picture: the last ones of the first are not whole
            first = numbers(d + "/conn0.ts")[:-3]; n = order(d + "/conn1.ts", "the stream on its new connection")
            check(all(b == a + 1 for a, b in zip(first, first[1:])), f"up to where it broke off nothing is missing: {first[0]}-{first[-1]}")
            check((packets(d + "/conn1.ts") or [(0, 0)])[0][1] and n and n[0] > first[-1] and n[-1] >= I(3, "pushed") - 30, f"the new connection begins with a keyframe and goes on to the end: {n[0]}-{n[-1]}")
            check(I(3, "left") == 0 and I(3, "ups") == 2, f"connected {o[3]['ups']} times, and shares the encoder again")
        print(f"  the stream: lost {o[3]['lost']}, {len(n)} of {o[3]['pushed']} pictures arrived, left={o[3]['left']}, sound lost {o[3]['audio_lost']}")
        if case != "standslong":
            wait = late(d + "/conn0.ts"); top = wait.index(max(wait)); low = max(wait); again = 0
            for x in wait[top:]: low = min(low, x); again = max(again, x - low)
            print(f"  how late pictures arrived: {max(wait):.2f} s at most, {wait[-1]:.2f} s at the end, rose again by {again:.2f} s")
            check(max(wait) > 1.8 and wait[-1] < 0.4, "it caught up")
            if case != "standstwice": check(again < 0.4, "viewers see it stand still once, not again later")
            check(I(3, "lost") == 0 and I(3, "audio_lost") == 0 and I(3, "left") == 0, "it lost no picture and no sound, and is still on the shared encoder")
            check(len(n) >= I(3, "pushed") - (220 if "delay" in case else 30), f"{len(n)} of {o[3]['pushed']} pictures arrived")
    elif case == "blocked":
        for i in files: exact(i)
        check(I(0, "shared_most") == 4, f"files and stream on one encoder ({o[0]['shared_most']})")
        check(I(3, "lost") > 0 and I(3, "ups") >= 2, f"the stream lost {o[3]['lost']} itself and connected {o[3]['ups']} times")
        p = d + "/conn1.ts"
        check(os.path.exists(p) and (packets(p) or [(0, 0)])[0][1], "the new connection begins with a keyframe")
    elif case in ("fail", "failtwice", "failstop", "hang", "hangstop"):
        for i in files:
            exact(i)
            check(I(i, "left") == 0 and I(i, "shared_end") == 3 - i, f"out{i}: still shared (read just before each one closes: 3, 2, 1)")
    elif case in ("fallback", "hangrefused", "refusedstop"):
        for i in files: exact(i); check(case == "refusedstop" or I(i, "left") == 1, f"out{i}: went on with an encoder of its own")
        gone = [l for l in r.stderr.split("\n") if "leaves the shared encoder" in l]
        if case != "refusedstop": check(len(gone) == 3 and "out1." in gone[0], "the most important output opened its encoder first")
    elif case in ("failmore", "hangtwice"):         # one of the pictures may be the reason: those that were in it stay out, the recording goes on
        most = 20 if case == "failmore" else 60
        for i in files:
            n = whole(o[i]["file"], f"out{i}")
            check(n == I(i, "pushed") - I(i, "lost") and I(i, "lost") <= most, f"out{i}: {n} pictures, lost {o[i]['lost']} (at most {most})")
            order(o[i]["file"], f"out{i}", most)
            check(I(i, "left") == 1, f"out{i}: went on with an encoder of its own")
    elif case == "hangblocked":
        for i in files: exact(i); check(I(i, "left") == 0, f"out{i}: still shared")
        print(f"  the stream whose server takes nothing lost {o[3]['lost']}")
    elif five:
        for i in files: exact(i)
        for i in (2, 3, 4):
            check(I(i, "lost") == 0 and I(i, "ups") == 1 and I(i, "offline") == 0, f"out{i}: stream, lost {o[i]['lost']}, never broken off")
            n = order(d + f"/conn{i - 2}.ts", f"out{i} at the server")
            check(len(n) >= I(i, "pushed") - 30, f"out{i}: {len(n)} of {o[i]['pushed']} pictures arrived (a stream does not wait for the last ones)")
        for i in o: check(I(i, "left") == (case == "fiverefused"), f"out{i}: left={o[i]['left']}")
    # the first picture at 0 and its sound where it is without sharing
    if not case.startswith("stands") and case not in ("blocked", "hangblocked", "rate", "throttled", "throttledoff") and not five:
        v, a = start(o[0]["file"], "v"), start(o[0]["file"], "a")
        sound_at[case] = a
        check(v == 0, f"out0: picture starts at {v}")
        if "off" in sound_at: check(a == sound_at["off"], f"out0: sound starts at {a}, without sharing {sound_at['off']}")
print("PASS" if not bad else f"FAIL ({bad})")
sys.exit(1 if bad else 0)
