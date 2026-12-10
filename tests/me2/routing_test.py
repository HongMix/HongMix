"""ME 2 routing against a running HongMix: follow, destination per input, CUT both, back after the end,
Auto Play / Auto Restart across MEs.   python3 tests/me2/routing_test.py <a 4 s video clip with audio>"""
import urllib.request, urllib.parse, time, sys, xml.etree.ElementTree as ET
import os, base64
# HONGMIX_API_PASSWORD: sent as Basic auth (the API asks for its password, also from this Mac)
if os.environ.get("HONGMIX_API_PASSWORD"):
    _o = urllib.request.build_opener(); _o.addheaders = [("Authorization", "Basic " + base64.b64encode((":" + os.environ["HONGMIX_API_PASSWORD"]).encode()).decode())]
    urllib.request.install_opener(_o)
A = "http://127.0.0.1:8088/api/"; CLIP = sys.argv[1]
fails = 0
def f(fn, **q):
    q["Function"] = fn
    try: return urllib.request.urlopen(A + "?" + urllib.parse.urlencode(q), timeout=15).read().decode()[:90]
    except urllib.error.HTTPError as e: return "ERR " + e.read().decode()[:120]
def st(): return ET.fromstring(urllib.request.urlopen(A, timeout=15).read())
def check(ok, name):
    global fails
    print(("ok   " if ok else "FAIL ") + name)
    if not ok: fails += 1
def me1(): return st().findtext("active")
def me2(): return st().find("mix").findtext("active")
def me2pv(): return st().find("mix").findtext("preview")
def follow(): return st().find("hmME").get("follow") == "True"
def inp(n): return next(i for i in st().find("inputs") if i.get("number") == n)

before = {i.get("number") for i in st().find("inputs")}
for c in ["#0000FF", "#FF0000", "#FFFF00", "#00FFFF"]: f("AddInput", Value="Colour|" + c); time.sleep(0.4)
f("AddInput", Value="Video|" + CLIP); time.sleep(0.6); f("AddInput", Value="Video|" + CLIP); time.sleep(2)
new = [i.get("number") for i in st().find("inputs") if i.get("number") not in before]
cam, cam2, clock, intro, ad, vt = new
f("LoopOff", Input=ad); f("LoopOff", Input=vt); f("AutoRestartOn", Input=vt)
check(f("SetInputDestination", Input=ad, Value="ME2").startswith("Function"), "SetInputDestination ME2")
f("SetInputDestination", Input=clock, Value="ME1"); f("SetInputDestination", Input=intro, Value="Both")
check(inp(ad).get("hmDestination") == "ME2" and inp(cam).get("hmDestination") is None, "XML shows destinations")

f("CutDirect", Input=cam); time.sleep(0.3); f("ME2On"); time.sleep(0.3)
check(follow(), "ME 2 starts following")
f("PreviewInput", Input=cam2); time.sleep(0.2)
check(me2pv() == cam2, "following: ME 2 Preview copies ME 1")
f("Cut"); time.sleep(0.4)
check(me1() == cam2 and me2() == cam2, "following: CUT on ME 1 also cuts ME 2")

# commercial: Only ME 2, switched on ME 1
f("PreviewInput", Input=ad); f("Cut"); time.sleep(0.6)
check(me1() == cam2 and me2() == ad and not follow(), "Only ME 2 on ME 1: ME 1 stays, ME 2 takes it and goes on its own")
check(inp(ad).get("state") == "Running", "Auto Play: the commercial plays on ME 2")
check(f("SetFader", Value="128").startswith("Function") and st().findtext("active") == cam2, "T-bar can't take an Only ME 2 input to ME 1")
f("SetFader", Value="0")
# back after the end: clip 4 s + ME 2's AUTO
time.sleep(5.5)
check(follow() and me2() == cam2, "after the commercial ends, ME 2 follows ME 1 again")

# Only ME 1: ME 2 stays
f("PreviewInput", Input=clock); f("Cut"); time.sleep(0.4)
check(me1() == clock and me2() == cam2 and follow(), "Only ME 1: ME 2 stays where it is, still following")
check(f("ActiveInput", Input=clock, Mix="1").startswith("ERR Input is Only ME 1"), "Only ME 1 input refused on Mix=1")
f("PreviewInput", Input=cam); f("Cut"); time.sleep(0.4)
check(me1() == cam and me2() == cam, "after an Only ME 1 input: ME 2 follows again")

# ME 2 on its own
f("ActiveInput", Input=cam2, Mix="1"); time.sleep(0.3)
check(not follow() and me2() == cam2, "a switch on ME 2 puts it on its own")
f("PreviewInput", Input=vt); f("Cut"); time.sleep(0.4)
check(me1() == vt and me2() == cam2, "on its own: ME 2 ignores ME 1")
# Auto Restart across MEs: clip on ME 1 and ME 2, ME 1 leaves, ME 2 keeps it
f("ActiveInput", Input=vt, Mix="1"); time.sleep(1.2)
f("PreviewInput", Input=cam); f("Cut"); time.sleep(0.5)
pos = int(inp(vt).get("position"))
check(me2() == vt and inp(vt).get("state") == "Running" and pos > 500, "Auto Restart waits until the clip is off every ME (pos %d ms)" % pos)

# Always both
f("PreviewInput", Input=intro); f("Cut"); time.sleep(0.4)
check(me1() == intro and me2() == intro and follow(), "Always both: both MEs, ME 2 follows again")

# Follow ME 1 button
f("ActiveInput", Input=cam2, Mix="1"); time.sleep(0.3)
f("ME2Follow"); time.sleep(0.2)
check(follow(), "ME2Follow: following")
d = st().find("hmME").get("duration"); time.sleep(int(d) / 1000 + 0.5)
check(me2() == intro, "ME2Follow: ME 2 takes ME 1's Program with its AUTO")

# CUT both
f("ME2Own"); f("ActiveInput", Input=cam, Mix="1"); f("PreviewInput", Input=cam2); time.sleep(0.2)
f("CutBoth"); time.sleep(0.4)
check(me1() == cam2 and me2() == cam2 and follow(), "CUT both: both MEs, following again")

f("ME2Off")
for n in sorted(new, key=int, reverse=True): f("RemoveInput", Input=n)
print("FAILURES:", fails)
