#!/usr/bin/env python3
"""3.0.2: a show as it is really run: stream + Program recording + Replay (+ MultiCorder, Simple Delay), worked by hand all the time: cuts, fades,
replays of what just happened at 1x and 0.5x on Program, highlight exports, a title, MultiCorder / recording / stream each stopped and started alone.
Hidden QC copy, clips only, everything stays on this Mac. Every file and the stream as it arrived are counted picture by picture.
  qc302_show.py <out-dir> <label> <c1,c2,c3,c4> [sec=600 cams=4 rcodec=hevc pgm=h264 box=mp4 kbps=20000 mc=0 mcodec=hevc mcbox=mp4 stream=h264|hevc|no skbps=6000
     replay=last (the others first) fmt=1080p5994|3840x2160@60000/1001 sh=<stream height> delay=0|10 export=h264 ops=1 cycles=0 gb=12 xrec=0 (this many more Program recordings)]
hevc goes out over SRT (MPEG-TS), h264 over RTMP. Judged: nothing lost, repeated, skipped or absent outside a fade; real codecs as set; the sound within 1 ms of where it
was at the start; nothing lost on the others while one is switched off and on."""
import array, collections, glob, json, os, re, shutil, signal, subprocess, sys, time
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))
sys.path.insert(0, os.environ.get("REGRESS", os.path.dirname(os.path.abspath(__file__))))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=", 1) for x in sys.argv[4:]); sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
SEC, CAMS, RC, PGM, BOX, KB, MC, MCC, MCB, ST, SKB, DELAY, EXP = float(K.get("sec", 600)), int(K.get("cams", 4)), K.get("rcodec", "hevc"), K.get("pgm", "h264"), K.get("box", "mp4"), int(K.get("kbps", 20000)), int(K.get("mc", 0)), K.get("mcodec", "hevc"), K.get("mcbox", "mp4"), K.get("stream", "h264"), int(K.get("skbps", 6000)), float(K.get("delay", 0)), K.get("export", "h264")
FMT = K.get("fmt", "1080p5994"); W, H = (1920, 1080) if "x" not in FMT else [int(x) for x in FMT.split("@")[0].split("x")]; R = 60000 / 1001; OPS = K.get("ops", "1") == "1"; SH = int(K.get("sh", 0))
D = os.path.join(tlib.T, "show"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); HW = os.path.join(D, "hw.txt"); EXPDIR = os.path.join(D, "clips"); PORT = 19381
for n in ("P", "MC", "clips", "replay"): os.makedirs(os.path.join(D, n))
assert shutil.disk_usage(os.path.expanduser("~")).free > 62e9, "Error: less than 62 GB free"
for k, c in enumerate(CLIPS):      # the same clip with the sound as long as the picture: else every loop moves the sound by the difference
    e = c.replace(".mov", "eq.mov")
    if not os.path.exists(e):
        j = json.loads(subprocess.run([q.FP, "-v", "error", "-select_streams", "v", "-show_entries", "stream=nb_frames", "-of", "json", c], capture_output=True, text=True).stdout); n = int(j["streams"][0]["nb_frames"])
        subprocess.run([q.FF, "-v", "error", "-y", "-i", c, "-filter_complex", f"[0:a]atrim=end_sample={round(n * 1001 / 60000 * 48000)}[a]", "-map", "0:v", "-map", "[a]", "-c:v", "copy", "-c:a", "pcm_s16le", e + ".part.mov"], check=True); os.rename(e + ".part.mov", e)
    CLIPS[k] = e
