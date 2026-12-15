"""3.0.0 release screenshots (KO or EN) on the running HongMix TEST build, test media only, never the operator's screen.
  python3 scripts/regress/shoot300.py setup        # once: inputs, data links, ME 2 on, CCU test camera (loopback)
  python3 scripts/regress/shoot300.py ko|en        # -> $HONGMIX_REGRESS_SHOTS/<lang>/NN-name-<lang>.png
Offscreen hooks (SnapshotView) where they exist; tool windows with live pictures are opened with OpenWindow and
captured by window id (screencapture -l, no focus change), then closed."""
import os, re, sys, time
import tlib
from tlib import api, MEDIA

tlib.ours_only()
arg = sys.argv[1]

def num(title):
    m = re.search(rf'number="(\d+)" type="[^"]*" title="{re.escape(title)}"', tlib.state())
    return m.group(1) if m else None

if arg == "setup":
    for v in (f"Video|{MEDIA}/01_h264_1080p2997_stereo48k.mp4", f"Video|{MEDIA}/05_hevc_2160p30.mp4",
              f"Video|{MEDIA}/04_h264_1080p50_bars.mp4", "Title|", "Colour|#2D5A88"):
        print(v, api("AddInput", value=v)[0])
    time.sleep(3)
    for c in ("01_h264_1080p2997_stereo48k.mp4", "05_hevc_2160p30.mp4", "04_h264_1080p50_bars.mp4"):
        api("LoopOn", input=c); api("Play", input=c)
    print("datalink", api("SnapshotView", value="datalinksetup,/dev/null")[1][:40])
    print("vptz", api("VirtualPTZCreate", input="05_hevc_2160p30.mp4", value="Wide,Left,Right,start=center")[1][:40])
    time.sleep(2)
    l, r = num("Left"), num("Right")
    if l: api("VirtualPTZSetBox", input=l, value="0.05,0.2,0.45")
    if r: api("VirtualPTZSetBox", input=r, value="0.5,0.25,0.4")
    cam = num("Colour")
    print("ccu", api("CCUSetCamera", input=cam, value="blackmagic,127.0.0.1,9")[1][:40], api("CCUSelect", input=cam)[1][:30])
    print("me2", api("ME2On")[1][:40])
    api("PreviewInput", input="05_hevc_2160p30.mp4"); api("CutDirect", input="01_h264_1080p2997_stereo48k.mp4")
    sys.exit(0)

LANG = arg
OUT = os.path.join(tlib.SHOTS, LANG); os.makedirs(OUT, exist_ok=True)
api("SnapshotView", value=f"lang-{LANG},{OUT}/lang.png", timeout=20); time.sleep(3)

ONLY = set(os.environ.get("SHOOT_ONLY", "").split(",")) - {""}   # e.g. SHOOT_ONLY=08,17 retakes just those

def hook(nn, name, hookname):
    if ONLY and nn not in ONLY: return
    p = os.path.join(OUT, f"{nn}-{name}-{LANG}.png")
    s, t = api("SnapshotView", value=f"{hookname},{p}", timeout=30); time.sleep(2.5)
    print(("ok " if os.path.exists(p) else "MISSING ") + p, s, t[:60], flush=True)

def window(nn, name, wid, settle=4, size=None):
    if ONLY and nn not in ONLY: return
    p = os.path.join(OUT, f"{nn}-{name}-{LANG}.png")
    api("CloseWindow", value=wid); time.sleep(1)   # a window left open would not show up as "new"
    before = {w["id"] for w in tlib.windows()}
    api("OpenWindow", value=wid); time.sleep(settle)
    if size: api("ResizeWindow", value=size); time.sleep(1.5)
    new = [w for w in tlib.windows() if w["id"] not in before]
    if not new:
        print("NO WINDOW", wid, flush=True); return
    # the main window can be re-created (new id) after a language switch: skip it
    others = [w for w in new if w["name"] != "HongMix"]
    w = max(others or new, key=lambda w: w["w"] * w["h"])
    tlib.shot(w["id"], p)
    print(("ok " if os.path.exists(p) else "MISSING ") + p, w["name"], w["w"], w["h"], flush=True)
    api("CloseWindow", value=wid); time.sleep(1)

# ME 2
hook("01", "me2-settings", "me2settings")
window("02", "me2-window", "me2")
hook("03", "me2-multiview", "me2multiview")
# CCU v7
api("SnapshotView", value="ccu-shown:on,/dev/null")   # draw the CCU picture although the window is covered
window("05", "ccu-panel", "ccu", settle=5)
api("SnapshotView", value="ccu-shown:off,/dev/null")
hook("06", "ccu-connection", "ccusheet")
# data links: a frozen on-air title with a row waiting ("Apply now")
t = num("Players") or None
title = re.search(r'number="(\d+)" type="GT"', tlib.state())
hook("07", "data-link-popover", "datalink:popover:0")
if title:
    api("DataSourceSelectRow", value="Players,1"); api("DataSourceFreezeOn", value="Players")
    api("CutDirect", input=title.group(1)); time.sleep(1); api("DataSourceNextRow", value="Players"); time.sleep(2)
window("08", "data-title-desk-next-row", "titledesk", settle=5)   # frozen on-air title, "Next: row N" chip
if title:
    api("DataSourceFreezeOff", value="Players"); api("CutDirect", input="01_h264_1080p2997_stereo48k.mp4")
hook("09", "gt-import", "gtimport")
# Virtual PTZ (live picture from the 4K test clip)
window("10", "vptz-editor", "virtualptz", settle=5)
hook("11", "vptz-overview", "virtualptz-overview")
hook("12", "vptz-create", "virtualptz-create")
# streaming, audio, OMT, replay
hook("13", "rtmps-verify-tls", "rtmps")
hook("14", "engine-lip-sync", "engine")
hook("15", "omt-install-help", "addinput:omt-missing")
hook("16", "replay-to-program", "replay")   # Replay window: Cut/Mix/Wipe/Stinger into Program
window("17", "audio-player", "audioplayer", settle=4)
print("crashes", tlib.crashes(), "alive", tlib.alive())
