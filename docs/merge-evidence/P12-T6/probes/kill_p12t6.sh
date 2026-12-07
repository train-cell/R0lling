#!/usr/bin/env bash
# P12-T6 cleanup: kill every disposable instance, verify ports free, verify :18790 untouched.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
PR="$ROOT/docs/merge-evidence/P12-T6/probes"

for f in "$PR"/pids/*.pid; do
  [ -f "$f" ] || continue
  pid=$(cat "$f")
  if kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null || true
    echo "killed $(basename "$f" .pid) (PID $pid)"
  else
    echo "already dead: $(basename "$f" .pid) (PID $pid)"
  fi
  rm -f "$f"
done

sleep 1.5
echo "--- port check (expect no listeners on 18861-18865) ---"
lsof -nP -iTCP:18861-18865 -sTCP:LISTEN || echo "ALL DISPOSABLE PORTS FREE"
echo "--- stray process check ---"
ps aux | grep -E "server\.py --port 1886|mock_hermes\.py --port 1886" | grep -v grep || echo "NO STRAY PROCESSES"
echo "--- live :18790 must still be LISTEN (PID 935) ---"
lsof -nP -iTCP:18790 -sTCP:LISTEN | tail -1
echo "--- TTL token temp file removed ---"
rm -f "$PR/tmp/token" && echo "removed"
