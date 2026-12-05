#!/bin/zsh
# #84: CUT during a stinger must not be swapped back at the stinger's cut point. Also a plain stinger still swaps.
S=/private/tmp/claude-501/s/385591498750/scratchpad; APP=$1; L=$2; AS="$HOME/Library/Application Support/HongMix"
pgrep -x HongMix >/dev/null && { echo running; exit 1; }
cp -p $S/bk265/appsup/last-session.bmix "$AS/last-session.bmix"
w() { perl -e "select(undef,undef,undef,$1)"; }
enc() { python3 -I -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1"; }
api() { curl -s -m5 "http://127.0.0.1:8088/api/?$1" >/dev/null; }
pv() { curl -s -m2 http://127.0.0.1:8088/api/ | python3 -I -c 'import sys,re;x=sys.stdin.read();print(re.search("<active>(\d+)",x).group(1)+"/"+re.search("<preview>(\d+)",x).group(1))'; }
open -n "$APP"; for i in $(seq 1 80); do curl -s -m1 http://127.0.0.1:8088/api/ | grep -q '<inputs' && break; w 0.5; done; w 8
api "Function=AddInput&Value=$(enc "Video|$S/t265/stinger.mp4")"; w 3
n=$(curl -s -m2 http://127.0.0.1:8088/api/ | grep -o '<input key' | wc -l | tr -d ' ')
api "Function=SetStinger&Input=$n&Value=1000"; w 1
for r in 1 2 3; do
  api "Function=CutDirect&Input=6"; api "Function=PreviewInput&Input=5"; w 1.5
  api "Function=Stinger1"; w 0.3; api "Function=Cut"; a=$(pv); w 3; b=$(pv)
  echo "$L run $r CUT during stinger: right after $a, after stinger $b (want 5/6 both)"
done
api "Function=CutDirect&Input=6"; api "Function=PreviewInput&Input=5"; w 1.5
api "Function=Stinger1"; w 3; echo "$L plain stinger: $(pv) (want 5/6)"
osascript -e "tell application \"$APP\" to quit"; for i in $(seq 1 60); do pgrep -x HongMix >/dev/null || break; w 0.5; done
