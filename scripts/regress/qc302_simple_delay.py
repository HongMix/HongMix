#!/usr/bin/env python3
"""3.0.2 Replay › Simple Delay, end to end. The app runs hidden (HONGMIX_HIDDEN=1) as the QC copy in HONGMIX_FAKE_HOME.
Sources are code clips (scripts/regress/mkcodeclip.sh): every frame carries its number, so a picture says exactly
which source frame it is. Program = Replay A. Two recordings start together:
  REC-PGM   Program (Replay A: the delayed picture)
  REC-SRC   CAM 1's source itself (the live picture)
A delay of D is exact when EVERY picture on REC-PGM in the window is the one REC-SRC had D earlier: the same distance
throughout (within 1 frame of D + the Replay input's own latency), nothing repeated or skipped that the source did not.

  qc302_simple_delay.py func <results.md> <cam1.mp4> <cam2.mp4>
      5 s, Hold, ±10 s, camera change, Apply on air, LIVE, source drop and return, Lock, the clamp message,
      the same delay for both, mode off/on; B plays replays meanwhile; marks on the delayed picture.
  qc302_simple_delay.py disk <results.md> <cam1.mp4> <cam2.mp4> <mountpoint>
      Replay buffer on a small disk image with a 1 GB limit: older footage is deleted, the delay window never.
  qc302_simple_delay.py soak <minutes> <cam1.mp4> <cam2.mp4> <out-dir> [base]
      4 CAMs recording, A at a 10 min delay on Program, B playing replays, the Replay window open on the
      Monitor tab; at the end A goes to a 62 min delay (TC check at 10 min and 1 h+). "base" = the same project
      on 3.0.1 (no Simple Delay: A stays live on Program) for the comparison.
"""
import os, sys, time, json, glob, shutil, subprocess, re, uuid, threading
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api
import hongmix_stress as hs
import qc302_lag as lag

MODE = sys.argv[1]
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
FAKE = os.environ["HONGMIX_FAKE_HOME"]
BREW = os.environ.get("HOMEBREW_PREFIX", "/opt/homebrew")
FF = next((p for p in (BREW + "/opt/ffmpeg-full/bin/ffmpeg", BREW + "/opt/ffmpeg/bin/ffmpeg") if os.access(p, os.X_OK)), "ffmpeg")
FP = os.path.join(os.path.dirname(FF), "ffprobe") if os.sep in FF else "ffprobe"
FPS = 30
CAM2_BIT = 1 << 22
rows = []
U = [str(uuid.uuid4()).upper() for _ in range(6)]     # CAM 1–4, Replay A, Replay B


def rec(name, ok, detail=""):
    rows.append((name, ok, str(detail)))
    print(("PASS " if ok else "FAIL ") + name, str(detail)[:500], flush=True)


def write_md(path, title):
    with open(path, "a") as f:
        f.write(f"\n## {title} — {time.strftime('%Y-%m-%d %H:%M')}\n\n| 항목 | 결과 | 내용 |\n|---|---|---|\n")
        for n, ok, d in rows:
            f.write(f"| {n} | {'PASS' if ok else 'FAIL'} | {d.replace('|', '/')[:600]} |\n")
        f.write(f"\n{sum(1 for r in rows if r[1])}/{len(rows)} PASS\n")


def project(d, clips, cams, delay_mode, delay_s, replay_folder, max_gb=0.0, auto_delete=True, program_replay=True):
    """last-session.bmix: CAM inputs, Replay A / B, REC-PGM (Program) and REC-SRC (CAM 1 itself)."""
    inputs = [{"id": U[k], "kind": "media", "name": f"Code{k + 1}", "url": clips[k % len(clips)], "loop": True}
              for k in range(cams)]
    inputs += [{"id": U[4], "kind": "replay", "name": "Replay A", "replayChannel": 0},
               {"id": U[5], "kind": "replay", "name": "Replay B", "replayChannel": 1}]
    def recout(name, source=None):
        os.makedirs(os.path.join(d, name), exist_ok=True)
        o = {"kind": "record", "name": name, "recordFolder": os.path.join(d, name), "recordContainer": "mov",
             "videoCodec": "h264", "videoKbps": 2500, "splitMinutes": 0}
        if source: o["source"] = {"input": {"_0": source}}
        return o
    replay = {"cameraIDs": [U[k] if k < cams else "" for k in range(4)], "folder": replay_folder,
              "maxGB": max_gb, "autoDelete": auto_delete, "formatRev": 2,
              "delayMode": delay_mode, "delaySeconds": delay_s, "delayUnits": [0, 0]}
    p = {"version": 4, "formatID": "1080p30", "programIndex": cams if program_replay else 0,
         "inputs": inputs, "outputs": [recout("REC-PGM"), recout("REC-SRC", U[0])], "replay": replay}
    S = os.path.join(FAKE, "Library/Application Support/HongMix/last-session.bmix")
    os.makedirs(os.path.dirname(S), exist_ok=True)
    json.dump(p, open(S, "w"))


