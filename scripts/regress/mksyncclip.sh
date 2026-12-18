#!/bin/bash
# Code clip (see mkcodeclip.sh) at any rate, with sound that can be checked against the picture:
#   left  = a steady 440 Hz tone (a gap or a click shows as a break in the sine)
#   right = a 20 ms 1 kHz burst starting exactly with every frame whose number is a multiple of <per>
#   mksyncclip.sh <out.mp4> <minutes> <fps num> <fps den> <per> [offset added to every number]
set -euo pipefail
OUT=$1; MIN=$2; N=$3; D=$4; PER=$5; OFF=${6:-0}; DUR=$((MIN * 60))
FF=${HOMEBREW_PREFIX:-/opt/homebrew}/opt/ffmpeg-full/bin/ffmpeg; [ -x "$FF" ] || FF=ffmpeg
"$FF" -v error -y \
  -f lavfi -i "color=c=gray:s=24x1:r=$N/$D:d=$DUR,format=gray,geq=lum='255*mod(floor((N+$OFF)/pow(2\,23-X))\,2)'" \
  -f lavfi -i "aevalsrc='0.2*sin(2*PI*440*t)|0.5*sin(2*PI*1000*mod(t\,$PER*$D/$N))*lt(mod(t\,$PER*$D/$N)\,0.02)':s=48000:d=$DUR" \
  -filter_complex "[0:v]scale=960:30:flags=neighbor,pad=960:540:0:0:color=0x404040,format=yuv420p[v]" \
  -map "[v]" -map 1:a -c:v libx264 -preset ultrafast -tune stillimage -g $((PER * 2)) -c:a pcm_s16le -f mov "$OUT"
