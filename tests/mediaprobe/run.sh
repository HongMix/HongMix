#!/bin/bash
# Probing media files before HongMix opens them (mc_probe_file): good video, audio-only and a still are
# usable; a truncated file, text with a video extension and an empty file are not.
set -u
cd "$(dirname "$0")/../.."
export HOMEBREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
FFP="$HOMEBREW_PREFIX/opt/ffmpeg-full"; [ -d "$FFP/lib/pkgconfig" ] || FFP="$HOMEBREW_PREFIX/opt/ffmpeg"
export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
FFMPEG="$FFP/bin/ffmpeg"; [ -x "$FFMPEG" ] || FFMPEG=ffmpeg
W="${TMPDIR:-/tmp}/hm-probe-test"; rm -rf "$W"; mkdir -p "$W"
cat > "$W/main.c" <<'C'
#include "mc_core.h"
#include <stdio.h>
int main(int argc, char **argv) { char o[1024]; int r = mc_probe_file(argv[1], o, sizeof o); puts(o); return r ? 1 : 0; }
C
cc -std=gnu11 -O2 -ISources/Core "$W/main.c" Sources/Core/mc_probe.c -o "$W/probe" \
  $(pkg-config --cflags --libs libavformat libavcodec libavutil) -Wl,-rpath,$FFP/lib || exit 1
"$FFMPEG" -v error -y -f lavfi -i testsrc2=size=1920x1080:rate=50 -f lavfi -i sine -t 2 -c:v libx264 -pix_fmt yuv420p -c:a aac "$W/good.mp4"
"$FFMPEG" -v error -y -f lavfi -i sine -t 2 -c:a aac "$W/sound.m4a"
"$FFMPEG" -v error -y -f lavfi -i testsrc2=size=640x360 -frames:v 1 "$W/still.png"
head -c 3000 "$W/good.mp4" > "$W/truncated.mp4"
echo "not a video" > "$W/text.mov"; : > "$W/empty.mov"
fail=0
expect() {   # expect <ok|bad> <file> [json fragment]
  out=$("$W/probe" "$W/$2"); rc=$?
  if { [ "$1" = ok ] && [ $rc -eq 0 ]; } || { [ "$1" = bad ] && [ $rc -ne 0 ]; }; then
    if [ -n "${3:-}" ] && [[ "$out" != *"$3"* ]]; then echo "  FAIL  $2: missing $3 in $out"; fail=1; else echo "  ok    $2 ($1): $out"; fi
  else echo "  FAIL  $2: expected $1, got rc $rc: $out"; fail=1; fi
}
expect ok good.mp4 '"width":1920,"height":1080,"fps":50.000'
expect ok sound.m4a '"audio":true'
expect ok still.png '"width":640'
expect bad truncated.mp4
expect bad text.mov
expect bad empty.mov
[ $fail = 0 ] && echo PASS || { echo FAIL; exit 1; }
