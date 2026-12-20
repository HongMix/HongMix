#!/usr/bin/env python3
"""3.0.2: are recordings whole when the app quits, restarts them or splits them right at a stop; how streams start; a small disk.
  qc302_stopquit.py <out-dir> <label> <clips,comma> what=quit|quitrec|restart|kill|streams|smalldisk [n=3 clean=1500 mccodec=hevc mcbox=mp4]
quit = stop, quit at once; quitrec = quit while recording; restart = stop, start at once, 10 times; kill = kill -9 while recording.
Files are checked from their first picture: numbers without a hole, no decode error, the first picture as long as the others."""
import glob, json, os, re, shutil, signal, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=") for x in sys.argv[4:]); WHAT, N, CLEAN, R = K["what"], int(K.get("n", 3)), int(K.get("clean", 1500)), 60000 / 1001
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
D = os.path.join(tlib.T, "stopquit"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); IMG = None; bad = 0; rows = []
assert shutil.disk_usage(os.path.expanduser("~")).free > 45e9, "Error: less than 45 GB free"
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix")
def setup(where, streams=False, replay_gb=5.0, split=0, rec=4):
    for f in glob.glob(os.path.join(where, "*")):
        if os.path.basename(f) in ("MC", "replay") or re.match(r"R\d$", os.path.basename(f)): shutil.rmtree(f)
    q.setlang(); q.project(where, CLIPS, 4, [False, False], [5, 5], os.path.join(where, "replay"), max_gb=replay_gb, program_replay=False); p = json.load(open(S)); p["formatID"] = "1080p5994"; assert all(x["kind"] in ("media", "replay") for x in p["inputs"]); b = p["outputs"][0]; o = []
    for k in range(rec): f = os.path.join(where, f"R{k + 1}"); os.makedirs(f); o.append(dict(b, name=f"R{k + 1}", recordFolder=f, videoCodec=["h264", "hevc", "prores", "h264"][k] if WHAT != "smalldisk" else ["h264", "hevc"][k % 2], recordContainer=["mov", "mp4", "mov", "ts"][k], videoKbps=8000, splitMinutes=split))
    if streams: o += [{"kind": "stream", "name": "RTMP", "proto": "rtmp", "platformID": "", "rtmpServer": "rtmp://127.0.0.1:19381/live", "streamKey": "t", "videoKbps": 6000}, {"kind": "stream", "name": "SRT", "proto": "srt", "srtHost": "127.0.0.1", "srtPort": 19382, "srtMode": "caller", "videoKbps": 6000}]
    os.makedirs(os.path.join(where, "MC")); p["multiCorder"] = {"folder": os.path.join(where, "MC"), "videoCodec": K.get("mccodec", "h264"), "container": K.get("mcbox", "mov"), "videoKbps": 8000, "splitMinutes": split}; p["inputs"][0]["multiCorder"] = True; p["outputs"] = o; json.dump(p, open(S, "w"))
def wrote(w, rec=4, replay=False): tlib.must_write(dict({f"R{k + 1}": os.path.join(w, f"R{k + 1}") for k in range(rec)}, MC=os.path.join(w, "MC"), **({"Replay": os.path.join(w, "replay")} if replay else {})))
def go():
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    assert tlib.launch(), "launch failed"
    time.sleep(3); [(api("LoopOn", input=f"Code{k + 1}"), api("AutoPauseOff", input=f"Code{k + 1}"), api("Play", input=f"Code{k + 1}")) for k in range(4)]; time.sleep(2)
def look(f):
    F = lag.decode(f); G = [c for _, c in lag.grid(F, R)]; e = subprocess.run([q.FF, "-v", "error", "-i", f, "-f", "null", "-"], capture_output=True, text=True).stderr.strip()
    irr = sum(1 for a, b in zip(G, G[1:]) if b == lag.LOST or (isinstance(a, int) and isinstance(b, int) and b - a != 1 and abs(b - a) < 100))
    return {"frames": len(F), "irregular": irr, "first_ms": round((F[1][0] - F[0][0]) * 1000, 1) if len(F) > 1 else None, "t0": round(F[0][0], 3) if F else None, "errors": len(e.split("\n")) if e else 0}
def files(w): return sorted(x for d in ("R[0-9]", "MC") for e in ("mov", "mp4", "ts") for x in glob.glob(os.path.join(w, d, "**", "*." + e), recursive=True))
def judge(name, w, want, least, errors_ok=False, extra=None):
    global bad
    L = {os.path.relpath(f, w): look(f) for f in files(w)}; ok = len(L) >= want and all(x["frames"] >= least and not x["irregular"] and (errors_ok or not x["errors"]) and abs(x["first_ms"] - 1000 / R) < 1.5 for x in L.values()) and (extra or {}).get("ok", True)
    bad += not ok; rows.append({"name": name, "ok": ok, "files": L, "extra": extra}); print("PASS" if ok else "FAIL", LABEL, name, f"{len(L)} files", {k: v for k, v in L.items() if v["irregular"] or v["errors"] or v["frames"] < least or abs((v["first_ms"] or 0) - 1000 / R) >= 1.5}, extra or "", flush=True)
