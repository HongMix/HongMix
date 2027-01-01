#!/usr/bin/env python3
"""HongMix stress / soak runner over the HTTP control API (port 8088).

    python3 scripts/stress/hongmix_stress.py --profile quick|stress|soak [--seed N] [--minutes M]
                                              [--criteria scripts/stress/criteria.json] [--app PATH] [--keep]

Exit codes: 0 = all criteria passed, 1 = a criterion failed (see report), 2 = could not run (preflight/setup).
It runs HongMix on a separate test project (the user's last session is backed up and put back afterwards),
records to a local test folder, logs every action and sample with a timestamp and the seed, and writes
report.md + summary.json under build/stress/<run>/. "DONE" in the log is not success: only the exit code is.
"""
import argparse, datetime, json, os, plistlib, random, re, shutil, signal, subprocess, sys, threading, time
import urllib.parse, urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stresslib as sl

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
API = "http://127.0.0.1:8088/api/"
PING_BG = "http://127.0.0.1:8088/api/ping-bg"   # 2.9.6: answered off HongMix's main thread
# HongMix's HTTP password (Basic auth, any user name), only from the environment: never stored or logged
_pw = os.environ.get("HONGMIX_API_PASSWORD", "")
AUTH = ("Basic " + __import__("base64").b64encode((":" + _pw).encode()).decode()) if _pw else ""
BUNDLE = os.environ.get("HONGMIX_BUNDLE", "com.hongseunghoon.HongMix")   # QC copy: its own id
# HONGMIX_FAKE_HOME: the app runs with CFFIXED_USER_HOME there (session, incidents, recordings stay out of the operator's home)
FAKE_HOME = os.environ.get("HONGMIX_FAKE_HOME")
HOME_DIR = FAKE_HOME or os.path.expanduser("~")
SESSION = os.path.join(HOME_DIR, "Library/Application Support/HongMix/last-session.bmix")
SRT_PORT = 9119
SRT_OUT_PORT = 9201          # STREAM output → a local ffmpeg listener (nothing leaves the Mac)
WEB_PORT = 8766              # local page for the Browser input
NDI_NAME = "HongMix Stress"
# HONGMIX_STRESS_BACKGROUND=1: launch with open -g (HongMix stays behind the frontmost app; the screen is not taken)
OPEN_BG = (["-g"] if os.environ.get("HONGMIX_STRESS_BACKGROUND") == "1" else []) + (["--env", "CFFIXED_USER_HOME=" + FAKE_HOME] if FAKE_HOME else [])
NDI_COUNT = 6
NDI_LIB = "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib"


def ndi_find(wanted, wait_s=10, others=None):
    """The full NDI names (MACHINE (source)) of our NDI outputs, found with the NDI SDK's finder."""
    if not os.path.exists(NDI_LIB):
        return {}
    import ctypes
    lib = ctypes.CDLL(NDI_LIB)
    lib.NDIlib_initialize.restype = ctypes.c_bool
    if not lib.NDIlib_initialize():
        return {}

    class Src(ctypes.Structure):
        _fields_ = [("name", ctypes.c_char_p), ("url", ctypes.c_char_p)]
    lib.NDIlib_find_create_v2.restype = ctypes.c_void_p
    lib.NDIlib_find_create_v2.argtypes = [ctypes.c_void_p]
    lib.NDIlib_find_wait_for_sources.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
    lib.NDIlib_find_get_current_sources.restype = ctypes.POINTER(Src)
    lib.NDIlib_find_get_current_sources.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_uint32)]
    lib.NDIlib_find_destroy.argtypes = [ctypes.c_void_p]
    f = lib.NDIlib_find_create_v2(None)
    found, deadline = {}, time.time() + wait_s
    while time.time() < deadline and len(found) < len(wanted):
        lib.NDIlib_find_wait_for_sources(f, 1000)
        n = ctypes.c_uint32(0)
        arr = lib.NDIlib_find_get_current_sources(f, ctypes.byref(n))
        for i in range(n.value):
            full = arr[i].name.decode("utf-8", "replace")
            mine = False
            for w in wanted:
                if full.endswith(f"({w})"):
                    found[w] = full
                    mine = True
            if others is not None and not mine and f"({NDI_NAME}" not in full and full not in others:
                others.append(full)
    lib.NDIlib_find_destroy(f)
    return found
CALL_ROOM, CALL_PASSWORD = "hmstresstest" + str(os.getpid()), "stress" + str(os.getpid())


class SetupError(Exception):
    pass


# ---------------------------------------------------------------- logging

class Log:
    def __init__(self, folder, seed):
        self.folder, self.seed, self.t0 = folder, seed, time.time()
        self.events = open(os.path.join(folder, "events.jsonl"), "a")
        self.lock = threading.Lock()

    def t(self):
        return round(time.time() - self.t0, 2)

    def write(self, kind, **kw):
        rec = {"ts": datetime.datetime.now().isoformat(timespec="milliseconds"), "t": self.t(), "seed": self.seed, "kind": kind, **kw}
        with self.lock:
            self.events.write(json.dumps(rec) + "\n")
            self.events.flush()
        if kind in ("action", "phase", "note", "error", "check"):
            print(f"[{rec['t']:8.1f}s] {kind}: " + ", ".join(f"{k}={v}" for k, v in kw.items()), flush=True)


# ---------------------------------------------------------------- API

def api(fn=None, timeout=8, **params):
    """Call an API function (or fetch the XML state with fn=None). Returns (ok, text)."""
    q = {}
    if fn:
        q["Function"] = fn
    q.update({k.capitalize() if k in ("input", "value", "duration") else k: v for k, v in params.items()})
    url = API + ("?" + urllib.parse.urlencode(q) if q else "")
    req = urllib.request.Request(url)
    if AUTH:
        req.add_header("Authorization", AUTH)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status == 200, r.read().decode("utf-8", "replace")
    except Exception as e:
        if HANG_WATCH is not None and is_timeout(e):
            HANG_WATCH.on_timeout(fn or "state")
        return False, str(e)


def is_timeout(e):
    if isinstance(e, TimeoutError):          # socket.timeout is TimeoutError since 3.10
        return True
    r = getattr(e, "reason", None)
    return isinstance(r, TimeoutError) or "timed out" in str(e).lower()


def ping_bg(timeout=2):
    """/api/ping-bg (2.9.6): HongMix's hang watchdog counters, answered on the HTTP queue, so it still answers while
    the main thread is stuck. None = no answer (the app is gone or its HTTP server is stuck too)."""
    req = urllib.request.Request(PING_BG)
    if AUTH:
        req.add_header("Authorization", AUTH)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return json.loads(r.read().decode("utf-8", "replace")).get("mainHangs") or {}
    except Exception:
        return None


