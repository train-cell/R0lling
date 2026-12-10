# G5 Adversarial self-review — P12-T6 remediation fixes

- **Reviewer:** the P12-T6 implementer (self adversarial pass per dispatch G5 — "second agent
  that did not write the code" is infeasible under the orchestrator+1 policy; this review
  attacks my own fixes with the pentesters' threat models as the attack surface).
- **Scope:** every P12-T6 code change (bridge/server.py, CaptureSessionViewModel.swift,
  CameraManager.swift, BackupRestoreEngine.swift) + the positive controls that must not regress.
- **Method:** re-read each diff against the original findings' attack paths (P11-T2 g5-review,
  P12-T1/T2/T3/T5 reports), probe the seams for bypasses, and re-verify the positive controls.

## Findings from this review (2 REAL issues found in my own fixes — both FIXED + pinned)

### G5-1 · `_write_token_file` O_TRUNC preserves a pre-existing file's mode (FIXED)

- **Attack/bug:** the TTL rotation path writes via `os.open(..., O_WRONLY|O_CREAT|O_TRUNC, 0o600)`.
  POSIX applies the mode argument AT CREATION ONLY — rotating onto a user-created 0644 token
  file (the F-7 finding class, P11-T2) would leave the NEW secret world-readable.
- **Evidence:** inline repro confirmed — pre-fix mechanism leaves mode `0o644` after rotation
  (logged in the session; F-7 itself was repro'd by P11-T2 with the same mechanism).
- **Fix:** best-effort `os.chmod(token_path, 0o600)` after every `_write_token_file` write.
- **Pin:** `test_token_rotation_rechmods_preexisting_world_readable_file` (bridge/test_remediation.py)
  — rotates onto a 0644 file, asserts 0600. (Honest labeling: added WITH the fix during G5;
  the red evidence is the inline mechanism repro + the F-7 precedent, not a pre-fix suite run.)
- **Residual note:** the LEGACY `load_or_create_token` path (ttl=0) keeps its pre-existing
  behavior — F-7 proper is NOT in the P12-T6 dispatch scope; recorded as residual in the
  closure report (owner: bridge log-discipline/file-protection backlog).

### G5-2 · WS per-IP counter leak if `ws.prepare()` raises (FIXED)

- **Attack/bug:** the F-4 cap incremented `_ws_ip_counts[ip_key]` BEFORE the try/finally that
  decrements it. A client disconnecting mid-upgrade (prepare() raising) would leak the count;
  repeated leaks could permanently cap a legitimate IP's WS access (self-inflicted minor DoS /
  reliability bug).
- **Fix:** try/finally now starts immediately after the increment — every incremented path
  decrements exactly once (discard on a non-added ws is harmless).
- **Pin:** existing F-4 cap + rate-limit tests re-run green on the restructured handler
  (24/24 bridge pytest; low-batch live probe F-4 re-run exit 0 on final code).

## Attack-path re-verification per fix (no further issues found)

### F-P12T2-1 gate (SessionPairingGate + applyPairingURL)
- Percent-encoded hosts (`%65vil…`): parser validates the DECODED `url.host` (F-KN-2 handled
  by the pre-existing parser — unchanged). Unicode/space/underscore hosts: character policy
  rejects. IPv6 literals / decimal-IP / octal / 2-part shorthand: `isAllowedIPv4` requires
  4 dot-separated decimal octets, leading zeros rejected. `.ts.net` subdomains: allowed by
  the PRE-EXISTING handler policy (P5-T3 documented decision — the gate is exactly as strict
  as the handler; no new looseness). Credentials in authority (`u:p@pair`): parser rejects.
- Rejection path: `validatedRequest → nil → applyPairingURL returns` — NO config mutation,
  NO reconnect, NO save; the handler logs the redacted reason (single log source, no token).
- Double-consumer consistency: handler (store persistence) and session gate (live apply) now
  enforce the SAME policy — the F-P12T2-1 asymmetry is closed. Residual (documented): the
  store-level `CaptureGatewayPolicy` remains syntax-only (defense-in-depth note; direct store
  writes are not a URL-driven path).

### F-P12T3-4 token TTL/rotation
- Env token never expires (operator-managed — documented). ttl=0 → legacy behavior byte-for-byte
  (R8). v1-plain file + ttl>0 → immediate rotation (activating expiry — the security-correct
  direction; documented). Corrupt/short v2 → rotate (fail-safe). Rotation updates in-memory
  config + file atomically-enough (single event-loop thread; no await between mutate+write).
- Old-token rejection is automatic (compare against `config.token`); no separate revocation list.
- Client side UNCHANGED: `handleAuthRejection` schedules NO retry (P5-T4 contract; F-P12T3-6
  positive control preserved — verified read-only, VisionBridgeClient.swift:264-280).
