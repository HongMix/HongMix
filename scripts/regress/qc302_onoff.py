#!/usr/bin/env python3
"""3.0.2: Replay (4 cameras) switched on and off while the stream and the Program recording run. Hidden QC copy, clips only, everything stays on this Mac.
  qc302_onoff.py <out-dir> <label> <c1,c2,c3,c4> plan=replay|orders|long [min=180 rcodec=hevc|prores_lt seed=1 n=10 gb=15 pgm=h264 stream=h264]
plan=replay: stream + recording stay on; Replay on and off n times (5, 3, 1, 0.2, 0 s between), then A / B between Delay and Replay, on and off Program, and Replay off and on with the delay on.
plan=orders: stream, recording and Replay started in all 6 orders (0 and 3 s apart) and stopped in the same, the opposite or a mixed order.
plan=long: all on for <min> minutes; every 10 minutes A / B go to Delay and back, on and off Program, as in a show; memory, heat and disk are noted.
Every file is read picture by picture from its first to its last picture: no gap in the numbers, nothing twice, nothing unreadable. Replay: what its store lacks and what the app
counted as lost while it was on. For each switch: the longest time between two pictures of the render thread and the longest picture within 5 s before and after."""
import array, collections, glob, json, os, random, re, shutil, signal, subprocess, sys, time
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))
sys.path.insert(0, os.environ.get("REGRESS", os.path.dirname(os.path.abspath(__file__))))
ARGV = list(sys.argv); OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=", 1) for x in sys.argv[4:]); sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
SEC, CAMS, RC, PGM, BOX, KB, MC, MCC, MCB, ST, SKB, DELAY, EXP = float(K.get("sec", 600)), int(K.get("cams", 4)), K.get("rcodec", "hevc"), K.get("pgm", "h264"), K.get("box", "mp4"), int(K.get("kbps", 20000)), int(K.get("mc", 0)), K.get("mcodec", "hevc"), K.get("mcbox", "mp4"), K.get("stream", "h264"), int(K.get("skbps", 6000)), float(K.get("delay", 0)), K.get("export", "h264")
FMT = K.get("fmt", "1080p5994"); W, H = (1920, 1080) if "x" not in FMT else [int(x) for x in FMT.split("@")[0].split("x")]; R = 60000 / 1001; OPS = K.get("ops", "1") == "1"; SH = int(K.get("sh", 0))
D = os.path.join(tlib.T, "onoff"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); HW = os.path.join(D, "hw.txt"); EXPDIR = os.path.join(D, "clips"); PORT = 19391
for n in ("P", "MC", "clips", "replay"): os.makedirs(os.path.join(D, n))
assert shutil.disk_usage(os.path.expanduser("~")).free > 62e9, "Error: less than 62 GB free"
for k, c in enumerate(CLIPS):      # the same clip with the sound as long as the picture: else every loop moves the sound by the difference
    e = c.replace(".mov", "eq.mov")
    if not os.path.exists(e):
        j = json.loads(subprocess.run([q.FP, "-v", "error", "-select_streams", "v", "-show_entries", "stream=nb_frames", "-of", "json", c], capture_output=True, text=True).stdout); n = int(j["streams"][0]["nb_frames"])
        subprocess.run([q.FF, "-v", "error", "-y", "-i", c, "-filter_complex", f"[0:a]atrim=end_sample={round(n * 1001 / 60000 * 48000)}[a]", "-map", "0:v", "-map", "[a]", "-c:v", "copy", "-c:a", "pcm_s16le", e + ".part.mov"], check=True); os.rename(e + ".part.mov", e)
    CLIPS[k] = e
