#!/usr/bin/env bash
# P12-T1 cleanup: kill every disposable instance, verify ports free, verify :18790 untouched.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
EV="$ROOT/docs/merge-evidence/P12-T1"

for f in "$EV"/pids/*.pid; do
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
echo "--- port check (expect no listeners) ---"
lsof -nP -iTCP:18801-18806 -sTCP:LISTEN || echo "ALL DISPOSABLE PORTS FREE"
echo "--- live :18790 must still be LISTEN (PID 935) ---"
lsof -nP -iTCP:18790 -sTCP:LISTEN | tail -1