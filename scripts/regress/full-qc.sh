#!/bin/bash
# HongMix 3.0.2 full QC — repeatable. Runs against the QC copy (own bundle id, fake home): the operator's
# settings and app are never touched. Results: one folder per part under $OUT, a summary table in $OUT/요약.md.
#   full-qc.sh day   [out]   hidden / offscreen only: unit tests, default-off regression, feature QC, audit, round trip
#   full-qc.sh soak  [out]   integrated soak 60 min (all 3.0.2 features) + the same on 3.0.1 (258)   ~2 h 15 min
#   full-qc.sh night [out]   visible-window parts (needs HONGMIX_VISIBLE_OK=1: 승훈's OK, when he isn't at the Mac):
#                            UI audit with presses KO/EN, CAM buttons, PR bundle clicks, README window shots,
#                            WebKit fallback visible check, #150 W A S D keys (activates the QC copy only, never the
#                            operator's HongMix). Each QC app quits after use. Prompts seen go to $OUT/prompts.log.
# Env: QC_ENV (file that exports HONGMIX_APP / HONGMIX_BUNDLE / HONGMIX_FAKE_HOME / HONGMIX_REGRESS_OUT,
#      HONGMIX_PREFS_BACKED_UP=1), CAM1 / CAM2 (code clips, mkcodeclip.sh), OLD_APP (3.0.1 258 QC copy), OCR_BIN.
set -u
PART=${1:-day}
R=$(cd "$(dirname "$0")/../.." && pwd); cd "$R"
OUT=${2:-"$HOME/Desktop/HongMix/HongMix 3.0.2 배포/QC-증거/full-qc-$(date +%m%d-%H%M)"}
mkdir -p "$OUT"
. "$QC_ENV"
: "${CAM1:?}" "${CAM2:?}" "${OLD_APP:?}" "${OCR_BIN:?}"
export OCR_BIN
SUM="$OUT/요약.md"; [ -f "$SUM" ] || printf '# 3.0.2 full-qc\n\n| 부분 | 결과 | 시간 | 기록 |\n|---|---|---|---|\n' > "$SUM"
step() {   # step <name> <command…>: runs it, logs, adds a summary row (PASS = exit 0 and no "FAIL " lines)
  [ -n "${ONLY:-}" ] && case " $ONLY " in *" $1 "*) ;; *) return;; esac      # ONLY="unit cc-143": just these
  local name=$1; shift; local log="$OUT/$name.log"; local t0=$(date +%s)
  echo "== $name $(date +%H:%M)"
  "$@" > "$log" 2>&1; local rc=$?
  local fails=$(grep -c '^FAIL ' "$log" 2>/dev/null); local res=PASS
  { [ $rc -ne 0 ] || [ "${fails:-0}" -gt 0 ]; } && res="FAIL (exit $rc, ${fails:-0} FAIL)"
  echo "| $name | $res | $(( ($(date +%s) - t0) / 60 )) min | $name.log |" >> "$SUM"
  echo "   $res"
  pgrep -f "$HONGMIX_APP/Contents/MacOS/HongMix" >/dev/null && python3 -c "import sys; sys.path.insert(0,'scripts/regress'); import tlib; tlib.quit_app()" || true
}
S=scripts/regress
# permission / system prompts that show up meanwhile: logged for 승훈 (never answered here)
WL=${WINLIST:-}
if [ -n "$WL" ] && [ -x "$WL" ]; then
  python3 $S/promptwatch.py "$WL" "$OUT/prompts.log" & PW=$!; trap 'kill $PW 2>/dev/null' EXIT
fi
if [ "$PART" = day ]; then
  export HONGMIX_HIDDEN=1
  if [ -n "${UNIT_LOG:-}" ]; then   # already run this round (test-all --quick log ending in "exit N")
    step unit bash -c "while ! grep -q '^exit ' '$UNIT_LOG'; do sleep 15; done; cat '$UNIT_LOG'; grep -q '^exit 0' '$UNIT_LOG'"
  else
    step unit scripts/test-all.sh --quick
  fi
  step i18n python3 scripts/check-i18n.py
  step functions python3 scripts/gen-functions.py
  # default off: with no 3.0.2 option on, the release regression cases behave as in 3.0.1
  ( python3 -m http.server 8767 --bind 127.0.0.1 --directory $S/web >/dev/null 2>&1 & echo $! > "$OUT/web.pid" )
  step regress-defaultoff bash -c "scripts/regress/setprefs.sh en >/dev/null && python3 $S/mkproject.py && python3 -c \"import sys; sys.path.insert(0,'$S'); import tlib; tlib.launch()\" && python3 $S/run_all.py p1 p4"
  kill "$(cat "$OUT/web.pid")" 2>/dev/null
  step simple-delay python3 $S/qc302_simple_delay.py func "$OUT/simple-delay.md" "$CAM1" "$CAM2"
  step cc-143 python3 $S/qc302_143.py "$OUT/cc-143.md"
  step cc-delay-143 python3 $S/qc302_143_delay.py "$OUT/cc-delay-143.md" "$CAM1"
  step tally-142 python3 $S/qc302_142.py "$OUT/tally-142.md"
  step bar-147 python3 $S/qc302_147.py "$OUT/147"
  step return-144 python3 $S/qc302_144.py "$OUT/144" "$CAM1" "$CAM2"
  step vptz-150 python3 $S/qc302_150.py "$OUT/150" "$CAM1" "$CAM2" "$OLD_APP"
  step roundtrip python3 $S/qc302_roundtrip.py "$OUT/roundtrip" "$OLD_APP" "$CAM1" "$CAM2"
  step audit-offscreen python3 $S/qc302_audit.py "$OUT/audit"
elif [ "$PART" = soak ]; then
  export HONGMIX_HIDDEN=1
  step soak-302 python3 $S/qc302_soak_all.py all 60 "$CAM1" "$CAM2" "$OUT/soak"
  step soak-301 env HONGMIX_APP="$OLD_APP" python3 $S/qc302_soak_all.py base 60 "$CAM1" "$CAM2" "$OUT/soak"
elif [ "$PART" = night ]; then
  [ "${HONGMIX_VISIBLE_OK:-}" = 1 ] || { echo "night part shows windows: only with 승훈's OK (HONGMIX_VISIBLE_OK=1)"; exit 1; }
  unset HONGMIX_HIDDEN
  for L in ko en; do
    step uiaudit-$L bash -c "python3 -c \"import sys; sys.path.insert(0,'$S'); import tlib; tlib.launch()\" && python3 $S/uiaudit.py $L"
  done
  step vptz-keys-150 python3 $S/qc302_150_keys.py "$OUT/vptz-keys.md" "$CAM1" "$CAM2"
  step cam-buttons python3 $S/qc302_cam_buttons.py "$OUT/cam-buttons.md" "$CAM1" "$CAM2"
  for P in zoom ml mackie clock; do step prs-$P python3 $S/qc302_prs.py $P "$OUT/prs" "$CAM1" "$CAM2"; done
  step readme-shots python3 $S/shoot302_delay_win.py "$OUT/readme-shots" "$CAM1" "$CAM2"
  step webkit-fallback-visible env Q144_VISIBLE=1 Q144_ONLY=nochromium python3 $S/qc302_144.py "$OUT/144-visible" "$CAM1" "$CAM2"
fi
echo "done $PART → $SUM"
