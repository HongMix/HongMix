#!/usr/bin/env python3
"""3.0.1 QC: start window recent projects, File › Open Recent (#140), red close button (#139).
Run with the QC copy (own bundle id) and HONGMIX_FAKE_HOME so the operator's settings and files are never touched.
Usage: qc_start301.py <evidence dir>   (writes <dir>/시작창-최근프로젝트 and <dir>/PR139-140)"""
import os, sys, time, json, subprocess, threading, unicodedata
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api

EV = sys.argv[1]
START = os.path.join(EV, "시작창-최근프로젝트"); PR = os.path.join(EV, "PR139-140")
os.makedirs(START, exist_ok=True); os.makedirs(PR, exist_ok=True)
HOME = os.environ["HONGMIX_FAKE_HOME"]
PROJ = os.path.join(HOME, "Projects"); os.makedirs(PROJ, exist_ok=True)
BUNDLE = tlib.BUNDLE
NAMES = ["2026 가을 정기 공연 실황 중계 — 본공연 2부 메인 스위처 (카메라 6대)",
         "Weekend Worship Live Stream – Main Sanctuary Multicam Setup v3",
         "연습",
         "Studio B Talk Show Pilot Episode with Remote Guests and Lower Thirds",
         "외장 디스크 프로젝트 (지금 없음)"]
paths = [os.path.join(PROJ, n + ".bmix") for n in NAMES]

def dw(key, typ, val): subprocess.run(["defaults", "write", BUNDLE, key, "-" + typ, str(val)])

def win(match):
    for w in tlib.windows():
        if any(m in (w.get("name") or "") for m in match): return w
    return None

def shot_win(match, path, wait=1.5):
    time.sleep(wait)
    w = win(match)
    return bool(w) and tlib.shot(w["id"], path), w

STARTW = ("시작 전 점검", "Pre-show")

# ---------- 1. projects saved through the app (recent list, time, thumbnail) ----------
for p in paths:
    if os.path.exists(p): os.remove(p)
dw("startupCheckShow", "bool", "false")
tlib.launch()
api("SetLanguage", value="ko")
media = tlib.MEDIA if hasattr(tlib, "MEDIA") else os.path.join(tlib.REPO, "build/stress/media")
api("AddInput", value="Video|" + os.path.join(media, "04_h264_1080p50_bars.mp4")); time.sleep(2)
api("AddInput", value="Title|LowerThird"); time.sleep(1)
api("CutDirect", input="1"); time.sleep(2)
for i, p in enumerate(paths):
    if i == 2: api("AddInput", value="Title|Logo"); time.sleep(1)
    if i == 3: api("CutDirect", input="2"); time.sleep(1.5)
    s, t = api("TestSaveProject", value=p)
    tlib.rec("Recent", f"save {i+1} through the app", s == 200 and os.path.exists(p), t)
    time.sleep(1.2)
time.sleep(2)
thumbs = os.path.join(HOME, "Library/Application Support/HongMix/RecentThumbs")
n_thumbs = len(os.listdir(thumbs)) if os.path.isdir(thumbs) else 0
tlib.rec("Recent", "program thumbnails written on save", n_thumbs >= 5, f"{n_thumbs} files")
os.rename(paths[4], paths[4] + ".gone")             # 'external drive unplugged'
dw("recentProjectsPinned", "string", paths[2])      # pin the short one: it must go on top
tlib.quit_app(); time.sleep(2)

# ---------- 2. start window at launch (KO), wide column ----------
dw("startupCheckShow", "bool", "true")
t0 = time.time(); tlib.launch(); launch_s = time.time() - t0
api("SetLanguage", value="ko"); api("CloseWindow", value="시작 전 점검"); time.sleep(1)
api("StartupCheck");
ok, w = shot_win(STARTW, os.path.join(START, "01-wide-ko.png"), 4)
tlib.rec("Start window", "KO wide (column on the right)", ok, w and f"{w['w']}x{w['h']}")
# ---------- 3. min / max window sizes ----------
api("ResizeWindow", value="760,560,시작 전 점검")
ok, w = shot_win(STARTW, os.path.join(START, "02-min-ko.png"), 2.5)
tlib.rec("Start window", "KO minimum size (strip on top)", ok, w and f"{w['w']}x{w['h']}")
api("ResizeWindow", value="1700,1050,시작 전 점검")
ok, w = shot_win(STARTW, os.path.join(START, "03-max-ko.png"), 2.5)
tlib.rec("Start window", "KO large size", ok, w and f"{w['w']}x{w['h']}")
api("CloseWindow", value="시작 전 점검"); time.sleep(1)
# ---------- 4. EN ----------
api("SetLanguage", value="en"); time.sleep(1.5); api("StartupCheck")
ok, w = shot_win(STARTW, os.path.join(START, "04-wide-en.png"), 4)
tlib.rec("Start window", "EN wide", ok, w and f"{w['w']}x{w['h']}")
api("ResizeWindow", value="760,560,Pre-show")
ok, w = shot_win(STARTW, os.path.join(START, "05-min-en.png"), 2.5)
tlib.rec("Start window", "EN minimum size", ok, w and f"{w['w']}x{w['h']}")
api("ResizeWindow", value="1160,700,Pre-show"); time.sleep(1)
# ---------- 5. buttons in the start window (UI audit: press every button there) ----------
ua = os.path.join(tlib.T, "ua-start-en.json")
s, t = api("UIAudit", value=f"{ua},press,Pre-show")
for _ in range(60):
    if os.path.exists(ua): break
    time.sleep(1)
