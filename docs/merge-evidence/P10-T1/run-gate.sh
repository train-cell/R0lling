#!/usr/bin/env bash
# =============================================================================
# docs/merge-evidence/P10-T1/run-gate.sh — P10-T1 Phase A runner
# Runs the plan §8 P10-T1 commands in order, tees each output to its own log
# in this folder, records exit codes in results.tsv. Continues past failures
# (records them); the gate requires ALL exit 0. Read-only w.r.t. tracked
# sources except the contract-mandated `xcodegen generate` (untracked project)
# and untracked build outputs.
# =============================================================================
set -u
EVID_DIR="~/antigarvity/R0lling/docs/merge-evidence/P10-T1"
REPO="~/antigarvity/R0lling"
cd "$REPO"

# DEV-1: Xcode toolchain (CLT swift-package has a dyld defect on this host).
export DEVELOPER_DIR="~/Downloads/Xcode.app/Contents/Developer"

RESULTS="$EVID_DIR/results.tsv"
: > "$RESULTS"

run_cmd() {
  local label="$1"; shift
  local log="$EVID_DIR/$label.log"
  echo ""
  echo "=== [$label] START $(date -u +%FT%TZ) ==="
  local rc=0
  bash -c "$*" > >(tee "$log") 2>&1 || rc=$?
  printf '%s\t%s\n' "$label" "$rc" >> "$RESULTS"
  echo "=== [$label] EXIT=$rc $(date -u +%FT%TZ) ==="
}

# --- environment block (feeds docs/MERGE_VERIFICATION.md) --------------------
{
  echo "date_utc: $(date -u +%FT%TZ)"
  echo "host_platform: $(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion)) $(uname -m)"
  echo "DEVELOPER_DIR: $DEVELOPER_DIR"
  echo "swift: $(swift --version 2>&1 | head -1)"
  echo "xcodebuild: $(xcodebuild -version 2>&1 | tr '\n' ' ')"
  echo "python3.12: $(/opt/homebrew/bin/python3.12 --version 2>&1)"
  echo "xcodegen: $(xcodegen --version 2>&1 | head -1)"
  echo "git_head: $(git rev-parse HEAD)"
} > "$EVID_DIR/env-info.txt" 2>&1
cat "$EVID_DIR/env-info.txt"

# --- plan §8 P10-T1 commands (exact, with documented adaptations) ------------
run_cmd "01-swift-build-test" \
  'swift build --build-tests && swift test'

run_cmd "02-verify-all-subsystems" \
  '/opt/homebrew/bin/python3.12 verification/verify_all_subsystems.py'

run_cmd "03-verify-theme-apple-meta-compliance" \
  '/opt/homebrew/bin/python3.12 verification/verify_theme_apple_meta_compliance.py'

run_cmd "04-verify-assistant-chat-context" \
  '/opt/homebrew/bin/python3.12 verification/verify_assistant_chat_context.py'

run_cmd "05-verify-transcript-keyword-tagging" \
  '/opt/homebrew/bin/python3.12 verification/verify_transcript_keyword_tagging.py'

run_cmd "06-verify-ui-source-contracts" \
  '/opt/homebrew/bin/python3.12 verification/verify_ui_source_contracts.py'

run_cmd "07-bridge-pytest" \
  'cd bridge && PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -m pytest -q test_bridge.py'

run_cmd "08-xcodegen-generate" \
  'cd Apps/R0llingApp && xcodegen generate'

run_cmd "09-xcodebuild-simulator" \
  'cd Apps/R0llingApp && xcodebuild build -project R0llingApp.xcodeproj -scheme R0llingApp -configuration Debug -destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" BUILD_DIR="${PWD}/build-sim"'

echo ""
echo "=================== PHASE A RESULTS ==================="
cat "$RESULTS"
echo "======================================================="