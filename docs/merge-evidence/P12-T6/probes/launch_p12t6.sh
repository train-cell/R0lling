#!/usr/bin/env bash
# P12-T6 G4 disposable instance launcher (R14: :1886x ports, dummy tokens ONLY).
# NEVER touches the live bridge :18790 (PID 935). Kill via kill_p12t6.sh.
#
# Instances:
#   :18862 mock Hermes (for the F-1 TTL instance + spares)
#   :18861 F-1 bridge — chatterbox + STUB audio worker (ttl-instance/ dir: byte-identical
#          server.py copy + stub worker) → real TTS path creates ephemeral /files WAVs
#   :18863 uploads bridge — NF-2/H-1 pixel-cap + RSS probes (env token)
#   :18864 low-batch bridge — F-2/F-3/F-4/F-6/F-11 spot checks (env token)
#   :18865 token-TTL bridge — F-P12T3-4 replay-expiry probe: FILE-managed token with
#          --token-path (disposable) + --token-ttl 6 (NO env token → TTL active)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"   # repo root (probes → P12-T6 → merge-evidence → docs → root)
EV="$ROOT/docs/merge-evidence/P12-T6"
PR="$EV/probes"
PY="$ROOT/bridge/.venv/bin/python"

TOK_F1="p12t6-dummy-f1-token-0000000000000000001"
TOK_UP="p12t6-dummy-up-token-0000000000000000002"
TOK_LOW="p12t6-dummy-low-token-0000000000000000003"
HERMES_KEY="p12t6-dummy-hermes-key"

mkdir -p "$PR/pids" "$PR/tmp"
rm -f "$PR/tmp/token"  # fresh TTL token file every launch

# ttl-instance venv symlink → main bridge venv (stub worker needs a real interpreter)
ln -sfn "$ROOT/bridge/.venv" "$PR/ttl-instance/.venv"

# mock Hermes :18862
nohup "$PY" "$PR/mock_hermes.py" --port 18862 > "$PR/run-mock-hermes-18862.log" 2>&1 &
echo $! > "$PR/pids/mock-hermes-18862.pid"

# F-1 TTL bridge :18861 (stub worker via ttl-instance/audio_worker.py)
VISION_BRIDGE_TOKEN="$TOK_F1" API_SERVER_KEY="$HERMES_KEY" HERMES_API_URL="http://127.0.0.1:18862" \
  nohup "$PY" "$PR/ttl-instance/server.py" --port 18861 --tts-mode chatterbox > "$PR/run-f1-bridge.log" 2>&1 &
echo $! > "$PR/pids/f1-bridge.pid"

# uploads bridge :18863
VISION_BRIDGE_TOKEN="$TOK_UP" API_SERVER_KEY="$HERMES_KEY" HERMES_API_URL="http://127.0.0.1:18862" \
  nohup "$PY" "$ROOT/bridge/server.py" --port 18863 --tts-mode ios > "$PR/run-uploads-bridge.log" 2>&1 &
echo $! > "$PR/pids/uploads-bridge.pid"

# low-batch bridge :18864
VISION_BRIDGE_TOKEN="$TOK_LOW" API_SERVER_KEY="$HERMES_KEY" HERMES_API_URL="http://127.0.0.1:18862" \
  nohup "$PY" "$ROOT/bridge/server.py" --port 18864 --tts-mode ios > "$PR/run-low-bridge.log" 2>&1 &
echo $! > "$PR/pids/low-bridge.pid"

# token-TTL bridge :18865 (file-managed token, TTL 6s — NO env token)
API_SERVER_KEY="$HERMES_KEY" HERMES_API_URL="http://127.0.0.1:18862" \
  nohup "$PY" "$ROOT/bridge/server.py" --port 18865 --tts-mode ios \
    --token-path "$PR/tmp/token" --token-ttl 6 > "$PR/run-ttl-token-bridge.log" 2>&1 &
echo $! > "$PR/pids/ttl-token-bridge.pid"

sleep 2.5
echo "--- health checks (unauth /health is now minimal {status:ok} — P12-T6 F-2) ---"
for p in 18861 18863 18864 18865; do
  code=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$p/health" || echo FAIL)
  body=$(curl -s "http://127.0.0.1:$p/health" || echo FAIL)
  echo "bridge :$p /health -> $code body=$body"
done
code=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:18862/health" || echo FAIL)
echo "mock   :18862 /health -> $code"
echo "--- TTL token file created (v2 JSON, disposable path) ---"
test -f "$PR/tmp/token" && echo "token file exists: mode $(stat -f '%Lp' "$PR/tmp/token")" || echo "MISSING TOKEN FILE"
echo "--- live :18790 untouched check (must still be PID 935) ---"
lsof -nP -iTCP:18790 -sTCP:LISTEN | tail -1
