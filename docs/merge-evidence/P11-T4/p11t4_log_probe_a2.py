#!/usr/bin/env python3
"""P11-T4 probe A2 — activity-ring transcript retention on the SUCCESS path (G4 re-run, fresh probe).

Probe A (p11t4_log_probe.py) exercised the failure path (Hermes dead port): the activity ring
stayed empty because entries are appended only after a successful turn (server.py:1199-1212).
This probe completes a REAL successful turn against the P10-T7 mock Hermes (read-only reuse,
docs/merge-evidence/P10-T7/mock_hermes.py) and verifies:
  - /activity (authed) carries user_text[:200] + reply_text[:300] fragments (transcript retention)
  - /activity WITHOUT token → 401 (auth boundary on transcript-bearing endpoint)
  - bridge stderr log: dummy token absent; marker present (Turn start line, independent re-run)

R14: bridge :18802 + mock Hermes :18806, dummy token; live :18790 and real Hermes NEVER touched.
R7: dummy token redacted in saved output (presence/absence only).
Exit: 0 = completed, 2 = setup failure.
"""
import glob
import json
import os
import re
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request

REPO = "~/antigarvity/R0lling"
BRIDGE_PORT = 18802
MOCK_PORT = 18806
BASE = f"http://127.0.0.1:{BRIDGE_PORT}"
DUMMY_TOKEN = "p11t4a2-dummy-token-DO-NOT-USE-111111"
MARKER = "P11T4A2SYNTHETIC activity-ring probe marker"
LOG_FILE = os.path.join(REPO, "docs/merge-evidence/P11-T4/p11t4a2-bridge-stderr.log")


def http(method: str, path: str, token=None, body=None):
    req = urllib.request.Request(BASE + path,
                                 data=json.dumps(body).encode() if body else None,
                                 method=method)
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    if body:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            return resp.status, resp.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")


def main() -> int:
    for port in (BRIDGE_PORT, MOCK_PORT):
        if subprocess.run(["lsof", "-i", f":{port}"], capture_output=True).stdout:
            print(f"PRE-FLIGHT port {port} busy"); return 2

    env = dict(os.environ, VISION_BRIDGE_TOKEN=DUMMY_TOKEN)
    mock = subprocess.Popen(
        [os.path.join(REPO, "bridge/.venv/bin/python"),
         os.path.join(REPO, "docs/merge-evidence/P10-T7/mock_hermes.py"), "--port", str(MOCK_PORT)],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    logf = open(LOG_FILE, "wb")
    bridge = subprocess.Popen(
        [os.path.join(REPO, "bridge/.venv/bin/python"), os.path.join(REPO, "bridge/server.py"),
         "--port", str(BRIDGE_PORT), "--hermes-url", f"http://127.0.0.1:{MOCK_PORT}",
         "--tts-mode", "ios"],
        stdout=logf, stderr=subprocess.STDOUT, env=env, cwd=REPO, start_new_session=True)
    print(f"[1] mock Hermes :{MOCK_PORT} pid={mock.pid}; bridge :{BRIDGE_PORT} pid={bridge.pid} (R14)")

    healthy = False
    for _ in range(60):
        try:
            if http("GET", "/health")[0] == 200:
                healthy = True; break
        except OSError:
            pass
        time.sleep(0.25)
    if not healthy:
        print("[!] bridge unhealthy"); os.killpg(mock.pid, signal.SIGTERM); os.killpg(bridge.pid, signal.SIGTERM)
        logf.close(); return 2
    print("[2] bridge healthy")

    code, _ = http("POST", "/message", token=DUMMY_TOKEN,
                   body={"source": "iphone", "text": MARKER, "id": "p11t4a2-1"})
    print(f"[3] /message marker turn → HTTP {code}")
    # success path: wait for the turn to complete (mock replies instantly; poll activity)
    act_code, act_body = 0, ""
    for _ in range(20):
        time.sleep(0.5)
        act_code, act_body = http("GET", "/activity", token=DUMMY_TOKEN)
        if act_code == 200 and "P11T4A2SYNTHETIC" in act_body:
            break
    print(f"[4] /activity authed → HTTP {act_code}")
    if act_code == 200:
        try:
            entries = json.loads(act_body).get("activity", [])
            hit = [e for e in entries if "P11T4A2SYNTHETIC" in str(e.get("user_text", ""))]
            if hit:
                e = hit[0]
                print(f"[5] activity entry FOUND: user_text={e.get('user_text')!r} "
                      f"reply_text={str(e.get('reply_text'))[:60]!r} → transcript retention CONFIRMED")
            else:
                print("[5] activity entry NOT found despite 200 — inspect ring")
        except json.JSONDecodeError:
            print("[5] activity body not JSON")
    code_unauth, _ = http("GET", "/activity")
    print(f"[6] /activity WITHOUT token → HTTP {code_unauth} (expect 401)")

    os.killpg(bridge.pid, signal.SIGTERM); os.killpg(mock.pid, signal.SIGTERM)
    try:
        bridge.wait(timeout=15); mock.wait(timeout=10)
    except subprocess.TimeoutExpired:
        os.killpg(bridge.pid, signal.SIGKILL); os.killpg(mock.pid, signal.SIGKILL)
    logf.close()
    print(f"[7] terminated bridge rc={bridge.returncode} mock rc={mock.returncode}")

    log_text = open(LOG_FILE, "rb").read().decode("utf-8", "replace")
    token_hits = len(re.findall(re.escape(DUMMY_TOKEN), log_text))
    marker_hits = len(re.findall(re.escape("P11T4A2SYNTHETIC"), log_text))
    print(f"[8] stderr scan: dummy-token hits={token_hits} (expect 0), marker hits={marker_hits}")
    for line in log_text.splitlines():
        if "Turn done" in line and "p11t4a2" in line:
            print(f"      success log line (no text content expected): {line[:160]}")
    print(f"[9] VERDICT: token-in-logs={'CLEAN' if token_hits == 0 else 'FINDING'}; "
          f"transcript-in-logs={'CONFIRMED (Turn start)' if marker_hits else 'absent'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())