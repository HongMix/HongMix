#!/usr/bin/env python3
"""3.0.2: two poker tables, each sent out 30 min to 2 h later on an output of its own with its own sound, while Program shows something else. Hidden QC copy, clips only.
  qc302_tables.py <out-dir> <label> <table1.mov> <table2.mov> <program.mov> plan=two|one [min=100 d1=1800 d2=3600 change=45 lock=1]
table clips: pictures numbered 0… and 2097152… (mkstillclip.sh), longer than any two delays are alike. Output 2 = Replay A (bus A), Output 3 = Replay B (bus B), written to files in place of a DeckLink.
two: A and B both d1 late from the start; after <change> minutes both d2 late. Locked; LIVE and Replay are tried and must be refused. one: A d2 late; B works as Replay all the time (oldest, 1 min, 3 min
ago, every speed, backwards, pause, frames). Program goes to table 1 and 2 for 8 s every 10 minutes: there its numbers say how late each output really is. Clips are exported meanwhile.
Read picture by picture afterwards: what each output showed from its first to its last picture."""
import collections, glob, json, os, re, shutil, signal, subprocess, sys, threading, time
from concurrent.futures import ThreadPoolExecutor
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
ARGV = list(sys.argv); OUT, LABEL, CL = sys.argv[1], sys.argv[2], sys.argv[3:6]; K = dict(x.split("=", 1) for x in sys.argv[6:]); sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib, qc302_lag as lag
from tlib import api
import array
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
PLAN = K.get("plan", "two"); TWO = PLAN == "two"; MIN, D1, D2, CH = float(K.get("min", 100 if TWO else 150)), float(K.get("d1", 1800)), float(K.get("d2", 3600 if TWO else 7200)), float(K.get("change", 45)); R = 60000 / 1001; MARGIN = float(K.get("free", 32))
D = os.path.join(tlib.T, "tables"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); os.makedirs(OUT, exist_ok=True); PORT = 19401; HW = os.path.join(D, "hw.txt")
free = lambda: shutil.disk_usage(os.path.expanduser("~")).free / 1e9
def clipframes(f): return int(json.loads(subprocess.run([q.FP, "-v", "error", "-select_streams", "v", "-show_entries", "stream=nb_frames", "-of", "json", f], capture_output=True, text=True).stdout)["streams"][0]["nb_frames"])
LOOP = [clipframes(c) for c in CL]
q.setlang(); q.project(D, CL, 3, [True, TWO], [D1 if TWO else D2, D1], os.path.join(D, "replay"), max_gb=0.0, program_replay=False)
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S)); p["formatID"] = "1080p5994"; p["programIndex"] = 2; p["replay"].update(codec="hevc", cameraIDs=[q.U[0], q.U[1] if TWO else "", "", ""], keepGB=30)
CARD = q.card(q.U[0], "Code1") if K.get("card") == "1" else None; NAME = os.environ.get("HONGMIX_QC_CARD", "").partition("|")[2]
if CARD: p["inputs"][0] = CARD; LOOP[0] = int(K.get("cardloop", 35964))
assert all(x["kind"] in ("media", "replay") or x is CARD for x in p["inputs"])
def rec(n, kb, src=None, bus="M"): f = os.path.join(D, n); os.makedirs(f, exist_ok=True); o = dict(p["outputs"][0], name=n, recordFolder=f, recordContainer="mp4", videoCodec="h264", videoKbps=kb, audioBus=bus); o.pop("source", None); o.update({"source": {"input": {"_0": src}}} if src else {}); return o
p["outputs"] = ([dict(rec("Raw", 5000, q.U[0]), videoCodec="hevc")] if CARD else []) + [rec("PGM", 5000), dict(rec("A", 5000 if CARD else 3000, q.U[4], "A"), videoCodec="hevc"), dict(rec("B", 3000, q.U[5], "B"), videoCodec="hevc"), {"kind": "stream", "name": "Stream", "proto": "rtmp", "platformID": "", "rtmpServer": f"rtmp://127.0.0.1:{PORT}/live", "streamKey": "t", "videoKbps": 3000, "outHeight": 720}]
json.dump(p, open(S, "w"))
os.environ["HONGMIX_LAUNCH_ENV"] = (os.environ.get("HONGMIX_LAUNCH_ENV", "") + " HONGMIX_QC_HW=" + HW).strip()
if tlib.pid(): tlib.quit_app(); time.sleep(2)
SF = os.path.join(D, "stream.flv"); recv = subprocess.Popen([q.FF, "-v", "quiet", "-y", "-listen", "1", "-i", f"rtmp://127.0.0.1:{PORT}/live/t", "-c", "copy", "-f", "flv", SF], stdin=subprocess.DEVNULL)
R0 = lambda: time.clock_gettime(time.CLOCK_UPTIME_RAW); t0 = 0; log = []; marks = []; cuts = []; why = ""; alive = False; HWL = []
now = lambda: R0() - t0
def call(*a, want=None, **k): t = now(); r = str(api(*a, timeout=30, **k)[1])[:130]; good = (want in r) if want else ("success" in r.lower() or "ok" in r.lower()); log.append({"t": round(t, 2), "what": " ".join([a[0], *map(str, k.values())]), "said": r if not good or want else "ok", "good": good}); return r
def sh(*a): return subprocess.run(a, capture_output=True, text=True).stdout
def look():
    x = tlib.state(); m = re.search(r"<encoderLoss[^>]*>", x); r = re.search(r'maxMs="([\d.]+)" dropped="(\d+)"', x); pid = tlib.pid()[0]; rss = sh("/usr/bin/footprint", str(pid)); f = re.search(r"Footprint: +([\d.]+) +([KMG])B", rss)
    marks.append({"t": round(now()), "loss": {k: int(v) for k, v in re.findall(r'(\w+)="(\d+)"', m.group(0)) if int(v)}, "max_ms": float(r.group(1)), "drops": int(r.group(2)), "mb": round(float(f.group(1)) * {"K": 1 / 1024, "M": 1, "G": 1024}[f.group(2)]) if f else None, "free": round(free(), 1), "replay_gb": round(sum(os.path.getsize(y) for y in glob.glob(os.path.join(D, "replay", "**", "*.bin"), recursive=True)) / 1e9, 2),
                  "delay": {c: {k: v for k, v in y.items() if k in ("mode", "delay", "distance", "building", "locked", "max", "warning")} for c, y in q.dstate().items()}, "holes": str(api("TestReplayTrace", value="holes")[1])[:90], "therm": " ".join(sh("pmset", "-g", "therm").split())[-60:], "swap": sh("sysctl", "-n", "vm.swapusage").strip()[:60], "top": [" ".join(y.split()[:2])[-60:] for y in sh("ps", "-Aro", "pcpu=,comm=").split("\n")[:5]]})
    if CARD:
        st = q.card_runs(NAME, .1)[1]; marks[-1]["card"] = {k: st.get(k) for k in ("w", "h", "measuredFps", "maxGapMs", "late", "sourceDropped", "programReuseTicks", "audioSkips", "audioBufferMs", "signalLost")}
    print("AT", LABEL, marks[-1].get("card", ""), {k: marks[-1][k] for k in ("t", "loss", "drops", "mb", "free", "replay_gb", "holes", "delay")}, flush=True)
