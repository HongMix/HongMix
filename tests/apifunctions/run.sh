#!/bin/bash
# 2.9.5: docs/api/functions.json against the code (every function covered, typed fields in step) and its
# `state` paths against the keys /api/state really has (CompanionState, APIState, MixEffectsAPI, CCUAPI), and no
# `case` label twice in one switch of APIFunctions.swift (the second would be dead code).
#   bash tests/apifunctions/run.sh
set -e
cd "$(dirname "$0")/../.."
python3 -I scripts/gen-functions.py --check
python3 -I tests/apifunctions/duplicate_cases.py
python3 -I - <<'PY'
import json, re, sys
keys = set()
for f in ("Sources/App/Engine/CompanionState.swift", "Sources/App/Engine/APIState.swift", "Sources/App/Engine/MixEffectsAPI.swift", "Sources/App/Engine/CCUAPI.swift"):
    src = open(f, encoding="utf-8").read()
    keys |= set(re.findall(r'd\["([A-Za-z][A-Za-z0-9]*)"\]', src))
    keys |= set(re.findall(r'ins\[k\]\["([A-Za-z][A-Za-z0-9]*)"\]', src))
    keys |= set(re.findall(r'"([A-Za-z][A-Za-z0-9]*)":', src))
bad = []
for e in json.load(open("docs/api/functions.json", encoding="utf-8")):
    for p in e["state"]:
        for part in p.split("."):
            if part != "*" and part not in keys:
                bad.append(f"{e['name']}: state path {p} ('{part}' is not in /api/state)")
# state JSON schema: the fields a Companion module relies on (2.9.5 spec); removing one fails here
required = ["version", "apiVersion", "program", "preview", "programKey", "previewKey", "overlays", "inputs", "number",
            "key", "title", "type", "state", "playing", "position", "duration", "loop", "muted", "volume", "meterL",
            "meterR", "tally", "transitions", "stingers", "stingerActive", "ftb", "recording", "streaming",
            "streamConnected", "external", "multiCorder", "replayRecording", "outputs", "error", "aux", "buses",
            "hyperdecks", "videohubs", "colorMatched", "masterMeterL", "masterMeterR"]
bad += [f"/api/state lacks '{k}'" for k in required if k not in keys]
for b in bad: print("  " + b)
print(f"apifunctions: state paths {'OK' if not bad else str(len(bad)) + ' unknown'}")
sys.exit(1 if bad else 0)
PY
