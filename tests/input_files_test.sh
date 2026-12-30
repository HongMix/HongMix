#!/bin/bash
# Files as inputs: end of a clip, long stills, missing and unreadable files, a List file taken back, rotation (real time, ~10 min).
#   bash tests/input_files_test.sh [other mc_input.c]
# With an argument: that mc_input.c instead (to show the old code fails; what it does not have yet answers 0).
set -u
cd "$(dirname "$0")/.."
SRC_INPUT="${1:-Sources/Core/mc_input.c}"
export HOMEBREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
PKG="libavformat libavcodec libavutil libswscale libswresample"
FFP="$HOMEBREW_PREFIX/opt/ffmpeg-full"; [ -d "$FFP/lib/pkgconfig" ] || FFP="$HOMEBREW_PREFIX/opt/ffmpeg"
export PKG_CONFIG_PATH="$FFP/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
FFMPEG="$FFP/bin/ffmpeg"; [ -x "$FFMPEG" ] || FFMPEG=ffmpeg
SRTD="$HOMEBREW_PREFIX/opt/srt"
W="${TMPDIR:-/tmp}/hm-input-files-test"; rm -rf "$W"; mkdir -p "$W"
BIN="$W/input_files_test"
OLD=(); for f in holds_picture open_failed cancel_next; do
  grep -q "^int mc_input_$f" "$SRC_INPUT" || OLD+=("int mc_input_$f(void *in) { (void)in; return 0; }")
done
printf '%s\n' "/* not in this mc_input.c */" ${OLD[@]+"${OLD[@]}"} > "$W/missing.c"
cc -std=gnu11 -O2 -Dav_read_frame=test_read_frame -Dav_hwdevice_ctx_create=test_hwdevice -DMC_PACE_GAP=test_pace_gap -ISources/Core -I"$SRTD/include" tests/input_files_test.c "$SRC_INPUT" "$W/missing.c" \
  tests/core_stubs.c Sources/Core/mc_pixel.c Sources/Core/mc_srt.c -L"$SRTD/lib" -lsrt -Wl,-rpath,"$SRTD/lib" -o "$BIN" \
  $(pkg-config --cflags --libs $PKG) -Wl,-rpath,"$FFP/lib" -lpthread -lm \
  -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation || exit 1
ff() { "$FFMPEG" -hide_banner -loglevel error -y "$@" || exit 1; }
V=(-c:v libx264 -pix_fmt yuv420p -g 25)
clip() { ff -f lavfi -i testsrc2=size=640x360:rate=25 -f lavfi -i sine=frequency=440:sample_rate=48000 -t "$2" "${V[@]}" -c:a aac "$W/$1.mp4"; }
clip a 2; clip b 6
ff -f lavfi -i testsrc2=size=640x360:rate=25:duration=1 -f lavfi -i sine=frequency=440:sample_rate=48000:duration=6 "${V[@]}" -c:a aac "$W/short.mp4"
ff -f lavfi -i testsrc2=size=640x360:rate=25:duration=10 -f lavfi -i sine=frequency=440:sample_rate=48000:duration=10 \
  -vf "select='lt(t,1)+gte(t,9)'" -fps_mode vfr "${V[@]}" -c:a aac "$W/vfr.mp4"
