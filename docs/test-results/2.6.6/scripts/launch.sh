#!/bin/zsh
# Launch the operator project N times; count crashes (new .ips) and launches that never answer the API.
S=$SCRATCH; APP=$1; L=$2; N=${3:-12}; AS="$HOME/Library/Application Support/HongMix"; D=~/Library/Logs/DiagnosticReports
w() { perl -e "select(undef,undef,undef,$1)"; }
crash=0; dead=0
for k in $(seq 1 $N); do
  pgrep -x HongMix >/dev/null && { echo "running before $k"; exit 1; }
  before=$(ls $D | grep -c '^HongMix')
  cp -p $S/bk266/appsup/last-session.bmix "$AS/last-session.bmix"
  open -n "$APP"; up=0
  for i in $(seq 1 60); do curl -s -m1 http://127.0.0.1:8088/api/ | grep -q '<inputs' && { up=1; break; }; pgrep -x HongMix >/dev/null || break; w 0.25; done
  w 8
  pgrep -x HongMix >/dev/null || dead=$((dead+1))
  osascript -e "tell application \"$APP\" to quit" >/dev/null 2>&1
  for i in $(seq 1 60); do pgrep -x HongMix >/dev/null || break; w 0.5; done
  pkill -x HongMix 2>/dev/null; w 1
  after=$(ls $D | grep -c '^HongMix'); (( after > before )) && crash=$((crash+1))
done
echo "$L: $N launches, crashes $crash, gone before quit $dead"
