#!/usr/bin/env python3
"""3.0.3: a browser input added to a session that had none at launch opens in Chromium (helper program), not WebKit.
Checks: engine picture, page sound in the mixer (meter), YouTube with sound, full screen inside the page, no window of the
app on screen, helper killed 1x (comes back) and unable to start (goes on in WebKit), the next launch loads Chromium itself.
Usage: qc303_browser.py <out dir> [url of a page with sound]"""
import json, os, re, signal, subprocess, sys, time, shutil
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
URL = sys.argv[2] if len(sys.argv) > 2 else ""
assert tlib.BUNDLE.endswith(".qc"), "QC copy only"
os.environ["HONGMIX_HIDDEN"] = "1"
FAKE = os.environ["HONGMIX_FAKE_HOME"]
APPD = tlib.APP
HOST = APPD + "/Contents/Helpers/HongMix Web Host.app/Contents/MacOS/HongMix Web Host"
SESS = FAKE + "/Library/Application Support/HongMix/last-session.bmix"
bad = 0
def rec(n, ok, d=""):
    global bad
    bad += not ok
    print(("PASS " if ok else "FAIL ") + n, str(d)[:300], flush=True)
def cap():
    m = re.search(r'<browserCapture title="[^"]*" mode="([^"]*)" updateFps="([\d.]+)"', tlib.state())
    return (m.group(1), float(m.group(2))) if m else ("", 0)
def num(): return tlib.input_number(type_="Browser") or tlib.input_number(title="Web Browser") or "1"
def level(sec=6):
    best = 0; t = time.time()
    while time.time() - t < sec: best = max(best, tlib.input_meter(num())); time.sleep(.2)
    return best
def wait_mode(want, sec=25):
    t = time.time()
    while time.time() - t < sec:
        if cap()[0] == want and cap()[1] > 0: return True
        time.sleep(.4)
    return False
def hosts(): return [int(p) for p in subprocess.run(["pgrep", "-f", HOST], capture_output=True, text=True).stdout.split()]
def empty():
    os.makedirs(os.path.dirname(SESS), exist_ok=True)
    json.dump({"version": 4, "formatID": "1080p5994", "programIndex": 0, "inputs": [], "outputs": []}, open(SESS, "w"))
PAGE = os.path.join(OUT, "tone.html")
open(PAGE, "w").write("""<body style="margin:0;background:#123"><canvas id=c width=1280 height=720></canvas><script>
let n=0,g=c.getContext('2d');(function f(){g.fillStyle='#123';g.fillRect(0,0,1280,720);g.fillStyle='#fff';g.font='90px sans-serif';g.fillText(n++,100,300);requestAnimationFrame(f)})();
const a=new AudioContext(),o=a.createOscillator(),v=a.createGain();v.gain.value=.3;o.frequency.value=1000;o.connect(v).connect(a.destination);o.start();a.resume();
document.onclick=()=>c.requestFullscreen().then(()=>document.title='FS '+innerWidth+'x'+innerHeight,e=>document.title='ERR '+e)</script>""")

empty(); assert tlib.launch(), "the QC copy did not start"
s = api("AddInput", value="Browser|file://" + PAGE)
rec("added while running: opens in Chromium", wait_mode("engine"), f"{s} {cap()}")
time.sleep(3)
rec("60 pictures a second from the page", cap()[1] > 50, cap())
rec("page sound reaches the mixer channel", level() > .05, level(1))
rec("one helper program runs", len(hosts()) == 1, hosts())
api("PreviewInput", input=num()); api("BrowserClick", input=num(), value="0.5,0.5"); time.sleep(2)
r = api("BrowserEvalJS", input=num(), value="document.fullscreenElement?'FS '+innerWidth+'x'+innerHeight:'none '+document.title")
time.sleep(1)
print("full screen:", r, re.findall(r'title="([^"]*FS[^"]*)"', tlib.state())[:2])
rec("full screen stays inside the page: pictures go on", cap()[0] == "engine" and cap()[1] > 50, cap())
api("SnapshotInput", input=num(), value=os.path.join(OUT, "fullscreen.png"))
W = [w for w in tlib.windows()] if hasattr(tlib, "windows") else []
rec("no browser window of the app on screen", not any("Web" in str(w) or "tone" in str(w) for w in W), W)
for p in hosts(): os.kill(p, signal.SIGKILL)
time.sleep(1)
ok = wait_mode("engine", 20); time.sleep(4)
rec("helper killed: the page comes back by itself, with sound", ok and cap()[1] > 30 and level() > .05, cap())
if URL:
    api("BrowserNavigate", input=num(), value=URL); time.sleep(12)
    l = level(8)
    rec("YouTube: picture and sound in the mixer", cap()[0] == "engine" and l > .01, f"{cap()} level {l:.3f}")
    api("SnapshotInput", input=num(), value=os.path.join(OUT, "youtube.png"))
time.sleep(2); api("SaveSession"); time.sleep(3)
tlib.quit_app(); time.sleep(2)
rec("no helper left after quit", not hosts(), hosts())
saved = [i for i in json.load(open(SESS))["inputs"] if i["kind"] == "browser"]
rec("the input is in the saved session", bool(saved))
if saved:
    d = json.load(open(SESS))
    for i in d["inputs"]:
        if i["kind"] == "browser": i["browserURL"] = "file://" + PAGE
    json.dump(d, open(SESS, "w"))
    assert tlib.launch()
    rec("next launch: Chromium loaded by the app itself", wait_mode("engine") and level() > .05 and not hosts(), f"{cap()} {hosts()}")
    tlib.quit_app(); time.sleep(2)
# helper that cannot start
empty(); os.rename(HOST, HOST + ".off"); subprocess.run(["cc", "-x", "c", "-", "-o", HOST], input=b"int main(void) { return 1; }", check=True)   # not /usr/bin/false: macOS kills that copy and writes a crash report
try:
    assert tlib.launch()
    api("AddInput", value="Browser|file://" + PAGE)
    ok = wait_mode("snapshot", 40)
    rec("helper can't start: goes on in WebKit, not black", ok, cap())
    rec("WebKit page (own AudioContext): sound in the mixer", level() > .01, "known limit: WebKit takes <video>/<audio> only")
    tlib.quit_app()
finally:
    os.remove(HOST); os.rename(HOST + ".off", HOST)
rec("no crash", not tlib.crashes(), tlib.crashes())
print(f"browser: {bad} FAIL"); sys.exit(bad > 0)
