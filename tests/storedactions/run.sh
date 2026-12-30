#!/bin/bash
# Stored actions: what runs from triggers, rundown items, schedules, scripts, shortcuts and MIDI, and that everything offered runs.
#   bash tests/storedactions/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-stored-test}"; mkdir -p "$OUT"
KEPT="demostart demoreturn setlanguage relaunchchromekeepdrawing titleholdplay datasourceset datasourceremove datasourcefindpath avsyncopen avsyncclose mainwindowsize stingersettingstab snapshotwindow snapshotmultiview"
python3 tests/storedactions/lists.py "$OUT" "$KEPT"
# a new place that runs actions must choose: stored ones use performStored
bad=0
for f in Engine/Triggers Engine/Rundown Engine/Scheduler Engine/Scripts Engine/Shortcuts Engine/MIDIControl UI/InputExtrasEditors; do
  grep -q 'APIProcessor\.performStored(' Sources/App/$f.swift && ! grep -v '^ *///' Sources/App/$f.swift | grep -q 'APIProcessor\.perform(' \
    && echo "PASS  $f runs stored actions" || { echo "FAIL  $f"; bad=1; }
done
OTHER=$(grep -rl 'APIProcessor\.perform(' Sources/App | sed 's/.*\///' | grep -vxE 'MIDIControl.swift' | sort | tr '\n' ' ')
[ "$OTHER" = "AudioMixerRemote.swift MacroPanel.swift " ] && grep -q 'guard !APIProcessor.localOnly.contains(s.function' Sources/App/Engine/MacroPanel.swift \
  && echo "PASS  no other place runs actions; the Macro Panel has its own check" || { echo "FAIL  other places: $OTHER"; bad=1; }
E=Sources/App/Engine; STORED=$E/StoredActions.swift
swiftc -O -j 4 -module-cache-path "$OUT/mcache" -o "$OUT/stored_test" $E/Triggers.swift $E/Rundown.swift $E/Scheduler.swift $E/Scripts.swift $E/ScriptLogic.swift "$STORED" tests/storedactions/main.swift
"$OUT/stored_test" "$OUT" || bad=1
[ $bad = 0 ]