tone = os.path.join(D, "tone.wav"); subprocess.run([q.FF, "-v", "error", "-y", "-f", "lavfi", "-i", "sine=f=220:sample_rate=48000:d=30,volume=0.1", "-ac", "2", tone], check=True)
q.setlang(); q.project(D, CLIPS, 4, [bool(DELAY)] * 2, [DELAY or 5] * 2, os.path.join(D, "replay"), max_gb=float(K.get("gb", 15)), program_replay=False)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = FMT; p["replay"]["codec"] = RC; p["replay"]["cameraIDs"] = [q.U[k] if k < CAMS else "" for k in range(4)]
p["inputs"].append({"id": "0A0A0A0A-0000-4000-8000-00000000000A", "kind": "media", "name": "Tone", "url": tone, "loop": True})
CARD = q.card("0B0B0B0B-0000-4000-8000-00000000000B", "Card") if K.get("card") == "1" else None; NAME = os.environ.get("HONGMIX_QC_CARD", "").partition("|")[2]
if CARD: p["inputs"].append(CARD); p["replay"]["cameraIDs"] = [CARD["id"], *q.U[:3]][:CAMS]      # the card is Replay's camera 1, Program stays on a clip and Replay A / B on clips too
assert all(x["kind"] in ("media", "replay") or x is CARD for x in p["inputs"]), "clips, Replay and the one card only"
o = [dict(p["outputs"][0], name="P", recordFolder=os.path.join(D, "P"), recordContainer=BOX, videoCodec=PGM, videoKbps=KB)]
if ST == "h264": o.append({"kind": "stream", "name": "Stream", "proto": "rtmp", "platformID": "", "rtmpServer": f"rtmp://127.0.0.1:{PORT}/live", "streamKey": "t", "videoKbps": SKB, "outHeight": SH})
elif ST == "hevc": o.append({"kind": "stream", "name": "Stream", "proto": "srt", "platformID": "", "srtHost": "127.0.0.1", "srtPort": PORT, "videoCodec": "hevc", "videoKbps": SKB, "outHeight": SH})
for k in range(int(K.get("xrec", 0))): f = os.path.join(D, "X", str(k + 1)); os.makedirs(f); o.append(dict(o[0], name=f"X{k + 1}", recordFolder=f))      # more Program recordings like the first
p["outputs"] = o; p["multiCorder"] = {"folder": os.path.join(D, "MC"), "videoCodec": MCC, "container": MCB, "videoKbps": KB}
for k in range(MC): p["inputs"][k]["multiCorder"] = True
json.dump(p, open(S, "w"))
PLAN, N = K.get("plan", "replay"), int(K.get("n", 10)); rnd = random.Random(int(K.get("seed", 1))); GAPS = (5, 3, 1, .2, 0); GB = float(K.get("gb", 15))
if tlib.pid(): tlib.quit_app(); time.sleep(2)
os.environ["HONGMIX_LAUNCH_ENV"] = (os.environ.get("HONGMIX_LAUNCH_ENV", "") + " HONGMIX_QC_HW=" + HW).strip()
recv = []; streams = []
def listen():
    f = os.path.join(D, f"stream{len(streams) + 1}." + ("flv" if ST == "h264" else "ts")); streams.append(f)
    src = ["-listen", "1", "-i", f"rtmp://127.0.0.1:{PORT}/live/t"] if ST == "h264" else ["-i", f"srt://127.0.0.1:{PORT}?mode=listener"]
    recv.append(subprocess.Popen([q.FF, "-v", "quiet", "-y", *src, "-c", "copy", "-copyts", "-f", "flv" if ST == "h264" else "mpegts", f], stdin=subprocess.DEVNULL))
ev = []; marks = []; t0 = 0; log = []; trace = []; store = []
R0 = lambda: time.clock_gettime(time.CLOCK_UPTIME_RAW)
def now(): return R0() - t0
def call(what, *a, **k):      # one switch, said again while the app asks to wait
    t = now(); tries = 0
    while True:
        r = api(*a, timeout=30, **k); said = str(r[1])[:110]; tries += 1
        if "잠시" in said and now() - t < 10: time.sleep(.1); continue
        break
    log.append({"t": round(t, 3), "what": what, "took": round(now() - t, 3), "tries": tries, "said": "ok" if "success" in said.lower() or "ok" in said.lower() else said}); return t
