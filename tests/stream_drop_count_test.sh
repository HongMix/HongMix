#!/bin/bash
# Pictures lost when a stream's connection breaks are counted (tests/stream_drop_count_test.c). About 26 s.
set -u
cd "$(dirname "$0")/.."
export HOMEBREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
PKG="libavformat libavcodec libavutil libswscale libswresample"
FFP="$HOMEBREW_PREFIX/opt/ffmpeg-full"; [ -d "$FFP/lib/pkgconfig" ] || FFP="$HOMEBREW_PREFIX/opt/ffmpeg"
export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
SRTD="$HOMEBREW_PREFIX/opt/srt"
W="${TMPDIR:-/tmp}/hm-drop-count"; rm -rf "$W"; mkdir -p "$W"
BIN="$W/stream_drop_count_test"
cc -std=gnu11 -O2 -ISources/Core -I"$SRTD/include" tests/stream_drop_count_test.c Sources/Core/mc_output.c Sources/Core/mc_movie.c Sources/Core/mc_cc608.c \
  tests/core_stubs.c Sources/Core/mc_pixel.c Sources/Core/mc_srt.c -L"$SRTD/lib" -lsrt -Wl,-rpath,"$SRTD/lib" -o "$BIN" \
  $(pkg-config --cflags --libs $PKG) -Wl,-rpath,$FFP/lib -lpthread -lm \
  -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation || exit 1
"$BIN"
