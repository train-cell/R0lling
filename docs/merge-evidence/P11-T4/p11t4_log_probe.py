#!/usr/bin/env python3
"""P11-T4 probe A — bridge log/transcript leak + temp-file posture (fresh runtime proof).

R14: disposable instance on :18800 with an obviously-dummy token; live :18790 NEVER contacted.
R7: the dummy token value is redacted in all saved output (only presence/absence counted).

Method:
  1. Launch bridge/server.py on 127.0.0.1:18800, stderr captured to a log file.
  2. POST /message with synthetic marker text (fake PII: invalid TLD email, 555-range phone).
  3. GET /activity (authed) — in-memory activity ring content check.
  4. GET /token from loopback — by-design localhost token endpoint behavior.
  5. Stat the bridge temp dir mode (expect 0700) while running.
  6. Terminate bridge; verify temp dir removed (shutdown rmtree).
  7. Scan captured stderr for: dummy token value (expect ABSENT), marker text
     (report PRESENT/ABSENT — transcript-in-logs evidence).

Exit codes: 0 = probe completed (verdicts in output), 2 = setup failure.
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
PORT = 18800
BASE = f"http://127.0.0.1:{PORT}"
DUMMY_TOKEN = "p11t4-dummy-token-DO-NOT-USE-000000"  # obviously fake (R7: redacted in output)
MARKER = "P11T4SYNTHETICMARKER email probe@probe.invalid phone 5550199"
LOG_FILE = os.path.join(REPO, "docs/merge-evidence/P11-T4/p11t4-bridge-stderr.log")
HERMES_DEAD_URL = "http://127.0.0.1:1"  # nothing listens → immediate ECONNREFUSED, no real service touched


def http(method: str, path: str, token: str | None = None, body: dict | None = None):
    url = BASE + path
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    if data:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return resp.status, resp.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")


def main() -> int:
    # Pre-flight: port must be free (never 18790)
    for line in subprocess.run(["lsof", "-i", f":{PORT}"], capture_output=True, text=True).stdout.splitlines():
        print(f"PRE-FLIGHT port {PORT} busy: {line}")
        return 2

    env = dict(os.environ, VISION_BRIDGE_TOKEN=DUMMY_TOKEN)
    logf = open(LOG_FILE, "wb")
    proc = subprocess.Popen(
        [os.path.join(REPO, "bridge/.venv/bin/python"), os.path.join(REPO, "bridge/server.py"),
         "--port", str(PORT), "--hermes-url", HERMES_DEAD_URL, "--tts-mode", "ios"],
        stdout=logf, stderr=subprocess.STDOUT, env=env, cwd=REPO,
        start_new_session=True,
    )
    print(f"[1] bridge launched pid={proc.pid} port={PORT} (R14 disposable; :18790 untouched)")

    # Wait for health
    healthy = False
    for _ in range(40):
        try:
            code, _ = http("GET", "/health")
            if code == 200:
                healthy = True
                break
        except OSError:
            pass
        time.sleep(0.25)
    if not healthy:
        print("[!] bridge never became healthy — aborting")
        os.killpg(proc.pid, signal.SIGTERM)
        proc.wait(timeout=10)
        logf.close()
        return 2
    print("[2] /health 200 OK")

    # 3) Auth matrix sanity: wrong token → 401 (token must not leak into error/log later)
    code, _ = http("POST", "/message", token="definitely-wrong-token", body={"text": "x"})
    print(f"[3] /message wrong-token → HTTP {code} (expect 401)")

    # 4) Synthetic marker turn via /message (authed)
    code, _ = http("POST", "/message", token=DUMMY_TOKEN,
                   body={"source": "iphone", "text": MARKER, "id": "p11t4-probe-1"})
    print(f"[4] /message marker turn → HTTP {code} (expect 204)")
    time.sleep(3.0)  # turn start logged; Hermes dead port → fast failure

    # 5) Activity ring (authed) — does it carry transcript fragments?
    code, act_body = http("GET", "/activity", token=DUMMY_TOKEN)
    marker_in_activity = MARKER[:60] in act_body if code == 200 else False
    print(f"[5] /activity → HTTP {code}; marker text present in activity ring: {marker_in_activity}")

    # 6) /token loopback endpoint (by design serves token to direct loopback)
    code, tok_body = http("GET", "/token")
    token_served = DUMMY_TOKEN in tok_body if code == 200 else False
    print(f"[6] /token loopback → HTTP {code}; served dummy token: {token_served} (by-design localhost endpoint)")

    # 7) Temp dir posture while running
    tmp_dirs = glob.glob("/tmp/vision-bridge-tts-*") + glob.glob("/private/tmp/vision-bridge-tts-*")
    # mkdtemp uses TMPDIR of the server process; also check $TMPDIR default
    tmp_dirs += glob.glob(os.path.expandvars("$TMPDIR/vision-bridge-tts-*")) if os.environ.get("TMPDIR") else []
    tmp_dirs = sorted(set(tmp_dirs))
    if tmp_dirs:
        st = os.stat(tmp_dirs[0])
        mode = oct(st.st_mode & 0o777)
        print(f"[7] temp dir {tmp_dirs[0]} mode={mode} (expect 0o700) → {'PASS' if mode == '0o700' else 'FAIL'}")
    else:
        print("[7] WARN no vision-bridge-tts-* temp dir found while running (TTS=ios mode may skip mkdtemp? verify)")

    # 8) Shutdown; temp dir must be removed
    os.killpg(proc.pid, signal.SIGTERM)
    try:
        proc.wait(timeout=15)
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, signal.SIGKILL)
        proc.wait(timeout=5)
    logf.close()
    print(f"[8] bridge terminated rc={proc.returncode}")
    time.sleep(1.0)
    leftover = glob.glob("/tmp/vision-bridge-tts-*") + glob.glob("/private/tmp/vision-bridge-tts-*")
    print(f"[9] temp dirs after shutdown: {leftover or 'NONE (rmtree cleanup verified)'}")

    # 10) Log scan — token absence + marker presence
    with open(LOG_FILE, "rb") as f:
        log_text = f.read().decode("utf-8", "replace")
    token_hits = len(re.findall(re.escape(DUMMY_TOKEN), log_text))
    marker_hits = len(re.findall(re.escape("P11T4SYNTHETICMARKER"), log_text))
    wrong_token_hits = len(re.findall(re.escape("definitely-wrong-token"), log_text))
    print(f"[10] stderr log scan: dummy-token hits={token_hits} (expect 0), "
          f"wrong-token hits={wrong_token_hits} (expect 0), marker hits={marker_hits}")
    if marker_hits:
        # show the redacted context line (dummy token already absent; marker is synthetic)
        for line in log_text.splitlines():
            if "P11T4SYNTHETICMARKER" in line:
                print(f"      log line: {line[:200]}")
                break

    verdict_token = "CLEAN" if token_hits == 0 else "FINDING: token in logs"
    verdict_transcript = ("FINDING: transcript content in bridge logs" if marker_hits
                          else "clean (no transcript in logs)")
    print(f"[11] VERDICT token-in-logs: {verdict_token}")
    print(f"[12] VERDICT transcript-in-logs: {verdict_transcript}")
    print(f"[13] VERDICT activity-ring carries transcript fragments: {marker_in_activity}")
    return 0


if __name__ == "__main__":
    sys.exit(main())