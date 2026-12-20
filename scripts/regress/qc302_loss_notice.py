#!/usr/bin/env python3
"""3.0.2: is the frame loss notice right? Its number must be the pictures really missing in the files; with nothing lost it must never show.
Hidden QC copy, 1080p59.94, 4 CAMs in Replay, PGM + CAM 1 recorded, rec=<n> more recordings (overload). HONGMIX_APP picks the app.
  qc302_loss_notice.py <out-dir> <label> <clips,comma> rec=0|3 sec=60 codec=hevc"""
import glob, json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=") for x in sys.argv[4:]); SEC, N = float(K.get("sec", 60)), int(K.get("rec", 0)); sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib
from tlib import api
D = os.path.join(tlib.T, "loss-notice"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True)
q.setlang(); q.project(D, CLIPS, 4, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=20)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = "1080p5994"; p["replay"].update(codec=K.get("codec", "hevc"), maxGB=20)
p["outputs"] = [dict(x, videoKbps=8000) for x in p["outputs"][:2]]
for k in range(N): f = os.path.join(D, f"X{k + 1}"); os.makedirs(f); p["outputs"].append(dict(p["outputs"][0], name=f"X{k + 1}", recordFolder=f, videoCodec=["hevc", "h264"][k % 2]))
json.dump(p, open(S, "w")); names = [x["name"] for x in p["outputs"]]
assert all(x["kind"] in ("media", "replay") for x in p["inputs"]) and ".qc" in tlib.BUNDLE and os.environ.get("HONGMIX_FAKE_HOME"), "clips and Replay only, QC copy, fake home"
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
time.sleep(3)
for k in range(len(CLIPS)): api("LoopOn", input=f"Code{k + 1}"); api("AutoPauseOff", input=f"Code{k + 1}"); api("Play", input=f"Code{k + 1}")
def now():
    s = str(tlib.state()); n = re.search(r'<frameLossNotice look="(\w+)" total="(\d+)"', s); o = {}
    for a in re.findall(r"<outputLoss ([^>]*)/>", s): d = dict(re.findall(r'(\w+)="([^"]*)"', a)); o[d["kind"] + "|" + d["output"]] = int(d["total"])
    return (n.group(1), int(n.group(2))) if n else None, o
seen = []; bad = []
try:
    first = now()
    if first[0] is None: bad.append("no notice in the API")
    api("ReplayStartRecording"); time.sleep(3); api("StartRecording"); tlib.must_write({n: os.path.join(D, n) for n in names}); t0 = time.time()
    while time.time() - t0 < SEC: seen.append((round(time.time() - t0, 1),) + (now()[0] or ("?", -1))); time.sleep(1)
    api("StopRecording"); api("ReplayStopRecording"); time.sleep(7.5); end, outs = now()      # 5 s after the last loss: past
    shot = os.path.join(OUT, LABEL + "-popover.png"); api("SnapshotView", value=f"framelosspopover,{shot}", timeout=30); time.sleep(2)
finally: tlib.quit_app(); time.sleep(1)
# what is missing in each file, from the times of its pictures
FF = os.environ.get("FFPROBE", "/opt/homebrew/opt/ffmpeg-full/bin/ffprobe"); files = {}
for n in names:
    f = sorted(glob.glob(os.path.join(D, n, "*.*")), key=os.path.getmtime)[-1]
    t = sorted(float(x) for x in subprocess.run([FF, "-v", "error", "-select_streams", "v", "-show_entries", "packet=pts_time", "-of", "csv=p=0", f], capture_output=True, text=True).stdout.replace(",", "").split() if x != "N/A")
    files[n] = sum(round((b - a) * 60000 / 1001) - 1 for a, b in zip(t, t[1:]))
said = {n: outs.get("recording|" + n, 0) for n in names}; looks = [s[1] for s in seen]; total = sum(v for k, v in outs.items() if k.split("|")[0] in ("recording", "multiCorder", "replay", "stream", "replayDisk"))
for n in names:
    if said[n] != files[n]: bad.append(f"{n}: says {said[n]}, missing in the file {files[n]}")
if end and end[1] != total and end[0] != "none": bad.append(f"the chip says {end[1]}, the outputs {total}")
if N == 0 and (any(x != "none" for x in looks) or sum(files.values())): bad.append("shown or lost without overload")
if N and sum(files.values()) and not ("losing" in looks and end and end[0] == "past"): bad.append(f"looks {sorted(set(looks))}, after the stop {end}")
if N and not sum(files.values()): bad.append("nothing was lost: no proof of the number")
json.dump({"seen": seen, "end": end, "outputs": outs, "files": files}, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1)
print("FAIL" if bad else "PASS", LABEL, "looks", sorted(set(looks)), "end", end, "said", said, "files", files, "replay", {k: v for k, v in outs.items() if k.startswith("replay")}, bad, flush=True); shutil.rmtree(D, ignore_errors=True)
