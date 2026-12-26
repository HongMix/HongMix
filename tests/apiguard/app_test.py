"""API answers for inputs that don't exist, the List functions, state right after a command, TCP QUIT,
Title Desk refusals and overlay settings, against a running TEST copy of HongMix (API 8088 / TCP 8099),
empty project: python3 tests/apiguard/app_test.py <out folder>"""
import json, os, socket, struct, sys, time, urllib.request, urllib.parse, urllib.error, wave, zlib
import xml.etree.ElementTree as ET

A = "http://127.0.0.1:8088/api/"
OUT = os.path.abspath(sys.argv[1]); os.makedirs(OUT, exist_ok=True)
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


def check(ok, msg):
    global fails
    print(("ok   " if ok else "FAIL ") + msg)
    fails += 0 if ok else 1


def refused(r):
    return r.startswith("ERR")


def project():
    p = OUT + "/saved.bmix"
    r = f("TestSaveProject", Value=p); time.sleep(0.2)
    assert not refused(r), r
    with open(p) as h:
        return json.load(h)


def png(path, rgb):
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    raw = (b"\0" + bytes(rgb) * 64) * 36
    with open(path, "wb") as h:
        h.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 64, 36, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


os.makedirs(OUT + "/photos", exist_ok=True)
for k, c in enumerate([(255, 0, 0), (0, 255, 0), (0, 0, 255)]):
    png(f"{OUT}/photos/{k}.png", c)
with wave.open(OUT + "/tone.wav", "wb") as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(48000); w.writeframes(b"\0\0" * 48000)

for v in ("Colour|#FF0000", "Colour|#0000FF", "Photos|" + OUT + "/photos", "Video|" + OUT + "/tone.wav", "Title|LowerThird"):
    f("AddInput", Value=v); time.sleep(0.5)
red, blue, photos, media, title = "1", "2", "3", "4", "5"
f("CutDirect", Input=red); f("PreviewInput", Input=blue); time.sleep(0.4)

# an input that does not exist never puts Preview on air
for fn in ("Cut", "Fade", "Merge", "Wipe", "Transition1", "Stinger1", "CutDirect", "QuickPlay"):
    r = f(fn, Input="no such input"); time.sleep(0.8)
    check(refused(r) and "Input not found" in r and st().findtext("active") == red, fn + " with an unknown input: refused")
check(refused(f("Cut", Input="99")) and st().findtext("active") == red, "Cut with an input number that isn't there: refused")
for ref in (None, "", "0", "-1", "Preview", "Program", "Active"):
    f("CutDirect", Input=red); f("PreviewInput", Input=blue); time.sleep(0.3)
    r = f("Cut") if ref is None else f("Cut", Input=ref)
    time.sleep(0.3)
    check(not refused(r) and st().findtext("active") == blue, f"Cut with Input={ref!r} takes Preview, as before")

# the other places that fell back to something else when the input is gone (O55)
for fn, q in (("MultiLayoutNext", {}), ("VideoCueNext", {}), ("ARFollowStop", {}), ("ReplaySetSource", {"Value": "1"})):
    r = f(fn, Input="no such input", **q)
    check(refused(r) and "Input not found" in r, fn + " with an unknown input: refused")

# media / sound commands
for fn in ("Audio", "AudioOn", "AudioOff", "AudioAuto", "AudioAutoOn", "Solo", "SoloOff", "Play", "Pause",
           "PlayPause", "Restart", "Loop", "LoopOn", "AutoPlayOn", "MirrorOn", "ResetInput"):
    check(refused(f(fn, Input="no such input")) and refused(f(fn)), fn + " without a real input: refused")
f("VirtualPTZCreate", Input=red); time.sleep(0.5)     # one Virtual PTZ, selected (added at the end)
for fn in ("CCUSet", "CCUABB", "VirtualPTZZoom", "VirtualPTZFollowOn"):   # never the selected camera instead
    r = f(fn, Input="no such input")
    check(refused(r) and "Input not found" in r, fn + " with an unknown input: refused")
