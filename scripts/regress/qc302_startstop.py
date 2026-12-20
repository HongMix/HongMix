#!/usr/bin/env python3
"""3.0.2: does starting or stopping a recording, Replay or the stream disturb Program? Hidden QC copy, 1080p59.94, 4 clips.
  qc302_startstop.py <out-dir> <label> <clips,comma> n=10 [rec=2]
A local stream watches Program while recordings and Replay start and stop n times; then a recording watches while the stream does.
Nothing is left out: every picture of the watching file is checked by its number, every tick of the render thread by the trace."""
import glob, json, os, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIPS = sys.argv[1], sys.argv[2], sys.argv[3].split(","); K = dict(x.split("=") for x in sys.argv[4:]); N, REC = int(K.get("n", 10)), int(K.get("rec", 2)); R = 60000 / 1001
sys.argv = ["x", "lib"]; import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
D = os.path.join(tlib.T, "startstop"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); now = lambda: time.clock_gettime(time.CLOCK_UPTIME_RAW); rows = []
def phase(name, watch, kinds):
    d = os.path.join(D, name); os.makedirs(d); q.setlang(); q.project(d, CLIPS, 4, [False, False], [5, 5], os.path.join(d, "replay"), max_gb=20.0, program_replay=False)
    p = json.load(open(S)); p["formatID"] = "1080p5994"; assert all(x["kind"] in ("media", "replay") for x in p["inputs"]); base = p["outputs"][0]; outs = []; recv = None
    for k in range(REC if watch == "stream" else 1):
        f = os.path.join(d, f"R{k + 1}"); os.makedirs(f); outs.append(dict(base, name=f"R{k + 1}", recordFolder=f, videoCodec=["h264", "hevc"][k % 2], videoKbps=8000))
    flv = os.path.join(d, "watch.flv")
    def listen(f): return subprocess.Popen([q.FF, "-v", "quiet", "-y", "-listen", "1", "-i", "rtmp://127.0.0.1:19371/live/t", "-c", "copy", "-f", "flv", f], stdin=subprocess.DEVNULL)
    mf = os.path.join(d, "MC"); os.makedirs(mf); p["multiCorder"] = {"folder": mf, "videoCodec": "h264", "videoKbps": 8000}
    for x in p["inputs"][:2]: x["multiCorder"] = True
    outs.append({"kind": "stream", "name": "RTMP", "proto": "rtmp", "platformID": "", "rtmpServer": "rtmp://127.0.0.1:19371/live", "streamKey": "t", "videoKbps": 8000}); p["outputs"] = outs; json.dump(p, open(S, "w"))
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    if watch == "stream": recv = listen(flv)
    assert tlib.launch(), "launch failed"
    ev = []
    try:
        time.sleep(3)
        for k in range(4): api("LoopOn", input=f"Code{k + 1}"); api("AutoPauseOff", input=f"Code{k + 1}"); api("Play", input=f"Code{k + 1}")
        api("CutDirect", input="1"); time.sleep(2); api("StartStreaming" if watch == "stream" else "StartRecording"); time.sleep(6)
        api("TestReplayTrace", value="start"); T0 = now(); time.sleep(6)           # 6 quiet seconds first, to compare with
        for kind in kinds:
            for i in range(N):
                if kind == "Streaming": recv = listen(os.path.join(d, f"s{i}.flv")); time.sleep(1)
                ev.append((now(), kind, "start")); api("Start" + kind if kind != "Replay" else "ReplayStartRecording"); time.sleep(5)
                ev.append((now(), kind, "stop")); api("Stop" + kind if kind != "Replay" else "ReplayStopRecording"); time.sleep(4)
                if kind == "Streaming": recv.terminate()
        tr = os.path.join(OUT, f"{LABEL}-{name}-trace.csv"); drops = q.hs.state()["render"].get("dropped", 0); api("TestReplayTrace", value=tr); time.sleep(1)
        api("StopStreaming" if watch == "stream" else "StopRecording"); time.sleep(3); alive = tlib.alive()
    finally:
        tlib.quit_app(); time.sleep(1)
        if recv: recv.terminate()
    r = [x.strip().split(",") for x in open(tr)]; pick = [float(t) for k, t, v in r if k == "pick"]; slow = [(float(t), int(v) // 1000000, int(v) % 1000000) for k, t, v in r if k == "slowTick"]
    gaps = [(a, (b - a) * 1000) for a, b in zip(pick, pick[1:])]; used = set()
    for t, kind, what in ev:
        w = [(a, g) for a, g in gaps if t - .1 < a < t + 4]; late = [(round(a - t, 3), round(g, 1)) for a, g in w if g > 20]; used |= {a for a, g in w if g > 20}
        secs = {}
        for a, k, us in slow:
            if t - .1 < a < t + 4: secs[k] = max(secs.get(k, 0), us)
        rows.append({"phase": name, "kind": kind, "what": what, "max_gap_ms": round(max((g for _, g in w), default=0), 1), "late": late[:6], "slow_part_us": {k: v for k, v in secs.items() if v > 3000}})
    other = [(round(a - T0, 2), round(g, 1)) for a, g in gaps if g > 20 and a not in used]
    f = flv if watch == "stream" else sorted(glob.glob(os.path.join(d, "R1", "*.mov")))[-1]; F = lag.grid(lag.decode(f), R); bad = []; n = 0
    for (ta, a), (tb, b) in zip(F[int(R):], F[int(R) + 1:]):
        if a == lag.LOST or b == lag.LOST: bad.append((round(tb, 2), "lost")); continue
        if None in (a, b) or abs(b - a) > 100: continue
        n += 1
        if b - a != 1: bad.append((round(tb, 2), b - a))
    files = {}
    if watch == "stream":          # the recordings themselves, from their very first picture
        for x in sorted(glob.glob(os.path.join(d, "R[0-9]", "*.mov")) + glob.glob(os.path.join(d, "MC", "**", "*.mov"), recursive=True)):
            G = lag.grid(lag.decode(x), R); files[os.path.relpath(x, d).split(os.sep)[0] + "/" + str(len(files))] = sum(1 for (_, a), (_, b) in zip(G, G[1:]) if b == lag.LOST or (isinstance(a, int) and isinstance(b, int) and b - a != 1 and abs(b - a) < 100))
    return {"frames": n, "bad": bad, "late_elsewhere": other, "drops": drops, "alive": alive, "files_irregular": files, "events": len(ev)}
res = {"a": phase("rec+replay", "stream", ["Recording", "Replay", "MultiCorder"]), "b": phase("stream", "record", ["Streaming"]), "rows": rows, "load": os.getloadavg()[0]}
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1); good = True
for nme in ("a", "b"):
    x = res[nme]; ok = not x["bad"] and not x["drops"] and x["alive"] and x["frames"] > 3000 and not any(x["files_irregular"].values()); good &= ok
    print("PASS" if ok else "FAIL", LABEL, nme, "frames", x["frames"], "irregular", len(x["bad"]), x["bad"][:8], "drops", x["drops"], "late ticks elsewhere", len(x["late_elsewhere"]), "files irregular", sum(x["files_irregular"].values()), "of", len(x["files_irregular"]))
for kind in ("Recording", "Replay", "MultiCorder", "Streaming"):
    for what in ("start", "stop"):
        w = [x for x in rows if x["kind"] == kind and x["what"] == what]; print(f"  {kind} {what}: late ticks in {sum(bool(x['late']) for x in w)} of {len(w)}, longest {max((x['max_gap_ms'] for x in w), default=0)} ms, parts", {k: v for x in w for k, v in x["slow_part_us"].items()})
shutil.rmtree(D, ignore_errors=True)
