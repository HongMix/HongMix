#!/usr/bin/env python3
"""3.0.2 Encoding Test popup and the Mac's line in the check window, hidden: every state as an offscreen picture (KO, EN), its numbers
for the combinations that are run for real. qc302_encpopup.py <picture folder> <clip1> <clip2>"""
import json, os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, C1, C2 = sys.argv[1:4]; sys.argv = ["x", "lib"]
import tlib
from tlib import api
import qc302_simple_delay as q
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_HIDDEN") == "1"
os.makedirs(OUT, exist_ok=True); bad = []
def check(w, ok, n=""):
    print(("PASS " if ok else "FAIL ") + w + " — " + str(n), flush=True)
    if not ok: bad.append(w)
def et(v=""): return str(api("TestEncoderTest", value=v)[1])
def lang(l): api("SnapshotView", value="lang-%s,%s/x.png" % (l, OUT)); time.sleep(.6)
def shot(name, view="encodingtest"):
    for l in ("ko", "en"):
        lang(l); p = "%s/%s-%s.png" % (OUT, name, l); r = api("SnapshotView", value="%s,%s" % (view, p)); t = time.time()
        while not os.path.exists(p) and time.time() - t < 8: time.sleep(.1)
        time.sleep(.4)
        if not os.path.exists(p): check("picture " + name, False, r[1])
D = os.path.join(tlib.T, "encpopup-" + time.strftime("%H%M%S")); os.makedirs(D)
q.setlang(); q.project(D, [C1, C2], 2, [False, False], [5, 5], D + "/replay", max_gb=6)
F = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(F)); p["formatID"] = "1080p5994"; json.dump(p, open(F, "w"))
PLANS = [  # what it is for, plan, as measured with the tool on this Mac (%), None = only shown
    ("송출1 녹화1 리플레이4", "1,1,0,4,h264,h264,hevc,hevc,hd,59.94", 72), ("송출1 녹화1 카메라2 리플레이4", "1,1,2,4,h264,h264,hevc,hevc,hd,59.94", 92),
    ("송출2 녹화1 리플레이4", "2,1,0,4,h264,h264,hevc,hevc,hd,59.94", 105), ("송출4 녹화1", "4,1,0,0,h264,h264,hevc,hevc,hd,59.94", 99.6),
    ("송출3 녹화1", "3,1,0,0,h264,h264,hevc,hevc,hd,59.94", 66), ("송출1 녹화1 카메라2 리플레이2", "1,1,2,2,h264,h264,hevc,hevc,hd,59.94", 73),
    ("리플레이 LT", "1,1,2,4,h264,h264,hevc,prores_lt,hd,59.94", 54), ("4K 녹화", "1,1,0,4,h264,hevc,hevc,hevc,4k,59.94", 93),
    ("아무것도 안 고름", "0,0,0,0,h264,h264,hevc,hevc,hd,59.94", 0)]
assert tlib.launch()
try:
    time.sleep(4); check("project at 59.94", tlib.rate() == "1080p59.94", tlib.rate())
    et("clear"); time.sleep(.5); shot("인코딩테스트-처음"); shot("시작전점검-좁게-처음", "startup-narrow")
    et("start"); time.sleep(6); check("running", "running true" in et(), et()); shot("인코딩테스트-재는중")
    t = time.time()
    while "running true" in et() and time.time() - t < 80: time.sleep(1)
    check("finished", "result HD" in et(), et())
    rows = ["| 조합 | 팝업 예상 | 전에 잰 값으로 낸 예상 | 팝업 글 | 안내 |", "|---|---|---|---|---|"]
    for name, plan, want in PLANS:
        lang("ko"); a = et("plan=" + plan); w = a.split(" | ")
        pc = float(w[0].split()[1]) * 100
        check("예상 " + name, abs(pc - want) <= 5, a)
        rows.append("| %s | %s | %s %% | %s | %s |" % (name, w[0].split()[0], want, w[1], w[2] if len(w) > 2 else ""))
    open(OUT + "/인코딩테스트-예상표.md", "w").write("\n".join(rows) + "\n")
    for name, plan, _ in (PLANS[0], PLANS[1], PLANS[2], PLANS[6], PLANS[7], PLANS[8]):
        et("plan=" + plan); shot("인코딩테스트-" + name.replace(" ", "-"))
    shot("시작전점검-좁게", "startup-narrow"); shot("시작전점검-넓게", "startup-wide"); shot("녹화설정-인코딩테스트", "recordsettings")
    et("old"); time.sleep(.5); shot("인코딩테스트-macOS바뀜")
    check("app alive", tlib.pid(), tlib.pid())
finally:
    tlib.quit_app()
print("FAIL popup: " + ", ".join(bad) if bad else "PASS popup", flush=True)
