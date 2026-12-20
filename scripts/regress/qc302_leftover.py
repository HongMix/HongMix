#!/usr/bin/env python3
"""3.0.2: what a killed HongMix (OLD_APP = 3.0.1 or any) leaves in the Replay folder is removed by the next recording of this app;
other people's files stay.  qc302_leftover.py <out-dir> <label> <clip> <app that is killed>"""
import glob, json, os, shutil, signal, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIP, KILLED = sys.argv[1:5]; NEW = os.environ["HONGMIX_APP"]; sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib
from tlib import api
D = os.path.join(tlib.T, "leftover"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); rf = os.path.join(D, "replay"); q.setlang(); q.project(D, [CLIP], 2, [False, False], [0, 0], rf, max_gb=5.0)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); keep = open(S).read(); assert all(x["kind"] in ("media", "replay") for x in json.loads(keep)["inputs"])
if tlib.pid(): tlib.quit_app(); time.sleep(2)
tlib.APP = KILLED; assert tlib.launch(), "launch failed"
time.sleep(3); api("ReplayStartRecording"); time.sleep(12); pid = tlib.pid()[0]; os.kill(int(pid), signal.SIGKILL); time.sleep(3)
old = {f: os.stat(f).st_ino for f in glob.glob(rf + "/**/*.bin", recursive=True)}; ses = sorted({os.path.dirname(f) for f in old}); mb = sum(os.path.getsize(f) for f in old) / 1e6
mine = []
for d in ses + [rf]:
    for n in ("holiday.bin", "s00_000000.bin.mov", "song.mov"): open(os.path.join(d, n), "w").write("mine"); mine.append(os.path.join(d, n))
open(S, "w").write(keep); tlib.APP = NEW; assert tlib.launch(), "launch 2 failed"
time.sleep(3); api("ReplayStartRecording"); time.sleep(5); left = [f for f, i in old.items() if os.path.exists(f) and os.stat(f).st_ino == i]; alive = tlib.alive(); tlib.quit_app(); time.sleep(3)
after = glob.glob(rf + "/**/s??_??????.bin", recursive=True); ok = old and not left and alive and all(os.path.exists(x) and open(x).read() == "mine" for x in mine)
print("PASS" if ok else "FAIL", LABEL, f"left by the killed app {len(old)} files {mb:.0f} MB in {[os.path.basename(d) for d in ses]}, still there after the next start {len(left)}, after quitting {len(after)}, my {len(mine)} files kept {sum(os.path.exists(x) for x in mine)}", flush=True); shutil.rmtree(D, ignore_errors=True)