ff -f lavfi -i testsrc2=size=640x360:rate=1:duration=4 "${V[@]}" "$W/slow.mp4"
ff -i "$W/a.mp4" -map 0:v -c copy "$W/v.mp4"
ff -i "$W/a.mp4" -map 0:a -c copy "$W/sound.m4a"
ff -i "$W/a.mp4" "${V[@]}" -bf 0 -c:a copy "$W/plain.mp4"              # no B-frames
ff -i "$W/vfr.mp4" -fps_mode vfr "${V[@]}" -bf 0 -c:a copy "$W/vfrnob.mp4"
ff -f lavfi -i testsrc2=size=640x360:rate=24000/1001 -frames:v 48 "${V[@]}" "$W/f23.mp4"
ff -f lavfi -i testsrc2=size=640x360:rate=60000/1001 -frames:v 120 "${V[@]}" "$W/f59.mp4"
ff -f lavfi -i testsrc2=size=640x360:rate=60000/1001 -f lavfi -i sine=frequency=440:sample_rate=48000 -t 3 "${V[@]}" -c:a aac "$W/l59.mp4"
# sound that says where it is (sample = seconds / 40), for the speed changes
S40="aevalsrc=t/40|t/40:s=48000"
ff -f lavfi -i testsrc2=size=640x360:rate=50:duration=16 -f lavfi -i "$S40:d=16" "${V[@]}" -bf 0 -c:a pcm_f32le "$W/place.mov"
ff -f lavfi -i testsrc2=size=640x360:rate=50:duration=3 -f lavfi -i "$S40:d=3" "${V[@]}" -bf 0 -c:a pcm_f32le "$W/place3.mov"
ff -f lavfi -i "$S40:d=16" -c:a pcm_f32le "$W/place.wav"
ff -f lavfi -i testsrc2=size=640x360:rate=25:duration=30 -f lavfi -i "$S40:d=30" -vf "select='lt(t,1)+gte(t,28)'" -fps_mode vfr "${V[@]}" -bf 0 -c:a pcm_f32le "$W/placestill.mov"
clip five 5
# 4K60 with much to decode and a changing rate (the decoder then holds no picture back: nothing in reserve at the start), and one whose sound lies 3 s ahead of its pictures in the file
ff -f lavfi -i "testsrc2=size=3840x2160:rate=60000/1001:duration=9,noise=alls=30:allf=t" -f lavfi -i "$S40:d=9" -vf "select='lt(t,4)+gte(n,530)'" -fps_mode vfr -c:v hevc_videotoolbox -b:v 160M -tag:v hvc1 -g 60 -c:a pcm_f32le "$W/heavy.mov"
clip j8 8; ff -i "$W/j8.mp4" "${V[@]}" -bf 0 -c:a aac -ar 44100 "$W/even.flv"
python3 -I - "$W" <<'E'
import sys
W = sys.argv[1]; d = open(f"{W}/even.flv", "rb").read(); o = 13; r = []
while o + 11 <= len(d):
    n = int.from_bytes(d[o + 1:o + 4], "big") + 15
    ts = int.from_bytes(d[o + 4:o + 7], "big") | d[o + 7] << 24
    r.append((-1 if d[o] == 18 or d[o + 12] == 0 else max(0, ts - 3000) if d[o] == 8 else ts, len(r), d[o:o + n])); o += n
open(f"{W}/ahead.flv", "wb").write(d[:13] + b"".join(x[2] for x in sorted(r, key=lambda x: x[:2])))
E
ff -i "$W/vfr.mp4" -vf scale=3840:2160 -fps_mode vfr "${V[@]}" -preset ultrafast -bf 0 -c:a copy "$W/big.mp4"
# one picture a second, and one every 6 s, with sound
ff -f lavfi -i testsrc2=size=640x360:rate=1:duration=8 -f lavfi -i sine=frequency=440:sample_rate=48000:duration=8 "${V[@]}" -bf 0 -c:a aac "$W/slide1.mp4"
ff -f lavfi -i testsrc2=size=640x360:rate=1:duration=18 -f lavfi -i sine=frequency=440:sample_rate=48000:duration=18 \
  -vf "select='not(mod(n,6))'" -fps_mode vfr "${V[@]}" -bf 0 -c:a aac "$W/slide6.mp4"
