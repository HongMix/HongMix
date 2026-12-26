#!/bin/bash
# Seamless "New file every N min" split (mc_output_split): no frame lost, file 2 starts with a keyframe
# at pts ≈ 0, audio as long as video in both files, both decode cleanly. mp4/mov/ts, H.264 (VideoToolbox
# and libx264), HEVC, ProRes. With a broadcast delay too (2 s; 5 s = the old file still waits at the stop), and the time of day:
# file 2's timecode follows file 1's last picture.
set -u
cd "$(dirname "$0")/.."
export HOMEBREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
PKG="libavformat libavcodec libavutil libswscale libswresample"
FFP="$HOMEBREW_PREFIX/opt/ffmpeg-full"; [ -d "$FFP/lib/pkgconfig" ] || FFP="$HOMEBREW_PREFIX/opt/ffmpeg"
export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
FFMPEG="$FFP/bin/ffmpeg"; [ -x "$FFMPEG" ] || FFMPEG=ffmpeg
FFPROBE="$FFP/bin/ffprobe"; [ -x "$FFPROBE" ] || FFPROBE=ffprobe
SRTD="$HOMEBREW_PREFIX/opt/srt"
W="${TMPDIR:-/tmp}/hm-split-test"; rm -rf "$W"; mkdir -p "$W"
BIN="$W/split_test"
cc -std=gnu11 -O2 -ISources/Core -I"$SRTD/include" tests/split_test.c Sources/Core/mc_output.c Sources/Core/mc_movie.c Sources/Core/mc_cc608.c \
  tests/core_stubs.c Sources/Core/mc_pixel.c Sources/Core/mc_srt.c -L"$SRTD/lib" -lsrt -Wl,-rpath,"$SRTD/lib" -o "$BIN" \
  $(pkg-config --cflags --libs $PKG) -Wl,-rpath,$FFP/lib -lpthread -lm \
  -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation || exit 1
fail=0
for case in "mp4 h264" "mov h264" "ts h264" "mov prores" "mp4 h264 sw" "mov hevc" "mp4 h264 hw 2000" "mov h264 hw 5000" "ts h264 hw 2000" "mp4 h264 hw 5000 5000"; do
  set -- $case
  ext=$1; codec=$2; sw=${3:-}; export DELAY_MS=${4:-0}; unset STOP_SLOW; [ -n "${5:-}" ] && export STOP_SLOW=$5      # slow after the stop: over 12 s, nothing may be lost
  f1="$W/a_$codec$sw$DELAY_MS${5:-}.$ext"; f2="$W/b_$codec$sw$DELAY_MS${5:-}.$ext"
  echo "== $codec .$ext $sw delay $DELAY_MS ms${5:+, the disk $5 ms slower after the stop}"
  "$BIN" "$f1" "$f2" "$codec" $sw > "$W/run.txt" 2> "$W/run.log" || { cat "$W/run.log"; fail=1; continue; }
  for f in "$f1" "$f2"; do
    "$FFPROBE" -v error -select_streams v -show_entries frame=pts_time,key_frame -of csv=p=0 "$f" > "$f.v"
    "$FFPROBE" -v error -select_streams a -show_entries frame=pts_time,nb_samples -of csv=p=0 "$f" > "$f.a"
    "$FFMPEG" -hide_banner -v error -i "$f" -f null - > "$f.dec" 2>&1
    "$FFPROBE" -v error -select_streams v -show_entries stream_tags=timecode -of csv=p=0 "$f" > "$f.tc"
  done
  # 2.9.2: HEVC in mp4/mov must be tagged hvc1 in every file (file 2 was hev1: QuickTime refused it)
  if [ "$codec" = hevc ]; then
    for f in "$f1" "$f2"; do
      # ffprobe names the picture twice in a file with a timecode (once in its stream group): by its number, one track is one line
      tag=$("$FFPROBE" -v error -select_streams v -show_entries stream=index,codec_tag_string -of csv=p=0 "$f" | grep -v '^$' | sort -u)
      if [ "$tag" = 0,hvc1 ]; then echo "  ok    $(basename "$f") tagged hvc1"; else echo "  FAIL  $(basename "$f") tagged '$tag' (want 0,hvc1)"; fail=1; fi
    done
  fi
  python3 - "$W/run.txt" "$f1" "$f2" <<'PY' || fail=1
import sys
run = dict(l.strip().split('=', 1) for l in open(sys.argv[1]) if '=' in l)
ok = True
def check(cond, msg):
    global ok
    print(("  ok    " if cond else "  FAIL  ") + msg)
    ok = ok and cond
def rows(p):
    out = []
    for l in open(p):
        parts = [x for x in l.strip().split(',') if x != '']
        if len(parts) >= 2: out.append(parts)
    return out
