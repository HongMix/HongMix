"""Shared helpers for the release's item-by-item functional regression (scripts/regress/p1.py … p8.py).
Paths come from the environment so the suite runs from any clone:
  HONGMIX_APP            the test build (default <repo>/build/cli/HongMix.app)
  HONGMIX_REGRESS_OUT    results, state dumps, winlist binary (default $TMPDIR/hongmix-regress)
  HONGMIX_REGRESS_DIR    test folder for recordings / replay / stream files (deleted by the operator afterwards)
  HONGMIX_REGRESS_MEDIA  test media (default <repo>/build/stress/media, made by scripts/make-test-media.sh)
  HONGMIX_FAKE_HOME      throwaway home folder: the app runs with CFFIXED_USER_HOME there (operator settings untouched)
  HONGMIX_CRASH_BASELINE file listing the DiagnosticReports names present before the run (optional)
"""
import json, os, subprocess, sys, time, urllib.parse, urllib.request, re, tempfile
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, REPO + "/scripts/stress")
import hongmix_stress as hs
APP = os.environ.get("HONGMIX_APP", REPO + "/build/cli/HongMix.app")
EXE = APP + "/Contents/MacOS/HongMix"
T = os.environ.get("HONGMIX_REGRESS_OUT", os.path.join(tempfile.gettempdir(), "hongmix-regress"))
REG = os.environ.get("HONGMIX_REGRESS_DIR", T + "/files")
MEDIA = os.environ.get("HONGMIX_REGRESS_MEDIA", REPO + "/build/stress/media")
SHOTS = os.environ.get("HONGMIX_REGRESS_SHOTS", T + "/shots")
CRASH_BASELINE = os.environ.get("HONGMIX_CRASH_BASELINE", T + "/crash-baseline.txt")
os.makedirs(T, exist_ok=True); os.makedirs(REG, exist_ok=True)
# 3.0.2: this Mac's own rights over HTTP need this header (ignored by older builds)
_op = urllib.request.build_opener(); _op.addheaders.append(("X-HongMix-Local", "1")); urllib.request.install_opener(_op)
BUNDLE = os.environ.get("HONGMIX_BUNDLE", hs.BUNDLE)   # the QC copy has its own id (own settings domain)
RESULTS = T + "/results.jsonl"

def api(fn=None, timeout=10, **p):
    q = {}
    if fn: q["Function"] = fn
    for k, v in p.items():
        q[k[0].upper() + k[1:]] = v
    url = hs.API + ("?" + urllib.parse.urlencode(q) if q else "")
    try:
        with urllib.request.urlopen(url, timeout=timeout) as r:
            return r.status, r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")
    except Exception as e:
        return -1, str(e)

def ok(fn, **p):
    s, t = api(fn, **p)
    return s == 200 and "success" in t.lower(), s, t[:200]

def rec(area, name, passed, detail=""):
    with open(RESULTS, "a") as f:
        f.write(json.dumps({"area": area, "name": name, "pass": passed, "detail": str(detail)[:400], "t": time.strftime("%H:%M:%S")}, ensure_ascii=False) + "\n")
    print(("PASS " if passed else "FAIL ") + area + " / " + name + " : " + str(detail)[:200], flush=True)

def pid():
    out = subprocess.run(["pgrep", "-x", "HongMix"], capture_output=True, text=True).stdout.split()
    return [int(x) for x in out if "/two/sub/" not in subprocess.run(["ps", "-o", "command=", "-p", x], capture_output=True, text=True).stdout]   # the linked second test copy (hm308 ops.py) is ours too

def ours_only():
    """Every running HongMix must be our test build."""
    for p in pid():
        path = subprocess.run(["ps", "-o", "comm=", "-p", str(p)], capture_output=True, text=True).stdout.strip()
        if not (path.startswith(APP) or path.startswith(APP.replace("/private/tmp/", "/tmp/", 1))):  # /tmp → /private/tmp symlink
            raise SystemExit(f"OTHER HongMix running: pid {p} {path}")
    return pid()

def alive():
    s, _ = api("", timeout=5)
    return s == 200

def crashes():
    base = set(open(CRASH_BASELINE).read().split()) if os.path.exists(CRASH_BASELINE) else set()
    now = [x for x in os.listdir(os.path.expanduser("~/Library/Logs/DiagnosticReports")) if "HongMix" in x or "hongmix" in x.lower()]
    return sorted(set(now) - base)