def lock(on):
    for c in "AB"[:2 if TWO else 1]: call("ReplayDelayLock", channel=c, value="On" if on else "Off")
plan = []; L = lambda m, f, *a, **k: plan.append((m * 60, f, a, k))
def cut(n): a = now(); api("CutDirect", input=n); cuts.append((a, now(), n))
def clip(sec):      # from what A shows; while its delay is still filling A shows nothing yet, so that must be refused and B (Replay, plan one) gives the clip
    call("ReplaySelectChannelA"); filling = q.dstate()["A"].get("building") == "True"
    if filling: call("ReplayMarkInOut", value=str(sec), want="No replay video"); call("ReplaySelectChannelB")
    if filling and TWO: call("ReplaySelectChannelA"); return
    call("ReplayMarkInOut", value=str(sec)); call("ReplayExportLastEvent", value="horizontal"); call("ReplaySelectChannelA")
def refused(): [(call("ReplayDelayLive", channel=c, want="locked"), call("ReplayDelayMode", channel=c, value="Off", want="locked")) for c in "AB"[:2 if TWO else 1]]
m = 3
while m < MIN - 1: L(m, cut, "Code1"); L(m + 8 / 60, cut, "Code2"); L(m + 16 / 60, cut, "Code3"); m += 5 if m < 12 else 10
L(1, lock, True); L(1.2, refused); L(MIN - 5, refused)
if TWO:
    def longer(): lock(False); [call("ReplayDelaySet", channel=c, value=str(D2)) for c in "AB"]; lock(True)
    L(CH, longer)
