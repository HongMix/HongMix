#!/usr/bin/env python3
"""3.0.2 (#143) functional QC: closed captions (CEA-608) end to end in the app. The app runs hidden
(HONGMIX_HIDDEN=1) as the QC copy (own bundle id) in HONGMIX_FAKE_HOME. Finished lines go in through the
TestCaptionLine hook (no microphone, no Translation framework), out of H.264 recordings and of a local RTMP and
SRT loopback (ffmpeg listeners on 127.0.0.1), and are read back with ffmpeg (lavfi movie subcc).
Usage: qc302_143.py <results.md>"""
import os, sys, time, json, glob, shutil, subprocess, re
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api

OUT = sys.argv[1]
B = tlib.BUNDLE
assert B.endswith(".qc"), "QC copy only"
FAKE = os.environ["HONGMIX_FAKE_HOME"]
BREW = os.environ.get("HOMEBREW_PREFIX", "/opt/homebrew")
FF = next((p for p in (BREW + "/opt/ffmpeg-full/bin/ffmpeg", BREW + "/opt/ffmpeg/bin/ffmpeg") if os.access(p, os.X_OK)), "ffmpeg")
FP = FF[:-6] + "ffprobe" if FF.endswith("ffmpeg") and "/" in FF else "ffprobe"
D = os.path.join(tlib.T, "cc143"); shutil.rmtree(D, ignore_errors=True); os.makedirs(D)
RTMP_PORT, SRT_PORT = 19350, 19351
rows = []

def rec(name, ok, detail=""):
    rows.append((name, ok, detail)); print(("PASS " if ok else "FAIL ") + name, detail, flush=True)

def captions(language, translate):
    data = json.dumps({"language": language, "translateTo": translate}).encode().hex()
    subprocess.run(["defaults", "write", B, "captionSettings", "-data", data], check=True)

def project(outputs):
    S = os.path.join(FAKE, "Library/Application Support/HongMix/last-session.bmix")
    os.makedirs(os.path.dirname(S), exist_ok=True)
    json.dump({"version": 4, "formatID": "1080p30", "inputs": [], "outputs": outputs}, open(S, "w"))

def recout(name, codec="h264", container="mov", cc=True, source="translation"):
    os.makedirs(os.path.join(D, name), exist_ok=True)
    return {"kind": "record", "name": name, "recordFolder": os.path.join(D, name), "recordContainer": container,
            "videoCodec": codec, "videoKbps": 6000, "splitMinutes": 0, "ccEnabled": cc, "ccSource": source}

def extract(path):
    """608 text read back from a file: list of caption texts (SRT cues), and the number of frames carrying A/53 data."""
    esc = path.replace("\\", "\\\\").replace(":", "\\:").replace("'", "\\'")
    r = subprocess.run([FF, "-v", "error", "-f", "lavfi", "-i", f"movie='{esc}'[out0+subcc]", "-map", "0:s", "-f", "srt", "-"],
                       capture_output=True, text=True, timeout=120)
    cues = [b.split("\n", 2)[2].replace("\n", " ").strip() for b in r.stdout.strip().split("\n\n") if b.count("\n") >= 2]
    cues = [re.sub(r"<[^>]*>|\{\\[^}]*\}", "", c).replace("\u2019", "'").strip() for c in cues]   # srt markup; 608 0x27 reads back as ’
    p = subprocess.run([FP, "-v", "error", "-select_streams", "v:0", "-show_frames", "-show_entries",
                        "frame_side_data=side_data_type", path], capture_output=True, text=True, timeout=300)
    n = p.stdout.count("Closed Captions") if p.returncode == 0 else -1
    return cues, n

SHOTS = os.environ.get("CC_SHOTS", os.path.join(D, "shots")); os.makedirs(SHOTS, exist_ok=True)
def shot(tag, output, h=1900):
    """Edit Output of `output`, KO and EN (offscreen render, nothing comes to the front)."""
    for lang in ("ko", "en"):
        api("SnapshotView", value=f"lang-{lang},/dev/null"); time.sleep(0.6)
        path = os.path.join(SHOTS, f"{tag}-{lang}.png")
        if os.path.exists(path): os.remove(path)
        s, t = api("SnapshotView", value=f"outputeditor:{output}:{h},{path}")
        if not tlib.poll(lambda: os.path.exists(path), bool, 6)[0]: print("shot failed", tag, lang, s, t, flush=True)
    api("SnapshotView", value="lang-en,/dev/null")

