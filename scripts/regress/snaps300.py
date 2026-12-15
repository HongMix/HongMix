"""3.0.0: offscreen snapshots of every window/sheet with a SnapshotView hook, in one UI language.
Runs against the running HongMix TEST build (never starts or quits it).
  python3 scripts/regress/snaps300.py ko|en     -> $HONGMIX_REGRESS_SHOTS/<lang>/<name>.png
Windows a hook opens on screen (no file written) are captured by window id and closed again."""
import os, sys, time
import tlib
from tlib import api

LANG = sys.argv[1]
OUT = os.path.join(tlib.SHOTS, LANG)
os.makedirs(OUT, exist_ok=True)
# existing windows (2.9.x list) + 3.0.0 new / changed ones
NAMES = ("addinput cellpopup startup display general engine videosettings remote encoding outputformat audiodelay fxdelay "
         "replaysettings topbar banner talent replay datasources videocue multilayouts toolviewer multiview blackmagic hyperdeck "
         "videohub avsync audiomatrix colormatch auxmatrix stingers cleanup healthbanner "
         "datalinksetup datalink:popover:0 datalink:popover:1 datalink:desk gtimport virtualptz virtualptz-overview "
         "virtualptz-editor-tall virtualptz-create ccu ccularge ccusheet addinput:omt addinput:ndi rtmps me2settings "
         "me2multiview settingsview").split()

api("SnapshotView", value=f"lang-{LANG},{OUT}/lang.png", timeout=20)
time.sleep(2)
for n in NAMES:
    p = os.path.join(OUT, n.replace(":", "-") + ".png")
    before = {w["id"] for w in tlib.windows()}
    s, t = api("SnapshotView", value=f"{n},{p}", timeout=30)
    time.sleep(1.8)
    new = [w for w in tlib.windows() if w["id"] not in before]
    if os.path.exists(p):
        print("file", n, s, t[:60], flush=True)
    elif new:
        for w in new:
            tlib.shot(w["id"], p); api("CloseWindow", value=w["name"])
            print("win", n, w["name"], w["w"], w["h"], flush=True)
    else:
        print("NONE", n, s, t[:100], flush=True)
time.sleep(1)
for w in tlib.windows():
    if w["name"] != "HongMix" and w["name"]:
        api("CloseWindow", value=w["name"])
print("crashes", tlib.crashes(), "alive", tlib.alive())
