#!/usr/bin/env python3
"""3.0.2 Encoder Test in the app, hidden: every state as an offscreen picture (KO, EN), and what stops it.
qc302_enctest_ui.py <out folder> <clip>"""
import json, os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api
OUT, CLIP = sys.argv[1], sys.argv[2]
sys.argv = ["x", "lib"]
import qc302_simple_delay as q
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME")
os.makedirs(OUT, exist_ok=True)
bad = []
def et(v=""): return str(api("TestEncoderTest", value=v)[1])
def check(what, ok, note=""):
    print(("PASS " if ok else "FAIL ") + what + (" " + note if note else ""), flush=True)
    if not ok: bad.append(what)
def shots(state, names=("startup", "features", "recordsettings", "multicordersettings", "replaysettings")):
    for lang in ("ko", "en"):
        api("SnapshotView", value="lang-%s,%s/x.png" % (lang, OUT)); time.sleep(.6)
        for n in names:
            p = "%s/%s-%s-%s.png" % (OUT, state, n, lang)
            r = api("SnapshotView", value="%s,%s" % (n, p))
            if not os.path.exists(p): check("picture %s %s %s" % (state, n, lang), False, str(r[1])[:120])
def wait_end(most=70):
    t = time.time()
    while "running true" in et() and time.time() - t < most: time.sleep(1)
    return time.time() - t
D = os.path.join(tlib.T, "enctest-ui"); os.makedirs(D, exist_ok=True)
q.setlang(); q.project(D, [CLIP], 2, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=2)
F = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(F))
os.makedirs(os.path.join(D, "MC"), exist_ok=True)
p["formatID"] = "1080p5994"; p["multiCorder"] = {"folder": os.path.join(D, "MC"), "videoCodec": "hevc", "container": "mp4", "videoKbps": 20000}; p["inputs"][0]["multiCorder"] = True
json.dump(p, open(F, "w"))
assert tlib.launch()
try:
    time.sleep(3)
    et("clear"); time.sleep(.5)
    check("no result: none kept", "result none" in et(), et()); shots("none")
    et("start"); time.sleep(1); first = et(); et("start"); time.sleep(.5)
    check("pressed twice: still one test", "running true" in et(), et()); shots("testing", ("startup", "recordsettings"))
    et("cancel"); time.sleep(1)
    check("cancelled: stopped, no result", "running false" in et() and "result none" in et(), et())
    et("start"); s = wait_end(); time.sleep(.5)
    check("finished with a result", "result HD" in et(), "%.0f s, %s" % (s, et())); shots("result")
    rep = et("report"); open(OUT + "/report.txt", "w").write(rep)
    host, user = os.uname().nodename.split(".")[0], os.environ.get("USER", "?")
    check("copied text has no name, user or path", host.lower() not in rep.lower() and user.lower() not in rep.lower() and "/Users" not in rep)
    for what, go, stop in (("recording", "StartRecording", "StopRecording"), ("MultiCorder", "StartMultiCorder", "StopMultiCorder"), ("Replay", "ReplayStartRecording", "ReplayStopRecording")):
        et("start"); time.sleep(4); a = time.time(); r = api(go); a = time.time() - a; time.sleep(1)
        check("%s during the test: test stopped" % what, "running false" in et(), "%.2f s, %s, %s" % (a, str(r[1])[:60], et()[-60:]))
        if what == "recording":
            et("start"); time.sleep(.5); check("not started while recording", "running false" in et(), et()[-90:]); shots("busy", ("startup",))
        api(stop); time.sleep(3)
    et("old"); time.sleep(.5)
    check("macOS changed: asked for again", "outdated true" in et() and "result none" in et(), et()); shots("old", ("startup", "features", "recordsettings"))
    et("clear"); et("start"); time.sleep(4); a = time.time()
finally:
    tlib.quit_app()
check("quit during the test", time.time() - a < 12, "%.1f s" % (time.time() - a))
print("FAIL encoder test UI: " + ", ".join(bad) if bad else "PASS encoder test UI", flush=True)
