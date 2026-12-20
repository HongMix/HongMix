#!/usr/bin/env python3
"""3.0.2: an input that is sound only (wav, mp3, m4a) as it arrives in a Program recording. A short click every 50 ms: any other distance between two
clicks is sound left out, repeated or a hole. Straight for 25 s, then a pause and on again. Hidden QC copy, fake home, nothing but made-up files.
  qc302_sound_file.py <label> <wav|mp3|m4a>      HONGMIX_APP picks the app"""
import array, collections, glob, json, math, os, re, shutil, signal, subprocess, sys, time
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))
sys.path.insert(0, os.environ.get("REGRESS", os.path.dirname(os.path.abspath(__file__))))
LABEL, BOX = sys.argv[1:3]; sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
D = os.path.join(tlib.T, "sound-file"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); W = os.path.join(D, "clicks.wav"); F = os.path.join(D, "clicks." + BOX)
one = [int(16000 * math.sin(2 * math.pi * 3000 * k / 48000)) if k < 96 else 0 for k in range(2400)]      # 2 ms of 3 kHz, 48 ms of nothing
raw = array.array("h", [v for k in one for v in (k, k)] * (20 * 90)).tobytes()
subprocess.run([q.FF, "-v", "error", "-y", "-f", "s16le", "-ar", "48000", "-ac", "2", "-i", "-", W], input=raw, check=True)
if BOX != "wav": subprocess.run([q.FF, "-v", "error", "-y", "-i", W, "-b:a", "256k", F], check=True)
q.setlang(); q.project(D, [F], 1, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=2, program_replay=False)
f = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(f)); p["formatID"] = "1080p5994"; p["outputs"] = p["outputs"][:1]
assert all(x["kind"] in ("media", "replay") for x in p["inputs"]); json.dump(p, open(f, "w"))
log = os.path.join(q.FAKE, "Library/Logs/HongMix/hongmix.log"); at = os.path.getsize(log) if os.path.exists(log) else 0
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "Error: launch failed"
try:
    time.sleep(3); api("AudioAutoOff", input="Code1"); api("AudioOn", input="Code1"); api("CutDirect", input="Code1"); api("Restart", input="Code1"); api("Play", input="Code1"); time.sleep(3)
    api("StartRecording"); time.sleep(25); api("Pause", input="Code1"); time.sleep(2); api("Play", input="Code1"); time.sleep(13); api("StopRecording"); time.sleep(3)
finally:
    tlib.quit_app()
out = sorted(glob.glob(D + "/REC-PGM/*.m*"), key=os.path.getmtime)[-1]
s = array.array("h", subprocess.run([q.FF, "-v", "error", "-i", out, "-vn", "-ac", "1", "-ar", "48000", "-f", "s16le", "-"], capture_output=True).stdout)
t = []; k = 0
while k < len(s):      # a click: the first loud sample after 10 ms without one
    if abs(s[k]) > 2500: t.append(k / 48); k += 480
    else: k += 1
gap = [(a, b - a) for a, b in zip(t, t[1:])]; hole = max(gap, key=lambda x: x[1]) if gap else (0, 0)      # the longest one is the pause
bad = [(round(a / 1000, 2), round(d, 1)) for a, d in gap if abs(d - 50) > 1 and not hole[0] - 60 <= a <= hole[0] + 60]
seen = open(log, "rb").read()[at:].decode("utf8", "replace").count("Audio re-align Code1")
ok = len(t) > 600 and not bad and 1500 < hole[1] < 3000
print("PASS" if ok else "FAIL", LABEL, BOX, "clicks", len(t), "wrong distances", len(bad), "of", len(gap), "pause", round(hole[1]), "ms, re-aligned", seen, "times; first", bad[:6], "most common", collections.Counter(x[1] for x in bad).most_common(4), flush=True)
