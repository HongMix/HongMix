#!/usr/bin/env python3
"""3.0.2 integrated night soak (hidden QC copy, fake home, caffeinate). Same project for both modes:
CAM1 / CAM2 code clips, Replay A / B, a MultiLayout (box 1 = CAM1) + a virtual copy of CAM1, REC (MOV) and
RTMP to a local ffmpeg listener.
  all  (3.0.2): Simple Delay on A (5 s) on Program, B = replay; CC (translation) on REC + RTMP with a caption
        line every 2.5 s; MultiLayout "Animate on air"; Replay window open on the Monitor tab; Remote Guests call
        with the WebKit return feed (#144) in a random test room (no guest, closed at the end); every 30 s a CUT
        to the MultiLayout and back after 6 s; every 2 min a Replay B mark + play.
  base (3.0.1 258): the same project and actions without what 3.0.1 doesn't have (no delay, CC, #144).
Every 30 s: render (dropped, avg / max ms, UI stall), CPU, memory, outputs. Afterwards: received files scanned
for video timestamp gaps; memory slope over the run (leak check: MB per hour after the first 10 min).
Usage: qc302_soak_all.py all|base <minutes> <cam1.mp4> <cam2.mp4> <out-dir>"""
import json, os, re, shutil, subprocess, sys, threading, time, uuid
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
sys.path.insert(0, tlib.REPO + "/scripts/stress")
import hongmix_stress as hs
from tlib import api

