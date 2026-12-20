#!/usr/bin/env python3
"""3.0.2: does a replay on Program stand still when the buffer reaches its size and the oldest minute is deleted?
Ordinary Replay at 1x, so the same test runs on 3.0.1. Hidden QC copy, 1080p59.94, 4 CAMs. HONGMIX_APP picks the app.
  qc302_buffer_full.py <out-dir> <label> <clips,comma> codec=prores gb=4 sec=330
A standstill = 4 or more ticks with the same picture on Program, by its printed number."""
import glob, json, os, re, shutil, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=") for x in sys.argv[4:])
SEC, GB = float(K.get("sec", 330)), float(K.get("gb", 4)); R = 60000 / 1001; sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
D = os.path.join(tlib.T, "buffer-full"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True)
q.setlang(); q.project(D, CLIPS, 4, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=GB)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = "1080p5994"
p["replay"].update(codec=K.get("codec", "prores"), maxGB=GB, autoDelete=True); p["outputs"] = [dict(x, videoKbps=8000) for x in p["outputs"][:2]]; assert [x["name"] for x in p["outputs"]] == ["REC-PGM", "REC-SRC"]
for k in range(int(K.get("rec", 0))): f = os.path.join(D, f"X{k + 1}"); os.makedirs(f); p["outputs"].append(dict(p["outputs"][0], name=f"X{k + 1}", recordFolder=f, videoCodec=["hevc", "h264"][k % 2]))      # more encoders at work
json.dump(p, open(S, "w"))
assert all(x["kind"] in ("media", "replay") for x in p["inputs"]) and ".qc" in tlib.BUNDLE and os.environ.get("HONGMIX_FAKE_HOME"), "clips and Replay only, QC copy, fake home"
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
time.sleep(3)
for k in range(len(CLIPS)): api("LoopOn", input=f"Code{k + 1}"); api("AutoPauseOff", input=f"Code{k + 1}"); api("Play", input=f"Code{k + 1}")
size = []; folder = os.path.join(D, "replay")
def used(): return sum(os.path.getsize(f) for f in glob.glob(os.path.join(folder, "**", "*.bin"), recursive=True) if os.path.exists(f))
try:
    api("ReplayStartRecording"); time.sleep(15); api("ReplaySelectChannelA"); api("ReplayJumpSeconds", value="-10"); time.sleep(.5); api("ReplayPlay"); time.sleep(2)
    if K.get("edge"): api("ReplaySetSpeed", value="4"); time.sleep(5); api("ReplaySetSpeed", value="1"); time.sleep(1)      # run up to the newest recorded picture and stay there
    LOAD0 = os.getloadavg()[0]; TR = os.path.join(OUT, LABEL + "-trace.csv"); TRACED = "tracing" in str(api("TestReplayTrace", value="start")[1]); api("StartRecording"); t0 = time.time()      # 3.0.1 has no trace
    tlib.must_write({"REC-PGM": os.path.join(D, "REC-PGM"), "REC-SRC": os.path.join(D, "REC-SRC"), "Replay": folder})
    if TRACED and not os.access(OUT, os.W_OK): raise SystemExit("Error: the trace cannot be written")
    while time.time() - t0 < SEC:
        try: size.append((round(time.time() - t0, 1), used()))
        except OSError: pass
        time.sleep(.5)
    RD = re.search(r'<replayDecks early="(\d+)" missing="(\d+)"', str(tlib.state())); READS = tuple(map(int, RD.groups())) if RD else None      # pictures a deck asked for too early / never recorded (283 on)
    DROPS = q.hs.state()["render"].get("dropped"); TRACED and api("TestReplayTrace", value=TR); api("StopRecording"); time.sleep(3); alive = tlib.alive()
finally: tlib.quit_app(); time.sleep(1)
drops = [round(b[0], 1) for a, b in zip(size, size[1:]) if b[1] < a[1] - 1e8]
F = lag.grid(lag.decode(q.newest(D, "REC-PGM")), R); runs = []; n = 0
for (ta, a), (tb, b) in zip(F, F[1:]):
    if tb > SEC - 2 or tb < 2: continue
    if b == a and isinstance(b, int): n += 1
    else:
        if n: runs.append((round(tb, 2), n))
        n = 0
