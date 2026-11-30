#!/usr/bin/env bash
# =============================================================================
# docs/merge-evidence/P10-T1/run-g4.sh — P10-T1 G4 independent check
# Fresh-clone re-run of scripts/merge-check.sh at current HEAD, proving the
# gate is reproducible from a clean checkout (independent of the in-tree run).
# Pattern: P9-T2 G4 (clone into the approved OpenCode temp dir).
# `git clone` from a local path is read-only w.r.t. the source repository (R1).
# =============================================================================
set -u
REPO="~/antigarvity/R0lling"
EVID_DIR="$REPO/docs/merge-evidence/P10-T1"
TMP_BASE="/private/var/folders/wh/r6p39p_14955ntkrfjt6ks8w0000gn/T/opencode"
CLONE="$TMP_BASE/p10t1-g4-clone"
LOG="$EVID_DIR/g4-independent.log"

HEAD_SHA="$(git -C "$REPO" rev-parse HEAD)"
BRANCH="$(git -C "$REPO" branch --show-current)"

rm -rf "$CLONE"
{
  echo "=== P10-T1 G4 · FRESH-CLONE RE-RUN of scripts/merge-check.sh $(date -u +%FT%TZ) ==="
  echo "source repo: $REPO"
  echo "clone HEAD expected: $HEAD_SHA (branch $BRANCH)"
  echo "clone dir: $CLONE"
} > "$LOG"

git clone --quiet --branch "$BRANCH" "$REPO" "$CLONE" || {
  echo "G4_CLONE_EXIT=$?" | tee -a "$LOG"; exit 1;
}

{
  echo "clone HEAD actual: $(git -C "$CLONE" rev-parse HEAD)"
  echo "clone status (tracked): $(git -C "$CLONE" status --porcelain | grep -cv '^??' || true) dirty tracked files"
  echo ""
} >> "$LOG"

# Run the integrated runner inside the clean clone (no .build cache, no venv —
# merge-check.sh bootstraps bridge/.venv itself). DEVELOPER_DIR unset on purpose:
# merge-check.sh step 0 exports it per DEV-1 (proves the preflight works).
( cd "$CLONE" && unset DEVELOPER_DIR; bash scripts/merge-check.sh ) >> "$LOG" 2>&1
G4_EXIT=$?

{
  echo ""
  echo "G4_MERGE_CHECK_EXIT=$G4_EXIT"
} >> "$LOG"

echo "G4_MERGE_CHECK_EXIT=$G4_EXIT"
tail -12 "$LOG"
exit "$G4_EXIT"