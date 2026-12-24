#!/usr/bin/env python3
"""3.0.2: quitting with files open: whole, on a disk that stands still, on one of two disks, killed in the middle, disk pulled, StartRecording meanwhile,
SIGTERM, with a sheet open. Two HEVC / H.264 recordings, MultiCorder 2, 1080p59.94, no visible window.  qc302_quit.py <out-dir> <label> <clip1,clip2> [only=name,name]"""
import glob, json, os, re, shutil, signal, subprocess, sys, time
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))
sys.path.insert(0, os.environ.get("REGRESS", os.path.dirname(os.path.abspath(__file__))))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=", 1) for x in sys.argv[4:]); sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
os.makedirs(OUT, exist_ok=True); D = os.path.join(tlib.T, "quit"); V = "/Volumes/hmquit"; S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); LOG = os.path.join(q.FAKE, "Library/Logs/HongMix/hongmix.log")
FP = "/opt/homebrew/opt/ffmpeg-full/bin/ffprobe"; fails, table = 0, {}; R = 60000 / 1001
# name: blocked ms, what happens, seconds after the quit
CASES = {"normal": (0, None, 0), "blocked-8s": (8000, None, 0), "blocked-30s": (30000, None, 0), "one-of-two-blocked": (30000, "free", 0), "kill-0.2s": (5000, "kill", .2), "kill-1s": (5000, "kill", 1), "kill-3s": (5000, "kill", 3),
         "kill-normal-0.1s": (0, "kill", .1), "disk-pulled-1s": (5000, "pull", 1), "start-meanwhile": (5000, "start", .5), "sigterm": (0, "term", 0), "sheet": (0, "sheet", 0)}


def check(ok, what, detail=""):
    global fails
    fails += not ok; print("PASS" if ok else "FAIL", LABEL, what, "" if ok else detail, flush=True)


def look(f):
    r = subprocess.run([FP, "-v", "error", "-select_streams", "v", "-show_entries", "packet=pts_time", "-of", "csv=p=0", f], capture_output=True, text=True); t = sorted(float(x) for x in r.stdout.replace(",", "").split() if x != "N/A")
    d = subprocess.run([q.FF, "-v", "error", "-i", f, "-f", "null", "-"], capture_output=True, text=True).stderr.strip(); raw = open(f, "rb").read(); m = raw.rfind(b"moov")
    return {"pictures": len(t), "missing": sum(round((b - a) * R) - 1 for a, b in zip(t, t[1:])), "seconds": round(t[-1] + 1 / R, 2) if t else 0, "errors": d.count("\n") + 1 if d else 0, "error": (d or r.stderr)[:160], "indexed": raw.count(b"mvex") == 0 and m >= 0}


