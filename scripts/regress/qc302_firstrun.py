#!/usr/bin/env python3
"""3.0.2 #19, hidden: the Encoding Test by itself at launch, in a throwaway home. Every case is made with the kept result and the counters.
qc302_firstrun.py <picture folder> <clip1> <clip2>"""
import json, os, plistlib, re, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, C1, C2 = sys.argv[1:4]; sys.argv = ["x", "lib"]; os.environ["QC_FIRSTRUN"] = "1"
import tlib
from tlib import api
import qc302_simple_delay as q
B = tlib.BUNDLE
assert B.endswith(".qc") and os.environ.get("HONGMIX_HIDDEN") == "1"
os.makedirs(OUT, exist_ok=True); bad = []
def check(w, ok, n=""):
    print(("PASS " if ok else "FAIL ") + w + " — " + str(n), flush=True)
    if not ok: bad.append(w)
def fr(v=""): return str(api("TestFirstRun", value=v)[1])
def et(v=""): return str(api("TestEncoderTest", value=v)[1])
def shot(name, view):
    for l in ("ko", "en"):
        api("SnapshotView", value="lang-%s,%s/x.png" % (l, OUT)); time.sleep(.6); p = "%s/%s-%s.png" % (OUT, name, l); r = api("SnapshotView", value=view + "," + p); t = time.time()
        while not os.path.exists(p) and time.time() - t < 8: time.sleep(.1)
        if not os.path.exists(p): check("picture " + name, False, r[1])
def prefs(): return plistlib.loads(subprocess.run(["defaults", "export", B, "-"], capture_output=True).stdout)
def put(k, v): subprocess.run(["defaults", "write", B, k] + v, check=True)
def drop(k): subprocess.run(["defaults", "delete", B, k], capture_output=True)
def kept(**ch):
    d = json.loads(json.dumps(GOOD)); sp = ch.pop("speeds", {}); d.update(ch); d["speeds"].update(sp); put("encoderTest", ["-data", json.dumps(d).encode().hex()])
D = os.path.join(tlib.T, "firstrun-" + time.strftime("%H%M%S")); os.makedirs(D)
q.setlang(); q.project(D, [C1, C2], 2, [False, False], [5, 5], D + "/replay", max_gb=6, program_replay=False)
F = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(F)); p["formatID"] = "1080p5994"; p["outputs"] = p["outputs"][:1] + [{"kind": "stream", "name": "Stream", "proto": "rtmp", "platformID": "", "rtmpServer": "rtmp://127.0.0.1:19519/live", "streamKey": "t", "videoKbps": 6000, "outHeight": 1080}]; P0 = json.dumps(p)
def receiver(f): return subprocess.Popen([q.FF, "-v", "quiet", "-y", "-listen", "1", "-i", "rtmp://127.0.0.1:19519/live/t", "-c", "copy", "-copyts", "-f", "flv", f], stdin=subprocess.DEVNULL)
def quit():
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
def start():
    quit(); open(F, "w").write(P0); assert tlib.launch()
def until(f, s):
    t = time.time()
    while time.time() - t < s:
        r = fr()
        if f(r): return r
        time.sleep(.3)
    return fr()
