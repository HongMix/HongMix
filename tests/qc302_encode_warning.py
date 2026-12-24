#!/usr/bin/env python3
"""3.0.2: the question before starting more than this Mac can encode. Hidden QC copy, fake home, clips only, 1080p59.94.
Every button is really pressed; what counts is what runs and what codec is in the files. The limit is moved with
TestEncodeLoad, so this needs no overload. HONGMIX_APP picks the app.
  qc302_encode_warning.py <out-dir> <clip1,clip2> [lang=ko,en] [size=1280x780,1600x1000]"""
import glob, json, os, re, shutil, signal, subprocess, sys, time
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))       # quits its own app on the way out
sys.path.insert(0, os.environ.get("REGRESS", os.path.dirname(os.path.abspath(__file__))))
OUT, CLIPS = sys.argv[1], sys.argv[2].split(","); K = dict(x.split("=") for x in sys.argv[3:]); sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
os.makedirs(OUT, exist_ok=True)
D = os.path.join(tlib.T, "encode-warning"); FF = "/opt/homebrew/opt/ffmpeg-full/bin/ffprobe"
WORD = {"ko": ("취소", "그래도 켜기", "HEVC로 켜기", "녹화 시작"), "en": ("Cancel", "Start Anyway", "Use HEVC", "Record")}
fails = 0


def check(ok, what, detail=""):
    global fails
    fails += not ok
    print("PASS" if ok else "FAIL", tag, what, "" if ok else detail, flush=True)


def load():
    time.sleep(0.25)
    m = re.search(r"<encodeLoad ([^>]*)/>", tlib.state()); return dict(re.findall(r'(\w+)="([^"]*)"', m.group(1))) if m else {}
def running(): return re.findall(r'<output number="\d+" name="([^"]*)"[^>]*running="(?:True|true)"', tlib.state())
def press(label, win="HongMix", n=1): return str(api("TestPressButton", value=f"{win}|{label}|{n}")[1])
def frame(label, win="HongMix", n=1):
    m = re.search(r"frame ([-\d.]+),([-\d.]+),([-\d.]+),([-\d.]+)", str(api("TestPressButton", value=f"{win}|{label}|{n}|frame")[1]))
    return tuple(map(float, m.groups())) if m else None
def codec(folder):
    time.sleep(2); f = sorted(glob.glob(os.path.join(folder, "*.*")), key=os.path.getmtime)
    return subprocess.run([FF, "-v", "error", "-select_streams", "v", "-show_entries", "stream=codec_name", "-of", "csv=p=0", f[-1]], capture_output=True, text=True).stdout.strip(" ,\n") if f else "no file"