tone = os.path.join(D, "tone.wav"); subprocess.run([q.FF, "-v", "error", "-y", "-f", "lavfi", "-i", "sine=f=220:sample_rate=48000:d=30,volume=0.1", "-ac", "2", tone], check=True)
q.setlang(); q.project(D, CLIPS, 4, [bool(DELAY)] * 2, [DELAY or 5] * 2, os.path.join(D, "replay"), max_gb=float(K.get("gb", 12)), program_replay=False)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = FMT; p["replay"]["codec"] = RC; p["replay"]["cameraIDs"] = [q.U[k] if k < CAMS else "" for k in range(4)]
p["inputs"].append({"id": "0A0A0A0A-0000-4000-8000-00000000000A", "kind": "media", "name": "Tone", "url": tone, "loop": True})
assert all(x["kind"] in ("media", "replay") for x in p["inputs"]), "clips and Replay only"
o = [dict(p["outputs"][0], name="P", recordFolder=os.path.join(D, "P"), recordContainer=BOX, videoCodec=PGM, videoKbps=KB)]
if ST == "h264": o.append({"kind": "stream", "name": "Stream", "proto": "rtmp", "platformID": "", "rtmpServer": f"rtmp://127.0.0.1:{PORT}/live", "streamKey": "t", "videoKbps": SKB, "outHeight": SH})
elif ST == "hevc": o.append({"kind": "stream", "name": "Stream", "proto": "srt", "platformID": "", "srtHost": "127.0.0.1", "srtPort": PORT, "videoCodec": "hevc", "videoKbps": SKB, "outHeight": SH})
for k in range(int(K.get("xrec", 0))): f = os.path.join(D, "X", str(k + 1)); os.makedirs(f); o.append(dict(o[0], name=f"X{k + 1}", recordFolder=f))      # more Program recordings like the first
p["outputs"] = o; p["multiCorder"] = {"folder": os.path.join(D, "MC"), "videoCodec": MCC, "container": MCB, "videoKbps": KB}
for k in range(MC): p["inputs"][k]["multiCorder"] = True
json.dump(p, open(S, "w"))
B = tlib.BUNDLE; KEY = "replayExportOptions"; had = subprocess.run(["defaults", "read", B, KEY], capture_output=True).returncode == 0
subprocess.run(["defaults", "write", B, KEY, "-data", json.dumps({"aspect": 0, "cropX": .5, "allAngles": False, "speed": 0, "pad": 1, "codec": EXP, "folder": EXPDIR}).encode().hex()])
if tlib.pid(): tlib.quit_app(); time.sleep(2)
os.environ["HONGMIX_LAUNCH_ENV"] = (os.environ.get("HONGMIX_LAUNCH_ENV", "") + " HONGMIX_QC_HW=" + HW).strip()
recv = []; streams = []
def listen():
    f = os.path.join(D, f"stream{len(streams) + 1}." + ("flv" if ST == "h264" else "ts")); streams.append(f)
    src = ["-listen", "1", "-i", f"rtmp://127.0.0.1:{PORT}/live/t"] if ST == "h264" else ["-i", f"srt://127.0.0.1:{PORT}?mode=listener"]
    recv.append(subprocess.Popen([q.FF, "-v", "quiet", "-y", *src, "-c", "copy", "-copyts", "-f", "flv" if ST == "h264" else "mpegts", f], stdin=subprocess.DEVNULL))
ev = []; ops = []; marks = []; t0 = 0
def now(): return time.time() - t0
def to(kind, name, mode="live"):      # what goes to Program now: between a and b at the latest
    a = now(); r = api("CutDirect", input=name) if kind == "cut" else api("Fade", input=name, duration="500"); ev.append({"a": a, "b": now(), "kind": kind, "to": name, "mode": mode}); assert r[0] == 200, r
def op(name, *calls):
    a = now(); r = [str(api(c[0], timeout=30, **(c[1] if len(c) > 1 else {}))[1])[:60] for c in calls]; ops.append({"t": round(a, 2), "took": round(now() - a, 2), "what": name, "said": r if any("success" not in x.lower() and "ok" not in x.lower() for x in r) else "ok"})
UNIT = {"B": 1e-6, "KB": 1 / 1024, "MB": 1, "GB": 1024}; pid = None; cpu0 = None
def cpus(): x = subprocess.run(["ps", "-o", "time=", "-p", str(pid)], capture_output=True, text=True).stdout.strip(); z = 0; [z := z * 60 + float(y) for y in x.split(":")] if x else None; return z
def sample():
    global cpu0
    x = tlib.state(); r = q.hs.state()["render"]; m = re.search(r"<encoderLoss[^>]*>", x); c = cpus(); t = time.time(); row = {"t": round(now(), 1), "drops": r.get("dropped"), "max_ms": r.get("maxMs"), "loss": {k: int(v) for k, v in re.findall(r'(\w+)="(\d+)"', m.group(0) if m else "") if int(v)}}
    if cpu0: row["cpu"] = round((c - cpu0[0]) / (t - cpu0[1]) * 100)
    cpu0 = (c, t); g = re.findall(r'"Device Utilization %"=(\d+)', subprocess.run(["ioreg", "-r", "-d", "1", "-c", "IOAccelerator"], capture_output=True, text=True).stdout); row["gpu"] = int(g[0]) if g else None
    f = re.search(r"Footprint: +([\d.]+) +([KMG]?B)", subprocess.run(["/usr/bin/footprint", str(pid)], capture_output=True, text=True).stdout); row["mb"] = round(float(f.group(1)) * UNIT[f.group(2)]) if f else None; marks.append(row)
