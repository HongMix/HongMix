#!/usr/bin/env python3
"""3.0.2: "not recording": disk pulled, full, folder that cannot be written, for the recording, MultiCorder and Replay; five tries; another folder for this
recording only; backup disk = no notice; pictures KO / EN. Hidden. The disks are images made here.  qc302_rec_stop.py <out-dir> <clip1,clip2>"""
import glob, json, os, re, shutil, signal, subprocess, sys, time
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))
sys.path.insert(0, os.environ.get("REGRESS", os.path.dirname(os.path.abspath(__file__))))
OUT, CLIPS = sys.argv[1], sys.argv[2].split(","); sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
os.makedirs(OUT, exist_ok=True); D = os.path.join(tlib.T, "rec-stop"); V = "/Volumes/hmstop"; S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); fails = 0; OTHER = os.path.join(D, "other"); IMG = os.path.join(D, "stop.sparseimage")


def check(ok, what, detail=""):
    global fails
    fails += not ok; print("PASS" if ok else "FAIL", what, "" if ok else detail, flush=True)
def at(s, t): return dict(re.findall(r'(\w+)="([^"]*)"', t))
def look():
    time.sleep(.15); s = tlib.state(); m = re.search(r"<hmRecordingStop ([^>]*)>(.*?)</hmRecordingStop>", s, re.S); return dict(at(s, m.group(1)), items=[at(s, x) for x in re.findall(r"<item ([^>]*)/>", m.group(2))])
def until(f, sec):
    e = time.time() + sec; x = look()
    while not f(x) and time.time() < e: time.sleep(.3); x = look()
    return x
def drops(): return q.hs.state()["render"]["dropped"]
def image(size="6g"):
    if os.path.exists(V): subprocess.run(["hdiutil", "detach", "-quiet", "-force", V]); time.sleep(1)
    assert not os.path.exists(V); shutil.rmtree(D, ignore_errors=True); os.makedirs(D); subprocess.run(["hdiutil", "create", "-quiet", "-size", size, "-type", "SPARSE", "-fs", "APFS", "-volname", "hmstop", IMG], check=True); subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", IMG], check=True)
def pull(): subprocess.run(["hdiutil", "detach", "-quiet", "-force", V])
def start(rec, mc, replay, lang="en", **more):
    if tlib.pid(): tlib.quit_app(); time.sleep(2)
    for x in (rec, mc): os.makedirs(x, exist_ok=True)
    q.setlang(); lang != "en" and tlib.defaults_write("appLanguage", "string", lang); q.project(D, CLIPS, 2, [False, False], [5, 5], replay, max_gb=3, program_replay=False); p = json.load(open(S))
    p.update(formatID="1080p5994", outputs=[dict(p["outputs"][0], name="Record", recordFolder=rec, recordContainer="mp4", videoCodec="h264", videoKbps=20000, **more)], multiCorder={"folder": mc, "videoCodec": "hevc", "container": "mp4", "videoKbps": 12000})
    for k in (0, 1): p["inputs"][k]["multiCorder"] = True
    assert all(x["kind"] in ("media", "replay") for x in p["inputs"]); json.dump(p, open(S, "w")); assert tlib.launch(), "launch failed"; time.sleep(3)
def pics(name):
    tlib.app_shot(os.path.join(OUT, name + "-window.png")); api("SnapshotView", value="recstoppopover," + os.path.join(OUT, name + "-popover.png"), timeout=30)
def grows(folder):
    a = {f: os.path.getsize(f) for f in glob.glob(folder + "/*.mp4")}; time.sleep(4); return any(os.path.getsize(f) > a.get(f, 0) for f in glob.glob(folder + "/*.mp4"))


