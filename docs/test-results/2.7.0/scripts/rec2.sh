#!/bin/zsh
# Two record outputs into one folder, started by one StartRecording: each must get its own file.
S=/private/tmp/claude-501/s/385591498750/scratchpad; APP=$1; L=$2; AS="$HOME/Library/Application Support/HongMix"
pgrep -x HongMix >/dev/null && { echo running; exit 1; }
cp $S/t266/recproj.bmix "$AS/last-session.bmix"; rm -rf $S/t266/rec; mkdir -p $S/t266/rec
w() { perl -e "select(undef,undef,undef,$1)"; }; api() { curl -s -m5 "http://127.0.0.1:8088/api/?$1" >/dev/null; }
open -n "$APP"; for i in $(seq 1 80); do curl -s -m1 http://127.0.0.1:8088/api/ | grep -q '<inputs' && break; w 0.5; done; w 5
for r in 1 2 3; do api "Function=StartRecording"; w 3; api "Function=StopRecording"; w 2; done
osascript -e "tell application \"$APP\" to quit"; for i in $(seq 1 60); do pgrep -x HongMix >/dev/null || break; w 0.5; done
echo "$L: 3 x StartRecording with 2 record outputs → $(ls $S/t266/rec | wc -l | tr -d ' ') files (want 6): $(ls $S/t266/rec | tr '\n' ' ')"
