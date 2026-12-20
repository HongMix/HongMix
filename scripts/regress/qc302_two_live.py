#!/usr/bin/env python3
"""3.0.2 #25: two poker tables that both come from outside: table 1 = the capture card, table 2 = another computer over the network (SRT). Hidden QC copy.
  qc302_two_live.py <out-dir> <label> <idle-clip.mov> port=9710 [latency=200 delay=300 min=15 wait=240 until=HHMM]
Program = SRT, recorded and streamed; Replay camera 1 = card, 2 = SRT; output A = the card <delay> s late, B = SRT <delay> s late, each with its own sound.
Both show the same clip at another place in it, so a table is told apart by comparing with what came in <delay> s earlier, picture by picture: the card's own recording for A, Program's for B. No address is written."""
import array, collections, glob, json, os, re, shutil, signal, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, CLIP = sys.argv[1:4]; K = dict(x.split("=", 1) for x in sys.argv[4:]); sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
PORT, LAT, DEL, MIN, WAIT, R, UNTIL, RTMP = int(K.get("port", 9710)), int(K.get("latency", 200)), float(K.get("delay", 300)), float(K.get("min", 15)), float(K.get("wait", 240)), 60000 / 1001, K.get("until", "2359"), 19421
D = os.path.join(tlib.T, "twolive"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True)
q.setlang(); q.project(D, [CLIP] * 3, 3, [True, True], [DEL, DEL], os.path.join(D, "replay"), max_gb=0.0, program_replay=False)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = "1080p5994"; p["programIndex"] = 1; p["replay"].update(codec="hevc", cameraIDs=[q.U[0], q.U[1], "", ""], keepGB=30)
CARD = q.card(q.U[0], "Card"); NAME = os.environ.get("HONGMIX_QC_CARD", "").partition("|")[2]; assert CARD, "the card is not there"
p["inputs"][0] = CARD; p["inputs"][1] = {"id": q.U[1], "kind": "stream", "name": "SRT", "url": f"srt://0.0.0.0:{PORT}?mode=listener&latency={LAT * 1000}"}
assert all(x["kind"] in ("media", "replay", "stream") or x is CARD for x in p["inputs"])
def rec(n, codec, src=None, bus="M"): f = os.path.join(D, n); os.makedirs(f); o = dict(p["outputs"][0], name=n, recordFolder=f, recordContainer="mp4", videoCodec=codec, videoKbps=5000, audioBus=bus); o.pop("source", None); o.update({"source": {"input": {"_0": src}}} if src else {}); return o
p["outputs"] = [rec("Raw", "hevc", q.U[0]), rec("PGM", "h264"), rec("A", "hevc", q.U[4], "A"), rec("B", "hevc", q.U[5], "B"), {"kind": "stream", "name": "Stream", "proto": "rtmp", "platformID": "", "rtmpServer": f"rtmp://127.0.0.1:{RTMP}/live", "streamKey": "t", "videoKbps": 3000, "outHeight": 720}]
json.dump(p, open(S, "w"))
if tlib.pid(): tlib.quit_app(); time.sleep(2)
SF = os.path.join(D, "stream.flv"); recv = subprocess.Popen([q.FF, "-v", "quiet", "-y", "-listen", "1", "-i", f"rtmp://127.0.0.1:{RTMP}/live/t", "-c", "copy", "-f", "flv", SF], stdin=subprocess.DEVNULL)
def at(tag, n, x): return next((dict(re.findall(r'(\w+)="([^"]*)"', m)) for m in re.findall(rf"<{tag} ([^>]*)>", x) if f'number="{n}"' in m), {})
marks = []; t0 = time.time(); alive = False; said = []; rate = ""; ended = began = 0
def look():
    x = tlib.state(); m = re.search(r"<encoderLoss[^>]*>", x); r = re.search(r'maxMs="([\d.]+)" dropped="(\d+)"', x); s = at("inputSrtStats", 2, x); f = lambda i: {k: i.get(k) for k in ("measuredFps", "maxGapMs", "late", "sourceDropped", "programReuseTicks", "audioSkips", "signalLost")}
    marks.append({"t": round(time.time() - t0, 1), "card": f(at("inputStats", 1, x)), "srt_in": f(at("inputStats", 2, x)), "srt": {k: s.get(k) for k in ("connected", "rttMs", "lossPercent", "lost", "retransmitted", "dropped", "rateMbps", "bufferMs", "latencyMs")}, "max_ms": float(r.group(1)), "drops": int(r.group(2)), "loss": {k: int(v) for k, v in re.findall(r'(\w+)="(\d+)"', m.group(0)) if int(v)}, "delay": {c: {k: y.get(k) for k in ("mode", "delay", "distance", "building", "camera", "warning")} for c, y in q.dstate().items()}, "holes": str(api("TestReplayTrace", value="holes")[1])[:60], "free": round(shutil.disk_usage(D).free / 1e9, 1)}); return marks[-1]
