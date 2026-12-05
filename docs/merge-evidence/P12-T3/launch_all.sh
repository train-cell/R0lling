#!/usr/bin/env bash
# P12-T3 disposable instance launcher (R14: :1881x ports, dummy tokens ONLY).
# NEVER touches the live bridge :18790 (PID 935). Kill via kill_all.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"   # repo root (docs/merge-evidence/P12-T3 -> R0lling)
EV="$ROOT/docs/merge-evidence/P12-T3"
PY="$ROOT/bridge/.venv/bin/python"

TOK_A="p12t3-dummy-token-alpha-0000000000000001"
TOK_B="p12t3-dummy-token-beta-0000000000000002"
HERMES_KEY="p12t3-dummy-hermes-key"

mkdir -p "$EV/pids" "$EV/logs"

# mock Hermes instances (18812 main / 18814 second)
for p in 18812 18814; do
  nohup "$PY" "$EV/mock_hermes.py" --port "$p" > "$EV/logs/run-mock-hermes-$p.log" 2>&1 &
  echo $! > "$EV/pids/mock-hermes-$p.pid"
done

# main disposable bridge :18811 (production-default bind 0.0.0.0, tts ios -> no MLX)
VISION_BRIDGE_TOKEN="$TOK_A" API_SERVER_KEY="$HERMES_KEY" HERMES_API_URL="http://127.0.0.1:18812" \
  nohup "$PY" "$ROOT/bridge/server.py" --port 18811 --tts-mode ios > "$EV/logs/run-main-bridge.log" 2>&1 &
echo $! > "$EV/pids/main-bridge.pid"

# second disposable bridge :18813 (separate token — cross-instance replay test)
VISION_BRIDGE_TOKEN="$TOK_B" API_SERVER_KEY="$HERMES_KEY" HERMES_API_URL="http://127.0.0.1:18814" \
  nohup "$PY" "$ROOT/bridge/server.py" --port 18813 --tts-mode ios > "$EV/logs/run-second-bridge.log" 2>&1 &
echo $! > "$EV/pids/second-bridge.pid"

sleep 2.5
echo "--- health checks ---"
for p in 18811 18813; do
  code=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$p/health" || echo FAIL)
  echo "bridge :$p /health -> $code"
done
for p in 18812 18814; do
  code=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$p/health" || echo FAIL)
  echo "mock   :$p /health -> $code"
done
echo "--- live :18790 untouched check (must still be PID 935) ---"
lsof -nP -iTCP:18790 -sTCP:LISTEN | tail -1