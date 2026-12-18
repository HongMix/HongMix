#!/usr/bin/env python3
"""3.0.2 Simple Delay, long run. Hidden QC copy, 1080p59.94. Replay A 5 s and Replay B 10 s, both in Simple Delay; Program cuts
between them every 30 s; recordings of Program, deck A, deck B and CAM 1; RTMP stream to a local receiver; two more clips and a
MultiLayout; <busy> busy processes on top.   qc302_delay_long.py <out> <minutes> <cam1.mov> <cam2.mov> [busy=3]
First and last 5 minutes are compared frame by frame (lag, repeats, skips) and beep by beep (sound − picture)."""
import glob, json, os, shutil, subprocess, sys, threading, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, MIN, C1, C2 = sys.argv[1], float(sys.argv[2]), sys.argv[3], sys.argv[4]; BUSY = int(sys.argv[5]) if len(sys.argv) > 5 else 3
sys.argv = ["x", "/tmp", "x", C1, "60", "1080p5994", "5"]
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "qc302_delay_acc.py")).read().rsplit("\nmain()", 1)[0]
acc = {"__file__": __file__, "__name__": "acc"}; exec(compile(src, "qc302_delay_acc.py", "exec"), acc)
q, tlib, lag, api = acc["q"], acc["tlib"], acc["lag"], acc["api"]; R = 60000 / 1001
D = os.path.join(tlib.T, "delay-long"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True)
q.setlang(); q.project(D, [C1, C2], 4, [True, True], [5, 10], os.path.join(D, "replay"), max_gb=40.0)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = "1080p5994"
def out(n, u): os.makedirs(os.path.join(D, n)); return dict(p["outputs"][1], name=n, recordFolder=os.path.join(D, n), source={"input": {"_0": u}})
p["outputs"] += [out("REC-A", q.U[4]), out("REC-B", q.U[5]),
                 {"kind": "stream", "name": "RTMP", "url": "rtmp://127.0.0.1:19355/live", "streamKey": "t", "videoCodec": "h264", "videoKbps": 6000}]
for o in p["outputs"]: o["videoKbps"] = 3000
json.dump(p, open(S, "w"))
recv = subprocess.Popen([lag.FF, "-v", "error", "-y", "-listen", "1", "-i", "rtmp://127.0.0.1:19355/live/t", "-c", "copy", "-f", "flv", os.path.join(D, "recv.flv")], stdin=subprocess.DEVNULL)
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
time.sleep(4); pid = tlib.pid()[0]; caf = subprocess.Popen(["caffeinate", "-i", "-w", str(pid)])
for k in range(4): n = f"Code{k + 1}"; api("LoopOn", input=n); api("AutoPauseOff", input=n); api("Play", input=n)
api("AddInput", value="MultiLayout|ML"); time.sleep(1)
busy = [subprocess.Popen([sys.executable, "-c", "while True: sum(i * i for i in range(20000))"]) for _ in range(BUSY)]
api("ReplayStartRecording"); time.sleep(1); api("StartRecording"); api("StartStreaming"); t0 = time.time(); samples = []; cuts = []
try:
    k = 0
    while time.time() - t0 < MIN * 60:
        time.sleep(10)
        try:
            r = q.hs.state()["render"]; rss, cpu = subprocess.run(["ps", "-o", "rss=,pcpu=", "-p", str(pid)], capture_output=True, text=True).stdout.split()
            samples.append({"t": round(time.time() - t0), "rss_mb": int(rss) // 1024, "cpu": float(cpu), "dropped": int(r["dropped"]), "maxMs": float(r["maxMs"]), "avgMs": float(r["avgMs"]), "stall": float(r["uiStallMs"]), "load": round(os.getloadavg()[0], 1)})
        except Exception as e: samples.append({"t": round(time.time() - t0), "error": str(e)[:80]})
        k += 1
        if k % 3 == 0: api("CutDirect", input=str(6 if (k // 3) % 2 else 5)); cuts.append(round(time.time() - t0, 1))
        if any(x.startswith("/Applications/HongMix") for x in subprocess.run(["ps", "-axo", "comm="], capture_output=True, text=True).stdout.splitlines()): print("STOP: his HongMix"); break
    dur = time.time() - t0; state = q.dstate(); api("StopRecording"); api("StopStreaming"); time.sleep(4); alive = tlib.alive()
finally:
    for b in busy: b.kill()
    tlib.quit_app(); time.sleep(2); recv.terminate()
res = {"minutes": round(dur / 60, 1), "no_crash": alive and not tlib.crashes(), "state_end": state, "drops": samples[-1].get("dropped"), "decks": {}}
good = [s for s in samples if "rss_mb" in s]; res["rss_mb"] = [good[2]["rss_mb"], good[len(good) // 2]["rss_mb"], good[-1]["rss_mb"]]
for key in ("cpu", "maxMs", "avgMs", "stall", "load"): v = [s[key] for s in good]; res[key] = {"avg": round(sum(v) / len(v), 2), "max": max(v)}
SRC = lag.grid(lag.decode(q.newest(D, "REC-SRC")), R)
for n, d in (("REC-A", 5), ("REC-B", 10)):
    f = q.newest(D, n); P = lag.grid(lag.decode(f), R); left, right = acc["audio"](f); w = {}
    spans = [("first 5 min", 20, 320)] + ([("at 30 min", 1800, 2100)] if dur > 2200 else []) + [("last 5 min", dur - 305, dur - 5), ("whole run", 20, dur - 5)]
    for name, a, b in spans:
        x = lag.analyse(P, SRC, int(a * R), int(b * R), round(d * R), base=0); x["black"] = sum(1 for t, c in P[int(a * R):int(b * R)] if c is None); x["sync"] = acc["sync"](P, right, a, b) if name != "whole run" else None
        ck, sil = acc["breaks"](left, a, b) if name != "whole run" else ([], 0); x["clicks"] = ck[:10]; x["silences"] = sil; w[name] = x
        print(n, name, x, flush=True)
    res["decks"][n] = w
pg = q.newest(D, "REC-PGM"); res["program_gaps"] = q.gaps(pg); res["cuts"] = len(cuts)
json.dump({"result": res, "samples": samples}, open(os.path.join(OUT, "long.json"), "w"), indent=1)
print(json.dumps({k: v for k, v in res.items() if k != "decks"}, ensure_ascii=False), flush=True); print("LONGDONE")
