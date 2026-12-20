#!/usr/bin/env python3
"""3.0.2: the capture card while other things run. Hidden QC copy, 1080p59.94; opens the one device with exactly this name and no other.
  qc302_card.py <out-dir> <label> <listcap> "<card's exact name>" <c2,c3,c4> plan=reopen|signal|onoff [sec=360 n=20 go=file]
reopen: the project with the card opened <n> times (one without it in between), the app started 3 times: how long until its pictures arrive, and in which format.
signal: stream + Program recording (a clip) + Replay 4 (the card is CAM 1) + the card 5 s late on an output; meanwhile somebody changes what the card gets. Noted twice a second; Program and stream must lose nothing.
onoff: the same, Replay on and off 8 times."""
import collections, glob, json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, LIST, NAME, CL = sys.argv[1:6]; CL = CL.split(","); K = dict(x.split("=", 1) for x in sys.argv[6:]); sys.argv = ["x", "lib"]; PLAN, SEC = K["plan"], float(K.get("sec", 360)); R = 60000 / 1001; PORT = 19411
dev = [x.split("\t") for x in subprocess.run([LIST], capture_output=True, text=True).stdout.split("\n") if x]; v = [d for d in dev if d[0] == "VIDEO" and d[3] == NAME and d[5] == "1970496032"]; a = [d for d in dev if d[0] == "SOUND" and d[3] == NAME]
if not NAME or len(v) != 1 or len(a) != 1: print("FAIL", LABEL, "the card is not there"); sys.exit(1)
import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
D = os.path.join(tlib.T, "card"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); HW = os.path.join(D, "hw.txt")
q.setlang(); q.project(D, [CL[0]] + CL, 4, [True, False], [5, 5], os.path.join(D, "replay"), max_gb=10, program_replay=False)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = "1080p5994"; p["programIndex"] = 1; p["replay"]["codec"] = "hevc"
p["inputs"][0] = {"id": q.U[0], "kind": "camera", "name": "Card", "cameraID": v[0][1], "audioDeviceID": a[0][1], "cameraFormat": K.get("format", "")}
assert p["inputs"][0]["cameraID"] and sum(x["kind"] == "camera" for x in p["inputs"]) == 1 and all(x["kind"] in ("camera", "media", "replay") for x in p["inputs"])
def rec(n, kb, src=None): f = os.path.join(D, n); os.makedirs(f, exist_ok=True); o = dict(p["outputs"][0], name=n, recordFolder=f, recordContainer="mp4", videoCodec="h264", videoKbps=kb); o.pop("source", None); o.update({"source": {"input": {"_0": src}}} if src else {}); return o
LATE = PLAN == "signal"      # its delayed copy is recorded too, in HEVC: with two more H.264 recordings the engines were over 100 %
p["outputs"] = [rec("PGM", 12000)] + ([dict(rec("A", 6000, q.U[4]), videoCodec="hevc")] if LATE else []) + [{"kind": "stream", "name": "Stream", "proto": "rtmp", "platformID": "", "rtmpServer": f"rtmp://127.0.0.1:{PORT}/live", "streamKey": "t", "videoKbps": 6000}]
json.dump(p, open(S, "w")); WITH = os.path.join(D, "with.bmix"); json.dump(p, open(WITH, "w")); P2 = dict(p, inputs=p["inputs"][1:], outputs=p["outputs"][:1], programIndex=0, replay=dict(p["replay"], cameraIDs=["", *p["replay"]["cameraIDs"][1:]])); WO = os.path.join(D, "without.bmix"); json.dump(P2, open(WO, "w"))
os.environ["HONGMIX_LAUNCH_ENV"] = (os.environ.get("HONGMIX_LAUNCH_ENV", "") + " HONGMIX_QC_HW=" + HW).strip()
def stat(): return next((dict(re.findall(r'(\w+)="([^"]*)"', m)) for m in re.findall(r"<inputStats ([^>]*)>", tlib.state()) if NAME in m), None)
def wait(sec=15):
    t = time.time()
    while time.time() - t < sec:
        s = stat()
        if s and float(s["measuredFps"]) > 55: return round(time.time() - t, 1), s["w"] + "x" + s["h"], s["measuredFps"], "Audio: " + NAME in s["status"] or "오디오: " + NAME in s["status"], s["status"]
        time.sleep(.2)
    return None, stat()
if tlib.pid(): tlib.quit_app(); time.sleep(2)
res = {"label": LABEL, "plan": PLAN}; recv = None
if PLAN == "reopen":
    rows = []; good = True
    try:
        for k in range(3): assert tlib.launch(), "launch failed"; r = wait(); rows.append(("start", *r)); print("OPEN", LABEL, rows[-1], flush=True); k < 2 and (tlib.quit_app(), time.sleep(3))
        pid = tlib.pid()[0]
        for k in range(int(K.get("n", 20))):
            api("TestOpenProject", value=WO, timeout=60); time.sleep((1.5, .3, 3, 0)[k % 4]); gone = stat() is None; api("TestOpenProject", value=WITH, timeout=60); time.sleep(.5); rows.append((f"{k + 1} gone {gone}", *wait())); print("OPEN", LABEL, rows[-1], flush=True)
        good = tlib.pid()[0] == pid and tlib.alive()
    finally:
        if tlib.pid(): tlib.quit_app()
    n = [r for r in rows if r[1] is None or r[2] != "1920x1080" or not r[4]]; res.update(rows=rows); json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1, ensure_ascii=False)
    print("PASS" if good and not n and len(rows) == 3 + int(K.get("n", 20)) else "FAIL", LABEL, "opened", len(rows), "not as it should be", n[:5], "longest wait", max((r[1] or 99) for r in rows), "s", flush=True); shutil.rmtree(D, ignore_errors=True); sys.exit()
