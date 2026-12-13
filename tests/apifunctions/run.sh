#!/bin/bash
# 2.9.5: docs/api/functions.json against the code (every function covered, typed fields in step) and its
# `state` paths against the keys /api/state really has (CompanionState.swift + APIState.swift).
#   bash tests/apifunctions/run.sh
set -e
cd "$(dirname "$0")/../.."
python3 -I scripts/gen-functions.py --check
python3 -I - <<'PY'
import json, re, sys
keys = set()
for f in ("Sources/App/Engine/CompanionState.swift", "Sources/App/Engine/APIState.swift"):
    src = open(f, encoding="utf-8").read()
    keys |= set(re.findall(r'd\["([A-Za-z]+)"\]', src))
    keys |= set(re.findall(r'ins\[k\]\["([A-Za-z]+)"\]', src))
    keys |= set(re.findall(r'"([A-Za-z]+)":', src))
bad = []
for e in json.load(open("docs/api/functions.json", encoding="utf-8")):
    for p in e["state"]:
        for part in p.split("."):
            if part != "*" and part not in keys:
                bad.append(f"{e['name']}: state path {p} ('{part}' is not in /api/state)")
for b in bad: print("  " + b)
print(f"apifunctions: state paths {'OK' if not bad else str(len(bad)) + ' unknown'}")
sys.exit(1 if bad else 0)
PY
