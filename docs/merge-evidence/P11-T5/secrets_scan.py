#!/usr/bin/env python3
"""P11-T5 secrets scan harness (read-only).

Runs git-grep pattern sets against (a) the tracked working tree and
(b) full git history (all revs). Raw output is written to a raw dir
OUTSIDE the repo; only masked summaries are printed/saved into the
evidence folder (R7: secret values never stored).

Usage: secrets_scan.py <set-letter A|B> [--history-only|--tree-only]
Exit codes: 0 = scan completed (hit counts in summary), 2 = usage error.
Note: git grep exit 1 per pattern simply means "no matches" (clean),
which this harness normalizes; overall exit reflects scan completion.
"""
from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

# Repo root derived from this script's location (docs/merge-evidence/P11-T5/ → 4 levels up)
REPO = Path(__file__).resolve().parents[3]
RAW_DIR = Path("/private/var/folders/wh/r6p39p_14955ntkrfjt6ks8w0000gn/T/opencode/p11t5-raw")
PATTERNS_FILE = Path(__file__).parent / "scan_patterns.txt"


def load_patterns(set_letter: str) -> list[tuple[str, str]]:
    pats = []
    for line in PATTERNS_FILE.read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        name, pat = line.split("\t", 1)
        if name.startswith(set_letter):
            pats.append((name, pat))
    return pats


def run_grep(pat: str, revs: list[str] | None) -> tuple[int, str]:
    """git grep -I -n -E (with -P fallback for (?i)); returns (exit, output)."""
    base = ["git", "grep", "-I", "-n"]
    # (?i) inline flag needs PCRE support in git grep.
    flags = ["-P"] if "(?i)" in pat else ["-E"]
    cmd = base + flags + [pat]
    if revs is None:
        cmd.append("--")  # working tree, tracked files only
    else:
        cmd += revs
    proc = subprocess.run(cmd, cwd=REPO, capture_output=True, text=True)
    return proc.returncode, proc.stdout


def mask(pattern: str, line: str) -> str:
    """Replace regex matches inside a hit line with [MASKED]."""
    try:
        rx = re.compile(pattern)  # Python re supports (?i) inline flags
    except re.error:
        return line[:120]
    return rx.sub("[MASKED]", line)


def main() -> int:
    if len(sys.argv) < 2 or sys.argv[1] not in ("A", "B"):
        print("usage: secrets_scan.py <A|B> [--history-only|--tree-only]", file=sys.stderr)
        return 2
    set_letter = sys.argv[1]
    mode = sys.argv[2] if len(sys.argv) > 2 else "both"
    RAW_DIR.mkdir(parents=True, exist_ok=True)

    revs = subprocess.run(
        ["git", "rev-list", "--all"], cwd=REPO, capture_output=True, text=True
    ).stdout.split()
    print(f"# revs available: {len(revs)}")

    for name, pat in load_patterns(set_letter):
        # --- working tree (tracked files) ---
        if mode in ("both", "tree-only"):
            rc, out = run_grep(pat, None)
            hits = [l for l in out.splitlines() if l.strip()]
            (RAW_DIR / f"{name}.tree.raw").write_text(out)
            print(f"\n## {name} [TREE] exit={rc} hits={len(hits)}")
            for h in hits[:15]:
                print("  " + mask(pat, h)[:200])
            if len(hits) > 15:
                print(f"  ... +{len(hits) - 15} more (raw: {RAW_DIR.name}/{name}.tree.raw)")
        # --- full history ---
        if mode in ("both", "history-only"):
            rc, out = run_grep(pat, revs)
            hits = [l for l in out.splitlines() if l.strip()]
            (RAW_DIR / f"{name}.hist.raw").write_text(out)
            # aggregate per file for high-volume patterns
            files: dict[str, int] = {}
            for h in hits:
                # format rev:file:line:content (or file:line for tree)
                parts = h.split(":", 3)
                key = parts[1] if len(parts) >= 2 else h[:80]
                files[key] = files.get(key, 0) + 1
            print(f"\n## {name} [HISTORY] exit={rc} hits={len(hits)} files={len(files)}")
            for f, c in sorted(files.items(), key=lambda kv: -kv[1])[:20]:
                print(f"  {c:5d}  {f}")
            if len(files) > 20:
                print(f"  ... +{len(files) - 20} more files (raw: {RAW_DIR.name}/{name}.hist.raw)")
    return 0


if __name__ == "__main__":
    sys.exit(main())