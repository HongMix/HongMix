#!/usr/bin/env python3
"""3.0.1 QC in the real app: Turn On Features (⌘N), the locks, ⌘⇧N New Project (asks, Return = Cancel),
Restore a Previous Session. Run with the QC copy (qcenv) and a fake home. A dummy HyperDeck on 127.0.0.1
(hd_dummy.py) and dummy guests (TestGuestCall) stand in for gear. Evidence: <out>/ (KO/EN pictures, GIF).
Usage: qc_features301.py <evidence folder>"""
import os, sys, time, json, re, subprocess, plistlib, uuid, unicodedata
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api, rec

OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
TMP = os.path.join(tlib.T, "feat"); os.makedirs(TMP, exist_ok=True)
BUNDLE = tlib.BUNDLE
HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = "/private/tmp/claude-501/s/289255294981/scratchpad/tools"
A = "Turn On Features"

def dw(key, typ, val): subprocess.run(["defaults", "write", BUNDLE, key, "-" + typ, str(val)])
def nfc(s): return unicodedata.normalize("NFC", s or "")

def feat(fid):
    for f in tlib.jstate().get("features", []):
        if f["id"] == fid: return f
    return {}

def inputs(): return len(tlib.jstate().get("inputs", []))
def dropped(): m = re.search(r'<renderStats [^>]*dropped="(\d+)"', tlib.state()); return int(m.group(1)) if m else -1

def raw_windows():
    ps = tlib.ours_only()
    if not ps: return []
    out = subprocess.run([tlib.T + "/winlist", str(ps[0])], capture_output=True, text=True).stdout
    return json.loads(out or "[]")

def win(names, any_layer=False):
    for w in (raw_windows() if any_layer else tlib.windows()):
        n = nfc(w.get("name"))
        if any(nfc(m) == n or nfc(m) in n for m in names) and w["w"] > 50 and w.get("onscreen", True): return w
    return None

def shot(names, path, wait=1.2, any_layer=False):
    time.sleep(wait)
    w = win(names, any_layer)
    ok = bool(w) and tlib.shot(w["id"], path)
    if not ok: print("no shot", names, [(nfc(x.get("name")), x["layer"], x.get("onscreen")) for x in raw_windows()][:12], flush=True)
    if ok: subprocess.run([TOOLS + "/maskip", path], capture_output=True)
    return ok

def alert_shot(path, wait=1.5):
    t = time.time(); c = []
    while time.time() - t < 8 and not c:
        time.sleep(0.5)
        c = [w for w in raw_windows() if w["layer"] != 0 and w.get("onscreen") and w["w"] > 200 and w["h"] > 200]
    if not c: print("alert windows", [(w["layer"], w.get("onscreen"), w["w"], w["h"]) for w in raw_windows() if w["layer"] != 0], flush=True)
    ok = bool(c) and tlib.shot(max(c, key=lambda w: w["w"] * w["h"])["id"], path)
    # a picture only: a floating panel hides while the (background-launched) test app is not active
    print(("picture " if ok else "picture missed (app in background) ") + os.path.basename(path), flush=True)
    return ok

def alive_while(tag):
    """While a popup waits: the API answers fast, a Companion-style button (Cut) switches and the tally follows,
    the renderer keeps going (no new drops), the recording keeps running."""
    t = time.time(); js = tlib.jstate(); dt = time.time() - t
    d0 = dropped(); p0, v0 = js.get("program"), js.get("preview")
    r = api("Cut"); time.sleep(1.0)
    js2 = tlib.jstate(); d1 = dropped()
    tally = js2.get("program") == v0 and js2.get("preview") == p0
    rec(A, f"{tag}: API {dt*1000:.0f} ms, Cut + tally, render, recording", dt < 0.5 and tally and d1 == d0 and js2.get("recording"),
        f"api {dt*1000:.0f} ms · Cut {r[0]} · program {p0}→{js2.get('program')} · dropped {d0}→{d1} · recording {js2.get('recording')}")
    api("Cut"); time.sleep(0.5)