r = f("HyperDeckPlay", Input=red)        # an input no deck is linked to: not deck 1
check(refused(r) and "linked" in r, "HyperDeckPlay with an unlinked input: refused, not deck 1")
check(not refused(f("AudioOff", Input=media)), "AudioOff on a real input")

# a wrong name never clears a layer, a backup input
def inputs():
    return project()["inputs"]
check(not refused(f("SetLayer", Input=red, Value="1," + blue)), "SetLayer")
check(not refused(f("SetBackupInput", Input=red, Value=blue)), "SetBackupInput")
before = inputs()[0]
check(refused(f("SetLayer", Input=red, Value="1,no such input")), "SetLayer with an unknown name: refused")
check(refused(f("SetBackupInput", Input=red, Value="no such input")), "SetBackupInput with an unknown name: refused")
after = inputs()[0]
check(after["layers"][0].get("inputID") == before["layers"][0]["inputID"], "the layer is still there")
check(after.get("backupInputID") == before["backupInputID"], "the backup input is still there")
f("SetLayer", Input=red, Value="1,"); f("SetBackupInput", Input=red, Value="")
after = inputs()[0]
check(not after["layers"][0].get("inputID") and not after.get("backupInputID"), "empty value still clears both")

# a layer never shows its own input, directly or through another; SetCrop stays inside the picture
check(refused(f("SetLayer", Input=red, Value="1," + red)), "SetLayer: an input as its own layer: refused")
f("SetLayer", Input=red, Value="1," + blue)
check(refused(f("SetLayer", Input=blue, Value="1," + red)), "SetLayer: a loop through another input: refused")
f("SetLayer", Input=red, Value="1,")
f("SetCrop", Input=red, Value="-1,0,2,1"); time.sleep(0.2)
crop = inputs()[0].get("adjust", {})
check(all(0 <= crop.get(k, 0) <= 1 for k in ("cropL", "cropT", "cropR", "cropB")), "SetCrop is clamped to 0…1")

# List / slides
check(refused(f("SelectIndex", Input=photos, Value="9")), "SelectIndex past the end: refused")
f("SelectIndex", Input=photos, Value="2"); time.sleep(0.5)
check(st().find("inputs")[2].get("selectedIndex") == "2", "SelectIndex on Photos")
f("NextItem", Input=photos); time.sleep(0.8)
check(st().find("inputs")[2].get("selectedIndex") == "3", "NextItem on Photos")
f("PreviousItem", Input=photos); time.sleep(0.8)
check(st().find("inputs")[2].get("selectedIndex") == "2", "PreviousItem on Photos")
check(refused(f("ListAdd", Input=media, Value=OUT + "/missing.mp4")), "ListAdd of a missing file: refused")
check(refused(f("ListRemove", Input=media, Value="7")), "ListRemove past the end: refused")

# the state right after a command that sends no switch event
def talent():
    return json.loads(get("http://127.0.0.1:8088/api/state"))["talent"]
old = talent()["duration"]
f("TalentAddTime", Value="60")
check(talent()["duration"] != old, "/api/state at once shows the new talent time")

# TCP QUIT answers before it closes
s = socket.create_connection(("127.0.0.1", 8099), timeout=5)
s.sendall(b"QUIT\r\n")
got = b""
try:
    while True:
        d = s.recv(4096)
        if not d:
            break
        got += d
except OSError:
    pass
s.close()
check(b"QUIT OK Bye" in got, "TCP QUIT gets its reply")

# Title Desk: the same title in a layer on Program is not rewritten, and the API says so
def title_text():
    return st().find("inputs")[4].find("text").text
