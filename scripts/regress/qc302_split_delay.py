#!/usr/bin/env python3
"""3.0.2: files that close every minute and a stream delay kept on disk: does a frame get lost, does Program wait?
  qc302_split_delay.py <out-dir> <label> <clips,comma> [codecs=h264,hevc,prores,h264 delay=70 sec=260 slow=<write ms>,<clean ms>,<1 = as before>]
Replay is off. Each recording's parts are joined by their picture numbers; a missing or double picture at a join counts."""
import glob, json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=") for x in sys.argv[4:]); CO, DEL, SEC, R = K.get("codecs", "h264,hevc,prores,h264").split(","), int(K.get("delay", 70)), float(K.get("sec", 260)), 60000 / 1001
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
D = os.path.join(tlib.T, "splitdelay"); shutil.rmtree(D, ignore_errors=True); os.makedirs(os.path.join(D, "spool")); os.makedirs(OUT, exist_ok=True)
assert shutil.disk_usage(os.path.expanduser("~")).free / 1e9 > 35 + SEC * (sum(40 if c == "prores" else 3 for c in CO) + 2) / 1000, "Error: not enough room"
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); q.setlang(); q.project(D, CLIPS, 4, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5.0, program_replay=False)
p = json.load(open(S)); p["formatID"] = "1080p5994"; base = p["outputs"][0]; outs = []
for k, c in enumerate(CO): f = os.path.join(D, f"R{k + 1}"); os.makedirs(f); outs.append(dict(base, name=f"R{k + 1}", recordFolder=f, videoCodec=c, videoKbps=20000, splitMinutes=1))
outs.append({"kind": "stream", "name": "RTMP", "proto": "rtmp", "platformID": "", "rtmpServer": "rtmp://127.0.0.1:19375/live", "streamKey": "t", "videoKbps": 6000, "delaySeconds": DEL, "delayStorage": "disk", "delayFolder": os.path.join(D, "spool")}); p["outputs"] = outs
mf = os.path.join(D, "MC"); os.makedirs(mf); p["multiCorder"] = {"folder": mf, "videoCodec": "h264", "videoKbps": 20000, "splitMinutes": 1}; p["inputs"][0]["multiCorder"] = True; json.dump(p, open(S, "w"))
flv = os.path.join(D, "recv.flv"); recv = subprocess.Popen([q.FF, "-v", "quiet", "-y", "-listen", "1", "-i", "rtmp://127.0.0.1:19375/live/t", "-c", "copy", "-f", "flv", flv], stdin=subprocess.DEVNULL)
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
spool = 0
try:
    time.sleep(3); [(api("LoopOn", input=f"Code{k + 1}"), api("AutoPauseOff", input=f"Code{k + 1}"), api("Play", input=f"Code{k + 1}")) for k in range(4)]; time.sleep(2)
    tr = os.path.join(OUT, LABEL + "-trace.csv"); api("TestReplayTrace", value="start"); (api("TestReplayTrace", value="slowdisk=" + K["slow"]) if "slow" in K else None); api("StartStreaming"); api("StartRecording"); api("StartMultiCorder"); t = time.time()
    while time.time() - t < SEC: time.sleep(10); spool = max(spool, sum(os.path.getsize(f) for f in glob.glob(os.path.join(D, "spool", "**", "*"), recursive=True) if os.path.isfile(f)))
    api("TestReplayTrace", value=tr); drops = q.hs.state()["render"].get("dropped", 0); api("StopRecording"); api("StopMultiCorder"); api("StopStreaming"); time.sleep(6); alive = tlib.alive(); m = re.search(r"<encoderLoss[^>]*>", tlib.state()); counted = {k: int(v) for k, v in re.findall(r'(\w+)="(\d+)"', m.group(0) if m else "")}
finally: tlib.quit_app(); time.sleep(1); recv.terminate()
def look(fs):
    n, joins, bad, prev = 0, 0, [], None
    for j, f in enumerate(fs):
        for i, (t, c) in enumerate(lag.grid(lag.decode(f), R)):
            if c == lag.LOST: bad.append((j + 1, round(t, 2), "lost")); prev = prev + 1 if prev is not None else None; continue
            if c is None: prev = None; continue
            if prev is not None and c - prev != 1 and abs(c - prev) < 100: bad.append((j + 1, round(t, 2), c - prev))
            prev = c; n += 1
    return {"parts": len(fs), "frames": n, "irregular": len(bad), "where": bad[:10]}
res = {"rec": {f"R{k + 1} {c}": look(sorted(glob.glob(os.path.join(D, f"R{k + 1}", "*.mov")))) for k, c in enumerate(CO)}, "multicorder": look(sorted(glob.glob(os.path.join(D, "MC", "**", "*.mov"), recursive=True))), "stream": look([flv]), "spool_gb": round(spool / 1e9, 2), "spool_expected_gb": round(DEL * 6.2 / 8000, 2), "left_in_spool": len([f for f in glob.glob(os.path.join(D, "spool", "**", "*"), recursive=True) if os.path.isfile(f)]), "drops": drops, "counted": counted, "slow": K.get("slow"), "alive": alive, "load": os.getloadavg()[0]}
pick = [float(x.split(",")[1]) for x in open(tr) if x.startswith("pick")]; g = [(b - a) * 1000 for a, b in zip(pick, pick[1:])]; res["late_ticks"] = sum(x > 20 for x in g); res["longest_tick_ms"] = round(max(g, default=0), 1)
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); allx = list(res["rec"].values()) + [res["multicorder"], res["stream"]]
print("PASS" if alive and not drops and not any(counted.values()) and not any(x["irregular"] for x in allx) and all(x["parts"] >= SEC // 60 for x in res["rec"].values()) and res["stream"]["frames"] > 1000 and not res["left_in_spool"] else "FAIL", LABEL, res, flush=True); shutil.rmtree(D, ignore_errors=True)
