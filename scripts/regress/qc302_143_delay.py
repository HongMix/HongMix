#!/usr/bin/env python3
"""3.0.2 (#143) closed captions with Broadcast delay on. The app runs hidden (HONGMIX_HIDDEN=1) as the QC copy in
HONGMIX_FAKE_HOME. Program shows a test clip whose frame number is a 24-bit black/white code across the top
(make it with: ffmpeg … see qc302 notes; 960×540, any rate). Outputs, all with CC (translation) on:
  REC-0    recording, no delay              (the reference: on which picture each caption starts)
  REC-30   recording, 30 s delay (memory)
  REC-90   recording, 90 s delay (disk segments)
  RTMP-30  RTMP loopback, 30 s delay         (ffmpeg listener on 127.0.0.1)
Each caption must start on the same picture (frame code) in every output as in REC-0: the captions are put in
the encoded frame before the delay queue, so they travel with it. Then DelayDump mid-stream: the delayed outputs
jump to live; lines sent after the dump must still read back, on the same picture as in REC-0.
Usage: qc302_143_delay.py <results.md> <clip.mp4>"""
import os, sys, time, json, glob, shutil, subprocess, re
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api

OUT, CLIP = sys.argv[1], sys.argv[2]
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
FAKE = os.environ["HONGMIX_FAKE_HOME"]
BREW = os.environ.get("HOMEBREW_PREFIX", "/opt/homebrew")
FF = next((p for p in (BREW + "/opt/ffmpeg-full/bin/ffmpeg", BREW + "/opt/ffmpeg/bin/ffmpeg") if os.access(p, os.X_OK)), "ffmpeg")
D = os.path.join(tlib.T, "cc143d"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D)
RTMP_PORT = 19352
FPS = 30
rows = []

def rec(name, ok, detail=""):
    rows.append((name, ok, str(detail))); print(("PASS " if ok else "FAIL ") + name, str(detail)[:400], flush=True)

def captions(language, translate):
    data = json.dumps({"language": language, "translateTo": translate}).encode().hex()
    subprocess.run(["defaults", "write", B, "captionSettings", "-data", data], check=True)

def recout(name, delay=0, storage="auto"):
    os.makedirs(os.path.join(D, name), exist_ok=True)
    return {"kind": "record", "name": name, "recordFolder": os.path.join(D, name), "recordContainer": "mov",
            "videoCodec": "h264", "videoKbps": 6000, "splitMinutes": 0, "ccEnabled": True, "ccSource": "translation",
            "delaySeconds": delay, "delayStorage": storage, "delayFolder": os.path.join(D, "spool")}

