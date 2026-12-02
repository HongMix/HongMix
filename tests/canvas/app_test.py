"""Canvas size against a running HongMix (project with one record output): python3 tests/canvas/app_test.py <folder>"""
import sys, os, time, glob, subprocess, json, urllib.request, urllib.parse, urllib.error, xml.etree.ElementTree as ET
A = "http://127.0.0.1:8088/api/"; OUT = sys.argv[1]; fails = 0
def f(fn, **q):
    q["Function"] = fn
    try: return urllib.request.urlopen(A + "?" + urllib.parse.urlencode(q), timeout=20).read().decode()
    except urllib.error.HTTPError as e: return "ERR " + e.read().decode()
def st(): return ET.fromstring(urllib.request.urlopen(A, timeout=10).read())
def check(ok, m):
    global fails; print(("ok   " if ok else "FAIL ") + m); fails += 0 if ok else 1
def record():
    folder = os.path.expanduser("~/Movies/HongMix"); t0 = time.time()
    f("StartRecording"); time.sleep(2.5); f("StopRecording"); time.sleep(2)
    files = sorted([p for p in glob.glob(folder + "/HongMix_*") if os.path.isfile(p) and os.path.getmtime(p) > t0], key=os.path.getmtime)
    p = files[-1]
    info = json.loads(subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height,r_frame_rate",
                                      "-of", "json", p], capture_output=True, text=True).stdout)["streams"][0]
    for x in files: os.remove(x)
    return info["width"], info["height"], info["r_frame_rate"]
f("AddInput", Value="Colour|bars"); time.sleep(1)
start = st().findtext("format")
for wh, fr, label in [("1080x1920", "25/1", "Vertical 9:16"), ("640x480", "30/1", "VGA 4:3"), ("1600x900", "50/1", "custom 1600x900")]:
    r = f("SetCanvas", Value=f"{wh}@{fr}"); time.sleep(2)
    check(r.startswith("Function completed"), f"SetCanvas {wh}@{fr}: {r[:40]}")
    w, h, rate = record()
    W, H = map(int, wh.split("x"))
    check((w, h) == (W, H) and rate == fr, f"{label}: recording {w}x{h} at {rate}")
    check(st().findtext("format") is not None, f"{label}: the engine runs (XML format {st().findtext('format')})")
f("SetCanvas", Value="1921x1081@25/1"); time.sleep(2)
check(st().findtext("format").startswith("1080p 25"), f"odd size made even and found as the classic preset ({st().findtext('format')})")
f("StartRecording"); time.sleep(1)
check(f("SetCanvas", Value="1280x720").startswith("ERR"), "refused while recording"); f("StopRecording"); time.sleep(2)
for x in glob.glob(os.path.expanduser("~/Movies/HongMix") + "/HongMix_*"):
    if os.path.getmtime(x) > time.time() - 30: os.remove(x)
print("FAILURES:", fails)
