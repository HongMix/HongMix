"""3.0.1 QC "no dummy buttons": opens every tool window, presses each safe button (in-app UIAudit hook) and writes
a window × button table. python3 scripts/regress/uiaudit.py ko|en  — needs a running TEST build."""
import json, os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api

lang = sys.argv[1] if len(sys.argv) > 1 else "ko"
W = ["rundown", "replay", "scopes", "datasources", "scripts", "audiomixer", "prompter", "talentcue", "videocue",
     "multilayouts", "multiview", "ptz", "statistics", "titledesk", "audioplayer", "virtualptz", "toolviewer", "me2",
     "avsync", "remotestudio", "macros"]          # videohub / hyperdeck / ccu: device windows — listed, never pressed (no real gear)
api("SetLanguage", value=lang); time.sleep(1.5)
rows = []
for w in W + ["main"]:
    if w != "main":
        api("OpenWindow", value=w); time.sleep(1.5)
    o = os.path.join(tlib.T, f"ua-{lang}-{w}.json")
    if os.path.exists(o): os.remove(o)
    only = "HongMix" if w == "main" else None
    api("UIAudit", value=f"{o},press," + ("HongMix" if w == "main" else w))
    for _ in range(600):
        if os.path.exists(o) or not tlib.alive(): break
        time.sleep(0.5)
    items = []
    for _ in range(40):      # the app may still be writing the file
        try: items = json.load(open(o)); break
        except (OSError, ValueError): time.sleep(0.25)
    if w == "main": items = [i for i in items if i["window"] == "HongMix"]
    rows += items
    if w != "main": api("CloseWindow", value=w); time.sleep(0.5)
    if not tlib.alive():
        tlib.rec("UI audit", f"{lang} {w}: app alive", False, tlib.crashes()); break
pressed = [r for r in rows if r["action"] == "pressed"]
dead = [r for r in pressed if not r["changed"] and r["label"] not in ("", )]
tlib.rec("UI audit", f"{lang}: buttons pressed, none dead", not dead,
         f"{len(rows)} found · {len(pressed)} pressed · {len(dead)} no visible change: " + "; ".join(f"{r['window']}/{r['label']}" for r in dead[:15]))
json.dump(rows, open(os.path.join(tlib.T, f"ua-{lang}.json"), "w"), ensure_ascii=False, indent=1)
# menu bar: every item has an action or a submenu (nothing is invoked)
mb = os.path.join(tlib.T, f"ua-{lang}-menubar.json")
s, t = api("UIAudit", value=f"{mb},menubar")
items = json.load(open(mb)) if os.path.exists(mb) else []
tlib.rec("UI audit", f"{lang}: menu bar items all wired", s == 200 and items and not any(i["dead"] and i["enabled"] for i in items),
         f"{len(items)} items · " + f"{sum(1 for i in items if not i['enabled'])} disabled now · " + ("; ".join(i["path"] for i in items if i["dead"] and i["enabled"]) or "0 dead"))
print("crashes:", tlib.crashes())