def card(uid, name, fmt=""):
    """The capture card as an input for a project, or None: HONGMIX_QC_CARD="<listcap>|<its exact name>". Only that one USB device is ever named, never another camera."""
    tool, _, want = os.environ.get("HONGMIX_QC_CARD", "").partition("|")
    if not want: return None
    dev = [x.split("\t") for x in subprocess.run([tool], capture_output=True, text=True).stdout.split("\n") if x]
    v = [d for d in dev if d[0] == "VIDEO" and d[3] == want and d[5] == "1970496032"]; a = [d for d in dev if d[0] == "SOUND" and d[3] == want]
    return {"id": uid, "kind": "camera", "name": name, "cameraID": v[0][1], "audioDeviceID": a[0][1], "cameraFormat": fmt} if len(v) == 1 and len(a) == 1 else None


def card_runs(name, sec=20):
    """Do its pictures arrive? What the app says about it."""
    t = time.time(); x = {}
    while time.time() - t < sec:
        x = next((dict(re.findall(r'(\w+)="([^"]*)"', m)) for m in re.findall(r"<inputStats ([^>]*)>", tlib.state()) if name in m), {})
        if float(x.get("measuredFps", 0)) > 20: return True, x
        time.sleep(.5)
    return False, x


def dstate():
    """<hmReplayDelay> per channel: {'A': {...}, 'B': {...}}. The API caches its state for 0.1 s (2.9.5): wait it out."""
    time.sleep(0.15)
    x = tlib.state()
    out = {}
    for m in re.finditer(r"<hmReplayDelay ([^>]*)>([^<]*)</hmReplayDelay>", x):
        a = dict(re.findall(r'(\w+)="([^"]*)"', m.group(1)))
        a["warning"] = m.group(2)
        out[a.get("channel", "?")] = a
    return out


def events():
    m = re.search(r'<hmReplay events="(\d+)"', tlib.state())
    return int(m.group(1)) if m else -1


decode = lag.decode          # [(pts, code)] of every frame (code None when the band isn't readable)


def code_at(frames, t):
    lo, hi = 0, len(frames) - 1
    if hi < 0 or frames[0][0] > t + 0.0005: return None
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if frames[mid][0] <= t + 0.0005: lo = mid
        else: hi = mid - 1
    return frames[lo][1]


PIPE = {"frames": None}     # the Replay input's own latency in frames, measured on the LIVE window (no delay)


def check_window(name, pgm, src, a, b, delay, cam2=False, step=0.25):
    """Every PGM frame in [a, b) against REC-SRC (3.0.2 273: was one sample per 0.25 s, which missed most 1-frame faults)."""
    if cam2:
        w = [c for t, c in pgm if a <= t < b and c is not None]; n2 = sum(1 for c in w if c & CAM2_BIT)
        rec(name, len(w) > 0 and n2 >= 0.9 * len(w), f"CAM 2 pictures {n2}/{len(w)} (t {a:.0f}–{b:.0f} s)")
        return
    a = max(a, delay + 0.4)                                      # the delayed picture must lie inside the source recording
    x = lag.analyse(lag.grid(pgm, FPS), lag.grid(src, FPS), int(a * FPS), int(b * FPS), round(delay * FPS))
    base = x.get("base_lag")
    if delay == 0 and PIPE["frames"] is None and base is not None:   # LIVE: what Replay adds with no delay at all
        PIPE["frames"] = base
        rec("Replay input latency (LIVE, no delay): constant, ≤ 3 frames", 0 <= base <= 3 and list(x["hist"]) == [0], f"{base} frames")
    ok = (base is not None and abs(base - (PIPE["frames"] or 0)) <= 1 and list(x["hist"]) == [0] and x["unmatched"] == 0
          and x["added_repeats"] == 0 and x["added_skips"] == 0 and x["lost_by_recorder"] <= 0.02 * x["frames"])
    rec(name, ok, f"delay {delay:.2f} s, t {a:.1f}–{b:.1f} s, every frame: {x}")