MODE, MINUTES, C1, C2, OUTD = sys.argv[1], float(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
ALL = MODE == "all"
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
assert os.environ.get("HONGMIX_HIDDEN") == "1", "hidden launch only"
FAKE = os.environ["HONGMIX_FAKE_HOME"]
BREW = os.environ.get("HOMEBREW_PREFIX", "/opt/homebrew")
FF = next((p for p in (BREW + "/opt/ffmpeg-full/bin/ffmpeg", BREW + "/opt/ffmpeg/bin/ffmpeg") if os.access(p, os.X_OK)), "ffmpeg")
FP = FF[:-6] + "ffprobe"
D = os.path.join(OUTD, MODE); shutil.rmtree(D, ignore_errors=True)
for sub in ("rec", "replay"): os.makedirs(os.path.join(D, sub))
PORT = 19354
LOG = os.path.join(D, "samples.jsonl")
S = os.path.join(FAKE, "Library/Application Support/HongMix/last-session.bmix")
os.makedirs(os.path.dirname(S), exist_ok=True)
U = [str(uuid.uuid4()).upper() for _ in range(4)]

if ALL:
    data = json.dumps({"language": "ko-KR", "translateTo": "en"}).encode().hex()
    subprocess.run(["defaults", "write", B, "captionSettings", "-data", data])
    subprocess.run(["defaults", "write", B, "remoteGuestsEnabled", "-bool", "true"])
    subprocess.run(["defaults", "write", B, "guestReturnWebKit", "-bool", "true"])
    subprocess.run(["defaults", "write", B, "chromiumAlwaysPreload", "-bool", "true"])
subprocess.run(["defaults", "write", B, "replayMonitorTab", "-bool", "true"])


def project():
    inputs = [{"id": U[0], "kind": "media", "name": "CAM1", "url": C1, "loop": True},
              {"id": U[1], "kind": "media", "name": "CAM2", "url": C2, "loop": True},
              {"id": U[2], "kind": "replay", "name": "Replay A", "replayChannel": 0},
              {"id": U[3], "kind": "replay", "name": "Replay B", "replayChannel": 1}]
    replay = {"cameraIDs": [U[0], U[1], "", ""], "folder": os.path.join(D, "replay"), "maxGB": 0, "autoDelete": True,
              "formatRev": 2, "delayMode": [ALL, False], "delaySeconds": [5, 0], "delayUnits": [0, 0]}
    rec = {"kind": "record", "name": "REC", "recordFolder": os.path.join(D, "rec"), "recordContainer": "mov",
           "videoCodec": "h264", "videoKbps": 6000, "splitMinutes": 0}
    st = {"kind": "stream", "name": "RTMP", "proto": "rtmp", "platformID": "", "rtmpServer": f"rtmp://127.0.0.1:{PORT}/live",
          "streamKey": "soak", "videoKbps": 4000}
    if ALL:
        for o in (rec, st): o.update({"ccEnabled": True, "ccSource": "translation"})
    json.dump({"version": 4, "formatID": "1080p30", "programIndex": 2 if ALL else 0, "inputs": inputs,
               "outputs": [rec, st], "replay": replay}, open(S, "w"))


# 1) project + MultiLayout set up through the API, then "Animate on air" in the saved session
project()
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
time.sleep(3)
api("AddInput", value="MultiLayout|ML"); time.sleep(1)                       # input 5
api("CreateVirtualInput", input="1"); time.sleep(1)                          # input 6 = copy of CAM1
api("MultiLayoutBoxInput", input="5", value="1,1"); api("MultiLayoutBoxInput", input="5", value="2,2")
api("MultiLayoutScene", input="5", value="1"); time.sleep(1)
tlib.quit_app(); time.sleep(3)
p = json.load(open(S))
for i in p["inputs"]:
    if i.get("multiLayout") is not None: i["multiLayout"]["animateOnAir"] = True
json.dump(p, open(S, "w"))

# 2) the run
recv = os.path.join(D, "rtmp-recv.flv")
lis = subprocess.Popen([FF, "-v", "error", "-y", "-listen", "1", "-i", f"rtmp://127.0.0.1:{PORT}/live/soak", "-c", "copy", "-f", "flv", recv],
                       stdin=subprocess.DEVNULL)
time.sleep(1)
assert tlib.launch(), "launch failed"
time.sleep(4)
pid = tlib.pid()[0]
caf = subprocess.Popen(["caffeinate", "-i", "-w", str(pid)])
api("OpenWindow", value="replay"); time.sleep(1)
api("ReplayStartRecording"); time.sleep(1)
if ALL:
    api("TestCaptionLine", value="clear")
    api("GuestCallStart")
api("StartRecording"); api("StartStreaming"); time.sleep(2)
stop = threading.Event()
cap = {"last": "", "n": 0}
def feeder():
    while not stop.wait(2.5):
        cap["n"] += 1
        cap["last"] = api("TestCaptionLine", value=f"x|Soak line {cap['n']}: captions keep coming every two and a half seconds.")[1]
def actions():
    k = 0
    pgm = "3" if ALL else "1"
    while not stop.wait(30):
        k += 1
        api("CutDirect", input="5")
        if stop.wait(6): break
        api("CutDirect", input=pgm)
        if k % 4 == 0:                                   # every 2 min: Replay B mark in / out, play, stop
            api("ReplaySelectChannelB"); api("ReplayMarkIn"); time.sleep(3); api("ReplayMarkOut")
            api("ReplayPlayLastEvent"); time.sleep(4); api("ReplayPause"); api("ReplayLive")
            api("ReplaySelectChannelA")
if ALL: threading.Thread(target=feeder, daemon=True).start()
threading.Thread(target=actions, daemon=True).start()
t0 = time.time()
while time.time() - t0 < MINUTES * 60:
    time.sleep(30)
    r = {"t": round((time.time() - t0) / 60, 2)}
    try:
        s = hs.state()
        cpu, rss = hs.proc_stats(pid)
        r.update({"render": s["render"], "cpu": cpu, "rssMB": rss})
        x = tlib.state()
        r["outputs"] = re.findall(r'<outputStats name="([^"]+)" kind="\w+" state="(\w+)"[^>]*stats="([^"]*)"[^>]*reconnects="(\d+)"', x)
        if ALL:
            r["captions"] = cap["last"]
            r["guestReturn"] = api("TestGuestReturn")[1]
            r["delay"] = re.findall(r'<hmReplayDelay ([^>]*)>', x)[:2]
    except Exception as e:
        r["error"] = str(e)
    open(LOG, "a").write(json.dumps(r) + "\n")
    print(json.dumps(r)[:240], flush=True)
stop.set()
if ALL: api("GuestCallStop")
api("StopStreaming"); api("StopRecording"); api("ReplayStopRecording"); time.sleep(10)
alive = tlib.alive()
tlib.quit_app(); caf.terminate(); time.sleep(2)
try: lis.wait(timeout=30)
except subprocess.TimeoutExpired: lis.terminate(); lis.wait(5)
for k in ("captionSettings", "remoteGuestsEnabled", "guestReturnWebKit", "chromiumAlwaysPreload", "replayMonitorTab"):
    subprocess.run(["defaults", "delete", B, k], capture_output=True)


def gaps(path):
    p = subprocess.run([FP, "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts_time", "-of", "csv=p=0", path],
                       capture_output=True, text=True, timeout=3600)
    ts = sorted(float(x) for x in p.stdout.split() if x.replace(".", "", 1).replace("-", "", 1).isdigit())
    d = [b - a for a, b in zip(ts, ts[1:])]
    return {"frames": len(ts), "seconds": round(ts[-1] - ts[0], 1) if ts else 0,
            "gaps>2f": sum(1 for x in d if x > 2.5 / 30), "maxGapMs": round(max(d) * 1000, 1) if d else None}


rows = [json.loads(l) for l in open(LOG) if l.strip()]
ok = [r for r in rows if "render" in r]
mem = [(r["t"], r["rssMB"]) for r in ok if r["t"] >= 10]
slope = None
if len(mem) > 4:
    n = len(mem); mx = sum(t for t, _ in mem) / n; my = sum(m for _, m in mem) / n
    slope = round(sum((t - mx) * (m - my) for t, m in mem) / max(1e-9, sum((t - mx) ** 2 for t, _ in mem)) * 60, 1)
recf = sorted((os.path.join(D, "rec", f) for f in os.listdir(os.path.join(D, "rec"))), key=os.path.getmtime)
summary = {"mode": MODE, "minutes": MINUTES, "alive": alive, "crashes": tlib.crashes(),
           "dropped": (ok[-1]["render"].get("dropped", 0) - ok[0]["render"].get("dropped", 0)) if len(ok) > 1 else None,
           "renderMaxMs": max((float(r["render"].get("maxMs", 0)) for r in ok), default=None),
           "renderAvgMs": round(sum(float(r["render"].get("avgMs", 0)) for r in ok) / max(1, len(ok)), 2),
           "uiStallMaxMs": max((float(r["render"].get("uiStallMs", 0)) for r in ok), default=None),
           "cpuAvg": round(sum(r["cpu"] for r in ok) / max(1, len(ok)), 1), "cpuMax": max((r["cpu"] for r in ok), default=None),
           "rssStartMB": ok[0]["rssMB"] if ok else None, "rssEndMB": ok[-1]["rssMB"] if ok else None,
           "rssSlopeMBperHour": slope,
           "rec": gaps(recf[-1]) if recf else None, "rtmp": gaps(recv) if os.path.exists(recv) else None}
if ALL:
    for name, path in (("recCues", recf[-1] if recf else None), ("rtmpCues", recv)):
        if not path or not os.path.exists(path): continue
        esc = path.replace(":", "\\:").replace("'", "\\'")
        o = subprocess.run([FF, "-v", "error", "-f", "lavfi", "-i", f"movie='{esc}'[out0+subcc]", "-map", "0:s", "-f", "srt", "-"],
                           capture_output=True, text=True, timeout=3600).stdout
        nums = sorted(set(int(m) for m in re.findall(r"Soak line (\d+)", o)))
        summary[name] = {"lines": len(nums), "sent": cap["n"],
                         "missingInRange": len(set(range(nums[0], nums[-1] + 1)) - set(nums)) if nums else None}
json.dump(summary, open(os.path.join(D, "summary.json"), "w"), indent=1)
print(json.dumps(summary))