def call(n, **k): r = str(api(n, timeout=30, **k)[1])[:120]; said.append((n, r if "success" not in r.lower() and "ok" not in r.lower() else "ok"))
late = lambda: time.strftime("%H%M") >= UNTIL
held = []
def strings(tag, keep=None):      # strings the app made and never let go of
    h = subprocess.run(["heap", str(pid)], capture_output=True, text=True, timeout=90).stdout; c = lambda n: next((int(m.group(1)) for m in re.finditer(r"^ +(\d+) +\d+ +[\d.]+ +(.*?)\s{2,}", h, re.M) if m.group(2) == n), 0)
    held.append((tag, round(time.time() - t0), c("CFString"), c("CFString (Storage)"), c("@autoreleasepool content"))); print("STRINGS", LABEL, *held[-1], flush=True)
    if keep: open(keep, "w").write(subprocess.run(["stringdups", str(pid)], capture_output=True, text=True, timeout=90).stdout)
try:
    assert tlib.launch(), "launch failed"
    time.sleep(3); rate = tlib.rate(); pid = int(tlib.pid()[0]); ok = False; print("LISTENING", LABEL, time.strftime("%T"), flush=True)
    while time.time() - t0 < WAIT and not ok and not late(): v = look(); ok = all(float(v[k]["measuredFps"] or 0) > 50 for k in ("card", "srt_in")); time.sleep(.5)
    if not ok: print("NOTHING", LABEL, marks[-1], flush=True); sys.exit(1)
    for n, on in (("SRT", 1), ("Card", 0), ("Code3", 0)): api("AudioAutoOff", input=n); api("AudioOn" if on else "AudioOff", input=n)
    for n, b in (("Replay A", "A"), ("Replay B", "B")): api("AudioAutoOff", input=n); api("AudioBusOn", input=n, value=b); api("AudioBusOff", input=n, value="M"); api("AudioOn", input=n)
    call("ReplaySelectChannelB"); call("ReplayBCamera2"); api("CutDirect", input="SRT"); time.sleep(3)
    t0 = time.time(); marks.clear(); call("StartRecording"); call("StartStreaming"); time.sleep(4); began = time.time() - t0; call("ReplayStartRecording"); time.sleep(2); call("ReplayACamera1"); call("ReplayBCamera2"); time.sleep(1); print("RUNNING", LABEL, time.strftime("%T"), look(), flush=True)
    if K.get("strings") and not late(): time.sleep(0 if K.get("early") != "1" else 120); K.get("early") == "1" and strings("after 2 min")
    while time.time() - t0 < MIN * 60 and not late() and marks[-1]["free"] > 32: time.sleep(10); look()
    ended = time.time() - t0; time.sleep(1)      # judged up to here; now what the app holds, and which thread gives it back when it ends (heap stops the app for a moment)
    strings("all on", K.get("strings")); call("StopRecording"); time.sleep(4); strings("recordings off"); call("StopStreaming"); time.sleep(4); strings("stream off"); call("ReplayStopRecording"); time.sleep(4); strings("replay off"); alive = bool(tlib.alive()) and int(tlib.pid()[0]) == pid
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    recv.terminate(); recv.wait(); shutil.rmtree(os.path.join(D, "replay"), ignore_errors=True)
print("COUNTING", LABEL, time.strftime("%T"), flush=True)
one = lambda n: max(glob.glob(os.path.join(D, n, "**", "*.mp4"), recursive=True), key=os.path.getsize); FILES = {"PGM": one("PGM"), "Stream": SF, "Raw": one("Raw"), "A": one("A"), "B": one("B")}
with ThreadPoolExecutor(5) as ex: G = dict(zip(FILES, ex.map(lambda f: lag.grid(lag.decode(f), R), FILES.values())))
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
def against(raw, g, d, lo, hi):      # the output must be what came in d seconds earlier, picture for picture, also where the source itself showed one twice
    w = [c for _, c in raw]; x = [c for _, c in g]; i, j = round(lo * R), min(round(hi * R), len(x))
    def diff(s, n=1): y = range(max(i, s), min(j, len(w) + s), n); return sum(x[k] != w[k - s] for k in y), len(y)
    if j - i < 1000: return None
    s = min(range(round(d * R) - 60, round(d * R) + 61), key=lambda s: diff(s, 7)[0] if diff(s, 7)[1] > 50 else 9e9); b, n = diff(s); return {"later": s, "seconds": round(s / R, 3), "pictures": n, "bad": b, "against_live": diff(0, 7)[0]}
