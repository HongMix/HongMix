#!/usr/bin/env python3
"""3.0.2 #144 (otiumvisuals) Remote Guests return feed in WebKit (hardware H.264), option off by default.
Hidden QC launch only. A random throwaway VDO.Ninja room; the "guest" is a headless Chrome (fresh profile, no
window) viewing the return feed, and its screenshot at the end proves the picture arrived.
  R1 option off (default): the return feed is sent by Chromium (path cef), state live
  R2 option on: WebKit (path webkit), state live; its window is transparent, below the desktop, not shared
  R3 CPU of both paths over 60 s with one guest watching (HongMix + its helpers + the new WebKit / VideoToolbox
     processes; the guest's Chrome not counted)
  R4 WebKit page process ends 3 times: reloaded (1, 2, 4 s), the 4th → back to Chromium, with a note and a log line
Usage: qc302_144.py <out dir> <cam1.mp4> <cam2.mp4>"""
import json, os, re, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.argv, ARGS = [sys.argv[0], "lib"], sys.argv[1:]
import qc302_simple_delay as q
import tlib
from tlib import api

# hidden launch only — except the night run's visible check (HONGMIX_VISIBLE_OK=1, 승훈's OK): Q144_VISIBLE=1
if os.environ.get("Q144_VISIBLE") == "1":
    assert os.environ.get("HONGMIX_VISIBLE_OK") == "1", "visible run needs HONGMIX_VISIBLE_OK=1"
    os.environ.pop("HONGMIX_HIDDEN", None)
else:
    assert os.environ.get("HONGMIX_HIDDEN") == "1", "hidden launch only"
OUT, C1, C2 = ARGS[:3]
os.makedirs(OUT, exist_ok=True)
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
import atexit
atexit.register(lambda: tlib.ours_only() and (api("GuestCallStop"), tlib.quit_app()))   # a failed run leaves nothing open
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
MEASURE = 60


def dw(key, typ, val): subprocess.run(["defaults", "write", B, key, "-" + typ, str(val)])


def ret(v=""):
    r = api("TestGuestReturn", value=v)[1] or ""
    return dict(x.split("=", 1) for x in r.split(";") if "=" in x) if v != "viewurl" else r


def procs():
    out = {}
    for l in subprocess.run(["ps", "-Ao", "pid=,ppid=,time=,comm="], capture_output=True, text=True).stdout.splitlines():
        m = re.match(r"\s*(\d+)\s+(\d+)\s+(\S+)\s+(.*)", l)
        if m:
            t = m.group(3).replace(",", ".")
            parts = [float(x) for x in t.split(":")]
            sec = sum(v * 60 ** (len(parts) - 1 - k) for k, v in enumerate(parts))
            out[int(m.group(1))] = (int(m.group(2)), sec, m.group(4))
    return out


def ours(before, app_pid, chrome_pid):
    """HongMix and its children (CEF helpers), plus XPC processes born during the call (WebKit, VideoToolbox),
    minus the guest Chrome's tree."""
    p = procs()
    def tree(root):
        s, grow = {root}, True
        while grow:
            grow = False
            for k, (pp, _, _) in p.items():
                if pp in s and k not in s: s.add(k); grow = True
        return s
    chrome = tree(chrome_pid) if chrome_pid else set()
    mine = tree(app_pid)
    for k, (pp, _, c) in p.items():
        if k not in before and pp == 1 and k not in chrome and re.search(r"WebKit|VTEncoder|VTDecoder|VideoToolbox", c):
            mine.add(k)
    return {k: p[k] for k in mine if k in p}


def cpu_over(before, app_pid, chrome_pid, secs):
    a = ours(before, app_pid, chrome_pid)
    time.sleep(secs)
    b = ours(before, app_pid, chrome_pid)
    per = {}
    for k, (_, t, c) in b.items():
        d = t - (a[k][1] if k in a else 0)
        name = os.path.basename(c)
        per[name] = per.get(name, 0) + d
    tot = sum(per.values()) / secs * 100
    top = sorted(per.items(), key=lambda x: -x[1])[:5]
    return tot, ", ".join(f"{n} {v / secs * 100:.0f}%" for n, v in top)


def wait_live(secs=60):
    t0 = time.time()
    while time.time() - t0 < secs:
        r = ret()
        if r.get("state") == "live": return r, time.time() - t0
        time.sleep(1)
    return ret(), None


