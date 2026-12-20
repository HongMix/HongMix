#!/bin/bash
# 3.0.2 (#143): CEA-608 closed captions in H.264 through mc_output (VideoToolbox), read back with ffmpeg.
#  - MOV (BGRA push), MPEG-TS (pixel buffers, the app's zero-copy path), MP4 59.94 (pixel buffers), FLV 50p:
#    the two lines sent come back as text.
#  - captions off: no A/53 caption data at all in the file (the output is as before).
#   bash tests/cc608_core_test.sh
set -u
cd "$(dirname "$0")/.."
export HOMEBREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
PKG="libavformat libavcodec libavutil libswscale libswresample"
FFP="$HOMEBREW_PREFIX/opt/ffmpeg-full"; [ -d "$FFP/lib/pkgconfig" ] || FFP="$HOMEBREW_PREFIX/opt/ffmpeg"
export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
FFMPEG="$FFP/bin/ffmpeg"; [ -x "$FFMPEG" ] || FFMPEG=ffmpeg
FFPROBE="$FFP/bin/ffprobe"; [ -x "$FFPROBE" ] || FFPROBE=ffprobe
SRTD="$HOMEBREW_PREFIX/opt/srt"
W="${TMPDIR:-/tmp}/hm-cc608-test"; rm -rf "$W"; mkdir -p "$W"
BIN="$W/cc608_core_test"
cc -std=gnu11 -O2 -ISources/Core -I"$SRTD/include" tests/cc608_core_test.c Sources/Core/mc_output.c Sources/Core/mc_movie.c Sources/Core/mc_cc608.c \
  Sources/Core/mc_pixel.c Sources/Core/mc_srt.c -L"$SRTD/lib" -lsrt -Wl,-rpath,"$SRTD/lib" -o "$BIN" \
  $(pkg-config --cflags --libs $PKG) -Wl,-rpath,$FFP/lib -lpthread -lm \
  -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation || exit 1

FAIL=0
extract() {   # file → plain caption text, one line
  "$FFMPEG" -v error -y -f lavfi -i "movie=$1[out0+subcc]" -map 0:s -f srt "$1.srt" 2>"$1.err"
  grep -v -E '^[0-9]+$|-->|^\s*$' "$1.srt" | sed 's/<[^>]*>//g' | tr '\n' ' ' | tr -s ' '
}
check() {   # name file format pixelbuffer fps_num fps_den
  local name=$1 f="$W/$2"
  "$BIN" "$f" "$3" "$4" 1 "$5" "$6" 2>"$f.log" | tee "$f.out" >/dev/null
  local txt; txt="$(extract "$f")"
  local want1="HELLO FROM HONGMIX" want2="THIS IS THE SECOND CAPTION LINE, WRAPPED ACROSS TWO ROWS"
  local flat; flat="$(echo "$txt" | tr -s ' ')"
  if [[ "$flat" == *"$want1"* && "$flat" == *"THIS IS THE SECOND CAPTION LINE,"* && "$flat" == *"WRAPPED ACROSS TWO ROWS"* ]]; then
    echo "ok    $name: $(cat "$f.out")"
  else
    echo "FAIL  $name: got '$txt' ($(cat "$f.out"))"; tail -3 "$f.err" "$f.log"; FAIL=1
  fi
}
check "mov bgra 30p"        a.mov mov    0 30 1
check "ts pixelbuffer 29.97" b.ts mpegts 1 30000 1001
check "mp4 pixelbuffer 59.94" c.mp4 mp4  1 60000 1001
check "flv pixelbuffer 50p" d.flv flv    1 50 1

# captions off: no caption side data anywhere
"$BIN" "$W/off.mov" mov 1 0 30 1 2>/dev/null >/dev/null
n=$("$FFPROBE" -v error -select_streams v:0 -show_frames -show_entries frame_side_data=side_data_type "$W/off.mov" | grep -c "Closed Captions")
on=$("$FFPROBE" -v error -select_streams v:0 -show_frames -show_entries frame_side_data=side_data_type "$W/a.mov" | grep -c "Closed Captions")
if [ "$n" = 0 ] && [ "$on" -gt 200 ]; then echo "ok    captions off: no caption data ($n frames; on: $on frames)"
else echo "FAIL  captions off: $n frames with caption data (on: $on)"; FAIL=1; fi
[ $FAIL = 0 ] && echo "cc608_core: OK" || echo "cc608_core: FAILED"
exit $FAIL
