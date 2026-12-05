#!/usr/bin/env bash
# P12-T3 cleanup: kill every disposable instance started by this task.
# Verifies ports free + live bridge :18790 (PID 935) untouched.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
EV="$ROOT/docs/merge-evidence/P12-T3"

echo "=== killing P12-T3 disposable processes ==="
for f in "$EV"/pids/*.pid; do
  [ -f "$f" ] || continue
  pid=$(cat "$f" 2>/dev/null)
  name=$(basename "$f" .pid)
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null && echo "killed $name (PID $pid)" || echo "FAIL kill $name (PID $pid)"
  else
    echo "$name (PID ${pid:-?}) not running"
  fi
done
sleep 1.5
# second pass: force-kill survivors
for f in "$EV"/pids/*.pid; do
  [ -f "$f" ] || continue
  pid=$(cat "$f" 2>/dev/null)
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    kill -9 "$pid" 2>/dev/null && echo "force-killed $(basename "$f" .pid) (PID $pid)"
  fi
done
rm -f "$EV"/pids/*.pid

echo ""
echo "=== port-free verification (18811-18816, 18821-18824) ==="
for p in 18811 18812 18813 18814 18815 18816 18821 18822 18823 18824; do
  out=$(lsof -nP -iTCP:$p -sTCP:LISTEN 2>/dev/null | tail -n +2)
  if [ -z "$out" ]; then echo "port $p: FREE"; else echo "port $p: STILL LISTENING -> $out"; fi
done

echo ""
echo "=== live bridge :18790 untouched check (must be PID 935 LISTEN) ==="
lsof -nP -iTCP:18790 -sTCP:LISTEN

echo ""
echo "=== stray process scan ==="
ps aux | grep -E "server\.py --port 188|mock_hermes\.py --port 188|mitm_proxy|sniff_relay" | grep -v grep || echo "no stray P12-T3 processes"