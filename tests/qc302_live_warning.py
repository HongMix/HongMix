#!/usr/bin/env python3
"""3.0.2: New Project, Open and Quit while only one thing runs (recording, stream, MultiCorder, Replay): is there a question, is Cancel harmless?
Replay alone is only written down. QC copy, fake home, one clip, nobody answers the stream.  qc302_live_warning.py <out-dir> <clip>"""
import glob, json, os, re, shutil, signal, subprocess, sys, time
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))       # quits its own app on the way out
sys.path.insert(0, os.environ.get("REGRESS", os.path.dirname(os.path.abspath(__file__))))
OUT, CLIP = sys.argv[1], sys.argv[2]; sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
os.makedirs(OUT, exist_ok=True); D = os.path.join(tlib.T, "live-warning"); S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); fails, table = 0, {}


def check(ok, what, detail=""):
    global fails
    fails += not ok; print("PASS" if ok else "FAIL", what, "" if ok else detail, flush=True)


def text(i): r = str(api("NonModalPress", value=i + ",text")[1]); return None if "no alert" in r else r
def quit_(): subprocess.run(["osascript", "-e", "with timeout of 10 seconds", "-e", f'tell application id "{tlib.BUNDLE}" to quit', "-e", "end timeout"], capture_output=True); time.sleep(3)


START = {"recording": "StartRecording", "stream": "StartStreaming", "MultiCorder": "StartMultiCorder", "Replay": "ReplayStartRecording", "nothing": None}
try:
    for what, fn in START.items():
        shutil.rmtree(D, ignore_errors=True); os.makedirs(D + "/MC"); q.setlang(); q.project(D, [CLIP], 1, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5); p = json.load(open(S)); p["formatID"] = "1080p5994"
        p["outputs"] = [dict(p["outputs"][0], videoKbps=8000), {"kind": "stream", "name": "RTMP", "proto": "rtmp", "platformID": "", "rtmpServer": "rtmp://127.0.0.1:19382/live", "streamKey": "t", "videoKbps": 6000}]
        p["multiCorder"] = {"folder": D + "/MC", "videoCodec": "hevc", "container": "mp4", "videoKbps": 8000}; p["inputs"][0]["multiCorder"] = True; assert all(x["kind"] in ("media", "replay") for x in p["inputs"]); json.dump(p, open(S, "w"))
        if tlib.pid(): tlib.quit_app(); time.sleep(2)
        assert tlib.launch(), "launch failed"
        time.sleep(3); api("ReplayStopRecording"); time.sleep(1)
        if fn: api(fn); time.sleep(3)
        row = table[what] = {}; live = what in ("recording", "stream", "MultiCorder"); size = lambda: sum(os.path.getsize(f) for f in glob.glob(D + "/*/*.m*")); other = os.path.join(D, "other.bmix"); api("TestSaveProject", value=other)
        api("TestMenu", value="File/New Project…"); time.sleep(1); t = text("newProject") or ""; row["new"] = "⚠️" in t; api("NonModalPress", value="newProject,3"); time.sleep(1)
        a = size(); time.sleep(3)
        if what in ("recording", "MultiCorder"): check(size() > a, what + ": goes on after Cancel", str((a, size())))
        r = str(api("TestOpenProject", value=other)[1]); time.sleep(1); row["open"] = text("replaceGuard") is not None
        if row["open"]: api("NonModalPress", value="replaceGuard,2"); time.sleep(1)
        elif fn: api(fn); time.sleep(3)
        quit_(); row["quit"] = bool(tlib.pid()) and text("quitWhileLive") is not None
        if row["quit"]: api("NonModalPress", value="quitWhileLive,2"); time.sleep(2); check(bool(tlib.pid()), what + ": Cancel keeps the app open")
        if live: check(all(row.values()), what + " alone: New, Open and Quit all warn", str(row))
        if what == "nothing": check(not any(row.values()), "nothing runs: no warning", str(row))
        if what == "MultiCorder" and tlib.pid():
            api("StopMultiCorder"); time.sleep(3); f = glob.glob(D + "/MC/*.m*"); r = subprocess.run(["/opt/homebrew/opt/ffmpeg-full/bin/ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0"] + f[:1], capture_output=True, text=True); check(len(f) == 1 and not r.stderr and float(r.stdout) > 8, "MultiCorder: one whole file", str((f, r.stdout, r.stderr)))
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
for w, r in table.items(): print("TABLE", w, r)
json.dump(table, open(os.path.join(OUT, "live-warning.json"), "w"), indent=1); print("DONE", "FAILS" if fails else "ALL PASS", fails)