pushed = int(run['frames_pushed'])
print(f"  encoder {run['encoder']}, split_rc {run['split_rc']}, encoded {run['frames_encoded']}, dropped {run['frames_dropped']}")
check(run['split_rc'] == '0', "mc_output_split accepted")
check(run['current_file_ok'] == '1', "mc_output_current_file reports the new file")
n = []
for f in sys.argv[2:]:
    v = rows(f + '.v'); a = rows(f + '.a')
    # csv order follows -show_entries order inside [FRAME]: key_frame,pts_time / pts_time,nb_samples
    vk = [(float(r[1]) if r[1] != 'N/A' else None, int(r[0])) for r in v]
    vdur = len(vk) / 30.0
    asamp = sum(int(r[1]) for r in a)
    adur = asamp / 48000.0
    a0 = float(a[0][0]) if a else float('nan')
    dec = open(f + '.dec').read().strip()
    name = f.rsplit('/', 1)[1]
    print(f"  {name}: {len(vk)} frames ({vdur:.3f} s), first pts {vk[0][0]:.3f} key={vk[0][1]}; audio {adur:.3f} s from {a0:.3f}")
    check(vk[0][1] == 1, f"{name} starts with a keyframe")
    check(abs(vk[0][0]) < 0.05 or name.endswith('.ts'), f"{name} video starts at ~0")
    check(abs(adur - vdur) < 0.05, f"{name} audio length ≈ video length (diff {1000*(adur-vdur):.0f} ms)")
    check(dec == '', f"{name} decodes without errors" + ('' if dec == '' else ': ' + dec[:200]))
    n.append(len(vk))
check(n[0] + n[1] == pushed, f"frames file1 + file2 = {n[0]} + {n[1]} = {n[0]+n[1]} (pushed {pushed})")
check(int(run['frames_dropped']) == 0, "encoder dropped no frames")
check(run['end_lost'] == '0' and run['close_errors'] == '0', f"nothing of the end left out (the stop took {run['close_s']} s)")
if sys.argv[2].endswith('50005000.mp4'): check(float(run['close_s']) > 12, "the stop took longer than the old 12 s limit")
check(abs(n[0] - 90) <= 3, "cut at ~3 s")
tc = [open(f + '.tc').read().strip().split('\n')[0].strip(',') for f in sys.argv[2:]]
if sys.argv[2].endswith('.ts'):
    check(tc == ['', ''], ".ts has no timecode")
else:
    day = 30 * 86400
    fr = [sum(int(x) * k for x, k in zip(t.replace(';', ':').split(':'), (108000, 1800, 30, 1))) if t.count(':') == 3 else -10**9 for t in tc]
    check(min((fr[0] - int(run['clock_frame'])) % day, (int(run['clock_frame']) - fr[0]) % day) <= 1, f"file 1 begins at the time of day of its first picture ({tc[0]})")
    check((fr[1] - fr[0]) % day == n[0], f"file 2's timecode ({tc[1]}) goes on where file 1 ends")
sys.exit(0 if ok else 1)
PY
done
pictures() { "$FFPROBE" -v error -select_streams v -count_packets -show_entries stream=nb_read_packets -of csv=p=0 "$1" | head -1 | tr -d ,; }
get() { sed -n "s/^$1=//p" "$W/run.txt"; }
say() { if [ "$1" = 1 ]; then echo "  ok    $2"; else echo "  FAIL  $2"; fail=1; fi; }
export DELAY_MS=2000; unset STOP_SLOW
for ext in mp4 ts; do
  echo "== .$ext, delay 2 s: the disk of file 1 is gone right after the split"
  FAIL_OLD=1 "$BIN" "$W/fa.$ext" "$W/fb.$ext" h264 > "$W/run.txt" 2> "$W/run.log"
  n=$(pictures "$W/fb.$ext")
  say "$([ "$(get cut)" -gt 0 ] && echo 1)" "the disk was taken away"
  say "$([ "$(get state_before_stop)" = 2 ] && echo 1)" "still recording (state $(get state_before_stop))"
  say "$([ "$(get main_failed)" = 0 ] && echo 1)" "the new file is not reported as failed"
  say "$([ "${n:-0}" -ge 87 ] && [ "${n:-0}" -le 93 ] && echo 1)" "file 2 has all of its pictures ($n of about 90)"
done
echo "== .mp4, delay 5 s: the disk takes nothing for 15 s after the stop, then goes on"
DELAY_MS=5000 STOP_BLOCK=15000 "$BIN" "$W/ca.mp4" "$W/cb.mp4" h264 > "$W/run.txt" 2> "$W/run.log"
say "$([ "$(get end_lost)" = 0 ] && [ "$(get close_errors)" = 0 ] && [ $(($(pictures "$W/ca.mp4") + $(pictures "$W/cb.mp4"))) = 180 ] && echo 1)" "nothing lost ($(get end_lost)), the stop took $(get close_s) s"
echo "== .mp4, delay 5 s: the disk takes nothing for 8 s, the limit is 4 s here"
DELAY_MS=5000 STOP_BLOCK=8000 STOP_WAIT=4000 "$BIN" "$W/ba.mp4" "$W/bb.mp4" h264 > "$W/run.txt" 2> "$W/run.log"
say "$([ "$(get end_lost)" -gt 0 ] && [ "$(get close_errors)" -gt 0 ] && echo 1)" "what is missing is reported ($(get end_lost) pictures)"
say "$([ "$(get close_s | cut -d. -f1)" -lt 15 ] && echo 1)" "given up in time ($(get close_s) s)"
say "$(grep -q '오래 쓰지 못해' "$W/run.log" && echo 1)" "a warning is given"
[ $fail -eq 0 ] && echo PASS || echo FAIL
exit $fail
