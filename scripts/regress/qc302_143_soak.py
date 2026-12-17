#!/usr/bin/env python3
"""3.0.2 (#143) soak of the CEA-608 SEI path. The app runs hidden (HONGMIX_HIDDEN=1) as a QC copy in
HONGMIX_FAKE_HOME, under caffeinate. Program: a looping test clip (frame code in the top band) + a title.
Outputs: H.264 recording (MOV) + RTMP to a local ffmpeg listener (127.0.0.1), both with CC on (mode cc) or the
same outputs without CC (mode base, also on 3.0.1 258, which has no CC). In mode cc a caption line goes out every
2.5 s for the whole run (TestCaptionLine). Every 30 s: render (dropped, avg/max ms, UI stall), CPU, memory, output
state and kbps, caption sent/skipped/pending. Afterwards both received files are scanned for gaps in the video
timestamps (output stalls) and the captions are read back.
Usage: qc302_143_soak.py cc|base <minutes> <clip.mp4> <out-dir>"""
import os, sys, time, json, subprocess, re, threading, shutil
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api
sys.path.insert(0, tlib.REPO + "/scripts/stress")
import hongmix_stress as hs

MODE, MINUTES, CLIP, OUTD = sys.argv[1], float(sys.argv[2]), sys.argv[3], sys.argv[4]
CC = MODE == "cc"
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
FAKE = os.environ["HONGMIX_FAKE_HOME"]
BREW = os.environ.get("HOMEBREW_PREFIX", "/opt/homebrew")
FF = next((p for p in (BREW + "/opt/ffmpeg-full/bin/ffmpeg", BREW + "/opt/ffmpeg/bin/ffmpeg") if os.access(p, os.X_OK)), "ffmpeg")
FP = FF[:-6] + "ffprobe"
D = os.path.join(OUTD, MODE); shutil.rmtree(D, ignore_errors=True); os.makedirs(os.path.join(D, "rec"))
PORT = 19353
LOG = os.path.join(D, "samples.jsonl")

data = json.dumps({"language": "ko-KR", "translateTo": "en"}).encode().hex()
subprocess.run(["defaults", "write", B, "captionSettings", "-data", data])
S = os.path.join(FAKE, "Library/Application Support/HongMix/last-session.bmix")
os.makedirs(os.path.dirname(S), exist_ok=True)
json.dump({"version": 4, "formatID": "1080p30", "programIndex": 0,
           "inputs": [{"kind": "media", "name": "Code", "url": CLIP, "loop": True}],
           "outputs": [{"kind": "record", "name": "REC", "recordFolder": os.path.join(D, "rec"), "recordContainer": "mov",
                        "videoCodec": "h264", "videoKbps": 6000, "splitMinutes": 0, "ccEnabled": CC, "ccSource": "translation"},
                       {"kind": "stream", "name": "RTMP", "proto": "rtmp", "platformID": "", "rtmpServer": f"rtmp://127.0.0.1:{PORT}/live",
                        "streamKey": "soak", "videoKbps": 4000, "ccEnabled": CC, "ccSource": "translation"}]}, open(S, "w"))
recv = os.path.join(D, "rtmp-recv.flv")
lis = subprocess.Popen([FF, "-v", "error", "-y", "-listen", "1", "-i", f"rtmp://127.0.0.1:{PORT}/live/soak", "-c", "copy", "-f", "flv", recv],
                       stdin=subprocess.DEVNULL)
time.sleep(1)
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
time.sleep(3)
pid = tlib.pid()[0]
caf = subprocess.Popen(["caffeinate", "-i", "-w", str(pid)])
api("AddInput", value="Title|Logo"); time.sleep(1)
api("OverlayInput1In", input="2")
if CC: api("TestCaptionLine", value="clear")
api("StartRecording"); api("StartStreaming"); time.sleep(2)
stop = threading.Event()
cap = {"last": ""}
def feeder():
    i = 0
    while not stop.wait(2.5):
        i += 1
        s, t = api("TestCaptionLine", value=f"x|Soak line {i}: captions keep coming every two and a half seconds.")
        cap["last"] = t
if CC: threading.Thread(target=feeder, daemon=True).start()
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
        if CC: r["captions"] = cap["last"]
    except Exception as e:
        r["error"] = str(e)
    open(LOG, "a").write(json.dumps(r) + "\n")
    print(json.dumps(r)[:260], flush=True)
stop.set()
api("StopStreaming"); api("StopRecording"); time.sleep(10)
alive = tlib.alive()
tlib.quit_app(); caf.terminate(); time.sleep(2)
try: lis.wait(timeout=30)
except subprocess.TimeoutExpired: lis.terminate(); lis.wait(5)

def gaps(path):
    """Video timestamps: frame count, gaps over 2 frame durations (stalls), the longest gap."""
    p = subprocess.run([FP, "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts_time", "-of", "csv=p=0", path],
                       capture_output=True, text=True, timeout=1800)
    ts = sorted(float(x) for x in p.stdout.split() if x.replace(".", "", 1).replace("-", "", 1).isdigit())
    d = [b - a for a, b in zip(ts, ts[1:])]
    return {"frames": len(ts), "seconds": round(ts[-1] - ts[0], 1) if ts else 0,
            "gaps>2f": sum(1 for x in d if x > 2.5 / 30), "maxGapMs": round(max(d) * 1000, 1) if d else None}

recf = sorted((os.path.join(D, "rec", f) for f in os.listdir(os.path.join(D, "rec"))), key=os.path.getmtime)
summary = {"mode": MODE, "minutes": MINUTES, "alive": alive, "crashes": tlib.crashes(),
           "rec": gaps(recf[-1]) if recf else None, "rtmp": gaps(recv) if os.path.exists(recv) else None}
if CC:
    for name, path in (("recCues", recf[-1] if recf else None), ("rtmpCues", recv)):
        if not path: continue
        esc = path.replace(":", "\\:").replace("'", "\\'")
        o = subprocess.run([FF, "-v", "error", "-f", "lavfi", "-i", f"movie='{esc}'[out0+subcc]", "-map", "0:s", "-f", "srt", "-"],
                           capture_output=True, text=True, timeout=1800).stdout
        nums = sorted(set(int(m) for m in re.findall(r"Soak line (\d+)", o)))
        summary[name] = {"lines": len(nums), "first": nums[:1], "last": nums[-1:],
                         "missingInRange": len(set(range(nums[0], nums[-1] + 1)) - set(nums)) if nums else None}
json.dump(summary, open(os.path.join(D, "summary.json"), "w"), indent=1)
print(json.dumps(summary))
