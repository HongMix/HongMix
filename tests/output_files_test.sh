#!/bin/bash
# 3.0.2: are the files whole when a recording is very short, killed, split quickly, or the disk is slow or full?
#   SRC=<other Sources folder> for a comparison build; OUT=<folder for the result lines>
set -u
cd "$(dirname "$0")/.."; SRC=${SRC:-Sources}
P=${HOMEBREW_PREFIX:-/opt/homebrew}; FFP=$P/opt/ffmpeg-full; [ -d "$FFP/lib/pkgconfig" ] || FFP=$P/opt/ffmpeg; export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"; export FFBIN="$FFP/bin"
W=$(mktemp -d "${TMPDIR:-/tmp}/hm-files.XXXX"); export W; DEV=""; trap '[ -n "$DEV" ] && hdiutil detach -quiet "$DEV"; rm -rf "$W"' EXIT
cc -std=gnu11 -O2 -I"$SRC/Core" -I"$P/opt/srt/include" tests/output_files_test.c tests/core_stubs.c "$SRC"/Core/{mc_output,mc_cc608,mc_pixel,mc_srt}.c $(ls "$SRC"/Core/mc_movie.c 2>/dev/null) -L"$P/opt/srt/lib" -lsrt -Wl,-rpath,"$P/opt/srt/lib" -o "$W/t" \
  $(pkg-config --cflags --libs libavformat libavcodec libavutil libswscale libswresample) -Wl,-rpath,"$FFP/lib" -lpthread -lm -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation || exit 1
if [ "${FULL:-1}" = 1 ]; then DEV=$(hdiutil create -quiet -size 12m -fs APFS -volname hmfull "$W/full.dmg" && hdiutil attach -nobrowse "$W/full.dmg" | awk 'END{print $1}'); fi
python3 tests/output_files_check.py "$W"
