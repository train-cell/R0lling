#!/usr/bin/env python3
"""P10-T4 cold/warm start + memory probe — simctl timing on iPhone 17 simulator.

Method (benchmark_methodology; task §METHOD):
- COLD start: `simctl terminate` → wait process gone → baseline screenshot →
  t0 → `simctl launch` (wall of the launch cmd recorded separately) → poll
  screenshots (~0.2s cadence; each `simctl io screenshot` ~0.4s) until the frame
  hash differs from the pre-launch baseline = first rendered screenshot. Then
  settle 3s and capture host-process memory (`footprint` dirty MB + `ps` RSS KB).
- WARM start (resume): app foreground → launch MobileSafari (backgrounds R0lling)
  → baseline screenshot (Safari) → t0 → `simctl launch com.personal.r0lling`
  (resume; same pid) → poll until frame differs from Safari baseline.
- Render detection = md5 of PNG bytes (simctl output deterministic for identical
  content). Resolution is bounded by screenshot cadence (~0.4s) — documented.
- Memory: the simulator app runs as a HOST macOS process (verified: PID visible in
  `ps`), so `footprint <pid>` (iOS-style dirty footprint) + `ps -o rss=` are valid
  VM-feasible measurements. Captured at a fixed point (render + 3s settle) for
  consistency across the 10 cold runs.

R14: no bridge involved. R7: no secrets. DEV-3: simulator only (no physical device).
Output: results/start.jsonl (one record per run) + stdout summary.
"""
from __future__ import annotations

import hashlib
import json
import re
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
RESULTS = HERE / "results"
UDID = "EAE185CF-3E58-405F-BD6F-AB0AB2BDE439"  # iPhone 17 (iOS 27.2), booted
APP_ID = "com.personal.r0lling"
SAFARI_ID = "com.apple.mobilesafari"
APP_PROC_PATTERN = "R0llingApp.app/R0llingApp"

COLD_RUNS = 10
WARM_RUNS = 10
COLD_RENDER_DEADLINE = 45.0
WARM_RENDER_DEADLINE = 20.0
SETTLE_SECONDS = 3.0
POLL_INTERVAL = 0.2
SHOT_PATH = Path("/tmp/p10t4-shot.png")


def sh(cmd: list[str], timeout: float = 30.0) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)


def screenshot_hash() -> str | None:
    """Capture a screenshot and return md5 of its bytes, or None on failure."""
    if SHOT_PATH.exists():
        SHOT_PATH.unlink()
    r = sh(["xcrun", "simctl", "io", UDID, "screenshot", str(SHOT_PATH)], timeout=15.0)
    if r.returncode != 0 or not SHOT_PATH.exists():
        # one retry — simctl io occasionally flakes headless
        r = sh(["xcrun", "simctl", "io", UDID, "screenshot", str(SHOT_PATH)], timeout=15.0)
        if r.returncode != 0 or not SHOT_PATH.exists():
            return None
    return hashlib.md5(SHOT_PATH.read_bytes()).hexdigest()


def app_pid() -> int | None:
    r = sh(["pgrep", "-f", APP_PROC_PATTERN])
    pids = [int(x) for x in r.stdout.split() if x.strip().isdigit()]
    return pids[0] if pids else None


def terminate_app() -> bool:
    sh(["xcrun", "simctl", "terminate", UDID, APP_ID])
    deadline = time.monotonic() + 8.0
    while time.monotonic() < deadline:
        if app_pid() is None:
            return True
        time.sleep(0.2)
    return app_pid() is None


def launch_app(bundle: str) -> tuple[float, int | None]:
    """Launch (or resume) bundle; return (wall_ms_of_launch_cmd, pid)."""
    t0 = time.perf_counter()
    r = sh(["xcrun", "simctl", "launch", UDID, bundle], timeout=30.0)
    wall_ms = (time.perf_counter() - t0) * 1000.0
    pid = None
    m = re.search(r"\b(\d{2,7})\b", r.stdout or "")
    if m:
        pid = int(m.group(1))
    if r.returncode != 0:
        print(f"  WARN launch {bundle} rc={r.returncode}: {r.stderr.strip()[:120]}", file=sys.stderr)
    return wall_ms, pid


def wait_for_render(baseline: str | None, deadline_s: float) -> float | None:
    """Poll screenshots until hash differs from baseline; return elapsed (s) or None."""
    t0 = time.perf_counter()
    deadline = t0 + deadline_s
    while time.monotonic() < deadline:
        h = screenshot_hash()
        if h is not None and h != baseline:
            return time.perf_counter() - t0
        time.sleep(POLL_INTERVAL)
    return None


def capture_memory(pid: int | None) -> dict:
    out: dict = {"footprint_mb": None, "rss_kb": None}
    if pid is None:
        return out
    r = sh(["footprint", str(pid)], timeout=15.0)
    m = re.search(r"Footprint:\s*([\d.]+)\s*MB", r.stdout or "")
    if m:
        out["footprint_mb"] = float(m.group(1))
    p = sh(["ps", "-o", "rss=", "-p", str(pid)], timeout=10.0)
    if p.returncode == 0 and p.stdout.strip():
        out["rss_kb"] = int(p.stdout.strip())
    return out


