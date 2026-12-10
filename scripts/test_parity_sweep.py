"""Unit tests for scripts/parity_sweep.py — P0-T2 (G2 TDD).

Tiny fixture repos are built under tmp_path; the scanner itself is only ever
pointed at those fixtures (never at ~/vision-bridge), so the
test-suite is safe to run anywhere and writes nothing outside tmp_path.

Run:  python3 -m pytest scripts/test_parity_sweep.py -q
"""

import importlib.util
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

sys.dont_write_bytecode = True  # keep the repo tree clean (no __pycache__)

SCRIPT_DIR = Path(__file__).resolve().parent
SCRIPT = SCRIPT_DIR / "parity_sweep.py"


# --------------------------------------------------------------------------
# module loading (fails loudly while the implementation does not exist yet)
# --------------------------------------------------------------------------

def _load_parity_sweep():
    if not SCRIPT.exists():
        raise AssertionError(
            "parity_sweep.py does not exist at %s yet (red step of TDD)" % SCRIPT
        )
    spec = importlib.util.spec_from_file_location("parity_sweep", str(SCRIPT))
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


@pytest.fixture()
def ps():
    """Loads parity_sweep lazily so every test fails individually while the
    implementation does not exist yet (proper red step, not a collection error)."""
    return _load_parity_sweep()


# --------------------------------------------------------------------------
# fixture helpers
# --------------------------------------------------------------------------

FOO_SWIFT = """import Foundation

public struct AlphaService {
    public init() {}
}

public func alphaRun() -> String {
    return "alpha"
}

struct BetaView: View {
    var body: some View { Text("beta") }
}
"""

BAR_SWIFT = """import Foundation

public final class GammaService {
    public init() {}
}
"""

SERVER_PY = """# mini aiohttp-style server; static scan only, never executed
async def setup_routes(app, request):
    app.router.add_get("/", handle_root)
    app.router.add_get("/health", handle_health)
    app.router.add_post("/transcribe", handle_transcribe)
    if request.path == "/legacy":
        pass
"""

FLASK_PY = """@app.route("/status")
@app.route("/submit", methods=["POST"])
"""

RAYBAN_SWIFT = """import Foundation

public class RayBanManager {
    public init() {}
}
"""

INTERNAL_SWIFT = """import Foundation

class SpeechManager: NSObject {
    func start() {}
}

struct ClaudeBridge {}
"""

INFO_PLIST = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.test.fixtureapp</string>
    <key>NSCameraUsageDescription</key>
    <string>Need camera for capture.</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>fixturescheme</string>
            </array>
        </dict>
    </array>
    <key>UIBackgroundModes</key>
    <array>
        <string>audio</string>
    </array>
    <key>LSApplicationQueriesSchemes</key>
    <array>
        <string>fb-viewapp</string>
    </array>
</dict>
</plist>
"""

PROJECT_YML = """name: FixtureApp
targets:
  FixtureApp:
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.test.fixtureapp
"""


def _write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def make_source_repo(root):
    """Fixture 'source' repo: one feature that survives into merged, one that does not."""
    _write(root / "Sources" / "App" / "Foo.swift", FOO_SWIFT)
    _write(root / "Sources" / "App" / "Bar.swift", BAR_SWIFT)
    _write(root / "bridge" / "server.py", SERVER_PY)
    _write(root / "bridge" / "flask_app.py", FLASK_PY)
    _write(root / "App" / "Info.plist", INFO_PLIST)
    _write(root / "project.yml", PROJECT_YML)
    return root


def make_merged_repo(root):
    """Fixture 'merged' repo: source repo with GammaService deliberately removed."""
    src = root.parent / "srcA"
    shutil.copytree(str(src), str(root))
    (root / "Sources" / "App" / "Bar.swift").unlink()
    return root


def make_vision_repo(root):
    """Fixture 'second source' repo with one feature the merged repo lacks."""
    _write(root / "ios" / "ClaudeVision" / "Services" / "RayBanManager.swift", RAYBAN_SWIFT)
    return root


def run_cli(*args):
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    return subprocess.run(
        [sys.executable, str(SCRIPT)] + [str(a) for a in args],
        capture_output=True, text=True, env=env, timeout=120,
    )


# --------------------------------------------------------------------------
# (a) a feature known present in the fixture source repo is detected
# --------------------------------------------------------------------------

def test_a_known_features_detected_in_source_repo(ps, tmp_path):
    repo = make_source_repo(tmp_path / "srcA")
    scan = ps.scan_repo(repo)
    keys = set(scan.signals.keys())

    # Swift public types / funcs / views
    assert ("swift_type", "AlphaService") in keys
    assert ("swift_type", "GammaService") in keys
    assert ("swift_func", "alphaRun") in keys
    assert ("swift_view", "BetaView") in keys

    # bridge endpoints (aiohttp style + request.path + flask style)
    assert ("endpoint", "GET /") in keys
    assert ("endpoint", "GET /health") in keys
    assert ("endpoint", "POST /transcribe") in keys
    assert ("endpoint", "ANY /legacy") in keys          # request.path == comparison
    assert ("endpoint", "GET /status") in keys           # flask default method
    assert ("endpoint", "POST /submit") in keys          # flask methods=[...]

    # Info.plist signals
    assert ("plist_usage", "NSCameraUsageDescription") in keys
    assert ("plist_scheme", "fixturescheme") in keys
    assert ("plist_bgmode", "audio") in keys
    assert ("plist_query_scheme", "fb-viewapp") in keys

    # bundle id (literal plist value and project.yml agree -> one signal)
    assert ("bundle_id", "com.test.fixtureapp") in keys


# --------------------------------------------------------------------------
# (b) a feature deliberately removed from the fixture merged repo is a gap
# --------------------------------------------------------------------------

def test_b_removed_feature_appears_as_gap(ps, tmp_path):
    make_source_repo(tmp_path / "srcA")
    merged = make_merged_repo(tmp_path / "merged")
    vb = make_vision_repo(tmp_path / "vb")
    empty_b = tmp_path / "emptyB"
    empty_b.mkdir()

    scan_a = ps.scan_repo(tmp_path / "srcA")
    scan_m = ps.scan_repo(merged)
    scan_vb = ps.scan_repo(vb)
    scan_empty = ps.scan_repo(empty_b)

    # GammaService: present in source A, removed from merged -> gap sourced from A
    gaps_a = ps.compute_gaps(scan_a, scan_empty, scan_m)
    names_a = {g["name"] for g in gaps_a["gaps"]}
    assert "GammaService" in names_a
    assert "AlphaService" not in names_a  # survived the merge -> not a gap
    gamma = next(g for g in gaps_a["gaps"] if g["name"] == "GammaService")
    assert gamma["sources"] == ["A"]

    # RayBanManager: present only in the second source repo -> gap sourced from B
    gaps_b = ps.compute_gaps(scan_a, scan_vb, scan_m)
    names_b = {g["name"] for g in gaps_b["gaps"]}
    assert "RayBanManager" in names_b
    rayban = next(g for g in gaps_b["gaps"] if g["name"] == "RayBanManager")
    assert rayban["sources"] == ["B"]

    # full parity (merged contains everything) -> zero gaps
    shutil.copytree(str(vb / "ios"), str(merged / "ios"))
    shutil.copy2(str(tmp_path / "srcA" / "Sources" / "App" / "Bar.swift"),
                 str(merged / "Sources" / "App" / "Bar.swift"))
    scan_m2 = ps.scan_repo(merged)
    gaps_full = ps.compute_gaps(scan_a, scan_vb, scan_m2)
    assert gaps_full["gaps"] == []


# --------------------------------------------------------------------------
# (c) endpoint extraction on a mini server.py-like file
# --------------------------------------------------------------------------

def test_c_endpoint_extraction_mini_server(ps, tmp_path):
    bridge = tmp_path / "bridge"
    _write(bridge / "server.py", """