res = {"label": LABEL, "args": K, "rate": rate, "alive": alive, "minutes": round(ended / 60, 1), "said": said, "strings": held, "marks": marks, "files": {}}; good = alive
for n, f in FILES.items():
    g = [y for y in G[n] if y[0] - G[n][0][0] < ended - 1]; z = collections.Counter(); w = []; loops = 0
    for (_, a), (t, b) in zip(g, g[1:]):
        if b == lag.LOST: k = "lost"
        elif b is None: k = "unreadable"
        elif a is None or a == lag.LOST or b - a == 1: continue
        elif a - b > 5000: loops += 1; continue
        else: k = "twice" if a == b else "skipped"
        z[k] += 1; w.append((round(t - g[0][0], 2), k, b - a if k == "skipped" else 0))
    x = json.loads(subprocess.run([q.FP, "-v", "error", "-select_streams", "v", "-show_entries", "stream=codec_name,width,height,r_frame_rate", "-of", "json", f], capture_output=True, text=True).stdout)["streams"][0]
    r = {"pictures": len(g), "lost": z["lost"], "twice": z["twice"], "skipped": z["skipped"], "unreadable": z["unreadable"], "clip_began_again": loops, "where": w[:40] if n in ("PGM", "Stream") else [], **x}
    if n in "AB": lo, hi = began + DEL + 5, ended - 2; r["delayed"] = against(G["Raw" if n == "A" else "PGM"], g, DEL, lo, hi); r["other_table"] = against(G["PGM" if n == "A" else "Raw"], g, DEL, lo, hi); good &= bool(r["delayed"]) and not r["delayed"]["bad"] and not z["lost"]
    elif n == "Raw": good &= not z["lost"]
    else: good &= not (z["lost"] or z["twice"] or z["skipped"] or z["unreadable"])
    if n != "Stream": r["sound_ms"] = sound(f, [y for y in g])
    res["files"][n] = r; print("ROW", LABEL, n, r, flush=True)
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1, ensure_ascii=False); e = marks[-1]; hol = [x for x in re.findall(r"(\d+)/(\d+)", e["holes"]) if int(x[1])]
print("PASS" if good and not e["loss"] and not e["drops"] and not hol else "FAIL", LABEL, "minutes", res["minutes"], "alive", alive, "srt", e["srt"], "srt_in", e["srt_in"], "card", e["card"], "counted", e["loss"], "drops", e["drops"], "replay holes", hol, "delay", e["delay"], "said", [x for x in said if x[1] != "ok"], flush=True)
import gzip
with gzip.open(os.path.join(OUT, LABEL + ".numbers.json.gz"), "wt") as y: json.dump(G, y)
shutil.rmtree(D, ignore_errors=True)
