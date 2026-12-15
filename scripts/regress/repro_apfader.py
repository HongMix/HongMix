"""3.0.1 regression check: Audio Player window open + 'Audio Player' strip + language switch must not hang the
main thread (2.9.6–3.0.1 (252): the fader hint re-rendered itself forever). Needs a running TEST build.
  python3 scripts/regress/repro_apfader.py <folder of audio files>"""
import json, os, sys, time, urllib.request
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlib
from tlib import api, rec

def hangs():
    try:
        with urllib.request.urlopen("http://127.0.0.1:8088/api/ping-bg", timeout=5) as r:
            return json.loads(r.read())["mainHangs"]
    except Exception as e:
        return {"error": str(e)}

api("AudioPlayerAdd", value=sys.argv[1]); time.sleep(1.5)
api("AudioPlayerPlayPause"); time.sleep(2); api("AudioPlayerStop"); time.sleep(1)
api("OpenWindow", value="audioplayer"); time.sleep(2)
for lang in ("en", "ko", "en", "ko"):
    api("SetLanguage", value=lang, timeout=20); time.sleep(3)
h = hangs()
ok = isinstance(h, dict) and not h.get("hungNow") and h.get("mainLagMs", 0) < 2000
rec("Audio Player (3.0.1 fix)", "window open + language switch: main thread not stuck", ok, h)
api("CloseWindow", value="audioplayer")
