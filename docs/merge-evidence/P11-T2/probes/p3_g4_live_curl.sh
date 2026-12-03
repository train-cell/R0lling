#!/usr/bin/env bash
# P11-T2 probe P3 — G4 re-attempts with a DIFFERENT invocation:
#   real `python server.py` process on disposable port 18804 (R14), dummy env token,
#   probed with curl (real socket stack), then killed.
# Covers: /token loopback matrix, query-token off, upload >5MB cap, WS foreign origin,
#         rate limiter 429, and token-absent-from-log.
# NEVER touches :18790. All tokens are dummy probe values.
#
# ORDER NOTE: the rate-limit loop runs LAST on purpose — once 127.0.0.1 is blocked,
# even valid-token requests get 429 (per-IP block). The query-token check runs first
# and legitimately consumes 1 failure slot, so the loop's expected sequence is
# 11x401 then 429 (1 pre-existing + 11 new = 12 failures at request 12).
set -u
cd "$(dirname "$0")/../../../.."   # repo root
PORT=18804
TOKEN="p11-t2-g4-dummy-token-abcdef0123456789"
BASE="http://127.0.0.1:${PORT}"
FAIL=0

VISION_BRIDGE_TOKEN="$TOKEN" bridge/.venv/bin/python bridge/server.py \
  --port "$PORT" --host 127.0.0.1 --tts-mode ios > /tmp/p11t2_p3_server.log 2>&1 &
SRV_PID=$!
trap 'kill "$SRV_PID" 2>/dev/null; wait "$SRV_PID" 2>/dev/null' EXIT

# Wait for readiness (max ~10s)
for i in $(seq 1 40); do
  code=$(curl -s -o /dev/null -w "%{http_code}" "$BASE/health" || true)
  [ "$code" = "200" ] && break
  sleep 0.25
done

check() { # name expected actual
  if [ "$2" = "$3" ]; then echo "[p3][OK  ] $1 (got $3)"; else echo "[p3][FAIL] $1 (expected $2, got $3)"; FAIL=1; fi
}

# 1. /token loopback matrix (real socket, real process)
check "R1 /token loopback -> 200" 200 "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: 127.0.0.1:18804' "$BASE/token")"
check "R2 /token spoofed Host -> 403" 403 "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: evil.example:18804' "$BASE/token")"
check "R3 /token proxied X-Forwarded-For -> 403" 403 "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: 127.0.0.1:18804' -H 'X-Forwarded-For: 100.64.0.1' "$BASE/token")"
check "R4 /token cross-site Sec-Fetch-Site -> 403" 403 "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: 127.0.0.1:18804' -H 'Sec-Fetch-Site: cross-site' "$BASE/token")"
check "R5 /token foreign Origin -> 403" 403 "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: 127.0.0.1:18804' -H 'Origin: https://evil.example' "$BASE/token")"

# 2. Query token disabled (clean limiter; records 1 failure slot — see ORDER NOTE)
check "R6 /activity?token=<correct> ignored -> 401" 401 "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/activity?token=$TOKEN")"

# 3. Upload >5MB image cap (valid token passes auth without recording failures)
dd if=/dev/zero of=/tmp/p11t2_big.bin bs=1m count=6 2>/dev/null
check "R7 /upload 6MB image -> 413" 413 "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/upload" \
  -H "Authorization: Bearer $TOKEN" \
  -F "text=probe" -F "source=iphone" \
  -F "image=@/tmp/p11t2_big.bin;type=image/jpeg;filename=frame.jpg")"
rm -f /tmp/p11t2_big.bin

# 4. WS foreign origin rejected on the live process (Origin is checked BEFORE the
#    upgrade, so a plain GET with hostile Origin exercises the same gate; the full
#    WS handshake path is pinned by test_bridge.py + p2 C2/C3).
check "R8 live /ws foreign Origin -> 403" 403 "$(curl -s -o /dev/null -w '%{http_code}' \
  -H "Authorization: Bearer $TOKEN" -H "Origin: https://attacker.example" "$BASE/ws")"

# 5. Rate limiter LAST (blocks the shared IP): 1 pre-existing failure (R6) + loop.
#    Request k of the loop sees k failures before it; block at >=12 -> request 12 is 429.
codes=""
for i in $(seq 1 13); do
  codes="$codes $(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer wrong" "$BASE/activity")"
done
codes="${codes# }"
check "R9 rate limiter sequence (11x401,429,429)" "401 401 401 401 401 401 401 401 401 401 401 429 429" "$codes"

# 6. Token handling in logs (R7 discipline):
#    R10: token must NOT appear in startup/config/error log lines.
#    R11: DOCUMENTS FINDING F-6 — aiohttp's access logger records the full request
#    target, so ANY ?token= request leaks the token into the log even when
#    --allow-query-token is OFF (the token is ignored -> 401, but still logged).
if grep -v '?token=' /tmp/p11t2_p3_server.log | grep -q "$TOKEN"; then
  echo "[p3][FAIL] R10 dummy token FOUND in non-access log lines"; FAIL=1
else
  echo "[p3][OK  ] R10 dummy token absent from startup/config/error log lines"
fi
if grep '?token=' /tmp/p11t2_p3_server.log | grep -q "$TOKEN"; then
  echo "[p3][NOTE] R11 F-6 CONFIRMED live: ?token= request target logged verbatim (access log)"
else
  echo "[p3][NOTE] R11 F-6 not observed in this run (no ?token= access-log line matched)"
fi

exit $FAIL