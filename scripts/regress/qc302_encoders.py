#!/usr/bin/env python3
"""3.0.2: how many encodes run before a frame is lost, and where it was held up. Hidden QC copy, 1080p59.94.
  qc302_encoders.py <out-dir> <label> <cam1> <cam2> cams=4 rec=1 stream=1 codec=h264 sec=60 busy=0 [kbps=20000]
Replay A 5 s and B 10 s in Simple Delay, Program cuts between them every 10 s. Every recorded file is checked by its frame
times (a hole = a lost frame), Replay by the frame numbers on Program and its own counters. One line per run."""
import glob, json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, C1, C2 = sys.argv[1:5]; CLIPS = C1.split(",") + ([C2] if C2 != "-" else []); K = dict(x.split("=") for x in sys.argv[5:])
CAMS, REC, STREAM, CODEC, SEC, BUSY, KBPS = int(K.get("cams", 4)), int(K.get("rec", 1)), int(K.get("stream", 1)), K.get("codec", "h264"), float(K.get("sec", 60)), int(K.get("busy", 0)), 0; FMT, FPS = K.get("fmt", "1080p5994"), K.get("fps", "60000/1001"); ISO = int(K.get("iso", 0))
RC = int(K.get("rcams", CAMS))      # Replay cameras (0 = Replay off: Program cuts between two clips instead); iso / isocodec / isokbps = MultiCorder; rcodec=hevc:72
sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
R = eval(FPS)
D = os.path.join(tlib.T, "encoders"); shutil.rmtree(D, ignore_errors=True)
FREE = lambda: shutil.disk_usage(os.path.expanduser("~")).free / 1e9; KEEP = 30      # GB that must stay free on this Mac
kb_ = [300000 if c == "prores" else int(b) for c, b in [(CODEC.split(",")[k % len(CODEC.split(","))], str(K.get("kbps", 20000)).split(",")[k % len(str(K.get("kbps", 20000)).split(","))]) for k in range(REC)]]
iso_ = ISO * (300000 if K.get("isocodec") == "prores" else int(K.get("isokbps", 20000))); NEED = (sum(kb_) + iso_ + 6e3 * STREAM) * (SEC + 20) / 8e6 + min(float(K.get("buffer", 60)), RC * 206e6 / 8 * (SEC + 20) / 1e9)
print(f"needs about {NEED:.0f} GB, {FREE():.0f} GB free", flush=True); assert FREE() - NEED > KEEP, f"Error: not enough room: {NEED:.0f} GB needed, {FREE():.0f} GB free, {KEEP} GB must stay"
os.makedirs(D); os.makedirs(OUT, exist_ok=True)
q.setlang(); q.project(D, CLIPS, CAMS, [True, True], [5, 10], os.path.join(D, "replay"), max_gb=60.0)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = FMT
if ISO:          # MultiCorder records the first <iso> cameras
    mf = os.path.join(D, "MC"); os.makedirs(mf); p["multiCorder"] = {"folder": mf, "videoCodec": K.get("isocodec", "h264"), "videoKbps": int(K.get("isokbps", 20000))}
    for x in p["inputs"][:ISO]: x["multiCorder"] = True
if "rcodec" in K:
    p["replay"]["codec"] = K["rcodec"].split(":")[0]
    if ":" in K["rcodec"]: p["replay"]["hevcQuality" if K["rcodec"].startswith("hevc") else "quality"] = int(K["rcodec"].split(":")[1])
AI, DLY = K.get("ai") == "on", K.get("delay", "A+B")      # ai=on: Replay B plays in slow motion with AI frames; delay=off|A|A+B
if AI: p["replay"]["aiSlow"] = True
if RC and DLY != "A+B": p["replay"]["delayMode"] = [DLY == "A", False]; p["programIndex"] = CAMS if DLY == "A" else 0
if RC < CAMS: p["replay"]["cameraIDs"] = [c if k < RC else "" for k, c in enumerate(p["replay"]["cameraIDs"])]
if not RC: p["programIndex"] = 0; p["replay"]["delayMode"] = [False, False]
if "buffer" in K: p["replay"]["maxGB"], p["replay"]["autoDelete"] = float(K["buffer"]), True
base = p["outputs"][0]; outs = []
for k in range(REC):
    f = os.path.join(D, f"R{k + 1}"); os.makedirs(f); cs = CODEC.split(","); kb = str(K.get("kbps", 20000)).split(","); outs.append(dict(base, name=f"R{k + 1}", recordFolder=f, videoCodec=cs[k % len(cs)], videoKbps=int(kb[k % len(kb)])))
