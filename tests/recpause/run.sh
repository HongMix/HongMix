#!/bin/bash
# Recording pause: files with many pauses, read back by check.py: no hole in the times, no picture or sound of a pause in the file, sound and
# picture equally long and together, and the other recordings on the same encoder complete. About 4 minutes, real time, uses the video engine:
# not beside another encoder test.   bash tests/recpause/run.sh [case …]     KEEP=1 keeps the files
set -u
cd "$(dirname "$0")/../.."; SRC=${SRC:-Sources}
P=${HOMEBREW_PREFIX:-/opt/homebrew}; FFP=$P/opt/ffmpeg-full; [ -d "$FFP/lib/pkgconfig" ] || FFP=$P/opt/ffmpeg; export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"; export FFBIN="$FFP/bin"
W=$(mktemp -d "${TMPDIR:-/tmp}/hm-recpause.XXXX"); if [ "${KEEP:-0}" = 1 ]; then echo "files: $W"; fi
DEV=""; cleanup() { [ -n "$DEV" ] && hdiutil detach "$DEV" -force >/dev/null 2>&1; [ "${KEEP:-0}" = 1 ] || rm -rf "$W"; }; trap cleanup EXIT INT TERM
cc -std=gnu11 -O2 -Wall ${DEFS:-} -I"$SRC/Core" -I"$P/opt/srt/include" tests/recpause/recpause_test.c tests/core_stubs.c "$SRC"/Core/{mc_output,mc_movie,mc_cc608,mc_pixel,mc_srt}.c -L"$P/opt/srt/lib" -lsrt -Wl,-rpath,"$P/opt/srt/lib" -o "$W/t" \
  $(pkg-config --cflags --libs libavformat libavcodec libavutil libswscale libswresample) -Wl,-rpath,"$FFP/lib" -lpthread -lm -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation || exit 1
[ $# -gt 0 ] || set -- many ntsc few mp4 hevc prores split backup stop before empty disk shared sharedntsc sharedall sharedstop
case " $* " in *" disk "*|*" backup "*|*" empty "*)      # a second disk, in memory: moving on to another disk is only for another disk
  DEV=$(hdiutil attach -nomount ram://131072 | awk '{print $1}'); N="HMRecPause$$"
  diskutil erasevolume HFS+ "$N" "$DEV" >/dev/null && export SMALL="/Volumes/$N" || echo "no disk in memory";;
esac
/usr/bin/python3 tests/recpause/check.py "$W" "$@"
