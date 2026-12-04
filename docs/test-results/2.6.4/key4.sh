#!/bin/zsh
# 4 × 4K59.94 green-screen clips on a 1080p59.94 canvas, all playing: input 1 on Program, 2 on Preview, 3 and 4 as overlays.
# Keying off / classic key / advanced key (#75). 30 s: drops, render max, HongMix GPU.
S=$SCRATCH; APP=$1; V=$2; AS="$HOME/Library/Application Support/HongMix"
w() { perl -e "select(undef,undef,undef,$1)"; }
api() { curl -s -m5 "http://127.0.0.1:8088/api/?$1" >/dev/null; }
st() { curl -s -m2 http://127.0.0.1:8088/api/ | grep -o '<renderStats[^>]*' | sed -E 's/.*maxMs="([^"]*)" dropped="([^"]*)" uiStallMs="([^"]*)".*/\1 \2 \3/'; }
pgrep -x HongMix >/dev/null && { echo running; exit 1; }
cp $S/media/key4-$V.bmix "$AS/last-session.bmix"
open -n "$APP"; for i in $(seq 1 80); do curl -s -m1 http://127.0.0.1:8088/api/ | grep -q '<inputs' && break; w 0.25; done; w 4
api "Function=DismissSheet"; for n in 1 2 3 4; do api "Function=LoopOn&Input=$n"; api "Function=Play&Input=$n"; done
api "Function=CutDirect&Input=1"; api "Function=PreviewInput&Input=2"; api "Function=OverlayInput1In&Input=3"; api "Function=OverlayInput2In&Input=4"; w 5
r=($(st)); d0=${r[2]}; mx=0
for t in $(seq 1 30); do r=($(st)); (( ${r[1]%.*} > mx )) && mx=${r[1]%.*}; w 1; done
r=($(st)); g=$(python3 -I $S/gpuproc.py 6 | grep -E 'HongMix$' | awk '{print $1}')
echo "key $V: 30 s drops $(( ${r[2]} - d0 )) | render max ${mx} ms | HongMix GPU $g"
osascript -e "tell application \"$APP\" to quit" >/dev/null 2>&1; for i in $(seq 1 60); do pgrep -x HongMix >/dev/null || break; w 0.5; done; pkill -x HongMix 2>/dev/null; w 1
