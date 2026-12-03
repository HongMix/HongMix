#!/bin/zsh
# Contributor app tests against the 2.6.0 test build, each on a fresh empty project. Operator state is restored by restore.sh.
S=$SCRATCH; APP=$S/r262/HongMix.app; AS="$HOME/Library/Application Support/HongMix"; R=$S/v252
w() { perl -e "select(undef,undef,undef,$1)"; }
launch() { rm -f "$AS/last-session.bmix"; open -n "$APP"; for i in $(seq 1 80); do curl -s -m1 http://127.0.0.1:8088/api/ | grep -q '<inputs' && break; w 0.5; done; w 4; curl -s -m5 "http://127.0.0.1:8088/api/?Function=DismissSheet" >/dev/null; }
quit() { osascript -e "tell application \"$APP\" to quit"; for i in $(seq 1 60); do pgrep -x HongMix >/dev/null || break; w 0.5; done; pkill -x HongMix; w 1; }
pgrep -x HongMix >/dev/null && { echo running; exit 1; }
T=(${@}); (( ${#T} )) || T=(clock orientation canvas videocue datasources); for t in $T; do
  mkdir -p $S/apptest/$t; launch
  case $t in videocue) arg=$S/media/clip4.mp4;; *) arg=$S/apptest/$t;; esac
  echo "== $t"; python3 -I $R/tests/$t/app_test.py $arg 2>&1 | tail -40
  quit
done
