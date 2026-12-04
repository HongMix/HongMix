"""Output orientation against a running HongMix (empty project with one record output):
python3 tests/orientation/app_test.py <folder>. Records a portrait, mirrored picture and checks size and corners."""
import sys, os, time, glob, subprocess, json, urllib.request, urllib.parse, urllib.error, xml.etree.ElementTree as ET
A = "http://127.0.0.1:8088/api/"; OUT = sys.argv[1]; fails = 0
def f(fn, **q):
    q["Function"] = fn
    try: return urllib.request.urlopen(A + "?" + urllib.parse.urlencode(q), timeout=10).read().decode()
    except urllib.error.HTTPError as e: return "ERR " + e.read().decode()
def st(): return ET.fromstring(urllib.request.urlopen(A, timeout=10).read())
def check(ok, m):
    global fails; print(("ok   " if ok else "FAIL ") + m); fails += 0 if ok else 1
def record(name):
    folder = os.path.expanduser("~/Movies/HongMix"); t0 = time.time()
    f("StartRecording"); time.sleep(2.5); f("StopRecording"); time.sleep(2)
    files = sorted([p for p in glob.glob(folder + "/HongMix_*") if os.path.isfile(p) and os.path.getmtime(p) > t0], key=os.path.getmtime)
    p = files[-1]
    info = json.loads(subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height", "-of", "json", p], capture_output=True, text=True).stdout)["streams"][0]
    png = f"{OUT}/{name}.png"
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-ss", "1", "-i", p, "-frames:v", "1", "-vf", "scale=2:2:flags=area", "-pix_fmt", "rgb24", "-f", "rawvideo", png])
    px = open(png, "rb").read()
    for x in files: os.remove(x)
    return info["width"], info["height"], px
# a picture with a known corner: the top-left quarter red, the rest black (tests/orientation/quad.png, made by ffmpeg)
quad = OUT + "/quad.png"
if not os.path.exists(quad):
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "color=black:s=1920x1080", "-vf",
                    "drawbox=x=0:y=0:w=960:h=540:color=red:t=fill", "-frames:v", "1", quad])
f("AddInput", Value="Image|" + quad); time.sleep(1.5)
f("CutDirect", Input=str(len(st().find("inputs")))); time.sleep(0.5)      # the test picture on Program
def red(px, i): return px[i * 3] > 150 and px[i * 3 + 1] < 80     # quarter i: 0 top-left, 1 top-right, 2 bottom-left, 3 bottom-right
recs = [o.get("name") for o in st().iter("output") if o.get("kind") == "record"]
if not recs:
    print("needs a record output"); sys.exit(1)
rec = recs[0]
w0, h0, px0 = record("plain")
check(w0 > h0 and red(px0, 0) and not red(px0, 1), f"unturned: landscape {w0}x{h0}, red top left")
check(f("SetOutputOrientation", Value=rec + ",90").startswith("Function completed"), "SetOutputOrientation 90"); time.sleep(0.3)
w1, h1, px1 = record("rot90")
check((w1, h1) == (h0, w0), f"90°: portrait {w1}x{h1}")
check(red(px1, 1) and not red(px1, 0), "90° clockwise: the red quarter is now top right")
f("SetOutputOrientation", Value=rec + ",0,h"); time.sleep(0.3)
w2, h2, px2 = record("mirror")
check((w2, h2) == (w0, h0) and red(px2, 1) and not red(px2, 0), "mirror horizontal: landscape, red quarter top right")
f("SetOutputOrientation", Value=rec + ",270,v"); time.sleep(0.3)
w3, h3, px3 = record("rot270v")
check((w3, h3) == (h0, w0) and red(px3, 0), "270° + mirror vertical: portrait, red quarter top left")
f("SetOutputOrientation", Value=rec + ",0")
print("FAILURES:", fails)
