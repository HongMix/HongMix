#!/usr/bin/env python3
"""3.0.2, hidden: (1) Clip TAKE with every mix of Replay and Delay decks; a Delay deck's picture must not change.
(2) The space Replay keeps free: values, old projects, short disks, pictures (KO, EN).
qc302_take_keep.py take|keep <picture folder> <code clip 1> <code clip 2>"""
import json, os, re, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
WHAT, OUT, C1, C2 = sys.argv[1:5]
sys.argv = ["x", "lib"]
import tlib
from tlib import api
import qc302_simple_delay as q
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_HIDDEN") == "1"
os.makedirs(OUT, exist_ok=True)
bad = []
def check(what, ok, note=""):
    print(("PASS " if ok else "FAIL ") + what + (" " + str(note) if note != "" else ""), flush=True)
    if not ok: bad.append(what)
def shot(name, view):
    for lang in ("ko", "en"):
        api("SnapshotView", value="lang-%s,%s/x.png" % (lang, OUT)); time.sleep(.6)
        p = "%s/%s-%s.png" % (OUT, name, lang)
        if os.path.exists(p): os.remove(p)
        r = api("SnapshotView", value="%s,%s" % (view, p)); t = time.time()
        while not os.path.exists(p) and time.time() - t < 8: time.sleep(.1)      # drawn a moment later
        time.sleep(.4)
        if not os.path.exists(p): check("picture " + name + " " + lang, False, str(r[1])[:160])
PF = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix")
D = os.path.join(tlib.T, "takekeep-" + WHAT); os.makedirs(D, exist_ok=True)
def program():
    x = tlib.state(); n = re.search(r"<active>(\d+)</active>", x)
    m = re.search(r'<input [^>]*number="%s"[^>]*title="([^"]*)"' % n[1], x) if n else None
    return m[1] if m else (n[1] if n else "?")
def edit(f):
    p = json.load(open(PF)); f(p); json.dump(p, open(PF, "w"))
def start():
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    assert tlib.launch(), "launch"
    time.sleep(4)
    for n in ("Code1", "Code2"): api("LoopOn", input=n); api("AutoPauseOff", input=n); api("Play", input=n)
    time.sleep(1)

def take():
    q.setlang(); table = []
    for name, modes, pgm, want in (("RR", [False, False], 0, "Replay A"), ("RD", [False, True], 3, "Replay A"),
                                   ("DR", [True, False], 2, "Replay B"), ("DD", [True, True], 2, None)):
        d = os.path.join(D, name + time.strftime("-%H%M%S")); os.makedirs(d)
        q.project(d, [C1, C2], 2, modes, [5, 7], os.path.join(d, "replay"), max_gb=3)
        def more(p):
            p["programIndex"] = pgm
            src = next(o for o in p["outputs"] if o["name"] == "REC-SRC")
            for k, ch in ((4, "REC-A"), (5, "REC-B")):
                o = dict(src, name=ch, recordFolder=os.path.join(d, ch), source={"input": {"_0": q.U[k]}})
                os.makedirs(o["recordFolder"]); p["outputs"].append(o)
        edit(more); start()
        api("ReplayStartRecording"); time.sleep(10)
        api("StartRecording"); t0 = time.time(); time.sleep(9)
        r = api("ReplaySelectChannelA"); r = api("ReplayMarkInOut", value="3"); time.sleep(.3)
        before, home = q.dstate(), program()
        def press(how):
            r = api("ReplayPlayLastEventToOutput") if how == "TAKE" else api("ReplayPlayLastEvent")
            return str(r[1])
        t1 = time.time() - t0; answer = press("TAKE"); seen = []
        while time.time() - t0 < t1 + 6: seen.append(program()); time.sleep(.2)
        mid, after = seen[2], seen[-1]
        mids = q.dstate()
        api("ReplaySelectChannelB" if modes == [False, True] else "ReplaySelectChannelA")      # the delay deck is selected: "last clip" goes to the other one
        if modes != [True, True]:
            press("LAST"); time.sleep(.7); l = q.dstate()
            # a Replay deck that plays a clip is behind live; a Delay deck stays a Delay
            check(name + " last clip with the Delay deck selected: the Delay stays", all(l[c]["mode"] == before[c]["mode"] for c in "AB"), l)
        time.sleep(4); done = q.dstate(); end = time.time() - t0
        api("StopRecording"); time.sleep(2.5)
        if name == "DD":
            check("DD TAKE refused, Program stays", set(seen) == {home} and re.search("Both channels|두 채널", answer) is not None, "%s; %s" % (home, answer[:140]))
            shot("클립TAKE-둘다딜레이-안내", "replaytake")
        else:
            check(name + " TAKE goes to " + want, mid == want and after == home, "%s → %s → %s" % (home, mid, after))
            shot("클립TAKE-" + name, "replaydecks")
        pics = []
        for c, on, sec in (("A", modes[0], 5), ("B", modes[1], 7)):
            if not on: continue
            same = before[c]["delay"] == mids[c]["delay"] == done[c]["delay"]
            f, s = q.newest(d, "REC-" + c), q.newest(d, "REC-SRC")
            a, b = q.decode(f), q.decode(s)
            x = q.lag.analyse(q.lag.grid(a, q.FPS), q.lag.grid(b, q.FPS), int((sec + 1) * q.FPS), int((end - 1) * q.FPS), sec * q.FPS)
            # two files, each from its own first picture: base_lag is their start; what counts is that it never changes, also at the TAKE
            ok = same and x.get("base_lag") is not None and abs(x["base_lag"]) <= 8 and list(x["hist"]) == [0] and x["unmatched"] == 0 and x["added_repeats"] == 0 and x["added_skips"] == 0
            check("%s Delay on %s untouched (TAKE at %.1f s)" % (name, c, t1), ok, "delay %s / %s / %s s; every picture %s" % (before[c]["delay"], mids[c]["delay"], done[c]["delay"], x))
            pics.append("%s %s s, %s장 확인, 바뀜 %s" % (c, done[c]["delay"], x.get("frames"), "없음" if ok else "있음"))
        table.append((name, " / ".join("딜레이" if m else "리플레이" for m in modes), home, mid if want else "안 나감(안내)", after, "; ".join(pics) or "—"))
        tlib.quit_app(); time.sleep(2)
    with open(OUT + "/클립TAKE-결과.md", "w") as f:
        f.write("| 조합 | A / B | 누르기 전 PGM | 클립이 나간 채널 | 끝난 뒤 PGM | 딜레이 채널(시간, 화면) |\n|---|---|---|---|---|---|\n")
        for t in table: f.write("| " + " | ".join(map(str, t)) + " |\n")