# time stamps that jump: two recordings of 4 s in one FLV, the second one 60 s later, as after a reconnect
clip j 4
ff -i "$W/j.mp4" "${V[@]}" -bf 0 -c:a aac -ar 44100 "$W/j1.flv"; ff -i "$W/j1.flv" -c copy -output_ts_offset 60 "$W/j2.flv"; ff -i "$W/j1.flv" -c copy -output_ts_offset 13 "$W/j3.flv"
python3 -I - "$W" <<'E'
import sys
W = sys.argv[1]
def tags(name):
    d = open(f"{W}/{name}", "rb").read(); o = 13; r = []
    while o + 11 <= len(d):
        n = int.from_bytes(d[o + 1:o + 4], "big") + 15; r.append(d[o:o + n]); o += n
    return d[:13], b"".join(x for x in r if x[0] != 18)
h, a = tags("j1.flv"); _, b = tags("j2.flv")
open(f"{W}/jump.flv", "wb").write(h + a + b)
_, b = tags("j3.flv")
open(f"{W}/quiet.flv", "wb").write(h + a + b)
E
# the same with 9 s, as MP4: as ffmpeg writes it (broken off), as Apple's writer names its tracks (a screen recording that was quiet), and ffmpeg's copy of such a one
ff -i "$W/quiet.flv" -c copy "$W/quietlavf.mp4"
ff -i "$W/quiet.flv" -c copy -fflags +bitexact -metadata:s:v handler_name="Core Media Video" "$W/quiet.mp4"
ff -i "$W/quiet.mp4" -c copy "$W/quietcopy.mp4"
# slides without sound: 0, 2 and 64 s
ff -f lavfi -i testsrc2=size=640x360:rate=1:duration=66 -vf "select='eq(n,0)+eq(n,2)+eq(n,64)'" -fps_mode vfr "${V[@]}" -bf 0 "$W/slides64.mp4"
# Matroska that states 25 pictures a second and has a still of 8 s; an MP4 with many pictures around one still of 3 s
ff -i "$W/vfrnob.mp4" -c copy -r 25 "$W/still.mkv"
ff -f lavfi -i testsrc2=size=640x360:rate=25:duration=12 -vf "select='lt(t,4)+gte(t,7)'" -fps_mode vfr "${V[@]}" -bf 0 "$W/onestill.mp4"
ff -f lavfi -i testsrc2=size=1920x1080:rate=60000/1001:duration=6 -f lavfi -i "$S40:d=6" -c:v h264_videotoolbox -b:v 30M -g 60 -c:a pcm_f32le "$W/hd60.mkv"
ff -i "$W/jump.flv" -c copy "$W/jump.mkv"; ff -i "$W/jump.flv" -c copy "$W/jump.mp4"
ff -f lavfi -i testsrc2=size=640x360:rate=25:duration=8 -vf "setpts='if(gte(N,100),PTS+90/TB,PTS)'" -fps_mode vfr "${V[@]}" -bf 0 "$W/jumpv.mkv"      # no sound
ff -i "$W/jumpv.mkv" -f lavfi -i sine=frequency=440:sample_rate=48000:duration=4 -map 0:v -map 1:a -c:v copy -c:a aac "$W/jumpend.mkv"   # its sound ends there
r=0
t() { echo "== $*"; "$BIN" "$@" || r=1; }
t tail "$W/a.mp4"
t slowtail "$W/a.mp4"
t markout "$W/b.mp4"
t shortpic "$W/short.mp4"
t freeze "$W/b.mp4"
t vfr "$W/vfr.mp4"
t pausestill "$W/vfrnob.mp4"
export HW=1                     # decoded by the Mac's video hardware, as the app does (without: ten pictures wait in the decoder's threads)
t playstill "$W/vfrnob.mp4"
t pausestill "$W/vfrnob.mp4"
t outstill "$W/vfrnob.mp4"
unset HW
t slides "$W/slide1.mp4" 8 1
t slides "$W/slide6.mp4" 3 6
t jump "$W/jump.flv"
t jump "$W/jump.mkv"
t jump "$W/jump.mp4"
t jump "$W/jumpv.mkv" 90 silent
t jump "$W/jumpend.mkv" 90 silent
t seekjump "$W/jump.mp4"
t jump "$W/quietlavf.mp4" 13
t jump "$W/quietcopy.mp4" 13
HW=1 t meant "$W/quiet.mp4" 9 200 1 8
HW=1 t meant "$W/quiet.mp4" 9 200 4 0
t meant "$W/slides64.mp4" 62 3 4 0
rate=$("$FFP/bin/ffprobe" -v error -select_streams v -show_entries stream=avg_frame_rate -of csv=p=0 "$W/still.mkv"); case "$rate" in 25/1*) ;; *) echo "FAIL still.mkv states $rate, not 25/1: its tests say nothing"; r=1;; esac
HW=1 t beforestill "$W/still.mkv" 25 40
HW=1 t playstill "$W/still.mkv"
HW=1 t beforestill "$W/onestill.mp4" 100 40
for m in start cue seek loop; do HW=1 t begin "$W/hd60.mkv" $m 0; done
# MKV gives no DTS after a seek: the next round has to be made ready all the same, with Mark In far from a keyframe too
ff -i "$W/hd60.mkv" -c:v h264_videotoolbox -b:v 30M -g 97 -c:a copy "$W/hdmid.mkv"
for k in 1 2 3; do HW=1 STAND=30 t begin "$W/hd60.mkv" loop 0; HW=1 STAND=30 t begin "$W/hdmid.mkv" loop 0; done
# .ts has no table of keyframes, .flv no streams until their first packet: the same loop. (Not "in time": .ts counts from 1.4 s, .flv keeps the AAC start.)
ff -i "$W/hd60.mkv" -c:v h264_videotoolbox -b:v 20M -g 120 -c:a aac "$W/hd60.ts"
ff -i "$W/hd60.mkv" -c:v h264_videotoolbox -b:v 20M -g 120 -c:a aac "$W/hd60.flv"
# x265 with open GOPs: the pictures after a keyframe show before it. FLV finds by DTS: the keyframe at 1.04 s when Mark In is 1.0
if "$FFMPEG" -hide_banner -encoders 2>/dev/null | grep -q libx265; then
  ff -i "$W/hd60.mkv" -c:v libx265 -preset ultrafast -x265-params "open-gop=1:keyint=61:min-keyint=61:bframes=4:log-level=error" -c:a copy "$W/open.mkv"
  HW=1 STAND=30 t begin "$W/open.mkv" loop 0