line = []; loss = []; rep = []; alive = False
try:
    SF = os.path.join(D, "stream.flv"); recv = subprocess.Popen([q.FF, "-v", "quiet", "-y", "-listen", "1", "-i", f"rtmp://127.0.0.1:{PORT}/live/t", "-c", "copy", "-f", "flv", SF], stdin=subprocess.DEVNULL)
    assert tlib.launch(), "launch failed"
    print("FIRST", LABEL, tlib.rate(), wait(), flush=True); pid = tlib.pid()[0]
    for k in (2, 3, 4): n = f"Code{k}"; api("LoopOn", input=n); api("AutoPauseOff", input=n); api("AudioAutoOff", input=n); api("AudioOn" if k == 2 else "AudioOff", input=n); api("Play", input=n)
    api("AudioAutoOff", input="Card"); api("AudioOff", input="Card"); api("CutDirect", input="Code2"); time.sleep(2); api("StartStreaming"); api("StartRecording"); time.sleep(5); api("ReplayStartRecording"); t0 = time.time(); print("RUNNING", LABEL, time.strftime("%T"), flush=True); last = None; nxt = 12; on = True; k = 0; kept = [0] * 4
    while time.time() - t0 < SEC and not (K.get("stop") and os.path.exists(K["stop"])):
        if PLAN == "onoff" and time.time() - t0 > nxt and (k < 16):
            if on: rep.append(str(api("TestReplayTrace", value="holes")[1])[:60])
            api("ReplayStopRecording" if on else "ReplayStartRecording"); on = not on; nxt += (2, 1, .3, 4)[k // 2 % 4] if not on else 10; k += 1
        x = tlib.state(); s = next((dict(re.findall(r'(\w+)="([^"]*)"', m)) for m in re.findall(r"<inputStats ([^>]*)>", x) if NAME in m), {}); m = re.search(r"<encoderLoss[^>]*>", x); l = {a: int(b) for a, b in re.findall(r'(\w+)="(\d+)"', m.group(0)) if int(b)}; r = re.search(r'maxMs="([\d.]+)" dropped="(\d+)"', x)
        f = float(s.get("measuredFps", 0)); now = (s.get("w"), s.get("h"), s.get("status"), round(f / 5) * 5, s.get("signalLost")); line.append((round(time.time() - t0, 1), *now, f))
        if now != last: print("CARD", LABEL, time.strftime("%T"), line[-1], "dropped", s.get("sourceDropped"), l or "", flush=True); last = now
        if l or int(r.group(2)): loss.append((round(time.time() - t0, 1), l, r.group(2)))
        time.sleep(.5)
        if int((tlib.pid() or [0])[0]) != int(pid): print("the app is gone", flush=True); break
    rep.append(str(api("TestReplayTrace", value="holes")[1])[:60]); api("ReplayStopRecording"); api("StopRecording"); api("StopStreaming"); time.sleep(5); alive = bool(tlib.alive()) and int(tlib.pid()[0]) == int(pid)
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    recv and (recv.terminate(), recv.wait())
def judge(f):
    G = lag.grid(lag.decode(f), R); z = collections.Counter(); w = []
    for (ta, a), (tb, b) in zip(G, G[1:]):
        k = "lost" if b == lag.LOST else "unreadable" if b is None else None if not isinstance(a, int) or a == lag.LOST else "ok" if b - a == 1 or b - a < -5000 else "twice" if a == b else "skipped"
        if k: z[k] += 1; k != "ok" and w.append((round(tb, 2), k))
    i = json.loads(subprocess.run([q.FP, "-v", "error", "-select_streams", "v", "-show_entries", "stream=codec_name,width,height,r_frame_rate", "-of", "json", f], capture_output=True, text=True).stdout)["streams"][0]; return {"pictures": len(G), **z, "where": w[:12], **i}
one = lambda n: max(glob.glob(os.path.join(D, n, "**", "*.mp4"), recursive=True), key=os.path.getsize)
F = {"PGM": judge(one("PGM")), "Stream": judge(SF), **({"A": judge(one("A"))} if LATE else {})}
#      # the delayed copy against the card's own recording, where both could be read
for n, x in F.items(): print("ROW", LABEL, n, x, flush=True)
bad = [n for n, x in F.items() if x.get("lost") or n != "A" and (0 or x.get("twice") or x.get("skipped") or x.get("unreadable") or x["pictures"] < 1000)]; holes = [y for r in rep for y in re.findall(r"(\d+)/(\d+)", r) if int(y[1])]
res.update(files=F, line=line, replay=rep, loss=loss[:50]); json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1, ensure_ascii=False)
print("PASS" if alive and not bad and not loss and not holes else "FAIL", LABEL, PLAN, "alive", alive, "bad files", bad, "counted", loss[-1:], "replay lacks", holes[:4]  , flush=True)
shutil.rmtree(D, ignore_errors=True)