recv = []
for k in range(STREAM):
    port = 19360 + k; recv.append(subprocess.Popen([q.FF, "-v", "quiet", "-y", "-listen", "1", "-i", f"rtmp://127.0.0.1:{port}/live/t", "-c", "copy", "-f", "flv", os.path.join(D, f"recv{k}.flv")], stdin=subprocess.DEVNULL))
    outs.append({"kind": "stream", "name": f"RTMP{k + 1}", "proto": "rtmp", "platformID": "", "rtmpServer": f"rtmp://127.0.0.1:{port}/live", "streamKey": "t", "videoKbps": 6000})
p["outputs"] = outs; json.dump(p, open(S, "w"))
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
time.sleep(4); pid = str(tlib.pid()[0]); busy = []
for k in range(CAMS): api("LoopOn", input=f"Code{k + 1}"); api("AutoPauseOff", input=f"Code{k + 1}"); api("Play", input=f"Code{k + 1}")
try:
    if RC: api("ReplayStartRecording")
    time.sleep(1)
    PAIR = [1, 2] if not RC or DLY == "off" else [CAMS + 1, 1] if DLY == "A" else [CAMS + 1, CAMS + 2]
    api("TestReplayTrace", value="start"); trec = time.time(); cuts = []; EV = max(1, int(float(K.get("cut", 10)) / 10))
    if REC: api("StartRecording")
    if REC: tlib.must_write({f"R{k + 1}": os.path.join(D, f"R{k + 1}") for k in range(REC)} | ({"Replay": os.path.join(D, "replay")} if RC else {}) if sys.version_info >= (3, 9) else {"R1": os.path.join(D, "R1")})
    if ISO: api("StartMultiCorder")
    if STREAM: api("StartStreaming")
    if "slowdelete" in K: print("slow deletes:", api("TestReplayTrace", value="slowdelete=" + K["slowdelete"]))
    if "slowread" in K: print("slow reads:", api("TestReplayTrace", value="slowread=" + K["slowread"]))
    time.sleep(12); busy = [subprocess.Popen([sys.executable, "-c", "while True: sum(i * i for i in range(20000))"]) for _ in range(BUSY)]
    t0 = time.time(); k = 0; cpu = []; mid = []
    while time.time() - t0 < SEC:
        assert FREE() > KEEP, "Error: less than 30 GB free: stopped"
        if AI and RC and DLY != "A+B":      # slow motion with AI frames on Replay B, shown in Preview
            api("PreviewInput", input=str(CAMS + 2)); api("ReplaySelectChannelB"); api("ReplayJumpSeconds", value="-6"); api("ReplaySetSpeed", value="0.5"); api("ReplayPlay")
        time.sleep(10); k += 1; (api("CutDirect", input=str(PAIR[(k // EV) % 2])), cuts.append(time.time() - trec)) if k % EV == 0 else None
        if k % 6 == 0: mid.append(api("TestReplayTrace", value="holes")[1])      # a capped buffer deletes old pictures: count missing ones before that
        cpu.append(float(subprocess.run(["ps", "-o", "pcpu=", "-p", pid], capture_output=True, text=True).stdout or 0))
    used = sum(os.path.getsize(f) for f in glob.glob(os.path.join(D, "replay", "**", "*.bin"), recursive=True) if os.path.exists(f)) if RC else 0; st = tlib.state(); told = re.findall(r"[^<>\"]*(?:packets|패킷)[^<>\"]*", st)[:3]
    enc = api("TestReplayTrace", value="encoders")[1]; r = q.hs.state()["render"]; load = round(os.getloadavg()[0], 1)
    tracef = os.path.join(OUT, LABEL + "-trace.csv"); api("TestReplayTrace", value=tracef)
    holes_cam = api("TestReplayTrace", value="holes")[1]; loss = re.search(r"<encoderLoss[^>]*>", tlib.state()); tend = time.time()
    for b in busy: b.kill()
    api("StopRecording"); api("StopStreaming"); api("StopMultiCorder") if ISO else None; time.sleep(4); alive = tlib.alive(); loss = re.search(r"<encoderLoss[^>]*>", tlib.state()) or loss      # again: losses at the very end
finally:
    for b in busy: b.kill()
    tlib.quit_app(); time.sleep(1)
    for x in recv: x.terminate()
holes = {}; GB = {}
for f in sorted(glob.glob(os.path.join(D, "R*", "*.mov")) + glob.glob(os.path.join(D, "recv*.flv")) + glob.glob(os.path.join(D, "MC", "**", "*.mov"), recursive=True)):
    o = subprocess.run([q.FP, "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts_time", "-of", "csv=p=0", f], capture_output=True, text=True).stdout
    g = "stream" if f.endswith(".flv") else "multicorder" if "/MC/" in f else "recording"; GB[g] = GB.get(g, 0) + os.path.getsize(f)
    t = sorted(float(x.strip(",")) for x in o.split() if x.strip(",") not in ("", "N/A")); holes[os.path.relpath(f, D).split("/")[0] + ("" if "/MC/" not in f else " " + str(len(holes)))] = sum(max(0, round((b - a) * R) - 1) for a, b in zip(t[2:], t[3:]))
E = [dict(re.findall(r"(\w+)=(\S+)", x), name=x.split(":")[0]) for x in enc.split(" ;; ")]
res = {"label": LABEL, "args": K, "encoders": E, "holes_in_files": holes, "render": {k: r.get(k) for k in ("avgMs", "maxMs", "dropped")}, "cpu": cpu, "load": load, "alive": alive}
span = max(1, tend - trec); GB["replay"] = used; res["gb_per_hour"] = {k: round(v / span * 3.6e-6, 1) for k, v in GB.items()}
res["lost_by"] = {"replay": sum(int(x.get("lost", 0)) for x in E if x["name"].startswith("Replay")), "recording": sum(v for k, v in holes.items() if k.startswith("R")), "multicorder": sum(v for k, v in holes.items() if k.startswith("MC")), "stream": sum(v for k, v in holes.items() if k.startswith("recv"))}; res["files"] = len(holes)
res["multicorder_pictures"] = []          # MultiCorder's own pictures by their numbers: [file, repeats, skips, first places] (clips start over: steps of 100 and more are left out)
for f in sorted(glob.glob(os.path.join(D, "MC", "**", "*.mov"), recursive=True))[:2]:
    n = [(t, c) for t, c in lag.grid(lag.decode(f), R)]; w = [(round(b[0], 2), b[1] - a[1]) for a, b in zip(n, n[1:]) if None not in (a[1], b[1]) and lag.LOST not in (a[1], b[1]) and b[1] - a[1] != 1 and abs(b[1] - a[1]) < 100]
    res["multicorder_pictures"].append([os.path.basename(f), sum(d <= 0 for _, d in w), sum(d > 1 for _, d in w), w[:8]])
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1)
pgm = {"frames": 0, "repeats": 0, "skips": 0, "holes": 0, "black": 0, "where": []}
f1 = sorted(glob.glob(os.path.join(D, "R1", "*.mov"))) if REC else []
if f1:          # every picture on Program by its printed number, away from the cuts
    F = lag.grid(lag.decode(f1[0]), R); near = [c for c in cuts]
    for (ta, a), (tb, b) in zip(F[int(14 * R):], F[int(14 * R) + 1:]):
        if tb > tend - trec - 0.5: continue
        pgm["frames"] += 1
        if lag.LOST in (a, b): pgm["holes"] += b == lag.LOST; continue
        if None in (a, b): pgm["black"] += 1; continue
        if abs(b - a) > 100: pgm['cuts_loops'] = pgm.get('cuts_loops', 0) + 1; continue      # a cut between the decks (5 s apart) or the clip started over: only that one step is left out
        if b == a or b - a > 1: pgm["repeats" if b == a else "skips"] += 1; pgm["where"].append([round(tb, 2), b - a])
# where each repeat / skip comes from: CAM 1 itself (its picture did not change, or jumped, on the tick that was recorded) or Replay
src = []; prev = None; mono = None          # the trace starts just before StartRecording: its first row is file time 0
for x in open(tracef):
    k, t, v = x.strip().split(",")
    if mono is None: mono = float(t)
    if k == "camStart":
        if prev is not None and int(v) - prev != 1: src.append((float(t) - mono, int(v) - prev))
        prev = int(v)
def deck(t): n = sum(1 for c in cuts if c <= t); return 0 if not RC or DLY == "off" else 5 if n % 2 == 0 else 0 if DLY == "A" else 10      # Program starts on Replay A
pgm["source_events"] = len(src); pgm["from_clip"] = sum(1 for t, _ in pgm["where"] if any(abs(t - deck(t) - a) < 0.35 for a, _ in src))
pgm["from_replay"] = len(pgm["where"]) - pgm["from_clip"]
# every incident on Program against what the deck on air held at that tick (same number of repeats and jumps, within 0.3 s)
def incidents(ev):
    g = []
    for t, d in ev:
        if not g or t - g[-1]["last"] > 0.25: g.append({"t": round(t, 2), "last": t, "rep": 0, "jump": []})
        g[-1]["last"] = t
        if d == 0: g[-1]["rep"] += 1
        else: g[-1]["jump"].append(d)
    for x in g: x.pop("last")
    return g
held = {"": [None, None, []], "B": [None, None, []]}; slowticks = []; seenB = False
for x in open(tracef):
    k, t, v = x.strip().split(","); t = float(t) - mono; v = int(v)
    if k == "slowTick": slowticks.append([round(t, 2), v // 1000000, v % 1000000])
    if k in ("show", "showB"): held[k[4:]][0] = v; seenB |= k == "showB"
    elif k in ("rescue", "rescueB"):
        h = held[k[6:]]
        if h[0] is not None and 0 < v - h[0] < 40: h[0] = v
    elif k == "hook":
        for h in held.values():
            if h[1] is not None and t > 13 and h[0] - h[1] != 1 and abs(h[0] - h[1]) <= 100: h[2].append((t, h[0] - h[1]))
            h[1] = h[0]
dk = {d: incidents(h[2]) for d, h in held.items()}; pgm["incidents"] = incidents(pgm["where"]); slow = []
if os.path.exists(tracef + ".slow.csv"): slow = [(float(a) - mono, k, int(u) / 1000) for a, k, u in (x.strip().split(",") for x in open(tracef + ".slow.csv"))]
for x in pgm["incidents"]:
    c = "" if deck(x["t"]) == 5 or not RC else "B"; m = [y for y in dk[c] if abs(y["t"] - x["t"]) < .3 and y["rep"] == x["rep"] and y["jump"] == x["jump"]]
    x["deck"] = c or "A"; x["deck_same"] = bool(m); x["clip_same"] = any(abs(x["t"] - deck(x["t"]) - a) < 0.35 for a, _ in src)
    x["slow"] = [(round(a, 2), k, u) for a, k, u in slow if a < x["t"] + .35 and a + u / 1000 > x["t"] - .1 and (k != "deck: whole tick" or u > 20)][:8]
pgm["unexplained"] = sum(1 for x in pgm["incidents"] if not x["clip_same"] and not (x["deck_same"] and x["slow"]))
res.update(cuts=[round(c, 2) for c in cuts], deck_incidents=dk, deckB_traced=seenB, slow_program_ticks=slowticks[:400]); res.update(replay_gb_at_end=round(used / 1e9, 2), told=told); res.update(source=src, pgm=pgm, replay_stored_missing=holes_cam, encoderLoss=loss and loss.group(0))
bad = [x for h in mid + [holes_cam] for x in h.split()[:RC] if not x.endswith("/0") or x.startswith("0/")]
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1)
lost = sum(int(x.get("lost", 0)) for x in E); rl = sum(int(x.get("lost", 0)) for x in E if x["name"].startswith("Replay"))
counted = {k: int(v) for k, v in re.findall(r'(\w+)="(\d+)"', loss.group(0) if loss else "")}; res["counted"] = counted      # everything the app itself counted as lost, after the encoders too
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1)
w = lambda f: max((float(x.get(f, 0)) for x in E), default=0)
print("PASS" if len(holes) == REC + STREAM + ISO and not any(counted.values()) and not told and not lost and not any(holes.values()) and not bad and not pgm["holes"] and not pgm["black"] and not pgm["repeats"] and not pgm["skips"] and not r.get("dropped") and pgm["frames"] > 600 and pgm.get("cuts_loops", 0) <= len(cuts) + 4 + 4 * int(SEC / 170) and alive else "FAIL", LABEL, f"encodes {len(E)}", f"lost {lost} (Replay {rl})", "counted", {k: v for k, v in counted.items() if v}, "store", told[:1], "by", res["lost_by"], "files", holes, "held at cpu/encode/write", [sum(int(x.get(f, 0)) for x in E) for f in ("at_cpu", "at_encode", "at_write")],
      "Replay stored/missing", holes_cam, "PGM", {k: v for k, v in pgm.items() if k not in ("where", "incidents")}, f"queue {w('queue_max'):.0f} of {w('queue_size'):.0f} encode avg {w('encode_avg')} max {w('encode_max')} write max {w('write_max')} wake max {w('wake_max')} ms, drops {r.get('dropped')} held max {w('held_max_mb'):.0f} MB load {load} cpu {max(cpu):.0f}", flush=True)