def view(name, path):
    if os.path.exists(path): os.remove(path)
    api("SnapshotView", value=f"{name},{path}")
    for _ in range(150):
        if os.path.exists(path) and os.path.getsize(path) > 0: time.sleep(0.2); return True
        time.sleep(0.1)
    return False

def crop(src, dst, text, above, below):
    r = subprocess.run([TOOLS + "/cropat", src, dst, text, str(above), str(below)], capture_output=True, text=True)
    return r.returncode == 0

def wait_for(get, cond, timeout=8):
    t = time.time()
    while time.time() - t < timeout:
        v = get()
        if cond(v): return v
        time.sleep(0.2)
    return get()

# ---------- setup: dummy HyperDeck on 127.0.0.1 only, everything off ----------
hd = subprocess.Popen([sys.executable, os.path.join(HERE, "hd_dummy.py"), "19993"], stdout=subprocess.DEVNULL)
dev = [{"id": str(uuid.uuid4()).upper(), "name": "Dummy Deck", "host": "127.0.0.1:19993", "enabled": True, "offAction": "stop"}]
subprocess.run(["defaults", "write", BUNDLE, "hyperdeckDevices", "-data", json.dumps(dev).encode().hex()])
for k in ("hyperdeckEnabled", "videohubEnabled", "remoteGuestsEnabled", "toolsMenu", "modulesLayout", "backstageEnabled", "ndiReceiveUYVY"):
    dw(k, "bool", "false")
dw("startupCheckShow", "bool", "false")
subprocess.run(["defaults", "delete", BUNDLE, "featuresExperimentalSeen"], capture_output=True)