def run_path(webkit, preload=True):
    """preload: Chromium loaded at launch (chromiumAlwaysPreload), as with a browser input in the project"""
    tag = ("webkit" if webkit else "cef") + ("" if preload else "-nochromium")
    d = os.path.join(tlib.T, "q144")
    q.project(d, [C1, C2], 2, [False, False], [0, 0], os.path.join(d, "replay"), program_replay=False)
    dw("remoteGuestsEnabled", "bool", "true")
    dw("chromiumAlwaysPreload", "bool", "true" if preload else "false")
    if webkit: dw("guestReturnWebKit", "bool", "true")
    else: subprocess.run(["defaults", "delete", B, "guestReturnWebKit"], capture_output=True)
    tlib.launch(); time.sleep(5)
    app = tlib.pid()[0]
    before = set(procs())
    api("GuestCallStart"); time.sleep(2)
    r, t = wait_live()
    want = "webkit" if webkit else "cef"
    q.rec(f"R{2 if webkit else 1} {tag}: path {want}, return state live",
          r.get("path") == want and r.get("state") == "live", f"{r}; live after {t:.0f} s" if t else str(r))
    tlib.windows()                          # builds the window-list helper
    if os.environ.get("Q144_VISIBLE") != "1":
        q.rec(f"R0 {tag}: no HongMix window on screen (hidden launch)", not tlib.windows(), str([w["name"] for w in tlib.windows()]))
    if webkit:
        wins = json.loads(subprocess.run([os.path.join(tlib.T, "winlist"), str(app), "all"], capture_output=True, text=True).stdout or "[]")
        small = [w for w in wins if w["w"] <= 64 and w["h"] <= 36]
        open(os.path.join(OUT, "webkit-windows.json"), "w").write(json.dumps(wins, indent=1))
        ok = bool(small) and all(w["alpha"] == 0 and w["sharing"] == 0 for w in small)
        q.rec("R2b webkit window: transparent, below the desktop, not shared (no capture)", ok,
              "; ".join(f"layer {w['layer']} alpha {w['alpha']} sharing {w['sharing']}" for w in small) or "not found")
    url = ret("viewurl")
    prof = os.path.join(tlib.T, f"chrome-guest-{tag}")
    shutil.rmtree(prof, ignore_errors=True)
    png = os.path.join(OUT, f"guest-sees-{tag}.png")
    if os.path.exists(png): os.remove(png)
    port = "9339"
    g = subprocess.Popen([CHROME, "--headless=new", f"--user-data-dir={prof}", "--no-first-run", "--mute-audio",
                          "--autoplay-policy=no-user-gesture-required", "--window-size=1280,720",
                          f"--remote-debugging-port={port}", "--remote-allow-origins=*", url],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    log = os.path.join(OUT, f"guest-{tag}.jsonl")
    pr = subprocess.Popen(["node", os.path.join(os.path.dirname(os.path.abspath(__file__)), "guest_probe.js"),
                           port, str(MEASURE + 30), png], stdout=open(log, "w"), stderr=subprocess.STDOUT)
    time.sleep(30)                          # the guest connects, the encoder settles
    tot, top = cpu_over(before, app, g.pid, MEASURE)
    try: pr.wait(timeout=60)
    except subprocess.TimeoutExpired: pr.kill()
    g.terminate()
    try: g.wait(timeout=10)
    except subprocess.TimeoutExpired: g.kill()
    rows = [json.loads(l) for l in open(log) if l.startswith("{")]
    got = [x for x in rows if x.get("frames")]
    fps = (got[-1]["frames"] - got[0]["frames"]) / max(1, got[-1]["t"] - got[0]["t"]) if len(got) > 1 else 0
    last = rows[-1] if rows else {}
    q.rec(f"R3 {tag}: the guest gets the picture", fps > 10 and last.get("w", 0) >= 1280,
          f"{last.get('w')}×{last.get('h')} {fps:.1f} fps, codec {last.get('codec') or '?'}")
    return tot, top + f" — guest {last.get('w')}×{last.get('h')} {fps:.1f} fps {last.get('codec') or ''}"


res = {}
ONLY = os.environ.get("Q144_ONLY")         # "webkit": that path only (diagnostics)
for webkit in ((True,) if ONLY == "webkit" else (None,) if ONLY == "nochromium" else (False, True, None)):
    if webkit is None:                      # 3.0.1 behavior check: Chromium not loaded at launch, option off
        run_path(False, preload=False)
        api("GuestCallStop"); time.sleep(1); tlib.quit_app(); time.sleep(3)
        break
    res[webkit] = run_path(webkit)
    if webkit and not ONLY:
        # R4: page process ends again and again
        notes = []
        for k in range(3):
            ret("crash"); time.sleep(0.5)
            notes.append(ret().get("path"))
            time.sleep(2 ** k + 3)
            notes.append(ret().get("state"))
        r = ret("crash"); time.sleep(4)
        r = ret()
        log = subprocess.run(["grep", "-c", "back to the standard (Chromium) return feed",
                              os.path.join(q.FAKE, "Library/Logs/HongMix/hongmix.log")],
                             capture_output=True, text=True).stdout.strip()
        q.rec("R4 3 reloads stay WebKit, the 4th process end → Chromium with a note",
              notes[0::2] == ["webkit"] * 3 and r.get("path") == "cef" and bool(r.get("note")),
              f"after each end: {notes}; then {r}; log lines {log}")
        r2, t = wait_live(60)
        q.rec("R4b after the fall back the return feed is live again (Chromium)", r2.get("state") == "live" and r2.get("path") == "cef",
              f"{r2}; {t:.0f} s" if t else str(r2))
    api("GuestCallStop"); time.sleep(1)
    tlib.quit_app(); time.sleep(3)
if ONLY: sys.exit(0)
(c, ct), (w, wt) = res[False], res[True]
q.rec(f"R3 CPU with one guest, {MEASURE} s: Chromium {c:.0f}% vs WebKit {w:.0f}% (of one core)", True,
      f"Chromium: {ct} · WebKit: {wt}")
for k in ("remoteGuestsEnabled", "guestReturnWebKit", "chromiumAlwaysPreload"):
    subprocess.run(["defaults", "delete", B, k], capture_output=True)
q.rec("#144: no crash", not tlib.crashes(), tlib.crashes())
q.write_md(os.path.join(OUT, "결과.md"), "#144 리턴 피드 하드웨어 H.264 (옵션)")