def size(): return dict(re.findall(r"(\w+)=(\S+)", str(api("TestReplayTrace", value="size")[1])))
def free(gb): api("TestReplayTrace", value="freegb=%s" % gb); time.sleep(3.5); size(); time.sleep(1.5)        # measured when asked, at most every 3 s
def saved(): return json.load(open(PF))["replay"].get("keepGB")
def keep():
    q.setlang(); d = os.path.join(D, time.strftime("k-%H%M%S")); os.makedirs(d)
    q.project(d, [C1, C2], 2, [False, False], [5, 5], os.path.join(d, "replay"))
    def more(p):
        p["formatID"] = "1080p5994"; p["replay"].pop("keepGB", None)
        p["replay"]["cameraIDs"] = [q.U[0], q.U[1], q.U[0], q.U[1]]
        p["outputs"] = p["outputs"][:1]; p["outputs"][0].update(videoCodec="hevc", videoKbps=20000)
    edit(more); start(); free(120)
    s = size(); check("a project without the value: 30 GB", s["keep"] == "30000000000", s)
    shot("디스크여유-30GB", "replaykeep"); shot("디스크여유-30GB-설정창", "replaysettings-tall"); shot("디스크여유-고르기", "replaykeepmenu")
    api("TestReplayTrace", value="keepgb=5"); time.sleep(1); shot("디스크여유-5GB", "replaykeep")
    api("TestReplayTrace", value="keepgb=30"); free(22); s = size()
    check("22 GB free: 5 GB kept", s["keep"] == "5000000000", s); shot("디스크여유-공간부족", "replaykeep"); shot("디스크여유-공간부족-설정창", "replaysettings-tall")
    free(120)
    for gb in (5, 10, 20, 50, 100, 30):
        api("TestReplayTrace", value="keepgb=%d" % gb); time.sleep(.5); s = size(); tlib.quit_app(); time.sleep(2)
        v = saved(); start(); free(120); t = size()
        check("%d GB: kept, saved, opened again" % gb, s["keep"] == t["keep"] == str(gb * 10**9) and v == gb, "%s / %s / %s" % (s["keep"], v, t["keep"]))
    # start short: decided once, stays 5 GB even when room comes back; a full start keeps 30 although it gets short
    free(22); api("ReplayStartRecording"); time.sleep(3); s = size(); free(120); t = size()
    check("started with 22 GB: 5 GB for this recording", s["short"] == t["short"] == "true" and t["keep"] == "5000000000", "%s → %s" % (s, t))
    api("ReplayStopRecording"); time.sleep(2); api("ReplayStartRecording"); time.sleep(3); s = size(); free(29); t = size(); time.sleep(9); u = size()
    check("started with 120 GB, 29 left: still 30 GB, the buffer stops growing", u["keep"] == "30000000000" and int(u["used"]) - int(u["limit"]) < 3e8 and int(u["limit"]) <= int(t["used"]) + 4e8 or int(u["limit"]) == 10**9, "%s → %s → %s" % (s, t, u))
    check("app alive", tlib.alive()); api("ReplayStopRecording"); time.sleep(1); tlib.quit_app()

try: {"take": take, "keep": keep}[WHAT]()
finally:
    if tlib.pid(): tlib.quit_app()
print("FAIL %s: %s" % (WHAT, ", ".join(bad)) if bad else "PASS " + WHAT, flush=True)
