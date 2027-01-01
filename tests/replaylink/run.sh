#!/bin/bash
# Mac link, Replay: state round trip, command checks, the press in the other Mac's time, the frame code in a picture.
#   bash tests/replaylink/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-replaylink-test}"
mkdir -p "$OUT"
S=Sources/App/Engine
{
  echo "import Foundation"; echo 'func L(_ s: String) -> String { s }'; echo 'func Lf(_ s: String, _ a: String...) -> String { a.reduce(s) { $0.replacingOccurrences(of: "%@", with: $1) } }'
  sed -n '/^extension KeyedDecodingContainer/,/^}/p' $S/InputModel.swift
  # the plain structs as the app has them (the file they are in needs the whole engine)
  for t in "struct ReplaySettings:" "enum ReplayTake:" "struct ReplayEvent:" "struct ReplayAIClipState:" "struct ReplayChannelUI:" "struct ReplayLate:" "struct ReplayStatus:" "enum ReplayDelayPending:" "struct ReplayExportOptions:"; do
    sed -n "/^$t/,/^}/p" $S/Replay.swift
  done
} | sed '/^    var direct: /,/^    }/d' > "$OUT/types.swift"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/replaylink_test" "$OUT/types.swift" $S/ReplayRules.swift $S/ReplayLinkRules.swift $S/ReplayLinkState.swift tests/replaylink/main.swift
"$OUT/replaylink_test"
