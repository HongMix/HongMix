#!/usr/bin/env python3
"""3.0.2: the question and the notice "pictures are being lost" with real losses, 4K59.94, nothing pretended. Program recorded, then MultiCorder
clicked: two H.264 must ask and really lose, two HEVC must not ask, lose nothing and show nothing. Hidden there is no place to ask, so the click
starts by itself after 0.5 s and the notice still has to come. shown=1 (windows that can be seen): [Start Anyway] is pressed.
  qc302_loss_click.py <out-dir> <clip1,clip2> codec=h264|hevc [shown=0 sec=30]"""
import glob, json, os, re, shutil, signal, subprocess, sys, time
signal.signal(signal.SIGTERM, lambda *_: sys.exit("stopped"))       # quits its own app on the way out
sys.path.insert(0, os.environ.get("REGRESS", os.path.dirname(os.path.abspath(__file__))))
OUT, CLIPS = sys.argv[1], sys.argv[2].split(","); K = dict(x.split("=") for x in sys.argv[3:]); C, SHOWN, SEC = K["codec"], K.get("shown") == "1", int(K.get("sec", 30)); sys.argv = ["x", "lib"]
import qc302_simple_delay as q, tlib
from tlib import api
assert tlib.BUNDLE.endswith(".qc") and os.environ.get("HONGMIX_FAKE_HOME"), "QC copy and fake home only"
os.makedirs(OUT, exist_ok=True); L = f"loss-{C}" + ("-shown" if SHOWN else ""); D = os.path.join(tlib.T, "loss-click"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D + "/MC")
fails = 0


def check(ok, what, detail=""):
    global fails
    fails += not ok; print("PASS" if ok else "FAIL", L, what, "" if ok else detail, flush=True)


def look():
    s = tlib.state(); n = re.search(r'<frameLossNotice look="(\w+)" total="(\d+)"', s); m = dict(re.findall(r'(\w+)="([^"]*)"', re.search(r"<encodeLoad ([^>]*)/>", s).group(1))); o = {}
    for a in re.findall(r"<outputLoss ([^>]*)/>", s): d = dict(re.findall(r'(\w+)="([^"]*)"', a)); o[d["kind"]] = o.get(d["kind"], 0) + int(d["total"])
    return n.group(1), int(n.group(2)), m, o
def press(label): return str(api("TestPressButton", value=f"HongMix|{label}|1")[1])
def missing(folder):
    t = sorted(float(x) for x in subprocess.run(["/opt/homebrew/opt/ffmpeg-full/bin/ffprobe", "-v", "error", "-select_streams", "v", "-show_entries", "packet=pts_time", "-of", "csv=p=0", glob.glob(folder + "/*.m*")[0]],
               capture_output=True, text=True).stdout.replace(",", "").split() if x != "N/A")
    return sum(round((b - a) * 60000 / 1001) - 1 for a, b in zip(t, t[1:])), len(t)


q.setlang(); q.project(D, CLIPS, 2, [False, False], [5, 5], os.path.join(D, "replay"), max_gb=5, program_replay=False); S = os.path.join(q.FAKE, "Library/Application Support/HongMix/last-session.bmix"); p = json.load(open(S))
p.update(formatID="3840x2160@60000/1001", outputs=[dict(p["outputs"][0], videoCodec=C, recordContainer="mp4", videoKbps=60000)], multiCorder={"folder": D + "/MC", "videoCodec": C, "container": "mp4", "videoKbps": 60000})
p["inputs"][0]["multiCorder"] = True; assert all(x["kind"] in ("media", "replay") for x in p["inputs"]); json.dump(p, open(S, "w")); P = p["outputs"][0]["recordFolder"]
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
try:
    time.sleep(3)
    for k in (1, 2): api("LoopOn", input=f"Code{k}"); api("Play", input=f"Code{k}")
    time.sleep(2); press("REC"); time.sleep(4); a = look(); check(a[2]["asks"] == "0" and glob.glob(P + "/*.m*") != [], "one 4K recording: starts without a question", str(a)); check(a[0] == "none", "one 4K recording: no notice", str(a))
    api("TestEncodeLoad", value="multicorder"); time.sleep(0.3 if SHOWN else 2.5); a = look()
    if C == "h264":
        check(a[2]["asks"] == "1", "second 4K H.264: asks", str(a))
        if SHOWN:
            check(a[2]["asking"] == "tools" and not glob.glob(D + "/MC/*"), "waits for the answer", str(a)); press("Start Anyway"); time.sleep(2)
    else: check(a[2]["asks"] == "0", "second 4K HEVC: no question", str(a))
    check(glob.glob(D + "/MC/*.m*") != [], "MultiCorder runs"); seen = []
    for _ in range(SEC): seen.append(look()[:2]); time.sleep(1)
    if SHOWN and C == "h264": tlib.app_shot(os.path.join(OUT, L + "-window.png"))
    api("StopMultiCorder"); api("StopRecording"); time.sleep(8); end = look(); looks = sorted({x[0] for x in seen})
    api("SnapshotView", value="framelosspopover," + os.path.join(OUT, L + "-popover.png"), timeout=30) if C == "h264" else None
    files = {"recording": missing(P), "multiCorder": missing(D + "/MC")}; lost = sum(x[0] for x in files.values())
    print(L, "files (missing, there)", files, "app", end[3], "notice", end[:2], "first seen after", next((i for i, x in enumerate(seen) if x[0] == "losing"), None), "s", flush=True)
    if C == "h264":
        check(lost > 0, "pictures really were lost (else this proves nothing)"); check("losing" in looks, "the notice came", str(looks)); check(end[0] == "past", "after the stop: was losing", str(end))
        check(end[1] == lost, "its number is what the files miss", f"notice {end[1]}, files {lost}")
        for k in files: check(end[3].get(k, 0) == files[k][0], f"{k}: counted as in the file", str((end[3], files)))
        api("TestEncodeLoad", value="lossok"); time.sleep(3); check(look()[0] == "none", "gone after OK", str(look()[:2]))
    else: check(lost == 0, "nothing lost", str(files)); check(looks == ["none"] and end[0] == "none", "no notice", str((looks, end)))
finally: tlib.quit_app(); time.sleep(1)
print("DONE", L, "FAILS" if fails else "ALL PASS", fails)