def state():
    return api()[1]

def rate():
    """The format the app really runs at (an unknown formatID in a project becomes 1080p29.97 without a word)."""
    m = re.search(r"<format>([^<]*)</format>", state() or ""); return m[1].replace(" ", "") if m else "?"

def launch(wait=60):
    if ours_only(): raise SystemExit("already running")
    # HONGMIX_FAKE_HOME: run with a throwaway home (settings, Application Support) so the operator's are never touched
    fake = os.environ.get("HONGMIX_FAKE_HOME")
    env = ["--env", "CFFIXED_USER_HOME=" + fake] if fake else []
    # QC copies don't ask for Screen Recording (browser inputs take the slower path); QC_SCREEN_CAPTURE=1 = the real path
    if fake and os.environ.get("QC_SCREEN_CAPTURE") != "1": env += ["--env", "HONGMIX_QC_NO_SCREEN_CAPTURE=1"]
    # the first-launch Encoding Test would run into every other test; QC_FIRSTRUN=1 = test it (hidden: without its window)
    env += ["--env", "HONGMIX_QC_FIRSTRUN=" + ("nowindow" if os.environ.get("QC_FIRSTRUN") == "1" else "off")]
    for kv in os.environ.get("HONGMIX_LAUNCH_ENV", "").split():   # extra app environment, e.g. HONGMIX_RETURN_STATS=1
        env += ["--env", kv]
    if fake: os.makedirs(fake + "/Library/Preferences", exist_ok=True)
    # HONGMIX_HIDDEN=1 (offscreen SnapshotView shots only): launch hidden too, so no window shows up on the operator's screen
    hidden = ["-j"] if os.environ.get("HONGMIX_HIDDEN") == "1" else []
    # HONGMIX_STDERR=file: what macOS writes there says why an AppKit exception ended the app
    err = ["--stderr", os.environ["HONGMIX_STDERR"]] if os.environ.get("HONGMIX_STDERR") else []
    subprocess.run(["open", "-g", "-n"] + hidden + err + env + [APP])
    t0 = time.time()
    while time.time() - t0 < wait:
        if api(timeout=3)[0] == 200:
            time.sleep(4)
            ours_only()
            api("DoNotDisturbOff"); api("SetHeadphonesVolume", value="0")
            return True
        time.sleep(1)
    return False

def quit_app():
    for fn in ("StopRecording", "StopExternal", "StopStreaming", "StopMultiCorder", "ReplayStopRecording", "AudioPlayerStop"):
        api(fn)
    time.sleep(2)
    # 3.0.1: p7 checks the relaunch against the number of inputs open right before this quit (was a fixed 18)
    try:
        n = len(re.findall(r'<input key', state()))
        if n: open(os.path.join(T, "inputs-before-relaunch.txt"), "w").write(str(n))
    except Exception:
        pass
    subprocess.run(["osascript", "-e", "with timeout of 30 seconds", "-e", f'tell application id "{BUNDLE}" to quit', "-e", "end timeout"], capture_output=True)
    if pid():       # 3.0.2: asks when that deletes recorded Replay footage; here that is meant
        try: api("NonModalPress", timeout=3, value="quitWhileLive,1")
        except Exception: pass
    for _ in range(40):
        if not pid(): return True
        time.sleep(0.5)
    for p in ours_only():
        subprocess.run(["kill", str(p)])
    time.sleep(3)
    return not pid()

def windows():
    ps = ours_only()
    if not ps: return []
    wl = T + "/winlist"
    if not os.path.exists(wl):   # small CGWindowList helper (window names / ids of one pid)
        subprocess.run(["swiftc", "-O", "-o", wl, HERE + "/winlist.swift"], capture_output=True)
    out = subprocess.run([wl, str(ps[0])], capture_output=True, text=True).stdout
    return [w for w in json.loads(out or "[]") if w["layer"] == 0 and w["w"] > 50 and w["h"] > 50 and w["onscreen"]]

def shot(win_id, path):
    """macOS screencapture of one window. Refused unless HONGMIX_ALLOW_SCREENCAPTURE=1: on 2026-12-18 03:42 a
    `screencapture -l` was the last call before WindowServer hung and the operator was logged out.
    Use app_shot / app_shots (the app draws its own windows, no WindowServer capture)."""
    if os.environ.get("HONGMIX_ALLOW_SCREENCAPTURE") != "1":
        raise RuntimeError("screencapture refused (HONGMIX_ALLOW_SCREENCAPTURE=1 to allow): use tlib.app_shot")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    r = subprocess.run(["screencapture", "-x", "-o", "-l", str(win_id), path], capture_output=True, text=True)
    return os.path.exists(path)