def until(t):      # work goes on: a sample about every 10 s
    while now() < t:
        if (not marks or now() - marks[-1]["t"] > 10) and t - now() > 1.5: sample()
        time.sleep(min(.2, max(0, t - now())))
def recpgm(on): op("recording " + ("on" if on else "off"), ("StartRecording" if on else "StopRecording",))
alive = False; holes = ""; cyc = []; end = {}
try:
    if ST != "no": listen()
    assert tlib.launch(), "launch failed"
    pid = int(tlib.pid()[0]); t0 = time.time(); time.sleep(3)
    for k in range(4): api("LoopOn", input=f"Code{k + 1}"); api("AutoPauseOff", input=f"Code{k + 1}"); api("Play", input=f"Code{k + 1}")
    for n in ("Code2", "Code3", "Code4", "Replay A", "Replay B"): api("AudioAutoOff", input=n); api("AudioOff", input=n)
    for n in ("Code1", "Tone"): api("AudioAutoOff", input=n); api("AudioOn", input=n)
    api("Play", input="Tone"); api("AddInput", value="Title|LowerThird"); time.sleep(2); api("CutDirect", input="Code1")
    TITLE = str(max(int(x) for x in re.findall(r'<input [^>]*number="(\d+)"', tlib.state())))
    if K.get("replay") != "last": api("ReplayStartRecording"); time.sleep(1)
    if ST != "no": api("StartStreaming"); time.sleep(6)
    if DELAY: time.sleep(DELAY + 2)
    t0 = time.time(); api("StartRecording"); need = {"P": os.path.join(D, "P"), "Replay": os.path.join(D, "replay")}; started = now()
    if not CAMS: need.pop("Replay")
    if MC: api("StartMultiCorder"); need["MC"] = os.path.join(D, "MC")
    if K.get("replay") == "last": time.sleep(.5); api("ReplayStartRecording")
    ev.append({"a": -30, "b": 0, "kind": "cut", "to": "Code1", "mode": "live"}); tlib.must_write(need); sample()
    if OPS:
        plan = []; L = lambda t, f, *a: plan.append((t, f, a)); cam = 1; m = 0; half = False
        while m * 60 < SEC - 30:      # a minute of the show
            b = m * 60
            for s, k in ((8, "cut"), (20, "fade"), (30, "cut")): cam = cam % 4 + 1; L(b + s, to, k, f"Code{cam}")
            if DELAY: L(b + 40, to, "cut", "Replay A"); L(b + 48, to, "cut", "Replay B")
            else:      # what just happened, again: at 1x, then (next minute) at half speed
                half = m % 2 == 1; L(b + 37.5, op, "replay mark", ("ReplaySelectChannelA",), ("ReplayLive",), ("ReplayMarkInOut", {"value": "7"})); L(b + 38.5, op, "replay play " + ("0.5x" if half else "1x"), ("ReplaySetSpeed", {"value": "0.5" if half else "1"}), ("ReplayPlayLastEvent",)); L(b + 39.5, to, "cut", "Replay A", "half" if half else "1x")
            cam = 1; L(b + (54 if DELAY else 49 if half else 44), to, "cut", "Code1"); m += 1
        z = SEC / 600
        for t, f, *a in ((25, op, "title on", ("OverlayInput1In", {"input": TITLE})), (205, op, "title off", ("OverlayInput1Out",)), (485, op, "title on", ("OverlayInput1In", {"input": TITLE})), (172, op, "export", ("ReplayExportLastEvent", {"value": "horizontal"})), (472, op, "export", ("ReplayExportLastEvent", {"value": "horizontal"})),
                           (255, op, "MultiCorder off", ("StopMultiCorder",)), (267, op, "MultiCorder on", ("StartMultiCorder",)), (315, recpgm, False), (325, recpgm, True), (375, op, "stream off", ("StopStreaming",)), (387, listen,), (390, op, "stream on", ("StartStreaming",))):
            if a and "MultiCorder" in str(a[0]) and not MC or ST == "no" and (f is listen or a and "stream" in str(a[0])) or DELAY and a and a[0] == "export": continue
            L(round(t * z, 1), f, *a)
        for t, f, a in sorted(plan, key=lambda x: x[0]):
            if t < SEC - 6: until(t); f(*a)
    until(SEC); sample(); ran = now(); holes = str(api("TestReplayTrace", value="holes")[1])[:90]
    for k in range(int(K.get("cycles", 0))): a = time.time(); api("StopRecording"); time.sleep(2); api("StartRecording"); time.sleep(3); cyc.append(round(time.time() - a, 1))
    end = marks[-1]; api("StopRecording"); api("StopMultiCorder"); ST != "no" and api("StopStreaming"); time.sleep(5); alive = tlib.alive() and int(tlib.pid()[0]) == pid
    HWL = open(HW).read().split("\n") if os.path.exists(HW) else []; rb = sorted(glob.glob(os.path.join(D, "replay", "**", "*.bin"), recursive=True), key=os.path.getsize); magic = open(rb[-1], "rb").read(65536) if rb else b""; size = sum(os.path.getsize(f) for f in rb); store = {"codec": "prores" if b"icpf" in magic else "hevc or h264", "gb": round(size / 1e9, 1), "holes": holes}
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    for r in recv: r.terminate()
    subprocess.run(["defaults", "delete", B, KEY], capture_output=True)

