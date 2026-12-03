"""Video Cue playlists, groups, pause and switch settings against a running HongMix (API on 8088):
python3 tests/videocue/app_test.py <4 s clip>. Start HongMix with an empty project (back up last-session.bmix first)."""
import sys, time, urllib.request, urllib.parse, urllib.error, xml.etree.ElementTree as ET

A = "http://127.0.0.1:8088/api/"
CLIP = sys.argv[1]
fails = 0


def f(fn, **q):
    q["Function"] = fn
    try:
        return urllib.request.urlopen(A + "?" + urllib.parse.urlencode(q), timeout=10).read().decode()
    except urllib.error.HTTPError as e:
        return "ERR " + e.read().decode()


def vc():
    return ET.fromstring(urllib.request.urlopen(A, timeout=10).read()).find("hmVideoCue")


def check(ok, msg):
    global fails
    print(("ok   " if ok else "FAIL ") + msg)
    fails += 0 if ok else 1


def rem():
    r = vc().get("remaining")
    return float(r) if r else None


f("AddInput", Value="VideoCue|"); time.sleep(1)
for _ in range(3):
    f("VideoCueAdd", Value=CLIP)
time.sleep(0.5)
check(len(vc().findall("cue")) == 3, "three cues in the first list")

# Pause / play
f("VideoCueSelect", Value="1"); f("VideoCueGo"); time.sleep(1.2)
check(vc().get("live") == "1", "cue 1 live")
check(f("VideoCuePause").startswith("Function completed"), "VideoCuePause")
time.sleep(0.3); r1 = rem(); time.sleep(1.2); r2 = rem()
check(vc().get("paused") == "True" and r1 is not None and abs(r1 - r2) < 0.15, f"paused: time stands still ({r1} → {r2})")
f("VideoCuePause"); time.sleep(1.0); r3 = rem()
check(vc().get("paused") == "False" and r3 is not None and r3 < r2 - 0.5, f"playing again: time runs ({r2} → {r3})")
check(vc().get("live") == "1", "a pause is not the end of the cue")

# A second playlist while cue 1 plays
f("VideoCueListAdd", Value="Pauze"); time.sleep(0.3)
v = vc()
check(v.get("list") == "2" and v.get("listName") == "Pauze" and len(v.findall("list")) == 2, "VideoCueListAdd: list 2 'Pauze' shown")
check(rem() is not None and v.get("live") == "", "cue from list 1 plays on (not in the shown list)")
f("VideoCueAdd", Value=CLIP); time.sleep(0.3)
f("VideoCueGo"); time.sleep(0.8)
check(vc().get("live") == "1" and len(vc().findall("cue")) == 1, "GO in list 2: its cue live")
f("VideoCueList", Value="1"); time.sleep(0.3)
check(vc().get("list") == "1" and len(vc().findall("cue")) == 3, "back to list 1 (three cues)")

# Group with play-through
f("VideoCuePanic"); time.sleep(0.3)
check(f("VideoCueGroupAdd", Value="Ads,1-2").startswith("Function completed"), "VideoCueGroupAdd Ads,1-2")
cues = vc().findall("cue")
check([c.get("group") for c in cues] == ["Ads", "Ads", ""], f"cues 1-2 in group Ads ({[c.get('group') for c in cues]})")
f("VideoCueGroupGo", Value="Ads"); time.sleep(1.0)
check(vc().get("live") == "1", "group GO: its first cue")
t0 = time.time()
while vc().get("live") == "1" and time.time() - t0 < 7:
    time.sleep(0.2)
check(vc().get("live") == "2", f"play-through: cue 2 started by itself after {time.time() - t0:.1f} s")
t0 = time.time()
while time.time() - t0 < 6:
    time.sleep(0.3)
check(vc().get("live") == "2", "the group's last cue holds (its own end action), cue 3 not started")

# Leaving Program: pause, and play on when back
f("VideoCuePanic"); time.sleep(0.3)
f("VideoCueSwitch", Value="leave,pause")
inputs = ET.fromstring(urllib.request.urlopen(A, timeout=10).read()).find("inputs")
vcin = [i.get("number") for i in inputs if i.get("type") == "VideoCue" or "Video Cue" in (i.get("title") or "")][0]
f("CutDirect", Input=vcin); f("VideoCueSelect", Value="3"); f("VideoCueGo"); time.sleep(1.0)
others = [i.get("number") for i in inputs if i.get("number") != vcin]
if others:
    f("CutDirect", Input=others[0]); time.sleep(0.6)
    check(vc().get("paused") == "True", "left Program: paused")
    f("CutDirect", Input=vcin); time.sleep(0.6)
    check(vc().get("paused") == "False", "back on Program: plays on")
else:
    f("AddInput", Value="Colour|#000000"); time.sleep(0.5)
    inputs = ET.fromstring(urllib.request.urlopen(A, timeout=10).read()).find("inputs")
    other = [i.get("number") for i in inputs if i.get("number") != vcin][0]
    f("CutDirect", Input=other); time.sleep(0.6)
    check(vc().get("paused") == "True", "left Program: paused")
    f("CutDirect", Input=vcin); time.sleep(0.6)
    check(vc().get("paused") == "False", "back on Program: plays on")
f("VideoCuePanic")

# Save the list as a file and load it again (as in another production): a new tab with the same cues and group
import os, tempfile
path = os.path.join(tempfile.mkdtemp(), "show.hmcues")
f("VideoCueList", Value="1")
check(f("VideoCueListSave", Value=path).startswith("Function completed") and os.path.exists(path), "VideoCueListSave writes the file")
n_lists = len(vc().findall("list"))
check(f("VideoCueListLoad", Value=path).startswith("Function completed"), "VideoCueListLoad")
v = vc()
check(len(v.findall("list")) == n_lists + 1 and v.get("list") == str(n_lists + 1), "loaded as a new tab, shown")
check([c.get("group") for c in v.findall("cue")] == ["Ads", "Ads", ""], "same cues and group in the loaded list")
check(f("VideoCueListLoad", Value="/nonexistent.hmcues").startswith("ERR"), "a missing file is refused")
print("FAILURES:", fails)