def log(word): L = open(os.path.join(q.FAKE, "Library/Logs/HongMix/hongmix.log"), errors="replace").read().split("\n"); return [l for l in L if word in l][-1:]
PARTS = [x for x in os.environ.get("QC_PARTS", "").split(",") if x]; on = lambda k: not PARTS or k in PARTS
KEYS = ("encoderTest", "encoderTestFailed", "encoderTestAgain")
def measuring(): return until(lambda r: "phase measuring" in r, 25)
def relaunch(env=""): os.environ["HONGMIX_LAUNCH_ENV"] = env; start()
try:
    for k in KEYS: drop(k)
    if on("1"):
        # 1 new Mac: welcome, measuring (not to be closed), then the check
        start(); check("project at 59.94", tlib.rate().replace(" ", "") == "1080p59.94", tlib.rate())
        r = until(lambda r: "phase welcome" in r or "phase measuring" in r, 15); check("1 no result: the check opens by itself and can't be closed", "phase -" not in r and "window fixed" in r, r); t = time.time()
        r = measuring(); check("1 then measures", "running true" in r and "byItself true" in r and "window fixed" in r, r)
        shot("처음켤때-측정", "startup-narrow"); shot("처음켤때-측정-넓게", "startup-wide")
        r = until(lambda r: "phase -" in r, 100); check("1 then the check, with a result", "has true" in r and "window closable" in r, "%s | %.0f s after it opened" % (r, time.time() - t)); shot("처음켤때-점검표", "startup-narrow"); shot("처음켤때-점검표-넓게", "startup-wide")
        fr("phase=welcome"); shot("처음켤때-환영", "startup-narrow"); shot("처음켤때-환영-넓게", "startup-wide"); fr("phase=-"); fr("close"); time.sleep(1); r = fr(); check("1 closes", "window none" in r, r)
        GOOD = json.loads(prefs()["encoderTest"]); check("1 kept with Mac, chip and method", bool(GOOD.get("chip")) and GOOD.get("method") == 1, {k: GOOD.get(k) for k in ("model", "chip", "system", "method", "app")})
    if on("1b"):
        # 1b behind the welcome, or only after it: the same result?
        res = {"behind": [], "after": []}
        for n in range(3):
            for how, env in (("after", "HONGMIX_QC_FIRSTRUN=nowindow:90:wait"), ("behind", "")):
                os.environ["HONGMIX_LAUNCH_ENV"] = env; quit(); drop("encoderTest"); start(); until(lambda r: "phase -" not in r, 15); r = until(lambda r: "phase -" in r, 100); g = prefs().get("encoderTest"); g = json.loads(g)["speeds"] if g else {}
                res[how].append((et().split("outdated")[0].split("result ")[-1].strip(), g.get("engines"), g.get("byPixels"), {k: round(v["engine"]) for k, v in g.get("kinds", {}).items()})); print("  1b", how, n + 1, res[how][-1], flush=True)
        os.environ["HONGMIX_LAUNCH_ENV"] = ""; same = lambda w: sorted({x[0] for x in res[w]}); check("1b measured behind the welcome: the same counts", same("behind") == same("after") and len(same("after")) == 1 and all(x[3] for w in res.values() for x in w), "behind %s after %s" % (same("behind"), same("after")))
    if on("1c"):
        # 1c "I need to go live now"
        quit(); drop("encoderTest"); start(); measuring(); fr("skip"); time.sleep(.6); r = fr(); check("1c go live now: stops, the window is gone, nothing kept", "phase -" in r and "running false" in r and "window none" in r and "has false" in r and "failed 0" in r, r)
        start(); r = until(lambda r: "phase -" not in r, 15); check("1c next launch: again", "phase -" not in r, r); et("cancel"); time.sleep(1)
    if on("2"):
        # 2 result there (also after an app update): nothing
        for name, ch in (("next launch", {}), ("after an app update", {"app": "3.0.1"})):
            quit(); kept(**ch); start(); time.sleep(9); r = fr(); check("2 %s: nothing by itself" % name, "phase -" in r and "running false" in r and "plan nothing" in r, r)
    if on("3"):
        # 3 result of another Mac: like a first launch
        for name, ch in (("model", {"model": "Mac0,0"}), ("chip", {"chip": "Apple M9"})):
            quit(); kept(**ch); start(); r = measuring(); check("3 another %s: measured again" % name, "phase measuring" in r, r); et("cancel"); time.sleep(1); r = fr(); check("3 cancelled: the check", "phase -" in r and "window closable" in r, r)
    if on("4"):
        # 4 macOS, battery, heat, an older way of measuring: stays in use, again when nothing goes on (needs nobody at the Mac for 5 s)
        for name, ch in (("macOS", {"system": "Version 26.0"}), ("battery", {"speeds": {"battery": True}}), ("hot", {"speeds": {"hot": True}}), ("older method", {"method": 0})):
            quit(); drop("encoderTestAgain"); kept(**ch); start(); r0 = fr(); check("4 %s: old result still used, no welcome" % name, "has true" in r0 and "phase -" in r0, r0); old = str(int(GOOD["date"] + 978307200))
            if name == "macOS": shot("macOS바뀜-점검표", "startup-narrow")
            r = until(lambda r: "running true" in r, 60); check("4 %s: again by itself when idle" % name, "running true" in r and "phase -" in r, r + (" (somebody may be at the Mac)" if "running true" not in r else ""))
            r = until(lambda r: "running false" in r and "date " + old not in r, 70); check("4 %s: new result, not again" % name, "date " + old not in r and "again false" in r, r)
    if on("5"):
        # 5 stuck (pretended: given up after 5 s instead of 90): never shut in; twice is enough
        drop("encoderTest"); drop("encoderTestFailed")
        for n in (1, 2):
            os.environ["HONGMIX_LAUNCH_ENV"] = "HONGMIX_QC_FIRSTRUN=nowindow:5"; quit(); drop("encoderTest"); start(); measuring(); r = until(lambda r: "phase -" in r, 15)
            check("5 no answer, time %d: lets go by itself" % n, "phase -" in r and "window closable" in r and "failed %d" % n in r, r)
        os.environ["HONGMIX_LAUNCH_ENV"] = ""; start(); time.sleep(9); r = fr(); check("5 after two: no more by itself", "phase -" in r and "plan nothing" in r, r); et("start"); time.sleep(1); check("5 by hand it still runs", "running true" in et(), et()); et("cancel"); time.sleep(1)
    if on("6"):
        # 6 quitting while it measures
        quit(); drop("encoderTest"); drop("encoderTestFailed"); start(); measuring(); t = time.time(); tlib.quit_app(); check("6 quits while measuring", not tlib.pid() and time.time() - t < 12, "%.1f s" % (time.time() - t))
    if on("7"):
        # 7 something starts while it measures: gives way, no picture lost
        for n, what in enumerate(("Recording", "Streaming", "Recording", "Streaming", "Recording", "Streaming")):
            quit(); drop("encoderTest"); drop("encoderTestFailed"); recv = None
            if what == "Streaming": f = os.path.join(D, "STREAM-%d.flv" % n); recv = receiver(f)
            start()
            for c in ("Code1", "Code2"): api("LoopOn", input=c); api("AutoPauseOff", input=c); api("Play", input=c)
            measuring(); time.sleep(2 + 4 * n); t = time.time(); api("Start" + what); took = (time.time() - t) * 1000; r = fr()
            check("7.%d %s starts: measuring stops, the check shows" % (n + 1, what), "phase -" in r and "running false" in r and "has false" in r and "window closable" in r, "%s | answered in %.0f ms | %s" % (r, took, log("waited")))
            time.sleep(20); api("Stop" + what); time.sleep(3)
            if recv: recv.terminate(); recv.wait()
    if on("8"):
        # 8 something runs before the welcome is over: nothing is measured
        quit(); drop("encoderTest"); start(); api("StartRecording"); time.sleep(9); r = fr(); check("8 recording from the start: not measured", "phase -" in r and "running false" in r, "%s | %s" % (r, log("at launch"))); api("StopRecording"); time.sleep(2)
    if on("9"):
        # 9 the same Mac measured 5 times, the app up and idle: how far apart do the speeds come out?
        quit(); drop("encoderTestFailed"); start(); tab = []; et("cancel"); time.sleep(60)
        for n in range(5):
            et("start"); time.sleep(3); t = time.time()
            while "running true" in et() and time.time() - t < 100: time.sleep(1)
            g = json.loads(prefs()["encoderTest"])["speeds"]; tab.append({k: round(v["engine"], 1) for k, v in g["kinds"].items()}); print("  9 run", n + 1, et().split("result ")[-1][:70], tab[-1], "by pixels", g.get("byPixels"), flush=True); time.sleep(5)
        print("  9 apart", {k: "%.1f-%.1f (%.1f %%)" % (min(x[k] for x in tab), max(x[k] for x in tab), (max(x[k] for x in tab) / min(x[k] for x in tab) - 1) * 100) for k in tab[0]}, flush=True)
