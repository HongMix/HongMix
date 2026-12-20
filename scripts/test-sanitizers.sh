#!/bin/bash
# C core tests under sanitizers (what the "sanitizers" CI job runs).
#   bash scripts/test-sanitizers.sh            asan+ubsan, then tsan
#   bash scripts/test-sanitizers.sh asan|tsan  one of them
# AddressSanitizer + UndefinedBehaviorSanitizer cannot be combined with ThreadSanitizer, so they are separate builds.
# Needs Homebrew ffmpeg + srt + pkgconf (same as scripts/test-all.sh). Timing tests (replay_store) are not run here:
# sanitizers slow them into false failures.
set -u
cd "$(dirname "$0")/.."
if ! command -v brew >/dev/null 2>&1; then
  for p in "$HOME/.homebrew/bin/brew" /opt/homebrew/bin/brew /usr/local/bin/brew; do
    [ -x "$p" ] && eval "$("$p" shellenv)" && break
  done
fi
export HOMEBREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
FFP="$HOMEBREW_PREFIX/opt/ffmpeg-full"; [ -d "$FFP/lib/pkgconfig" ] || FFP="$HOMEBREW_PREFIX/opt/ffmpeg"
export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
FFMPEG="$FFP/bin/ffmpeg"; [ -x "$FFMPEG" ] || FFMPEG=ffmpeg
SRTD="$HOMEBREW_PREFIX/opt/srt"
PKG="libavformat libavcodec libavutil libswscale libswresample"
OUT="$(mktemp -d "${TMPDIR:-/tmp}/hongmix-san.XXXXXX")"
SRC="$OUT/src.mp4"
MODES=("${1:-asan}"); [ -z "${1:-}" ] && MODES=(asan tsan)
FAILED=()

"$FFMPEG" -hide_banner -loglevel error -y -f lavfi -i testsrc2=size=640x360:rate=30 \
  -f lavfi -i sine=frequency=440:sample_rate=44100 -t 4 -c:v libx264 -pix_fmt yuv420p -c:a aac "$SRC" || exit 1

for mode in "${MODES[@]}"; do
  case "$mode" in
    asan) SAN="-fsanitize=address,undefined -fno-sanitize-recover=undefined"
          export ASAN_OPTIONS="detect_stack_use_after_return=1:abort_on_error=0"
          export UBSAN_OPTIONS="print_stacktrace=1" ;;
    tsan) SAN="-fsanitize=thread"
          export TSAN_OPTIONS="halt_on_error=1:second_deadlock_stack=1" ;;
    *) echo "unknown mode $mode"; exit 2 ;;
  esac
  CFLAGS="-std=gnu11 -O1 -g -fno-omit-frame-pointer $SAN -ISources/Core"
  t() {   # t <name> <run command...>: runs the already-built binary
    local name="$1"; shift
    if "$@" > "$OUT/$mode-$name.log" 2>&1; then echo "ok    $mode $name"
    else echo "FAIL  $mode $name — log: $OUT/$mode-$name.log"; tail -40 "$OUT/$mode-$name.log" | sed 's/^/      /'; FAILED+=("$mode-$name"); fi
  }
  b() { local name="$1"; shift; cc $CFLAGS "$@" -o "$OUT/$mode-$name" 2> "$OUT/$mode-$name.build.log" \
        || { echo "FAIL  $mode $name (build)"; cat "$OUT/$mode-$name.build.log"; FAILED+=("$mode-$name-build"); return 1; }; }

  b audio_ring tests/audio_ring_test.c Sources/Core/mc_audio_ring.c -lpthread && t audio_ring "$OUT/$mode-audio_ring"
  b replay_seal tests/replay_seal_test.c Sources/Core/mc_replay.c $(pkg-config --cflags --libs libavcodec libswscale libavutil) \
      -Wl,-rpath,"$FFP/lib" -framework CoreVideo -framework CoreFoundation && t replay_seal "$OUT/$mode-replay_seal"
  b replay_protect tests/replay_protect_test.c Sources/Core/mc_replay.c $(pkg-config --cflags --libs libavcodec libswscale libavutil) \
      -Wl,-rpath,"$FFP/lib" -framework CoreVideo -framework CoreFoundation && t replay_protect "$OUT/$mode-replay_protect"
  b replay_deck tests/replay_deck_test.c Sources/Core/mc_replay.c $(pkg-config --cflags --libs libavcodec libswscale libavutil) \
      -Wl,-rpath,"$FFP/lib" -framework CoreVideo -framework CoreFoundation && t replay_deck "$OUT/$mode-replay_deck"
  b audio_drift tests/audio_drift_test.c Sources/Core/mc_audio_ring.c -lm && t audio_drift "$OUT/$mode-audio_drift"
  b cc608 tests/cc608_test.c Sources/Core/mc_cc608.c -lpthread && t cc608 "$OUT/$mode-cc608"
  # core_test: file decode -> record, SRT loopback (input/output/pixel threads). Compiled together with the sanitizer.
  b core_test tests/core_test.c Sources/Core/mc_input.c Sources/Core/mc_output.c Sources/Core/mc_movie.c Sources/Core/mc_cc608.c Sources/Core/mc_pixel.c Sources/Core/mc_srt.c \
      -I"$SRTD/include" -L"$SRTD/lib" -lsrt -Wl,-rpath,"$SRTD/lib" $(pkg-config --cflags --libs $PKG) -Wl,-rpath,"$FFP/lib" -lpthread -lm \
      -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation \
    && t core_test "$OUT/$mode-core_test" "$SRC"
done

if [ ${#FAILED[@]} -gt 0 ]; then echo "FAILED: ${FAILED[*]} (logs kept in $OUT)"; exit 1; fi
rm -rf "$OUT"
echo "all sanitizer tests passed"