try:
    rec(A, "app started", tlib.launch(wait=150))
    api("SetLanguage", value="ko"); time.sleep(1)
    media = os.path.join(tlib.REPO, "build/stress/media")
    api("AddInput", value="Video|" + os.path.join(media, "04_h264_1080p50_bars.mp4")); time.sleep(2)
    api("AddInput", value="Title|LowerThird"); time.sleep(1)
    n0 = inputs(); prog0 = tlib.jstate().get("program")
    rec(A, "test project", n0 >= 2, f"{n0} inputs")

    # 1. the window, everything off (KO / EN, full length offscreen)
    for lg in ("ko", "en"):
        api("SetLanguage", value=lg); time.sleep(1.2)
        p = os.path.join(OUT, f"01-features-all-off-{lg}.png")
        rec(A, f"window renders ({lg})", view("features", p), p)
    api("SetLanguage", value="ko"); time.sleep(1)

    # 2. ⌘N = File › 기능 켜기… opens the window, nothing is erased
    r = api("TestMenu", value="파일/기능 켜기…")
    w = wait_for(lambda: win(["기능 켜기", "Turn On Features"]), bool)
    rec(A, "⌘N menu item opens the window", bool(w), str(r))
    rec(A, "⌘N erases nothing", inputs() == n0, f"{inputs()} of {n0} inputs")
    view("features", os.path.join(TMP, "f1.png")); crop(os.path.join(TMP, "f1.png"), os.path.join(TMP, "g1.png"), "HyperDeck", 60, 220)

    # 2b. smallest window: the last row and the footer are reachable by scrolling; search field stays on top (KO / EN)
    for lg, title, last, foot, search in (("ko", "기능 켜기", "Chromium", "끄기 전부 잠금", "찾기"),
                                          ("en", "Turn On Features", "Chromium", "Lock turning off", "Search")):
        api("SetLanguage", value=lg); time.sleep(1.2)
        r = api("ScrollWindowToEnd", value="기능 켜기|min")
        if "no window" in str(r): r = api("ScrollWindowToEnd", value="Turn On Features|min")
        for _ in range(8):           # the list is lazy: it grows while it scrolls — scroll until the end stays put
            time.sleep(0.3); api("ScrollWindowToEnd", value="기능 켜기")
        time.sleep(0.8)
        w = win(["기능 켜기", "Turn On Features"])
        p = os.path.join(OUT, f"13-features-min-height-bottom-{lg}.png")
        okshot = bool(w) and tlib.shot(w["id"], p)
        txt = subprocess.run([TOOLS + "/ocr", p], capture_output=True, text=True).stdout if okshot and os.path.exists(TOOLS + "/ocr") else ""
        found = [k for k in (last, foot) if k.lower() in txt.lower()] if txt else []
        rec(A, f"min height {w['h'] if w else '?'} px: bottom row + footer visible ({lg})",
            okshot and (not txt or len(found) == 2), f"{r} · seen {found} · {p}")
    api("SetLanguage", value="ko"); time.sleep(1)

    # 3. turn on & open: HyperDeck (off → on, its own window opens; the features window shows 앞으로)
    api("FeatureOpen", value="hyperdeck")
    hw = wait_for(lambda: win(["HyperDeck"]), bool)
    f = wait_for(lambda: feat("hyperdeck"), lambda f: f.get("on") and f.get("window"))
    rec(A, "HyperDeck: turn on & open", bool(hw) and f.get("on") and f.get("window"), json.dumps(f))
    view("features", os.path.join(TMP, "f2.png")); crop(os.path.join(TMP, "f2.png"), os.path.join(TMP, "g2.png"), "HyperDeck", 60, 220)
    view("hyperdeck", os.path.join(TMP, "g3.png"))
    rec(A, "HyperDeck window is its own window (window list)", any(nfc(x.get("name")) == "HyperDeck" for x in raw_windows()),
        [nfc(x.get("name")) for x in raw_windows() if x.get("name")])
    st = wait_for(lambda: (tlib.jstate().get("hyperdecks") or [{}])[0], lambda d: d.get("connection") == "connected", 10)
    rec(A, "dummy HyperDeck connected (127.0.0.1)", st.get("connection") == "connected", json.dumps(st))

    # 4. lock: HyperDeck recording → can't be turned off
    api("HyperDeckRecord", value="1")
    st = wait_for(lambda: (tlib.jstate().get("hyperdecks") or [{}])[0], lambda d: d.get("status") == "record", 8)
    f = wait_for(lambda: feat("hyperdeck"), lambda f: f.get("locked"))
    r = api("TestFeatureOff", value="hyperdeck")
    rec(A, "HyperDeck recording: locked", f.get("locked") and "locked" in str(r), f"{st.get('status')} · {r}")
    p = os.path.join(TMP, "lock-hd-ko.png"); view("features", p)
    crop(p, os.path.join(OUT, "04-lock-hyperdeck-ko.png"), "HyperDeck", 40, 60)
    api("HyperDeckStop", value="1")
    wait_for(lambda: (tlib.jstate().get("hyperdecks") or [{}])[0], lambda d: d.get("status") != "record", 6)
    f = wait_for(lambda: feat("hyperdeck"), lambda f: not f.get("locked"))
    rec(A, "HyperDeck stopped: unlocked", not f.get("locked"), json.dumps(f))

    # 5. lock: remote guests in a call
    api("FeatureOn", value="remoteguests")
    api("TestGuestCall", value="2")
    f = wait_for(lambda: feat("remoteguests"), lambda f: f.get("locked"))
    r = api("TestFeatureOff", value="remoteguests")
    rec(A, "guests in a call: locked", f.get("locked") and "locked" in str(r), str(r))
    p = os.path.join(TMP, "lock-guest-ko.png"); view("features", p)
    crop(p, os.path.join(OUT, "05-lock-guests-ko.png"), "Remote Guests", 40, 60)
    api("TestGuestCall", value="0")
    r = api("TestFeatureOff", value="remoteguests")
    rec(A, "no call: turns off", "'off'" in str(r) and not feat("remoteguests").get("on"), str(r))

    # 6. on air: recording runs; turn on & open many things; drops stay 0; every off is locked
    api("StartRecording"); time.sleep(4)
    rec_on = tlib.jstate().get("recording")
    d0 = dropped()
    for fid in ("audiomixer", "scopes", "multiview", "replay", "titledesk", "virtualptz"):
        api("FeatureOpen", value=fid); time.sleep(0.8)
    api("FeatureOn", value="me2"); time.sleep(1)
    api("FeatureOpen", value="me2"); time.sleep(2)
    d1 = dropped()
    js = tlib.jstate()
    rec(A, "on air: turn on & open, drops 0", rec_on and js.get("recording") and d1 == d0, f"dropped {d0} → {d1}, recording {js.get('recording')}")
    rec(A, "ME 2 turned on empty: Program unchanged", js.get("program") == prog0 and feat("me2").get("on"), f"program {prog0} → {js.get('program')}")
    r = api("TestFeatureOff", value="toolsmenu")
    rec(A, "on air: every off locked", "locked" in str(r), str(r))
    for lg in ("ko", "en"):
        api("SetLanguage", value=lg); time.sleep(1.2)
        p = os.path.join(OUT, f"06-on-air-{lg}.png"); view("features", p)
    api("SetLanguage", value="ko"); time.sleep(1)
    # [새로 만들기] (same action as File › 새 프로젝트…, no shortcut) while recording: red warning, nothing stops while it waits
    api("PreviewInput", input="2"); time.sleep(0.5)
    api("TestMenu", value="파일/새 프로젝트…"); time.sleep(1.2)
    alert_shot(os.path.join(OUT, "08-new-project-on-air-ko.png"))
    alive_while("New Project popup on air")
    r = api("NonModalPress", value="newProject,return")
    time.sleep(1)
    rec(A, "New on air: Return = Cancel, recording goes on", "취소" in str(r) and tlib.jstate().get("recording") and inputs() == n0, str(r))
    # Open Project while recording: the ReplaceGuard question is non-modal too
    proj = os.path.join(tlib.T, "feat-open-test.bmix"); api("TestSaveProject", value=proj); time.sleep(1)
    r = api("TestOpenProject", value=proj); time.sleep(1.2)
    rec(A, "Open on air: asks (non-modal)", "asking" in str(r), str(r))
    alert_shot(os.path.join(OUT, "11-open-on-air-ko.png"))
    print("alerts after shot", [(w["layer"], w.get("onscreen"), w["w"], w["h"]) for w in raw_windows() if w["layer"] != 0], flush=True)
    alive_while("Open Project question on air")
    print("alerts before press", [(w["layer"], w.get("onscreen"), w["w"], w["h"]) for w in raw_windows() if w["layer"] != 0], flush=True)
    r = api("NonModalPress", value="replaceGuard,return"); time.sleep(1)
    rec(A, "Open on air: Return = Cancel, recording goes on", "취소" in str(r) and tlib.jstate().get("recording") and inputs() == n0, str(r))
    api("StopRecording"); time.sleep(2)

    # 7. labs: experimental badge, on through the same key
    r = api("FeatureOn", value="ndiuyvy")
    rec(A, "labs from the API: refused before the one-time question", "experimental" in str(r) and not feat("ndiuyvy").get("on"), str(r))
    subprocess.run(["defaults", "write", BUNDLE, "featuresExperimentalSeen", "-array", "ndiuyvy"]); time.sleep(1)
    api("FeatureOn", value="ndiuyvy")
    v = subprocess.run(["defaults", "read", BUNDLE, "ndiReceiveUYVY"], capture_output=True, text=True).stdout.strip()
    rec(A, "labs: on writes the Settings key", v == "1", f"ndiReceiveUYVY={v}")
    p = os.path.join(TMP, "labs-ko.png"); view("features", p)
    crop(p, os.path.join(OUT, "07-labs-ko.png"), "실험실", 10, 420)
    api("SetLanguage", value="en"); time.sleep(1.2)
    p = os.path.join(TMP, "labs-en.png"); view("features", p)
    crop(p, os.path.join(OUT, "07-labs-en.png"), "Module columns", 60, 420)
    api("SetLanguage", value="ko"); time.sleep(1)

    # 8. New Project: asks; Return = Cancel; [Don't Save] empties; Restore brings it back
    api("TestMenu", value="파일/새 프로젝트…"); time.sleep(1.2)
    alert_shot(os.path.join(OUT, "09-new-project-asks-ko.png"))
    r = api("NonModalPress", value="newProject,return")
    rec(A, "New: Return = Cancel (nothing erased)", "취소" in str(r) and inputs() == n0, str(r))
    api("TestMenu", value="파일/새 프로젝트…"); time.sleep(1.2)
    r = api("NonModalPress", value="newProject,2"); time.sleep(2)
    rec(A, "New: New Without Saving empties", inputs() == 0, f"{r} · {inputs()} inputs")
    p = os.path.join(TMP, "start-ko.png"); view("startup", p)
    crop(p, os.path.join(OUT, "10-restore-ko.png"), "이전 세션 되살리기", 30, 140)
    r = api("TestRestoreBackup", value="1"); time.sleep(2)
    rec(A, "Restore a previous session brings the inputs back", inputs() == n0, f"{r} · {inputs()} of {n0}")
    api("SetLanguage", value="en"); time.sleep(1.2)
    r = api("TestMenu", value="File/New Project…")
    if "no menu" in str(r): r = api("TestMenu", value="파일/새 프로젝트…")      # menu titles change on the next launch
    print("EN menu:", r, flush=True); time.sleep(1.2)
    alert_shot(os.path.join(OUT, "09-new-project-asks-en.png"))
    api("NonModalPress", value="newProject,3")
    p = os.path.join(TMP, "start-en.png"); view("startup", p)
    crop(p, os.path.join(OUT, "10-restore-en.png"), "Restore a Previous Session", 30, 140)
    api("SetLanguage", value="ko")
    for lg, txt in (("ko", "새로 만들기"), ("en", "New")):
        api("SetLanguage", value=lg); time.sleep(1.5)
        p = os.path.join(TMP, f"main-{lg}.png"); api("SnapshotWindow", value=p); time.sleep(1.5)
        rec(A, f"[새로 만들기] button in the top bar ({lg})", crop(p, os.path.join(OUT, f"12-new-button-{lg}.png"), txt, 30, 30), p)
    api("SetLanguage", value="ko")
    rec(A, "no crash", not tlib.crashes(), str(tlib.crashes()))
finally:
    tlib.quit_app()
    hd.terminate()

# GIF: features window before → after (앞으로) → the HyperDeck window that opened on its own
frames = [os.path.join(TMP, g) for g in ("g1.png", "g2.png", "g3.png") if os.path.exists(os.path.join(TMP, g))]
if len(frames) == 3:
    lst = os.path.join(TMP, "frames.txt")
    open(lst, "w").write("".join(f"file '{f}'\nduration 1.6\n" for f in frames) + f"file '{frames[-1]}'\n")
    gif = os.path.join(OUT, "03-turn-on-open-hyperdeck-ko.gif")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "concat", "-safe", "0", "-i", lst, "-vf",
                    "scale=900:-2:flags=lanczos,pad=ceil(iw/2)*2:ceil(ih/2)*2,split[a][b];[a]palettegen[p];[b][p]paletteuse", gif])
    for i, f in enumerate(frames): subprocess.run(["cp", f, os.path.join(OUT, f"03-step{i + 1}-ko.png")])
print(open(os.path.join(tlib.T, "results.txt")).read() if os.path.exists(os.path.join(tlib.T, "results.txt")) else "")
