#!/bin/bash
# Shared encode: several outputs on one hardware encoder (shared_encode_test.c), files read back by check.py. About 10 minutes (HM_SIZE=1920x1080, HM_THROTTLE=kbit/s: see the .c), real
# time, uses the video engine: not beside another encoder test.   bash tests/sharedencode/run.sh [case …]     KEEP=1 keeps the files
set -u
cd "$(dirname "$0")/../.."; SRC=${SRC:-Sources}
P=${HOMEBREW_PREFIX:-/opt/homebrew}; FFP=$P/opt/ffmpeg-full; [ -d "$FFP/lib/pkgconfig" ] || FFP=$P/opt/ffmpeg; export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"; export FFBIN="$FFP/bin"
W=$(mktemp -d "${TMPDIR:-/tmp}/hm-share.XXXX"); if [ "${KEEP:-0}" = 1 ]; then echo "files: $W"; else trap 'rm -rf "$W"' EXIT; fi
cc -std=gnu11 -O2 -Wall ${DEFS:-} -I"$SRC/Core" -I"$P/opt/srt/include" tests/sharedencode/shared_encode_test.c tests/core_stubs.c "$SRC"/Core/{mc_output,mc_movie,mc_cc608,mc_pixel,mc_srt}.c -L"$P/opt/srt/lib" -lsrt -Wl,-rpath,"$P/opt/srt/lib" -o "$W/t" \
  $(pkg-config --cflags --libs libavformat libavcodec libavutil libswscale libswresample) -Wl,-rpath,"$FFP/lib" -lpthread -lm -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation || exit 1
[ $# -gt 0 ] || set -- off three late lag stopfirst split differs moved blocked stands standslong standstwice standsdelay standsdelayslow fail failtwice failmore failsplit refusedsplit hangsplit failstop refusedstop hangstop fallback slow hang hangrefused hangtwice hangblocked joinrefused150 joinrefused156 joinrefused162 five fivefail fiverefused rate throttledoff throttled joinsoff joins
/usr/bin/python3 tests/sharedencode/check.py "$W" "$@"