for x in (.35, .5, .6, .8, .9): L(round(MIN * x) + .5, clip, 20)
if not TWO:
    def work(n):      # an operator searching on B while A goes out late
        call("ReplaySelectChannelB"); call("ReplayRecorded")
        for jump, sp in (((-60, 1), (-180, .5), (-99999, 2), (30, .25), (60, .33), (60, .75))[n % 6], ((-30, 2), (-99999, 1), (20, .5), (40, 1), (-10, .25), (90, 2))[n % 6]):
            call("ReplayJumpSeconds", value=str(jump)); call("ReplaySetSpeed", value=str(sp)); call("ReplayPlay"); time.sleep(8)
        call("ReplayReverse"); time.sleep(4); call("ReplayForward"); call("ReplayPause")
        for k in (1, 1, -1): call("ReplayJumpFrames", value=str(k)); time.sleep(.3)
        call("ReplayPlay"); time.sleep(5); call("ReplayLive")
    n = 0; m = 6.5
    while m < MIN - 3: L(m, work, n); n += 1; m += 4 if m < 30 or m > 118 else 10
try:
    assert tlib.launch(), "launch failed"
    time.sleep(3); rate = tlib.rate(); pid = int(tlib.pid()[0])
    if CARD:
        fine, st = q.card_runs(NAME); print("TABLE 1 is the card", LABEL, fine, {k: st.get(k) for k in ("w", "h", "measuredFps", "status")}, flush=True)
        if not fine: tlib.quit_app(); recv.terminate(); recv.wait(); print("no picture from the card: again with files", flush=True); time.sleep(3); os.execv(sys.executable, [sys.executable] + ARGV + ["card=0"])
    for k in range(3): n = f"Code{k + 1}"; api("LoopOn", input=n); api("AutoPauseOff", input=n); api("AudioAutoOff", input=n); api("AudioOn" if k == 2 else "AudioOff", input=n)
    for n, b in (("Replay A", "A"), ("Replay B", "B")): api("AudioAutoOff", input=n); api("AudioBusOn", input=n, value=b); api("AudioBusOff", input=n, value="M"); api("AudioOn", input=n)
    if TWO: call("ReplaySelectChannelB"); call("ReplayBCamera2")
    for k in range(3): api("Play", input=f"Code{k + 1}")
    api("CutDirect", input="Code3"); time.sleep(2); print("START", LABEL, rate, "free", round(free(), 1), "GB", flush=True)
    t0 = R0(); call("StartRecording"); call("StartStreaming"); time.sleep(8); began = now(); call("ReplayStartRecording"); time.sleep(4); TWO and call("ReplayBCamera2"); look(); nxt = 30
    for t, f, a, k in sorted(plan, key=lambda x: x[0]) + [(MIN * 60, lambda: None, (), {})]:
        while now() < t:
            if now() > nxt and t - now() > 4: look(); nxt = now() + (60 if now() < 300 else 300)
            if free() < MARGIN: why = f"stopped: {free():.1f} GB free"; break
            if int((tlib.pid() or [0])[0]) != pid: why = "the app is gone"; break
            time.sleep(min(1, max(.02, t - now())))
        if why: break
        f(*a, **k)
    look(); ended = now(); exports = str(re.findall(r"<hmReplay [^>]*>[^<]*", tlib.state()))[:200]; call("StopRecording"); api("StopStreaming"); api("ReplayStopRecording"); time.sleep(6); K.get("heap") and open(K["heap"], "w").write(sh("heap", str(pid))); alive = tlib.alive() and int(tlib.pid()[0]) == pid; HWL = open(HW).read().split("\n") if os.path.exists(HW) else []
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    recv.terminate(); recv.wait(); shutil.rmtree(os.path.join(D, "replay"), ignore_errors=True)
if K.get("_count") is None:      # the counting part is read again from this file now: it may have been improved while a long test ran
    K["_count"] = 1; import importlib; importlib.reload(lag); exec(compile(open(os.path.abspath(__file__)).read().split("# ---- " + "counting\n", 1)[1], __file__, "exec")); K.pop("_count"); sys.exit()