def norm(s): return re.sub(r"\s+", " ", s).strip()

def has_lines(cues, lines):
    """Every sent line appears, in order, in the cues (a roll-up cue may hold two lines)."""
    text = norm(" ".join(cues)); pos = 0
    for l in lines:
        i = text.find(norm(l), pos)
        if i < 0: return False
        pos = i + len(norm(l))
    return True

def newest(folder):
    f = sorted(glob.glob(os.path.join(D, folder, "*")), key=os.path.getmtime)
    return f[-1] if f else None

def wait_files_closed(t=8): time.sleep(t)

LINES = [("안녕하세요, 콘서트 후반부에 다시 오신 것을 환영합니다.", "Welcome back to the second half of tonight's concert."),
         ("다음 곡은 브람스입니다.", "The next piece is by Brahms, his Hungarian Dance No. 5."),
         ("감사합니다.", "Thank you — café, naïve, señor.")]
EXPECT = [LINES[0][1], LINES[1][1], "Thank you - café, naïve, señor."]   # 608: — becomes -, é ï ñ are in its character set

dw = lambda k, t, v: subprocess.run(["defaults", "write", B, k, "-" + t, str(v)])
dw("appLanguage", "string", "en"); dw("AppleLanguages", "array", "en")

# ---------------- phase 1: Korean speech, English translation ----------------
captions("ko-KR", "en")
project([recout("REC-TR"), recout("REC-KO", container="mp4", source="original"), recout("REC-OFF", container="mp4", cc=False),
         recout("REC-HEVC", codec="hevc"),
         {"kind": "stream", "name": "RTMP-LOOP", "proto": "rtmp", "platformID": "", "rtmpServer": f"rtmp://127.0.0.1:{RTMP_PORT}/live",
          "streamKey": "cc", "videoKbps": 4000, "ccEnabled": True, "ccSource": "translation"},
         {"kind": "stream", "name": "SRT-LOOP", "proto": "srt", "srtHost": "127.0.0.1", "srtPort": SRT_PORT, "srtMode": "caller",
          "videoKbps": 4000, "ccEnabled": True, "ccSource": "translation"}])
rtmp_file, srt_file = os.path.join(D, "rtmp-recv.flv"), os.path.join(D, "srt-recv.ts")
lis = [subprocess.Popen([FF, "-v", "error", "-y", "-listen", "1", "-i", f"rtmp://127.0.0.1:{RTMP_PORT}/live/cc", "-c", "copy", "-f", "flv", rtmp_file],
                        stdin=subprocess.DEVNULL),
       subprocess.Popen([FF, "-v", "error", "-y", "-i", f"srt://127.0.0.1:{SRT_PORT}?mode=listener", "-c", "copy", "-f", "mpegts", srt_file],
                        stdin=subprocess.DEVNULL)]
time.sleep(1)
if tlib.pid(): tlib.quit_app(); time.sleep(2)
tlib.launch(); time.sleep(2)
api("AddInput", value="Title|Logo"); time.sleep(1)
shot("05-captions-off", "REC-TR")             # Live Captions not running: grey note
shot("04-hevc", "REC-HEVC")                   # HEVC: switch locked, "H.264 only"
shot("09-cc-off", "REC-OFF")                  # switch off: nothing else shown
api("TestCaptionLine", value="clear")        # test mode: captions count as running from here
shot("06-stopped-ok", "REC-TR")               # ready, output stopped
shot("02-korean-original", "REC-KO")          # Korean original: warning
shot("10-stream-ready", "SRT-LOOP", 1000)      # stream editor (box layout), ready
api("StartRecording"); api("StartStreaming"); time.sleep(4)
for ko, en in LINES:
    s, t = api("TestCaptionLine", value=f"{ko}|{en}")
    print("line:", t, flush=True); time.sleep(3.5)
shot("01-running-rec", "REC-TR")              # running: "last line sent N s ago"
shot("07-running-stream", "RTMP-LOOP", 1000)
s, t = api("TestCaptionLine", value="clear"); time.sleep(1)
m = re.search(r"sent=(\d+);skipped=(\d+);pending=(.*)", t)
sent0, skip0 = int(m.group(1)), int(m.group(2))
pend = dict(x.split("=") for x in m.group(3).split(",") if "=" in x)
rec("E1 three lines sent, none skipped", sent0 == 3 and skip0 == 0, t)
rec("E2 no 608 queue on CC-off / HEVC / Korean-original outputs",
    pend.get("REC-OFF") == "-1" and pend.get("REC-HEVC") == "-1" and pend.get("REC-KO") not in (None, "-1"), str(pend))