app.router.add_get("/health", h)
app.router.add_post("/upload", h)
app.router.add_put("/config", h)
app.router.add_delete("/item", h)
app.router.add_route("*", "/ws", h)
if request.path == "/legacy":
    pass
""")
    _write(bridge / "flask_app.py", FLASK_PY)

    scan = ps.scan_repo(tmp_path)
    eps = {name for (kind, name) in scan.signals if kind == "endpoint"}
    assert eps == {
        "GET /health",
        "POST /upload",
        "PUT /config",
        "DELETE /item",
        "ANY /ws",      # add_route("*", ...) -> ANY
        "ANY /legacy",  # request.path comparison, not registered via add_*
        "GET /status",
        "POST /submit",
    }


# --------------------------------------------------------------------------
# (d) internal (non-public) top-level Swift types are detected — Vision Bridge
#     is an app target whose feature classes (RayBanManager, SpeechManager,
#     ClaudeBridge) carry no access modifier; G4 requires them as gaps.
# --------------------------------------------------------------------------

def test_d_internal_types_detected_and_gapped(ps, tmp_path):
    repo = tmp_path / "internal"
    _write(repo / "Sources" / "App" / "Internal.swift", INTERNAL_SWIFT)
    _write(repo / "Sources" / "App" / "Hidden.swift",
           "private struct SecretHelper {}\nfileprivate class ImplDetail {}\n")

    scan = ps.scan_repo(repo)
    keys = set(scan.signals.keys())
    assert ("swift_type", "SpeechManager") in keys   # internal class, no modifier
    assert ("swift_type", "ClaudeBridge") in keys     # internal struct, no modifier
    assert ("swift_type", "SecretHelper") not in keys   # private -> implementation detail
    assert ("swift_type", "ImplDetail") not in keys     # fileprivate -> same

    # removed from merged repo -> appears as a gap
    gaps = ps.compute_gaps(scan, scan, ps.scan_repo(repo))
    assert gaps["gaps"] == []  # merged == source -> no gaps (sanity)
    empty = tmp_path / "empty"
    empty.mkdir()
    gaps2 = ps.compute_gaps(scan, scan, ps.scan_repo(empty))
    gap_names = {g["name"] for g in gaps2["gaps"]}
    assert "SpeechManager" in gap_names
    assert "ClaudeBridge" in gap_names


# --------------------------------------------------------------------------
# CLI contract: exit codes + --json (policy documented in parity_sweep.py)
# --------------------------------------------------------------------------

def test_cli_exit_codes_and_json(tmp_path):
    make_source_repo(tmp_path / "srcA")
    merged = make_merged_repo(tmp_path / "merged")
    empty_b = tmp_path / "emptyB"
    empty_b.mkdir()

    # gaps present -> exit 1, JSON on stdout
    r = run_cli("--source-a", tmp_path / "srcA", "--source-b", empty_b,
                "--merged", merged, "--json")
    assert r.returncode == 1, r.stderr
    data = json.loads(r.stdout)
    assert any(g["name"] == "GammaService" for g in data["gaps"])

    # full parity -> exit 0
    r2 = run_cli("--source-a", tmp_path / "srcA", "--source-b", empty_b,
                 "--merged", tmp_path / "srcA", "--json")
    assert r2.returncode == 0, r2.stderr
    assert json.loads(r2.stdout)["gaps"] == []

    # unreadable repo -> exit 2
    r3 = run_cli("--source-a", tmp_path / "does-not-exist", "--source-b", empty_b,
                 "--merged", tmp_path / "srcA")
    assert r3.returncode == 2
    assert r3.stderr.strip() != ""
