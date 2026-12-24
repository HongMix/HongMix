#!/usr/bin/env python3
"""3.0.3 Replay soak: four cameras record for N minutes, each with another sound (own, another input, Master, none / own for "base");
every 2.5 min the last 20 s are exported from all four angles and measured (right tone, longest silence), one camera's sound is
switched, and the picture / sound losses the app counts are read. Channel B is on a 60 s Delay all the time.
Usage: qc303_replay_soak.py <minutes> <out dir> [base]     base = no sound chosen: must run on 3.0.2 too, for the comparison"""
import glob, json, os, re, subprocess, sys, time, uuid
import array, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api
MIN = float(sys.argv[1]); BASE = "base" in sys.argv[3:]
OUT = os.path.abspath(sys.argv[2]); os.makedirs(OUT, exist_ok=True)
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
S = FAKE + "/Library/Application Support/HongMix/last-session.bmix"
os.makedirs(os.path.dirname(S), exist_ok=True)
import shutil
buf = OUT + "/buffer"; shutil.rmtree(buf, ignore_errors=True); os.makedirs(buf)
ins = [{"id": U[k], "kind": "media", "name": f"Cam{k+1}", "url": clips[k], "loop": True} for k in range(4)]
ins += [{"id": U[4], "kind": "replay", "name": "Replay A", "replayChannel": 0}, {"id": U[5], "kind": "replay", "name": "Replay B", "replayChannel": 1}]
rp = {"cameraIDs": U[:4], "folder": buf, "maxGB": 20, "formatRev": 2, "delayMode": [False, True], "delaySeconds": [0, 60], "delayUnits": [0, 0]}
want = ["1", "2", "3", "4"]
if not BASE: rp["cameraAudio"] = ["", U[2], "bus:0", "none"]; want = ["1", "3", "1", "-"]
json.dump({"version": 4, "formatID": "1080p5994", "programIndex": 0, "inputs": ins, "outputs": [], "replay": rp}, open(S, "w"))
exp = OUT + "/clips"; shutil.rmtree(exp, ignore_errors=True); os.makedirs(exp)
tlib.defaults_write("replayExportOptions", "data", json.dumps({"aspect": 0, "cropX": .5, "allAngles": True, "speed": 0, "pad": 0, "codec": "h264", "folder": exp}).encode().hex())
if os.environ.get("OWNCLOCK") == "1": tlib.defaults_write("audioOwnClock", "bool", "true")
assert tlib.launch(), "the QC copy did not start"
for k in range(4): api("Play", input=str(k + 1))
r = api("ReplayStartRecording"); rec("recording starts", r[0] == 200, r)
def lost():
    x = tlib.state()
    g = lambda p: (re.search(p, x) or [0, "?"])[1]
    return {"dropped": g(r'<renderStats [^>]*dropped="(\d+)"'), "maxMs": g(r'<renderStats [^>]*maxMs="([\d.]+)"'), "framesLost": sum(int(v) for v in re.findall(r'framesLost="(\d+)"', x))}
t0 = time.time(); round_ = 0; order = [("4", "4"), ("Own", "1"), ("Cam2", "2"), ("none", "-"), ("Master", "1"), ("Own", "1")]
time.sleep(30)
while time.time() - t0 < MIN * 60:
    round_ += 1
    m = api("ReplayMarkInOut", value="20"); f = export(f"round {round_}")
    H = [heard(pcm(p)) for p in f]
    ok = len(H) == 4 and all(set(h[1:-1]) == {want[k]} for k, h in enumerate(H))
    rec(f"round {round_} ({(time.time()-t0)/60:.1f} min): every camera has its own chosen sound", ok, "" if ok else H)
    if len(f) == 4:
        q = [quiet_ms(pcm(p)[4800:-4800]) for k, p in enumerate(f) if want[k] != "-"]
        rec(f"round {round_}: no gap", max(q) <= 2, f"longest silence {q} ms")
    for p in f: os.remove(p)
    print("   ", lost(), flush=True)
    if not tlib.alive(): rec("app alive", False); break
    if not BASE:
        w = order[(round_ - 1) % len(order)]
        if w[0] == "4": w = ("Cam4", "4")
        a = api("ReplayCameraSound", value="1", value2=w[0]); want[0] = w[1]
        if a[0] != 200: rec("sound switched", False, a)
    left = t0 + MIN * 60 - time.time(); time.sleep(max(25, min(120, left)) if left > 0 else 0)
l = lost(); rec("nothing lost: Program pictures, recordings", l["dropped"] == "0" and l["framesLost"] == 0, l)
tlib.quit_app(); time.sleep(2)
if os.environ.get("OWNCLOCK") == "1": tlib.defaults_write("audioOwnClock", "bool", "false")
rec("no crash", not tlib.crashes(), tlib.crashes())
shutil.rmtree(buf, ignore_errors=True)
print(f"replay soak: {bad} FAIL"); sys.exit(bad > 0)