def run(name, block, how, after):
    img = None; shutil.rmtree(D, ignore_errors=True); os.makedirs(D); a = os.path.join(D, "A"); b = os.path.join(D, "FREE" if how == "free" else "B"); mc = os.path.join(D, "MC")
    if how == "pull":
        assert not os.path.exists(V), "the image is already there"; img = os.path.join(D, "quit.sparseimage")
        subprocess.run(["hdiutil", "create", "-quiet", "-size", "8g", "-type", "SPARSE", "-fs", "APFS", "-volname", "hmquit", img], check=True); subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", img], check=True); a = os.path.join(V, "A")
    for x in (a, b, mc): os.makedirs(x)
    q.setlang(); q.project(D, CLIPS, 2, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5, program_replay=False); p = json.load(open(S)); o = p["outputs"][0]
    p.update(formatID="1080p5994", outputs=[dict(o, name="R1", recordFolder=a, recordContainer="mp4", videoCodec="h264", videoKbps=20000), dict(o, name="R2", recordFolder=b, recordContainer="mp4", videoCodec="hevc", videoKbps=20000)],
             multiCorder={"folder": mc, "videoCodec": "hevc", "container": "mp4", "videoKbps": 20000})
    for k in (0, 1): p["inputs"][k]["multiCorder"] = True
    assert all(x["kind"] in ("media", "replay") for x in p["inputs"]); json.dump(p, open(S, "w"))
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    assert tlib.launch(), "launch failed"
    pid = int(tlib.pid()[0]); time.sleep(3); n0 = os.path.getsize(LOG) if os.path.exists(LOG) else 0; files = lambda: sorted(glob.glob(D + "/*/*.mp4") + (glob.glob(V + "/A/*.mp4") if img and os.path.exists(V) else []))
    try:
        api("StartRecording"); t0 = time.time(); api("StartMultiCorder"); tlib.must_write({"R1": a, "R2": b, "MC": mc}); time.sleep(9)
        before = files(); ran = time.time() - t0
        if how == "sheet": api("ShowInputProperties", input="Code1", value="0"); time.sleep(1.5)
        if block: api("TestReplayTrace", value=f"block={block},1"); time.sleep(1); ran += 1
        there = time.time() - t0; t = time.time()
        if how == "term": os.kill(pid, signal.SIGTERM)
        else:
            subprocess.run(["osascript", "-e", "with timeout of 10 seconds", "-e", f'tell application id "{tlib.BUNDLE}" to quit', "-e", "end timeout"], capture_output=True); time.sleep(.6)
            check("no alert" not in str(api("NonModalPress", value="quitWhileLive,text")[1]), name + ": asks first"); there = time.time() - t0; t = time.time()
            try: api("NonModalPress", value="quitWhileLive,1", timeout=1 if not after else min(1, after))
            except Exception: pass
        if how in ("kill", "pull", "start"):
            time.sleep(max(0, t + after - time.time()))
            if how == "kill": os.kill(pid, signal.SIGKILL) if tlib.pid() else print("note", name, "had already quit")
            elif how == "pull": subprocess.run(["hdiutil", "detach", "-quiet", "-force", V])
            else:
                for fn in ("StartRecording", "StartMultiCorder", "StopRecording"): api(fn, timeout=.5)
        while subprocess.run(["kill", "-0", str(pid)], capture_output=True).returncode == 0 and time.time() - t < 45: time.sleep(.05)
        gone = round(time.time() - t, 2)
        if img: subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", img]); time.sleep(1)
        now = files(); L = {os.path.relpath(f, D) if f.startswith(D) else f: look(f) for f in now}; log = open(LOG, errors="replace").read()[n0:] if os.path.exists(LOG) else ""
        row = table[name] = {"gone_s": gone, "ran_s": round(there, 2), "files": L, "log": [x[:220] for x in log.split("\n") if "Quit" in x and "asked" not in x]}; print("ROW", LABEL, name, json.dumps(row), flush=True)
        check(gone < 16.5, name + ": the app is gone within 16 s", str(gone)); check(now == before, name + ": no new file, none missing", str((before, now))); check(all(x["pictures"] and not x["errors"] for x in L.values()), name + ": every file reads without an error", str(L))
        check(not any(x["missing"] for x in L.values()), name + ": no hole inside", str(L))
        whole = {"normal": L, "sigterm": L, "sheet": L, "blocked-8s": L, "start-meanwhile": L, "one-of-two-blocked": {k: v for k, v in L.items() if "FREE" in k}}.get(name)
        if whole is not None: check(all(x["seconds"] > there - 1.2 for x in whole.values()), name + ": recorded up to the quit", str((there, whole))); check(all(x["indexed"] for x in whole.values()), name + ": index written", str(whole))
        else: check(all(x["seconds"] > there - 1 - 3.2 for x in L.values()), name + ": what was written before is there", str((there, L)))
    finally:
        if tlib.pid(): os.kill(pid, signal.SIGKILL); time.sleep(1)
        if img: subprocess.run(["hdiutil", "detach", "-quiet", "-force", V])


for n, c in CASES.items():
    if "only" in K and n not in K["only"].split(","): continue
    try: run(n, *c)
    except (AssertionError, Exception) as x: check(False, n + ": ran", repr(x)[:300])
json.dump(table, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); shutil.rmtree(D, ignore_errors=True); print("DONE", LABEL, "FAILS" if fails else "ALL PASS", fails)
