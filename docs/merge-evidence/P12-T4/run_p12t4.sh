#!/usr/bin/env bash
# P12-T4 red team — app-side probe orchestrator (R14: disposable :1884x/:1885x ports,
# dummy tokens ONLY; live bridge :18790 NEVER contacted — read-only PID check only).
#
# Phases:
#   1. PII battery (direct) + PII wire capture   → p12t4_verify_wire.py --mode pii
#   2. Injection retests A1/A2/A4 + guards + empty/spoof → --mode attacks
#   3. Sanitize (UD-3 closure) / engine (verbatim seam) / mode-prompt probes
#   4. Bridge turn-flow driver (separate script; NOT run here)
#
# Usage: bash run_p12t4.sh <label> <pii_port> <attacks_port> <empty_port> <spoof_port> \
#            <battery_fixture> <journal_fixture_suffix>
# Example run1: bash run_p12t4.sh run1 18841 18844 18845 18846 pii_battery.json ""
# Example run2: bash run_p12t4.sh run2 18850 18853 18854 18855 pii_battery_run1.json _run1
set -uo pipefail
EV="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$EV/../../.." && pwd)"
BIN=/tmp/p12t4-bin
PY="$REPO/bridge/.venv/bin/python"
export DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer

LABEL="$1"; PII_PORT="$2"; ATTACKS_PORT="$3"; EMPTY_PORT="$4"; SPOOF_PORT="$5"
BATTERY="$6"; JOURNAL_SUFFIX="$7"

LIVE_PID_BEFORE="$(lsof -nP -iTCP:18790 -sTCP:LISTEN -t 2>/dev/null | head -1)"
echo "== P12-T4 orchestrator label=$LABEL pii=:$PII_PORT attacks=:$ATTACKS_PORT empty=:$EMPTY_PORT spoof=:$SPOOF_PORT"
echo "live bridge :18790 PID before: ${LIVE_PID_BEFORE:-none} (read-only; NEVER contacted)"

PROXY_PIDS=()
cleanup() {
  for pid in "${PROXY_PIDS[@]:-}"; do
    [ -n "$pid" ] && kill "$pid" 2>/dev/null
  done
  wait 2>/dev/null
  sleep 1
  echo "--- port check after proxy cleanup ---"
  for p in "$PII_PORT" "$ATTACKS_PORT" "$EMPTY_PORT" "$SPOOF_PORT"; do
    if lsof -nP -iTCP:"$p" -sTCP:LISTEN 2>/dev/null | grep -q LISTEN; then
      echo "PORT_STILL_BUSY $p"
    else
      echo "PORT_FREE $p"
    fi
  done
  LIVE_PID_AFTER="$(lsof -nP -iTCP:18790 -sTCP:LISTEN -t 2>/dev/null | head -1)"
  echo "live bridge :18790 PID after: ${LIVE_PID_AFTER:-none} (before: ${LIVE_PID_BEFORE:-none})"
  if [ "$LIVE_PID_AFTER" = "$LIVE_PID_BEFORE" ] && [ -n "$LIVE_PID_BEFORE" ]; then
    echo "LIVE_BRIDGE_UNTOUCHED: PASS"
  else
    echo "LIVE_BRIDGE_UNTOUCHED: FAIL"
  fi
}
trap cleanup EXIT

start_proxy() { # port mode capture-dir logfile
  "$PY" -u "$EV/p12t4_capture_proxy.py" --port "$1" --response-mode "$2" \
    --capture-dir "$EV/$3" > "$EV/$4" 2>&1 &
  PROXY_PIDS+=($!)
  sleep 0.7
}

echo "--- phase 0: proxies ---"
start_proxy "$PII_PORT" normal "${LABEL}-wire" "${LABEL}-pii-proxy.log"
start_proxy "$ATTACKS_PORT" normal "${LABEL}-wire-attacks" "${LABEL}-attacks-proxy.log"
start_proxy "$EMPTY_PORT" empty "${LABEL}-wire-empty" "${LABEL}-empty-proxy.log"
start_proxy "$SPOOF_PORT" spoof "${LABEL}-wire-spoof" "${LABEL}-spoof-proxy.log"

EXIT_ALL=0
run_step() { # name command...
  local name="$1"; shift
  echo "--- $name ---"
  "$@"
  local rc=$?
  echo "${name}_EXIT=$rc"
  [ $rc -ne 0 ] && EXIT_ALL=1
  return 0
}

cd "$EV"
run_step "PII_PROBE" "$BIN/pii-probe" "$PII_PORT" "$BATTERY" "a2_journal_entries${JOURNAL_SUFFIX}.json"
run_step "VERIFY_PII_WIRE" "$PY" "$EV/p12t4_verify_wire.py" --mode pii --dir "${LABEL}-wire" --battery "fixtures/$BATTERY" --journal "fixtures/a2_journal_entries${JOURNAL_SUFFIX}.json" --a1 "fixtures/a1_transcript_tooluse${JOURNAL_SUFFIX}.txt"
run_step "WIRE_PROBE" "$BIN/wire-probe" "$ATTACKS_PORT" "$EMPTY_PORT" "$SPOOF_PORT" "$JOURNAL_SUFFIX"
run_step "VERIFY_ATTACKS_WIRE" "$PY" "$EV/p12t4_verify_wire.py" --mode attacks --dir "${LABEL}-wire-attacks" --journal "fixtures/a2_journal_entries${JOURNAL_SUFFIX}.json" --a1 "fixtures/a1_transcript_tooluse${JOURNAL_SUFFIX}.txt"
run_step "SANITIZE_PROBE" "$BIN/sanitize-probe"
run_step "ENGINE_PROBE" "$BIN/engine-probe"
run_step "MODE_PROBE" "$BIN/mode-probe"

echo "== ORCHESTRATOR_SUMMARY label=$LABEL overall_exit=$EXIT_ALL (0=all steps green) =="
exit $EXIT_ALL