def pct_r7(values: list[float], p: float) -> float | None:
    vals = sorted(values)
    if not vals:
        return None
    if len(vals) == 1:
        return vals[0]
    k = (len(vals) - 1) * p
    f, c = int(k // 1), int(-(-k // 1))
    if f == c:
        return vals[int(k)]
    return vals[f] * (c - k) + vals[c] * (k - f)


def summarize(vals: list[float]) -> dict:
    return {
        "n": len(vals),
        "median": round(sorted(vals)[len(vals) // 2] if len(vals) % 2 else
                       (sorted(vals)[len(vals) // 2 - 1] + sorted(vals)[len(vals) // 2]) / 2, 3),
        "p95": round(pct_r7(vals, 0.95), 3) if vals else None,
        "min": round(min(vals), 3) if vals else None,
        "max": round(max(vals), 3) if vals else None,
    }


def main() -> None:
    RESULTS.mkdir(parents=True, exist_ok=True)
    out_path = RESULTS / "start.jsonl"
    if out_path.exists():
        out_path.unlink()  # fresh file each invocation

    records: list[dict] = []

    # ── COLD runs ──────────────────────────────────────────────────────────
    print(f"=== COLD start ({COLD_RUNS} runs) ===")
    for run in range(1, COLD_RUNS + 1):
        terminated = terminate_app()
        time.sleep(0.5)
        baseline = screenshot_hash()  # pre-launch state (home/previous)
        t_start = time.perf_counter()
        launch_wall_ms, pid = launch_app(APP_ID)
        render_s = wait_for_render(baseline, COLD_RENDER_DEADLINE)
        time_to_render_ms = (render_s * 1000.0) if render_s is not None else None
        # total wall from t_start to first rendered screenshot
        total_ms = (time.perf_counter() - t_start) * 1000.0 if render_s is not None else None
        time.sleep(SETTLE_SECONDS)
        mem = capture_memory(app_pid())
        rec = {
            "run": run, "type": "cold", "terminated_ok": terminated,
            "launch_cmd_wall_ms": round(launch_wall_ms, 1),
            "time_to_render_ms": round(time_to_render_ms, 1) if time_to_render_ms else None,
            "total_wall_ms": round(total_ms, 1) if total_ms else None,
            "pid": pid, **mem,
        }
        records.append(rec)
        print(f"  cold run={run} launch_cmd={rec['launch_cmd_wall_ms']}ms "
              f"render={rec['time_to_render_ms']}ms total={rec['total_wall_ms']}ms "
              f"footprint={mem['footprint_mb']}MB rss={mem['rss_kb']}KB pid={pid}")

    # ── WARM runs (resume from background) ────────────────────────────────
    print(f"=== WARM start / resume ({WARM_RUNS} runs) ===")
    for run in range(1, WARM_RUNS + 1):
        # ensure app is foreground first
        if app_pid() is None:
            terminate_app()
            launch_app(APP_ID)
            wait_for_render(screenshot_hash(), COLD_RENDER_DEADLINE)
        # background R0lling via Safari
        sh(["xcrun", "simctl", "launch", UDID, SAFARI_ID])
        time.sleep(1.5)
        baseline = screenshot_hash()  # Safari screen
        t_start = time.perf_counter()
        launch_wall_ms, pid = launch_app(APP_ID)  # resume
        render_s = wait_for_render(baseline, WARM_RENDER_DEADLINE)
        time_to_render_ms = (render_s * 1000.0) if render_s is not None else None
        total_ms = (time.perf_counter() - t_start) * 1000.0 if render_s is not None else None
        rec = {
            "run": run, "type": "warm",
            "launch_cmd_wall_ms": round(launch_wall_ms, 1),
            "time_to_render_ms": round(time_to_render_ms, 1) if time_to_render_ms else None,
            "total_wall_ms": round(total_ms, 1) if total_ms else None,
            "pid": pid,
        }
        records.append(rec)
        print(f"  warm run={run} launch_cmd={rec['launch_cmd_wall_ms']}ms "
              f"render={rec['time_to_render_ms']}ms total={rec['total_wall_ms']}ms pid={pid}")

    # ── write + summary ───────────────────────────────────────────────────
    with out_path.open("w", encoding="utf-8") as fh:
        for rec in records:
            fh.write(json.dumps(rec, ensure_ascii=False) + "\n")

    print("\n=== SUMMARY ===")
    for typ in ("cold", "warm"):
        recs = [r for r in records if r["type"] == typ]
        for field in ("launch_cmd_wall_ms", "time_to_render_ms", "total_wall_ms"):
            vals = [r[field] for r in recs if isinstance(r.get(field), (int, float))]
            if vals:
                s = summarize(vals)
                print(f"  {typ} {field}: n={s['n']} median={s['median']} p95={s['p95']} "
                      f"min={s['min']} max={s['max']}")
        if typ == "cold":
            for field in ("footprint_mb", "rss_kb"):
                vals = [r[field] for r in recs if isinstance(r.get(field), (int, float))]
                if vals:
                    s = summarize(vals)
                    print(f"  {typ} memory {field}: n={s['n']} median={s['median']} "
                          f"p95={s['p95']} min={s['min']} max={s['max']}")
    print(f"\nraw: {out_path}")


if __name__ == "__main__":
    main()