fi
ff -i "$W/hd60.mkv" -r 25 "${V[@]}" -bf 3 -g 26 -sc_threshold 0 -c:a aac "$W/bf25.flv"
NOSYNC=1 HW=1 STAND=60 t begin "$W/bf25.flv" loop 0
# far into the file, one picture before a keyframe (at 21.92 s)
ff -f lavfi -i testsrc2=size=1280x720:rate=25:duration=30 -f lavfi -i sine=r=48000:d=30 "${V[@]}" -bf 3 -g 26 -sc_threshold 0 -c:a aac "$W/far.flv"
HW=1 t loopmarks "$W/far.flv" 21800 24000 55 25000
HW=1 t loopmarks "$W/hd60.mkv" 1000 3000 120 59940
for f in ts flv; do for k in 1 2; do NOSYNC=1 HW=1 STAND=30 t begin "$W/hd60.$f" loop 0; done; NOSYNC=1 HW=1 STAND=400 t begin "$W/hd60.$f" seek 0; done
HW=1 NOVT=1 t refused "$W/still.mkv" 50
t loopmarks "$W/l59.mp4" 500 1500 60 59940
t loopmarks "$W/b.mp4" 1000 2000 25 25000
t loopmarks "$W/j1.flv" 1000 2000 25 25000 3        # its sound starts 23 ms before the picture; time stamps in whole ms: half a one at each of 6 cuts
for s in 2:2 2:0.1 2:0.03 0.5:2 0.05:1.5 4:2 1.5:1,3:1 2:1,0:0.6 2:0.5,0:0.6,2:0.5 2:0.3,1:0.2,2:0.3; do t speedback "$W/place.mov" $s; done
for s in 2:2.3 0.5:3 4:1.6; do t speedback "$W/place.mov" $s m; done
t speedback "$W/place3.mov" 2:1.5 "n$W/place.mov"
for s in 2:2 0.5:2 4:1.5; do t speedback "$W/place.wav" $s a; done
HW=1 t speedback "$W/placestill.mov" 2:2 s5.2             # 1.2 s, then 2 s at 2x
HW=1 t speedback "$W/placestill.mov" 4:3 s13.2
HW=1 t speedback "$W/placestill.mov" 0.5:2,2:2 s6.2
ff -i "$W/heavy.mov" -vf scale=1920:1080 -fps_mode vfr -c:v h264_videotoolbox -b:v 30M -g 60 -c:a copy "$W/hdvfr.mov"
ff -f lavfi -i testsrc2=size=640x360:rate=25:duration=1 -f lavfi -i sine=frequency=440:sample_rate=48000:duration=2 "${V[@]}" -c:a aac "$W/tail1.mp4"
for m in start cue seek loop loopall; do HW=1 t begin "$W/heavy.mov" $m 0; done
HW=1 t begin "$W/place3.mov" next 0 "$W/heavy.mov"
HW=1 t begin "$W/hdvfr.mov" loop 0
HW=1 VTMOST=1 t begin "$W/hdvfr.mov" loop
HW=1 t loopstress "$W/hdvfr.mov" 20
for d in 8 2; do ff -f lavfi -i testsrc2=size=640x360:rate=25:duration=$d -f lavfi -i sine=frequency=440:sample_rate=48000:duration=$d "${V[@]}" -c:a aac -f mpegts "$W/part$d.ts"; done
cat "$W/part8.ts" "$W/part2.ts" > "$W/back.ts"      # an encoder that started again: 8 s, then the stamps begin anew
t stampsback "$W/back.ts" 10
cat "$W/part2.ts" "$W/part2.ts" "$W/part2.ts" > "$W/back3.ts"
t stampsback "$W/back3.ts" 6
HW=1 t stampsback "$W/back3.ts" 6
t pausedseek "$W/a.mp4" "$W/b.mp4"
CUTREAD=80 t cutread "$W/b.mp4"
t shortloop "$W/b.mp4"
t shortloop "$W/hdvfr.mov"                  # decoded in software: the second decoder comes further than the round lasts
ff -i "$W/heavy.mov" -an -c copy "$W/heavymute.mov"
HW=1 t cuedend "$W/heavymute.mov"
ff -f lavfi -i testsrc2=size=3840x2160:rate=30:duration=2 -c:v hevc_videotoolbox -b:v 40M -tag:v hvc1 -g 30 "$W/mute4k.mov"      # constant rate
t cuedend "$W/v.mp4" 4 40000
HW=1 t cuedend "$W/mute4k.mov" 4 33333
t cuedsound "$W/a.mp4" 40000
t cuedsound "$W/place3.mov" 20000 1
t cuedgo "$W/a.mp4" "$W/b.mp4"
t cuedgo "$W/a.mp4" loop
ff -f lavfi -i testsrc2=size=640x360:rate=1:duration=1 -f lavfi -i sine=frequency=440:sample_rate=48000:duration=1 "${V[@]}" -c:a aac "$W/onesound.mp4"      # one picture with sound
ff -i "$W/onesound.mp4" -c:v mjpeg -pix_fmt yuvj420p -c:a pcm_s16le "$W/onesound.mov"
t cuedstill "$W/onesound.mp4" 0 1
t cuedstill "$W/onesound.mov" 0 1
ff -f lavfi -i testsrc2=size=640x360:rate=1/5:duration=5 -c:v mjpeg -pix_fmt yuvj420p "$W/one.mov"      # one picture, 5 s
t cuedstill "$W/one.mov" 0 5
ff -f lavfi -i testsrc2=size=640x360:rate=1:duration=4 -c:v mjpeg -pix_fmt yuvj420p "$W/slides.mov"
for a in 0 1 3; do t cuedstill "$W/slides.mov" $a 1; done
t cuedstill "$W/slow.mp4" 0 1
t cuedstill "$W/slow.mp4" 1 1
t cuedstill "$W/slow.mp4" 3 1
t cuedgo "$W/v.mp4" "$W/b.mp4"
t cuedgo "$W/v.mp4" loop
HW=1 t cuedgo "$W/mute4k.mov" "$W/b.mp4"
HW=1 t cuedgo "$W/mute4k.mov" loop
t loopstress "$W/b.mp4" 10             # decoded in software, B-frames
t slowahead "$W/ahead.flv"
t slownext "$W/tail1.mp4" "$W/five.mp4"
t speedend "$W/b.mp4" "$W/five.mp4"
HW=1 t refused "$W/vfrnob.mp4" 50
HW=1 NOVT=1 t refused "$W/vfrnob.mp4" 50
HW=1 NOVT=1 t refused "$W/vfr.mp4" 50                      # B-frames
HW=1 NOVT=1 t refused "$W/big.mp4" 50 late                 # 4K
t missing "$W/nothing.mp4"
t cancel "$W/a.mp4" "$W/b.mp4"
t seekrace "$W/b.mp4"
t droprate "$W/b.mp4"
t seekstill "$W/vfr.mp4"
t seekend "$W/v.mp4" 1960 2000
t seekend "$W/a.mp4" 1960 2000
t seekend "$W/plain.mp4" 1960 2000
t seekend "$W/f23.mp4" 1960 2002
t seekend "$W/f59.mp4" 1985 2002
t seekendplay "$W/a.mp4" 1960 "$W/b.mp4"
t seekendplay "$W/plain.mp4" 1960 "$W/b.mp4"
t seeksound "$W/sound.m4a"
t seekshort "$W/short.mp4"
t soundrace "$W/short.mp4"
t seekvfr "$W/vfr.mp4" b
t seekvfr "$W/vfrnob.mp4"
t seekslow "$W/slow.mp4"
t lateloop "$W/slow.mp4"
t readerror "$W/b.mp4"
t deaddisk "$W/b.mp4"
# rotation and mirroring as the file says: compared with the picture ffmpeg turns itself
shape() {   # name w h, options before -i …
  local n="$1" w="$2" h="$3"; shift 3
  ff "$@" -i "$W/a.mp4" -map 0:v -c copy "$W/$n.mp4"
  ff -i "$W/$n.mp4" -frames:v 1 -f rawvideo -pix_fmt gray -vf "scale=out_range=tv,format=yuv420p,extractplanes=y" "$W/$n.gray"
  t shape "$W/$n.mp4" "$W/$n.gray" "$w" "$h" 1
}
shape r90 360 640 -display_rotation 90
shape r180 640 360 -display_rotation 180
shape r270 360 640 -display_rotation 270
shape hflip 640 360 -display_rotation 0 -display_hflip
shape vflip 640 360 -display_rotation 0 -display_vflip
shape r90h 360 640 -display_rotation 90 -display_hflip
shape r270v 360 640 -display_rotation 270 -display_vflip
t shape "$W/r90.mp4" - 640 360 0                     # an input of an older project: as it was
ff -f lavfi -i testsrc2=size=480x360:rate=25:duration=1 -vf setsar=4/3 "${V[@]}" "$W/sar.mp4"
ff -i "$W/sar.mp4" -frames:v 1 -vf "scale=640:360,setsar=1,format=yuv420p,extractplanes=y" -f rawvideo -pix_fmt gray "$W/sar.gray"
t shape "$W/sar.mp4" "$W/sar.gray" 640 360 1
rm -rf "$W"
[ $r = 0 ] && echo PASS || echo FAIL
exit $r
