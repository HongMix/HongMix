#!/usr/bin/env python3
"""3.0.2 #18, hidden: limits at 85/100 %, sharing out only where the Encoder Test confirms it, ProRes without hardware, Replay's size
before and after it was measured. KO and EN pictures. qc302_fixnum.py <picture folder> <clip1> <clip2>"""
import json, os, plistlib, re, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, C1, C2 = sys.argv[1:4]; sys.argv = ["x", "lib"]
import tlib
from tlib import api
import qc302_simple_delay as q
B = tlib.BUNDLE
assert B.endswith(".qc") and os.environ.get("HONGMIX_HIDDEN") == "1"
os.makedirs(OUT, exist_ok=True); bad = []
def check(w, ok, n=""):
    print(("PASS " if ok else "FAIL ") + w + " — " + str(n), flush=True)
    if not ok: bad.append(w)
def et(v): return str(api("TestEncoderTest", value=v)[1])
def lang(l): api("SnapshotView", value="lang-%s,%s/x.png" % (l, OUT)); time.sleep(.6)
def shot(name, view):
    for l in ("ko", "en"):
        lang(l); p = "%s/%s-%s.png" % (OUT, name, l); r = api("SnapshotView", value="%s,%s" % (view, p)); t = time.time()
        while not os.path.exists(p) and time.time() - t < 8: time.sleep(.1)
        time.sleep(.4)
        if not os.path.exists(p): check("picture " + name, False, r[1])
def pref(): return plistlib.loads(subprocess.run(["defaults", "export", B, "-"], capture_output=True).stdout).get("encoderTest")
def setpref(d): subprocess.run(["defaults", "write", B, "encoderTest", "-data", json.dumps(d).encode().hex()], check=True)
def logtail(): return open(os.path.join(q.FAKE, "Library/Logs/HongMix/hongmix.log"), errors="replace").read()[-6000:] if os.path.exists(os.path.join(q.FAKE, "Library/Logs/HongMix/hongmix.log")) else ""
D = os.path.join(tlib.T, "fixnum-" + time.strftime("%H%M%S")); os.makedirs(D + "/MC")
q.setlang(); q.project(D, [C1, C2], 2, [False, False], [5, 5], D + "/replay", max_gb=6)
F = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(F))
p["formatID"] = "1080p5994"; p["outputs"] = p["outputs"][:1]
p["multiCorder"] = {"folder": D + "/MC", "videoCodec": "prores", "container": "mov", "videoKbps": 20000}; p["inputs"][0]["multiCorder"] = True
json.dump(p, open(F, "w")); P0 = json.dumps(p)
def start(env=""):
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    open(F, "w").write(P0); os.environ["HONGMIX_LAUNCH_ENV"] = env
    assert tlib.launch(); time.sleep(4); r = tlib.rate(); assert r == "1080p59.94", "project runs at " + r
    for n in ("Code1", "Code2"): api("LoopOn", input=n); api("AutoPauseOff", input=n); api("Play", input=n)
try:
    start(); et("clear"); time.sleep(.5)
    e = et("engines"); check("2 not tested: the app shares out, without relying on which engine", "places 1" in e and "byPixels -" in e, e)
    et("start"); time.sleep(2); t = time.time()
    while "running true" in et("") and time.time() - t < 80: time.sleep(1)
    e = et("engines"); good = pref(); check("2 tested: confirmed and on", "chip 2 found 2 byPixels true places 1" in e, e)
    open(OUT + "/인코딩테스트-결과글.txt", "w").write(et("report")); good = json.loads(good)
    # 1
    for l in ("ko", "en"):
        lang(l)
        for pc, col, ko, en in ((84, "green", "안정", "stable range"), (85, "green", "안정", "stable range"), (85.2, "orange", "여유", "little room"), (86, "orange", "여유", "little room"), (99.6, "orange", "여유", "little room"), (100, "orange", "여유", "little room"), (100.2, "red", "빠집", "Loses"), (101, "red", "빠집", "Loses")):
            r = et("says=%s" % (pc / 100)); check("1 %s%% %s" % (pc, l), (col in r or col == "green" and "blue" in r) and (ko if l == "ko" else en) in r, r)
    m = re.search(r"<encodeLoad ([^>]*)/>", tlib.state()); a = dict(re.findall(r'(\w+)="([^"]*)"', m[1])); base = float(re.sub("[^0-9.]", "", a["settings"])); print("project", tlib.rate(), "settings load", a)
    for pc in (84, 86, 100, 101): api("TestEncodeLoad", value=str((pc - .4) / base * 100)); time.sleep(.3); shot("사용량-%d" % pc, "recordsettings")
    api("TestEncodeLoad", value="100")
    # 2, made-up results: this Mac has two engines, the others are pretended
    for what, ch, env, want in (("found 1, chip 2", {"engines": 1}, "", 1), ("found 4, chip 2", {"engines": 4}, "", 1), ("rule not confirmed (false)", {"byPixels": False}, "", 0),
                                ("chip 1, found 2", {}, "HONGMIX_QC_ENGINES=1", 0), ("chip 4, found 4", {"engines": 4}, "HONGMIX_QC_ENGINES=4", 0), ("as tested", {}, "", 1)):
        tlib.quit_app(); time.sleep(2); d = json.loads(json.dumps(good)); d["speeds"].update(ch); setpref(d); start(env)
        e = et("engines"); line = [l for l in logtail().split("\n") if "Video engines:" in l][-1:]
        check("2 %s: %s" % (what, "on" if want else "off"), "places %d" % want in e and (want or bool(line)), "%s | log: %s" % (e, line))
    # 3
    e = et("engines"); check("3 with ProRes hardware: no note", "proResOnCPU false" in e, e); shot("ProRes-하드웨어있음", "multicordersettings")
    start("HONGMIX_QC_NOPRORES=1"); e = et("engines"); check("3 pretended without: note", "proResOnCPU true" in e, e); shot("ProRes-하드웨어없음(속임)", "multicordersettings")
    # 5
    start(); e = et("engines"); s0 = str(api("TestReplayTrace", value="size")[1]); check("5 before: depends on the picture", "sizeIsGuess true" in e and "measured=0" in s0, s0[:160]); shot("리플레이크기-시작전", "replaysettings-tall")
    api("ReplayStartRecording"); time.sleep(85); e = et("engines"); s1 = str(api("TestReplayTrace", value="size")[1])
    used = int(re.search(r"used=(\d+)", s1)[1]); real = used / 84 * 3600; said = int(re.search(r"perHour=(\d+)", s1)[1])
    check("5 after a minute: measured, within 10 % of the disk", "sizeIsGuess false" in e and abs(said / real - 1) < .1, "before %s → after %s; files %.1f GB/h" % (re.search(r"perHour=(\d+)", s0)[1], said, real / 1e9)); shot("리플레이크기-시작후", "replaysettings-tall")
    api("ReplayStopRecording")
finally:
    if tlib.pid(): tlib.quit_app()
print("FAIL fixnum: " + ", ".join(bad) if bad else "PASS fixnum", flush=True)
