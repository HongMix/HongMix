#!/bin/bash
# Long 1920x1080 code clip for long delays: one detailed still (as a fixed camera on a table), numbered pictures, sound as in mksyncclip.sh. As detailed as makes
# every picture on its own (Replay) about <mbps> in HEVC.   mkstillclip.sh <out.mov> <pictures, a multiple of 120> <offset> <seed> <mbps>
set -euo pipefail
OUT=$1; NP=$2; OFF=$3; SEED=$4; MB=$5; FF=${HOMEBREW_PREFIX:-/opt/homebrew}/opt/ffmpeg-full/bin/ffmpeg; [ -x "$FF" ] || FF=ffmpeg
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; DUR=$(echo "scale=6; $NP*1001/60000" | bc); AS=$((NP * 1001 * 48 / 60))
for B in 0.3 0.6 0.9 1.3 1.8 2.5 3.5 5 8; do
  "$FF" -v error -y -f lavfi -i "mandelbrot=s=1920x1080:maxiter=3000:start_scale=$(echo "scale=4; 0.6/$SEED" | bc):start_x=-0.743643$SEED:start_y=-0.131825$SEED" -f lavfi -i "color=gray:s=1920x1080,noise=alls=40:all_seed=$SEED" \
    -filter_complex "[0:v]format=yuv420p[a];[1:v]format=yuv420p[b];[a][b]blend=all_mode=overlay:all_opacity=0.6,gblur=sigma=$B,format=yuv420p" -frames:v 1 "$T/t.png"
  "$FF" -v error -y -loop 1 -framerate 60000/1001 -i "$T/t.png" -frames:v 60 -c:v hevc_videotoolbox -g 1 -q:v 65 -pix_fmt nv12 "$T/t.mp4"
  SZ=$(stat -f %z "$T/t.mp4"); M=$((SZ * 8 * 60 / 60 / 1000000)); echo "blur $B: $M Mb/s"; [ $M -gt "$MB" ] || break
done
"$FF" -v error -y -loop 1 -framerate 60000/1001 -i "$T/t.png" \
  -f lavfi -i "color=c=gray:s=24x1:r=60000/1001:d=$DUR,format=gray,geq=lum='255*mod(floor((N+$OFF)/pow(2\,23-X))\,2)'" \
  -f lavfi -i "aevalsrc='0.2*sin(2*PI*440*t)|0.5*sin(2*PI*1000*mod(t\,2.002))*lt(mod(t\,2.002)\,0.02)':s=48000:d=$(echo "$DUR+1" | bc)" \
  -filter_complex "[0:v]format=yuv420p[p];[1:v]scale=1920:60:flags=neighbor,format=yuv420p[c];[p][c]overlay=0:0[v];[2:a]atrim=end_sample=$AS[a]" \
  -map "[v]" -map "[a]" -frames:v "$NP" -c:v libx264 -preset ultrafast -tune stillimage -crf 22 -g 60 -c:a pcm_s16le -f mov "$OUT.part" && mv "$OUT.part" "$OUT"
ls -la "$OUT" | awk '{print $5/1e9 " GB"}'
