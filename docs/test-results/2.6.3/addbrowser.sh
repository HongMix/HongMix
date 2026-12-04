#!/bin/zsh
# Mid-show: two clips decoding, then a Web Browser input is added (Chromium loads now unless preloaded). N rounds.
S=$SCRATCH; APP=$1; L=$2; N=${3:-12}; AS="$HOME/Library/Application Support/HongMix"; D=~/Library/Logs/DiagnosticReports
w() { perl -e "select(undef,undef,undef,$1)"; }
api() { curl -s -m5 "http://127.0.0.1:8088/api/?$1" >/dev/null; }
enc() { python3 -I -c 'import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1"; }
crash=0
for k in $(seq 1 $N); do
  pgrep -x HongMix >/dev/null && { echo "running before $k"; exit 1; }
  before=$(ls $D | grep -c '^HongMix')
  rm -f "$AS/last-session.bmix"
  open -n "$APP"; for i in $(seq 1 80); do curl -s -m1 http://127.0.0.1:8088/api/ | grep -q '<inputs' && break; w 0.25; done; w 2
  api "Function=DismissSheet"
  for c in bars pattern bars pattern; do api "Function=AddInput&Value=$(enc "Video|$S/media/$c.mp4")"; done
  for n in 1 2 3 4; do api "Function=Play&Input=$n"; api "Function=LoopOn&Input=$n"; done
  api "Function=CutDirect&Input=1"; api "Function=PreviewInput&Input=2"; w 2
  api "Function=AddInput&Value=$(enc "Browser|about:blank")"; w 4
  osascript -e "tell application \"$APP\" to quit" >/dev/null 2>&1
  for i in $(seq 1 60); do pgrep -x HongMix >/dev/null || break; w 0.5; done
  pkill -x HongMix 2>/dev/null; w 1
  after=$(ls $D | grep -c '^HongMix'); (( after > before )) && crash=$((crash+1))
done
echo "$L: $N rounds (add a browser while 4 clips decode), crashes $crash"
