"""ME 2 stinger against a running HongMix: python3 tests/me2/stinger_test.py <4 s clip>
Adds two colours and the clip as stinger, runs Stinger1 Mix=1 and checks ME 2's cut point, the end,
that ME 1 is untouched, that the clip can't run on both MEs at once, and the XML. Cleans up after itself."""
import sys, time, urllib.request, urllib.parse, urllib.error, xml.etree.ElementTree as ET
import os, base64
# HONGMIX_API_PASSWORD: sent as Basic auth (the API asks for its password, also from this Mac)
if os.environ.get("HONGMIX_API_PASSWORD"):
    _o = urllib.request.build_opener(); _o.addheaders = [("Authorization", "Basic " + base64.b64encode((":" + os.environ["HONGMIX_API_PASSWORD"]).encode()).decode())]
    urllib.request.install_opener(_o)

A = "http://127.0.0.1:8088/api/"
CLIP = sys.argv[1]
fails = 0


def f(fn, **q):
    q["Function"] = fn
    try:
        return urllib.request.urlopen(A + "?" + urllib.parse.urlencode(q), timeout=10).read().decode()
    except urllib.error.HTTPError as e:
        return "ERR " + e.read().decode()


def st():
    return ET.fromstring(urllib.request.urlopen(A, timeout=10).read())


def check(ok, msg):
    global fails
    print(("ok   " if ok else "FAIL ") + msg)
    fails += 0 if ok else 1


def me2():
    s = st()
    m, h = s.find("mix"), s.find("hmME")
    return m.findtext("preview"), m.findtext("active"), h


before = {i.get("number") for i in st().find("inputs")}
f("ME2On")
f("AddInput", Value="Colour|#0000FF"); time.sleep(0.4)
f("AddInput", Value="Colour|#FF0000"); time.sleep(0.4)
f("AddInput", Value="Video|" + CLIP); time.sleep(2)
new = sorted((i.get("number") for i in st().find("inputs") if i.get("number") not in before), key=int)
blue, red, clip = new
me1_before = st().findtext("active")

check(f("SetME2Stinger", Value=f"{clip},1000").startswith("Function completed"), "SetME2Stinger clip, cut 1000 ms")
h = me2()[2]
check(h.get("stingerInput") == clip and h.get("stingerCut") == "1000" and h.get("stingerOwn") == "True", f"XML: stinger {h.get('stingerInput')} cut {h.get('stingerCut')} own {h.get('stingerOwn')}")

f("CutDirect", Mix="1", Input=blue); f("PreviewInput", Mix="1", Input=red); time.sleep(0.5)
check(me2()[:2] == (red, blue), f"ME 2 Preview red, Program blue {me2()[:2]}")
r = f("Stinger1", Mix="1")
check(r.startswith("Function completed"), "Stinger1 Mix=1: " + r[:60])
time.sleep(0.4)
pv, pg, h = me2()
check(pg == blue and h.get("transitioning") == "True", f"before the cut point: Program still blue, transitioning ({pg}, {h.get('transitioning')})")
r2 = f("Stinger1")
check("ME 2" in r2 or st().findtext("active") == me1_before, "ME 1 stinger with the same clip refused while ME 2 plays it")
time.sleep(1.0)
pv, pg, h = me2()
check(pg == red and pv == blue, f"after the cut point (1 s): Program red, Preview blue ({pg}, {pv})")
check(st().findtext("active") == me1_before, "ME 1 Program untouched")
# the end is the clip's last frame, or 1 s after the decoder stopped when it doesn't report that frame (as ME 1)
t_end = time.time() + 4.0
while me2()[2].get("transitioning") == "True" and time.time() < t_end:
    time.sleep(0.1)
h = me2()[2]
check(h.get("transitioning") == "False", f"after the clip ended: no longer transitioning ({h.get('transitioning')})")
check(me2()[1] == red, "ME 2 Program stays red")
check(f("Stinger2", Mix="1").startswith("ERR"), "Stinger2 Mix=1 refused (ME 2 has Stinger1)")

# a clip on ME 1's Program can't be ME 2's stinger (it would restart and stop in the hall)
me1_pgm = st().findtext("active")
f("SetME2Stinger", Value=f"{clip},500"); f("CutDirect", Input=clip); time.sleep(0.5)
f("PreviewInput", Mix="1", Input=blue); time.sleep(0.3)
r3 = f("Stinger1", Mix="1"); time.sleep(0.3)
check(me2()[2].get("transitioning") == "False", "clip on ME 1 Program refused as ME 2 stinger")
f("CutDirect", Input=me1_pgm); time.sleep(0.3)

f("SetME2Stinger", Value="None")
check(me2()[2].get("stingerOwn") == "False", "SetME2Stinger None: back to ME 1's Stinger 1")

for n in sorted(new, key=int, reverse=True):
    f("RemoveInput", Input=n)
f("ME2Off")
print("FAILURES:", fails)
