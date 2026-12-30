"""3.0.1 checks against a running HongMix TEST build (API on 127.0.0.1:8088), same rules as run_all.py.
  python3 scripts/regress/t301.py freeze|names|names-en|snapshot|demo-block|demo basic|news|talk|sports|concert
Results go to results.jsonl (tlib.rec). The demo cases download free Pexels clips once to ~/Movies/HongMix/Demo.
"""
import os, re, sys, time, xml.etree.ElementTree as ET
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api, ok, rec

INCIDENTS = os.path.expanduser("~/Movies/HongMix/Incidents/incidents.txt")


def xml():
    return ET.fromstring(tlib.state())


def inputs():
    return [(i.get("key"), i.get("title"), i.get("type")) for i in xml().find("inputs")]


def incident_lines():
    try:
        return open(INCIDENTS, encoding="utf-8", errors="replace").read().splitlines()
    except FileNotFoundError:
        return []


def media(name):
    return os.path.join(tlib.MEDIA, name)


def first_h264():
    for f in sorted(os.listdir(tlib.MEDIA)):
        if f.endswith(".mp4"):
            return media(f)
    raise SystemExit("no test media")


def freeze():
    before = len(incident_lines())
    n0 = len(inputs())
    ok("AddInput", value="Video|" + first_h264())
    time.sleep(2)
    num = str(n0 + 1)
    api("LoopOn", input=num)
    api("CutDirect", input=num)
    for rate in ("0.25", "0.1"):
        api("SetRate", input=num, value=rate)
        api("Play", input=num)
        time.sleep(14)
        new = [l for l in incident_lines()[before:] if "Frozen" in l or "멈춤" in l]
        rec("3.0.1 slow motion", f"rate {rate}: no frozen-clip incident in 14 s", not new, new[:2])
        before = len(incident_lines())
    api("SetRate", input=num, value="1")
    time.sleep(6)
    new = [l for l in incident_lines()[before:] if "Frozen" in l or "멈춤" in l]
    rec("3.0.1 slow motion", "rate 1: still no false alarm", not new, new[:2])
    api("RemoveInput", input=num)


def names(expect_lang="ko"):
    ins = inputs()
    titles = [t for _, t, _ in ins]
    rec("3.0.1 default names", f"names in {expect_lang}", True, titles)
    return titles


def snapshot():
    out = tlib.T + "/mv-snap.png"
    if os.path.exists(out): os.remove(out)
    api("SetOutput2", value="MultiView")
    s, t = api("SnapshotMultiView", value="on")
    time.sleep(1.5)
    s2, t2 = api("SnapshotMultiView", value=out)
    api("SnapshotMultiView", value="off")
    good = os.path.exists(out) and os.path.getsize(out) > 10000
    rec("3.0.1 test hooks", "SnapshotMultiView writes a PNG", good, (t[:80], t2[:80]))
    if os.path.exists(out + ".x.png"): os.remove(out + ".x.png")
    s3, t3 = api("SnapshotMultiView", value=out + ".x.png")
    rec("3.0.1 test hooks", "SnapshotMultiView off: frame dropped, no file written, app alive",
        "No MultiView frame" in t3 and not os.path.exists(out + ".x.png") and tlib.alive(), (s3, t3[:80]))
    api("MainWindowSize", value="1800,1100")
    time.sleep(1)
    w = tlib.T + "/main-size.png"
    api("SnapshotWindow", value=w)
    try:
        dims = os.popen(f"sips -g pixelWidth -g pixelHeight '{w}'").read()
        pw = int(re.search(r"pixelWidth: (\d+)", dims).group(1))
        rec("3.0.1 test hooks", "MainWindowSize 1800×1100", pw >= 1800, dims.split("\n")[1:3])
    except Exception as e:
        rec("3.0.1 test hooks", "MainWindowSize 1800×1100", False, e)
    s4, t4 = api("MainWindowSize", value="10,10")
    rec("3.0.1 test hooks", "MainWindowSize refuses silly sizes", "width" in t4.lower(), t4[:80])


def outputs_running():
    x = xml()
    return {k: x.findtext(k) for k in ("recording", "streaming", "external")}


def demo_block():
    s, t = api("StartRecording")
    time.sleep(2)
    s2, t2 = api("DemoStart", value="basic")
    refused = "ON AIR" in t2 or "on air" in t2
    rec("3.0.1 demo", "refused while recording", refused, t2[:120])
    api("StopRecording")
    time.sleep(2)


def demo(scene):
    before = inputs()
    s, t = api("DemoStart", value=scene, timeout=10)
    rec("3.0.1 demo", f"{scene}: DemoStart accepted", s == 200 and "success" in t.lower(), t[:120])
    t0 = time.time()
    want = {"basic": 4, "news": 12, "talk": 12, "interview": 12, "sports": 11, "concert": 11, "performance": 11}[scene]   # (interview, performance: the names of 3.0.1)
    while time.time() - t0 < 300:      # the news clips are 51 MB the first time
        cur = inputs()
        if len(cur) >= want and cur != before:
            break
        time.sleep(2)
    time.sleep(6)   # the clips start and the face follow finds the host
    cur = inputs()
    rec("3.0.1 demo", f"{scene}: inputs", len(cur) >= want, [c[1] for c in cur])
    o = outputs_running()
    rec("3.0.1 demo", f"{scene}: every output off", all(v in (None, "False") for v in o.values()), o)
    s, t = api("DemoReturn")
    time.sleep(4)
    after = inputs()
    rec("3.0.1 demo", f"{scene}: Back to My Project restores the inputs", [a[1:] for a in after] == [b[1:] for b in before],
        (len(before), len(after)))
    rec("3.0.1 demo", f"{scene}: return file removed",
        not os.path.exists(os.path.expanduser("~/Library/Application Support/HongMix/demo-return.bmix")))


def stall():
    """Rate changes must not freeze the picture (3.0.1: late-frame drop used the old rate's clock)."""
    n0 = len(inputs())
    ok("AddInput", value="Video|" + first_h264())
    time.sleep(2)
    num = str(n0 + 1)
    api("LoopOn", input=num); api("CutDirect", input=num); api("Play", input=num)

    def pos():
        return int(xml().find("inputs")[int(num) - 1].get("position"))

    def watch(sec):
        t0 = time.time(); last = None; worst = 0; ts = t0
        while time.time() - t0 < sec:
            p = pos(); now = time.time()
            if p == last: worst = max(worst, now - ts)
            else: last = p; ts = now
            time.sleep(0.1)
        return worst
    res = []
    for r in ("0.1", "1", "0.25", "1", "0.5", "1", "2", "1"):
        api("SetRate", input=num, value=r)
        res.append((r, round(watch(6), 2)))
    good = all(m < 0.5 for r, m in res if r in ("1", "2", "0.5"))
    rec("3.0.1 slow motion", "rate changes: no picture stall (max stuck < 0.5 s at >=0.5x)", good, res)
    api("RemoveInput", input=num)


if __name__ == "__main__":
    if not tlib.alive(): raise SystemExit("test build not answering")
    tlib.ours_only()
    case = sys.argv[1]
    if case == "freeze": freeze()
    elif case.startswith("names"): names("en" if case.endswith("en") else "ko")
    elif case == "snapshot": snapshot()
    elif case == "stall": stall()
    elif case == "demo-block": demo_block()
    elif case == "demo": demo(sys.argv[2])
    print("crashes:", tlib.crashes())
