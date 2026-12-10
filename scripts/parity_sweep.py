#!/usr/bin/env python3
"""parity_sweep — read-only feature parity oracle for ROLLING-VISION-MERGE (P0-T2).

Scans two source repos (R0lling and Vision Bridge) plus the merged repo and
reports every feature signal present in the sources but missing from the
merged repo. stdlib-only, Python 3.9-compatible, strictly READ-ONLY (it never
writes to any scanned repo; output goes to stdout and/or --out).

Signals extracted per repo:
  * swift_type   — top-level Swift types (struct/class/enum/protocol/actor).
                   Access modifiers public/open/internal/package are matched;
                   private/fileprivate are skipped (implementation details).
                   NOTE: Vision Bridge is an *app* target, so its feature
                   classes (RayBanManager, SpeechManager, ClaudeBridge) carry
                   no access modifier. Detecting internal top-level types is
                   therefore required for the parity oracle to catch them —
                   a public-only scan would miss exactly the features G4 must
                   surface. (Justified deviation from a literal "public only".)
  * swift_func   — public/open Swift functions (top-level or methods)
  * swift_view   — SwiftUI `struct X: View` / `struct X: App` declarations
  * endpoint     — bridge HTTP/WS routes: aiohttp `add_get/add_post/...`,
                   `add_route("*", path)`, `request.path == "..."` (ANY),
                   Flask-style `@app.route(...)` (GET unless methods=[...] given)
  * plist_usage  — NS*UsageDescription keys in any Info.plist
  * plist_scheme — CFBundleURLSchemes entries
  * plist_query_scheme — LSApplicationQueriesSchemes entries
  * plist_bgmode — UIBackgroundModes entries
  * bundle_id    — literal CFBundleIdentifier in Info.plist or PRODUCT_BUNDLE_IDENTIFIER
                   in any project.yml

Known limitations (documented, by design — this is an oracle, not a compiler):
  * multi-line SwiftUI protocol conformances are not matched (single-line only);
  * Swift symbols inside comments/strings may produce false positives;
  * Flask routes without `methods=` are reported as GET;
  * DAT versions, prompts and docs are NOT signals — they live in
    docs/MERGE_FEATURE_INVENTORY.md instead.

Exit-code policy:
  0 — full parity (no gaps);
  1 — gaps found (report produced; expected while the merge is in progress);
  2 — usage/IO error (missing or unreadable repo path).

Usage:
  python3 scripts/parity_sweep.py [--source-a PATH] [--source-b PATH]
                                  [--merged PATH] [--json] [--out FILE]
                                  [--label-a NAME] [--label-b NAME]

Defaults: --source-a is the repo containing this script (parent of scripts/),
--merged equals --source-a (the baseline state before any Vision Bridge code
lands), --source-b is ~/vision-bridge (override with the flag or
the PARITY_VB_REPO environment variable). The script never writes to any repo.
"""

import argparse
import json
import os
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

# ---------------------------------------------------------------------------
# constants
# ---------------------------------------------------------------------------

DEFAULT_VB_REPO = os.environ.get("PARITY_VB_REPO", os.path.expanduser("~/vision-bridge"))

EXCLUDED_DIR_NAMES = {
    ".build", ".git", "node_modules", "build-sim", "build", "DerivedData",
    "Pods", "__pycache__", ".swiftpm", "checkouts", ".venv", "venv",
    "Preview Content",
}

RE_SWIFT_TYPE = re.compile(
    r"^(?!private\s|fileprivate\s)"                        # skip private/fileprivate (impl detail)
    r"(?:(?:public|open|internal|package)\s+)?"            # optional access modifier
    r"(?:final\s+)?(?:struct|class|enum|protocol|actor)\s+([A-Za-z_]\w*)"
)
RE_SWIFT_FUNC = re.compile(
    r"^\s*(?:public|open)\s+(?:static\s+)?func\s+([A-Za-z_]\w*)"
)
RE_SWIFT_VIEW = re.compile(
    r"\bstruct\s+([A-Za-z_]\w*)\s*:\s*(?:[A-Za-z_]\w*\s*,\s*)*(View|App)\b"
)