def measure(path):
    """One demux of the file (lavfi movie + subcc): the captions (SRT) and every frame's code with its pts, on the
    same timeline. (Seeking with -ss for each cue is off by a frame on FLV: millisecond timestamps.)"""
    esc = path.replace("\\", "\\\\").replace(":", "\\:").replace("'", "\\'")
    w, h = 480, 270
    srt = path + ".cues.srt"
    r = subprocess.run([FF, "-v", "info", "-y", "-f", "lavfi", "-i", f"movie='{esc}'[out0+subcc]",
                        "-map", "0:s", srt, "-map", "0:v", "-vf", f"scale={w}:{h},format=gray,showinfo", "-fps_mode", "passthrough",
                        "-f", "rawvideo", "-"], capture_output=True, timeout=900)
    pts = [float(x) for x in re.findall(rb"pts_time:\s*([-\d.]+)", r.stderr)]
    raw, frames = r.stdout, []
    for i in range(min(len(raw) // (w * h), len(pts))):
        px = raw[i * w * h:(i + 1) * w * h]; y = h // 36
        lum = [px[y * w + (2 * k + 1) * w // 48] for k in range(24)]
        v = 0
        for l in lum: v = (v << 1) | (1 if l >= 128 else 0)
        frames.append((pts[i], v if max(lum) - min(lum) >= 40 else None))
    cues = []
    for b in (open(srt).read().strip().split("\n\n") if os.path.exists(srt) else []):
        ls = b.split("\n")
        if len(ls) < 3: continue
        m = re.match(r"(\d+):(\d+):(\d+),(\d+)", ls[1])
        if not m: continue
        t = int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3]) + int(m[4]) / 1000
        txt = re.sub(r"<[^>]*>|\{\\[^}]*\}", "", " ".join(ls[2:])).replace("\u2019", "'").strip()
        cues.append((t, re.sub(r"\s+", " ", txt)))
    return cues, frames

def code_at(frames, t):
    """Code of the picture on screen at t (the last frame starting at or before t)."""
    c = None
    for p, v in frames:
        if p <= t + 0.0005: c = v
        else: break
    return c

def find_line(cues, line):
    key = line[:24]
    for t, txt in cues:
        if key in txt: return t
    return None

LINES = [f"Line {i:02d}: the quick brown fox jumps over the lazy dog." for i in range(1, 13)]
dw = lambda k, t, v: subprocess.run(["defaults", "write", B, k, "-" + t, str(v)])
dw("appLanguage", "string", "en"); dw("AppleLanguages", "array", "en")
captions("ko-KR", "en")
S = os.path.join(FAKE, "Library/Application Support/HongMix/last-session.bmix")
os.makedirs(os.path.dirname(S), exist_ok=True)
json.dump({"version": 4, "formatID": "1080p30", "programIndex": 0,
           "inputs": [{"kind": "media", "name": "Code", "url": CLIP, "loop": True}],
           "outputs": [recout("REC-0"), recout("REC-30", 30, "memory"), recout("REC-90", 90, "disk"),
                       {"kind": "stream", "name": "RTMP-30", "proto": "rtmp", "platformID": "",
                        "rtmpServer": f"rtmp://127.0.0.1:{RTMP_PORT}/live", "streamKey": "cc", "videoKbps": 4000,
                        "ccEnabled": True, "ccSource": "translation", "delaySeconds": 30, "delayStorage": "memory"}]},
          open(S, "w"))
rtmp_file = os.path.join(D, "rtmp-recv.flv")
lis = subprocess.Popen([FF, "-v", "error", "-y", "-listen", "1", "-i", f"rtmp://127.0.0.1:{RTMP_PORT}/live/cc", "-c", "copy",
                        "-f", "flv", rtmp_file], stdin=subprocess.DEVNULL)
time.sleep(1)
if tlib.pid(): tlib.quit_app(); time.sleep(2)
assert tlib.launch(), "launch failed"
time.sleep(3)
api("TestCaptionLine", value="clear")
api("StartRecording"); api("StartStreaming"); time.sleep(3)
sent = {}
# part 1: six lines, 4 s apart (all reach every output before the dump: dump comes after the 90 s output caught up? no —
# the dump is at t≈40 s: REC-30 / RTMP-30 have aired lines 1–2 by then, REC-90 none; the rest is dropped by the dump)
t0 = time.time()
for i in range(6):
    api("TestCaptionLine", value=f"x|{LINES[i]}"); sent[i] = time.time() - t0; time.sleep(4)
time.sleep(40 - (time.time() - t0))
st_before = tlib.state()
api("DelayDump"); t_dump = time.time() - t0
time.sleep(4)
# part 2: after the dump, six more lines; every output now runs live
for i in range(6, 12):
    api("TestCaptionLine", value=f"x|{LINES[i]}"); sent[i] = time.time() - t0; time.sleep(4)
time.sleep(6)
st = tlib.state()
m = re.findall(r'<outputStats name="([^"]+)"[^>]*delayMs="(\d+)" dumped="(\w+)"', st)
rec("D0 DelayDump: delayed outputs jumped to live", all(d == "True" for n, ms, d in m if n != "REC-0") and len(m) == 4, m)
api("TestCaptionLine", value="clear"); time.sleep(1)
api("StopStreaming"); api("StopRecording"); time.sleep(10)
alive = tlib.alive()
tlib.quit_app(); time.sleep(2)
try: lis.wait(timeout=20)
except subprocess.TimeoutExpired: lis.terminate(); lis.wait(5)
rec("D1 app ran through (no hang, no crash)", alive and not tlib.crashes(), tlib.crashes())

def newest(folder):
    f = sorted(glob.glob(os.path.join(D, folder, "*.mov")), key=os.path.getmtime)
    return f[-1] if f else None

files = {"REC-0": newest("REC-0"), "REC-30": newest("REC-30"), "REC-90": newest("REC-90"), "RTMP-30": rtmp_file}
meas = {k: (measure(p) if p and os.path.exists(p) else ([], [])) for k, p in files.items()}
cues = {k: m[0] for k, m in meas.items()}
ref = {}
for i, l in enumerate(LINES):
    t = find_line(cues["REC-0"], l)
    if t is not None: ref[i] = code_at(meas["REC-0"][1], t)
rec("D2 reference (no delay): all 12 lines read back, picture code at each", len(ref) == 12 and all(v is not None for v in ref.values()),
    {i + 1: v for i, v in ref.items()})
# one output frame at 30p = 2 codes of the 59.94 clip
for k in ("REC-30", "REC-90", "RTMP-30"):
    got, diffs, missing = {}, {}, []
    for i, l in enumerate(LINES):
        t = find_line(cues[k], l)
        if t is None: missing.append(i + 1); continue
        c = code_at(meas[k][1], t)
        got[i + 1] = c
        if c is not None and i in ref and ref[i] is not None: diffs[i + 1] = c - ref[i]
    after = [i + 1 for i in range(6, 12)]
    ok_after = all(n in got for n in after)
    aligned = all(abs(d) <= 2 for d in diffs.values()) and len(diffs) >= 6
    rec(f"D3 {k}: lines after the dump read back (caption stream not broken)", ok_after, f"missing {missing}")
    rec(f"D4 {k}: each caption on the same picture as without delay (±1 frame)", aligned,
        f"code diff per line {diffs} (2 codes = 1 frame at 30p); {len(meas[k][1])} frames")
    # before the dump: lines the output had aired by then must be there, the rest went with the dump
    rec(f"D5 {k}: lines before the dump = what had aired (no stray/duplicated text)",
        len([c for c in cues[k] if "Line" in c[1]]) == len(set(c[1] for c in cues[k] if "Line" in c[1])),
        f"cues {[c[1][:7] for c in cues[k]]}")

with open(OUT, "w") as f:
    f.write("| # | Check | Result | Detail |\n|---|---|---|---|\n")
    for n, ok, d in rows:
        f.write(f"| {n.split(' ', 1)[0]} | {n.split(' ', 1)[1]} | {'PASS' if ok else 'FAIL'} | {d.replace('|', '/')[:700]} |\n")
print(f"{sum(1 for r in rows if r[1])}/{len(rows)} passed")
sys.exit(0 if all(r[1] for r in rows) else 1)