if K.get("quick") == "1":      # only what the app counted
    print("PASS" if alive and not end.get("loss") and not end.get("drops") else "FAIL", LABEL, "counted", end.get("loss"), "replay", holes, "loss by time", [(m["t"], sum(m["loss"].values())) for m in marks], "way", [x[4:] for x in (open(HW).read().split("\n") if os.path.exists(HW) else []) if x.startswith("way ")], flush=True); shutil.rmtree(D, ignore_errors=True); sys.exit(0)
# ---- counting
run = lambda *a: subprocess.run(a, capture_output=True, text=True)
CAM = lambda c: c // 2097152 + 1 if isinstance(c, int) and c != lag.LOST else None
def facts(f, want):
    i = json.loads(run(q.FP, "-v", "error", "-show_streams", "-show_format", "-of", "json", f).stdout or "{}"); v = [s for s in i.get("streams", []) if s["codec_type"] == "video"]; v = v[0] if v else {}; d = float(i.get("format", {}).get("duration") or 0); a, b = (v.get("r_frame_rate") or "0/1").split("/")
    r = {"codec": v.get("codec_name"), "profile": v.get("profile"), "tag": v.get("codec_tag_string"), "box": i.get("format", {}).get("format_name"), "size": f"{v.get('width')}x{v.get('height')}", "fps": round(int(a) / max(1, int(b)), 2), "mbps": round(os.path.getsize(f) * 8 / d / 1e6, 1) if d else None, "seconds": round(d, 1)}
    e = run(q.FF, "-v", "error", "-i", f, "-f", "null", "-").stderr.strip(); r["errors"] = len(e.split("\n")) if e else 0
    if f.endswith((".mp4", ".mov")) and os.environ.get("AVCHECK"): x = run(os.environ["AVCHECK"], f); r["apple"] = (x.stdout + x.stderr).strip().startswith("ok")
    r["as_set"] = r["codec"] == want[0].split("_")[0] and r["size"] == want[1] and abs(r["fps"] - 59.94) < .02 and ({"prores": "Standard", "prores_lt": "LT"}.get(want[0], r["profile"]) == r["profile"]); return r
