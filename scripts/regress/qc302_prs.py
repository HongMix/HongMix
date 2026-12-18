#!/usr/bin/env python3
"""3.0.2 PR bundle QC (#149 #148 #146 #145, otiumvisuals) on the QC copy; windows on screen behind others (open -g,
never activated), quit at the end of each part.
  zoom   #149  real clicks (mouse down/up into the window) on input tiles' Cut at 80 % and 100 % interface zoom
  ml     #145  MultiLayout "Animate on air": CUT / AUTO to and from a virtual copy of a boxed input; Program
               recording → biggest frame-to-frame change (ffmpeg scene score) around each switch
  mackie #148  Settings › MIDI › "How to connect over the network" popover, KO and EN, by window id
  clock  #146  the top bar clock against the system clock (OCR), and main-thread CPU / samples with clocks running
Usage: qc302_prs.py <part> <out dir> <cam1.mp4> <cam2.mp4> [label]"""
import json, os, re, subprocess, sys, time, glob
if os.environ.get("HONGMIX_VISIBLE_OK") != "1":    # 3.0.2 (승훈): no test window on his screen without his OK
    sys.exit("This test needs visible windows: run only with 승훈's OK (HONGMIX_VISIBLE_OK=1)")
if os.environ.get("CLOCK_HIDDEN") != "1":          # CLOCK_HIDDEN=1 (with CLOCK_CPU_ONLY): the CPU with no window drawn
    os.environ.pop("HONGMIX_HIDDEN", None)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.argv, ARGS = [sys.argv[0], "lib"], sys.argv[1:]
import qc302_simple_delay as q
import tlib
from tlib import api

PART, OUT, C1, C2 = ARGS[:4]
LABEL = ARGS[4] if len(ARGS) > 4 else "262"
os.makedirs(OUT, exist_ok=True)
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
OCR = os.environ.get("OCR_BIN", "")
FF = q.FF


def dw(key, typ, val): subprocess.run(["defaults", "write", B, key, "-" + typ, str(val)])
def dd(key): subprocess.run(["defaults", "delete", B, key], capture_output=True)


def active():
    time.sleep(0.15)
    m = re.search(r"<active>(\d+)</active>", tlib.state())
    return int(m.group(1)) if m else None


def fresh(d, program=0):
    q.project(d, [C1, C2], 2, [False, False], [0, 0], os.path.join(d, "replay"), program_replay=False)
    S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix")
    p = json.load(open(S)); p["programIndex"] = program
    p["inputs"] = [i for i in p["inputs"] if i["kind"] != "replay"]
    p["replay"]["cameraIDs"] = ["", "", "", ""]
    json.dump(p, open(S, "w"))
    return S


def allwins():
    """Every window of the app with its layer (popovers sit above layer 0)."""
    ps = tlib.ours_only()
    if not ps: return []
    out = subprocess.run([tlib.T + "/winlist", str(ps[0])], capture_output=True, text=True).stdout
    return [w for w in json.loads(out or "[]") if w["onscreen"] and w["w"] > 50 and w["h"] > 50]


def ocr(path):
    """[(x, y, w, h, text)] in image pixels."""
    out = []
    for l in subprocess.run([OCR, path], capture_output=True, text=True).stdout.splitlines():
        if "\t" not in l: continue
        b, t = l.split("\t", 1); x, y, w, h = map(float, b.split(","))
        out.append((x, y, w, h, t.strip()))
    return out


