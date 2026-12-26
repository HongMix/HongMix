#!/bin/bash
# 3.0.2: sound against picture in recordings, as ffmpeg and as Apple's players see it. SRC=<other Sources folder> LABEL=<name> for another version
set -u
cd "$(dirname "$0")/.."; SRC=${SRC:-Sources}; LABEL=${LABEL:-now}
P=${HOMEBREW_PREFIX:-/opt/homebrew}; FFP=$P/opt/ffmpeg-full; [ -d "$FFP/lib/pkgconfig" ] || FFP=$P/opt/ffmpeg; export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"; export FFBIN="$FFP/bin"
W=$(mktemp -d "${TMPDIR:-/tmp}/hm-sync.XXXX"); DEV=""; trap '[ -n "$DEV" ] && hdiutil detach -quiet "$DEV"; rm -rf "$W"' EXIT
swiftc -O -swift-version 5 -o "$W/avsync" scripts/regress/avsync.swift 2>/dev/null || exit 1; export AVSYNC="$W/avsync"
cc -std=gnu11 -O2 -w ${DEFS:-} -I"$SRC/Core" -I"$P/opt/srt/include" tests/output_files_test.c $(ls tests/core_stubs.c 2>/dev/null) "$SRC"/Core/{mc_output,mc_cc608,mc_pixel,mc_srt}.c $(ls "$SRC"/Core/mc_movie.c 2>/dev/null) -L"$P/opt/srt/lib" -lsrt -Wl,-rpath,"$P/opt/srt/lib" -o "$W/t" \
  $(pkg-config --cflags --libs libavformat libavcodec libavutil libswscale libswresample) -Wl,-rpath,"$FFP/lib" -lpthread -lm -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation || exit 1
DEV=$(hdiutil create -quiet -size 60m -fs APFS -volname hmsync "$W/sync.dmg" && hdiutil attach -nobrowse "$W/sync.dmg" | awk 'END{print $1}')
python3 tests/header_sync_check.py "$W" "$LABEL" /Volumes/hmsync
