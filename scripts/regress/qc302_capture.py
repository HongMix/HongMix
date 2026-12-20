#!/usr/bin/env python3
"""3.0.2: a real source: a numbered clip (59.94, 24 cells in the top 120 lines, 1 kHz with every 60th picture) played full screen on another computer, in through a USB capture card that the operator connected. Hidden QC copy, 1080p59.94.
  qc302_capture.py <out-dir> <label> <listcap> "<the card's exact name>" [sec=300 check=1 (only look what is connected)]
Only that device is opened, by its ID. A built-in, Continuity or virtual camera is refused, and nothing is opened when the name fits none or several.
Output PGM = the card, outputs A and B = Replay A 5 s and Replay B 10 s late, both of this one source; Replay records it. The screen runs at 60.00 and the clip at 59.94: about every 16.7 s one picture is shown twice, before HongMix.
What PGM and the delayed copy do not have alike, what Replay lacks, and what the app took too late from the card is HongMix's."""
import array, collections, glob, json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT, LABEL, LIST, NAME = sys.argv[1:5]; K = dict(x.split("=", 1) for x in sys.argv[5:]); sys.argv = ["x", "lib"]; R = 60000 / 1001; SEC = float(K.get("sec", 300)); N = 35964
dev = [x.split("\t") for x in subprocess.run([LIST], capture_output=True, text=True).stdout.split("\n") if x]; NO = ("facetime", "macbook", "virtual", "iphone", "ipad", "obs", "ndi", "desk view", "데스크뷰")
fit = [d for d in dev if d[0] == "VIDEO" and "External" in d[2] and d[5] == "1970496032" and d[3] == NAME and not any(n in d[3].lower() for n in NO)]
for d in dev:
    if d[0] != "FORMAT" or fit and d[1] == fit[0][1]: print("DEVICE", *d[2 if d[0] == "FORMAT" else 0:], flush=True)
