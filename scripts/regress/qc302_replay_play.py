#!/usr/bin/env python3
"""3.0.2: ordinary Replay (not Simple Delay) at 1x on Program, every frame and beep. Hidden QC copy.
  qc302_replay_play.py <out-dir> <label> <cam1.mov>     Replay A jumps back 10 s and plays 20 s; pause; a 5 s clip; LIVE"""
import collections, glob, json, os, shutil, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, C1 = sys.argv[1:4]
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "qc302_delay_ops.py")).read()
sys.argv = ["x", OUT, LABEL, C1, C1]
g = {"__file__": __file__, "__name__": "m"}; exec(compile(src[:src.index("D = os.path.join(tlib.T")], "ops", "exec"), g)
q, tlib, lag, api, acc, R, place = (g[k] for k in ("q", "tlib", "lag", "api", "acc", "R", "place"))
D = os.path.join(tlib.T, "replay-play"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True)
q.setlang(); q.project(D, [C1], 1, [False, False], [5, 5], os.path.join(D, "replay"))
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = "1080p5994"
for o in p["outputs"]: o["videoKbps"] = 4000
json.dump(p, open(S, "w"))
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
time.sleep(3); api("LoopOn", input="Code1"); api("AutoPauseOff", input="Code1"); api("Play", input="Code1"); time.sleep(1)
api("ReplayStartRecording"); time.sleep(1); api("StartRecording"); t0 = time.time(); T = lambda: time.time() - t0
def at(s): time.sleep(max(0, s - T()))
at(14); api("ReplaySelectChannelA"); api("ReplayJumpSeconds", value="-10"); at(15); api("ReplayPlay"); at(37); api("ReplayPause")
at(40); api("ReplayMarkInOut", value="5"); at(41); api("ReplayPlayLastEvent"); at(49); api("ReplayLive"); at(56)
api("StopRecording"); time.sleep(3); alive = tlib.alive(); tlib.quit_app(); time.sleep(1)
P, Q = (lag.grid(lag.decode(q.newest(D, n)), R) for n in ("REC-PGM", "REC-SRC")); left, right = acc["audio"](q.newest(D, "REC-PGM")); L = place(P, Q); res = {}
for n, a, b in (("1x play", 16, 36.5), ("clip", 41.7, 45.8), ("LIVE", 50, 55.5)):
    w = L[int(a * R):int(b * R)]; h = collections.Counter(w); y = acc["sync"](P, right, a, b); ck, sil = acc["breaks"](left, a, b)
    res[n] = {"frames": len(w), "lag": dict(h), "sync": y, "clicks": ck[:6], "silences": sil}; print(LABEL, n, res[n], flush=True)
print(LABEL, "alive", alive, "crashes", tlib.crashes()); json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1)
