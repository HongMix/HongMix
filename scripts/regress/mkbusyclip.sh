#!/bin/bash
# True 1920x1080 code clip with dense, fast-moving detail (for encoder load), sound as in mksyncclip.sh. A different <seed>
# gives a different picture and direction.   mkbusyclip.sh <out.mov> <seconds> <fps num> <fps den> <per> <offset> <seed> [WxH]
set -euo pipefail
OUT=$1; DUR=$2; N=$3; D=$4; PER=$5; OFF=$6; SEED=$7; SZ=${8:-1920x1080}; W=${SZ%x*}; H=${SZ#*x}
FF=${HOMEBREW_PREFIX:-/opt/homebrew}/opt/ffmpeg-full/bin/ffmpeg; [ -x "$FF" ] || FF=ffmpeg
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# one big detailed still: fractal + fine texture; the clip is a window moving fast across it, plus film grain
"$FF" -v error -y -f lavfi -i "mandelbrot=s=$((W*2))x$((H*2)):maxiter=3000:start_scale=$(echo "scale=4; 0.6/$SEED" | bc):start_x=-0.743643$SEED:start_y=-0.131825$SEED" \
  -f lavfi -i "color=gray:s=$((W*2))x$((H*2)),noise=alls=70:all_seed=$SEED,gblur=sigma=1.2" \
  -filter_complex "[0:v]format=yuv420p[a];[1:v]format=yuv420p[b];[a][b]blend=all_mode=overlay:all_opacity=0.8" -frames:v 1 "$T/t.png"
VX=$((7 + SEED * 4)); VY=$((3 + SEED * 2))
"$FF" -v error -y -loop 1 -framerate "$N/$D" -i "$T/t.png" \
  -f lavfi -i "color=c=gray:s=24x1:r=$N/$D:d=$DUR,format=gray,geq=lum='255*mod(floor((N+$OFF)/pow(2\,23-X))\,2)'" \
  -f lavfi -i "aevalsrc='0.2*sin(2*PI*440*t)|0.5*sin(2*PI*1000*mod(t\,$PER*$D/$N))*lt(mod(t\,$PER*$D/$N)\,0.02)':s=48000:d=$DUR" \
  -filter_complex "[0:v]crop=$W:$H:'abs(mod(n*$VX\,2*$W)-$W)':'abs(mod(n*$VY\,2*$H)-$H)',noise=alls=6:allf=t:all_seed=$SEED,format=yuv420p[p];[1:v]scale=$W:$((H/18)):flags=neighbor,format=yuv420p[c];[p][c]overlay=0:0:shortest=1,format=nv12[v]" \
  -map "[v]" -map 2:a -t "$DUR" -c:v h264_videotoolbox -b:v "${KBPS:-45}M" -g $((PER / 2)) -profile:v high -c:a pcm_s16le -f mov "$OUT"