- R7: no log line contains the token value (rotation log is static text; verified in probe logs).

### F-1 unlink-before-pop
- `filename` is regex-validated (64-hex `.wav`) BEFORE the temp_dir fallback join — no traversal.
- Pop+unlink section is await-free (single event-loop thread) → no GC/handler double-pop race;
  `missing_ok=True` makes double-unlink harmless. Unlink removes symlinks, never targets
  (same-user symlink demo threat unchanged — bounded by the 0700 dir, as P12-T1 documented).

### NF-2 pixel cap
- Header-dims check runs before verify/decode; `.size` failure on corrupt headers → wrapped
  ValueError → 400 (fail-closed). Multi-frame formats: first-frame dims capped; per-frame decode
  bounded by the cap + 5MB input bound. The 25-50MP warning zone now REJECTS (intended behavior
  change; 56MP path unchanged).

### F-3 correct-token bypass
- Brute-force surface UNCHANGED: wrong/missing tokens still count + block per-IP (12/60s).
  A correct token proves the secret — allowing it cannot help an attacker who lacks it.
  Constant-time compare retained (`hmac.compare_digest`). `_presents_valid_token` is NON-recording
  (used by /health) so unauth polling cannot poison the limiter (verified: launch-script health
  polls never tripped it).

### F-4 caps
- Cap check+increment atomic (no await between); decrement in finally (G5-2 fix). Rate-limit
  window per connection, monotonic clock; close(1008) is standard policy-violation semantics.
  Legitimate client shape (iOS: a few msgs/min; status page: no WS) far below 120/60s — existing
  wire-contract tests (≤6 msgs/conn) unaffected (24/24 green).

### F-6 access-log filter
- `record.args = ()` → `getMessage()` skips %-formatting (empty args falsy) → %-safe even when
  the redacted line contains `%XX` residue. Global sub covers repeated `token=` params.
  Body/path tokens: access log records the request line only; no route carries a token in its
  path. Filter installed at module import (both `main()` and TestClient paths).

### F-11 origin port pinning
- Malformed ports fail closed (ValueError → False). No-port origins imply 80/443 ≠ serving port
  → rejected (browsers always emit non-default ports for same-origin). Same-host branch
  (origin_host == request Host) unchanged — Tailscale serve flow intact (test #3 green).
- `expected_port` = the actually-bound `config.port` (NOT the attacker-influenceable Host
  header) — a spoofed Host cannot move the pin.

### F-P12T5-1 manifest v2
- HMAC covers the EXACT manifest.json bytes (export hashes the written file; restore reads the
  same file) — no re-encoding drift. Sidecar bounded (64 KiB) + PathAsfaleia-resolved.
- Key loss/corruption → fail closed (tested). v1 → warn + size-only (compat, tested).
- Per-file hash: streaming 64 KiB chunks (constant memory on a memory-constrained host);
  mismatch/missing record → fail closed (tested T1). Export hashes the VERIFIED bundle copy.
- Timing: HMAC/sha256 comparisons use `==` (not constant-time) — ACCEPTABLE here: local-artifact
  verification with no remote oracle (an attacker cannot probe timing of a file they already
  control the bytes of); noted for the record.
- Keychain: create-once stable key (old v2 bundles stay verifiable on-device); ThisDeviceOnly
  accessibility consistent with the capture-token/AI-secret precedent; migration lockout
  documented (PRIVACY-SECURITY L7 + closure report).

### F-P12T2-2 print fixes
- os_log `.private` for user content (sent text; QR/barcode value) — redacted in Console by
  default; code type stays `.public` (non-sensitive). No print() of user content remains in the
  owned files (source-contract tests pin it).

## Positive controls — regression check (PRESERVE mandate)

| Control | Status | Evidence |
|---|---|---|
| No offline cache (F-P12T3-5) | **PRESERVED** — zero file-write sinks added to Transport/Session; my Session changes are the gate + a log line only | diff review; full suite green |
| No retry storm on bad token (F-P12T3-6) | **PRESERVED** — VisionBridgeClient untouched; bridge 401-per-attempt behavior unchanged (F-3 bypass only affects CORRECT-token requests) | code review; low-batch F-3a (401×12) live probe |
| Existing wire contract | **PRESERVED** — 24/24 bridge pytest (10 old, with the documented /health contract change) + 908/908 Swift suite | g3 logs |
| Handler pairing path | **UNCHANGED** — G4.2a-d re-run identical to P12-T2 originals | g4-retest-pairing-gate.log |

## Verdict

Two self-found issues (G5-1 token-file mode, G5-2 counter leak) — both fixed + pinned before
closure. No bypass found in any fix against the original attack paths. Positive controls intact.
G5: **pass** (with the two in-task corrections documented above).