def gaps(path):
    r = subprocess.run([FP, "-v", "error", "-select_streams", "v:0", "-show_entries", "packet=pts_time", "-of", "csv=p=0", path],
                       capture_output=True, text=True, timeout=1800)
    ts = sorted(float(x) for x in r.stdout.split() if x.strip() and x.strip() != "N/A")
    big = [(round(ts[i - 1], 2), round(ts[i] - ts[i - 1], 3)) for i in range(1, len(ts)) if ts[i] - ts[i - 1] > 2.5 / FPS]
    return {"frames": len(ts), "seconds": round(ts[-1] - ts[0], 2) if ts else 0, "gaps": len(big), "first": big[:5],
            "maxGapMs": round(max((ts[i] - ts[i - 1] for i in range(1, len(ts))), default=0) * 1000, 1)}


def newest(d, folder):
    f = sorted(glob.glob(os.path.join(d, folder, "*.mov")), key=os.path.getmtime)
    return f[-1] if f else None


def setlang():
    dw = lambda k, t, v: subprocess.run(["defaults", "write", B, k, "-" + t, str(v)])
    dw("appLanguage", "string", "en"); dw("AppleLanguages", "array", "en")


def start(d, *a, **k):
    project(d, *a, **k)
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    assert tlib.launch(), "launch failed"
    time.sleep(4)
    for k in range(4):                    # the code clips play from the start, looping, never auto-paused
        n = f"Code{k + 1}"
        if n in tlib.state():
            api("LoopOn", input=n); api("AutoPauseOff", input=n); api("Play", input=n)
    time.sleep(1)


def finish():
    alive = tlib.alive()
    tlib.quit_app(); time.sleep(2)
    rec("app ran through (no hang, no crash)", alive and not tlib.crashes(), tlib.crashes())


def ok(r):
    return r[0] == 200 and "success" in r[1].lower()


class Sampler:
    """Render max / UI stall every 0.5 s, so each delay action shows what Program did around it."""
    def __init__(self):
        self.s, self.stop = [], threading.Event()
        self.th = threading.Thread(target=self.run, daemon=True); self.th.start()
    def run(self):
        while not self.stop.wait(0.5):
            try:
                r = hs.state()["render"]
                self.s.append((time.time(), float(r.get("maxMs", 0)), float(r.get("uiStallMs", 0)), int(r.get("dropped", 0))))
            except Exception:
                pass
    def around(self, t, before=0.5, after=3.0):
        w = [x for x in self.s if t - before <= x[0] <= t + after]
        return (max((x[1] for x in w), default=-1), max((x[2] for x in w), default=-1),
                (w[-1][3] - w[0][3]) if len(w) > 1 else 0, len(w))
    def close(self):
        self.stop.set(); self.th.join(2)


ACTION_LIMIT_MS = 50     # one frame at 30p is 33 ms: an action must not cost Program more than a hiccup


