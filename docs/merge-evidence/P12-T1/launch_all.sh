#!/usr/bin/env bash
# P12-T1 disposable instance launcher (R14: :1880x ports, dummy tokens ONLY).
# NEVER touches the live bridge :18790 (PID 935). Kill via kill_all.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"   # repo root (docs/merge-evidence/P12-T1 -> R0lling)
EV="$ROOT/docs/merge-evidence/P12-T1"
PY="$ROOT/bridge/.venv/bin/python"

TOK_MAIN="p12t1-dummy-main-token-0000000000000001"
TOK_G4="p12t1-dummy-g4-token-0000000000000002"
TOK_TTL="p12t1-dummy-ttl-token-0000000000000003"
HERMES_KEY="p12t1-dummy-hermes-key"

# mock Hermes instances (18802 main / 18804 g4 / 18806 ttl)
for p in 18802 18804 18806; do
  nohup "$PY" "$EV/mock_hermes.py" --port "$p" > "$EV/run-mock-hermes-$p.log" 2>&1 &
  echo $! > "$EV/pids/mock-hermes-$p.pid"
done

# main disposable bridge :18801 (production-default bind 0.0.0.0, tts ios -> no MLX)
VISION_BRIDGE_TOKEN="$TOK_MAIN" API_SERVER_KEY="$HERMES_KEY" HERMES_API_URL="http://127.0.0.1:18802" \
  nohup "$PY" "$ROOT/bridge/server.py" --port 18801 --tts-mode ios > "$EV/run-main-bridge.log" 2>&1 &
echo $! > "$EV/pids/main-bridge.pid"

# G4 fresh-reverify bridge :18803 (separate token)
VISION_BRIDGE_TOKEN="$TOK_G4" API_SERVER_KEY="$HERMES_KEY" HERMES_API_URL="http://127.0.0.1:18804" \
  nohup "$PY" "$ROOT/bridge/server.py" --port 18803 --tts-mode ios > "$EV/run-g4-bridge.log" 2>&1 &
echo $! > "$EV/pids/g4-bridge.pid"

# TTL/live-files bridge :18805 (byte-identical server.py copy + stub audio worker, chatterbox)
VISION_BRIDGE_TOKEN="$TOK_TTL" API_SERVER_KEY="$HERMES_KEY" HERMES_API_URL="http://127.0.0.1:18806" \
  nohup "$EV/ttl-instance/.venv/bin/python" "$EV/ttl-instance/server.py" --port 18805 --tts-mode chatterbox > "$EV/run-ttl-bridge.log" 2>&1 &
echo $! > "$EV/pids/ttl-bridge.pid"

sleep 2.5
echo "--- health checks ---"
for p in 18801 18803 18805; do
  code=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$p/health" || echo FAIL)
  echo "bridge :$p /health -> $code"
done
for p in 18802 18804 18806; do
  code=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$p/health" || echo FAIL)
  echo "mock   :$p /health -> $code"
done
echo "--- live :18790 untouched check (must still be PID 935) ---"
lsof -nP -iTCP:18790 -sTCP:LISTEN | tail -1