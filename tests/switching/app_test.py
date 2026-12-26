"""Switching safety against a running TEST copy of HongMix (API 8088), empty project, never the operator's copy:
     python3 tests/switching/app_test.py <out folder> [defaults domain of the TEST copy, for the two options]
Needs ffmpeg. T-bar jitter, removing the incoming input, backup input and return, ME 2 titles and auto close, New Project,
MultiCorder answers."""
import json, os, subprocess, sys, time, urllib.error, urllib.parse, urllib.request
import xml.etree.ElementTree as ET

A = "http://127.0.0.1:8088/api/"
OUT = os.path.abspath(sys.argv[1]); os.makedirs(OUT, exist_ok=True)
DOMAIN = sys.argv[2] if len(sys.argv) > 2 else None
fails = 0


def get(url):
    return urllib.request.urlopen(urllib.request.Request(url, headers={"X-HongMix-Local": "1"}), timeout=10).read()


def f(fn, **q):
    q["Function"] = fn
    try:
        return get(A + "?" + urllib.parse.urlencode(q)).decode()
    except urllib.error.HTTPError as e:
        return "ERR " + e.read().decode()


def st():
    return ET.fromstring(get(A))


def air():
    s = st(); return s.findtext("active"), s.findtext("preview")


def check(ok, msg):
    global fails
    print(("ok   " if ok else "FAIL ") + msg)
    fails += 0 if ok else 1


def edit(change):
    """Saves the project, changes the file and opens it again."""
    p = OUT + "/edit.bmix"
    f("TestSaveProject", Value=p); time.sleep(0.3)
    d = json.load(open(p)); change(d); json.dump(d, open(p, "w"))
    r = f("TestOpenProject", Value=p)
    assert "opened" in r, r
    time.sleep(1.5)


def text(n):
    i = [x for x in st().find("inputs") if x.get("number") == n][0]
    return [t.text for t in i.iter("text")]


for v in ("Colour|#FF0000", "Colour|#0000FF", "Colour|#00FF00", "Title|Countdown"):
    f("AddInput", Value=v); time.sleep(0.5)
red, blue, green, title = "1", "2", "3", "4"

# a fader that jitters at rest
f("CutDirect", Input=red); f("PreviewInput", Input=blue); time.sleep(0.3)
f("Fade", Duration="1500")
for v in ("0", "1", "2", "0", "1") * 3:
    f("SetFader", Value=v); time.sleep(0.03)
time.sleep(2.0)
check(air() == (blue, red), "AUTO finishes while the T-bar jitters at its lower end")
f("Fade", Duration="1500")
for v in ("255", "254", "253", "255") * 3:
    f("SetFader", Value=v); time.sleep(0.03)
time.sleep(2.0)
check(air() == (red, blue), "… and at its upper end")
f("Fade", Duration="3000"); time.sleep(0.3)
for v in (20, 80, 150, 220, 255):
    f("SetFader", Value=v); time.sleep(0.05)
time.sleep(0.4)
check(air() == (blue, red), "a T-bar that is really moved still takes over a running AUTO")
f("SetFader", Value="0")

# the incoming input is removed
def temp():
    f("AddInput", Value="Colour|#FF00FF"); time.sleep(0.6)
    return [i.get("number") for i in st().find("inputs")][-1]
f("CutDirect", Input=red); n = temp(); f("PreviewInput", Input=n); time.sleep(0.2)
f("Fade", Duration="2000"); time.sleep(0.5); f("RemoveInput", Input=n); time.sleep(2.2)
check(air() == (red, "0"), "input removed during AUTO: Program stays")
f("PreviewInput", Input=blue); f("Cut"); time.sleep(0.3)
check(air() == (blue, red), "… and the next CUT works")
f("CutDirect", Input=red); n = temp(); f("PreviewInput", Input=n); time.sleep(0.2)
f("SetFader", Value="60"); f("SetFader", Value="120"); f("RemoveInput", Input=n); time.sleep(0.3)
for v in (140, 200, 255):
    f("SetFader", Value=v); time.sleep(0.05)
time.sleep(0.3)
check(air() == (red, "0"), "input removed during the T-bar: Program stays to the end of the move")
f("SetFader", Value="0")

# ME 2: a title taken there starts its animation and countdown
f("SetCountdown", Input=title, Value="00:05:00"); time.sleep(0.4)
f("CutDirect", Input=red); f("PreviewInput", Input=blue); f("ME2On"); time.sleep(0.4)
before = text(title)
f("ActiveInput", Input=title, Mix="1"); time.sleep(2.6)
a = text(title); check(a != before, f"ME 2: the countdown title starts when it goes on ({before} -> {a})")
f("ActiveInput", Input=green, Mix="1"); time.sleep(0.3)

# ME 2 overlay: closes by itself; a new input on ME 1's channel does not change one that fades out
def five(d):
    d["me2"]["overlaySettings"][0].update(autoCloseSeconds=2, effect="cut")
