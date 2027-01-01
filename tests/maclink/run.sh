#!/bin/bash
# Mac link: pairing, encryption, messages, files, both sides over 127.0.0.1 (ports 18300-18399, no Bonjour), then
# MacLink.shared in two processes with their own settings. About a minute.
#   bash tests/maclink/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-maclink-test}"
mkdir -p "$OUT"
E=Sources/App/Engine
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/maclink_test" $E/MacLinkModel.swift $E/MacLinkNet.swift $E/MacLinkFile.swift tests/maclink/main.swift
"$OUT/maclink_test" "$OUT"
# secrets stay out of logs
! grep -nE 'AppLog\.[a-z]+\(.*(\.key|pin|Pin)' $E/MacLink.swift $E/MacLink{Net,Model,File}.swift && echo "PASS: no PIN or key in a log line" || { echo "FAIL: secret in a log line"; exit 1; }

mkdir -p "$OUT/app" && cp tests/maclink/app.swift "$OUT/app/main.swift"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/hm_link_main" $E/MacLink{,API,Model,Net,File}.swift $E/SafeJSON.swift tests/maclink/stubs.swift "$OUT/app/main.swift"
cp "$OUT/hm_link_main" "$OUT/hm_link_sub"          # another name = its own settings
clean() { defaults delete hm_link_main >/dev/null 2>&1 || true; defaults delete hm_link_sub >/dev/null 2>&1 || true; rm -f ~/Library/Preferences/hm_link_{main,sub}.plist; }
clean; defaults write hm_link_main macLinkPort -int 18320
export HONGMIX_MACLINK_TEST=1
"$OUT/hm_link_main" main first > "$OUT/main.log" 2>&1 & M=$!
trap 'kill $M 2>/dev/null; wait $M 2>/dev/null || true; clean' EXIT
"$OUT/hm_link_sub" sub > "$OUT/sub.log" 2>&1 & S=$!
for _ in $(seq 300); do grep -q '^KILL' "$OUT/sub.log" && break; kill -0 $S 2>/dev/null || break; sleep 0.1; done
kill $M 2>/dev/null || true; sleep 3
"$OUT/hm_link_main" main again >> "$OUT/main.log" 2>&1 & M=$!
R=0; wait $S || R=$?
grep -E '^(PASS|FAIL|maclink)' "$OUT/sub.log" || true
exit $R