class HangWatch:
    """On an API timeout: ask /api/ping-bg whether HongMix's main thread is hung ("main hung N ms") or the API was just
    slow, and the first time in each hang run `sample <pid> 3` into the run folder (HongMix writes its own stacks to
    ~/Movies/HongMix/Incidents too; `sample` is the outside view). At the end, this run's uiHang incident folders are
    copied into the run folder with their stacks demangled (`xcrun swift-demangle`)."""

    INCIDENTS = os.path.join(HOME_DIR, "Movies/HongMix/Incidents")

    def __init__(self, folder, log, pid_fn):
        self.folder, self.log, self.pid_fn = folder, log, pid_fn
        self.t0 = time.time()
        self.lock = threading.Lock()
        self.sampled, self.procs, self.events = set(), [], []

    def on_timeout(self, where):
        h = ping_bg()
        if h is None:
            self.log.write("note", msg=f"API timeout ({where}); /api/ping-bg didn't answer either (app gone or HTTP stuck)")
            with self.lock:
                self.events.append({"t": self.log.t(), "where": where, "pingBg": False})
            return
        lag, hung, n = h.get("mainLagMs") or 0, bool(h.get("hungNow")), h.get("count") or 0
        if not hung:
            self.log.write("note", msg=f"API timeout ({where}) but main answers (lag {lag} ms): slow, not hung")
            with self.lock:
                self.events.append({"t": self.log.t(), "where": where, "hung": False, "lagMs": lag})
            return
        self.log.write("error", where=where, msg=f"main hung {lag} ms", hang=n, longestMs=h.get("longestMs"))
        with self.lock:
            self.events.append({"t": self.log.t(), "where": where, "hung": True, "lagMs": lag, "hang": n})
            if n in self.sampled:
                return
            self.sampled.add(n)
            pid = self.pid_fn()
            if not pid:
                return
            path = os.path.join(self.folder, f"sample-hang{n}-pid{pid}.txt")
            try:
                self.procs.append(subprocess.Popen(["/usr/bin/sample", str(pid), "3", "-file", path],
                                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
                self.log.write("note", msg=f"sampling the hung app (hang #{n}) → {os.path.basename(path)}")
            except OSError as e:
                self.log.write("error", where="sample", msg=str(e)[:200])

    def collect_stacks(self):
        """This run's <date>_uiHang folders → <run>/hangs/<folder>/, stacks*.txt also as *.demangled.txt."""
        out = []
        try:
            names = sorted(os.listdir(self.INCIDENTS))
        except OSError:
            return out
        for n in names:
            src = os.path.join(self.INCIDENTS, n)
            if not n.endswith("_uiHang") or not os.path.isdir(src) or os.path.getmtime(src) < self.t0 - 5:
                continue
            dst = os.path.join(self.folder, "hangs", n)
            shutil.copytree(src, dst, dirs_exist_ok=True)
            for f in sorted(os.listdir(dst)):
                if not (f.startswith("stacks") and f.endswith(".txt")) or f.startswith("stacks-raw") or ".demangled" in f:
                    continue
                try:
                    with open(os.path.join(dst, f), "rb") as i:
                        r = subprocess.run(["xcrun", "swift-demangle"], stdin=i, capture_output=True, timeout=60)
                    if r.returncode == 0 and r.stdout:
                        with open(os.path.join(dst, f[:-4] + ".demangled.txt"), "wb") as o:
                            o.write(r.stdout)
                except (OSError, subprocess.TimeoutExpired) as e:
                    self.log.write("error", where="swift-demangle", msg=str(e)[:200])
            out.append(os.path.relpath(dst, self.folder))
        return out

    def summary(self):
        for p in self.procs:                 # a running `sample` takes ~3 s
            try:
                p.wait(10)
            except subprocess.TimeoutExpired:
                p.kill()
        h = ping_bg() or {}
        folders = self.collect_stacks()
        with self.lock:
            hung = [e for e in self.events if e.get("hung")]
            return {"apiTimeouts": len(self.events), "hungSeen": len(hung),
                    "maxLagMsSeen": max((e["lagMs"] for e in hung), default=0), "samples": len(self.sampled),
                    "appCount": h.get("count"), "appLongestMs": h.get("longestMs"), "stackFolders": folders}


HANG_WATCH = None


def state():
    ok, text = api()
    if not ok:
        raise sl.StateError(text)
    return sl.parse_state(text)


def find_input(st, title):
    for i in st["inputs"]:
        if i.get("title") == title:
            return i
    return None


# ---------------------------------------------------------------- app control

def app_pid(app):
    exe = os.path.join(app, "Contents", "MacOS", "HongMix")
    out = subprocess.run(["pgrep", "-f", exe + "$"], capture_output=True, text=True).stdout.split()
    return int(out[0]) if out else None


def quit_app(log):
    subprocess.run(["osascript", "-e", "with timeout of 30 seconds", "-e", f'tell application id "{BUNDLE}" to quit',
                    "-e", "end timeout"], capture_output=True)
    for _ in range(40):
        if not subprocess.run(["pgrep", "-x", "HongMix"], capture_output=True).stdout:
            return
        time.sleep(0.5)
    log.write("note", msg="HongMix did not quit in 20 s; sending SIGTERM")
    subprocess.run(["pkill", "-x", "HongMix"])
    time.sleep(3)


def set_silent(on):
    """2.9.5: HongMix's alert sounds (signal-loss Tink/Sosumi, wake Funk, Video Cue beep) stay quiet while a test
    runs (`stressSilent`, honoured by the app, never set by it). Deleted again at the end of every run."""
    if on:
        subprocess.run(["defaults", "write", BUNDLE, "stressSilent", "-bool", "true"], capture_output=True)
    else:
        subprocess.run(["defaults", "delete", BUNDLE, "stressSilent"], capture_output=True)


def launch_app(app, log, wait=60):
    subprocess.run(["open", *OPEN_BG, "-n", app])
    deadline = time.time() + wait
    while time.time() < deadline:
        try:
            state()
            time.sleep(4)          # let inputs start
            return
        except Exception:
            time.sleep(1)
    raise SetupError("HongMix's API did not answer within %d s after launch" % wait)


def proc_stats(pid):
    if not pid:
        return None, None
    out = subprocess.run(["ps", "-o", "%cpu=,rss=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    if not out:
        return None, None
    cpu, rss = out.replace(",", ".").split()[:2]
    return float(cpu), round(int(rss) / 1024, 1)


def set_hardware_look(on):
    subprocess.run(["defaults", "write", BUNDLE, "appLookHardware", "-bool", "true" if on else "false"])


def read_hardware_look():
    r = subprocess.run(["defaults", "read", BUNDLE, "appLookHardware"], capture_output=True, text=True)
    return None if r.returncode else r.stdout.strip() == "1"


# ---------------------------------------------------------------- media

FFMPEG = shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
FFPROBE = shutil.which("ffprobe") or "/opt/homebrew/bin/ffprobe"
SLT = shutil.which("srt-live-transmit") or "/opt/homebrew/bin/srt-live-transmit"   # ffmpeg here may lack SRT


def ensure_media(folder, log):
    want = ["01_h264_1080p2997_stereo48k.mp4", "02_h264_720p5994.mp4", "04_h264_1080p50_bars.mp4", "05_hevc_2160p30.mp4",
            "08_prores4444_alpha_lowerthird.mov", "20_tone_1k_48k_stereo.wav", "31_png_alpha_corner_logo.png"]
    if all(os.path.exists(os.path.join(folder, w)) for w in want):
        return {w: os.path.join(folder, w) for w in want}
    log.write("note", msg="making test media (scripts/make-test-media.sh)")
    r = subprocess.run(["bash", os.path.join(ROOT, "scripts", "make-test-media.sh"), folder, "20"], capture_output=True, text=True)
    if r.returncode:
        raise SetupError("make-test-media.sh failed: " + r.stderr[-500:])
    missing = [w for w in want if not os.path.exists(os.path.join(folder, w))]
    if missing:
        raise SetupError(f"test media missing: {missing}")
    return {w: os.path.join(folder, w) for w in want}


# ---------------------------------------------------------------- test project

def write_test_project(rec_folder):
    record = {"kind": "record", "name": "Stress REC", "recordFolder": rec_folder, "recordContainer": "mp4",
              "videoCodec": "h264", "videoKbps": 12000, "splitMinutes": 0}
    # six NDI outputs on Output 1–4 (Program, Preview, MultiView, an input), each received back by an NDI input
    ndis = [{"kind": "ndi", "name": f"Stress NDI {k}", "ndiName": f"{NDI_NAME} {k}", "bus": (k - 1) % 4 + 1} for k in range(1, NDI_COUNT + 1)]
    streams = [{"kind": "stream", "name": f"Stress STREAM {k}", "proto": "srt", "srtHost": "127.0.0.1",
                "srtPort": SRT_OUT_PORT + k - 1, "srtMode": "caller", "srtLatencyMs": 200, "videoKbps": 6000} for k in (1, 2)]
    proj = {"version": 4, "formatID": "1080p50", "inputs": [], "outputs": [record] + ndis + streams,
            "guestRoom": {"room": CALL_ROOM, "password": CALL_PASSWORD, "moderatorKey": "stressmod", "name": "HongMix Stress"}}
    os.makedirs(os.path.dirname(SESSION), exist_ok=True)
    with open(SESSION, "w") as f:
        json.dump(proj, f)


# ---------------------------------------------------------------- the run

class Runner:
    def __init__(self, args):
        self.args = args
        self.seed = args.seed if args.seed is not None else random.randrange(1, 10**6)
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
        self.dir = os.path.join(ROOT, "build", "stress", f"{stamp}-{args.profile}-seed{self.seed}")
        self.rec_dir = os.path.join(self.dir, "recordings")
        os.makedirs(self.rec_dir, exist_ok=True)
        self.log = Log(self.dir, self.seed)
        global HANG_WATCH
        HANG_WATCH = HangWatch(self.dir, self.log, lambda: self.pid)
        self.samples, self.restarts = [], []
        self.stop_sampling = threading.Event()
        self.pid = None
        self.srt_proc = None
        self.helpers = []          # local receivers / servers / the test guest (stopped in cleanup)
        self.backup = os.path.join(self.dir, "user-session-backup.bmix")
        self.look_before = None
        self.results = {"profile": args.profile, "seed": self.seed, "tests": {}, "notTested": [], "skipped": []}
        self.titles = {}
        crit = json.load(open(args.criteria))
        self.criteria = crit.get(args.profile, {})

    # -- helpers
    def act(self, fn, expect=None, **p):
        ok, text = api(fn, **p)
        good = ok and "completed successfully" in text.lower() if expect is None else ok
        self.log.write("action", fn=fn, params=p, ok=good, reply=text[:120])
        return good

    def sampler(self):
        while not self.stop_sampling.is_set():
            try:
                s = state()
                cpu, rss = proc_stats(self.pid)
                rec = {"t": self.log.t(), "render": s["render"], "cpu": cpu, "rssMB": rss,
                       "audioUnder": sum((x.get("mixUnderflows") or 0) for x in s["inputStats"].values())
                                     + sum((x.get("underflowCallbacks") or 0) for x in s["audioOut"].values()),
                       # 2.9.6: ring starved (HongMix) vs source silent; without the split starved = all
                       "audioSplit": sl.audio_underflows(s["inputStats"], s["audioOut"]),
                       "starvedByInput": {str(k): v.get("mixUnderflowsRingStarved") for k, v in s["inputStats"].items()},
                       "jitterExtraMs": {str(k): v.get("audioJitterExtraMs") for k, v in s["inputStats"].items()},
                       "audioBufMs": {str(k): v.get("audioBufferMs") for k, v in s["inputStats"].items()},
                       # NDI inputs: longest gap between audio frames since the last read (late sound shows here)
                       "ndiAudioGapMs": {str(k): v.get("ndiAudioGapMaxMs") for k, v in s["inputStats"].items()
                                         if v.get("ndiAudioGapMaxMs") is not None},
                       "underByInput": {str(k): v.get("mixUnderflows") or 0 for k, v in s["inputStats"].items()},
                       # 2.9.6 (248): sound skipped / held back while audible (re-align), no underflow counter sees it
                       "skipsByInput": {str(k): (v.get("audioSkips") or 0) + (v.get("audioRealignWaits") or 0)
                                        for k, v in s["inputStats"].items()},
                       "skipMaxMs": max([v.get("audioSkipMaxMs") or 0 for v in s["inputStats"].values()] or [0]),
                       "srtBufMs": {str(k): v.get("bufferMs") for k, v in s["srt"].items()},
                       "reconnects": sum((o.get("reconnects") or 0) for o in s["outputs"].values()),
                       "positions": {i["title"]: (i.get("position"), i.get("duration"), i.get("state")) for i in s["inputs"]},
                       "signalLost": {str(k): v.get("signalLost") for k, v in s["inputStats"].items()},
                       "active": s["active"], "recording": s["recording"]}
                self.samples.append(rec)
                self.log.write("sample", **{k: v for k, v in rec.items() if k != "positions"},
                               clipPos={t: v[0] for t, v in rec["positions"].items() if t in self.titles})   # clip-stall diagnosis
            except Exception as e:
                self.log.write("error", where="sample", msg=str(e)[:200])
            self.stop_sampling.wait(self.args.interval)

    # -- preflight
    def preflight(self):
        app = self.args.app
        info = os.path.join(app, "Contents", "Info.plist")
        if not os.path.exists(info):
            raise SetupError(f"HongMix app not found: {app}")
        pl = plistlib.load(open(info, "rb"))
        self.results["appVersion"] = f"{pl.get('CFBundleShortVersionString')} ({pl.get('CFBundleVersion')})"
        for tool in (FFMPEG, FFPROBE):
            if not os.path.exists(tool):
                raise SetupError(f"missing dependency: {tool}")
        if not os.path.exists(SLT):
            self.results["skipped"].append("SRT source / stream receiver: srt-live-transmit not installed (brew install srt)")
        free = shutil.disk_usage(self.dir).free / 1e9
        if free < 20:
            raise SetupError(f"only {free:.0f} GB free; need 20 GB for recordings")
        self.results["diskFreeGB"] = round(free)
        self.log.write("check", app=app, version=self.results["appVersion"], diskFreeGB=round(free))

    # -- setup
    def setup(self):
        self.look_before = read_hardware_look()
        quit_app(self.log)
        if os.path.exists(SESSION):
            shutil.copy2(SESSION, self.backup)
            self.log.write("note", msg="user session backed up", to=self.backup)
        write_test_project(self.rec_dir)
        set_hardware_look(True)
        set_silent(True)
        launch_app(self.args.app, self.log)
        self.pid = app_pid(self.args.app)
        st = state()
        if st["format"] != "1080p 50":
            raise SetupError(f"test project did not open (format {st['format']})")
        if st["inputs"]:
            raise SetupError("test project is not empty: another project opened")
        self.log.write("check", msg="test project open", format=st["format"], pid=self.pid)
        self.add_inputs()

    def add_inputs(self):
        media = ensure_media(os.path.join(ROOT, "build", "stress", "media"), self.log)
        self.media = media
        for name in ["04_h264_1080p50_bars.mp4", "01_h264_1080p2997_stereo48k.mp4", "02_h264_720p5994.mp4",
                     "05_hevc_2160p30.mp4", "08_prores4444_alpha_lowerthird.mov", "20_tone_1k_48k_stereo.wav"]:
            if not self.act("AddInput", value=f"Video|{media[name]}"):
                raise SetupError(f"AddInput failed for {name}")
            self.titles[name] = name
        self.act("AddInput", value=f"Image|{media['31_png_alpha_corner_logo.png']}")
        time.sleep(3)
        for name in self.titles:
            # explicit: loop, keep playing off air (Auto Pause off), play
            self.act("LoopOn", input=name)
            self.act("AutoPauseOff", input=name)
            self.act("Play", input=name)
        # SRT listener input + ffmpeg caller (source loss / recovery)
        self.srt_title = f"srt://:{SRT_PORT}?mode=listener&latency=200000"
        self.act("AddInput", value=f"Stream|{self.srt_title}")
        time.sleep(1)
        self.start_srt()
        # NDI: HongMix's own NDI output as the source, received by an NDI input
        host = subprocess.run(["scutil", "--get", "ComputerName"], capture_output=True, text=True).stdout.strip()
        # Output 2 = Preview, 3 = MultiView, 4 = the 720p clip: the NDI outputs carry different pictures
        self.act("SetOutput2", value="Preview")
        self.act("SetOutput3", value="MultiView")
        self.act("SetOutput4", value="Input", input="02_h264_720p5994.mp4")
        self.ndi_ok = self.act("StartExternal")
        names = [f"{NDI_NAME} {k}" for k in range(1, NDI_COUNT + 1)]
        if self.args.obs_like:
            names += self.start_obs_like()
        external = []
        found = ndi_find(names, others=external) if self.ndi_ok else {}
        self.log.write("check", msg="NDI sources found", found=list(found.values()), external=external)
        for w in names:
            if w in found:
                self.act("AddInput", value=f"NDI|{found[w]}")
        # NDI sources from other senders on the network (up to --ndi-external)
        for full in external[: self.args.ndi_external]:
            self.act("AddInput", value=f"NDI|{full}")
        self.results["tests"]["externalNdiInputs"] = min(len(external), self.args.ndi_external)
        self.ndi_ok = bool(found)
        self.add_everything_else()
        time.sleep(8)
        st = state()
        missing = [n for n in self.titles if not find_input(st, n)]
        if missing:
            raise SetupError(f"inputs not in the project: {missing}")
        not_looping = [n for n in self.titles if not find_input(st, n).get("loop")]
        self.log.write("check", msg="inputs added", count=len(st["inputs"]), notLooping=not_looping)
        if not_looping:
            raise SetupError(f"LoopOn did not take: {not_looping}")
        self.act("CutDirect", input="04_h264_1080p50_bars.mp4")
        self.act("PreviewInput", input="01_h264_1080p2997_stereo48k.mp4")
        # silent on the operator's Mac: Program audio off the monitor / headphone output (not saved in any
        # project or setting; the next launch starts at full level again)
        self.act("SetHeadphonesVolume", value="0")

    def start_obs_like(self):
        """2.9.5: two local senders shaped like OBS's NDI output (UYVY/UYVA 1080p60 + audio; optional flapping and
        format changes), instead of devices on the LAN. Returns their NDI source names."""
        exe = os.path.join(ROOT, "build", "ndi_obs_sender")
        if not os.path.exists(exe):
            subprocess.run(["bash", os.path.join(ROOT, "tests", "ndi_obs_sender", "build.sh")], check=True,
                           stdout=subprocess.DEVNULL)
        modes = [m for m in self.args.obs_like.split(",") if m and m != "plain"]
        cmd = [exe, "--seed", str(self.seed)] + [f"--{m}" for m in modes if m in ("alpha", "flap", "change")]
        self.helper(cmd, "obs-like-sender")
        self.log.write("note", msg="OBS-like NDI sender started", modes=modes or ["uyvy"])
        time.sleep(2)
        return ["HongMix OBS-like PGM", "HongMix OBS-like Preview"]

    def helper(self, cmd, name, **kw):
        p = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=open(os.path.join(self.dir, name + ".log"), "a"), **kw)
        self.helpers.append(p)
        return p

    def add_everything_else(self):
        """Browser input, MultiLayout, Video Cue, STREAM to a local receiver, a Video Call with a test guest."""
        media_dir = os.path.dirname(self.media["04_h264_1080p50_bars.mp4"])
        webm = os.path.join(media_dir, "09_vp9_1080p30_opus.webm")
        with open(os.path.join(media_dir, "stress-page.html"), "w") as f:
            f.write("<html><body style='margin:0;background:#123'><video src='09_vp9_1080p30_opus.webm' autoplay loop muted "
                    "style='width:70vw'></video><div style='position:absolute;top:10%;right:5%;width:200px;height:200px;"
                    "background:#e44;animation:s 2s linear infinite'></div><style>@keyframes s{to{transform:rotate(360deg)}}"
                    "</style></body></html>")
        self.helper([sys.executable, "-m", "http.server", str(WEB_PORT), "--bind", "127.0.0.1"], "web", cwd=media_dir)
        time.sleep(1)
        self.browser_url = f"http://127.0.0.1:{WEB_PORT}/stress-page.html"
        self.results["tests"]["browserInput"] = self.act("AddInput", value=f"Browser|{self.browser_url}") and os.path.exists(webm)
        # MultiLayout with four clips, Video Cue with three cues
        self.ml_ok = self.act("AddInput", value="MultiLayout|Stress ML")
        if self.ml_ok:
            for box, clip in enumerate(["04_h264_1080p50_bars.mp4", "01_h264_1080p2997_stereo48k.mp4",
                                        "02_h264_720p5994.mp4", "05_hevc_2160p30.mp4"], start=1):
                self.act("MultiLayoutBoxInput", input="Stress ML", value=f"{box},{clip}")
        self.cue_ok = self.act("AddInput", value="VideoCue|")
        if self.cue_ok:
            for clip in ["02_h264_720p5994.mp4", "04_h264_1080p50_bars.mp4", "31_png_alpha_corner_logo.png"]:
                self.act("VideoCueAdd", value=self.media[clip])
        # STREAM: SRT caller into a local listener that decodes and throws away
        for k in (0, 1):
            # an SRT listener that receives the stream and throws it away
            self.helper([SLT, "-q", f"srt://:{SRT_OUT_PORT + k}?mode=listener&latency=200", "file://con"],
                        f"stream-receiver-{k + 1}")
        time.sleep(1)
        self.results["tests"]["streamStarted"] = self.act("StartStreaming")
        # Video Call: one guest input, the call, and a muted fake-camera guest in headless Chrome
        self.call_ok = False
        chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
        if self.act("AddInput", value="VideoCall|1") and self.act("GuestCallStart") and os.path.exists(chrome):
            url = (f"https://vdo.ninja/?room={CALL_ROOM}&password={CALL_PASSWORD}&queue&hands&label=StressGuest"
                   "&autostart&webcam&audiodevice=0")
            self.helper([chrome, "--headless=new", f"--user-data-dir={os.path.join(self.dir, 'chrome-guest')}",
                         "--use-fake-device-for-media-stream", "--use-fake-ui-for-media-stream", "--mute-audio", url], "guest")
            for _ in range(40):
                time.sleep(1.5)
                _, xml = api()
                if 'name="StressGuest"' in xml:
                    self.act("GuestCallAdmit", value="StressGuest"); time.sleep(3)
                    self.call_ok = self.act("GuestCallAssign", value="StressGuest,1")
                    break
        self.results["tests"]["videoCallGuestOnInput"] = self.call_ok
        if not self.call_ok:
            self.results["skipped"].append("Video Call: the test guest did not arrive (internet / vdo.ninja / Chrome)")

    def start_srt(self):
        """A 1080p29.97 test source: ffmpeg → MPEG-TS on stdout → srt-live-transmit → HongMix's SRT listener."""
        if not os.path.exists(SLT):
            return
        err = open(os.path.join(self.dir, "srt-source.log"), "a")
        # a ready clip sent at real time without re-encoding: a live encode on the loaded test Mac made the
        # source itself stall (28 audio underflows/min with the encode, 0 without — scripts/stress/audio_probe.py)
        clip = self.media["01_h264_1080p2997_stereo48k.mp4"]
        enc = subprocess.Popen([FFMPEG, "-v", "error", "-stream_loop", "-1", "-re", "-i", clip, "-c", "copy", "-f", "mpegts", "-"],
                               stdout=subprocess.PIPE, stderr=err)
        snd = subprocess.Popen([SLT, "-q", "file://con", f"srt://127.0.0.1:{SRT_PORT}?mode=caller&latency=200"],
                               stdin=enc.stdout, stdout=subprocess.DEVNULL, stderr=err)
        enc.stdout.close()
        self.srt_proc = (enc, snd)

    def stop_srt(self):
        for p in (self.srt_proc or ()):
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(5)
                except subprocess.TimeoutExpired:
                    p.kill()
        self.srt_proc = None

    # -- actions
    def do(self, action, rng):
        clips = ["04_h264_1080p50_bars.mp4", "01_h264_1080p2997_stereo48k.mp4", "02_h264_720p5994.mp4", "05_hevc_2160p30.mp4"]
        if action == "cut":
            self.act("PreviewInput", input=rng.choice(clips)); self.act("Cut")
        elif action == "fade":
            self.act("PreviewInput", input=rng.choice(clips)); self.act("Fade", duration=str(rng.choice([500, 1000, 2000])))
        elif action == "overlay":
            self.act("OverlayInput1In", input="08_prores4444_alpha_lowerthird.mov"); time.sleep(3); self.act("OverlayInput1Out")
        elif action == "logo":
            self.act("OverlayInput2In", input="31_png_alpha_corner_logo.png"); time.sleep(4); self.act("OverlayInput2Out")
        elif action == "window":
            w = rng.choice(["replay", "scopes", "audiomixer", "talentcue", "videocue", "multiview", "rundown",
                            "toolviewer", "videocall", "multilayouts"])
            title = {"replay": "Replay", "scopes": "Scopes", "audiomixer": "Audio Mixer", "talentcue": "Talent Cue",
                     "videocue": "Video Cue", "multiview": "MultiView", "rundown": "Rundown", "toolviewer": "ToolViewer",
                     "videocall": "Video Call", "multilayouts": "MultiLayouts"}[w]
            self.act("OpenWindow", value=w); time.sleep(rng.uniform(2, 6)); self.act("CloseWindow", value=title, expect="any")
        elif action == "mlscene" and self.ml_ok:
            self.act("MultiLayoutScene", input="Stress ML", value=str(rng.randint(1, 4)))
            if rng.random() < 0.3:
                self.act("PreviewInput", input="Stress ML"); self.act("Fade", duration="1000")
        elif action == "cue" and self.cue_ok:
            self.act("VideoCueGo")
        elif action == "guestlive" and self.call_ok:
            self.act("GuestCallLive", value="StressGuest"); time.sleep(4); self.act("GuestCallOffAir", value="StressGuest")
        elif action == "fullscreen":
            self.act("FullscreenOn"); time.sleep(3); self.act("FullscreenOff")

    def record_cycle(self, seconds):
        self.act("StartRecording")
        time.sleep(seconds)
        self.act("StopRecording")

    def source_loss(self):
        self.log.write("phase", name="srt-loss")
        self.stop_srt(); time.sleep(8)
        self.start_srt(); time.sleep(10)
        if self.ndi_ok:
            self.log.write("phase", name="ndi-loss")
            self.act("StopExternal"); time.sleep(6); self.act("StartExternal"); time.sleep(8)

    def stop_outputs(self):
        """2.9.5: before the TEST HongMix quits (mid-run restart and cleanup), stop every output and wait until
        none runs. A quit while one still runs shows HongMix's "송출/녹화가 진행 중입니다" alert on the operator's
        screen. Never used on the operator's own HongMix (setup), where that alert protects a live show."""
        for fn in ("StopRecording", "StopExternal", "StopStreaming", "StopMultiCorder", "GuestCallStop"):
            try:
                api(fn)
            except Exception:
                pass
        live = []
        for _ in range(30):
            try:
                live = [k for k, o in state()["outputs"].items() if o.get("state") in (1, 2, 3)]
            except Exception:
                live = []
            if not live:
                break
            time.sleep(0.5)
        if live:
            self.log.write("note", msg="outputs still running before quit", outputs=live)

    def restart_app(self, look):
        self.log.write("phase", name="restart", hardwareLook=look)
        self.stop_srt()
        self.stop_outputs()
        quit_app(self.log)
        set_hardware_look(look)
        self.restarts.append(self.log.t())
        launch_app(self.args.app, self.log)
        self.pid = app_pid(self.args.app)
        for name in self.titles:
            self.act("Play", input=name)
        self.start_srt()
        if self.ndi_ok:
            self.act("StartExternal")
        self.act("StartStreaming")
        if self.call_ok:
            self.act("GuestCallStart"); time.sleep(12)
            self.act("GuestCallAdmit", value="StressGuest"); self.act("GuestCallAssign", value="StressGuest,1")
        time.sleep(6)

    # -- profiles
    def run_actions(self, seconds, every, actions, rng, extra=None):
        plan = sl.schedule(self.seed + len(self.samples), seconds, every, actions)
        start = time.time()
        for t, a in plan:
            while time.time() - start < t:
                time.sleep(0.2)
            if extra:
                extra(time.time() - start)
            self.do(a, rng)

    def profile_quick(self):
        m = self.args.minutes or 15
        scale = m / 15
        rng = random.Random(self.seed)
        phases = {}
        acts = ["cut", "fade", "fade", "overlay", "logo", "window", "cut", "fullscreen", "mlscene", "cue", "guestlive", "window"]
        t = self.log.t(); self.log.write("phase", name="baseline"); time.sleep(60 * scale); phases["baseline"] = (t, self.log.t())
        t = self.log.t(); self.log.write("phase", name="production")
        rec_done = {"n": 0}
        def extra(elapsed):
            # two record start/stop cycles and a source loss during production
            if rec_done["n"] == 0 and elapsed > 60 * scale:
                rec_done["n"] = 1; self.record_cycle(90 * scale)
            elif rec_done["n"] == 1 and elapsed > 300 * scale:
                rec_done["n"] = 2; self.source_loss()
            elif rec_done["n"] == 2 and elapsed > 360 * scale:
                rec_done["n"] = 3; self.record_cycle(120 * scale)
        self.run_actions(540 * scale, (4, 10), acts, rng, extra)
        phases["production"] = (t, self.log.t())
        self.restart_app(look=False)
        t = self.log.t() + 10; self.log.write("phase", name="look-off")
        self.run_actions(150 * scale, (4, 10), acts, rng)
        phases["look-off"] = (t, self.log.t())
        self.restart_app(look=True)
        t = self.log.t() + min(10, 20 * scale); self.log.write("phase", name="recovery"); time.sleep(60 * scale)
        phases["recovery"] = (t, self.log.t())
        return phases

    def profile_stress(self):
        rng = random.Random(self.seed)
        phases, step, added = {}, 0, []
        budget = 20.0  # ms per frame at 50p
        t = self.log.t(); time.sleep(60); phases["baseline"] = (t, self.log.t())
        src = self.media["04_h264_1080p50_bars.mp4"]
        capacity = None
        while step < self.args.max_steps:
            step += 1
            for k in range(2):
                name = f"stress_{step}_{k}.mp4"
                dst = os.path.join(self.dir, name)
                shutil.copy2(src, dst)
                self.act("AddInput", value=f"Video|{dst}"); time.sleep(0.5)
                self.act("LoopOn", input=name); self.act("Play", input=name)
                added.append(name)
            self.act("OverlayInput3In", input=added[-1])
            t = self.log.t(); self.log.write("phase", name=f"step{step}", inputs=len(added))
            self.run_actions(50, (3, 6), ["cut", "fade", "window"], rng)
            phases[f"step{step}"] = (t, self.log.t())
            ph = sl.summarize(self.samples, {"x": phases[f"step{step}"]})["x"]
            if (ph.get("droppedDelta") or 0) > 0 or (ph.get("renderAvgMsPeak") or 0) > budget * 0.8:
                capacity = {"step": step, "extraInputs": len(added), "reason": ph}
                break
        self.results["capacity"] = capacity or {"step": step, "extraInputs": len(added), "reason": "max steps reached without breaking"}
        self.act("OverlayInput3Out")
        for name in added:
            self.act("RemoveInput", input=name)
        t = self.log.t() + 10; self.log.write("phase", name="recovery"); time.sleep(90); phases["recovery"] = (t, self.log.t())
        return phases

    def profile_soak(self):
        hours = (self.args.minutes or 480) / 60
        rng = random.Random(self.seed)
        phases = {}
        t = self.log.t(); time.sleep(60); phases["baseline"] = (t, self.log.t())
        end = time.time() + hours * 3600 - 120
        blk = 0
        while time.time() < end:
            blk += 1
            t = self.log.t(); self.log.write("phase", name=f"hour-block{blk}")
            self.record_cycle(300)
            self.run_actions(min(1500, end - time.time()), (8, 20), ["cut", "fade", "overlay", "logo", "window", "fade"], rng)
            if blk % 2 == 0:
                self.source_loss()
            phases[f"block{blk}"] = (t, self.log.t())
        t = self.log.t(); time.sleep(60); phases["recovery"] = (t, self.log.t())
        return phases

    # -- checks after the run
    def in_restart(self, t0, t1):
        """Does [t0, t1] overlap a restart window (5 s before the quit … 30 s after the restart began)?"""
        return any(t1 >= r - 5 and t0 <= r + 30 for r in self.restarts)

    def split_delta(self, key):
        """Growth of one 2.9.6 audio underflow count ("starved" / "silent") over the run, restarts left out."""
        if len(self.samples) < 2:
            return None
        return sum(max(0, y["audioSplit"][key] - x["audioSplit"][key]) for x, y in zip(self.samples, self.samples[1:])
                   if not self.in_restart(x["t"], y["t"]))

    def check_clips(self):
        moving, total = 0, 0
        by_title = {}
        for s in self.samples:
            for title, (pos, dur, _) in s.get("positions", {}).items():
                if title in self.titles and not title.endswith(".png"):
                    by_title.setdefault(title, []).append((s["t"], pos, dur))
        stuck, stuck_windows = [], []
        for title, seq in by_title.items():
            total += 1
            # every 30 s window must show progress (a looping clip never stops)
            # within every 30 s window at least one pair of consecutive samples must show progress
            ok, win_start, moved = True, None, False
            for (t0, p0, d0), (t1, p1, d1) in zip(seq, seq[1:]):
                if win_start is None:
                    win_start, moved = t0, False
                if t1 - t0 < 10 and sl.clip_advanced(p0, p1, d1):
                    moved = True
                if t1 - win_start >= 30:
                    if not moved and not self.in_restart(win_start, t1):
                        ok = False; stuck_windows.append((title, round(win_start), round(t1)))
                    win_start = None
            moving += ok
            if not ok:
                stuck.append(title)
        pct = round(100 * moving / total, 1) if total else None
        self.results["tests"]["clipsKeepPlaying"] = {"pct": pct, "stuck": stuck, "stuckWindows": stuck_windows[:8]}
        return pct

    def check_recordings(self):
        files = sorted(os.path.join(self.rec_dir, f) for f in os.listdir(self.rec_dir) if not f.startswith(".") and not f.endswith(".markers.json"))   # Clip Studio sidecar, not a recording
        res, errors = [], 0
        for f in files:
            pr = subprocess.run([FFPROBE, "-v", "error", "-show_entries", "stream=codec_type,codec_name,width,height,r_frame_rate:format=duration",
                                 "-of", "json", f], capture_output=True, text=True)
            info = json.loads(pr.stdout or "{}")
            dec = subprocess.run([FFMPEG, "-v", "error", "-i", f, "-f", "null", "-"], capture_output=True, text=True)
            n = len([l for l in dec.stderr.splitlines() if l.strip()])
            errors += n + (1 if pr.returncode else 0)
            res.append({"file": os.path.basename(f), "duration": float(info.get("format", {}).get("duration", 0) or 0),
                        "streams": info.get("streams", []), "decodeErrors": n})
        self.results["tests"]["recordings"] = res
        if not files:
            return None
        return errors

    def finish(self, phases):
        self.stop_sampling.set()
        time.sleep(self.args.interval + 1)
        summary = sl.summarize(self.samples, phases)
        self.results["phases"] = summary
        self.results["phaseTimes"] = phases
        work = [p for p in phases if p != "baseline"]
        dd = [summary[p].get("droppedDelta") for p in phases if summary[p].get("samples")]
        rss = [x["rssMB"] for x in self.samples if x.get("rssMB")]
        au = [x["audioUnder"] for x in self.samples]
        measured = {
            "droppedDelta": sum(d for d in dd if d is not None) if dd else None,
            "renderAvgMsPeak": max((summary[p].get("renderAvgMsPeak") or 0) for p in phases) if phases else None,
            "renderMaxMsPeak": max((summary[p].get("renderMaxMsPeak") or 0) for p in phases) if phases else None,
            "uiStallMsPeak": max((summary[p].get("uiStallMsPeak") or 0) for p in phases) if phases else None,
            "cpuAvg": round(sum(x["cpu"] for x in self.samples if x.get("cpu")) / max(1, len([x for x in self.samples if x.get("cpu")])), 1),
            "rssGrowthMB": round(rss[-1] - rss[0], 1) if len(rss) > 1 else None,
            "audioUnderflowDelta": sum(max(0, y["audioUnder"] - x["audioUnder"]) for x, y in zip(self.samples, self.samples[1:])
                                       if not self.in_restart(x["t"], y["t"])) if len(au) > 1 else None,
            # 2.9.6: the verdict counts only what HongMix starved; source-silent underflows are reported beside it
            "audioRingStarvedDelta": self.split_delta("starved"),
            "audioSourceSilentDelta": self.split_delta("silent"),
            "audioUnderflowSplit": all(x["audioSplit"]["split"] for x in self.samples) if self.samples else None,
            "outputReconnects": max((x["reconnects"] for x in self.samples), default=None),
            "clipsAdvancingPct": self.check_clips(),
            "recordingDecodeErrors": self.check_recordings(),
        }
        if self.args.profile == "stress":
            # in a capacity test the load is supposed to break things: judge the baseline and the recovery
            rec = summary.get("recovery", {})
            measured.update({"droppedDelta": rec.get("droppedDelta"), "renderAvgMsPeak": rec.get("renderAvgMsPeak"),
                             "renderMaxMsPeak": rec.get("renderMaxMsPeak"), "uiStallMsPeak": rec.get("uiStallMsPeak")})
        self.results["measured"] = measured
        # which inputs the audio underflows came from (input number → count over the run)
        if self.samples:
            first, last = self.samples[0].get("underByInput", {}), self.samples[-1].get("underByInput", {})
            self.results["tests"]["audioUnderflowsByInput"] = {k: v - first.get(k, 0) for k, v in last.items() if v - first.get(k, 0) > 0}
            # 2.9.6 (246): summed sample to sample with restarts left out, like audioRingStarvedDelta (first vs last
            # sample lost everything before the last restart, so the rest looked like output underflows)
            by = {}
            for x, y in zip(self.samples, self.samples[1:]):
                if self.in_restart(x["t"], y["t"]):
                    continue
                xs = x.get("starvedByInput") or {}
                for k, v in (y.get("starvedByInput") or {}).items():
                    d = (v or 0) - (xs.get(k) or 0)
                    if d > 0:
                        by[k] = by.get(k, 0) + d
            self.results["tests"]["audioRingStarvedByInput"] = by
            sk = {}
            for x, y in zip(self.samples, self.samples[1:]):
                if self.in_restart(x["t"], y["t"]):
                    continue
                xs = x.get("skipsByInput") or {}
                for k, v in (y.get("skipsByInput") or {}).items():
                    d = (v or 0) - (xs.get(k) or 0)
                    if d > 0:
                        sk[k] = sk.get(k, 0) + d
            self.results["tests"]["audioSkipsByInput"] = sk
            self.results["tests"]["audioSkipMaxMs"] = max((x.get("skipMaxMs") or 0 for x in self.samples), default=0)
            jx = [v for x in self.samples for v in x.get("jitterExtraMs", {}).values() if v]
            self.results["tests"]["audioJitterExtraMsMax"] = max(jx) if jx else 0
            ng = [v for x in self.samples for v in x.get("ndiAudioGapMs", {}).values() if v]
            self.results["tests"]["ndiAudioGapMsMax"] = max(ng) if ng else None
        bufs = [v for x in self.samples for v in x["audioBufMs"].values() if v is not None]
        srt = [v for x in self.samples for v in x["srtBufMs"].values() if v is not None]
        self.results["buffers"] = {"audioBufferMs": [min(bufs), max(bufs)] if bufs else None,
                                   "srtBufferMs": [min(srt), max(srt)] if srt else None}
        lost = [x for x in self.samples if any(v for v in x["signalLost"].values())]
        self.results["tests"]["sourceLossSeen"] = len(lost) > 0
        try:
            end = state()
            outs = end["outputs"]
            ndis = [i for i in end["inputs"] if i.get("type") == "NDI"]
            live = [i["title"] for i in ndis if (end["inputStats"].get(i["number"], {}).get("measuredFps") or 0) > 1]
            self.results["tests"]["ndiInputsReceiving"] = f"{len(live)} of {len(ndis)}"
            if ndis and not live:
                self.results["skipped"].append("NDI inputs: no frames from the NDI loopback (NDI runtime / discovery)")
        except Exception:
            outs = {}
        self.results["tests"]["outputsAtEnd"] = {k: {"state": v.get("state"), "reconnects": v.get("reconnects"),
                                                      "message": v.get("message")} for k, v in outs.items()}
        if not self.ndi_ok:
            self.results["skipped"].append("NDI source loss: NDI output/input could not be set up")
        self.results["skipped"] += ["DeckLink / SDI: no hardware test set up"]
        self.results["notTested"] += ["A/V sync: no measurement set up (needs a flash/beep test signal and analysis)",
                                      "External picture check (monitor / capture of the outputs): not set up"]
        self.results["tests"]["mainHangs"] = HANG_WATCH.summary() if HANG_WATCH else None
        self.results["failures"] = sl.evaluate(self.criteria, measured)
        self.results["passed"] = not self.results["failures"]

    def cleanup(self, keep_files):
        self.stop_srt()
        self.stop_outputs()
        for p in self.helpers:
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(5)
                except subprocess.TimeoutExpired:
                    p.kill()
        quit_app(self.log)
        set_silent(False)
        if os.path.exists(self.backup):
            shutil.copy2(self.backup, SESSION)
            self.log.write("note", msg="user session restored")
        if self.look_before is not None:
            set_hardware_look(self.look_before)
        for f in os.listdir(self.dir):
            if f.startswith("stress_") and f.endswith(".mp4"):
                os.remove(os.path.join(self.dir, f))
        if not keep_files and os.path.isdir(self.rec_dir):
            shutil.rmtree(self.rec_dir)
        subprocess.run(["open", *OPEN_BG, "-n", self.args.app])

    def report(self):
        r = self.results
        with open(os.path.join(self.dir, "summary.json"), "w") as f:
            json.dump(r, f, indent=2)
        lines = [f"# HongMix {r['profile']} test", "", f"- Result: **{'PASSED' if r.get('passed') else 'FAILED'}**",
                 f"- App: {r.get('appVersion')}  ·  seed {r['seed']}  ·  run folder `{self.dir}`", ""]
        if r.get("failures"):
            lines += ["## Failed criteria", ""] + [f"- {x}" for x in r["failures"]] + [""]
        lines += ["## Measured", "", "| measurement | value |", "|---|---|"]
        lines += [f"| {k} | {v} |" for k, v in r.get("measured", {}).items()]
        lines += ["", "## Phases", "", "| phase | samples | render avg ms | peak avg | peak max | drops Δ | UI stall peak | CPU avg | RSS MB start→end |",
                  "|---|---|---|---|---|---|---|---|---|"]
        for p, s in r.get("phases", {}).items():
            lines.append(f"| {p} | {s.get('samples')} | {s.get('renderAvgMs')} | {s.get('renderAvgMsPeak')} | {s.get('renderMaxMsPeak')} | "
                         f"{s.get('droppedDelta')} | {s.get('uiStallMsPeak')} | {s.get('cpuAvg')} | {s.get('rssMBStart')}→{s.get('rssMBEnd')} |")
        if "capacity" in r:
            lines += ["", f"## Capacity\n\n{json.dumps(r['capacity'])}"]
        lines += ["", "## Recordings", ""]
        for x in r["tests"].get("recordings", []):
            lines.append(f"- {x['file']}: {x['duration']:.1f} s, decode errors {x['decodeErrors']}, streams "
                         + ", ".join(f"{s.get('codec_type')}:{s.get('codec_name')}" for s in x["streams"]))
        lines += ["", f"Clips keep playing: {r['tests'].get('clipsKeepPlaying')}", f"Source loss seen (signalLost): {r['tests'].get('sourceLossSeen')}",
                  f"Audio underflows by input (all): {r['tests'].get('audioUnderflowsByInput')}",
                  f"Audio ring starved by input (HongMix side, the verdict): {r['tests'].get('audioRingStarvedByInput')}"
                  f"  ·  adaptive buffer max +{r['tests'].get('audioJitterExtraMsMax')} ms"
                  f"  ·  NDI audio arrival gap max {r['tests'].get('ndiAudioGapMsMax')} ms",
                  f"Audio skips / re-align gaps by input (heard, no underflow): {r['tests'].get('audioSkipsByInput')}"
                  f"  ·  longest skip {r['tests'].get('audioSkipMaxMs')} ms",
                  f"Buffers: {r.get('buffers')}",
                  f"Main-thread hangs (API timeouts → /api/ping-bg, `sample` files in the run folder): {r['tests'].get('mainHangs')}",
                  "", "## NOT TESTED", ""] + [f"- {x}" for x in r["notTested"]]
        lines += ["", "## SKIPPED", ""] + [f"- {x}" for x in r["skipped"]]
        with open(os.path.join(self.dir, "report.md"), "w") as f:
            f.write("\n".join(lines) + "\n")
        print("\n".join(lines))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--profile", choices=["quick", "stress", "soak"], default="quick")
    ap.add_argument("--seed", type=int)
    ap.add_argument("--minutes", type=float, help="override the profile length (quick 15, soak 480)")
    ap.add_argument("--criteria", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "criteria.json"))
    ap.add_argument("--app", default=os.path.join(ROOT, "build", "cli", "HongMix.app"))
    ap.add_argument("--interval", type=float, default=2.0, help="seconds between samples")
    ap.add_argument("--max-steps", type=int, default=15, help="stress: load steps before giving up")
    ap.add_argument("--keep", action="store_true", help="keep recordings even when the run passes")
    ap.add_argument("--ndi-external", type=int, default=0,
                    help="also receive up to N NDI sources from other senders on the LAN (default 0: no outside devices)")
    ap.add_argument("--obs-like", nargs="?", const="plain", default=None, metavar="MODES",
                    help="start the local OBS-like NDI sender (tests/ndi_obs_sender) and add its PGM + Preview; "
                         "MODES: comma list of alpha, flap, change (e.g. --obs-like flap,change); no value = UYVY 1080p60")
    args = ap.parse_args()
    run = Runner(args)
    print(f"run folder: {run.dir}  seed: {run.seed}", flush=True)
    code = 2
    try:
        run.preflight()
        run.setup()
        threading.Thread(target=run.sampler, daemon=True).start()
        phases = getattr(run, f"profile_{args.profile}")()
        run.finish(phases)
        code = 0 if run.results["passed"] else 1
    except (SetupError, sl.StateError) as e:
        run.log.write("error", where="setup", msg=str(e))
        run.results["failures"] = [f"could not run: {e}"]
        run.results["passed"] = False
    except KeyboardInterrupt:
        run.log.write("error", where="run", msg="interrupted")
        run.results["failures"] = ["interrupted"]
        run.results["passed"] = False
        code = 1
    finally:
        run.stop_sampling.set()
        run.cleanup(keep_files=args.keep or code != 0)
        run.report()
    sys.exit(code)


if __name__ == "__main__":
    main()
