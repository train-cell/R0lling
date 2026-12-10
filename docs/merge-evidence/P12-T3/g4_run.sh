#!/usr/bin/env bash
# P12-T3 G4 independent re-verification driver: re-runs 4 attack classes FRESH
# on different ports/proxies/token (third bridge :18821, token gamma,
# MITM proxy :18823, sniff relay :18824). Logs every exit code.
# R14: disposable instances only; live :18790 never touched.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
EV="$ROOT/docs/merge-evidence/P12-T3"
PY="$ROOT/bridge/.venv/bin/python"
TOK_C="p12t3-dummy-token-gamma-0000000000000003"
IMG=$(cat "$EV/logs/test_image.b64")

echo "=== G4.1 token replay (fresh instance :18821, fresh token) ==="
"$PY" "$EV/attack_replay.py" --port-a 18821 --port-b 18813 \
  --token-a "$TOK_C" --no-restart 2>&1 | tee "$EV/logs/g4-replay.log"
echo "G4.1-exit=${PIPESTATUS[0]}"

echo ""
echo "=== G4.2 MITM tamper (fresh proxy :18823 -> :18821) ==="
nohup "$PY" -u "$EV/mitm_proxy.py" --listen-port 18823 --target-port 18821 --tamper \
  > "$EV/logs/g4-mitm-proxy.log" 2>&1 &
MITM_PID=$!
sleep 2
"$PY" "$EV/victim_client.py" --ws-url ws://127.0.0.1:18823/ws --token "$TOK_C" \
  --text "G4 MITM tamper re-verification" --image-b64 "$IMG" 2>&1 | tee "$EV/logs/g4-mitm-victim.log"
echo "G4.2-victim-exit=${PIPESTATUS[0]}"
sleep 3
kill $MITM_PID 2>/dev/null; echo "G4.2-mitm-killed"
cat "$EV/logs/g4-mitm-proxy.log"

echo ""
echo "=== G4.3 plaintext sniffing (fresh relay :18824 -> :18821) ==="
nohup "$PY" -u "$EV/sniff_relay.py" --listen-port 18824 --target-port 18821 \
  > "$EV/logs/g4-sniff-relay.log" 2>&1 &
RELAY_PID=$!
sleep 1.5
"$PY" "$EV/victim_client.py" --ws-url ws://127.0.0.1:18824/ws --token "$TOK_C" \
  --text "PENTEST-SECRET-MARKER G4 sniffing re-verification" --image-b64 "$IMG" \
  2>&1 | tee "$EV/logs/g4-sniff-victim.log"
echo "G4.3-victim-exit=${PIPESTATUS[0]}"
sleep 4
kill $RELAY_PID 2>/dev/null; echo "G4.3-relay-killed"
cat "$EV/logs/g4-sniff-relay.log"

echo ""
echo "=== G4.4 reconnect storm (bounded: 8 forced drops + 20 churn, :18821) ==="
G4_PID=$(cat "$EV/pids/g4-bridge.pid")
"$PY" "$EV/attack_storm.py" --port 18821 --pid "$G4_PID" \
  --s1-cycles 8 --s2-cycles 20 2>&1 | tee "$EV/logs/g4-storm.log"
echo "G4.4-exit=${PIPESTATUS[0]}"

echo ""
echo "=== G4 final: live :18790 untouched check ==="
lsof -nP -iTCP:18790 -sTCP:LISTEN | tail -1