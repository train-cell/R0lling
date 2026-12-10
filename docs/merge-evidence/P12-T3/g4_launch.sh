#!/usr/bin/env bash
# P12-T3 G4 independent re-verification launcher: THIRD disposable bridge
# (:18821, fresh dummy token gamma) + mock Hermes (:18822). R14: never :18790.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
EV="$ROOT/docs/merge-evidence/P12-T3"
PY="$ROOT/bridge/.venv/bin/python"

TOK_C="p12t3-dummy-token-gamma-0000000000000003"
HERMES_KEY="p12t3-dummy-hermes-key"

mkdir -p "$EV/pids" "$EV/logs"

nohup "$PY" "$EV/mock_hermes.py" --port 18822 > "$EV/logs/run-mock-hermes-18822.log" 2>&1 &
echo $! > "$EV/pids/mock-hermes-18822.pid"

VISION_BRIDGE_TOKEN="$TOK_C" API_SERVER_KEY="$HERMES_KEY" HERMES_API_URL="http://127.0.0.1:18822" \
  nohup "$PY" "$ROOT/bridge/server.py" --port 18821 --tts-mode ios > "$EV/logs/run-g4-bridge.log" 2>&1 &
echo $! > "$EV/pids/g4-bridge.pid"

sleep 2.5
echo "--- G4 health checks ---"
for p in 18821 18822; do
  code=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$p/health" || echo FAIL)
  echo "port :$p /health -> $code"
done
echo "--- live :18790 untouched (must be PID 935) ---"
lsof -nP -iTCP:18790 -sTCP:LISTEN | tail -1