# ---- counting
one = lambda n: max(glob.glob(os.path.join(D, n, "**", "*.mp4"), recursive=True), key=os.path.getsize)
FILES = {"PGM": one("PGM"), "A": one("A"), "B": one("B"), "Stream": SF, **({"Raw": one("Raw")} if CARD else {})}
with ThreadPoolExecutor(4) as ex: G = dict(zip(FILES, ex.map(lambda f: lag.grid(lag.decode(f), R), FILES.values())))
CAM = lambda c: c // 2097152
def step(a, b):      # the next picture of the same clip (or its first after its last)
    if CAM(a) != CAM(b): return None
    d = b - a; n = LOOP[min(CAM(a), 2)]; return d + n if d < -n / 2 else d - n if d > n / 2 else d
def runs(g):      # what was on it, one piece after another
    out = []; last = None; kind = None
    for t, c in g:
        k = "lost" if c == lag.LOST else "nothing" if c is None else None
        if k is None:
            if last is None: k = "play"
            else: d = step(last, c); k = "play" if d == 1 else "still" if d == 0 else "jump"
            last = c
        if k == kind and k != "jump": out[-1]["to"] = t; out[-1]["n"] += 1; out[-1]["last"] = c
        else: out.append({"what": k, "from": t, "to": t, "n": 1, "first": c, "last": c}); kind = k
    return out
res = {"label": LABEL, "args": K, "rate": rate, "stopped": why, "alive": alive, "minutes": round(ended / 60, 1), "exports": exports, "log": log, "marks": marks, "cuts": cuts, "hw": collections.Counter(x for x in HWL if x)}
def sound(f, g, cam):      # a short tone starts with every 120th picture of a table's clip: is the tone in this file that of the table in its picture?
    raw = array.array("h"); raw.frombytes(subprocess.run([q.FF, "-v", "error", "-i", f, "-map", "0:a:0", "-af", "aresample=48000:async=1:first_pts=0,pan=mono|c0=c1,highpass=f=800,lowpass=f=1300,aresample=12000", "-f", "s16le", "-"], capture_output=True).stdout)
    n = 60; pk = [max(raw[k:k + n], default=0) for k in range(0, len(raw), n)]; mx = max(pk, default=0); on = []; last = -999
    if mx < 300: return {"level": mx, "beeps": 0}
    for k, v in enumerate(pk):
        if v > mx * .3:
            if k - last > 100: i = next((y for y in range(k * n, k * n + n) if abs(raw[y]) > mx * .3), k * n); on.append(i / 12000)
            last = k
    f0 = g[0][0]; M = [t - f0 for (_, b), (t, c) in zip(g, g[1:]) if isinstance(c, int) and c != lag.LOST and CAM(c) == cam and (c % 60 == 1 if CARD and not cam else (c - cam * 2097152) % 120 == 0) and b == c - 1]; edge = .45 if CARD and not cam else 1; off = []; j = 0
    for x in M:
        while j < len(on) and on[j] < x - 1: j += 1
        near = [y - x for y in on[j:j + 4] if abs(y - x) < edge]
        off.append(min(near, key=abs) * 1000 if near else None)
    part = [v for v in off if v is not None]; third = len(part) // 3; mid = lambda z: round(sorted(z)[len(z) // 2], 1) if z else None; good = sorted(part); return {"first_third": mid(part[:third]), "last_third": mid(part[-third:]) if third else None, "level": mx, "pictures_with_tone": len(M), "beeps": len(on), "without": sum(v is None for v in off), "least": round(good[0], 1) if good else None, "middle": round(good[len(good) // 2], 1) if good else None, "most": round(good[-1], 1) if good else None}
