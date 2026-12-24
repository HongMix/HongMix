#!/usr/bin/env python3
"""3.0.2: new recording defaults (Program H.264 MP4, MultiCorder HEVC MP4). Files that do not say keep H.264 MOV; New Project carries
every choice but the old default; nothing changes while recording. QC copy, fake home, one clip.
  qc302_rec_defaults.py <out-dir> <clip>               all of it; leaves <out>/saved-302.bmix
  qc302_rec_defaults.py <out-dir> <clip> old           with HONGMIX_APP = 3.0.1: opens that file and saves it again"""
import glob, json, os, shutil, signal, subprocess, sys, time
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))       # quits its own app on the way out
sys.path.insert(0, os.environ.get("REGRESS", os.path.dirname(os.path.abspath(__file__))))
OUT, CLIP, OLD = sys.argv[1], sys.argv[2], "old" in sys.argv[3:]; sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
os.makedirs(OUT, exist_ok=True); D = os.path.join(tlib.T, "rec-defaults"); shutil.rmtree(D, ignore_errors=True)
for x in ("MC", "A", "P"): os.makedirs(os.path.join(D, x))
S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); KEPT = os.path.join(OUT, "saved-302.bmix")
FOLDER = "~/Movies/HongMix/MultiCorder"; fails = 0


def check(ok, what, detail=""):
    global fails
    fails += not ok; print("PASS" if ok else "FAIL", what, "" if ok else detail, flush=True)


def put(name, p):
    f = os.path.join(D, name + ".bmix"); json.dump(p, open(f, "w")); return f
def saved(name="now"):
    f = os.path.join(D, name + "-saved.bmix"); r = api("TestSaveProject", value=f); assert os.path.exists(f), r; return json.load(open(f)), f
def mc(p): m = p["multiCorder"]; return m["videoCodec"], m["container"], m["folder"].replace(os.path.expanduser("~"), "~").replace(q.FAKE, "~"), m["videoKbps"]
def rec(p): return [(o["videoCodec"], o["recordContainer"]) for o in p["outputs"] if o["kind"] == "record"]
def open_(f):
    r = str(api("TestOpenProject", value=f)[1]); time.sleep(1.5)
    if "asking" in r: api("NonModalPress", value="replaceGuard,1"); time.sleep(1.5)
    assert "not opened" not in r, r