# ---------------------------------------------------------------- func
def func(md, cam1, cam2):
    D = os.path.join(tlib.T, "sdelay-func"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D)
    setlang()
    start(D, [cam1, cam2], 2, [True, False], [5, 600], os.path.join(D, "replay"))
    rec("F0 Replay recording + A in Simple Delay from the project", ok(api("ReplayStartRecording")), "")
    time.sleep(9)                       # the 5 s delay builds up
    s = dstate()
    rec("F1 state: A delay 5 s, B replay", s.get("A", {}).get("mode") == "delay" and abs(float(s["A"]["delay"]) - 5) < 0.05
        and s.get("B", {}).get("mode") == "replay" and s["A"].get("onAir") == "True", s)
    api("StartRecording"); t0 = time.time()
    T = lambda: time.time() - t0
    def at(sec):
        w = sec - T()
        if w > 0: time.sleep(w)
    win = []                            # (name, a, b, delay, cam2)
    smp = Sampler(); acts = []          # (label, wall time)
    def dapi(fn, **p):                  # every delay action is timed against Program's render max / UI stall
        acts.append((fn + " " + str(p.get("value", "")), time.time()))
        return api(fn, **p)
    # B plays replays meanwhile: marks on the delayed picture (A selected), B plays them
    at(10)
    n0 = events()
    api("ReplaySelectChannelA"); api("ReplayMarkInOut", value="3")
    api("ReplaySelectChannelB"); api("ReplayPlayLastEvent")
    r = api("ReplayPlayLastEventToOutput")
    rec("F2 TAKE to Program while A delays goes out from the Replay channel B", r[0] == 200 and "ompleted" in r[1], r[1][:160])      # decided 12-19; it was refused before
    at(20); dapi("ReplayDelayHold", channel="A", value="On")
    at(24); dapi("ReplayDelayHold", channel="A", value="Off"); time.sleep(0.3)
    d2 = float(dstate()["A"]["delay"])
    rec("F3 Hold 4 s: the delay grew by the hold", 8.4 <= d2 <= 9.8, f"{d2} s")
    win.append(("W1 5 s", 2, 9.5, 5.0, False)); win.append(("W1 5 s, after B's clip was on Program", 15, 19.5, 5.0, False))
    win.append(("W2 after Hold", 26, 39.5, d2, False))
    at(40); dapi("ReplayDelayNudge", channel="A", value="10")
    win.append(("W3 +10 s", 42, 54.5, d2 + 10, False))
    at(55); dapi("ReplayDelayNudge", channel="A", value="-10")
    win.append(("W4 −10 s", 57, 69.5, d2, False))
    at(70); dapi("ReplayACamera2")
    win.append(("W5 camera 2", 72 + d2, 84, None, True))
    at(85); dapi("ReplayACamera1"); r = dapi("ReplayDelaySet", channel="A", value="15")
    rec("F4 Apply on air (API applies without asking)", ok(r), r[1][:120])
    win.append(("W6 15 s on air", 87, 99.5, 15.0, False))
    at(100); dapi("ReplayDelayLive", channel="A")
    win.append(("W7 LIVE", 102, 109.5, 0.0, False))
    at(110); dapi("ReplayDelaySet", channel="A", value="12")
    win.append(("W8 12 s", 112, 124.5, 12.0, False))
    # source drop and return (CAM 1 cleared, then back)
    at(125); api("ReplaySetSource", value="1", input="")
    at(128); api("ReplaySetSource", value="1", input="Code1")
    win.append(("W9 after the source returned", 142, 151.5, 12.0, False))
    at(152)
    dapi("ReplayDelayLock", channel="A", value="On")
    r1 = dapi("ReplayDelaySet", channel="A", value="20"); r2 = dapi("ReplayDelayHold", channel="A")
    s = dstate()["A"]
    rec("F5 Lock: Set and Hold refused, delay unchanged", (not ok(r1)) and (not ok(r2)) and "locked" in r1[1].lower()
        and abs(float(s["delay"]) - 12) < 0.05 and s["locked"] == "True", f"{r1[1][:80]} / {r2[1][:60]} / {s['delay']}")
    dapi("ReplayDelayLock", channel="A", value="Off")
    r = dapi("ReplayDelaySet", channel="A", value="99999999")
    s = dstate()["A"]
    rec("F6 clamp: a delay longer than the buffer keeps is refused with needed / available", (not ok(r)) and "Does not fit" in r[1]
        and "needs" in r[1] and "can keep" in r[1] and abs(float(s["delay"]) - 12) < 0.05, r[1][:200])
    ru = api("ReplayDelayLock", channel="A", value="Off")   # F5 left A locked: a locked channel ignores Both (by design)
    time.sleep(0.5); su = dstate()["A"]["locked"]
    r = dapi("ReplayDelayBoth", value="7")
    win.append(("W10 same delay for both (A only: B replays)", 156, 167.5, 7.0, False))
    s = dstate()
    rec("F7 same delay for both: A took it, B stays Replay", ok(r) and abs(float(s["A"]["delay"]) - 7) < 0.05 and s["B"]["mode"] == "replay", f"unlock {ru[1][:40]} → locked {su}; Both {r[1][:80]}; {s}")
    at(168)
    rec("F8 marks on the delayed picture added an event", events() >= n0 + 1, f"{n0} → {events()}")
    api("StopRecording"); time.sleep(1)
    dapi("ReplayDelayMode", channel="A", value="Off"); time.sleep(0.5)
    s1 = dstate()["A"]["mode"]
    dapi("ReplayDelayMode", channel="A", value="On"); time.sleep(0.5)
    s2 = dstate()["A"]
    rec("F9 mode Off → On: back to Replay, then the saved delay again", s1 == "replay" and s2["mode"] == "delay"
        and abs(float(s2["delay"]) - 7) < 0.05, f"{s1} / {s2['mode']} {s2['delay']}")
    api("ReplayStopRecording")
    time.sleep(3)
    smp.close()
    worst = []
    for label, t in acts:
        mx, st_, dr, n = smp.around(t)
        worst.append((label, mx, st_, dr, n))
    bad = [w for w in worst if w[4] == 0 or w[1] > ACTION_LIMIT_MS or w[2] > ACTION_LIMIT_MS or w[3] > 0]
    rec("F12 delay actions never stall Program (render max / UI stall ≤ 50 ms, 0 drops within 3 s)", not bad and len(worst) > 5,
        "; ".join(f"{l.strip()}: {m:.1f}/{s:.0f} ms, drops {d}" for l, m, s, d, n in worst))
    json.dump({"actions": worst, "samples": smp.s}, open(os.path.join(D, "stall.json"), "w"))
    finish()
    pgm, src = newest(D, "REC-PGM"), newest(D, "REC-SRC")
    fp, fs = decode(pgm), decode(src)
    rec("F10 recordings readable", len(fp) > 4000 and len(fs) > 4000, f"PGM {len(fp)} frames, SRC {len(fs)}")
    for name, a, b, delay, cam2 in sorted(win, key=lambda w: (w[3] or 0) != 0):   # LIVE first: it measures the latency
        check_window(name, fp, fs, a, b, delay or 0, cam2)
    # Hold: the picture stood still for the hold (t 21–23.5)
    held = {code_at(fp, 21 + k * 0.25) for k in range(10)}
    rec("W-Hold picture frozen during Hold", len(held) == 1, f"codes {sorted(x for x in held if x is not None)[:5]}")
    g = gaps(pgm)
    rec("F11 Program recording has no stall (frame gaps)", g["gaps"] == 0, g)
    write_md(md, "단순 지연 기능 (func)")