f("TitleDeskNext"); time.sleep(0.3)                       # the card takes the title's text now
f("SetText", Input=title, Value="QC CHANGED"); time.sleep(0.3)
f("SetLayer", Input=blue, Value="1," + title); f("CutDirect", Input=blue); time.sleep(0.5)
r = f("TitleDeskTake"); time.sleep(0.8)
check(refused(r), "TitleDeskTake with the title in a layer on air: refused over the API")
check(title_text() == "QC CHANGED", "its text on air did not change")

# overlay settings: a file without them shows and renders the defaults
p = project()
p["overlaySettings"][0]["pip"] = True
with open(OUT + "/pip.bmix", "w") as h:
    json.dump(p, h)
del p["overlaySettings"]
with open(OUT + "/none.bmix", "w") as h:
    json.dump(p, h)
f("TestOpenProject", Value=OUT + "/pip.bmix"); time.sleep(3)
check(project()["overlaySettings"][0]["pip"] is True, "PIP loaded")
f("TestOpenProject", Value=OUT + "/none.bmix"); time.sleep(3)
check(project()["overlaySettings"][0]["pip"] is False, "a file without overlay settings: defaults, not the last project's")
# settings the UI locks while an output runs are refused too; live routing still works
p = project()
for o in p["outputs"]:
    if o["kind"] == "record":
        o["recordFolder"] = OUT + "/rec"
p["multiCorder"] = dict(p.get("multiCorder") or {}, folder=OUT + "/mc")
with open(OUT + "/rec.bmix", "w") as h:
    json.dump(p, h)
f("TestOpenProject", Value=OUT + "/rec.bmix"); time.sleep(3)


def rec():
    return [o for o in project()["outputs"] if o["kind"] == "record"][0]


check(not refused(f("SetRecordAudioTracks", Value="AB")), "SetRecordAudioTracks while stopped")
f("StartRecording"); time.sleep(3)
check(st().find("recording").text == "True", "recording started")
r = f("SetRecordAudioTracks", Value="B")
check(refused(r) and "Stop that output first" in r, "SetRecordAudioTracks refused while recording")
check(rec()["extraAudioBuses"] == "AB", "the track list did not change")
# stored for the next start, as in 3.0.4: old macros keep working
for fn, v in [("SetRecordingFormat", "project"), ("SetDelay", "10"), ("SetRecordBackup", OUT + "/bk"),
              ("SetRecordSpill", "on"), ("SetOutputOrientation", rec()["name"] + ",90")]:
    check(not refused(f(fn, Value=v)), fn + " accepted while recording")
time.sleep(0.5)
check(rec()["delaySeconds"] == 10 and rec()["backupFolder"] == OUT + "/bk", "stored")
check(st().find("recording").text == "True", "still recording")
f("StopRecording"); time.sleep(3)
check(not refused(f("SetRecordAudioTracks", Value="")), "SetRecordAudioTracks after stop")
f("SetDelay", Value="0"); f("SetRecordBackup", Value=""); f("SetRecordSpill", Value="off")
f("SetOutputOrientation", Value=rec()["name"] + ",0"); time.sleep(0.5)

f("StreamingSetURL", Value="rtmp://127.0.0.1:1/live"); f("StreamingSetKey", Value="qckey1234")
f("StartStreaming"); time.sleep(2)
for fn, v in [("StreamingSetURL", "rtmp://127.0.0.1:2/live"), ("StreamingSetKey", "next5678"), ("StreamingSetUsername", "u"),
              ("StreamingSetPassword", "pass1234"), ("StreamingSetVerifyTLS", "Off")]:
    check(not refused(f(fn, Value=v)), fn + " accepted while streaming")
check("qckey1234" not in get(A).decode(), "the running key is not shown")
f("StopStreaming"); time.sleep(2)

f("SetMultiCorder", Input=blue, Value="On"); f("StartMultiCorder"); time.sleep(3)
check(not refused(f("SetMultiCorder", Input=red, Value="On")), "SetMultiCorder accepted while MultiCorder records")
f("StopMultiCorder"); time.sleep(3)
print("FAILURES:", fails)
sys.exit(1 if fails else 0)
