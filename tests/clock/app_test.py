"""Clock input and "never on air" against a running HongMix (API 8088), empty project:
python3 tests/clock/app_test.py <out folder>"""
import sys, time, urllib.request, urllib.parse, urllib.error, xml.etree.ElementTree as ET

A = "http://127.0.0.1:8088/api/"
OUT = sys.argv[1]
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


f("AddInput", Value="Colour|#0000FF"); time.sleep(0.5)
f("AddInput", Value="Clock|countdown"); time.sleep(1)
ins = st().find("inputs")
blue, clock = ins[0].get("number"), ins[1].get("number")
c = ins[1]
check(c.get("type") == "Clock" and c.get("hmNeverOnAir") == "True" and c.get("hmClock") == "countdown", "AddInput Clock|countdown: type Clock, never on air")
f("CutDirect", Input=blue); time.sleep(0.4)
f("PreviewInput", Input=clock); time.sleep(0.3)
check(st().findtext("preview") != clock, "the clock can't go to Preview")
r = f("CutDirect", Input=clock); time.sleep(0.4)
check(st().findtext("active") == blue, "CutDirect on the clock refused: Program stays blue")
f("QuickPlay", Input=clock); time.sleep(1.5)
check(st().findtext("active") == blue, "QuickPlay on the clock refused")
f("OverlayInput1In", Input=clock); time.sleep(0.6)
check(st().find("overlays")[0].text is None, "overlay refused")
check(f("SetLayer", Input=blue, Value="1," + clock).startswith("ERR"), "the clock can't be a layer")
# timer
check(f("SetClockCountdown", Input=clock, Value="0:10").startswith("Function completed"), "SetClockCountdown 0:10")
f("ClockStart", Input=clock); time.sleep(0.5)
check(st().find("inputs")[1].get("hmClockRunning") == "True", "ClockStart: running")
f("ClockStop", Input=clock); time.sleep(0.3)
check(st().find("inputs")[1].get("hmClockRunning") == "False", "ClockStop")
# picture: snapshot of the clock input
p = OUT + "/clock.png"
f("SnapshotInput", Input=clock, Value=p); time.sleep(1.5)
import os
check(os.path.exists(p), "snapshot of the clock input written")
# switchable again when "never on air" is off
f("SetNeverOnAir", Input=clock, Value="Off"); time.sleep(0.3)
f("PreviewInput", Input=clock); time.sleep(0.3)
check(st().findtext("preview") == clock, "never on air off: it can go to Preview again")
print("FAILURES:", fails)
