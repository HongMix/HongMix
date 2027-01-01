#!/bin/bash
# Mac link, pictures and clips: what is sent when, names, inputs that appear once, lost link, clip states, safe file names, the shared
# folder, and clips copied without compressing again.
#   bash tests/macmedia/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-macmedia-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/macmedia_test" \
  Sources/App/Engine/MacMediaLogic.swift Sources/App/Engine/MacMediaFiles.swift Sources/App/Engine/ReplayCopy.swift \
  Sources/App/Engine/MacLinkAPI.swift tests/macmedia/standin.swift tests/macmedia/main.swift
"$OUT/macmedia_test" "$OUT"