def lost(): m = re.search(r"<encoderLoss[^>]*>", tlib.state()); return {k: int(v) for k, v in re.findall(r'(\w+)="(\d+)"', m.group(0) if m else "") if int(v)}
try:
    if WHAT in ("quit", "quitrec", "kill"):
        for i in range(N):
            setup(D, split=1 if WHAT == "quit" else 0); go(); pid = int(tlib.pid()[0]); api("TestReplayTrace", value=f"slowdisk=0,{CLEAN},0"); api("StartRecording"); api("StartMultiCorder"); t = time.time(); wrote(D); time.sleep((62.5 if WHAT == "quit" else 8 + i * .37) - (time.time() - t))      # quit: just after the split, its old files still being finished
            if WHAT == "quit": api("StopRecording"); api("StopMultiCorder")
            t = time.time()
            if WHAT == "kill": os.kill(pid, signal.SIGKILL)
            elif WHAT == "quitrec": os.kill(pid, signal.SIGTERM)       # no question window while recording
            else:
                for _ in range(50):
                    if "<recording>False" in tlib.state() or "<recording" not in tlib.state(): break
                    time.sleep(.02)
                subprocess.run(["osascript", "-e", f'tell application id "{tlib.BUNDLE}" to quit'], capture_output=True)
            while subprocess.run(["kill", "-0", str(pid)], capture_output=True).returncode == 0 and time.time() - t < 40: time.sleep(.05)
            took = round(time.time() - t, 1); gone = not tlib.pid(); judge(f"{WHAT} {i + 1}", D, 10 if WHAT == "quit" else 5, 60 if WHAT == "quit" else 300, errors_ok=WHAT == "kill", extra={"ok": gone, "gone_after_s": took})
    elif WHAT == "restart":
        setup(D); go(); api("TestReplayTrace", value=f"slowdisk=0,{CLEAN},0"); api("StartRecording"); api("StartMultiCorder"); wrote(D); time.sleep(2)
        for i in range(10): api("StopRecording"); api("StopMultiCorder"); api("StartRecording"); api("StartMultiCorder"); time.sleep(4)
        api("StopRecording"); api("StopMultiCorder"); time.sleep(5); c = lost(); alive = tlib.alive(); tlib.quit_app(); judge("restart x10", D, 55, 120, extra={"ok": alive and not c, "counted": c})
    elif WHAT == "streams":
        for i in range(N):
            setup(D, streams=True, rec=1); fl, ts = os.path.join(D, "r.flv"), os.path.join(D, "s.ts")
            rc = [subprocess.Popen([q.FF, "-v", "quiet", "-y", "-listen", "1", "-i", "rtmp://127.0.0.1:19381/live/t", "-c", "copy", "-copyts", "-f", "flv", fl], stdin=subprocess.DEVNULL), subprocess.Popen([q.FF, "-v", "quiet", "-y", "-i", "srt://127.0.0.1:19382?mode=listener", "-c", "copy", "-copyts", "-f", "mpegts", ts], stdin=subprocess.DEVNULL)]
            go(); t = time.time(); api("StartStreaming"); seen = {}
            while time.time() - t < 20:
                for n, f in (("rtmp", fl), ("srt", ts)):
                    if n not in seen and os.path.exists(f) and os.path.getsize(f) > 20000: seen[n] = round(time.time() - t, 2)
                time.sleep(.02)
            api("StopStreaming"); time.sleep(2); c = lost(); alive = tlib.alive(); tlib.quit_app(); [x.terminate() for x in rc]; L = {"rtmp": look(fl), "srt": look(ts)}; ok = alive and not c and all(x["frames"] > 900 and not x["irregular"] for x in L.values())
            bad += not ok; rows.append({"name": f"streams {i + 1}", "ok": ok, "files": L, "first_data_s": seen, "counted": c}); print("PASS" if ok else "FAIL", LABEL, f"streams {i + 1}", L, "first data after s", seen, c, flush=True)
    elif WHAT == "smalldisk":      # recordings and Replay on one 14 GB volume that deletes slowly: the recordings come first
        IMG = os.path.join(D, "small.sparseimage"); subprocess.run(["hdiutil", "create", "-quiet", "-size", "14g", "-type", "SPARSE", "-fs", "APFS", "-volname", "hmsmall", IMG], check=True); subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", IMG], check=True); V = "/Volumes/hmsmall"
        setup(V, replay_gb=3.0); p = json.load(open(S)); (p.get("replay") or {}).update(codec=K.get("rcodec", "prores_lt")); json.dump(p, open(S, "w")); go(); api("TestReplayTrace", value=f"slowdelete={K.get('slowdelete', 15000)}"); api("ReplayStartRecording"); api("StartRecording"); api("StartMultiCorder"); wrote(V, replay=True); t = time.time(); free = []; most = 0
        while time.time() - t < float(K.get("sec", 300)):
            time.sleep(2); free.append(shutil.disk_usage(V).free / 1e9); most = max(most, sum(os.path.getsize(f) for f in glob.glob(V + "/replay/**/*.bin", recursive=True) if os.path.exists(f)) / 1e9)
        c = lost(); api("StopRecording"); api("StopMultiCorder"); api("ReplayStopRecording"); time.sleep(5); alive = tlib.alive(); api("TestReplayTrace", value="slowdelete=0"); tlib.quit_app()
        judge("small disk", V, 5, 15000, extra={"ok": alive and not any(v for k, v in c.items() if k not in ("replayDisk", "replay")), "counted": c, "least_free_gb": round(min(free), 1), "replay_most_gb": round(most, 1), "set_gb": 3.0})
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    if IMG: subprocess.run(["hdiutil", "detach", "-quiet", "-force", "/Volumes/hmsmall"])
json.dump({"args": K, "rows": rows, "load": os.getloadavg()[0]}, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); shutil.rmtree(D, ignore_errors=True)