if len(fit) != 1 or not NAME: print("FAIL", LABEL, "no single capture card fits", repr(NAME), [d[3] for d in fit]); sys.exit(1)
CARD = fit[0]; snd = [d for d in dev if d[0] == "SOUND" and d[3] == NAME]
print("CARD", CARD[3], "sound", [d[3] for d in snd], flush=True)
if K.get("check") == "1": sys.exit(0)
import qc302_simple_delay as q, tlib
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
D = os.path.join(tlib.T, "capture"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); HW = os.path.join(D, "hw.txt")
q.setlang(); q.project(D, ["x"], 1, [True, True], [5, 10], os.path.join(D, "replay"), max_gb=10, program_replay=False)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = K.get("project", "1080p5994"); p["replay"]["codec"] = "hevc"
p["inputs"][0] = {"id": q.U[0], "kind": "camera", "name": "Card", "cameraID": CARD[1], "audioDeviceID": snd[0][1] if snd else "", "cameraFormat": K.get("format", "")}
assert p["inputs"][0]["cameraID"] and all(x["kind"] in ("camera", "replay") for x in p["inputs"]) and sum(x["kind"] == "camera" for x in p["inputs"]) == 1
def rec(n, src=None): f = os.path.join(D, n); os.makedirs(f, exist_ok=True); o = dict(p["outputs"][0], name=n, recordFolder=f, recordContainer="mp4", videoCodec="h264", videoKbps=20000); o.pop("source", None); o.update({"source": {"input": {"_0": src}}} if src else {}); return o
p["outputs"] = [rec("PGM"), rec("A", q.U[4]), rec("B", q.U[5])]; json.dump(p, open(S, "w"))
os.environ["HONGMIX_LAUNCH_ENV"] = (os.environ.get("HONGMIX_LAUNCH_ENV", "") + " HONGMIX_QC_HW=" + HW).strip()
if tlib.pid(): tlib.quit_app(); time.sleep(2)
stat = lambda: [dict(re.findall(r'(\w+)="([^"]*)"', m)) for m in re.findall(r"<inputStats ([^>]*)>", tlib.state()) if 'number="1"' in m][:1]
GEO = [0, 1920]      # where the 24 cells stand: 1920 wide, or between black edges when the computer sends 4096x2160 and the card squeezes that into 1920
def read(f, geo=None):
    x0, w = geo or GEO; r = subprocess.run([q.FF, "-v", "info", "-i", f, "-map", "0:v", "-vf", "format=gray,crop=1920:24:0:40,scale=1920:1:flags=area,showinfo", "-fps_mode", "passthrough", "-f", "rawvideo", "-"], capture_output=True)
    T = [float(x) for x in re.findall(rb"pts_time:\s*([-\d.]+)", r.stderr)]; out = []
    for i in range(min(len(r.stdout) // 1920, len(T))):
        row = r.stdout[i * 1920:(i + 1) * 1920]; lum = [row[round(x0 + (k + .5) * w / 24)] for k in range(24)]; c = int("".join("1" if l > 128 else "0" for l in lum), 2)
        out.append((T[i], c if all(l < 70 or l > 185 for l in lum) and 1 <= c <= N else None))
    return out
marks = []; alive = False
try:
    assert tlib.launch(), "launch failed"
    t = time.time(); rate = tlib.rate()
    while time.time() - t < 60 and not (stat() and float(stat()[0].get("measuredFps", 0)) > 10): time.sleep(1)      # time for the operator to answer macOS's question about the camera
    st = stat()[0]; print("INPUT", st, flush=True); assert float(st["measuredFps"]) > 10, "no picture from the card: " + st.get("status", "")
    if "project" in K: time.sleep(4); st = stat()[0]; print("AUTO project", rate, "card", {k: st.get(k) for k in ("w", "h", "measuredFps", "status")}, flush=True); raise SystemExit(0)
    api("AudioAutoOff", input="Card"); api("AudioOn", input="Card"); api("CutDirect", input="Card"); time.sleep(2); api("StartRecording"); time.sleep(4); api("StopRecording"); time.sleep(3); f = sorted(glob.glob(os.path.join(D, "PGM", "**", "*.mp4"), recursive=True))[-1]; GEO[:] = max(([0, 1920], [60, 1800]), key=lambda x: sum((b[1] - a[1]) % N in (0, 1, 2) for a, b in zip(read(f, x), read(f, x)[1:]) if a[1] and b[1])); print("CELLS", GEO, flush=True); g = read(f); c = [x[1] for x in g if x[1]]      # is the number there to read at all, before 5 minutes go into it?
    pic = os.path.join(OUT, LABEL + "-first.png"); subprocess.run([q.FF, "-v", "error", "-y", "-ss", "1", "-i", f, "-frames:v", "1", pic]); subprocess.run(["rm", "-f", f]); st = stat()[0]
    edge = subprocess.run([q.FF, "-v", "error", "-i", pic, "-vf", "scale=96:54:flags=area,format=gray", "-f", "rawvideo", "-"], capture_output=True).stdout; side = [max(edge[y * 96 + x] for y in range(54)) for x in (0, 95)]
    run = sum((b - a) % N in (0, 1, 2) for a, b in zip(c, c[1:])); print("PROBE read", len(c), "of", len(g), "in order", run, "first", c[:8], "brightest at the left and right edge", side, "input", {k: st.get(k) for k in ("w", "h", "fps", "measuredFps", "status")}, pic, flush=True)
    assert K.get("look") or len(g) > 100 and len(c) > .95 * len(g) and run > .95 * (len(c) - 1), "the numbers cannot be read, 5 minutes not spent"
    if K.get("look"): time.sleep(float(K["look"])); print("LOOK", {k: stat()[0].get(k) for k in ("w", "h", "fps", "measuredFps", "status")}, flush=True); raise SystemExit(0)
    s0 = int(stat()[0]["sourceDropped"]); api("ReplayStartRecording"); time.sleep(13); api("StartRecording"); t0 = time.time()
    while time.time() - t0 < SEC: time.sleep(min(15, max(.1, SEC - time.time() + t0))); r = q.hs.state()["render"]; marks.append(dict(stat()[0], t=round(time.time() - t0), drops=r["dropped"], max_ms=r["maxMs"]))
    holes = str(api("TestReplayTrace", value="holes")[1])[:60]; m = re.search(r"<encoderLoss[^>]*>", tlib.state()); loss = {k: int(v) for k, v in re.findall(r'(\w+)="(\d+)"', m.group(0)) if int(v)}; dropped = int(stat()[0]["sourceDropped"]) - s0; api("StopRecording"); time.sleep(4); alive = tlib.alive(); api("ReplayStopRecording")
finally:
    if tlib.pid(): tlib.quit_app()
def beeps(f):
    raw = array.array("h"); raw.frombytes(subprocess.run([q.FF, "-v", "error", "-i", f, "-map", "0:a:0", "-af", "aresample=48000:async=1:first_pts=0,pan=mono|c0=c0,highpass=f=800,lowpass=f=1300", "-f", "s16le", "-"], capture_output=True).stdout); mx = max(raw, default=0); on = []; last = -99999
    if mx < 300: return mx, []
    for k, v in enumerate(raw):
        if v > mx * .3:
            if k - last > 24000: on.append(k / 48000)
            last = k
    return mx, on
CLIP = os.path.expanduser(K.get("clip", "~/Desktop/HongMix/캡처카드-시험-영상.mp4")); head = os.path.join(D, "head.mp4")
subprocess.run([q.FF, "-v", "error", "-t", "8", "-i", CLIP, "-c", "copy", head]); hp = read(head, [0, 1920]); hb = beeps(head)[1]      # which numbers carry the tone, and how far the clip's own sound is off
near = [min(hp, key=lambda g: abs(g[0] - b)) for b in hb if b > .5]; PH = collections.Counter(c % 60 for _, c in near if c).most_common(1)[0][0]; own = sorted((b - t) * 1000 for b, (t, c) in zip([b for b in hb if b > .5], near)); own = own[len(own) // 2]
print("CLIP tone with numbers", [c for _, c in near], "own offset ms", round(own, 1), flush=True)
res = {"label": LABEL, "card": CARD[3:], "rate": rate, "marks": marks, "source_dropped": dropped, "holes": holes, "counted": loss, "alive": alive, "files": {}}; G = {}
for n in ("PGM", "A", "B"):
    f = sorted(glob.glob(os.path.join(D, n, "**", "*.mp4"), recursive=True))[-1]; v = json.loads(subprocess.run([q.FP, "-v", "error", "-show_streams", "-of", "json", f], capture_output=True, text=True).stdout)["streams"]; v = [s for s in v if s["codec_type"] == "video"][0]
    g = G[n] = read(f); hole = sum(round((b[0] - a[0]) * R) - 1 for a, b in zip(g, g[1:])); rep = []; skip = []; none = sum(c is None for _, c in g)
    for (ta, a), (tb, b) in zip(g, g[1:]):
        if a is None or b is None: continue
        d = (b - a) % N
        if d == 0: rep.append(round(tb, 2))
        elif d != 1: skip.append((round(tb, 2), d - 1 if d < N // 2 else d - 1 - N))
    mx, on = beeps(f); M = [t - g[0][0] for (_, a), (t, c) in zip(g, g[1:]) if c is not None and c % 60 == PH and a != c]; off = sorted((min((b - m for b in on), key=abs) * 1000 - own) for m in M) if on else []
    res["files"][n] = {"codec": v["codec_name"], "profile": v["profile"], "size": f"{v['width']}x{v['height']}", "fps": v["r_frame_rate"], "pictures": len(g), "missing_in_file": hole, "unreadable": none, "twice": len(rep), "twice_at": rep[:40], "left_out": sum(x[1] for x in skip), "left_out_at": skip[:40], "sound_level": mx, "beeps": len(on), "sound_minus_picture_ms": [round(off[0], 1), round(off[len(off) // 2], 1), round(off[-1], 1)] if off else None}
    print("ROW", LABEL, n, res["files"][n], flush=True)
P = [c for _, c in G["PGM"]]; copies = {}      # each copy must be the same as Program, picture for picture, also where the screen showed one twice
for n, want in (("A", 5), ("B", 10)):
    A = [c for _, c in G[n]]; best = None
    for s in range(round(want * R) - 20, round(want * R) + 21):
        z = [(x, y) for x, y in zip(P, A[s:])]; bad = sum(x != y for x, y in z); best = min(best or (9e9, 0, 0), (bad, s, len(z)))
    copies[n] = {"seconds_set": want, "pictures_later": best[1], "seconds": round(best[1] / R, 3), "compared": best[2], "different": best[0]}
res["delay_against_pgm"] = copies; best = (sum(x["different"] for x in copies.values()) + sum(abs(x["seconds"] - x["seconds_set"]) > .1 for x in copies.values()),); exp = SEC * (60 - R); pg = res["files"]["PGM"]; res["expected_from_the_screen"] = round(exp, 1)
hol = [x for x in re.findall(r"(\d+)/(\d+)", holes) if int(x[1])]; whole = alive and not loss and not dropped and not hol and not best[0] and all(not x["missing_in_file"] and not x["unreadable"] for x in res["files"].values()) and pg["twice"] <= exp + 3 and pg["left_out"] <= exp + 3 and not any(int(m["drops"]) for m in marks)
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1, ensure_ascii=False)
print("PASS" if whole else "FAIL", LABEL, CARD[3], rate, "in", {k: marks[-1].get(k) for k in ("w", "h", "fps", "measuredFps", "jitterMs", "maxGapMs", "late", "status")}, "taken too late from the card", dropped, "counted", loss, "replay", holes, "delay against PGM", res["delay_against_pgm"], "screen 60.00 against 59.94 explains about", round(exp), "twice and", round(exp), "left out", flush=True)
shutil.rmtree(D, ignore_errors=True)