edit(five)
f("OverlayInput1In", Input=blue, Mix="1"); time.sleep(1.0)
on = st().find("hmME/overlay[@number='1']")
check(on is not None and on.text == blue, "ME 2 overlay 1 is on")
time.sleep(2.0)
on = st().find("hmME/overlay[@number='1']")
check(on is None or not on.text or on.text == "0", "ME 2 overlay 1 closed after its 2 seconds")
f("ME2Off"); time.sleep(0.4)

# backup input and the automatic return (a local UDP stream stands in for the camera)
def camera():
    return subprocess.Popen(["ffmpeg", "-loglevel", "error", "-re", "-f", "lavfi", "-i", "testsrc2=s=640x360:r=30", "-c:v", "libx264",
                             "-preset", "ultrafast", "-tune", "zerolatency", "-g", "15", "-f", "mpegts", "udp://127.0.0.1:23456?pkt_size=1316"])
def wait(want, seconds):
    end = time.time() + seconds
    while time.time() < end:
        if air()[0] == want: return True
        time.sleep(0.2)
    return False
cam = camera()
try:
    f("AddInput", Value="Stream|udp://127.0.0.1:23456")
    n = [i.get("number") for i in st().find("inputs")][-1]
    f("SetBackupInput", Input=n, Value=blue)
    def back(d): d["inputs"][int(n) - 1]["autoReturn"] = True
    edit(back); time.sleep(5)
    f("CutDirect", Input=n); time.sleep(1)
    cam.kill(); cam.wait()
    check(wait(blue, 12), "camera lost: the backup goes on")
    cam = camera()
    check(wait(n, 20), "camera back: Program returns by itself")
    time.sleep(2); cam.kill(); cam.wait()
    check(wait(blue, 12), "camera lost again")
    f("CutDirect", Input=red); time.sleep(0.5); f("CutDirect", Input=blue); time.sleep(0.5)
    cam = camera(); time.sleep(12)
    check(air()[0] == blue, "the operator left the backup and chose it again: it stays")
finally:
    cam.kill(); cam.wait()

# MultiCorder without inputs says so; opening a project stops a transition; New Project = default buses
r = f("StartMultiCorder"); check(st().findtext("multiCorder") == "False", "MultiCorder without inputs is not on")
f("SetBusName", Value="A,Old show"); f("CutDirect", Input=red); f("PreviewInput", Input=blue); time.sleep(0.3)
f("Fade", Duration="4000"); time.sleep(0.3)
edit(lambda d: None)
f("PreviewInput", Input=green); time.sleep(0.1); f("Fade", Duration="300"); time.sleep(1)
check(air()[0] == green, "project opened during AUTO: the next AUTO works")
check(st().find("audio/busA").get("name") == "Old show", "a project keeps its bus names")
def old(d): d.pop("busSettings", None)
edit(old)
check(st().find("audio/busA").get("name") != "Old show", "an old file without buses: a new project's buses, not the last project's")

# the two options, on the TEST copy's own settings
if DOMAIN:
    def option(k, on):
        subprocess.run(["defaults", "write", DOMAIN, k, "-bool", "YES"] if on else ["defaults", "delete", DOMAIN, k], check=False); time.sleep(1)
    clip = OUT + "/sting.mov"
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "color=white:s=320x180:r=30:d=1.5", "-c:v", "libx264", clip], check=True)
    f("AddInput", Value="Video|" + clip); time.sleep(1)
    def late(d):         # its cut point lies after the end of the clip
        d["stingers"][0].update(inputID=d["inputs"][-1]["id"], cutPointMs=8000)
    edit(late)
    try:
        for on in (False, True):
            if on: option("previewWaitsForTransition", True); option("emptyPreviewStays", True)
            f("CutDirect", Input=red); f("PreviewInput", Input=blue); time.sleep(0.3)
            f("Fade", Duration="1500"); time.sleep(0.4); f("PreviewInput", Input=green); time.sleep(2)
            check(air() == ((blue, green) if on else (green, red)), f"Preview chosen during AUTO, option {'on: waits' if on else 'off: as before'} {air()}")
            if on:
                f("CutDirect", Input=red); f("PreviewInput", Input=blue); time.sleep(0.3)
                f("Stinger1"); time.sleep(0.5); f("PreviewInput", Input=green); time.sleep(4)
                check(air() == (blue, green), f"stinger that ends before its cut point: its own input, then the waiting Preview {air()}")
            f("CutDirect", Input=red); n = temp(); f("PreviewInput", Input=n); f("RemoveInput", Input=n); time.sleep(0.3)
            f("Cut"); time.sleep(0.3)
            check(air()[0] == (red if on else "0"), f"CUT with an empty Preview, option {'on: nothing happens' if on else 'off: black, as before'}")
    finally:
        option("previewWaitsForTransition", False); option("emptyPreviewStays", False)

print("switching:", "all passed" if not fails else f"{fails} FAILED")
sys.exit(1 if fails else 0)