RE_AIOHTTP_ROUTE = re.compile(
    r"""add_(get|post|put|delete|patch)\(\s*["']([^"']+)["']"""
)
RE_AIOHTTP_ADD_ROUTE = re.compile(
    r"""add_route\(\s*["']([^"']*)["']\s*,\s*["']([^"']+)["']"""
)
RE_PATH_CMP = re.compile(
    r"""(?:request|req)\.path\s*==\s*["']([^"']+)["']"""
)
RE_FLASK_ROUTE = re.compile(
    r"""@[\w.]+\.route\(\s*["']([^"']+)["']([^)]*)\)"""
)
RE_FLASK_METHODS = re.compile(r"""methods\s*=\s*\[\s*["'](\w+)["']""")

RE_BUNDLE_ID_YML = re.compile(
    r"""PRODUCT_BUNDLE_IDENTIFIER:\s*["']?([A-Za-z0-9._-]+)"""
)


# ---------------------------------------------------------------------------
# scan result container
# ---------------------------------------------------------------------------

class RepoScan:
    """Signals of one repo: (kind, name) -> set of module labels."""

    def __init__(self, root):
        self.root = str(root)
        self.signals = {}  # type: dict

    def add(self, kind, name, module):
        self.signals.setdefault((kind, name), set()).add(module)

    def to_dict(self):
        return {
            "root": self.root,
            "signals": sorted(
                {"kind": k, "name": n, "modules": sorted(m)}
                for (k, n), m in self.signals.items()
            ),
        }


# ---------------------------------------------------------------------------
# file walking helpers (read-only)
# ---------------------------------------------------------------------------

def _walk_files(root):
    """Yield every file under root, pruning build/dependency directories."""
    for dirpath, dirnames, filenames in os.walk(str(root)):
        dirnames[:] = sorted(
            d for d in dirnames
            if d not in EXCLUDED_DIR_NAMES and not d.endswith(".egg-info")
        )
        for name in sorted(filenames):
            yield Path(dirpath) / name


def _is_test_file(path):
    parts = path.parts
    return "Tests" in parts or path.name.endswith("Tests.swift")


def _module_for(path, root):
    """Human-readable module label for a source file.

    Sources/<App>/<Module>/... -> '<Module>' (or 'UI/Journal' when nested);
    anything else -> the parent directory path relative to the repo root.
    """
    try:
        rel = path.relative_to(root)
    except ValueError:
        return "(outside)"
    parts = rel.parts
    if len(parts) >= 3 and parts[0] == "Sources":
        mid = parts[1:-1]  # e.g. ('R0lling', 'AI')
        if len(mid) >= 2:
            return "/".join(mid[1:])
        if mid:
            return mid[0]
        return "(root)"
    if len(parts) >= 2:
        return "/".join(parts[:-1])
    return "(root)"


# ---------------------------------------------------------------------------
# per-language extractors
# ---------------------------------------------------------------------------

def scan_swift_file(path, root, scan):
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return
    module = _module_for(path, root)
    for line in text.splitlines():
        m = RE_SWIFT_TYPE.match(line)
        if m:
            scan.add("swift_type", m.group(1), module)
        m = RE_SWIFT_FUNC.match(line)
        if m:
            scan.add("swift_func", m.group(1), module)
        for m in RE_SWIFT_VIEW.finditer(line):
            scan.add("swift_view", m.group(1), module)


