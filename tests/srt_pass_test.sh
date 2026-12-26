#!/bin/bash
# An SRT passphrase of the wrong length must stop the output, not send unencrypted (tests/srt_pass_test.c).
set -u
cd "$(dirname "$0")/.."
P=${HOMEBREW_PREFIX:-/opt/homebrew}; FFP=$P/opt/ffmpeg-full; [ -d "$FFP/lib/pkgconfig" ] || FFP=$P/opt/ffmpeg; export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
W=$(mktemp -d "${TMPDIR:-/tmp}/hm-srtpass.XXXX"); trap 'rm -rf "$W"' EXIT
cc -std=gnu11 -O1 -ISources/Core -I"$P/opt/srt/include" tests/srt_pass_test.c tests/core_stubs.c Sources/Core/mc_srt.c -L"$P/opt/srt/lib" -lsrt -Wl,-rpath,"$P/opt/srt/lib" -o "$W/t" \
  $(pkg-config --cflags --libs libavformat libavcodec libavutil libswscale) -Wl,-rpath,"$FFP/lib" -lpthread -lm || exit 1
"$W/t"