def look(tag):
    x = tlib.state(); m = re.search(r"<encoderLoss[^>]*>", x); r = re.search(r'maxMs="([\d.]+)" dropped="(\d+)"', x); marks.append({"t": round(now(), 1), "at": tag, "loss": {k: int(v) for k, v in re.findall(r'(\w+)="(\d+)"', m.group(0)) if int(v)}, "max_ms": float(r.group(1)), "drops": int(r.group(2))})
    if CARD: st = q.card_runs(NAME, .1)[1]; marks[-1]["card"] = {k: st.get(k) for k in ("w", "h", "measuredFps", "maxGapMs", "late", "sourceDropped", "programReuseTicks", "audioSkips")}
def machine():
    f = re.search(r"Footprint: +([\d.]+) +([KMG])B", subprocess.run(["/usr/bin/footprint", str(pid)], capture_output=True, text=True).stdout); sh = lambda *a: " ".join(subprocess.run(a, capture_output=True, text=True).stdout.split())
    marks[-1].update(mb=round(float(f.group(1)) * {"K": 1 / 1024, "M": 1, "G": 1024}[f.group(2)]) if f else None, free=round(shutil.disk_usage(os.path.expanduser("~")).free / 1e9, 1), therm=sh("pmset", "-g", "therm")[-70:], swap=sh("sysctl", "-n", "vm.swapusage")[:50], top=sh("ps", "-Aro", "pcpu=,comm=")[:300])
    print("AT", LABEL, {k: marks[-1].get(k) for k in ("t", "loss", "max_ms", "drops", "mb", "free", "therm", "card")}, flush=True); assert marks[-1]["free"] > 30, "Error: less than 30 GB free"
def holes(): return [tuple(int(y) for y in x.split("/")) for x in re.findall(r"\d+/-?\d+", str(api("TestReplayTrace", value="holes")[1]))]
rep = None
def replay(on):
    global rep
    if on:
        call("Replay on", "ReplayStartRecording"); time.sleep(.6)
        if CARD:      # turning Replay off puts A and B back on CAM 1 (the card): onto the clip again
            for c in "AB": api(f"Replay{c}Camera2")
        rep = (now(), holes())
    else:
        a, h0 = rep; h1 = holes(); t = now(); store.append({"gb": round(sum(os.path.getsize(f) for f in glob.glob(os.path.join(D, "replay", "**", "*.bin"), recursive=True)) / 1e9, 1), "t": round(a, 1), "s": round(t - a, 2), "stored": [y[0] - x[0] for x, y in zip(h0, h1)], "missing": [y[1] - x[1] for x, y in zip(h0, h1)]}); call("Replay off", "ReplayStopRecording")
def pgm(on): call("recording " + ("on" if on else "off"), "StartRecording" if on else "StopRecording")
def stream(on):
    if on: listen(); time.sleep(1.2)
    call("stream " + ("on" if on else "off"), "StartStreaming" if on else "StopStreaming")
def cut(name): a = now(); r = api("CutDirect", input=name); ev.append((a, now(), name)); log.append({"t": round(a, 3), "what": "cut " + name, "took": round(now() - a, 3), "tries": 1, "said": "ok" if r[0] == 200 else str(r)})
def mode(c, on, sec=None):
    call(f"{c} {'Delay' if on else 'Replay'}", "ReplayDelayMode", channel=c, value="On" if on else "Off")
    if sec: call(f"{c} {sec} s", "ReplayDelaySet", channel=c, value=str(sec))