def against(g, d, lo, hi):      # the card's table: the output must be what came in from the card, d seconds earlier, picture for picture, also where the sender itself showed one twice
    w = [c for _, c in G["Raw"]]; x = [c for _, c in g]; i, j = round(lo * R), min(round(hi * R), len(x)); best = None
    def diff(s, n=1): y = range(max(i, s), min(j, len(w) + s), n); return sum(x[k] != w[k - s] for k in y), len(y)
    s = min(range(round(d * R) - 30, round(d * R) + 31), key=lambda s: diff(s, 7)[0] if diff(s, 7)[1] > 100 else 9e9); b, n = diff(s)
    return {"later": s, "seconds": round(s / R, 3), "pictures": n, "bad": b, "against_live": diff(0, 7)[0]}
def at(g, t): i = round((t - g[1][0]) * R) + 1; return g[i][1] if 0 <= i < len(g) else None
# how late: Program on the table itself, minus what the output shows in the same moment
late = {"A": [], "B": []}
for a, b, n in cuts:
    cam = {"Code1": 0, "Code2": 1}.get(n)
    if cam is None or (cam and not TWO): continue
    o = "AB"[cam]
    if CARD and not cam: continue      # its clip is as long as a third of half an hour: late and live show the same numbers; "against" tells them apart
    for t in (a + 2, a + 5):
        x, y = at(G["PGM"], t), at(G[o], t)
        if isinstance(x, int) and x >= 0 and isinstance(y, int) and y >= 0: late[o].append((round(t / 60, 1), CAM(x) == cam, CAM(y), (x - y) % LOOP[cam] if CAM(x) == CAM(y) else None))
        else: late[o].append((round(t / 60, 1), x, y))
res["late_pictures"] = late; res["late_expected"] = {str(s): round(s * R) % LOOP[0] for s in (D1, D2)}
def facts(f):
    i = json.loads(sh(q.FP, "-v", "error", "-show_streams", "-show_format", "-of", "json", f)); v = [s for s in i["streams"] if s["codec_type"] == "video"][0]; d = float(i["format"].get("duration") or 0); a, b = v["r_frame_rate"].split("/")
    r = {"codec": v["codec_name"], "profile": v.get("profile"), "box": i["format"]["format_name"][:12], "size": f"{v['width']}x{v['height']}", "fps": round(int(a) / int(b), 2), "mbps": round(os.path.getsize(f) * 8 / max(d, 1) / 1e6, 2), "seconds": round(d, 1)}
    if f.endswith(".mp4") and os.environ.get("AVCHECK"): x = subprocess.run([os.environ["AVCHECK"], f], capture_output=True, text=True); r["apple"] = (x.stdout + x.stderr).strip().startswith("ok")
    return r
good = True; files = {}
for n, f in FILES.items():
    g = G[n]; r = facts(f); w = runs(g); r["pictures"] = len(g); r["lost"] = sum(c == lag.LOST for _, c in g)
    if n == "Raw":
        z = collections.Counter("lost" if b == lag.LOST else "unreadable" if b is None else "next" if step(a or 0, b) == 1 else "twice" if a == b else "jump" for (_, a), (_, b) in zip(g, g[1:]))
        r["from_the_card"] = dict(z); r["ok"] = not r["lost"]
    elif n in ("PGM", "Stream"):      # numbers go on by one except at the cuts
        j = [x for x in w if x["what"] in ("still", "jump")]; r["irregular"] = [(round(x["from"], 2), x["what"], x["n"]) for x in j][len(cuts) and 0:]; jumps = 0; bad = []
        for (ta, a), (tb, b) in zip(g, g[1:]):
            if a == lag.LOST or b == lag.LOST: continue
            if a is None or b is None: b is None and bad.append((round(tb, 2), "unreadable")); continue
            d = step(a, b)
            if d == 1: continue
            if CARD and CAM(a) == CAM(b) == 0: r["card_itself"] = r.get("card_itself", 0) + 1; continue
            if any(x - 3 <= tb - g[0][0] <= y + 3 for x, y, _ in cuts) and (d is None or abs(d) > 100): jumps += 1
            else: bad.append((round(tb, 2), d))
        r.pop("irregular"); r.update(bad=len(bad), where=bad[:12], cuts=jumps, cuts_made=len(cuts)); r["ok"] = not bad and not r["lost"] and jumps == len(cuts)
    else:
        cam = "AB".index(n); r["pieces"] = [{k: (round(v, 2) if isinstance(v, float) else v) for k, v in x.items()} for x in w if x["n"] > 5 or len(w) < 40][:60]; r["kinds"] = {k: [sum(x["what"] == k for x in w), sum(x["n"] for x in w if x["what"] == k)] for k in ("play", "still", "jump", "nothing", "lost")}
        r["other_table"] = sum(isinstance(c, int) and c != lag.LOST and CAM(c) != cam for _, c in g); steady = D1 if TWO else D2; spans = [(began + D1 + 5, CH * 60 - 2), (max(began + D2, CH * 60) + 5, ended - 2)] if TWO else [(began + D2 + 5, ended - 2)]
        if TWO or n == "A":      # once the delay is full nothing but the next picture
            z = []
            for lo, hi, dd in [(*v, d) for v, d in zip(spans, (D1, D2) if TWO else (D2,))]:
                if CARD and cam == 0: z.append({"from": round(lo), "to": round(hi), **against(g, dd, lo, hi)}); continue
                y = [(t, c) for t, c in g if lo <= t <= hi]; z.append({"from": round(lo), "to": round(hi), "pictures": len(y), "bad": sum(not (isinstance(a, int) and isinstance(b, int) and a >= 0 and b >= 0 and step(a, b) == 1) for (_, a), (_, b) in zip(y, y[1:]))})
            r["full"] = z; r["sound"] = sound(f, g, cam); r["ok"] = not r["lost"] and all(x["pictures"] > 1000 and not x["bad"] for x in z) and not r["other_table"]
        else: r["ok"] = not r["lost"]
    files[n] = r; good &= r["ok"]; print("ROW", LABEL, n, "ok" if r["ok"] else "BAD", {k: v for k, v in r.items() if k != "ok"}, flush=True)
