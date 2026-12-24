#!/usr/bin/env python3
"""3.0.3 Replay: the sound recorded with each camera (own / other input / Master / bus / none), switched while recording, and
IN / OUT / name of a saved clip changed afterwards. Four clips with one tone each (500, 1000, 1500, 2000 Hz); exports are
measured: which tone, and no gap where the sound was switched.
Usage: qc303_replay_sound.py <out dir>   (OWNCLOCK=1: with audio on its own clock)"""
import glob, json, os, re, subprocess, sys, time, uuid
import array, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api
OUT = os.path.abspath(sys.argv[1]); os.makedirs(OUT, exist_ok=True)
assert tlib.BUNDLE.endswith(".qc"), "QC copy only"
os.environ["HONGMIX_HIDDEN"] = "1"
FAKE = os.environ["HONGMIX_FAKE_HOME"]
FF = next(p for p in ("/opt/homebrew/opt/ffmpeg-full/bin/ffmpeg", "/opt/homebrew/bin/ffmpeg") if os.path.exists(p))
TONE = [500, 1000, 1500, 2000]
U = [str(uuid.uuid4()).upper() for _ in range(6)]
bad = 0
def rec(n, ok, d=""):
    global bad
    bad += not ok
    print(("PASS " if ok else "FAIL ") + n, str(d)[:400], flush=True)
clips = []
for k, f in enumerate(TONE):
    p = f"{OUT}/tone{f}.mov"; clips.append(p)
    if not os.path.exists(p):
        subprocess.run([FF, "-loglevel", "error", "-y", "-f", "lavfi", "-i", f"testsrc2=s=1280x720:r=30,hue=h={k*80}", "-f", "lavfi",
                        "-i", f"sine=f={f}:r=48000", "-t", "120", "-c:v", "h264_videotoolbox", "-b:v", "3M", "-c:a", "pcm_s16le", "-ac", "2", p], check=True)
S = FAKE + "/Library/Application Support/HongMix/last-session.bmix"
os.makedirs(os.path.dirname(S), exist_ok=True)
buf = OUT + "/buffer"; os.makedirs(buf, exist_ok=True)
ins = [{"id": U[k], "kind": "media", "name": f"Cam{k+1}", "url": clips[k], "loop": True} for k in range(4)]
ins.append({"id": U[4], "kind": "replay", "name": "Replay A", "replayChannel": 0})
json.dump({"version": 4, "formatID": "1080p30", "programIndex": 0, "inputs": ins, "outputs": [],
           "replay": {"cameraIDs": U[:4], "folder": buf, "maxGB": 5, "formatRev": 2, "cameraAudio": ["", U[2], "bus:0", "none"]}}, open(S, "w"))
if os.environ.get("OWNCLOCK") == "1": tlib.defaults_write("audioOwnClock", "bool", "true")
exp = OUT + ("/clips-own" if os.environ.get("OWNCLOCK") == "1" else "/clips"); os.makedirs(exp, exist_ok=True)
for f in glob.glob(exp + "/*"): os.remove(f)
opt = json.dumps({"aspect": 0, "cropX": .5, "allAngles": True, "speed": 0, "pad": 0, "codec": "h264", "folder": exp}).encode().hex()
tlib.defaults_write("replayExportOptions", "data", opt)
assert tlib.launch(), "the QC copy did not start"
for k in range(4): api("Play", input=str(k + 1))
print("start", api("ReplayStartRecording"))
time.sleep(10)
t0 = time.time()
r = [api("ReplayCameraSound", value="1", value2="Cam4")]
time.sleep(5); r.append(api("ReplayCameraSound", value="1", value2="Own"))
time.sleep(1); api("ReplayCameraSound", value="1", value2="none"); time.sleep(4)
api("ReplayCameraSound", value="1", value2="Own"); time.sleep(3)
rec("sound choices accepted", all(x[0] == 200 for x in r), r)
bads = [api("ReplayCameraSound", value=a, value2=b) for a, b in (("5", "Own"), ("1", "nothing-like-this"), ("1", "Replay A"))]
rec("wrong camera, unknown input and a Replay channel are refused", all(b[0] != 200 for b in bads), bads)
api("ReplayMarkInOut", value="20"); time.sleep(1)
def export(tag, n=None):
    before = set(glob.glob(exp + "/*.m*")); a = api("ReplayExportLastEvent", value="horizontal"); t = time.time()
    while time.time() - t < 90:
        time.sleep(1)
        if 'exporting="0"' in tlib.state() and time.time() - t > 3: break
    new = sorted(set(glob.glob(exp + "/*.m*")) - before); print(tag, a, [os.path.basename(x) for x in new]); return new