def scan_python_file(path, root, scan):
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return
    module = _module_for(path, root)

    registered_paths = set()  # paths registered via add_* in this file
    for m in RE_AIOHTTP_ROUTE.finditer(text):
        method, route_path = m.group(1).upper(), m.group(2)
        registered_paths.add(route_path)
        scan.add("endpoint", "%s %s" % (method, route_path), module)
    for m in RE_AIOHTTP_ADD_ROUTE.finditer(text):
        method = (m.group(1) or "*").upper()
        if method == "*":
            method = "ANY"
        registered_paths.add(m.group(2))
        scan.add("endpoint", "%s %s" % (method, m.group(2)), module)
    for m in RE_FLASK_ROUTE.finditer(text):
        route_path, rest = m.group(1), m.group(2)
        mm = RE_FLASK_METHODS.search(rest)
        method = mm.group(1).upper() if mm else "GET"
        registered_paths.add(route_path)
        scan.add("endpoint", "%s %s" % (method, route_path), module)
    for m in RE_PATH_CMP.finditer(text):
        # bare `request.path == "..."` dispatch: report as ANY unless the same
        # path was already registered via an explicit add_* call in this file.
        if m.group(1) not in registered_paths:
            scan.add("endpoint", "ANY %s" % m.group(1), module)


def _iter_plist_dicts(element):
    """Yield every <dict> element in an XML plist tree."""
    if element.tag == "dict":
        yield element
    for child in element:
        for d in _iter_plist_dicts(child):
            yield d


def scan_plist_file(path, root, scan):
    try:
        tree = ET.parse(str(path))
    except (ET.ParseError, OSError):
        # binary plists or malformed files: report nothing, never crash the sweep
        return
    module = _module_for(path, root)
    for dct in _iter_plist_dicts(tree.getroot()):
        children = list(dct)
        for i, child in enumerate(children):
            if child.tag != "key":
                continue
            key = (child.text or "").strip()
            if i + 1 >= len(children):
                continue
            value = children[i + 1]

            if key.startswith("NS") and key.endswith("UsageDescription"):
                scan.add("plist_usage", key, module)
            elif key == "CFBundleIdentifier":
                literal = "".join(value.itertext()).strip()
                if literal and not literal.startswith("$("):
                    scan.add("bundle_id", literal, module)
            elif key == "UIBackgroundModes":
                for item in value.iter("string"):
                    if item.text:
                        scan.add("plist_bgmode", item.text.strip(), module)
            elif key == "LSApplicationQueriesSchemes":
                for item in value.iter("string"):
                    if item.text:
                        scan.add("plist_query_scheme", item.text.strip(), module)
            elif key == "CFBundleURLSchemes":
                for item in value.iter("string"):
                    if item.text:
                        scan.add("plist_scheme", item.text.strip(), module)


def scan_project_yml(path, root, scan):
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return
    module = _module_for(path, root)
    for m in RE_BUNDLE_ID_YML.finditer(text):
        scan.add("bundle_id", m.group(1), module)


# ---------------------------------------------------------------------------
# repo scanning
# ---------------------------------------------------------------------------

def scan_repo(root):
    """Read-only scan of one repo. `root` must exist and be a directory."""
    root = Path(root).resolve()
    if not root.is_dir():
        raise NotADirectoryError("not a directory (or unreadable): %s" % root)

    scan = RepoScan(root)
    for path in _walk_files(root):
        name = path.name
        suffix = path.suffix
        if suffix == ".swift" and not _is_test_file(path):
            scan_swift_file(path, root, scan)
        elif suffix == ".py" and not name.endswith("_test.py") \
                and not name.startswith("test_"):
            scan_python_file(path, root, scan)
        elif name == "Info.plist":
            scan_plist_file(path, root, scan)
        elif name == "project.yml":
            scan_project_yml(path, root, scan)
    return scan


# ---------------------------------------------------------------------------
# diff / gap computation
# ---------------------------------------------------------------------------

def compute_gaps(scan_a, scan_b, scan_m):
    """Gaps = signals in (A or B) that are missing from the merged repo M."""
    gaps = []
    for key in sorted(set(scan_a.signals) | set(scan_b.signals)):
        if key in scan_m.signals:
            continue
        kind, name = key
        sources = []
        if key in scan_a.signals:
            sources.append("A")
        if key in scan_b.signals:
            sources.append("B")
        modules = sorted(
            scan_a.signals.get(key, set()) | scan_b.signals.get(key, set())
        )
        gaps.append({
            "kind": kind,
            "name": name,
            "sources": sources,
            "modules": modules,
        })
    return {
        "counts": {
            "source_a_signals": len(scan_a.signals),
            "source_b_signals": len(scan_b.signals),
            "merged_signals": len(scan_m.signals),
            "gaps": len(gaps),
        },
        "gaps": gaps,
    }