def shift(G, lo, hi):      # where this file's time 0 lies on the show's clock: the jumps between cameras must fall on the cuts
    J = [t for (t0_, a), (t, b) in zip(G, G[1:]) if CAM(a) and CAM(b) and (CAM(a) != CAM(b) or abs(b - a) > 100)]; cuts = [e for e in ev if e["kind"] == "cut" and e["a"] > 0]; best = (0, -1); n = round((hi - lo) * 60)
    for k in range(n + 1):
        s = lo + k / 60; c = sum(any(e["a"] - .02 <= t + s <= e["b"] + .25 for t in J) for e in cuts)
        if c > best[1]: best = (s, c); last = s
        elif c == best[1]: last = s
    same = [lo + k / 60 for k in range(n + 1) if sum(any(e["a"] - .02 <= t + lo + k / 60 <= e["b"] + .25 for t in J) for e in cuts) == best[1]]; return (same[len(same) // 2], best[1], len(J))
def judge(f, lo, hi, program=True, first=0):
    F = lag.decode(f); G = lag.grid(F, R); r = {"frames": len(F), "lost": sum(c == lag.LOST for _, c in G), "repeats": 0, "skipped": 0, "absent": 0, "unreadable": 0, "where": []}; s = 0
    if program and OPS: s, hit, jumps = shift(G, lo, hi); r["clock"] = [round(s, 2), hit, jumps]
    win = []
    if not program or not OPS: win = [(-1e9, 1e9, "live")]
    else:
        E = [e for e in ev if e["b"] >= s - 40]
        for e, n in zip(E, E[1:] + [None]): win.append((e["b"] + (.95 if e["kind"] == "fade" else .3), (n["a"] - .05) if n else 1e9, e["mode"]))
    r["checked_s"] = 0
    for a, b, mode in win:
        x = [(t, c) for t, c in G if a <= t + s < b]; r["checked_s"] += len(x) / R
        if mode == "half":      # every other picture is a mix of its neighbours, which no code can be read from: the real ones in between count
            def odd(y): return sum(not isinstance(v, int) or not isinstance(u, int) or v - u != 1 for (_, u), (_, v) in zip(y, y[1:]))
            x = min(x[0::2], x[1::2], key=odd); r["blended"] = r.get("blended", 0) + len(x)
        for k in range(1, len(x)):
            (ta, u), (tb, v) = x[k - 1], x[k]
            if v == lag.LOST or u == lag.LOST: continue
            if u is None or v is None: r["unreadable"] += v is None; continue
            d = v - u; bad = None
            if d == 0: bad = ("repeats", 1)
            elif 1 < d < 1200: bad = ("skipped", d - 1)
            elif d < 0 and CAM(u) == CAM(v) and d > -10000: bad = ("repeats", 1)
            if bad: r[bad[0]] += bad[1]; len(r["where"]) < 12 and r["where"].append((round(tb + s, 2), u, v, mode))
        k = [c for _, c in x if isinstance(c, int) and c != lag.LOST]; r["absent"] += sum(b_ - a_ - 1 for a_, b_ in zip(k, k[1:]) if 1 < b_ - a_ < 1200)
    r["checked_s"] = round(r["checked_s"]); r["sound_ms"] = sound(f, F, [w for w in win if w[2] == "live"], s, 1000); r["G"] = G; r["s"] = s; return r
def sound(f, F, win, s, first):      # CAM 1's beeps against CAM 1's pictures while it is on
    raw = array.array("h"); raw.frombytes(subprocess.run([q.FF, "-v", "error", "-i", f, "-map", "0:a:0", "-af", "aresample=48000:async=1:first_pts=0,pan=mono|c0=c1,highpass=f=800,lowpass=f=1300", "-f", "s16le", "-"], capture_output=True).stdout); mx = max(max(raw, default=0), 1); on = []; last = -48000
    for k in range(0, len(raw)):
        if abs(raw[k]) > mx * .3:
            if k - last > 24000: on.append(k / 48000)
            last = k
    f0 = F[0][0] if f.endswith((".flv", ".ts")) else 0; M = [t - f0 for t, c in F if CAM(c) == 1 and (c - first) % 120 == 0 and any(a + .3 <= t + s < b - .5 for a, b, _ in win)]; off = []
    for m in M:
        b = min(on, key=lambda x: abs(x - m), default=None)
        if b is not None and abs(b - m) < .5: off.append((b - m) * 1000)
    if len(off) < 4: return None
    n = max(1, len(off) // 4); med = lambda z: sorted(z)[len(z) // 2]; return {"beeps": len(off), "start": round(med(off[:n]), 1), "middle": round(med(off), 1), "end": round(med(off[-n:]), 1), "least": round(min(off), 1), "most": round(max(off), 1)}
res = {"label": LABEL, "app": os.environ.get("HONGMIX_APP"), "args": K, "alive": alive, "ops": ops, "events": ev, "marks": marks, "hw": collections.Counter(x for x in HWL if x), "replay_store": store, "cycles": cyc, "files": {}}; pics = {}
def add(name, f, want, **k):
    if not os.path.exists(f) or os.path.getsize(f) < 20000: res["files"][name] = {"ok": False, "problem": "empty"}; return
    r = dict(facts(f, want)); j = judge(f, **k); pics[name] = (j.pop("G"), j.pop("s")); r.update(j); so = r["sound_ms"]; r["sound_ok"] = so is None or max(abs(so["middle"] - so["start"]), abs(so["end"] - so["start"])) <= 1
    r["ok"] = not (r["lost"] or r["repeats"] or r["skipped"] or r["absent"] or r["unreadable"] or r["errors"]) and r["as_set"] and r.get("apple", True) and r["sound_ok"]; res["files"][name] = r
born = lambda w, e: sorted((f for f in glob.glob(os.path.join(D, w, "**", "*." + e), recursive=True)), key=os.path.getmtime)
P = born("P", BOX); long = P[:len(P) - int(K.get("cycles", 0))] if int(K.get("cycles", 0)) else P; z = SEC / 600
for n, f in enumerate(long): add(f"PGM {n + 1}", f, (PGM, f"{W}x{H}"), lo=(-.3, 325 * z - .5)[min(n, 1)], hi=(1.5, 325 * z + 2)[min(n, 1)])
for n, f in enumerate(born("MC", MCB)): add(f"MC {n + 1} " + os.path.basename(f).split("_")[1], f, (MCC, f"{W}x{H}"), lo=0, hi=0, program=False)
for n, f in enumerate(born("X", BOX)): add(f"X {n + 1}", f, (PGM, f"{W}x{H}"), lo=-.3, hi=1.5)
SW, SHH = (round(W * SH / H), SH) if SH else (W, H)
for n, f in enumerate(streams): add(f"Stream {n + 1}", f, (ST, f"{SW}x{SHH}"), lo=(-40, 390 * z - 1)[min(n, 1)], hi=(1, 390 * z + 8)[min(n, 1)])
for n, f in enumerate(sorted(glob.glob(EXPDIR + "/**/*.m*", recursive=True))): add(f"Clip {n + 1}", f, (EXP, f"{W}x{H}"), lo=0, hi=0, program=False)
short = [facts(f, (PGM, f"{W}x{H}")) for f in (P[len(long):] if cyc else [])]; res["short_files"] = {"files": len(short), "bad": sum(bool(x["errors"]) or not x["as_set"] or not x.get("apple", True) for x in short)} if cyc else None
res["drops"] = max([m["drops"] or 0 for m in marks] or [0]); res["render_max_ms"] = max([float(m["max_ms"] or 0) for m in marks] or [0]); res["mb"] = [marks[0]["mb"], max(m["mb"] or 0 for m in marks), marks[-1]["mb"]] if marks else None; res["cpu"] = [round(sum(m.get("cpu", 0) for m in marks[1:]) / max(1, len(marks) - 1)), max([m.get("cpu", 0) for m in marks] or [0])]; g = [m["gpu"] for m in marks if m.get("gpu") is not None]; res["gpu"] = [round(sum(g) / max(1, len(g))), max(g or [0])]
soft = [x for x in res["hw"] if x and ("software" in x or "unknown" in x)]; want = 1 + 2 * 0 + MC
nclips = sum(k.startswith("Clip") for k in res["files"]); pgms = sum(k.startswith("PGM") for k in res["files"]); full = not OPS or (pgms == 2 and nclips == (0 if DELAY else 2) and (ST == "no" or len(streams) == 2) and (not MC or sum(k.startswith("MC") for k in res["files"]) == 2 * MC))
bad_ops = [x for x in ops if x["said"] != "ok"]; rh = [x for x in re.findall(r"(\d+)/(\d+)", holes) if int(x[1])]
whole = alive and not res["drops"] and not end.get("loss") and not soft and full and not rh and not bad_ops and all(x["ok"] for x in res["files"].values()) and not (res["short_files"] or {}).get("bad")
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); json.dump({n: [(round(t + s, 4), c) for t, c in G] for n, (G, s) in pics.items()}, open(os.path.join(OUT, LABEL + "-codes.json"), "w"))
for n, x in res["files"].items(): print("ROW", LABEL, n, "ok" if x["ok"] else "BAD", {k: v for k, v in x.items() if k != "ok"}, flush=True)
print("PASS" if whole else "FAIL", LABEL, "drops", res["drops"], "render max", res["render_max_ms"], "MB", res["mb"], "cpu", res["cpu"], "gpu", res["gpu"], "counted", end.get("loss"), "replay", store, "encoders", dict(res["hw"]), "complete", full, "ops", bad_ops[:3], "short", res["short_files"], "bad files", [n for n, x in res["files"].items() if not x["ok"]], flush=True)
shutil.rmtree(D, ignore_errors=True)
