#!/bin/bash
# Delay dump must not make the output timeline jump (HongMix eng/core).
# 3 s delay, dump at 6 s of 10 s. PASS when consecutive video and audio timestamps never jump by more
# than 0.25 s (before the fix the dumped seconds showed up as a ~2–3 s pts gap) and both streams end
# within 0.3 s of each other (lip sync kept).
set -u
cd "$(dirname "$0")/.."
export HOMEBREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
PKG="libavformat libavcodec libavutil libswscale libswresample"
FFP="$HOMEBREW_PREFIX/opt/ffmpeg-full"; [ -d "$FFP/lib/pkgconfig" ] || FFP="$HOMEBREW_PREFIX/opt/ffmpeg"
export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
FFPROBE="$FFP/bin/ffprobe"; [ -x "$FFPROBE" ] || FFPROBE=ffprobe
SRTD="$HOMEBREW_PREFIX/opt/srt"
W="${TMPDIR:-/tmp}/hm-dump-test"; rm -rf "$W"; mkdir -p "$W"
BIN="$W/dump_delay_test"
cc -std=gnu11 -O2 -ISources/Core -I"$SRTD/include" tests/dump_delay_test.c Sources/Core/mc_output.c Sources/Core/mc_movie.c Sources/Core/mc_cc608.c \
  tests/core_stubs.c Sources/Core/mc_pixel.c Sources/Core/mc_srt.c -L"$SRTD/lib" -lsrt -Wl,-rpath,"$SRTD/lib" -o "$BIN" \
  $(pkg-config --cflags --libs $PKG) -Wl,-rpath,$FFP/lib -lpthread -lm \
  -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation || exit 1
"$BIN" "$W/out.ts" 10 6 2> "$W/out.log" || { cat "$W/out.log"; echo FAIL; exit 1; }
p() { "$FFPROBE" -v error -select_streams "$1" -show_entries packet=pts_time -of csv=p=0 "$W/out.ts" | tr -d ',' | grep -v '^$' | sort -n; }
p v > "$W/v.txt"; p a > "$W/a.txt"
python3 - "$W/v.txt" "$W/a.txt" <<'PY'
import sys
def load(f): return [float(x) for x in open(f) if x.strip()]
v, a = load(sys.argv[1]), load(sys.argv[2])
if len(v) < 60 or len(a) < 60: print(f"too few packets: v={len(v)} a={len(a)}"); sys.exit(1)
gv = max(b - x for x, b in zip(v, v[1:])); ga = max(b - x for x, b in zip(a, a[1:]))
print(f"video: {len(v)} pkts {v[0]:.2f}..{v[-1]:.2f} max gap {gv:.3f} s")
print(f"audio: {len(a)} pkts {a[0]:.2f}..{a[-1]:.2f} max gap {ga:.3f} s")
ok = gv < 0.25 and ga < 0.25 and abs(v[-1] - a[-1]) < 0.3
sys.exit(0 if ok else 1)
PY
r=$?
# stopped while the delay holds 3 s and the disk needs over 12 s for them: every picture is in the file
"$BIN" "$W/slow.ts" 10 1000 5000 2> "$W/slow.log"
n=$("$FFPROBE" -v error -select_streams v -count_packets -show_entries stream=nb_read_packets -of csv=p=0 "$W/slow.ts" | head -1 | tr -d ,)
line=$(grep '^stop_s' "$W/slow.log"); t=${line#stop_s=}; t=${t%%.*}
echo "slow disk at the stop: $n of 300 pictures, $line"
[ "$n" = 300 ] && [ "${t:-0}" -ge 12 ] || r=1
[ $r -eq 0 ] && echo PASS || echo FAIL; exit $r