alive = False; order = []
try:
    assert tlib.launch(), "launch failed"
    pid = int(tlib.pid()[0]); t0 = R0(); time.sleep(3)
    for k in range(4): api("LoopOn", input=f"Code{k + 1}"); api("AutoPauseOff", input=f"Code{k + 1}"); api("Play", input=f"Code{k + 1}")
    for n in ("Code2", "Code3", "Code4", "Replay A", "Replay B"): api("AudioAutoOff", input=n); api("AudioOff", input=n)
    if CARD:
        fine, st = q.card_runs(NAME); print("CAM 1 is the card", LABEL, fine, {k: st.get(k) for k in ("w", "h", "measuredFps", "status")}, flush=True)
        if not fine: tlib.quit_app(); print("no picture from the card: again with files", flush=True); time.sleep(3); os.execv(sys.executable, [sys.executable] + ARGV + ["card=0"])
        api("AudioAutoOff", input="Card"); api("AudioOff", input="Card")
        for c in "AB": api("ReplaySelectChannel" + c); api(f"Replay{c}Camera2")
        api("ReplaySelectChannelA")
    api("AudioAutoOff", input="Code1"); api("AudioOn", input="Code1"); api("CutDirect", input="Code1"); time.sleep(3); check_rate = tlib.rate()
    if PLAN != "long": api("TestReplayTrace", value="start")
    look("start")
    if PLAN == "replay":
        stream(True); time.sleep(5); pgm(True); time.sleep(12); look("before")
        for k in range(N): replay(True); time.sleep(8 + rnd.random() * 2); look("on"); replay(False); time.sleep(GAPS[k % len(GAPS)])
        time.sleep(6); replay(True); time.sleep(6)
        for k in range(3):      # A and B between Delay and Replay, not on Program
            mode("A", True, 5); time.sleep(2); mode("B", True, 8); time.sleep(4); mode("A", False); time.sleep(1); mode("B", False); time.sleep(3); look("modes")
        for k in range(2):      # the delay on Program, then a replay on Program
            mode("A", True, 5); time.sleep(8); cut("Replay A"); time.sleep(8); cut("Code1"); time.sleep(1); mode("A", False); time.sleep(1)
            api("ReplaySelectChannelA"); api("ReplayLive"); api("ReplayMarkInOut", value="7"); time.sleep(1); api("ReplaySetSpeed", value="1"); api("ReplayPlayLastEvent"); time.sleep(1); cut("Replay A"); time.sleep(4); cut("Code1"); time.sleep(2); look("on Program")
        mode("A", True, 5); mode("B", True, 8); time.sleep(8)      # Replay off and on again while both are delays
        for k in range(2): replay(False); time.sleep((3, .2)[k]); replay(True); time.sleep(9); look("delay on")
        mode("A", False); mode("B", False); time.sleep(2); replay(False); time.sleep(8); pgm(False); time.sleep(3); stream(False)
    elif PLAN == "long":
        stream(True); time.sleep(5); pgm(True); time.sleep(3); replay(True); time.sleep(20); look("start"); machine(); MIN = float(K.get("min", 180)); k = 0
        while now() < MIN * 60 - 120:
            t = now() + 600 - 100 if MIN > 30 else now() + 60; k += 1
            if k % 2: mode("A", True, (5, 30, 60)[k % 3]); time.sleep(5); mode("B", True, 10); time.sleep((5, 30, 60)[k % 3] + 3); cut("Replay A"); time.sleep(10); cut("Code1"); time.sleep(1); mode("A", False); mode("B", False)
            else: api("ReplaySelectChannelA"); api("ReplayLive"); api("ReplayMarkInOut", value="7"); time.sleep(1); api("ReplaySetSpeed", value="1"); api("ReplayPlayLastEvent"); time.sleep(1); cut("Replay A"); time.sleep(4); cut("Code1")
            while now() < t: time.sleep(min(150, max(.1, t - now()))); look("running"); machine()
        replay(False); time.sleep(5); pgm(False); time.sleep(3); stream(False)
    else:
        import itertools
        F3 = {"stream": stream, "recording": pgm, "Replay": replay}; O = list(itertools.permutations(F3)); rnd.shuffle(O)
        for k, o in enumerate([(x, g) for g in (0, 3) for x in O]):
            x, gap = o; back = (x, x[::-1], rnd.sample(x, 3))[k % 3]; order.append({"t": round(now(), 1), "start": x, "stop": back, "apart_s": gap})
            for n in x: F3[n](True); time.sleep(gap)
            time.sleep(9); look("all on")
            for n in back: F3[n](False); time.sleep(gap)
            time.sleep(3.5)
    look("end"); tr = os.path.join(OUT, LABEL + "-trace.csv"); PLAN != "long" and api("TestReplayTrace", value=tr); time.sleep(4); alive = tlib.alive() and int(tlib.pid()[0]) == pid
    HWL = open(HW).read().split("\n") if os.path.exists(HW) else []
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    for r in recv: r.terminate()
    for r in recv: r.wait()
