#!/usr/bin/env python3
"""P11-T4 G4-2 — FRESH log/transcript probe (independent re-run of probe A/A2 findings).

Re-verifies with DIFFERENT ports (:18808 bridge + :18809 mock Hermes), different dummy token
and different marker text:
  (a) bridge stderr: dummy token ABSENT, wrong-token ABSENT, startup line shows
      "Token: [configured]" (no value dump)
  (b) "Turn start" line CONTAINS user text → transcript-in-logs finding REPRODUCED (R9)
  (c) /activity authed carries user_text/reply_text fragments (F-P11T3-2 context)
  (d) /activity WITHOUT token → 401 (auth boundary on transcript-bearing endpoint)

R14: disposable instances only; live :18790 (PID 935) NEVER contacted.
R7: dummy token redacted in saved output (presence/absence counts only).
Exit: 0 = probe completed (verdicts in output), 2 = setup failure.
"""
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
BRIDGE_PORT = 18808
MOCK_PORT = 18809
BASE = f"http://127.0.0.1:{BRIDGE_PORT}"
DUMMY_TOKEN = "p11t4g4-dummy-token-DO-NOT-USE-222222"  # R7: redacted in output
WRONG_TOKEN = "p11t4g4-wrong-token-DO-NOT-USE"
MARKER = "P11T4G4MARKER synthetic log probe email g4log@probe.invalid"
LOG_FILE = os.path.join(REPO, "docs/merge-evidence/P11-T4/p11t4-g4-bridge-stderr.log")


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

    code, _ = http("POST", "/message", token=WRONG_TOKEN, body={"text": "x"})
    print(f"[3] /message wrong-token → HTTP {code} (expect 401)")
    code, _ = http("POST", "/message", token=DUMMY_TOKEN,
                   body={"source": "iphone", "text": MARKER, "id": "p11t4g4-1"})
    print(f"[4] /message marker turn → HTTP {code}")

    act_code, act_body = 0, ""
    for _ in range(20):
        time.sleep(0.5)
        act_code, act_body = http("GET", "/activity", token=DUMMY_TOKEN)
        if act_code == 200 and "P11T4G4MARKER" in act_body:
            break
    print(f"[5] /activity authed → HTTP {act_code}")
    retention = False
    if act_code == 200:
        try:
            entries = json.loads(act_body).get("activity", [])
            hit = [e for e in entries if "P11T4G4MARKER" in str(e.get("user_text", ""))]
            retention = bool(hit)
            if hit:
                print(f"[6] activity entry FOUND → transcript retention in ring CONFIRMED "
                      f"(user_text={hit[0].get('user_text')!r})")
        except json.JSONDecodeError:
            print("[6] activity body not JSON")
    else:
        print("[6] no activity entry")
    code_unauth, _ = http("GET", "/activity")
    print(f"[7] /activity WITHOUT token → HTTP {code_unauth} (expect 401)")

    os.killpg(bridge.pid, signal.SIGTERM); os.killpg(mock.pid, signal.SIGTERM)
    try:
        bridge.wait(timeout=15); mock.wait(timeout=10)
    except subprocess.TimeoutExpired:
        os.killpg(bridge.pid, signal.SIGKILL); os.killpg(mock.pid, signal.SIGKILL)
    logf.close()
    print(f"[8] terminated bridge rc={bridge.returncode} mock rc={mock.returncode}")

    log_text = open(LOG_FILE, "rb").read().decode("utf-8", "replace")
    token_hits = len(re.findall(re.escape(DUMMY_TOKEN), log_text))
    wrong_hits = len(re.findall(re.escape(WRONG_TOKEN), log_text))
    marker_hits = len(re.findall(re.escape("P11T4G4MARKER"), log_text))
    configured_line = any("Token: [configured]" in ln for ln in log_text.splitlines())
    print(f"[9] stderr scan: dummy-token hits={token_hits} (expect 0), "
          f"wrong-token hits={wrong_hits} (expect 0), marker hits={marker_hits}, "
          f"startup 'Token: [configured]' line present={configured_line}")
    for line in log_text.splitlines():
        if "Turn start" in line:
            print(f"      transcript-in-log line (repro): {line[:170]}")
            break
    print(f"[10] VERDICT token-in-logs: {'CLEAN' if token_hits == 0 and wrong_hits == 0 else 'FINDING'}")
    print(f"[11] VERDICT transcript-in-logs: "
          f"{'REPRODUCED (Turn start carries user text)' if marker_hits else 'absent this run'}")
    print(f"[12] VERDICT activity-ring retention: {'CONFIRMED' if retention else 'not observed'}; "
          f"unauth boundary: {'401 OK' if code_unauth == 401 else f'UNEXPECTED {code_unauth}'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())