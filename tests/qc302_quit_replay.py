#!/usr/bin/env python3
"""3.0.2: the question before Replay footage is deleted: quit, New, Open, and when there must be none. Hidden, KO and EN.  qc302_quit_replay.py <out-dir> <clip>"""
import glob, json, os, re, shutil, signal, subprocess, sys, time
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))
sys.path.insert(0, os.environ.get("REGRESS", os.path.dirname(os.path.abspath(__file__))))
OUT, CLIP = sys.argv[1], sys.argv[2]; sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
os.makedirs(OUT, exist_ok=True); D = os.path.join(tlib.T, "quit-replay"); S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); fails = 0; RF = os.path.join(D, "replay")


def check(ok, what, detail=""):
    global fails
    fails += not ok; print("PASS" if ok else "FAIL", what, "" if ok else detail, flush=True)
def text(i): r = str(api("NonModalPress", value=i + ",text")[1]); return None if "no alert" in r else r
def quit_(): subprocess.run(["osascript", "-e", "with timeout of 10 seconds", "-e", f'tell application id "{tlib.BUNDLE}" to quit', "-e", "end timeout"], capture_output=True); time.sleep(2.5)
def size(): return sum(os.path.getsize(f) for f in glob.glob(RF + "/**/*", recursive=True) if os.path.isfile(f))
def start(record=True, clear=None, lang="en", fmt="1080p5994"):
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    shutil.rmtree(D, ignore_errors=True); os.makedirs(D); q.setlang(); tlib.defaults_write("appLanguage", "string", lang) if lang != "en" else None
    subprocess.run(["defaults", "delete", tlib.BUNDLE, "storageReplayOnQuit"], capture_output=True) if clear is None else tlib.defaults_write("storageReplayOnQuit", "bool", clear)
    q.project(D, [CLIP], 1, [False, False], [5, 5], RF, max_gb=5); p = json.load(open(S)); p["formatID"] = fmt; assert all(x["kind"] in ("media", "replay") for x in p["inputs"]); json.dump(p, open(S, "w"))
    assert tlib.launch(), "launch failed"
    time.sleep(3)
    if record: api("ReplayStartRecording"); time.sleep(6); api("ReplayStopRecording"); time.sleep(1.5)


KEY = "storageReplayOnQuit"; BACK = subprocess.run(["defaults", "read", tlib.BUNDLE, KEY], capture_output=True, text=True).stdout.strip()
try:
    start(); a = size(); check(a > 1e6, "Replay recorded something", str(a)); quit_(); t = text("quitWhileLive")
    check(bool(tlib.pid()) and t is not None and "Quitting deletes the saved replay. Quit anyway?" in t, "quit: asks, EN", str(t)); api("NonModalPress", value="quitWhileLive,return"); time.sleep(1.5); check(bool(tlib.pid()) and size() == a, "Return = Cancel: the app and the footage stay", str((a, size())))
    other = os.path.join(D, "other.bmix"); api("TestSaveProject", value=other); api("TestMenu", value="File/New Project…"); time.sleep(1); t = text("newProject") or ""; check("replay" not in t.lower(), "New: nothing deleted, nothing said", t); api("NonModalPress", value="newProject,2"); time.sleep(2); check(size() == a, "New: the footage is still there", str(size()))
    api("TestOpenProject", value=other); time.sleep(3); check(text("replaceGuard") is None and size() == a, "Open, same format: no question, footage there", str((text("replaceGuard"), size())))
    p = json.load(open(other)); p["formatID"] = "720p50"; small = os.path.join(D, "small.bmix"); json.dump(p, open(small, "w")); api("ReplayStartRecording"); time.sleep(4); api("TestOpenProject", value=small); time.sleep(1); t = text("replaceGuard")
    check(t is not None and "Opening another project deletes the saved replay" in t, "Open in another format while Replay records: asks", str(t)); api("NonModalPress", value="replaceGuard,return"); time.sleep(2); check(size() >= a, "Cancel: footage there", str(size()))
    api("TestOpenProject", value=small); time.sleep(1); api("NonModalPress", value="replaceGuard,1"); time.sleep(5); check(size() < a, "Continue: it really is deleted (the question was right)", str((a, size()))); api("ReplayStopRecording"); time.sleep(1)
    quit_(); api("NonModalPress", value="quitWhileLive,1"); time.sleep(6); check(not tlib.pid(), "Quit: quits"); check(size() < 1e5, "Quit: footage deleted", str(size()))
    start(record=False); quit_(); check(not tlib.pid(), "nothing recorded: quits without a question", str(text("quitWhileLive")) if tlib.pid() else "")
    start(clear="false"); a = size(); quit_(); time.sleep(2); check(not tlib.pid() and size() >= a * .9, "clear on quit off: no question, footage stays", str((a, size())))
    start(lang="ko"); quit_(); t = text("quitWhileLive"); check(t is not None and "종료하면 저장된 리플레이가 지워집니다. 종료할까요?" in t, "quit: asks, KO", str(t)); api("NonModalPress", value="quitWhileLive,2"); time.sleep(1)
    api("StartRecording"); time.sleep(3); quit_(); t = text("quitWhileLive"); check(t is not None and "송출/녹화가 진행 중입니다" in t and "저장된 리플레이도 지워집니다." in t, "with a recording: one question that says both", str(t)); api("NonModalPress", value="quitWhileLive,2"); time.sleep(1); check(tlib.alive(), "still alive")
    pid = int(tlib.pid()[0]); api("StopRecording"); time.sleep(3); os.kill(pid, signal.SIGTERM); time.sleep(6); check(not tlib.pid(), "SIGTERM: no question")
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    subprocess.run(["defaults", "delete", tlib.BUNDLE, KEY], capture_output=True)
    if BACK: tlib.defaults_write(KEY, "bool", "true" if BACK == "1" else "false")
print("DONE", "FAILS" if fails else "ALL PASS", fails)