# ---------------------------------------------------------------- disk
def disk(md, cam1, cam2, mnt):
    D = os.path.join(tlib.T, "sdelay-disk"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D)
    setlang()
    folder = os.path.join(mnt, "replay")
    os.makedirs(folder, exist_ok=True)
    start(D, [cam1, cam2], 1, [True, False], [60, 600], folder, max_gb=0.6, auto_delete=False)
    # The max is figured from the codec's nominal rate (~3 MB/s a camera, on purpose: real cameras come close), so
    # 0.6 GB keeps 0.6 GB / 3 MB/s − 90 s margin ≈ 100 s. The flat code clips really write ~0.8 MB/s: full in ~12 min.
    api("ReplayStartRecording"); time.sleep(5)
    s = dstate()["A"]
    mx = float(s["max"])
    bps = float(re.search(r"needs ([\d.]+) MB", api("ReplayDelaySet", channel="A", value="200")[1]).group(1)) * 1e6 / (200 + 90)
    want = 0.6e9 / bps - 90
    rec("K1 Simple Delay max shown for the 0.6 GB buffer = 0.6 GB / nominal rate − 90 s margin", abs(mx - want) < 3 and mx > 60,
        f"max {mx} s, expected {want:.1f} s (nominal {bps / 1e6:.2f} MB/s)")
    r = api("ReplayDelaySet", channel="A", value=str(int(mx + 120)))
    rec("K2 clamp on the small buffer", not ok(r) and "Does not fit" in r[1], r[1][:200])
    api("ReplayDelayLive", channel="A")          # 15 s LIVE first: measures the Replay input's own latency
    api("StartRecording"); t0 = time.time()
    time.sleep(15); api("ReplayDelaySet", channel="A", value="60")
    samples = []
    while time.time() - t0 < 15 * 60:
        x = tlib.state()
        m = re.search(r'<hmReplay [^>]*>', x)
        samples.append((round(time.time() - t0), dstate()["A"].get("distance"), m.group(0) if m else ""))
        time.sleep(15)
    used = subprocess.run(["du", "-sk", folder], capture_output=True, text=True).stdout.split()[0]
    rec("K3 buffer held near its 0.6 GB limit (older footage deleted)", 500_000 < int(used) < 720_000, f"{int(used) / 1e6:.2f} GB on the image")
    files = sorted(glob.glob(os.path.join(folder, "**", "s00_*.bin"), recursive=True))
    first = files[0] if files else ""
    rec("K4 oldest segments were deleted", bool(re.search(r"s00_0*([1-9]\d*)\.bin$", first)), os.path.basename(first))
    api("StopRecording"); time.sleep(1)
    api("ReplayStopRecording"); time.sleep(3)
    finish()
    fp, fs = decode(newest(D, "REC-PGM")), decode(newest(D, "REC-SRC"))
    check_window("K0 LIVE (Replay input latency)", fp, fs, 3, 13, 0.0)
    check_window("K5 delay 60 s exact after deletions began (t 780–890 s)", fp, fs, 780, 890, 60.0)
    g = gaps(newest(D, "REC-PGM"))
    rec("K6 Program recording has no stall", g["gaps"] == 0, g)
    json.dump(samples, open(os.path.join(D, "samples.json"), "w"))
    write_md(md, "단순 지연 — 작은 디스크 자동 삭제 (disk)")