still = [(t, round(k * 1000 / R)) for t, k in runs if k >= 4]; frames = sum(1 for t, v in F if isinstance(v, int) and 2 < t < SEC - 2)
def steps(G): return [(round(tb, 2), b - a) for (ta, a), (tb, b) in zip(G, G[1:]) if 2 < tb < SEC - 2 and isinstance(a, int) and isinstance(b, int) and lag.LOST not in (a, b) and b - a != 1 and abs(b - a) < 100]
CG = lag.grid(lag.decode(q.newest(D, "REC-SRC")), R); HOLES = [sum(1 for t, v in G if v == lag.LOST) for G in (F, CG)]; pgm = steps(F); cam = steps(CG)      # CAM 1 itself, recorded at the same time (it plays 10 s ahead of Replay)
# where each one was made: the clip / its pick (trace camStart), CAM 1's own recording, the deck's picture number, or only Program
import bisect, collections
at = collections.defaultdict(list); [at[c].append(t) for t, c in CG if isinstance(c, int) and c != lag.LOST]
lags = collections.Counter(round((t - u) * R) for t, c in F[600:] if isinstance(c, int) for u in at.get(c, ()) if -1 < t - u < 30); LAG = lags.most_common(1)[0][0] if lags else None; EDGE = dict(collections.Counter(round((t - u) * R) for t, c in F[600:] if isinstance(c, int) for u in at.get(c, ()) if -1 < t - u < .5).most_common(6))      # how many pictures behind CAM 1
srcev = []; deck = []; ticks = []; slow = []; mono = None
if TRACED:
    prev = held = last = None
    for x in open(TR):
        k, t, v = x.strip().split(","); mono = float(t) if mono is None else mono; t = float(t) - mono; v = int(v)
        if k == "pick": ticks.append(t)
        elif k == "camStart":
            if prev is not None and v - prev != 1: srcev.append((round(t, 2), v - prev))
            prev = v
        elif k == "show" or k == "rescue" and held is not None and 0 < v - held < 40: held = v
        elif k == "hook" and held is not None:
            if last is not None and held - last != 1: deck.append((round(t, 2), held - last))
            last = held
        elif k == "slowTick": slow.append((round(t, 2), v // 1000000, v % 1000000))
where = []
near = lambda L, t, w=.1: any(abs(a[0] - t) < w for a in L)
for t, d in pgm:
    b = t - (LAG or 0) / R; g = [round((y - x) * 1000, 1) for x, y in zip(ticks, ticks[1:]) if abs(y - t) < .15 and abs(y - x - 1 / R) > .004]
    where.append({"t": t, "step": d, "cam1_file_then": near(cam, b), "cam1_file_now": near(cam, t), "source_then": near(srcev, b) if TRACED else None, "deck_now": near(deck, t) if TRACED else None, "odd_ticks_ms": g[:4], "delete_near": near([(x,) for x in drops], t, 1.0)})
sums = dict(collections.Counter("+".join(k for k in ("source_then", "cam1_file_then", "deck_now", "delete_near") if w[k]) or "only Program" for w in where)); loops = [round(tb, 2) for (ta, a), (tb, b) in zip(CG, CG[1:]) if isinstance(a, int) and isinstance(b, int) and lag.LOST not in (a, b) and b - a < -100]
json.dump({"pgm": F, "cam1": CG}, open(os.path.join(OUT, LABEL + "-numbers.json"), "w"))
ok = not pgm and not any(HOLES) and not (READS and any(READS)) and alive and frames > SEC * R * .9 and (len(drops) >= 2 or bool(K.get("nodelete"))) and not still
res = {"label": LABEL, "app": os.environ["HONGMIX_APP"], "args": K, "deletes_at": drops, "standstills_ms": still, "single_repeats": sum(k for _, k in runs if k < 4), "skips": sum(1 for _, d in pgm if d > 1), "irregular": pgm[:80], "cam1_irregular": cam[:80], "lag_frames": LAG, "missing_in_files_pgm_cam1": HOLES, "deck_early_missing": READS, "frames_behind_when_near_live": EDGE, "lag_by_minute": [(int(t), round((t - max(u for u in at[c] if u <= t + .5)) , 2)) for t, c in F[60::600] if isinstance(c, int) and any(u <= t + .5 for u in at.get(c, ()))], "made_where": sums, "each": where[:120], "source_events": srcev[:80], "deck_events": deck[:80], "loops": loops, "odd_ticks": sum(abs(y - x - 1 / R) > .004 for x, y in zip(ticks, ticks[1:])), "slow_ticks": slow[:40], "render_drops": DROPS, "load_start": LOAD0, "frames_read": frames, "max_gb_on_disk": round(max(s for _, s in size) / 1e9, 2), "load": os.getloadavg()[0]}
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); print("PASS" if ok else "FAIL", LABEL, {k: v for k, v in res.items() if k not in ("app", "args", "each", "source_events", "deck_events", "slow_ticks", "irregular", "cam1_irregular")}, "cam1_irregular", len(cam), "source", len(srcev), "deck", len(deck), flush=True)
shutil.rmtree(D, ignore_errors=True)
