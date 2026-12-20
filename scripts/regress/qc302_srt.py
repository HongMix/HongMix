#!/usr/bin/env python3
"""3.0.2 #25: another computer sends its numbered clip over the network (SRT) into a hidden QC copy, beside the capture card. This Mac listens, the other one calls.
  qc302_srt.py <out-dir> <label> <program-clip.mov> port=9710 [latency=200 sec=600 wait=600 cut=90 until=HHMM]
1 min to see that picture and sound arrive, then SRT on Program, recorded <sec> s; then <cut> s in which the sender stops for 10 s and starts again. Read picture by picture afterwards. No address of either computer is written."""
import array, collections, glob, json, os, re, shutil, signal, subprocess, sys, time
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIP = sys.argv[1:4]; K = dict(x.split("=", 1) for x in sys.argv[4:]); sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
PORT, LAT, SEC, WAIT, CUT, R, UNTIL = int(K.get("port", 9710)), int(K.get("latency", 200)), float(K.get("sec", 600)), float(K.get("wait", 600)), float(K.get("cut", 90)), 60000 / 1001, K.get("until", "2359")
D = os.path.join(tlib.T, "srt"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True)
q.setlang(); q.project(D, [CLIP] * 4, 4, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5, program_replay=False)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = "1080p5994"; p["programIndex"] = 2
CARD = q.card(q.U[1], "Card"); NAME = os.environ.get("HONGMIX_QC_CARD", "").partition("|")[2]
p["inputs"] = [{"id": q.U[0], "kind": "stream", "name": "SRT", "url": f"srt://0.0.0.0:{PORT}?mode=listener&latency={LAT * 1000}"}, CARD or dict(p["inputs"][1], name="Card"), p["inputs"][2]]; p["replay"]["cameraIDs"] = ["", "", "", ""]
def rec(n): f = os.path.join(D, n); os.makedirs(f); o = dict(p["outputs"][0], name=n, recordFolder=f, recordContainer="mp4", videoCodec="h264", videoKbps=12000); o.pop("source", None); return o
p["outputs"] = [rec("PGM")]; json.dump(p, open(S, "w"))
if tlib.pid(): tlib.quit_app(); time.sleep(2)
at = lambda tag, x: (lambda m: dict(re.findall(r'(\w+)="([^"]*)"', m.group(1))) if m else {})(re.search(rf'<{tag} ([^>]*number="1"[^>]*)>', x))
line = []; files = []; alive = False; t0 = time.time(); stopped = ""
def look(tag):
    x = tlib.state(); i, s, a = at("inputStats", x), at("inputSrtStats", x), at("inputAudioQueueStats", x); r = re.search(r'maxMs="([\d.]+)" dropped="(\d+)"', x); m = re.search(r"<encoderLoss[^>]*>", x)
    v = {"t": round(time.time() - t0, 1), "at": tag, **{k: i.get(k) for k in ("w", "h", "measuredFps", "maxGapMs", "late", "sourceDropped", "programReuseTicks", "audioSkips", "audioBufferMs", "signalLost")}, "srt": {k: s.get(k) for k in ("connected", "rttMs", "lossPercent", "lost", "retransmitted", "dropped", "rateMbps", "bufferMs", "latencyMs")}, "drops": int(r.group(2)), "loss": {k: int(b) for k, b in re.findall(r'(\w+)="(\d+)"', m.group(0)) if int(b)}}
    if CARD: v["card_fps"] = q.card_runs(NAME, .1)[1].get("measuredFps")
    line.append(v); return v
late = lambda: time.strftime("%H%M") >= UNTIL
def go(name, sec):      # one recording of Program
    had = set(glob.glob(D + "/PGM/**/*.mp4", recursive=True)); api("StartRecording"); a = time.time(); nxt = 0; last = None
    while time.time() - a < sec and not late():
        v = look(name); on = float(v["measuredFps"] or 0) > 20
        if on != last and last is not None: print("SRT", LABEL, "pictures", "again" if on else "gone", time.strftime("%T"), v["t"], flush=True)
        last = on
        if time.time() - a > nxt: print("AT", LABEL, v, flush=True); nxt += 60
        time.sleep(.2 if name == "cut" else 1)
    look(name); api("StopRecording"); time.sleep(4); files.append((name, round(time.time() - a - 4, 1), (set(glob.glob(D + "/PGM/**/*.mp4", recursive=True)) - had).pop()))
