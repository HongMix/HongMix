#!/bin/zsh
# #83: requests ending in a bare "?" must not crash HongMix.
S=$SCRATCH; APP=$1; L=$2; AS="$HOME/Library/Application Support/HongMix"; D=~/Library/Logs/DiagnosticReports
w() { perl -e "select(undef,undef,undef,$1)"; }
pgrep -x HongMix >/dev/null && { echo running; exit 1; }
before=$(ls $D | grep -c '^HongMix'); rm -f "$AS/last-session.bmix"
open -n "$APP"; for i in $(seq 1 80); do curl -s -m1 http://127.0.0.1:8088/api/ | grep -q '<inputs' && break; w 0.25; done; w 2
out=""
for u in '/api/?' '/api?' '/?' '/thumb?' '/stream.mjpg?' '/videocue/thumb?' '/api/?Function=' '/api/?&&=&'; do
  c=$(printf 'GET %s HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n' "$u" | nc -w 3 127.0.0.1 8088 | head -1 | awk '{print $2}'); w 0.5
  pgrep -x HongMix >/dev/null && out="$out $u=$c" || { out="$out $u=CRASH"; break; }
done
echo "$L:$out"
osascript -e "tell application \"$APP\" to quit" >/dev/null 2>&1; for i in $(seq 1 60); do pgrep -x HongMix >/dev/null || break; w 0.5; done; pkill -x HongMix 2>/dev/null; w 1
echo "$L crash reports: $(( $(ls $D | grep -c '^HongMix') - before ))"
