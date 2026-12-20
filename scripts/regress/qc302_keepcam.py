#!/usr/bin/env python3
"""3.0.2 #24: the cameras chosen for Replay A and B stay through the first start, off / on, a codec change and a format change;
a camera without a source falls back to the first. Checked twice: what the API says (the window reads the same value) and the
pictures of a PGM recording. Files only, nothing on screen. Not covered: the Clear button (same code, needs a visible window).
Usage: qc302_keepcam.py <label> <4 code clips, comma>"""
import os, sys, time, json, glob, shutil, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
LABEL, CL = sys.argv[1], sys.argv[2].split(","); sys.argv = [sys.argv[0], "lib"]
import qc302_simple_delay as q, qc302_lag as lag, tlib
from tlib import api
assert tlib.BUNDLE.endswith(".qc"), "QC copy only"
D = os.path.join(tlib.T, "keepcam"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D)
q.project(D, CL, 4, [False, False], [3, 3], os.path.join(D, "replay"))
SES = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); base = json.load(open(SES)); PGM = os.path.join(D, "REC-PGM")
base["outputs"] = base["outputs"][:1]; base["programIndex"] = 0; base["formatID"] = "1080p59.94"; base["replay"]["codec"] = "h264"
def variant(name, fmt="1080p59.94", codec="h264", empty=None):
    p = json.loads(json.dumps(base)); p["formatID"] = fmt; p["replay"]["codec"] = codec
    if empty is not None: p["replay"]["cameraIDs"][empty] = ""
    f = os.path.join(D, name + ".bmix"); json.dump(p, open(f, "w")); return f
json.dump(base, open(SES, "w"))
def seen(*names):      # which clip each of these shows on Program: the commonest one in a short recording
    had = set(glob.glob(PGM + "/**/*.mov", recursive=True)); out = []
    for n in names:
        api("CutDirect", input=n); time.sleep(.6); api("StartRecording"); time.sleep(2); api("StopRecording"); time.sleep(1.5)
        new = set(glob.glob(PGM + "/**/*.mov", recursive=True)) - had; had |= new
        v = [c // 2097152 for f in new for _, c in lag.decode(f) if c is not None and c >= 0]
        out.append(collections.Counter(v).most_common(1)[0][0] if v else None)
    return out
def cams(): s = q.dstate(); return [int(s[c]["camera"]) for c in "AB"]
def play():
    for k in range(4): n = f"Code{k + 1}"; api("LoopOn", input=n); api("AutoPauseOff", input=n); api("Play", input=n)
def on(): api("ReplayStartRecording"); time.sleep(5)
def off(): api("ReplayStopRecording"); time.sleep(3)
def check(name, want):
    api("ReplaySelectChannelAB"); api("ReplayLive"); time.sleep(.5); c = cams(); p = seen("Replay A", "Replay B"); w = [REF[k - 1] for k in want]
    q.rec(LABEL + " " + name, c == want and p == w, f"chosen {c}, wanted {want}; pictures {p}, wanted {w}; recording {tlib.state().count('<hmReplay ') and 'recording=' + chr(34) + 'True' in tlib.state()}")
try:
    assert tlib.launch(), "launch failed"
    time.sleep(4); play(); time.sleep(1); REF = seen("Code1", "Code2", "Code3", "Code4"); q.rec(LABEL + " the four clips can be told apart", len(set(REF)) == 4 and None not in REF, REF)
    api("ReplayACamera2"); api("ReplayBCamera3"); on(); check("first start after launch", [2, 3])
    off(); on(); check("off and on", [2, 3])
    off(); api("TestOpenProject", value=variant("hevc", codec="hevc"), timeout=60); time.sleep(4); play(); on(); check("another codec", [2, 3])
    off(); api("TestOpenProject", value=variant("p50", fmt="1080p50", codec="hevc"), timeout=60); time.sleep(4); play(); on(); check("another format", [2, 3]); print("rate", tlib.rate(), flush=True)
    off(); api("TestOpenProject", value=variant("empty", codec="hevc", empty=2), timeout=60); time.sleep(4); play(); on(); check("B's camera has no source any more", [2, 1])
    q.rec(LABEL + " app alive", tlib.alive())
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    shutil.rmtree(D, ignore_errors=True)
print(("PASS" if all(r[1] for r in q.rows) else "FAIL"), LABEL, flush=True)