try:
    assert tlib.launch(), "launch failed"
    time.sleep(3); rate = tlib.rate(); pid = int(tlib.pid()[0]); api("LoopOn", input="Code3"); api("Play", input="Code3")
    for n, on in (("SRT", 1), ("Card", 0), ("Code3", 0)): api("AudioAutoOff", input=n); api("AudioOn" if on else "AudioOff", input=n)
    print("LISTENING", LABEL, rate, "card", bool(CARD), time.strftime("%T"), flush=True); ok = False
    while time.time() - t0 < WAIT and not ok and not late(): v = look("wait"); ok = float(v["measuredFps"] or 0) > 50; time.sleep(.5)
    if not ok: print("NOTHING", LABEL, line[-1], flush=True); sys.exit(1)
    print("CONNECTED", LABEL, time.strftime("%T"), line[-1], flush=True); api("CutDirect", input="SRT"); time.sleep(3); go("minute", 60); print("MINUTE", LABEL, time.strftime("%T"), line[-1], flush=True)
    go("long", SEC); print("STOPNOW", LABEL, time.strftime("%T"), "the sender may stop for 10 s", flush=True)
    if CUT and not late(): go("cut", CUT)
    alive = bool(tlib.alive()) and int(tlib.pid()[0]) == pid
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
print("COUNTING", LABEL, time.strftime("%T"), flush=True)
def sound(f, g):      # a tone starts with every 120th picture's neighbour (c % 60 == 1 as from the card): how far from its picture
    raw = array.array("h"); raw.frombytes(subprocess.run([q.FF, "-v", "error", "-i", f, "-map", "0:a:0", "-af", "aresample=48000:async=1:first_pts=0,pan=mono|c0=c1,highpass=f=800,lowpass=f=1300,aresample=12000", "-f", "s16le", "-"], capture_output=True).stdout)
    mx = max(raw, default=0); on = []; last = -999
    if mx < 300: return {"level": mx}
    for k in range(0, len(raw), 60):
        if max(raw[k:k + 60]) > mx * .3:
            if k // 60 - last > 100: on.append(next(y for y in range(k, k + 60) if abs(raw[y]) > mx * .3) / 12000)
            last = k // 60
    f0 = g[0][0]; best = None      # the picture a tone belongs to: the number (mod 60) most of them start at
    near = collections.Counter(); T = [t - f0 for t, _ in g]
    for b in on: k = min(len(g) - 1, max(0, round(b * R))); c = g[k][1]; isinstance(c, int) and c >= 0 and near.update([c % 60])
    w = near.most_common(1)[0][0] if near else None; M = [t - f0 for (_, b), (t, c) in zip(g, g[1:]) if isinstance(c, int) and c >= 0 and c % 60 == w and b == c - 1]; off = []
    for b in on:
        z = [b - m for m in M if abs(b - m) < .3]
        if z: off.append(min(z, key=abs) * 1000)
    third = len(off) // 3; mid = lambda z: round(sorted(z)[len(z) // 2], 1) if z else None; return {"level": mx, "beeps": len(on), "with_pictures_mod60": near.most_common(3), "first_third": mid(off[:third]), "last_third": mid(off[-third:]) if third else None, "least": round(min(off), 1) if off else None, "most": round(max(off), 1) if off else None}
res = {"label": LABEL, "args": K, "rate": rate, "card": bool(CARD), "alive": alive, "line": line, "files": {}}; good = alive
for name, sec, f in files:
    G = lag.grid(lag.decode(f), R); z = collections.Counter(); w = []; loops = 0
    for (_, a), (t, b) in zip(G, G[1:]):
        if b == lag.LOST: k = "lost"
        elif b is None: k = "unreadable"
        elif a is None or a == lag.LOST: continue
        elif b - a == 1: continue
        elif a - b > 5000: loops += 1; continue      # the sender's clip begins again
        else: k = "twice" if a == b else "skipped"
        z[k] += 1; w.append((round(t - G[0][0], 2), k, b - a if k == "skipped" else 0))
    x = json.loads(subprocess.run([q.FP, "-v", "error", "-select_streams", "v", "-show_entries", "stream=codec_name,width,height,r_frame_rate", "-of", "json", f], capture_output=True, text=True).stdout)["streams"][0]
    r = {"seconds": sec, "pictures": len(G), "lost": z["lost"], "twice": z["twice"], "skipped": z["skipped"], "unreadable": z["unreadable"], "clip_began_again": loops, "where": w[:40], "sound_ms": sound(f, G), **x}; res["files"][name] = r; print("ROW", LABEL, name, r, flush=True)
    if name != "cut": good &= not (z["lost"] or z["twice"] or z["skipped"] or z["unreadable"]) and len(G) > 2000
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1, ensure_ascii=False)
v = [x for x in line if x["at"] in ("minute", "long")]; e = v[-1] if v else {}
print("PASS" if good and not e.get("loss") and not e.get("drops") else "FAIL", LABEL, "srt at the end", e.get("srt"), "counted", e.get("loss"), "drops", e.get("drops"), "reuse", e.get("programReuseTicks"), flush=True)
shutil.rmtree(D, ignore_errors=True)
