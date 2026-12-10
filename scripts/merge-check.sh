#!/usr/bin/env bash
# =============================================================================
# scripts/merge-check.sh — P9-T2 · Local CI parity (ROLLING-VISION-MERGE)
#
# Runs locally, in order and fail-fast, the checks that .github/workflows/
# swift-ci.yml executes on hosted runners, plus the merge-specific bridge and
# packaging gates. Hosted runs remain PENDING per R1 (NO push — this script
# never mutates anything remote; SwiftPM/xcodegen dependency fetches, if any,
# are read-only).
#
# Steps (dispatch contract):
#   0. Toolchain preflight: DEVELOPER_DIR per DEV-1 — exported only if unset
#      AND the known Xcode path exists; otherwise warn + default toolchain.
#   1. swift build --build-tests                        [CI: build-and-test]
#   2. swift test — full suite, both bundles            [CI: build-and-test]
#      (R0llingTests + RollingCaptureKitTests)
#   3. verification/verify_*.py — 5 guards, separately  [CI: python-verify]
#   4. bridge pytest (in-process aiohttp TestClient — NO port binding,
#      R14-safe); bootstraps bridge/.venv with python3.12 + pyproject deps
#      when missing
#   5. xcodegen generate + xcodebuild iOS Simulator build,
#      BUILD_DIR=Apps/R0llingApp/build-sim-ci           [CI: package-ios-app]
#   6. YAML validation of .github/workflows/swift-ci.yml (bridge-venv pyyaml
#      parse + structural check of the 4 job ids)       [plan: YAML validation]
#   7. pip install -e ".[dev]" smoke in bridge          [DEV-13 fix proof]
#
# Intentionally NOT mirrored locally (see docs/merge-evidence/P9-T2/README.md):
#   - portable-harnesses job: Linux-only (container swift:6.1), host is macOS
#   - package-ios-app device Release build + .ipa packaging: hosted artifacts
#   - CI's run_with_pty_watchdog.py wrapper: CI pipe-buffering mitigation only
#
# Idempotent: safe to re-run (incremental swift build, venv bootstrap only when
# missing, xcodegen regenerates in place, pip installs are no-ops when already
# satisfied). Exit 0 only when every step passes; on first failure prints the
# summary table and exits with that step's non-zero code.
# =============================================================================
set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

# DEV-1: the default CLT swift-package crashes with a dyld defect on this host
# class; the Xcode toolchain at this known path builds green.
XCODE_KNOWN_DEV_DIR="${HOME}/Downloads/Xcode.app/Contents/Developer"

STEP_NUMS=()
STEP_NAMES=()
STEP_RESULTS=()
OVERALL_EXIT=0

record_step() {
  STEP_NUMS+=("$1")
  STEP_NAMES+=("$2")
  STEP_RESULTS+=("$3")
}

print_summary() {
  local i
  echo ""
  echo "=============================================================================="
  echo " merge-check.sh — summary"
  echo "=============================================================================="
  for i in "${!STEP_NUMS[@]}"; do
    printf ' step %-4s %-58s %s\n' "${STEP_NUMS[$i]}" "${STEP_NAMES[$i]}" "${STEP_RESULTS[$i]}"
  done
  echo "=============================================================================="
  if [ "$OVERALL_EXIT" -eq 0 ]; then
    echo " RESULT: ALL STEPS PASS (exit 0)"
  else
    echo " RESULT: FAILURE at first failing step — run aborted (exit $OVERALL_EXIT)"
  fi
  echo "=============================================================================="
}

# run_step <num> <name> <command-or-function> [args...]
run_step() {
  local num="$1" name="$2"
  shift 2
  echo ""
  echo "------------------------------------------------------------------------------"
  echo "[step $num] $name"
  echo "------------------------------------------------------------------------------"
  local rc=0
  "$@" || rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "[PASS] step $num: $name (exit 0)"
    record_step "$num" "$name" "PASS (exit 0)"
  else
    echo "[FAIL] step $num: $name (exit $rc)"
    record_step "$num" "$name" "FAIL (exit $rc)"
    OVERALL_EXIT="$rc"
    print_summary
    exit "$OVERALL_EXIT"
  fi
}

# --- Step 0: toolchain preflight (DEV-1) -------------------------------------
echo "=============================================================================="
echo " merge-check.sh — P9-T2 local CI parity"
echo " repo root: $REPO_ROOT"
echo " git HEAD:  $(git rev-parse --short HEAD 2>/dev/null || echo 'not a git checkout')"
echo "=============================================================================="

if [ -z "${DEVELOPER_DIR:-}" ]; then
  if [ -d "$XCODE_KNOWN_DEV_DIR" ]; then
    export DEVELOPER_DIR="$XCODE_KNOWN_DEV_DIR"
    echo "[preflight] DEVELOPER_DIR was unset -> exported $DEVELOPER_DIR"
    echo "            (DEV-1: CLT swift-package dyld defect; Xcode toolchain required)"
  else
    echo "[preflight] WARNING: DEVELOPER_DIR unset and known Xcode path not found:"
    echo "            $XCODE_KNOWN_DEV_DIR"
    echo "            Falling back to the default toolchain (DEV-1 defect may apply)."
  fi
else
  echo "[preflight] DEVELOPER_DIR already set externally: $DEVELOPER_DIR (left untouched)"
fi