try:
    # 1. the recording's disk is pulled
    image(); start(V + "/rec", D + "/MC", D + "/replay"); d0 = drops(); api("StartRecording"); api("StartMultiCorder"); time.sleep(6); x = look(); check(not x["items"] and x["rec"] == "False", "recording: no notice", str(x)); pull(); t = time.time()
    x = until(lambda x: x["items"] and x["items"][0]["why"] == "disk", 12); i = (x["items"] or [{}])[0]; print("shown after", round(time.time() - t, 1), "s", x, flush=True)
    check(i.get("kind") == "recording" and i.get("why") == "disk" and x["rec"] == "True" and x["text"] == "Not recording · disk missing", "disk pulled: says so", str(x)); check(i.get("fileThere") == "True", "says the file is on that disk", str(i)); check(1 <= int(i.get("tries", 0)) <= 5, "which try", str(i)); pics("disk-pulled"); check(grows(D + "/MC"), "MultiCorder on the good disk goes on")
    x = until(lambda x: x["items"] and x["items"][0]["gaveUp"] == "True", 70); check(bool(x["items"]) and x["items"][0]["gaveUp"] == "True" and x["items"][0]["tries"] == "5", "after the fifth try it says it did not start", str(x)); time.sleep(8); y = look(); check(y["items"] == x["items"] and y["rec"] == "True", "and stays", str(y)); pics("gave-up")
    api("TestRecordingStop", value="folder:" + OTHER); x = until(lambda x: not x["items"], 10); check(not x["items"] and x["rec"] == "False" and grows(OTHER), "another folder: records there, notice gone", str((x, os.listdir(OTHER) if os.path.isdir(OTHER) else None)))
    api("TestSaveProject", value=D + "/saved.bmix"); check(json.load(open(D + "/saved.bmix"))["outputs"][0]["recordFolder"] == V + "/rec", "the saved folder is as before"); api("StopRecording"); time.sleep(3)
    n = len(os.listdir(OTHER)); api("StartRecording"); x = until(lambda x: x["items"], 8); check(len(os.listdir(OTHER)) == n and bool(x["items"]) and x["items"][0]["why"] == "disk" and x["items"][0]["fileThere"] == "False", "next start: the saved folder again, disk missing, nothing said about a file", str(x))
    api("TestRecordingStop", value="close"); time.sleep(2.5); check(not look()["items"], "Close: gone", str(look())); check(drops() == d0, "Program lost nothing", str((d0, drops())))
    api("StopRecording"); api("StopMultiCorder"); time.sleep(3); subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", IMG]); f = glob.glob(V + "/rec/*.mp4"); r = [subprocess.run([q.FF, "-v", "error", "-i", z, "-f", "null", "-"], capture_output=True, text=True).stderr.strip() for z in f]; check(len(f) == 1 and not any(r), "the file really is on that disk and reads", str((f, r))[:300])
    # 2. close while it still fails: the button goes on saying it; a click on it switches off without asking
    image(); start(V + "/rec", D + "/MC", D + "/replay"); api("StartRecording"); time.sleep(4); pull(); until(lambda x: x["items"], 12); api("TestRecordingStop", value="close"); time.sleep(3); x = look(); check(not x["items"] and x["rec"] == "True", "closed: chip gone, button stays", str(x))
    api("TestPressButton", value="HongMix|REC STOPPED|1"); time.sleep(1.5); a = str(api("NonModalPress", value="stopRecording,text")[1]); x = look(); on = re.findall(r'<outputStats [^>]*kind="record"', tlib.state()); check("no alert" in a and x["rec"] == "False" and not on, "REC STOPPED clicked: off, nothing asked", str((a[:80], x)))
    # 3. MultiCorder's disk is pulled, the recording goes on
    image(); start(D + "/rec", V + "/MC", D + "/replay"); api("StartRecording"); api("StartMultiCorder"); time.sleep(5); pull(); x = until(lambda x: len(x["items"]) == 2 and x["items"][0]["why"] == "disk", 15); check(len(x["items"]) == 2 and all(i["kind"] == "multiCorder" and i["why"] == "disk" for i in x["items"]) and x["rec"] == "False" and x["text"] == "MultiCorder not recording · disk missing", "MultiCorder stopped: both named", str(x)); pics("multicorder"); check(grows(D + "/rec"), "the recording goes on")
    api("TestRecordingStop", value="folder:" + OTHER); x = until(lambda x: not x["items"], 10); check(not x["items"] and len(glob.glob(OTHER + "/*.mp4")) == 2 and grows(OTHER), "both go on in the other folder", str(x)); api("StopRecording"); api("StopMultiCorder"); time.sleep(3)
    # 4. Replay's disk is pulled
    image(); start(D + "/rec", D + "/MC", V + "/replay"); d0 = drops(); api("ReplayStartRecording"); time.sleep(6); check(not look()["items"], "Replay: no notice while it records"); pull(); x = until(lambda x: x["items"] and x["items"][0]["why"] == "disk", 20); check(bool(x["items"]) and x["items"][0]["kind"] == "replay" and x["text"] == "Replay not recording · disk missing" and x["items"][0]["fileThere"] == "False", "Replay stopped: says so", str(x)); pics("replay"); check(drops() == d0, "Program lost nothing"); api("ReplayStopRecording"); x = until(lambda x: not x["items"], 5); check(not x["items"], "Replay switched off: gone", str(x))
    # 5. a blocked disk is not a stopped recording while it still catches up; a backup takes over = no notice
    image(); start(V + "/rec", D + "/MC", D + "/replay", backupFolder=D + "/backup"); os.makedirs(D + "/backup", exist_ok=True); api("StartRecording"); time.sleep(5); pull(); time.sleep(6); x = look(); check(not x["items"] and x["rec"] == "False" and grows(D + "/backup"), "backup takes over: recording, so no notice", str(x)); api("StopRecording"); time.sleep(2)
    # 6. disk full
    image("700m"); start(V + "/rec", D + "/MC", D + "/replay"); free = shutil.disk_usage(V).free; open(V + "/fill", "wb").write(b"\1" * max(0, free - 60_000_000)); api("StartRecording"); x = until(lambda x: x["items"] and x["items"][0]["why"] != "unknown", 60); check(bool(x["items"]) and x["items"][0]["why"] == "space" and x["items"][0]["fileThere"] == "False", "full disk: says full", str(x)); pics("full"); api("StopRecording"); time.sleep(2)
    # 7. a folder that cannot be written
    image(); ro = D + "/readonly"; start(ro, D + "/MC", D + "/replay"); os.chmod(ro, 0o555); api("StartRecording"); x = until(lambda x: x["items"], 10); check(bool(x["items"]) and x["items"][0]["why"] == "write", "no right to write: write error", str(x)); pics("write"); os.chmod(ro, 0o755); x = until(lambda x: not x["items"], 20); check(not x["items"] and grows(ro), "writable again: the next try records, the notice goes by itself", str(x)); api("StopRecording"); time.sleep(2)
    # 8. every picture, both languages
    for lang in ("en", "ko"):
        start(D + "/rec", D + "/MC", D + "/replay", lang=lang)
        for w, n, k in (("disk", 2, 0), ("space", 3, 0), ("write", 6, 0), ("unknown", 1, 0), ("disk", 0, 1), ("write", 0, 2)): api("SnapshotView", value=f"recstop:{w}:{n}:{k},x"); time.sleep(1.2); pics(f"{lang}-{w}-{n}-{k}")
        api("SnapshotView", value="recstop:off,x"); api("SnapshotView", value="quitscreen," + os.path.join(OUT, lang + "-quitscreen.png"), timeout=30)
finally:
    if tlib.pid(): tlib.quit_app(); time.sleep(1)
    if os.path.exists(V): subprocess.run(["hdiutil", "detach", "-quiet", "-force", V])
print("DONE", "FAILS" if fails else "ALL PASS", fails)
