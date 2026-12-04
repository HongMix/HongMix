#!/bin/zsh
# Soak on the operator's project: a fade or a cut every 3 s for N minutes; per minute: drops, render max, RSS, CPU.
S=$SCRATCH; APP=$1; L=$2; MIN=${3:-10}; AS="$HOME/Library/Application Support/HongMix"; D=~/Library/Logs/DiagnosticReports
w() { perl -e "select(undef,undef,undef,$1)"; }
api() { curl -s -m5 "http://127.0.0.1:8088/api/?$1" >/dev/null; }
st() { curl -s -m2 http://127.0.0.1:8088/api/ | grep -o '<renderStats[^>]*' | sed -E 's/.*maxMs="([^"]*)" dropped="([^"]*)" uiStallMs="([^"]*)".*/\1 \2 \3/'; }
pgrep -x HongMix >/dev/null && { echo running; exit 1; }
c0=$(ls $D | grep -c '^HongMix')
cp -p $S/bk264/appsup/last-session.bmix "$AS/last-session.bmix"
open -n "$APP"; for i in $(seq 1 80); do curl -s -m1 http://127.0.0.1:8088/api/ | grep -q '<inputs' && break; w 0.5; done; w 15; open -a "$APP"; w 2
pid=$(pgrep -x HongMix | head -1)
[ -n "$PRE" ] && eval "$PRE"
api "Function=CutDirect&Input=6"; api "Function=PreviewInput&Input=5"; w 2
r=($(st)); d0=${r[2]}; rss0=$(ps -o rss= -p $pid | awk '{print int($1/1024)}')
echo "$L start: RSS ${rss0} MB"
for m in $(seq 1 $MIN); do
  mx=0; ui=0
  for k in $(seq 1 20); do
    (( k % 2 )) && api "Function=Transition1" || api "Function=Cut"
    for t in 1 2 3; do r=($(st)); [ ${#r[@]} -lt 3 ] && { echo "  (no stats answer at $(date +%T))"; w 1; continue; }; (( ${r[1]%.*} > mx )) && mx=${r[1]%.*}; (( ${r[3]%.*} > ui )) && ui=${r[3]%.*}; w 1; done
  done
  pgrep -x HongMix >/dev/null || { echo "$L minute $m: HongMix GONE"; break; }
  r=($(st)); rss=$(ps -o rss= -p $pid | awk '{print int($1/1024)}'); cpu=$(ps -o %cpu= -p $pid | tr -d ' ')
  echo "$L minute $m: drops total $(( ${r[2]} - d0 )) | render max ${mx} ms | UI stall max ${ui} ms | RSS ${rss} MB | CPU ${cpu}%"
done
osascript -e "tell application \"$APP\" to quit" >/dev/null 2>&1; for i in $(seq 1 60); do pgrep -x HongMix >/dev/null || break; w 0.5; done; pkill -x HongMix 2>/dev/null
echo "$L crash reports during soak: $(( $(ls $D | grep -c '^HongMix') - c0 ))"