time.sleep(1)
rows = json.load(open(ua)) if os.path.exists(ua) else []
dead = [r for r in rows if r.get("action") == "pressed" and not r.get("changed")]
tlib.rec("Start window", "EN: every button works", bool(rows) and not dead,
         f"{len(rows)} found · {sum(1 for r in rows if r.get('action')=='pressed')} pressed · dead: " + "; ".join(r['label'] for r in dead[:10]))
api("CloseWindow", value="Pre-show"); api("SetLanguage", value="ko"); time.sleep(1)

# ---------- 6. #140 File › Open Recent ----------
mb = os.path.join(tlib.T, "ua-start-menubar.json")
api("UIAudit", value=f"{mb},menubar"); time.sleep(1)
items = json.load(open(mb)) if os.path.exists(mb) else []
rec_items = [unicodedata.normalize("NFC", i["path"]) for i in items if "최근 프로젝트 열기" in unicodedata.normalize("NFC", i["path"])]
json.dump(rec_items, open(os.path.join(PR, "140-menu-items-ko.json"), "w"), ensure_ascii=False, indent=1)
tlib.rec("#140", "Open Recent lists the projects, pinned included, missing file left out",
         any("연습" in p for p in rec_items) and not any("지금 없음" in p for p in rec_items), f"{len(rec_items)} items")
LOG = lambda: open(sorted(__import__("glob").glob(os.path.join(HOME, "Library/Logs/HongMix/*.log")))[-1]).read()
n0 = LOG().count("Project opened: ")
s, t = api("TestMenu", value=f"파일/최근 프로젝트 열기/{NAMES[1]}"); time.sleep(2)
tlib.rec("#140", "menu item opens the project", s == 200 and LOG().count("Project opened: ") == n0 + 1 and "Weekend Worship" in LOG().split("Project opened: ")[-1][:200], t)

# ---------- 7. open while an output runs → asks first (window shot; the alert blocks the app's main thread,
#            so it is answered by quitting the test app at the end — it never reaches the operator's setup) ----------
api("StartRecording"); time.sleep(3)
th = threading.Thread(target=lambda: api("TestOpenProject", value=paths[0], timeout=15), daemon=True); th.start()
alert = None
for _ in range(30):
    alert = next((w for w in tlib.windows() if w["name"] == "" and w["w"] < 600), None)
    if alert: break
    time.sleep(0.2)
if alert: time.sleep(0.4); tlib.shot(alert["id"], os.path.join(PR, "open-while-recording-asks-ko.png"))
time.sleep(4)
still = bool(next((w for w in tlib.windows() if w["name"] == "" and w["w"] < 600), None))
tlib.rec("Open while on air", "asks before opening and waits for the operator", bool(alert) and still, "alert shown, still waiting after 4 s")
[subprocess.run(["kill", "-9", str(p)]) for p in tlib.ours_only()]; time.sleep(3)

# ---------- 8. #139 red close button ----------
dw("startupCheckShow", "bool", "false"); dw("closeButtonQuits", "bool", "false")
tlib.launch(); api("SetLanguage", value="ko")
api("StartRecording"); time.sleep(3)
s, t = api("TestCloseButton"); time.sleep(2)
names = [w.get("name") for w in tlib.windows()]
st = tlib.state()
tlib.rec("#139", "default: red button hides the switcher; app and recording go on",
         s == 200 and "HongMix" not in names and "<recording>True" in st, f"windows now: {names}")
s, t = api("TestReopen"); time.sleep(1.5)
w = win(("HongMix",))
tlib.rec("#139", "Dock click brings the switcher back", t == "shown" and bool(w), t)
if w: tlib.shot(w["id"], os.path.join(PR, "139-back-after-dock-ko.png"))
dw("closeButtonQuits", "bool", "true"); time.sleep(1)
api("TestCloseButton"); time.sleep(2.5)
wl = json.loads(subprocess.run([tlib.T + "/winlist", str(tlib.ours_only()[0])], capture_output=True, text=True).stdout or "[]")
sheet = next((x for x in wl if x["name"] == "" and 200 < x["w"] < 700 and x["onscreen"]), None)
if sheet: tlib.shot(sheet["id"], os.path.join(PR, "139-quit-asks-while-recording-ko.png"))
api("DismissSheet", value="2"); time.sleep(1.5)
tlib.rec("#139", "option on + recording: asks (floating question), app and recording keep going until answered",
         bool(sheet) and bool(tlib.pid()) and "<recording>True" in tlib.state() and "Quit asked while outputs run" in LOG(), "question window shown")
api("StopRecording"); time.sleep(3)
auto = os.path.join(HOME, "Library/Application Support/HongMix/last-session.bmix")
m0 = os.path.getmtime(auto) if os.path.exists(auto) else 0
time.sleep(1.2)
api("TestCloseButton")
for _ in range(40):
    if not tlib.pid(): break
    time.sleep(0.5)
m1 = os.path.getmtime(auto) if os.path.exists(auto) else 0
tlib.rec("#139", "option on, nothing running: quits like ⌘Q and saves the session", not tlib.pid() and m1 > m0, f"autosave {m0:.0f}→{m1:.0f}")
dw("closeButtonQuits", "bool", "false")
print("launch seconds (start window on):", round(launch_s, 1))