# backlog: 12 long lines at once → captions never queue more than ~6 s; the rest are skipped
long = "This is a long finished line number {} that fills two full rows of the caption."
for i in range(12):
    s, t = api("TestCaptionLine", value=f"x|{long.format(i)}")
m = re.search(r"sent=(\d+);skipped=(\d+);pending=(.*)", t)
sent1, skip1 = int(m.group(1)), int(m.group(2))
pend = dict(x.split("=") for x in m.group(3).split(",") if "=" in x)
backlog = int(6.0 * 30000 / 1001)
mx = max(int(pend[k]) for k in ("REC-TR", "RTMP-LOOP", "SRT-LOOP"))
rec("E3 backlog over 6 s: later lines skipped", skip1 > skip0 and sent1 - sent0 < 12, f"sent +{sent1 - sent0}, skipped +{skip1 - skip0}")
rec("E4 queue stays near 6 s (≤ 6 s + one line)", mx <= backlog + 120, f"max pending {mx} pairs (6 s = {backlog})")
time.sleep(12)        # let the queue drain on air
api("StopStreaming"); api("StopRecording"); wait_files_closed()
st = tlib.state()
tlib.quit_app(); time.sleep(2)
for p in lis:
    try: p.wait(timeout=15)
    except subprocess.TimeoutExpired: p.terminate(); p.wait(5)

def check(tag, path, expect_lines, expect_cc):
    """expect_cc True: the lines read back; "padding": the CC channel is there (CC on) but carries no text;
    False: no caption data at all (the output is exactly as without the feature)."""
    if not path or not os.path.exists(path) or os.path.getsize(path) < 10000:
        rec(tag, False, f"no file {path}"); return
    cues, n = extract(path)
    if expect_cc:
        ok = has_lines(cues, expect_lines) and n > 0
        rec(tag, ok, f"{os.path.basename(path)}: {n} frames with CC; cues: {' / '.join(cues[:4])}")
    elif expect_cc == "padding":
        rec(tag, n > 0 and not cues, f"{os.path.basename(path)}: {n} frames with (empty) CC data, no text")
    else:
        rec(tag, n == 0 and not cues, f"{os.path.basename(path)}: {n} frames with CC")
    return cues

check("R1 recording (MOV, translation): lines read back as sent", newest("REC-TR"), EXPECT, True)
check("R2 recording (MP4, original = Korean): no text sent (608 can't carry it)", newest("REC-KO"), [], "padding")
check("R3 CC off: no caption data at all", newest("REC-OFF"), [], False)
check("R4 HEVC: no caption data (CC is H.264 only)", newest("REC-HEVC"), [], False)
check("S1 RTMP loopback: lines read back from the received stream", rtmp_file, EXPECT, True)
check("S2 SRT loopback: lines read back from the received stream", srt_file, EXPECT, True)

# ---------------- phase 2: English speech, original ----------------
captions("en-US", "")
project([recout("REC-EN", container="mp4", source="original"), recout("REC-TR2", source="translation")])
tlib.launch(); time.sleep(2)
api("TestCaptionLine", value="clear")
shot("03-translation-off", "REC-TR2")         # translation chosen, translation off: warning
shot("08-english-original", "REC-EN")         # English original: OK
api("StartRecording"); time.sleep(3)
s, t = api("TestCaptionLine", value="Good evening and welcome to the show."); time.sleep(3.5)
s, t2 = api("TestCaptionLine", value="Our first guest is on the line."); time.sleep(3.5)
api("TestCaptionLine", value="clear"); time.sleep(1)       # the reader writes a cue when the caption changes
api("StopRecording"); wait_files_closed()
tlib.quit_app(); time.sleep(2)
check("O1 original (English speech): spoken lines read back", newest("REC-EN"),
      ["Good evening and welcome to the show.", "Our first guest is on the line."], True)
check("O2 translation with translation off: no text sent", newest("REC-TR2"), [], "padding")

with open(OUT, "w") as f:
    f.write("| # | Check | Result | Detail |\n|---|---|---|---|\n")
    for n, ok, d in rows:
        f.write(f"| {n.split(' ', 1)[0]} | {n.split(' ', 1)[1]} | {'PASS' if ok else 'FAIL'} | {d.replace('|', '/')} |\n")
print(f"{sum(1 for r in rows if r[1])}/{len(rows)} passed")
sys.exit(0 if all(r[1] for r in rows) else 1)