tol = 12; res["files"] = files; lateok = True
for c in "AB" if TWO else "A":
    for x in late[c]:
        if len(x) < 4: continue
        m = x[0] * 60; e = D1 if TWO and began + D1 + 5 < m < CH * 60 else D2 if m > began + D2 + 5 else None
        if e: ok = x[1] and x[3] is not None and min((x[3] - round(e * R)) % LOOP["AB".index(c)], (round(e * R) - x[3]) % LOOP["AB".index(c)]) <= tol; lateok &= ok
        elif x[3] is not None and (x[3] < 600 or x[3] > LOOP["AB".index(c)] - 600): print("LIVE?", LABEL, c, x, flush=True)
loss = {}
for x in marks:
    for k, v in x["loss"].items(): loss[k] = max(loss.get(k, 0), v)
res.update(counted=loss, drops=max(x["drops"] for x in marks), late_ok=lateok); hol = [x for x in re.findall(r"(\d+)/(\d+)", marks[-1]["holes"]) if int(x[1])]; asked = [x for x in log if not x["good"]]
json.dump(res, open(os.path.join(OUT, LABEL + ".json"), "w"), indent=1, ensure_ascii=False)
print("LATE", LABEL, late, "expected", res["late_expected"], flush=True)
whole = good and alive and not why and lateok and not loss and not res["drops"] and not hol and not asked and rate == "1080p59.94"
print("PASS" if whole else "FAIL", LABEL, PLAN, rate, "minutes", res["minutes"], why, "drops", res["drops"], "counted", loss, "replay holes", hol, "late ok", lateok, "refused or odd", asked[:5], "render max", max(x["max_ms"] for x in marks), "MB", [x["mb"] for x in marks][::6], "replay GB", marks[-1]["replay_gb"], "free", marks[0]["free"], marks[-1]["free"], "exports", exports, "bad files", [n for n, x in files.items() if not x["ok"]], flush=True)
import gzip
with gzip.open(os.path.join(OUT, LABEL + ".numbers.json.gz"), "wt") as z: json.dump(G, z)      # every picture's time and number: can be counted again without the recordings
if not whole and shutil.disk_usage(D).free > 60e9:      # a failed run keeps its recordings for the search of the cause
    keep = os.path.join(tlib.T, "failed", LABEL + time.strftime("-%H%M%S")); os.makedirs(os.path.dirname(keep), exist_ok=True); shutil.rmtree(os.path.join(D, "replay"), ignore_errors=True); shutil.move(D, keep); print("KEPT", LABEL, keep, flush=True)
elif not whole: print("KEPT", LABEL, "nothing: less than 60 GB free", flush=True)
shutil.rmtree(D, ignore_errors=True)