if K.get("_count") is None:      # the counting part is read again from this file now: it may have been improved while a long test ran
    K["_count"] = 1; import importlib; importlib.reload(lag); exec(compile(open(os.path.abspath(__file__)).read().split("# ---- " + "counting\n", 1)[1], __file__, "exec")); K.pop("_count"); sys.exit()
# ---- counting
run = lambda *a: subprocess.run(a, capture_output=True, text=True)
READ = {}
def DEC(f):
    if f not in READ: READ[f] = lag.decode(f)
    return READ[f]
CAM = lambda c: c // 2097152 + 1 if isinstance(c, int) and c != lag.LOST else None
def facts(f, want):
    i = json.loads(run(q.FP, "-v", "error", "-show_streams", "-show_format", "-of", "json", f).stdout or "{}"); v = [s for s in i.get("streams", []) if s["codec_type"] == "video"]; v = v[0] if v else {}; d = float(i.get("format", {}).get("duration") or 0); a, b = (v.get("r_frame_rate") or "0/1").split("/")
    r = {"codec": v.get("codec_name"), "profile": v.get("profile"), "tag": v.get("codec_tag_string"), "box": i.get("format", {}).get("format_name"), "size": f"{v.get('width')}x{v.get('height')}", "fps": round(int(a) / max(1, int(b)), 2), "mbps": round(os.path.getsize(f) * 8 / d / 1e6, 1) if d else None, "seconds": round(d, 1)}
    DEC(f)
    if f in lag.ERRORS: r["errors"] = lag.ERRORS[f]
    else: e = run(q.FF, "-v", "error", "-i", f, "-f", "null", "-").stderr.strip(); r["errors"] = len(e.split("\n")) if e else 0
    if f.endswith((".mp4", ".mov")) and os.environ.get("AVCHECK"): x = run(os.environ["AVCHECK"], f); r["apple"] = (x.stdout + x.stderr).strip().startswith("ok")
    r["as_set"] = r["codec"] == want[0].split("_")[0] and r["size"] == want[1] and abs(r["fps"] - 59.94) < .02 and ({"prores": "Standard", "prores_lt": "LT"}.get(want[0], r["profile"]) == r["profile"]); return r
