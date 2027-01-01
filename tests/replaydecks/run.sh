#!/bin/bash
# The Replay decks (the app's own player code with the real store): a running Delay misses nothing while the disk stands still
# and the other deck jumps, plays backwards and 2x. About 70 s, real time.
#   bash tests/replaydecks/run.sh [outdir] [another source folder, e.g. 3.0.4: it must fail]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-replaydecks-test}"
SRC="${2:-$PWD}"
mkdir -p "$OUT"
NEW=""; grep -q "func deckTick" "$SRC/Sources/App/Engine/Replay.swift" && NEW="-D NEW"
python3 -I tests/replaydecks/make.py "$SRC/Sources/App/Engine/Replay.swift" tests/replaydecks "$OUT/main.swift"
cc -std=gnu11 -O2 -c -I "$SRC/Sources/Core" $(pkg-config --cflags libavcodec) "$SRC/Sources/Core/mc_replay.c" -o "$OUT/mc_replay.o"
cc -std=gnu11 -O2 -c -I "$SRC/Sources/Core" tests/replaydecks/shim.c -o "$OUT/shim.o"
A="$SRC/Sources/App/Engine"; EXTRA=()          # after 3.0.7: a deck can play a clip file
[ -f "$A/ReplayClipFile.swift" ] && EXTRA=(-D FILES "$A/ReplayClipFile.swift" "$A/ReplayLinkRules.swift" "$A/ReplayRules.swift")
swiftc -O $NEW -module-cache-path "$OUT/mcache" -I "$SRC/Sources/Core" -Xcc -I"$SRC/Sources/Core" -import-objc-header tests/replaydecks/bridge.h \
  "$OUT/main.swift" ${EXTRA[@]+"${EXTRA[@]}"} "$OUT/mc_replay.o" "$OUT/shim.o" $(pkg-config --libs libavcodec libswscale libavutil) \
  -framework CoreVideo -framework CoreFoundation -framework CoreMedia -framework VideoToolbox -framework AVFoundation -o "$OUT/replaydecks_test"
"$OUT/replaydecks_test"
