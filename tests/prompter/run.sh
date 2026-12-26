#!/bin/bash
# Builds and runs the standalone teleprompter test (script, playback, edits, sync, pairing, layout).
#   bash tests/prompter/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-prompter-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/prompter_test" \
  Sources/App/Engine/PrompterLogic.swift Sources/App/Engine/PrompterPainter.swift Sources/App/Engine/TitleInk.swift Sources/App/Engine/TalentAccess.swift tests/prompter/main.swift
"$OUT/prompter_test"
