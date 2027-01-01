#!/bin/bash
# Every test that runs without the app, the HTTP API or hardware (what CI runs on each PR).
#   bash scripts/test-all.sh            all
#   bash scripts/test-all.sh --quick    skip the slow media tests (split, loop gap)
# Needs Homebrew ffmpeg + srt + pkgconf. Tests that need the running app live in tests/soak, tests/stress,
# tests/*/app_test.py, scripts/smoke-test.sh; rec_safety needs RAM disks (hdiutil).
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
OUT="$(mktemp -d "${TMPDIR:-/tmp}/hongmix-tests.XXXXXX")"
QUICK=0; [ "${1:-}" = "--quick" ] && QUICK=1
# Tests that measure real time (disk queue latency, loop-point gaps, split timing, PTZ throttle) need a real Mac:
# a shared CI VM misses their limits. Run them locally (CI=true skips them).
TIMED=1; [ "${CI:-}" = "true" ] && TIMED=0
skip() { echo "skip  $1 (measures real time; run locally)"; }
FAILED=()
run() {   # run <name> <command...>; ONLY_TESTS="name name" runs just these
  [ -n "${ONLY_TESTS:-}" ] && case " $ONLY_TESTS " in *" $1 "*) ;; *) return 0;; esac
  local name="$1"; shift
  local t0=$SECONDS
  if "$@" > "$OUT/$name.log" 2>&1; then
    echo "ok    $name ($((SECONDS - t0)) s)"
  else
    echo "FAIL  $name ($((SECONDS - t0)) s) — log: $OUT/$name.log"
    grep -E "FAIL|Fatal|error:" "$OUT/$name.log" | head -20 | sed 's/^/      /'
    echo "      …"; tail -8 "$OUT/$name.log" | sed 's/^/      /'
    FAILED+=("$name")
  fi
}
cc_run() {   # cc_run <name> <sources and flags...>: compile with ASan + UBSan, then run
  local name="$1"; shift
  cc -std=gnu11 -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -ISources/Core "$@" -o "$OUT/$name" \
    && "$OUT/$name"
}
cc_plain() {
  local name="$1"; shift
  cc -std=gnu11 -O2 -ISources/Core "$@" -o "$OUT/$name" && "$OUT/$name"
}

run i18n python3 -I scripts/check-i18n.py
run audio_ring cc_run audio_ring tests/audio_ring_test.c Sources/Core/mc_audio_ring.c -lpthread
run audio_drift cc_run audio_drift tests/audio_drift_test.c Sources/Core/mc_audio_ring.c -lm
run cc608 cc_run cc608 tests/cc608_test.c Sources/Core/mc_cc608.c -lpthread   # 3.0.2 (#143): caption ring + 608 rate
# replay_store measures timing (no drops with a big queue): plain -O2, sanitizers slow it into false failures
[ $TIMED = 1 ] && run replay_store cc_plain replay_store $(pkg-config --cflags libavcodec) tests/replay_store_test.c Sources/Core/mc_replay.c \
  $(pkg-config --libs libavcodec libswscale libavutil) -framework CoreVideo -framework CoreFoundation -framework CoreMedia -framework VideoToolbox
[ $TIMED = 0 ] && skip replay_store
run replay_seal cc_run replay_seal $(pkg-config --cflags libavcodec) tests/replay_seal_test.c Sources/Core/mc_replay.c \
  $(pkg-config --libs libavcodec libswscale libavutil) -Wl,-rpath,"$FFP/lib" -framework CoreVideo -framework CoreFoundation -framework CoreMedia -framework VideoToolbox
run replay_protect cc_run replay_protect $(pkg-config --cflags libavcodec) tests/replay_protect_test.c Sources/Core/mc_replay.c \
  $(pkg-config --libs libavcodec libswscale libavutil) -Wl,-rpath,"$FFP/lib" -framework CoreVideo -framework CoreFoundation -framework CoreMedia -framework VideoToolbox
run replay_deck cc_run replay_deck $(pkg-config --cflags libavcodec) tests/replay_deck_test.c Sources/Core/mc_replay.c \
  $(pkg-config --libs libavcodec libswscale libavutil) -Wl,-rpath,"$FFP/lib" -framework CoreVideo -framework CoreFoundation -framework CoreMedia -framework VideoToolbox
# a deck's read-ahead: pictures and sound, slow opens and reads; then two decks, a full store and clears at once
run replay_lanes cc_run replay_lanes $(pkg-config --cflags libavcodec) tests/replay_lanes_test.c Sources/Core/mc_replay.c \
  $(pkg-config --libs libavcodec libswscale libavutil) -Wl,-rpath,"$FFP/lib" -framework CoreVideo -framework CoreFoundation -framework CoreMedia -framework VideoToolbox
run replay_ahead cc_run replay_ahead $(pkg-config --cflags libavcodec) tests/replay_ahead_test.c Sources/Core/mc_replay.c \
  $(pkg-config --libs libavcodec libswscale libavutil) -Wl,-rpath,"$FFP/lib" -framework CoreVideo -framework CoreFoundation -framework CoreMedia -framework VideoToolbox
for f in tests/*/run.sh; do
  d="$(basename "$(dirname "$f")")"
  # ptz drives a fake camera over real UDP/TCP with millisecond sleeps (throttle, dead-man)
  if [ "$d" = ptz ] && [ $TIMED = 0 ]; then skip ptz; continue; fi
  if [ "$d" = replaydecks ] && [ $TIMED = 0 ]; then skip replaydecks; continue; fi      # real time, 75 s
  if [ "$d" = replayextclip ] && [ $TIMED = 0 ]; then skip replayextclip; continue; fi  # real time, 80 s
  run "$d" bash "$f" "$OUT/$d"
done
run core bash scripts/test-core.sh
run recording_rules python3 tests/recording_rules_check.py
run timecode bash tests/timecode_test.sh
run srt_pass bash tests/srt_pass_test.sh
run srt_port bash tests/srt_port_test.sh
[ $TIMED = 1 ] && run cc608_core bash tests/cc608_core_test.sh   # 3.0.2 (#143): captions in H.264 read back (real time, ~45 s)
[ $TIMED = 0 ] && skip cc608_core
if [ $QUICK = 0 ] && [ $TIMED = 1 ]; then
  run loop_gap bash tests/loop_gap_test.sh
  run input_files bash tests/input_files_test.sh   # real time, ~95 s
  run split bash tests/split_test.sh
  run stream_drop_count bash tests/stream_drop_count_test.sh      # real time, ~26 s
  run dump_delay bash tests/dump_delay_test.sh     # 2.9.4: delay dump keeps the timeline continuous (10 s, real time)
  run websnapshot_soak bash tests/websnapshot_soak/soak.sh   # 2.9.5: WebKit snapshot fallback stays flat (90 s)
elif [ $TIMED = 0 ]; then skip loop_gap; skip input_files; skip split; skip stream_drop_count; skip dump_delay; skip websnapshot_soak
fi

if [ ${#FAILED[@]} -gt 0 ]; then echo "FAILED: ${FAILED[*]} (logs kept in $OUT)"; exit 1; fi
rm -rf "$OUT"     # ~0.5 GB of test media; kept only when something failed
echo "all tests passed"
