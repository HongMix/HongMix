#!/bin/zsh
# #55 Audio Units in the app: the contributor's app test, then on-air faults: kill -9 and SIGSTOP of the plugin
# host while a tone plays through an input plugin and a Master limiter. Only hosts that appeared after HongMix
# started are touched. Then option off: the saved project with plugins must not start any plugin host.
S=$SCRATCH; APP=$1; L=$2; AS="$HOME/Library/Application Support/HongMix"
w() { perl -e "select(undef,undef,undef,$1)"; }
api() { curl -s -m5 "http://127.0.0.1:8088/api/?$1"; }
enc() { python3 -I -c 'import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1"; }
x() { curl -s -m3 http://127.0.0.1:8088/api/; }
drops() { x | grep -o '<renderStats[^>]*' | grep -o ' dropped="[0-9]*"' | head -1 | grep -o '[0-9]*'; }
lvl() { python3 -I -c '
import sys,time,urllib.request,xml.etree.ElementTree as ET
v=[]
for k in range(int(float(sys.argv[1])*10)):
    m=ET.fromstring(urllib.request.urlopen("http://127.0.0.1:8088/api/",timeout=3).read()).find("audio/master"); v.append(max(float(m.get("meterF1")),float(m.get("meterF2")))); time.sleep(0.1)
print("%.3f min %.3f"%(sum(v)/len(v),min(v)))' $1; }
stall() { x | grep -o 'uiStallMs="[0-9.]*"' | head -1; }
hosts() { pgrep -f AUHostingService | sort; }
pgrep -x HongMix >/dev/null && { echo running; exit 1; }
pre=$(hosts)
defaults write com.hongseunghoon.HongMix auPluginsExperimental -bool true
rm -f "$AS/last-session.bmix"
open -n "$APP"; for i in $(seq 1 80); do x | grep -q '<inputs' && break; w 0.25; done; w 2; api "Function=DismissSheet" >/dev/null
python3 -I $S/v264/tests/audiounits/app_test.py $S | grep -E "^(ok|FAIL)|FAILURES"
api "Function=AudioPluginAdd&Input=1&Value=AUDelay" >/dev/null; api "Function=AudioPluginAdd&Value=Master,AUPeakLimiter" >/dev/null; w 3
d0=$(drops); echo "$L plugins on: level $(lvl 3) | 20 s drops: $(w 17; echo $(( $(drops)-d0 )))"
new=$(comm -13 <(echo "$pre") <(hosts)); echo "plugin hosts: $(echo $new | wc -w)"
d0=$(drops); for p in $(echo $new); do kill -9 $p; done
echo "kill -9 hosts: level right after $(lvl 2) | app $(pgrep -x HongMix >/dev/null && echo alive || echo GONE) | drops $(( $(drops)-d0 )) | $(stall)"
api "Function=AudioPluginRemove&Input=1&Value=1" >/dev/null; api "Function=AudioPluginAdd&Input=1&Value=AUDelay" >/dev/null; w 3
new=$(comm -13 <(echo "$pre") <(hosts)); d0=$(drops)
for p in $(echo $new); do kill -STOP $p; done
t0=$(perl -MTime::HiRes=time -e 'print time'); api "Function=PreviewInput&Input=1" >/dev/null; t1=$(perl -MTime::HiRes=time -e 'print time')
echo "SIGSTOP hosts: API answered in $(printf %.0f $(( (t1-t0)*1000 ))) ms | level $(lvl 3)"
w 7; echo "   after autosave: app $(pgrep -x HongMix >/dev/null && echo alive || echo GONE) | drops $(( $(drops)-d0 )) | $(stall) | add a plugin while stopped: $(api 'Function=AudioPluginAdd&Input=1&Value=AULowpass' | head -c 60)"
w 2; t0=$(perl -MTime::HiRes=time -e 'print time'); api "Function=Cut" >/dev/null; t1=$(perl -MTime::HiRes=time -e 'print time'); echo "   API after load-while-stopped: $(printf %.0f $(( (t1-t0)*1000 ))) ms"
for p in $(echo $new); do kill -CONT $p; done; w 2
w 6   # autosave (5 s) writes the plugins into last-session
osascript -e "tell application \"$APP\" to quit" >/dev/null 2>&1; for i in $(seq 1 60); do pgrep -x HongMix >/dev/null || break; w 0.5; done; pkill -x HongMix; w 2
for p in $(comm -13 <(echo "$pre") <(hosts)); do kill -9 $p 2>/dev/null; done
# option off: same project, no plugin host may start
defaults write com.hongseunghoon.HongMix auPluginsExperimental -bool false
open -n "$APP"; for i in $(seq 1 80); do x | grep -q '<inputs' && break; w 0.25; done; w 2; api "Function=DismissSheet" >/dev/null
w 6; cp -p "$AS/last-session.bmix" $S/t266/au-last-session-$L.bmix
echo "option off, project with $(grep -o '"component"' $S/t266/au-last-session-$L.bmix | wc -l | tr -d ' ') plugins: hosts started $(comm -13 <(echo "$pre") <(hosts) | wc -l | tr -d ' ') | level $(lvl 2)"
osascript -e "tell application \"$APP\" to quit" >/dev/null 2>&1; for i in $(seq 1 60); do pgrep -x HongMix >/dev/null || break; w 0.5; done; pkill -x HongMix; w 1