def pcm(p):
    b = subprocess.run([FF, "-loglevel", "error", "-i", p, "-ac", "1", "-ar", "48000", "-f", "s16le", "-"], capture_output=True).stdout
    a = array.array("h"); a.frombytes(b[:len(b) // 2 * 2]); return a
def power(a, i, n, f):
    c = 2 * math.cos(2 * math.pi * f / 48000); s1 = s2 = 0.0
    for x in a[i:i + n]: s1, s2 = x + c * s1 - s2, s1
    return math.sqrt(max(0, s1 * s1 + s2 * s2 - c * s1 * s2)) / n * 2 / 32768
def heard(a, step=4800):
    out = []
    for i in range(0, len(a) - 960, step):
        p = [power(a, i, 960, f) for f in TONE]; m = max(p)
        out.append("-" if m < .002 else str(p.index(m) + 1))
    return "".join(out)
def quiet_ms(a):       # longest silence, 1 ms steps
    best = run = 0
    for i in range(0, len(a) - 48, 48):
        run = run + 1 if max(abs(x) for x in a[i:i + 48]) < 40 else 0; best = max(best, run)
    return best
files = export("angles")
rec("four angle files", len(files) == 4, files)
if len(files) == 4:
    A = [pcm(f) for f in files]; H = [heard(a) for a in A]
    for k, h in enumerate(H): print(f"CAM {k+1}: {h}")
    rec("CAM 1: own → Cam 4 → own → none → own", re.fullmatch(r"1*4{40,60}1{5,15}-{30,50}1+", H[0][1:-1]) is not None, H[0])
    rec("CAM 2 has the sound of input 3 all the time", set(H[1][1:-1]) == {"3"}, H[1])
    rec("CAM 3 has Master (Program = Cam1) all the time", set(H[2][1:-1]) == {"1"}, H[2])
    rec("CAM 4 (none) is silent", set(H[3]) == {"-"}, H[3])
    q = [quiet_ms(a[4800:-4800]) for a in A[1:3]]
    rec("no gap in the other cameras while CAM 1 was switched", max(q) <= 2, f"longest silence {q} ms")
# clip points and name
def dur(p): return float(subprocess.run([FF[:-6] + "ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", p], capture_output=True, text=True).stdout or 0)
d0 = dur(files[0]) if files else 0
a = [api("ReplayTrimIn", value="2"), api("ReplayTrimOut", value="-3"), api("ReplaySetEventName", value="골 장면 / Goal")]
rec("IN +2 s, OUT −3 s, name", all(x[0] == 200 for x in a), a)
f2 = export("trimmed"); d1 = dur(f2[0]) if f2 else 0
rec("the export is 5 s shorter", abs(d0 - d1 - 5) < .1, f"{d0:.2f} → {d1:.2f}")
w = [api("ReplayTrimIn", value="500"), api("ReplayTrimOut", value="99999"), api("ReplayTrimIn", value="abc")]
rec("IN after OUT, not recorded, no number: refused", all(x[0] != 200 for x in w), w)
api("RemoveInput", input="3"); time.sleep(2)
rec("an input that gave the sound is removed: the app goes on", tlib.alive() and 'recording="True"' in tlib.state())
x = tlib.state(); m = re.search(r"<renderStats [^>]*>", x); print(m.group(0)[:200] if m else "")
tlib.quit_app(); time.sleep(2)
d = json.load(open(S)).get("replay", {}); print("saved cameraAudio", d.get("cameraAudio"))
rec("no crash", not tlib.crashes(), tlib.crashes())
if os.environ.get("OWNCLOCK") == "1": tlib.defaults_write("audioOwnClock", "bool", "false")
print(f"replay sound: {bad} FAIL"); sys.exit(bad > 0)
