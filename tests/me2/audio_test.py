"""ME 2 audio against a running HongMix: ME 2's audio follow video on its own bus.
   python3 tests/me2/audio_test.py <quiet tone clip> <louder tone clip>   (the second about 6 dB louder)"""
import urllib.request, urllib.parse, time, sys, xml.etree.ElementTree as ET
import os, base64
# HONGMIX_API_PASSWORD: sent as Basic auth (the API asks for its password, also from this Mac)
if os.environ.get("HONGMIX_API_PASSWORD"):
    _o = urllib.request.build_opener(); _o.addheaders = [("Authorization", "Basic " + base64.b64encode((":" + os.environ["HONGMIX_API_PASSWORD"]).encode()).decode())]
    urllib.request.install_opener(_o)
A = "http://127.0.0.1:8088/api/"; QUIET, LOUD = sys.argv[1], sys.argv[2]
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
def meters(n=6):
    """peak over ~1.5 s of Master and Bus A"""
    m = a = 0.0
    for _ in range(n):
        x = st().find("audio")
        m = max(m, float(x.find("master").get("meterF1"))); a = max(a, float(x.find("busA").get("meterF1")))
        time.sleep(0.25)
    return round(m, 4), round(a, 4)
def near(x, y, tol=0.35): return y > 0 and abs(x / y - 1) < tol

before = {i.get("number") for i in st().find("inputs")}
f("AddInput", Value="Video|" + QUIET); time.sleep(0.5); f("AddInput", Value="Video|" + LOUD); time.sleep(2)
hall, ad = [i.get("number") for i in st().find("inputs") if i.get("number") not in before]
for n in (hall, ad): f("LoopOn", Input=n); f("AudioAutoOn", Input=n)
f("SetInputDestination", Input=ad, Value="ME2")
f("CutDirect", Input=hall); time.sleep(1.5)
m0, a0 = meters(); print("  ME 2 off:", m0, a0)
check(m0 > 0.005 and a0 < 0.001, "without ME 2: hall tone on Master only")
f("ME2On"); check(f("SetME2AudioBus", Value="A").startswith("Function"), "SetME2AudioBus A")
check(st().find("hmME").get("audioBus") == "A", "XML shows ME 2's bus")
time.sleep(1)
m1, a1 = meters(); print("  following:", m1, a1)
check(near(a1, m1, 0.2), "following: Bus A carries the same hall tone as Master")
f("PreviewInput", Input=ad); f("Cut"); time.sleep(1.5)
m2, a2 = meters(); print("  commercial on ME 2:", m2, a2)
check(near(m2, m0, 0.2), "commercial: Master keeps the hall tone")
check(near(a2, 2 * m0, 0.3), "commercial: Bus A has the commercial (about 6 dB louder), not the hall")
f("AudioBusOn", Input=hall, Value="A"); time.sleep(1)
m3, a3 = meters(); print("  hall also assigned to A:", m3, a3)
check(near(a3, a2, 0.15), "an input assigned to Bus A is still heard there only by ME 2's picture (no double)")
f("AudioBusOff", Input=hall, Value="A")
# fade to black is checked on recorded audio (ftb_audio_test.py): the XML meters show the level before FTB
f("SetME2AudioBus", Value="None"); time.sleep(3)   # meters fall back slowly
m7, a7 = meters(); print("  no ME 2 bus:", m7, a7)
check(a7 < 0.001 and near(m7, m0, 0.2), "SetME2AudioBus None: Bus A silent, Master as before")
f("ME2Off")
for n in (ad, hall): f("RemoveInput", Input=n)
print("FAILURES:", fails)