def find_text(path, match):
    """In the in-app picture `path` (content view, 2×, no title bar): where `match` (exact text, or a callable) is, in content points from the
    top-left (what ClickWindow takes) = pixels / 2. Returns (height in pixels, hits)."""
    W = int(subprocess.run(["sips", "-g", "pixelHeight", path], capture_output=True, text=True).stdout.split()[-1])
    hits = [r for r in ocr(path) if (match(r[4]) if callable(match) else r[4] == match)]
    if not hits:            # small labels (80 % zoom) can slip past OCR at 1×: read a 2× copy, map back
        Wp = int(subprocess.run(["sips", "-g", "pixelWidth", path], capture_output=True, text=True).stdout.split()[-1])
        # in a whole-window picture OCR still skips them: strips of the left half (sips ignores a crop as wide as the picture)
        c = path[:-4] + "-2x.png"; Wc, hs = Wp // 2, W * 35 // 100
        for y0 in (W // 2, W * 60 // 100):
            subprocess.run(["sips", "-c", str(hs), str(Wc), "--cropOffset", str(y0), "0", path, "--out", c], capture_output=True)
            subprocess.run(["sips", "-z", str(hs * 2), str(Wc * 2), c], capture_output=True)
            hits = [(x / 2, y / 2 + y0, w / 2, h / 2, t) for x, y, w, h, t in ocr(c)
                    if (match(t) if callable(match) else t == match)]
            if len(hits) >= 2: break
        os.remove(c)
    return W, hits


def frame_of(window, label, n=1):
    r = api("TestPressButton", value=f"{window}|{label}|{n}|frame")[1]
    m = re.match(r"frame ([-\d.]+),([-\d.]+),([-\d.]+),([-\d.]+)", r or "")
    return (float(m.group(1)), float(m.group(2)), float(m.group(3)), float(m.group(4))) if m else None


# ---------------------------------------------------------------------------------------------------------------- #149
def zoom():
    d = os.path.join(tlib.T, "prs-zoom")
    for z in ("0.8", "1.0"):
        fresh(d, 0)
        dw("interfaceZoom", "float", z)
        tlib.launch(); time.sleep(4)
        api("MainWindowSize", value="1600,1000"); time.sleep(2)
        p = os.path.join(OUT, f"zoom-{z}-{LABEL}.png")
        if not tlib.app_shot(p): q.rec(f"Z {LABEL} zoom {z}: in-app picture", False, "SnapshotWindow failed"); tlib.quit_app(); continue
        Hpx, hits = find_text(p, "Cut")
        title = Hpx / 2 - 1000
        cuts = sorted(hits, key=lambda r: r[0])         # tile 1's Cut left of tile 2's
        pts = [((x + w / 2) / 2, (y + h / 2) / 2 - title) for x, y, w, h, _ in cuts]
        src = "OCR"
        if len(pts) < 2:    # OCR missed the small labels: the buttons' own frames (accessibility), still real clicks
            fs = [f for f in (frame_of("HongMix", "Cut", n) for n in range(1, 13)) if f and f[2] < 120 and f[1] > 400]
            pts = sorted(((fx + fw / 2, fy + fh / 2) for fx, fy, fw, fh in fs), key=lambda t: t[0])[:2]
            src = f"accessibility frames ({len(fs)})"
        ok = 0; tries = []
        for k in range(8):
            want = 2 if k % 2 == 0 else 1          # tile 2's Cut, then tile 1's
            if len(pts) < 2: tries.append("Cut not found"); break
            px, py = pts[want - 1]
            api("ClickWindow", value=f"HongMix,{px:.0f},{py:.0f}"); time.sleep(0.6)
            a = active(); ok += a == want; tries.append(f"{want}→{a}")
        if len(pts) >= 2: RESULT.setdefault("zoom", {})[z] = (pts[1][0] - pts[0][0]) * 2   # tile pitch in pixels
        q.rec(f"Z{'1' if z == '0.8' else '2'} {LABEL} zoom {z}: real clicks on tile Cut switch Program",
              ok == 8, f"{ok}/8 ({', '.join(tries)}); Cut buttons {len(cuts)} by OCR; points from {src}")
        tlib.quit_app(); time.sleep(2)
    dd("interfaceZoom")
    zz = RESULT.get("zoom", {})
    if "0.8" in zz and "1.0" in zz:
        q.rec(f"Z3 {LABEL} the 0.8 run really was zoomed (tile pitch 0.8 vs 1.0)", 0.7 < zz["0.8"] / zz["1.0"] < 0.9,
              f"{zz['0.8']:.0f} / {zz['1.0']:.0f} px = {zz['0.8'] / zz['1.0']:.2f}")


# ---------------------------------------------------------------------------------------------------------------- #145
def ml():
    d = os.path.join(tlib.T, "prs-ml")
    S = fresh(d, 0)
    tlib.launch(); time.sleep(4)
    api("AddInput", value="MultiLayout|ML"); time.sleep(1)                          # input 3
    api("CreateVirtualInput", input="1"); time.sleep(1)                             # input 4 = copy of Code1
    api("MultiLayoutBoxInput", input="3", value="1,1"); api("MultiLayoutBoxInput", input="3", value="2,2")
    api("MultiLayoutScene", input="3", value="1"); time.sleep(1)
    tlib.quit_app(); time.sleep(2)
    p = json.load(open(S))
    mls = [i for i in p["inputs"] if i.get("kind") == "multiLayout"]
    if not mls:
        q.rec(f"M0 {LABEL} MultiLayout set up", False, "no MultiLayout in the saved session"); return
    mls[0]["multiLayout"]["animateOnAir"] = True
    json.dump(p, open(S, "w"))
    tlib.launch(); time.sleep(5)
    names = [i.get("name") for i in p["inputs"]]
    q.rec(f"M0 {LABEL} MultiLayout (box 1 = Code1) + virtual copy of Code1, Animate on air", len(p["inputs"]) >= 4,
          f"inputs {names}")
    api("PreviewInput", input="3"); api("Cut"); time.sleep(3)
    api("StartRecording"); t0 = time.time(); time.sleep(3)
    marks = []
    def step(name, fn, val=None):
        marks.append((name, time.time() - t0))
        api(fn, value=val) if val else api(fn); time.sleep(4)
    api("PreviewInput", input="4"); step("CUT ML → copy of Code1", "Cut")
    api("PreviewInput", input="3"); step("CUT copy → ML", "Cut")
    api("PreviewInput", input="4"); step("AUTO ML → copy (1 s)", "Fade", "1000")
    api("PreviewInput", input="3"); step("AUTO copy → ML (1 s)", "Fade", "1000")
    api("PreviewInput", input="1"); step("CUT ML → Code1 (exact box)", "Cut")
    api("StopRecording"); time.sleep(3)
    tlib.quit_app(); time.sleep(2)
    f = q.newest(d, "REC-PGM")
    sc = scene_scores(f)
    for name, t in marks:
        win = [s for (ts, s) in sc if t - 0.3 <= ts <= t + 2.5]
        mx = max(win) if win else -1
        # 3.0.1 (258) jumped 0.255 / 0.402 on the two CUTs through the virtual copy; an animated move stays near 0.02–0.05
        q.rec(f"M {LABEL} {name}: biggest frame-to-frame change < 0.1", 0 <= mx < 0.1, f"scene max {mx:.3f} ({len(win)} frames)")
        RESULT.setdefault("ml", []).append((name, mx))


def scene_scores(path):
    r = subprocess.run([FF, "-hide_banner", "-i", path, "-vf", "select='gte(scene,0)',metadata=print:file=-",
                        "-an", "-f", "null", "-"], capture_output=True, text=True)
    out, ts = [], None
    for line in r.stdout.splitlines():
        m = re.search(r"pts_time:([\d.]+)", line)
        if m: ts = float(m.group(1))
        m = re.search(r"lavfi\.scene_score=([\d.]+)", line)
        if m and ts is not None: out.append((ts, float(m.group(1))))
    return out


# ---------------------------------------------------------------------------------------------------------------- #148
def mackie():
    d = os.path.join(tlib.T, "prs-mackie")
    for lang in ("ko", "en"):
        fresh(d, 0)
        dw("appLanguage", "string", lang); dw("AppleLanguages", "array", lang)
        tlib.launch(); time.sleep(4)
        api("SnapshotView", value="midisettings,/dev/null"); time.sleep(2)
        sw = [w for w in allwins() if w["name"] == "Snapshot midi"]
        link = "네트워크로 연결하는 방법" if lang == "ko" else "How to connect over the network"
        r = "no Snapshot midi window"
        if sw:
            before = tlib.app_shots(os.path.join(OUT, f"mackie-{lang}-before")).get("Snapshot midi")
            Hpx, hits = find_text(before, lambda t: link in t) if before else (0, [])
            title = Hpx / 2 - 820
            if hits:
                x, y, w, h, _ = hits[0]
                api("ClickWindow", value=f"Snapshot midi,{(x + w / 2) / 2:.0f},{(y + h / 2) / 2 - title:.0f}")
                r = "pressed: link"
            else: r = "link not found by OCR"
        time.sleep(1.5)
        ws = allwins()
        main = [w for w in ws if w["name"] == "Snapshot midi"]
        pop = [w for w in ws if w["name"] != "Snapshot midi" and not w["name"].startswith("HongMix") and w["h"] > 150 and w["w"] < 700]
        shot = tlib.app_shots(os.path.join(OUT, f"mackie-{lang}-open")).get("window", "") if main else ""
        ok = bool(pop)           # opened; its text is judged below from the in-app picture
        q.rec(f"K {lang}: X-Touch network popover opens", ok and r.startswith("pressed"), f"{r[:60]}; windows {[(w['name'], w.get('w'), w.get('h')) for w in ws]}"[:300])
        if ok and OCR and shot:
            txt = subprocess.run([OCR, shot], capture_output=True, text=True).stdout
            lines = [l.split("\t", 1)[1] for l in txt.splitlines() if "\t" in l]
            open(os.path.join(OUT, f"mackie-popover-{lang}.txt"), "w").write("\n".join(lines))
            print(f"INFO K {lang} popover text lines (in-app picture): {len(lines)}")
        tlib.quit_app(); time.sleep(2)
    dw("appLanguage", "string", "en"); dw("AppleLanguages", "array", "en")


# ---------------------------------------------------------------------------------------------------------------- #146
def cpu_secs(pid):
    """CPU time the process has used so far (s). Not ps %cpu: that is a running average, so work done just before
    (the pictures) leaks into it."""
    t = subprocess.run(["ps", "-o", "time=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    parts = [float(x) for x in t.replace("-", ":").split(":")]
    return sum(v * 60 ** (len(parts) - 1 - k) for k, v in enumerate(parts))


def share(pid):
    """% of the app's main window that no other window covers (winshare.swift: positions only, no capture)."""
    b = tlib.T + "/winshare"
    if not os.path.exists(b): subprocess.run(["swiftc", "-O", "-o", b, os.path.join(tlib.HERE, "winshare.swift")], check=True)
    return int(subprocess.run([b, str(pid)], capture_output=True, text=True).stdout.strip() or -1)


def cpu_over(pid, secs):
    """(% of one core over secs, WindowServer's %, the Mac's load average, % of the window uncovered at the start and
    end): nothing else is asked of the app meanwhile."""
    sh = share(pid)
    ws = int(subprocess.run(["pgrep", "-x", "WindowServer"], capture_output=True, text=True).stdout.split()[0])
    t0, a, w = time.time(), cpu_secs(pid), cpu_secs(ws)
    time.sleep(secs)
    d = time.time() - t0
    return (cpu_secs(pid) - a) / d * 100, (cpu_secs(ws) - w) / d * 100, os.getloadavg()[0], sh, share(pid)


def clock():
    """CLOCK_CPU_ONLY=1: only the CPU part (the A/B repeat runs against 3.0.1)."""
    d = os.path.join(tlib.T, "prs-clock")
    only = os.environ.get("CLOCK_CPU_ONLY") == "1"
    fresh(d, 0)
    tlib.launch(); time.sleep(6)
    api("MainWindowSize", value="1600,1000"); time.sleep(2)
    pid = tlib.pid()[0]
    api("StartRecording"); rec0 = time.time()
    time.sleep(10)                      # settled
    secs = 30
    before = cpu_over(pid, secs)        # no picture has been taken in this launch yet
    q.rec(f"C2 {LABEL} CPU with clocks running, before any picture ({secs} s)", True,
          "app {:.1f} % · WindowServer {:.1f} % · load {:.1f} · window uncovered {}→{} %".format(*before))
    RESULT["clock"] = {"cpu_before": before}
    if not only:
        errs, durs = [], []
        for k in range(15):
            p = os.path.join(OUT, f"clock-{LABEL}-{k}.png")
            t = time.time(); tlib.app_shot(p); t2 = time.time()
            txt = subprocess.run([OCR, p], capture_output=True, text=True).stdout if OCR else ""
            hh = [m.group(0) for m in re.finditer(r"\b(\d{2}):(\d{2}):(\d{2})\b", txt)]
            # the REC timer: whole seconds since recording started. The app draws the window first, then paints the
            # monitors in and writes the PNG, so the picture's moment is the request (t), not the middle of the call.
            el = t - rec0; durs.append(t2 - t)
            best = None
            for h in hh:
                H, M, Sx = map(int, h.split(":"))
                diff = (H * 3600 + M * 60 + Sx) - el
                if -3 <= diff <= 1.5 and (best is None or abs(diff) < abs(best)): best = diff
            errs.append(best)
            time.sleep(1.23)            # not a whole number of seconds per round: the reads walk through the second
        got = [e for e in errs if e is not None]
        q.rec(f"C1 {LABEL} bottom-bar REC timer vs time since StartRecording (15 reads; whole seconds, redrawn once a second → up to −2 s)",
              len(got) >= 13 and all(-2.3 <= e <= 0.3 for e in got),
              "offsets s: " + ", ".join("—" if e is None else f"{e:+.2f}" for e in errs)
              + f"; one picture took {sum(durs) / len(durs):.2f} s")
        pct = subprocess.run(["ps", "-o", "%cpu=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
        after = cpu_over(pid, secs)
        q.rec(f"C3 {LABEL} CPU right after the pictures ({secs} s)", True,
              "app {:.1f} % · WindowServer {:.1f} % · load {:.1f} · window uncovered {}→{} %".format(*after) + f" · ps %cpu at the start {pct}")
        RESULT["clock"].update(cpu_after=after, ps_pct_after=pct, errs=errs, picture_s=durs)
    api("StopRecording"); time.sleep(2)
    tlib.quit_app(); time.sleep(2)


RESULT = {}
{"zoom": zoom, "ml": ml, "mackie": mackie, "clock": clock}[PART]()
q.rec(f"{PART} {LABEL}: no crash", not tlib.crashes(), tlib.crashes())
json.dump(RESULT, open(os.path.join(OUT, f"{PART}-{LABEL}.json"), "w"))
q.write_md(os.path.join(OUT, "결과.md"), f"PR 묶음 {PART} ({LABEL})")