# ---------------------------------------------------------------- failure paths
def fail(md, cam1, cam2, mnt):
    """Each must degrade gracefully: Program keeps running (no stall, no drops), the app answers, no crash."""
    D = os.path.join(tlib.T, "sdelay-fail"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D)
    setlang()
    def program_ok(label, smp, t_from):
        w = [x for x in smp.s if x[0] >= t_from]
        mx = max((x[1] for x in w), default=-1); stl = max((x[2] for x in w), default=-1)
        drops = (w[-1][3] - w[0][3]) if len(w) > 1 else -1
        rec(label + " — Program kept running", tlib.alive() and mx >= 0 and mx <= ACTION_LIMIT_MS and stl <= 250 and drops == 0,
            f"render max {mx:.1f} ms, UI stall {stl:.0f} ms, drops {drops}, samples {len(w)}")
    # 1. disk full: buffer on a small image, nothing deleted (auto-delete off, no limit) until the disk is full
    folder = os.path.join(mnt, "replay"); os.makedirs(folder, exist_ok=True)
    start(D, [cam1, cam2], 2, [True, False], [20, 600], folder, max_gb=0, auto_delete=False)
    free = lambda: int(subprocess.run(["df", "-k", mnt], capture_output=True, text=True).stdout.split("\n")[1].split()[3])
    filler = os.path.join(mnt, "filler.bin")     # the image starts nearly full: ~400 MB left, gone in a few minutes
    subprocess.run(["dd", "if=/dev/zero", f"of={filler}", "bs=1m", f"count={max(1, free() // 1024 - 400)}",
                    "conv=notrunc"], capture_output=True)
    smp = Sampler()
    api("ReplayStartRecording"); api("StartRecording"); t = time.time()
    deadline = time.time() + 15 * 60
    while free() > 120_000 and time.time() < deadline: time.sleep(10)
    full_at = time.time(); time.sleep(120)        # 2 min at disk full
    x = tlib.state(); hr = re.search(r"<hmReplay [^>]*>", x)
    files = sorted(glob.glob(os.path.join(folder, "**", "s00_*.bin"), recursive=True))
    first = os.path.basename(files[0]) if files else ""
    # by design (since 2.9): on a full disk the buffer drops its oldest segment and writes again; never the delay window
    rec("X1 disk full: Replay keeps recording by recycling its oldest footage (not the delay window)",
        free() <= 120_000 and hr is not None and 'recording="True"' in hr.group(0) and bool(re.search(r"s00_0*[1-9]\d*\.bin$", first)),
        f"{free()} KB free, full after {full_at - t:.0f} s; {hr.group(0) if hr else ''}; oldest segment now {first}")
    program_ok("X1 disk full", smp, t)
    s = dstate().get("A", {})
    rec("X1b disk full: API still answers, delay state readable", bool(s), s)
    api("ReplayStopRecording"); time.sleep(2)
    os.remove(filler)
    # 2. recording stopped while delaying, then started again
    shutil.rmtree(folder, ignore_errors=True); os.makedirs(folder, exist_ok=True)
    t = time.time()
    api("ReplayStartRecording"); time.sleep(30)
    api("ReplayStopRecording"); time.sleep(10)
    s1 = dstate().get("A", {})
    r = api("ReplayStartRecording"); time.sleep(30)
    s2 = dstate().get("A", {})
    rec("X2 recording stopped and started while delaying: mode kept, delay builds again", s1.get("mode") == "delay"
        and s2.get("mode") == "delay" and ok(r) and abs(float(s2.get("distance", 0)) - 20) < 1, f"{s1.get('distance')} → {s2.get('distance')}")
    program_ok("X2 recording stop/start", smp, t)
    # 3. source lost entirely (input removed) while it is the delayed camera
    t = time.time()
    api("RemoveInput", input="Code1"); time.sleep(25)
    rec("X3 delayed camera's input removed: app and API alive", tlib.alive() and bool(dstate().get("A")), dstate().get("A"))
    program_ok("X3 source removed", smp, t)
    # 4. a delay longer than the buffer keeps (clamp) and a running delay the buffer shrinks under (warning)
    r = api("ReplayDelaySet", channel="A", value="99999999")
    rec("X4 delay > retention refused, clear message (no room: says so, no absurd numbers)", not ok(r)
        and ("No room" in r[1] or "Does not fit" in r[1]) and not re.search(r"\d{7,}", r[1]), r[1][:200])
    s4 = dstate().get("A", {})
    rec("X4b warning when there is no room: no \"0 s or less\"", "0 s or less" not in s4.get("warning", "")
        and (float(s4.get("max", -1)) >= 1 or "No room" in s4.get("warning", "")), s4.get("warning", "")[:200])
    api("StopRecording"); api("ReplayStopRecording"); time.sleep(3)
    smp.close()
    # 5. app restart with a delay active: the last Apply is saved; after launch it waits for recording, then builds.
    #    Auto-delete on here: on this small image with nothing deleted the buffer has no room for any delay (X3/X4).
    tlib.quit_app(); time.sleep(3)
    shutil.rmtree(folder, ignore_errors=True); os.makedirs(folder, exist_ok=True)
    start(D, [cam1, cam2], 2, [True, False], [20, 600], folder, max_gb=0, auto_delete=True)
    api("ReplayStartRecording"); time.sleep(8)
    r5 = api("ReplayDelaySet", channel="A", value="15")
    rec("X5a Apply 15 s before the restart", ok(r5), r5[1][:120])
    api("ReplayStopRecording"); time.sleep(2)
    tlib.quit_app(); time.sleep(3)
    shutil.rmtree(folder, ignore_errors=True); os.makedirs(folder, exist_ok=True)
    assert tlib.launch(), "relaunch failed"
    time.sleep(5)
    s1 = dstate().get("A", {})
    smp = Sampler(); t = time.time()
    api("ReplayStartRecording"); time.sleep(25)
    s2 = dstate().get("A", {})
    rec("X5 restart with delay active: Simple Delay and 15 s kept, builds after recording starts",
        s1.get("mode") == "delay" and abs(float(s1.get("delay", 0)) - 15) < 0.05 and abs(float(s2.get("distance", 0)) - 15) < 1,
        f"after launch {s1.get('mode')} {s1.get('delay')} s · after 25 s recording distance {s2.get('distance')}")
    program_ok("X5 restart", smp, t)
    smp.close()
    api("ReplayStopRecording"); time.sleep(2)
    finish()
    write_md(md, "단순 지연 — 실패 경로 (fail)")


