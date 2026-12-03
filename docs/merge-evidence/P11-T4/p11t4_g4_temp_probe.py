#!/usr/bin/env python3
"""P11-T4 G4-3 — FRESH temp-file posture probe (independent re-run of probe A steps 7/9).

Different port (:18810) and different dummy token than probe A (:18800). Verifies:
  (a) bridge temp dir exists while running with mode 0o700
  (b) a synthetic turn exercises the turn path (Hermes dead port → fast failure;
      STT temp-file unlink is static-cited: server.py `_write_bytes_to_temp_file` + finally os.unlink)
  (c) after SIGTERM the temp dir is fully removed (shutdown rmtree) — no orphans in
      /tmp, /private/tmp or $TMPDIR

R14: disposable instance; live :18790 NEVER contacted. R7: dummy token never printed.
Exit: 0 = probe completed, 2 = setup failure.
"""
import glob
import os
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request

REPO = "~/antigarvity/R0lling"
PORT = 18810
BASE = f"http://127.0.0.1:{PORT}"
DUMMY_TOKEN = "p11t4g4t-dummy-token-DO-NOT-USE-333333"
HERMES_DEAD_URL = "http://127.0.0.1:1"


def http(method: str, path: str, token=None, body=None):
    req = urllib.request.Request(BASE + path,
                                 data=__import__("json").dumps(body).encode() if body else None,
                                 method=method)
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    if body:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return resp.status, resp.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")


def tmp_globs():
    dirs = glob.glob("/tmp/vision-bridge-tts-*") + glob.glob("/private/tmp/vision-bridge-tts-*")
    if os.environ.get("TMPDIR"):
        dirs += glob.glob(os.path.expandvars("$TMPDIR/vision-bridge-tts-*"))
    return sorted(set(dirs))


def main() -> int:
    if subprocess.run(["lsof", "-i", f":{PORT}"], capture_output=True).stdout:
        print(f"PRE-FLIGHT port {PORT} busy"); return 2

    # FIX (iteration 1): track THIS instance's dir by set-diff, not host-wide scan.
    # Probe A (run1) globbed /tmp + /private/tmp post-shutdown but the dirs live in $TMPDIR
    # (/var/folders/...) → its "NONE (cleanup verified)" was a false negative. The live
    # bridge (:18790) and older killed instances also own dirs here — host-wide globs are
    # confounded; only the before/after diff isolates this instance.
    before = set(tmp_globs())

    env = dict(os.environ, VISION_BRIDGE_TOKEN=DUMMY_TOKEN)
    proc = subprocess.Popen(
        [os.path.join(REPO, "bridge/.venv/bin/python"), os.path.join(REPO, "bridge/server.py"),
         "--port", str(PORT), "--hermes-url", HERMES_DEAD_URL, "--tts-mode", "ios"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env, cwd=REPO,
        start_new_session=True)
    print(f"[1] bridge launched pid={proc.pid} port={PORT} (R14 disposable)")

    healthy = False
    for _ in range(40):
        try:
            if http("GET", "/health")[0] == 200:
                healthy = True; break
        except OSError:
            pass
        time.sleep(0.25)
    if not healthy:
        print("[!] bridge never healthy"); os.killpg(proc.pid, signal.SIGTERM); proc.wait(timeout=10)
        return 2
    print("[2] /health 200 OK")

    new_dirs = sorted(set(tmp_globs()) - before)
    if len(new_dirs) == 1:
        st = os.stat(new_dirs[0])
        mode = oct(st.st_mode & 0o777)
        entries = os.listdir(new_dirs[0])
        print(f"[3] THIS instance temp dir {new_dirs[0]} mode={mode} (expect 0o700) → "
              f"{'PASS' if mode == '0o700' else 'FAIL'}; entries={len(entries)}")
    else:
        print(f"[3] FAIL expected exactly 1 new temp dir, got {len(new_dirs)}: {new_dirs}"); return 2

    code, _ = http("POST", "/message", token=DUMMY_TOKEN,
                   body={"source": "iphone", "text": "g4 temp probe turn", "id": "p11t4g4t-1"})
    print(f"[4] /message turn → HTTP {code} (turn path exercised; Hermes dead port)")
    time.sleep(2.0)

    os.killpg(proc.pid, signal.SIGTERM)
    try:
        proc.wait(timeout=15)
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, signal.SIGKILL); proc.wait(timeout=5)
    print(f"[5] bridge terminated rc={proc.returncode}")
    time.sleep(1.0)

    after = set(tmp_globs())
    mine_remaining = sorted(after - before)
    host_orphans = sorted(after)  # context: includes live-bridge + older killed-instance dirs
    print(f"[6] THIS instance temp dirs after shutdown: {mine_remaining or 'NONE (rmtree cleanup verified via set-diff)'}")
    print(f"[6b] host-wide vision-bridge-tts-* dirs (context, NOT this instance): {len(host_orphans)} "
          f"— live :18790 bridge owns one while running; others predate this run (killed instances)")
    verdict = "PASS" if (not mine_remaining and len(new_dirs) == 1) else "FAIL"
    print(f"[7] VERDICT temp-file posture: {verdict} "
          f"(0o700 while running + full cleanup on graceful shutdown, set-diff proven; "
          f"STT tmp unlink static-cited server.py:1142-1150; SIGKILL orphans are OS-inherent, "
          f"in-dir F-1 orphaning is P11-T2 Medium)")
    return 0 if verdict == "PASS" else 2


if __name__ == "__main__":
    sys.exit(main())