finally:
    quit()
import qc302_lag as lag
R = 60000 / 1001
for n, f in enumerate(sorted((os.path.join(a, x) for a, _, c in os.walk(D) for x in c if x.endswith((".mov", ".mp4", ".flv")) and "/replay" not in a and "SRC" not in a), key=os.path.getmtime)):
    v = json.loads(subprocess.run([q.FP, "-v", "error", "-select_streams", "v", "-show_streams", "-of", "json", f], capture_output=True, text=True).stdout)["streams"][0]
    G = [c for _, c in lag.grid(lag.decode(f), R)]; lost = sum(c == lag.LOST for c in G); odd = 0
    for x, y in zip(G, G[1:]):
        if isinstance(x, int) and isinstance(y, int) and lag.LOST not in (x, y) and y - x != 1 and y - x > -100: odd += 1        # the clip starting over is no fault
    known = sum(isinstance(c, int) and c != lag.LOST for c in G)
    check("file %d: no picture lost" % (n + 1), lost == 0 and odd == 0 and known > 900, "%s %sx%s %s %s: pictures %d read %d lost %d repeated or skipped %d" % (v["codec_name"], v["width"], v["height"], v["r_frame_rate"], os.path.basename(f), len(G), known, lost, odd))
print("FAIL firstrun: " + ", ".join(bad) if bad else "PASS firstrun", flush=True)