def probe(folder):
    f = sorted(glob.glob(os.path.join(folder, "*.*")), key=os.path.getmtime)
    return (subprocess.run(["/opt/homebrew/opt/ffmpeg-full/bin/ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "stream=codec_name", "-of", "csv=p=0", f[-1]],
            capture_output=True, text=True).stdout.strip(" ,\n"), os.path.splitext(f[-1])[1]) if f else "no file"
def new(answer): api("TestMenu", value="File/New Project…"); time.sleep(1); r = str(api("NonModalPress", value=f"newProject,{answer}")[1]); time.sleep(2); return r


q.setlang(); q.project(D, [CLIP], 1, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5, program_replay=False); base = json.load(open(S)); base["formatID"] = "1080p5994"
base["inputs"][0]["multiCorder"] = True; assert all(x["kind"] in ("media", "replay") for x in base["inputs"])
A = dict(base["outputs"][0], name="A", recordFolder=D + "/A")
def project(o=None, m=None, drop=()):
    p = json.loads(json.dumps(base)); p["outputs"] = [{k: v for k, v in dict(A, **(o or {})).items() if k not in drop}]; p.pop("multiCorder", None)
    if m is not None: p["multiCorder"] = m
    return p
ALL = {"folder": D + "/MC", "videoCodec": "prores", "container": "mp4", "videoKbps": 33000, "audioFromMaster": True, "splitMinutes": 7}
if OLD: shutil.copy(KEPT, S)
else: json.dump(project(m=ALL), open(S, "w"))
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
try:
    time.sleep(3)
    if OLD:
        p, _ = saved("old"); check(mc(p) == ("hevc", "mp4", FOLDER, 44000) or mc(p)[:2] == ("hevc", "mp4"), "3.0.1 reads the new MultiCorder values", str(mc(p)))
        check(rec(p) == [("h264", "mp4")], "3.0.1 reads the new recording", str(rec(p)))
        api("StartRecording"); api("StartMultiCorder"); time.sleep(5); api("StopRecording"); api("StopMultiCorder"); time.sleep(4); print("3.0.1 files", probe(os.path.expanduser(p["outputs"][0]["recordFolder"])))
    else:
        # files that say everything, part of it, nothing; each opened after a project full of other values
        full = put("full", project(m=ALL))
        for name, p, want_mc, want_rec in (
            ("everything said", project({"videoCodec": "hevc", "recordContainer": "ts"}, dict(ALL, videoCodec="h264", container="ts")), ("h264", "ts", mc({"multiCorder": ALL})[2], 33000), ("hevc", "ts")),
            ("codec and container missing", project(m={"folder": D + "/MC", "videoKbps": 12000}, drop=("videoCodec", "recordContainer")), ("h264", "mov", mc({"multiCorder": ALL})[2], 12000), ("h264", "mov")),
            ("no MultiCorder part", project(), ("h264", "mov", FOLDER, 20000), ("h264", "mov")),
            ("ProRes with MP4", project({"videoCodec": "prores", "recordContainer": "mp4"}, ALL), ("prores", "mp4", mc({"multiCorder": ALL})[2], 33000), ("prores", "mp4"))):
            open_(full); open_(put("t", p)); one, f = saved("one"); check(mc(one) == want_mc and rec(one) == [want_rec], name + ": read as it was", str((mc(one), rec(one))))
            open_(full); open_(f); two, _ = saved("two"); check(mc(two) == mc(one) and two["multiCorder"] == one["multiCorder"] and two["outputs"] == one["outputs"], name + ": the same after saving and opening again", str((mc(two), rec(two))))

        # New Project: the old default becomes the new one, a choice stays
        for c, b, want in (("h264", "mov", ("hevc", "mp4")), ("prores", "mov", ("prores", "mov")), ("hevc", "mov", ("hevc", "mov")), ("h264", "ts", ("h264", "ts")), ("h264", "mp4", ("h264", "mp4"))):
            open_(put("n", project(m=dict(ALL, videoCodec=c, container=b)))); r = new(2); p, _ = saved(); m = p["multiCorder"]
            check(mc(p)[:2] == want and (m["videoKbps"], m["splitMinutes"], m["audioFromMaster"]) == (33000, 7, True) and mc(p)[2] == mc({"multiCorder": ALL})[2] and not p["outputs"], f"New Project after {c} {b}: {want}", r + str(m))

        # the recording StartRecording makes by itself
        api("StartRecording"); time.sleep(4); api("StopRecording"); time.sleep(3); p, _ = saved(); check(rec(p) == [("h264", "mp4")], "a new recording is H.264 MP4", str(rec(p)))

        # on air: nothing changes while the question is open or after Cancel; a new project stops first
        open_(put("air", project(m=dict(ALL, videoCodec="h264", container="mov", videoKbps=8000, splitMinutes=0)))); api("Play", input="Code1"); api("StartRecording"); api("StartMultiCorder"); time.sleep(4)
        api("TestMenu", value="File/New Project…"); time.sleep(1); p, _ = saved(); check(mc(p)[:2] == ("h264", "mov"), "on air, question open: unchanged", str(mc(p)))
        api("NonModalPress", value="newProject,3"); time.sleep(3); p, _ = saved(); check(mc(p)[:2] == ("h264", "mov") and len(glob.glob(D + "/MC/*")) == 1, "on air, Cancel: unchanged, still one file", str(mc(p)))
        r = new(2); time.sleep(4); p, _ = saved(); check(mc(p)[:2] == ("hevc", "mp4"), "on air, confirmed: stopped, then the new values", r + str(mc(p)))
        check(probe(D + "/MC") == ("h264", ".mov") and probe(D + "/A") == ("h264", ".mov"), "the recordings that ran are whole, H.264 MOV", str((probe(D + "/MC"), probe(D + "/A"))))

        for c, b in (("recordsettings", "record"), ("multicordersettings", "multicorder")):      # ProRes shows MOV
            open_(put("s", project({"videoCodec": "prores", "recordContainer": "mp4"}, ALL))); api("SnapshotView", value=f"{c}," + os.path.join(OUT, f"prores-{b}.png"), timeout=30)
        open_(put("k", project({"recordContainer": "mp4"}, {"folder": FOLDER, "videoCodec": "hevc", "container": "mp4", "videoKbps": 44000}))); _, f = saved(); shutil.copy(f, KEPT)
finally: tlib.quit_app(); time.sleep(1)
print("DONE", "FAILS" if fails else "ALL PASS", fails)