def lost(): return sum(int(x) for x in re.findall(r'<outputLoss kind="(?:recording|multiCorder|stream)"[^>]*total="(\d+)"', tlib.state()))
def colored(f):
    d = subprocess.run([FF.replace("ffprobe", "ffmpeg"), "-v", "error", "-i", f, "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], capture_output=True).stdout if os.path.exists(f) else b""
    px = list(zip(d[0::3], d[1::3], d[2::3])); return sum(r > 225 and 110 < g < 190 and b < 90 for r, g, b in px), sum(r > 180 and g < 90 and b < 90 for r, g, b in px)      # orange, red
def scale(p): api("TestEncodeLoad", value=str(p))


for lang in K.get("lang", "ko,en").split(","):
    CANCEL, ANYWAY, HEVC, REPLAYREC = WORD[lang]; NEWITEM = {"ko": "파일/새 프로젝트…", "en": "File/New Project…"}[lang]
    for size in K.get("size", "1280x780,1600x1000").split(","):
        tag = f"{lang} {size}"; w, h = map(int, size.split("x"))
        shutil.rmtree(D, ignore_errors=True); os.makedirs(D + "/MC")
        for k, t, v in (("appLanguage", "string", lang), ("AppleLanguages", "array", lang)): subprocess.run(["defaults", "write", tlib.BUNDLE, k, "-" + t, v])
        q.project(D, CLIPS, 2, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5)
        f = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(f))
        p.update(formatID="1080p5994", outputs=p["outputs"][:1], multiCorder={"folder": D + "/MC", "videoCodec": "h264", "container": "mov", "videoKbps": 8000})
        for i in p["inputs"][:2]: i["multiCorder"] = True
        json.dump(p, open(f, "w"))
        if tlib.pid(): tlib.quit_app(); time.sleep(2)
        assert tlib.launch(), "launch failed"
        try:
            time.sleep(3); api("MainWindowSize", value=f"{w},{h}"); time.sleep(1)
            if load().get("settings") in (None, "unknown"): check(False, "no estimate on this Mac", str(load())); continue
            PGM = D + "/REC-PGM"

            press("REC"); check(load()["asking"] == "" and running() == ["REC-PGM"], "below the limit: starts without a question", str(load())); api("StopRecording"); time.sleep(2)

            scale(1000); r = press("REC"); a = load()
            check(a["asking"] == "record" and not running(), "over the limit: asks, nothing starts", r + str(a))
            check(a["hevc"] == "false" and frame(HEVC) is None, "HEVC would not help: no such button", str(a))
            tlib.app_shot(os.path.join(OUT, f"rec-{lang}-{size}.png"))
            c, any_, cut = frame(CANCEL), frame(ANYWAY), frame("CUT")
            check(bool(c and any_ and cut) and c[0] >= 0 and any_[0] + any_[2] <= w and c[1] - 115 > cut[1] + cut[3] and any_[0] >= c[0] + c[2],
                  "inside the window, below CUT, buttons side by side", str((c, any_, cut)))
            before = tlib.state(); api("PreviewInput", input="Code2"); api("Cut"); time.sleep(0.5)
            act = lambda s: re.search(r"<active>(\d+)", s).group(1)
            check(act(before) != act(tlib.state()) and load()["asking"] == "record", "CUT goes on working while it asks")
            press(CANCEL); check(load()["asking"] == "" and not running(), "Cancel: nothing runs", str(load()))
            press("REC"); press("REC"); check(load()["asking"] == "record" and frame(CANCEL, n=2) is None, "two clicks: one question")
            press(ANYWAY); press(ANYWAY); time.sleep(1); check(running() == ["REC-PGM"] and load()["asking"] == "", "Start Anyway: runs once", str(running()))
            time.sleep(3)

            # on air: a second question while the recording runs
            api("TestEncodeLoad", value="multicorder"); a = load()
            check(a["asking"] == "tools" and running() == ["REC-PGM"], "MultiCorder asks, the recording goes on", str(a)); tlib.app_shot(os.path.join(OUT, f"tools-{lang}-{size}.png"))
            c, any_ = frame(CANCEL), frame(ANYWAY); check(bool(c and any_) and any_[0] + any_[2] <= w, "its callout stays inside on the right", str((c, any_)))
            press(CANCEL); time.sleep(3); api("StopRecording"); time.sleep(2)
            check(not glob.glob(D + "/MC/*") and codec(PGM) == "h264", "Cancel: no MultiCorder file; Start Anyway kept H.264", codec(PGM))
            check(lost() == 0, "no pictures lost meanwhile", str(lost()))

            # HEVC for this once: the files, and the saved setting afterwards
            scale(350); press("REC"); a = load(); check(a["hevc"] == "true", "HEVC offered", str(a)); tlib.app_shot(os.path.join(OUT, f"hevc-{lang}-{size}.png"))
            b = frame(HEVC); check(bool(b) and b[0] + b[2] <= w and b[1] - 115 > frame("CUT")[1] + frame("CUT")[3], "three buttons and the small line fit", str(b))
            press(HEVC); time.sleep(4); api("StopRecording"); check(codec(PGM) == "hevc", "Use HEVC: an HEVC file", codec(PGM))
            scale(100); press("REC"); time.sleep(4); api("StopRecording"); check(codec(PGM) == "h264", "the next one is H.264 again", codec(PGM))
            scale(350); api("TestEncodeLoad", value="multicorder"); check(load()["hevc"] == "true", "MultiCorder: HEVC offered", str(load()))
            press(HEVC); time.sleep(4); api("StopMultiCorder"); check(codec(D + "/MC") == "hevc", "MultiCorder: HEVC files", codec(D + "/MC"))

            # everything but a click goes straight on, also while it asks
            scale(1000); api("StartRecording"); check(load()["asking"] == "" and running() == ["REC-PGM"], "API start: no question"); api("StopRecording"); time.sleep(2)
            press("REC"); api("StartRecording"); time.sleep(1.5); check(load()["asking"] == "" and running() == ["REC-PGM"], "started another way: the question goes away", str(load())); api("StopRecording"); time.sleep(2)

            api("OpenWindow", value="replay"); time.sleep(2); r = press(REPLAYREC, "replay"); a = load()
            check(a["asking"] == "replay", "Replay window asks", r + str(a)); tlib.app_shots(os.path.join(OUT, f"windows-{lang}-{size}"))
            press(ANYWAY, "replay"); time.sleep(2); check(int(a.get("now", 1)) < int(load()["now"]), "Replay: Start Anyway runs", str(load())); api("ReplayStopRecording")
            # the window goes while it asks: what was clicked must start, not wait forever
            scale(1000); press("REC"); asked = load()["asking"]; api("TestEncodeLoad", value="minimize:HongMix"); time.sleep(4)
            check(asked == "record" and running() == ["REC-PGM"] and load()["asking"] == "", "main window minimized while it asks: starts", asked + str(running())); api("TestEncodeLoad", value="restore:HongMix"); api("StopRecording"); time.sleep(3)
            api("OpenWindow", value="replay"); time.sleep(2); press(REPLAYREC, "replay"); a = load(); api("TestEncodeLoad", value="close:replay"); time.sleep(4); b = load()
            check(a["asking"] == "replay" and b["asking"] == "" and int(b["now"]) > int(a["now"]), "Replay window closed while it asks: starts", str((a, b))); api("ReplayStopRecording"); time.sleep(1)
            press("REC"); asked = load()["asking"]; api("TestCloseButton"); time.sleep(4); r = running(); api("TestReopen"); time.sleep(1)
            check(asked == "record" and r == ["REC-PGM"], "main window closed while it asks: starts", asked + str(r)); api("StopRecording"); time.sleep(2)
            # quitting, New Project or opening one while it asks: the click no longer counts, no file is begun
            files = lambda: sorted(glob.glob(D + "/*/*.m*"))
            scale(1000); have = files(); f1 = os.path.join(D, "other.bmix"); api("TestSaveProject", value=f1)
            press("REC"); asked = load()["asking"]; r = str(api("TestMenu", value=NEWITEM)[1]); time.sleep(3); gone = load()["asking"]
            api("NonModalPress", value="newProject,3"); time.sleep(2); check(asked == "record" and gone == "" and not running() and files() == have, "New Project, then Cancel: the recording does not start", r + asked + gone + str(running()))
            press("REC"); asked = load()["asking"]; r = str(api("TestOpenProject", value=f1)[1]); time.sleep(4)
            check(asked == "record" and "not" not in r and load()["asking"] == "" and not running() and files() == have, "another project opened: the recording does not start", r + asked + str(running()))
            scale(100); full = int(load()["settings"]); orange = {}
            for s, name in ((100, "ok"), (9500 / full, "tight"), (1000, "over")):
                scale(s)
                for v in ("recordsettings", "multicordersettings", "replaysettings"): api("SnapshotView", value=f"{v}," + os.path.join(OUT, f"{v}-{name}-{lang}.png"), timeout=30)
                for v in ("recordsettings", "multicordersettings", "replaysettings"): orange[v, name] = colored(os.path.join(OUT, f"{v}-{name}-{lang}.png"))
                if name == "tight": check(90 < int(load()["settings"]) <= 100, "a load of 95%", str(load()))
            for v in ("recordsettings", "multicordersettings", "replaysettings"):
                o, t, r = (orange[v, n] for n in ("ok", "tight", "over")); check(t[0] > o[0] + 300 and t[0] > r[0] + 300 and r[1] > t[1] + 300, v + ": bar orange at 95%, red over the limit", str((o, t, r)))
            api("MainWindowSize", value=f"{w},{h}"); time.sleep(1); scale(1000); press("REC"); asked = load()["asking"]; have = files()
            subprocess.run(["osascript", "-e", "with timeout of 30 seconds", "-e", f'tell application id "{tlib.BUNDLE}" to quit', "-e", "end timeout"], capture_output=True)
            for _ in range(20):
                if not tlib.pid(): break
                time.sleep(1)
            check(asked == "record" and not tlib.pid() and files() == have, "quit while it asks: quits without a question, no file is begun", asked + str(tlib.pid()) + str(set(files()) - set(have)))
        finally:
            if tlib.pid(): tlib.quit_app()
            time.sleep(1)
print("DONE", "FAILS" if fails else "ALL PASS", fails)
