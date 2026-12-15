"""3.0.1 close-ups of Data Sources › Find Path (JSON / RSS / Excel), KO and EN, by window id (no focus change).
  python3 scripts/regress/shoot_finder.py OUTDIR   — needs dummy.py make and a running TEST build."""
import os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib, dummy
from tlib import api

S = sys.argv[1]
for lang in ("ko", "en"):
    api("SetLanguage", value=lang); time.sleep(1.5)
    for f, tag, path in (("nested.json", "json", "data.games"), ("feed.rss", "rss", "channel/item"), ("book.xlsx", "xlsx", "Scores")):
        n = "Scores " + tag.upper()
        api("DataSourceRemove", value=n); api("DataSourceAdd", value=f"{n},{dummy.D}/{f}")
        api("DataSourceSet", value=f"{n},path,{path}"); time.sleep(1.2)
        api("DataSourceFindPath", value=n); time.sleep(2.5)
        for w in tlib.windows():
            if w["name"] == "Data Sources": tlib.shot(w["id"], f"{S}/finder-{tag}-{lang}.png")
        api("CloseWindow", value="datasources"); time.sleep(1); api("DataSourceRemove", value=n)
api("SetLanguage", value="ko")