# ---------------------------------------------------------------------------
# reporting
# ---------------------------------------------------------------------------

KIND_ORDER = [
    "swift_type", "swift_func", "swift_view", "endpoint",
    "plist_usage", "plist_scheme", "plist_query_scheme", "plist_bgmode",
    "bundle_id",
]


def render_markdown(report, label_a="R0lling", label_b="Vision Bridge"):
    counts = report["counts"]
    lines = []
    lines.append("# Parity Sweep — gap report")
    lines.append("")
    lines.append("- source A (%s): %d signals" % (label_a, counts["source_a_signals"]))
    lines.append("- source B (%s): %d signals" % (label_b, counts["source_b_signals"]))
    lines.append("- merged repo: %d signals" % counts["merged_signals"])
    lines.append("- **gaps: %d**" % counts["gaps"])
    lines.append("")
    if not report["gaps"]:
        lines.append("No parity gaps: every source signal exists in the merged repo.")
        return "\n".join(lines) + "\n"

    by_kind = {}
    for gap in report["gaps"]:
        by_kind.setdefault(gap["kind"], []).append(gap)

    for kind in KIND_ORDER:
        if kind not in by_kind:
            continue
        lines.append("## %s (%d gaps)" % (kind, len(by_kind[kind])))
        lines.append("")
        lines.append("| name | source | module(s) |")
        lines.append("|---|---|---|")
        for gap in sorted(by_kind[kind], key=lambda g: g["name"]):
            src = "+".join(
                label_a if s == "A" else label_b for s in gap["sources"]
            )
            lines.append("| `%s` | %s | %s |" % (
                gap["name"], src, ", ".join("`%s`" % m for m in gap["modules"]),
            ))
        lines.append("")
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Read-only feature parity oracle (P0-T2). "
                    "Exit: 0 = parity, 1 = gaps found, 2 = error.",
    )
    default_a = Path(__file__).resolve().parent.parent
    parser.add_argument("--source-a", default=str(default_a),
                        help="first source repo (default: this repo)")
    parser.add_argument("--source-b", default=DEFAULT_VB_REPO,
                        help="second source repo (default: %s)" % DEFAULT_VB_REPO)
    parser.add_argument("--merged", default=None,
                        help="merged repo (default: same as --source-a)")
    parser.add_argument("--json", action="store_true", help="JSON output")
    parser.add_argument("--out", default=None, help="also write report to FILE")
    parser.add_argument("--label-a", default="R0lling")
    parser.add_argument("--label-b", default="Vision Bridge")
    args = parser.parse_args(argv)

    merged = args.merged or args.source_a
    try:
        scan_a = scan_repo(args.source_a)
        scan_b = scan_repo(args.source_b)
        scan_m = scan_repo(merged)
    except (NotADirectoryError, OSError) as exc:
        sys.stderr.write("parity_sweep error: %s\n" % exc)
        return 2

    report = compute_gaps(scan_a, scan_b, scan_m)
    if args.json:
        report["labels"] = {"a": args.label_a, "b": args.label_b}
        output = json.dumps(report, indent=2, sort_keys=True) + "\n"
    else:
        output = render_markdown(report, args.label_a, args.label_b)

    if args.out:
        try:
            Path(args.out).write_text(output, encoding="utf-8")
        except OSError as exc:
            sys.stderr.write("parity_sweep error: cannot write %s: %s\n"
                             % (args.out, exc))
            return 2

    sys.stdout.write(output)
    return 1 if report["counts"]["gaps"] else 0


if __name__ == "__main__":
    sys.exit(main())
