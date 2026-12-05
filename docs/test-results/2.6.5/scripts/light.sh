#!/bin/zsh
# #82: 3 animated Web Browser inputs off air, a clip on Program, NDI/external output started (no receiver).
# CPU of HongMix + its helpers over 20 s, HongMix GPU, drops. $3 = 1 turns the "light unseen inputs" option on.
S=$SCRATCH; APP=$1; L=$2; OPT=${3:-0}; AS="$HOME/Library/Application Support/HongMix"
w() { perl -e "select(undef,undef,undef,$1)"; }
api() { curl -s -m5 "http://127.0.0.1:8088/api/?$1" >/dev/null; }
enc() { python3 -I -c 'import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1"; }
drops() { curl -s -m3 http://127.0.0.1:8088/api/ | grep -o '<renderStats[^>]*' | grep -o ' dropped="[0-9]*"' | head -1 | grep -o '[0-9]*'; }
pgrep -x HongMix >/dev/null && { echo running; exit 1; }
defaults write com.hongseunghoon.HongMix lightUnseenInputs -bool $([ $OPT = 1 ] && echo true || echo false)
rm -f "$AS/last-session.bmix"
open -n "$APP"; for i in $(seq 1 80); do curl -s -m1 http://127.0.0.1:8088/api/ | grep -q '<inputs' && break; w 0.25; done; w 2
api "Function=DismissSheet"
api "Function=AddInput&Value=$(enc "Video|$S/media/bars.mp4")"; api "Function=Play&Input=1"; api "Function=LoopOn&Input=1"
for n in 1 2 3; do api "Function=AddInput&Value=$(enc "Browser|file://$S/media/anim.html")"; done
api "Function=CutDirect&Input=1"; api "Function=PreviewInput&Input=1"; api "Function=StartExternal"; w 10
open -a "$APP"; w 2
pid=$(pgrep -x HongMix | head -1)
d0=$(drops)
cpu=$(for k in $(seq 1 10); do ps -A -o %cpu=,command= | grep -F 'HongMix.app/' | grep -v grep | awk '{s+=$1} END {print s}'; w 2; done | awk '{s+=$1;n++} END {printf "%.0f", s/n}')
g=$(python3 -I $S/gpuproc.py 10 | grep -E 'HongMix$' | awk '{print $1}')
d1=$(drops)
echo "$L opt=$OPT: CPU HongMix+helpers ${cpu}% | GPU $g | drops $((d1-d0))"
api "Function=CutDirect&Input=2"; w 0.15; api "Function=CutDirect&Input=1"; w 1; d2=$(drops)
echo "   cut to a browser and back: drops $((d2-d1))"
osascript -e "tell application \"$APP\" to quit" >/dev/null 2>&1
for i in $(seq 1 60); do pgrep -x HongMix >/dev/null || break; w 0.5; done; pkill -x HongMix 2>/dev/null; w 1