# ---------------------------------------------------------------- soak
def soak(minutes, cam1, cam2, out, base):
    os.makedirs(out, exist_ok=True)
    D = out
    setlang()
    subprocess.run(["defaults", "write", B, "replayMonitorTab", "-bool", "true"])
    start(D, [cam1, cam2], 4, [not base, False], [600, 600], os.path.join(D, "replay"))
    api("ReplayStartRecording"); time.sleep(3)
    api("OpenWindow", value="replay"); time.sleep(2)
    if not base: api("ReplayDelayLive", channel="A")   # 15 s LIVE first: measures the Replay input's own latency
    api("StartRecording"); t0 = time.time()
    if not base: time.sleep(15); api("ReplayDelaySet", channel="A", value="600")
    stop = threading.Event()
    def replays():      # B: a clip every 20 s (marks on B's own live picture), played on B
        k = 0
        while not stop.wait(20):
            api("ReplaySelectChannelB"); api("ReplayLive"); time.sleep(0.5)
            api("ReplayMarkInOut", value="8"); time.sleep(0.5)
            api("ReplayPlayLastEvent"); k += 1
    th = threading.Thread(target=replays, daemon=True); th.start()
    pid = tlib.pid()
    f = open(os.path.join(D, "samples.jsonl"), "w")
    long_at = None
    while time.time() - t0 < minutes * 60:
        time.sleep(30)
        t = (time.time() - t0) / 60
        x = tlib.state()
        try: render = hs.state()["render"]
        except Exception as e: render = {"error": str(e)}
        cpu, rss = hs.proc_stats(pid)
        outs = re.findall(r'<outputStats name="([^"]+)"[^>]*state="([^"]*)"', x)
        f.write(json.dumps({"t": round(t, 2), "render": render, "cpu": cpu, "rssMB": rss, "outputs": outs,
                            "delay": dstate(), "events": events()}) + "\n"); f.flush()
        if not base and long_at is None and t >= minutes - 8:     # the last 8 min: A at 62 min behind live
            api("ReplayDelaySet", channel="A", value="3720"); long_at = time.time() - t0
    stop.set()
    api("StopRecording"); time.sleep(2)
    api("ReplayStopRecording"); time.sleep(3)
    alive = tlib.alive()
    tlib.quit_app(); time.sleep(2)
    subprocess.run(["defaults", "delete", B, "replayMonitorTab"], capture_output=True)
    summ = {"alive": alive, "crashes": tlib.crashes(), "longAt": long_at}
    pgm, src = newest(D, "REC-PGM"), newest(D, "REC-SRC")
    summ["pgmGaps"] = gaps(pgm); summ["srcGaps"] = gaps(src)
    if not base:
        fp, fs = decode(pgm), decode(src)
        check_window("S LIVE (Replay input latency)", fp, fs, 3, 13, 0.0)
        for name, a, b, d in (("10 min @ 11 min", 660, 720, 600), ("10 min @ 30 min", 1800, 1860, 600),
                              ("10 min @ end-9 min", minutes * 60 - 600, minutes * 60 - 540, 600),
                              ("62 min @ end", (long_at or 0) + 20, minutes * 60 - 10, 3720)):
            check_window(f"S {name}", fp, fs, a, b, d, step=0.5)
        summ["windows"] = rows
    json.dump(summ, open(os.path.join(D, "summary.json"), "w"), indent=1, default=str)
    print("SUMMARY", json.dumps(summ, default=str)[:2000])


if MODE == "func": func(sys.argv[2], sys.argv[3], sys.argv[4])
elif MODE == "disk": disk(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5])
elif MODE == "fail": fail(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5])
elif MODE == "soak": soak(float(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5], len(sys.argv) > 6 and sys.argv[6] == "base")
elif MODE != "lib": sys.exit(__doc__)