def sound(f, F, win, s, first):      # CAM 1's beeps against CAM 1's pictures while it is on
    raw = array.array("h"); raw.frombytes(subprocess.run([q.FF, "-v", "error", "-i", f, "-map", "0:a:0", "-af", "aresample=48000:async=1:first_pts=0,pan=mono|c0=c1,highpass=f=800,lowpass=f=1300", "-f", "s16le", "-"], capture_output=True).stdout); mx = max(max(raw, default=0), 1); on = []; last = -48000
    for j in range(0, len(raw), 480):      # only where something is loud enough
        z = raw[j:j + 480]
        if max(z) <= mx * .3 and -min(z) <= mx * .3: continue
        for k in range(j, j + len(z)):
            if abs(raw[k]) > mx * .3:
                if k - last > 24000: on.append(k / 48000)
                last = k
    f0 = F[0][0] if f.endswith((".flv", ".ts")) else 0; M = [t - f0 for t, c in F if CAM(c) == 1 and (c - first) % 120 == 0 and any(a + .3 <= t + s < b - .5 for a, b, _ in win)]; off = []
    for m in M:
        b = min(on, key=lambda x: abs(x - m), default=None)
        if b is not None and abs(b - m) < .5: off.append((b - m) * 1000)
    if len(off) < 4: return None
    n = max(1, len(off) // 4); med = lambda z: sorted(z)[len(z) // 2]; return {"beeps": len(off), "start": round(med(off[:n]), 1), "middle": round(med(off), 1), "end": round(med(off[-n:]), 1), "least": round(min(off), 1), "most": round(max(off), 1)}
LOOP = 1 - int(json.loads(subprocess.run([q.FP, "-v", "error", "-select_streams", "v", "-show_entries", "stream=nb_frames", "-of", "json", CLIPS[0]], capture_output=True, text=True).stdout)["streams"][0]["nb_frames"])
def judge(f, on):      # on: when it was switched on; the show's clock is this + the file's, right to about a second
    F = DEC(f); G = lag.grid(F, R); r = {"frames": len(F), "lost": 0, "repeats": 0, "skipped": 0, "unreadable": sum(c is None for _, c in G), "cuts": 0, "where": []}; last = None
    for t, c in G:
        if c == lag.LOST: r["lost"] += 1; r["where"].append((round(t + on, 2), "lost")); continue
        if c is None: continue
        if last is not None:
            d = c - last[1]
            if d == 1 or d == LOOP and CAM(c) == CAM(last[1]): pass
            elif any(a - 3 <= t + on <= b + 3 for a, b, _ in ev) and (d >= 100 or d <= -100): r["cuts"] += 1
            elif d == 0: r["repeats"] += 1; r["where"].append((round(t + on, 2), "repeat"))
            elif d > 0 and round((t - last[0]) * R) == d: pass      # the hole itself was counted as lost
            else: r["skipped"] += 1; r["where"].append((round(t + on, 2), d))
        last = (t, c)
    live = [(b + 4, a - 4, "live") for (_, b, n), (a, _, _) in zip([(0, -1e6, "Code1")] + ev, ev + [(1e6, 0, "")]) if n == "Code1"]
    r["on_air"] = [{"what": n, "from": round(a, 1), "bad": sum(a <= w[0] < b for w in r["where"])} for (_, a, n), b in zip([(0, -1e6, "Code1")] + ev, [e[0] for e in ev] + [1e9])]
    r["where"] = r["where"][:30]; r["cuts_made"] = sum(on < a < on + F[-1][0] for a, _, _ in ev) if F else 0; r["sound_ms"] = sound(f, F, live, on, 1000); return r
res = {"label": LABEL, "app": os.environ.get("HONGMIX_APP"), "args": K, "rate": check_rate, "alive": alive, "orders": order, "log": log, "marks": marks, "replay": store, "hw": collections.Counter(x for x in HWL if x), "files": {}}
def add(name, f, want, on):
    r = dict(facts(f, want)); r.update(judge(f, on)); so = r["sound_ms"]; r["sound_ok"] = so is None or max(abs(so["middle"] - so["start"]), abs(so["end"] - so["start"])) <= 1
    r["ok"] = r["frames"] > 100 and not (r["lost"] or r["repeats"] or r["skipped"] or r["unreadable"] or r["errors"]) and r["cuts"] == r["cuts_made"] and r["as_set"] and r.get("apple", True) and r["sound_ok"]; res["files"][name] = r
P = sorted(glob.glob(os.path.join(D, "P", "**", "*." + BOX), recursive=True), key=os.path.getmtime); on = lambda w: [x["t"] for x in log if x["what"] == w]
from concurrent.futures import ThreadPoolExecutor
if PLAN == "long":
    with ThreadPoolExecutor(2) as ex: list(ex.map(DEC, P + streams))      # both long files at once
    print("READ", LABEL, time.strftime("%T"), flush=True)
for n, (f, t) in enumerate(zip(P, on("recording on"))): add(f"PGM {n + 1}", f, (PGM, "1920x1080"), t)
for n, (f, t) in enumerate(zip(streams, on("stream on"))): add(f"Stream {n + 1}", f, (ST, "1920x1080"), t)
full = len(P) == len(on("recording on")) and all(os.path.exists(f) and os.path.getsize(f) > 20000 for f in streams) and len(streams) == len(on("stream on"))
# ---- what each switch did to the render thread, and to the files
T = [x.strip().split(",") for x in (open(tr) if PLAN != "long" else [])]; pick = [float(t) - t0 for k, t, v in T if k == "pick"]; gaps = [(b, (b - a) * 1000) for a, b in zip(pick, pick[1:])]; slow = collections.defaultdict(int)
for k, t, v in T:
    if k == "slowTick": slow[round(float(t) - t0, 2)] += int(v) % 1000000
hurt = [(w[0], n) for n, x in res["files"].items() for w in x["where"]]; rows = []
for x in log:
    t = x["t"]; w = lambda a, b: round(max((g for y, g in gaps if t + a <= y < t + b), default=0), 1); sl = lambda a, b: round(max((u for y, u in slow.items() if t + a <= y < t + b), default=0) / 1000, 1)
    rows.append(dict(x, gap_before=w(-5, 0), gap_after=w(0, 5), slow_before_ms=sl(-5, 0), slow_after_ms=sl(0, 5), hurt=[h for h in hurt if t - 5 <= h[0] < t + 5]))
res["switches"] = rows; kinds = {}
for x in rows:
    k = kinds.setdefault(re.sub(r" \d+ s$", " set", x["what"]), {"times": 0, "hurt": 0, "gap_before": 0, "gap_after": 0, "slow_after_ms": 0, "took": 0}); k["times"] += 1; k["hurt"] += len(x["hurt"])
    for y in ("gap_before", "gap_after", "slow_after_ms", "took"): k[y] = max(k[y], x[y])
res["kinds"] = kinds; res["drops"] = max(m["drops"] for m in marks); res["render_max_ms"] = max(m["max_ms"] for m in marks); loss = {}
for m in marks:
    for k, v in m["loss"].items(): loss[k] = max(loss.get(k, 0), v)
res["counted"] = loss; asked = [x for x in log if x["said"] != "ok"]; soft = [x for x in res["hw"] if "software" in x or "unknown" in x]
repbad = [x for x in store if any(x["missing"]) or any(abs(n - x["s"] * R) > 12 for n in x["stored"])]      # (while the store deletes its oldest pictures the number kept goes down)
trimmed = [x for x in repbad if not any(m > 0 for m in x["missing"]) and max(x["stored"]) < x["s"] * R + 12 and x["gb"] > GB - 2]; repbad = [x for x in repbad if x not in trimmed]      # its oldest were deleted: then what the app counted decides
whole = alive and full and check_rate.replace(" ", "") == "1080p59.94" and (gaps or PLAN == "long") and not res["drops"] and not loss and not soft and not asked and all(x["ok"] for x in res["files"].values()) and not repbad
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1, ensure_ascii=False)
for n, x in res["files"].items(): print("ROW", LABEL, n, "ok" if x["ok"] else "BAD", {k: v for k, v in x.items() if k != "ok"}, flush=True)
for n, k in kinds.items(): print("SWITCH", LABEL, n, k, flush=True)
print("PASS" if whole else "FAIL", LABEL, PLAN, RC, check_rate, "drops", res["drops"], "render max", res["render_max_ms"], "longest gap", round(max((g for _, g in gaps), default=0), 1), "counted", loss, "Replay on", len(store), "times", "bad", repbad[:4], "oldest deleted meanwhile", len(trimmed), "refused", asked[:3], "files", len(res["files"]), "complete", full, "bad files", [n for n, x in res["files"].items() if not x["ok"]], "encoders", dict(res["hw"]), flush=True)
if not whole: shutil.rmtree(os.path.join(D, "replay"), ignore_errors=True)
if not whole and shutil.disk_usage(D).free > 45e9:      # a failed run keeps its recordings for the search of the cause
    keep = os.path.join(tlib.T, "failed", LABEL + time.strftime("-%H%M%S")); os.makedirs(os.path.dirname(keep), exist_ok=True); shutil.rmtree(os.path.join(D, "replay"), ignore_errors=True); shutil.move(D, keep); print("KEPT", LABEL, keep, flush=True)
elif not whole: print("KEPT", LABEL, "nothing: less than 45 GB free", flush=True)
shutil.rmtree(D, ignore_errors=True)