if ! command -v swift >/dev/null 2>&1; then
  echo "[preflight] FATAL: 'swift' not found on PATH — cannot continue." >&2
  exit 2
fi
echo "[preflight] $(swift --version 2>/dev/null | head -1)"

# --- Step functions for compound commands ------------------------------------

step4_bridge_pytest() {
  if [ ! -x bridge/.venv/bin/python ]; then
    local py312
    py312="$(command -v python3.12 || true)"
    if [ -z "$py312" ]; then
      echo "[bootstrap] bridge/.venv missing and python3.12 not on PATH." >&2
      echo "            pyproject.toml requires python>=3.11; CI uses 3.12." >&2
      return 3
    fi
    echo "[bootstrap] bridge/.venv missing -> creating with $py312 + installing pyproject deps"
    "$py312" -m venv bridge/.venv || return $?
    ( cd bridge && .venv/bin/python -m pip install ".[dev]" ) || return $?
  fi
  echo "\$ (cd bridge && PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -m pytest -q test_bridge.py)"
  ( cd bridge && PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -m pytest -q test_bridge.py )
}

step5_xcodebuild_simulator() {
  if ! command -v xcodegen >/dev/null 2>&1; then
    echo "[step 5] FATAL: xcodegen not on PATH — install with: brew install xcodegen" >&2
    echo "         (mirrors CI job 'package-ios-app' step 'Install XcodeGen')" >&2
    return 127
  fi
  echo "\$ (cd Apps/R0llingApp && xcodegen generate)"
  ( cd Apps/R0llingApp && xcodegen generate ) || return $?
  echo "\$ (cd Apps/R0llingApp && xcodebuild build -project R0llingApp.xcodeproj -scheme R0llingApp \\"
  echo "    -configuration Debug -destination 'generic/platform=iOS Simulator' \\"
  echo "    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' \\"
  echo "    BUILD_DIR=\${PWD}/build-sim-ci)"
  ( cd Apps/R0llingApp && xcodebuild build \
      -project R0llingApp.xcodeproj \
      -scheme R0llingApp \
      -configuration Debug \
      -destination "generic/platform=iOS Simulator" \
      CODE_SIGNING_ALLOWED=NO \
      CODE_SIGNING_REQUIRED=NO \
      CODE_SIGN_IDENTITY="" \
      BUILD_DIR="${PWD}/build-sim-ci" )
}

step6_yaml_validation() {
  # Method: pyyaml from bridge/.venv (a direct pyproject dependency; step 4
  # guarantees the venv exists). Parses the workflow and checks the job ids
  # that steps 1-5/7 mirror locally.
  bridge/.venv/bin/python - "$REPO_ROOT/.github/workflows/swift-ci.yml" <<'PYEOF'
import sys

import yaml

path = sys.argv[1]
with open(path, encoding="utf-8") as fh:
    doc = yaml.safe_load(fh)

assert isinstance(doc, dict), "top-level YAML mapping expected"
jobs = doc.get("jobs")
assert isinstance(jobs, dict) and jobs, "no 'jobs' mapping found"

expected = {"python-verify", "portable-harnesses", "build-and-test", "package-ios-app"}
missing = expected - set(jobs)
assert not missing, f"missing expected job ids: {sorted(missing)}"

print(f"YAML parse OK: {path}")
print(f"jobs parsed ({len(jobs)}): {', '.join(sorted(jobs))}")
PYEOF
}

step7_pip_editable_smoke() {
  echo "\$ (cd bridge && .venv/bin/python -m pip install -e '.[dev]')"
  ( cd bridge && .venv/bin/python -m pip install -e ".[dev]" )
}

# --- Guard interpreter: prefer python3.12 (matches CI setup-python), fall back
# to python3. Guards are stdlib-only and resolve the repo root from __file__.
PY_GUARD="$(command -v python3.12 || command -v python3 || true)"
if [ -z "$PY_GUARD" ]; then
  echo "[preflight] FATAL: no python3 interpreter found on PATH." >&2
  exit 2
fi
echo "[preflight] guard interpreter: $PY_GUARD ($("$PY_GUARD" --version 2>&1))"

# --- Steps --------------------------------------------------------------------

run_step 1 "swift build --build-tests" swift build --build-tests

run_step 2 "swift test (full suite: R0llingTests + RollingCaptureKitTests)" swift test

run_step 3.1 "guard verify_all_subsystems.py" \
  "$PY_GUARD" verification/verify_all_subsystems.py
run_step 3.2 "guard verify_theme_apple_meta_compliance.py" \
  "$PY_GUARD" verification/verify_theme_apple_meta_compliance.py
run_step 3.3 "guard verify_assistant_chat_context.py" \
  "$PY_GUARD" verification/verify_assistant_chat_context.py
run_step 3.4 "guard verify_transcript_keyword_tagging.py" \
  "$PY_GUARD" verification/verify_transcript_keyword_tagging.py
run_step 3.5 "guard verify_ui_source_contracts.py" \
  "$PY_GUARD" verification/verify_ui_source_contracts.py

run_step 4 "bridge pytest (in-process TestClient, no port binding)" step4_bridge_pytest

run_step 5 "xcodegen generate + xcodebuild iOS Simulator build" step5_xcodebuild_simulator

run_step 6 "YAML validation of .github/workflows/swift-ci.yml" step6_yaml_validation

run_step 7 "pip install -e '.[dev]' smoke (bridge, DEV-13 proof)" step7_pip_editable_smoke

print_summary
exit 0