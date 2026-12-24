#!/bin/bash
# Seek while paused at a playlist item's tail stays in that item (live stability 2).
# With an argument: compile against that mc_input.c instead (to show the old code fails).
set -u
cd "$(dirname "$0")/.."
SRC_INPUT="${1:-Sources/Core/mc_input.c}"
export HOMEBREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
PKG="libavformat libavcodec libavutil libswscale libswresample"
FFP="$HOMEBREW_PREFIX/opt/ffmpeg-full"; [ -d "$FFP/lib/pkgconfig" ] || FFP="$HOMEBREW_PREFIX/opt/ffmpeg"
export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
FFMPEG="$FFP/bin/ffmpeg"; [ -x "$FFMPEG" ] || FFMPEG=ffmpeg
SRTD="$HOMEBREW_PREFIX/opt/srt"
W="${TMPDIR:-/tmp}/hm-tail-seek-test"; rm -rf "$W"; mkdir -p "$W"
BIN="$W/tail_seek_test"
cc -std=gnu11 -O2 -ISources/Core -I"$SRTD/include" tests/tail_seek_test.c "$SRC_INPUT" \
  tests/core_stubs.c Sources/Core/mc_pixel.c Sources/Core/mc_srt.c -L"$SRTD/lib" -lsrt -Wl,-rpath,"$SRTD/lib" -o "$BIN" \
  $(pkg-config --cflags --libs $PKG) -Wl,-rpath,$FFP/lib -lpthread -lm \
  -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation || exit 1
for spec in "a 2" "b 6"; do set -- $spec
  "$FFMPEG" -hide_banner -loglevel error -y -f lavfi -i testsrc2=size=640x360:rate=25 \
    -f lavfi -i sine=frequency=440:sample_rate=48000 -t $2 -c:v libx264 -pix_fmt yuv420p -g 25 -c:a aac "$W/$1.mp4" || exit 1
done
"$BIN" "$W/a.mp4" "$W/b.mp4"; r=$?
rm -rf "$W"
exit $r