def app_shot(path):
    """The main window's content view drawn by the app (SnapshotWindow): no title bar; live monitors painted in."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.path.exists(path): os.remove(path)
    api("SnapshotWindow", value=path)
    return os.path.exists(path) and os.path.getsize(path) > 0

def app_shots(folder):
    """Every visible window of the app, popovers too, drawn by the app (SnapshotAllWindows) -> {title: png path}.
    An untitled window (a popover) is "window"; live monitors stay empty."""
    for f in (os.listdir(folder) if os.path.isdir(folder) else []):
        if re.match(r"\d+-.*\.png$", f): os.remove(os.path.join(folder, f))
    api("SnapshotAllWindows", value=folder)
    out = {}
    for f in sorted(os.listdir(folder) if os.path.isdir(folder) else []):
        m = re.match(r"\d+-(.*)\.png$", f)
        if m: out.setdefault(m.group(1), os.path.join(folder, f))
    return out

def defaults_write(key, typ, val):
    subprocess.run(["defaults", "write", BUNDLE, key, "-" + typ, str(val)])


# --- timing-robust checks (2.9.6): poll instead of one fixed sleep ---------------------------------------------
def poll(get, cond, timeout, step=0.1):
    """Calls get() until cond(value) holds or timeout seconds pass; returns (held, last value)."""
    t0 = time.time()
    while True:
        v = get()
        if cond(v): return True, v
        if time.time() - t0 >= timeout: return False, v
        time.sleep(step)

def meter(tag, x=None):
    """meterF1 of <master>, <busA> … in the XML state (-1 when missing)."""
    x = x if x is not None else state()
    r = re.search(rf'<{tag} [^>]*meterF1="([\d.]+)"', x)
    return float(r.group(1)) if r else -1

def input_meter(number):
    r = re.search(rf'number="{number}"[^>]*meterF1="([\d.]+)"', state())
    return float(r.group(1)) if r else -1

def wait_silent(get, limit=0.003, timeout=3.0):
    """Meters fall over a few frames (ballistics): silent = below limit within timeout seconds."""
    return poll(get, lambda v: 0 <= v < limit, timeout)

def bus_tag(tag, x=None):
    x = x if x is not None else state()
    r = re.search(rf'<{tag} [^>]*>', x)
    return r.group(0) if r else ""

def wait_bus(tag, attr, timeout=1.0):
    """Bus state after a call: polls up to timeout s for attr (e.g. 'muted="True"') on <tag>."""
    return poll(lambda: bus_tag(tag), lambda v: attr in v, timeout)

def jstate():
    with urllib.request.urlopen(hs.API + "state", timeout=10) as r:
        return json.loads(r.read())

def input_number(type_=None, title=None):
    """Number of the first input matching type and/or title in the XML state (None when missing)."""
    for n, ty, ti in re.findall(r'<input key="[^"]*" number="(\d+)" type="([^"]*)" title="([^"]*)"', state()):
        if (type_ is None or ty == type_) and (title is None or ti == title): return n
    return None

def ensure_replay_inputs():
    """Instant Replay channel inputs (precondition of ReplayPlayLastEventToOutput): adds Replay A / B if missing.
    Returns Replay A's input number."""
    for ch in ("A", "B"):
        if input_number(title="Replay " + ch) is None:
            api("AddInput", value="Replay|" + ch); time.sleep(1)
    return input_number(title="Replay A")


def must_write(folders, within=10, least=50000):
    """QC: every file the check at the end needs is really being written, or stop now instead of after the whole run.
    folders = {name: folder}; one recording (mov, mp4, ts, mkv, bin) per folder has to grow past `least` bytes."""
    import glob
    t = time.time(); need = dict(folders)
    while need and time.time() - t < within:
        for n, d in list(need.items()):
            if any(os.path.getsize(f) > least for e in ("mov", "mp4", "ts", "mkv", "bin") for f in glob.glob(os.path.join(d, "**", "*." + e), recursive=True) if os.path.exists(f)): need.pop(n)
        time.sleep(.25)
    if need: quit_app(); raise SystemExit(f"Error: stopped after {within} s, nothing is recorded for {', '.join(need)}")
