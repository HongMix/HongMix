#!/bin/zsh
SP=$SCRATCH
# Step 3: the new audio/output paths in use, on the operator's project. Records into ~/Movies/HongMix (files moved after).
APP=$1; L=$2; AS="$HOME/Library/Application Support/HongMix"; O=$SP/t250/feat-$L; rm -rf $O; mkdir -p $O
pgrep -x HongMix >/dev/null && { echo running; exit 1; }
cp -p $SP/bk250/last-session.bmix "$AS/last-session.bmix"
api() { curl -s -m5 "http://127.0.0.1:8088/api/?$1"; }; q() { api "$1" >/dev/null; }; w() { perl -e "select(undef,undef,undef,$1)"; }
xml() { curl -s -m3 http://127.0.0.1:8088/api/; }
enc() { python3 -I -c 'import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1"; }
st() { xml | grep -o '<renderStats[^>]*' | sed -E 's/.*maxMs="([^"]*)" dropped="([^"]*)" uiStallMs="([^"]*)" outputMonitorFps="([^"]*)".*/\1 \2 \3 \4/'; }
mtr() { xml | grep -o '<master [^>]*' | grep -o 'meterF1="[0-9.]*"' | grep -o '[0-9.]*$'; }
# phase: run an action loop in the background for N s, sample stats every 0.25 s
phase() { local name=$1 secs=$2; shift 2; local r=($(st)); local d0=${r[2]} mx=0 ui=0 mon=999 lv=0 n=0
  ( eval "$@" ) & local bg=$!
  local end=$(( $(date +%s) + secs ))
  while (( $(date +%s) < end )); do r=($(st)); (( ${r[1]%.*} > mx )) && mx=${r[1]%.*}; (( ${r[3]%.*} > ui )) && ui=${r[3]%.*}; (( ${r[4]} < mon )) && mon=${r[4]}
    m=$(mtr); lv=$(python3 -c "print(${lv}+${m:-0})"); n=$((n+1)); w 0.25; done
  wait $bg 2>/dev/null; r=($(st))
  echo "$L $name: drops+$(( ${r[2]} - d0 )) | render max ${mx}ms | UI stall max ${ui}ms | monitor fps min $mon | master meter avg $(python3 -c "print(round(${lv}/max(1,$n),4))")"; }
open -n "$APP"; for i in $(seq 1 80); do curl -s -m1 http://127.0.0.1:8088/api/ | grep -q '<inputs' && break; w 0.5; done; w 25; open -a "$APP"; w 3
q "Function=CutDirect&Input=6"; q "Function=PreviewInput&Input=5"; q "Function=Restart&Input=6"; q "Function=Play&Input=6"; w 2
phase "A idle (default settings)" 15 "true"
REC=$(xml | grep -o '<output [^>]*kind="record"[^>]*' | grep -o 'name="[^"]*"' | head -1 | cut -d'"' -f2); echo "$L record output: '$REC'"
if [ "$L" = "250" ]; then
  # B. #40 bus sends + Master plugins
  echo "$L B setup: $(api "Function=SetBusSendOwn&Input=6&Value=A") $(api "Function=PluginOn&Value=Master,comp") $(api "Function=PluginOn&Value=Master,eq") $(api "Function=SetPlugin&Value=Master,eq,mid,-3")"
  phase "B bus send sweep + Master comp/EQ + fades" 20 'for k in $(seq 1 60); do v=$(( (k*17) % 100 )); curl -s -m2 "http://127.0.0.1:8088/api/?Function=SetBusSend&Input=6&Value=A,$v" >/dev/null; [ $((k % 12)) = 0 ] && curl -s -m2 "http://127.0.0.1:8088/api/?Function=Transition1" >/dev/null; perl -e "select(undef,undef,undef,0.3)"; done'
  q "Function=PluginOff&Value=Master,comp"; q "Function=PluginOff&Value=Master,eq"; q "Function=SetBusSendFollow&Input=6&Value=A"
  # C. #34 + #20: recording shows input 5 directly, 720p at half frame rate
  echo "$L C setup: $(api "Function=SetOutputSource&Value=$(enc "$REC"),5") $(api "Function=SetRecordingFormat&Value=720p29.97")"
  touch $O/markC; w 1; q "Function=StartRecording"; phase "C REC input 5 direct 720p half fps + fades" 30 'for k in 1 2 3 4 5 6 7 8 9 10; do curl -s -m2 "http://127.0.0.1:8088/api/?Function=Transition1" >/dev/null; perl -e "select(undef,undef,undef,2.5)"; done'
  q "Function=StopRecording"; w 4; find ~/Movies -type f -newer $O/markC \( -name "*.mp4" -o -name "*.mov" -o -name "*.mkv" -o -name "*.ts" \) > $O/recC.txt
  # D. #43: recording = Program without overlay 1, overlay 1 on air
  q "Function=SetOutputSource&Value=$(enc "$REC"),Program"; q "Function=SetRecordingFormat&Value=Project"; echo "$L D setup: $(api "Function=SetOutputOverlays&Value=$(enc "$REC"),1")"
  q "Function=OverlayInput1In&Input=3"; touch $O/markD; w 1; q "Function=StartRecording"
  phase "D REC Program without overlay 1 (overlay 1 on) + fades" 20 'for k in 1 2 3 4 5 6 7; do curl -s -m2 "http://127.0.0.1:8088/api/?Function=Transition1" >/dev/null; perl -e "select(undef,undef,undef,2.5)"; done'
  q "Function=StopRecording"; q "Function=OverlayInput1Out"; q "Function=SetOutputOverlays&Value=$(enc "$REC")"; w 4; find ~/Movies -type f -newer $O/markD \( -name "*.mp4" -o -name "*.mov" -o -name "*.mkv" -o -name "*.ts" \) > $O/recD.txt
else
  touch $O/markC; w 1; q "Function=StartRecording"; phase "C REC Program (project format) + fades" 30 'for k in 1 2 3 4 5 6 7 8 9 10; do curl -s -m2 "http://127.0.0.1:8088/api/?Function=Transition1" >/dev/null; perl -e "select(undef,undef,undef,2.5)"; done'
  q "Function=StopRecording"; w 4; find ~/Movies -type f -newer $O/markC \( -name "*.mp4" -o -name "*.mov" -o -name "*.mkv" -o -name "*.ts" \) > $O/recC.txt
fi
osascript -e "tell application \"$APP\" to quit"; for i in $(seq 1 60); do pgrep -x HongMix >/dev/null || break; w 0.5; done
FP=/opt/homebrew/opt/ffmpeg-full/bin/ffprobe
for t in C D; do [ -f $O/rec$t.txt ] || continue; f=$(head -1 $O/rec$t.txt); [ -f "$f" ] || { echo "$L rec$t: no file ($f)"; continue; }
  echo "$L rec$t $(basename "$f"): video $($FP -v error -select_streams v:0 -show_entries stream=width,height,avg_frame_rate,duration -of csv=p=0 "$f") | audio dur $($FP -v error -select_streams a:0 -show_entries stream=duration -of csv=p=0 "$f")"
  /opt/homebrew/opt/ffmpeg-full/bin/ffmpeg -v error -ss 3 -i "$f" -frames:v 1 -y $O/rec$t.png; mkdir -p $SP/test-recordings; mv "$f" $SP/test-recordings/; done
