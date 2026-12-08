# MERGE LEAK GATE (G7) — P13-T4 · Pre-push leak gate

- **Status:** DONE (gate verdict below) · Date: 2026-12-10
- **Branch:** `merge/vision-bridge` @ `88ae968` (pre-redaction HEAD; redaction = uncommitted working-tree edits, R1)
- **Agent:** sub-agent LEAK-GATE AUDITOR (orchestrator + 1 agent policy)
- **Skills (R2):** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_scan, security_reviewer, repo_scan
- **Owned paths:** this doc + `docs/merge-evidence/P13-T4/**` + authorized redaction batch (`docs/**`, `docs/merge-evidence/**`)
- **R7:** all values masked in this doc; file:line pointers + repro commands preserved.

## 1. Methodology

- **Primary battery:** P11-T5 `scan_patterns.txt` SET-A/B reused (sk-keys, private-key headers, provider tokens, JWT, conn-strings-with-creds, password assigns, bearer, token literals, generic secrets) with two known macOS git-grep gaps closed (no `\b` in ERE → literal cross-checks; line-based grep → whole-blob/strings checks for binaries).
- **Scope:** working tree (tracked text files) + FULL history (`git rev-list --all` = **138 revs**) + committed binaries via `strings`.
- **Independent re-scan (G4, different pattern set):** octet-bounded IPv4 validator, any-username home-path regex, 3-stage Shannon-entropy refinement (≥4.0 bits/char, len ≥24). See `docs/merge-evidence/P13-T4/g4-independent.log`.
- **Baseline:** P11-T5 full-history scan @ `f843f9e` (119 revs, 1,593 objects): zero real secrets. This gate re-verifies tree + the 19 newer revs (`f843f9e..HEAD`) + full-history real-credential patterns.

## 2. Secret scan results — ZERO real credentials (tree + history)

| Pattern class | Tree | History (138 revs) | Triage |
|---|---|---|---|
| sk- keys / private-key headers / provider tokens (ghp_, github_pat_, sk-ant-, xox, AKIA, AIza) / JWT / conn-strings w/ creds | 0 | **0** | — |
| password= assigns | 0 (2 doc mentions describing the P11-T5 FP class) | clean @P11-T5 | code-syntax FP, non-credential |
| Bearer tokens | hits in tests/probes/evidence | dummies | `P5T3-DUMMY-…`, `DUMMY_TEST_TOKEN_NOT_A_SECRET`, `rotated-token-not-real`, `token-A/B-not-real`, `definitely-wrong[-token]`, `pXXtX-dummy-token-not-real` — all self-named dummies |
| Token literals api_key/token/secret= | 8 hits | dummies | `p8t4-dummy-key-not-real`, `p11t3/p11t4g4/p11t4/p8t2/p12t4-dummy-token-not-real` |
| Generic secret assigns | test fixtures + log echoes | dummies/fixtures | Shamir/Transport tests, `DUMMY-P12T2/T6-NOT-A-REAL-TOKEN`, Greek PII-redaction fixtures |
| High-entropy ≥24 chars (G4 entropy battery) | 275 distinct residuals after FP refinement | — | paths/identifiers/test-method names/compiler flags/wheel fragments/screenshot filenames + 1 intentional canary (§5 F-P13T4-06); **no credential** |
| Delta battery `f843f9e..HEAD` (19 commits) | — | dummies only | same classes as above; no new credential class introduced |

No `.env`, token/key/hermes/cohere credential files tracked (`git ls-files` grep → no match; `bridge/.env` absent on disk).

## 3. Personal-data scan (R17 scope) — findings + dispositions

| Class | Tree finding (masked) | Disposition |
|---|---|---|
| Host LAN IPs — real-host class (3 distinct values: current lease, earlier same-day lease, unverified `.50`-class; masked forms in P11-T5 §2a) | 22 occurrences in docs (bridge startup banners ×17 files + redaction notes P2-T1/P4-T4); history 388/96/1400 occurrences | **REDACTED in tree** → `[REDACTED-LAN-IP]` (banners + notes). `.50` in 2 doc examples → `192.0.2.50` (TEST-NET-1, P11-T5 rec #3). `.50` in probes/tests KEPT (synthetic RFC1918 boundary fixtures, amendment exclusion). **History: rewrite REQUIRED (§6)** |
| Synthetic fixture IPs (10.0.0.x, 192.168.1.5/.99/.100, 172.16-31.x, 10.0.99.9, 192.168.001.001, Tailscale CGNAT 100.64/10, link-local 169.254, doc examples) | present | KEEP — P11-T5 §2b ruled non-personal; amendment exclusion |
| Hostnames | no personal `.local` names (scan clean, matches P11-T5 §2d); `macbook.ts.net` in test fixtures | KEEP — generic Tailscale MagicDNS device-model name, not a personal identifier (F-P13T4-05) |
| Emails | none real — `example.com`/`evil.com`/`USER@EXAMPLE.COM` test fixtures only | KEEP — fixtures |
| Usernames / home paths `/Users/<username>` | docs: 179 files / 13,418 occurrences → **REDACTED to `~/`**; out-of-scope residuals: 7 occurrences (Sources ×2 oracle-provenance comments, scripts ×3 constants, Tests ×1 comment) + compiled-binary embeds | docs redacted; residuals → history rewrite / future scrub (F-P13T4-03) |
| Tokens (vision-bridge / Hermes keys) | zero real (see §2); bridge runtime tokens live outside repo (env/rotation per P12-T3) | clean |
| Vault / journal contents | only synthetic CANARY fixtures (`CANARY_*_P12T4_*`, PII-probe strings); no real vault/journal data tracked | KEEP — fixtures |
| Logs | bridge startup-banner LAN IPs + build-log user paths were the exposure vector | redacted in tree; history rewrite §6 |
| Screenshots (74 tracked PNGs) | app icons + simulator UI evidence; journal screenshot visually verified = synthetic probe content ("G4 probe capture" entry), no personal data | KEEP — synthetic UI evidence |

## 4. Redaction log (DEV-15 candidate — orchestrator-authorized narrow amendment)

Amendment: mechanical masked redaction of REAL host LAN IPs + `/Users/<name>` absolute paths in
`docs/merge-evidence/**` and `docs/**` only; synthetic fixtures, source/tests code and Info.plist
placeholders explicitly excluded. Recorded here as **DEV-15 candidate** for the deviations ledger.

- **Files changed:** 192 (full list: `docs/merge-evidence/P13-T4/redaction-filelist.txt`; every path under `docs/**` — zero non-docs edits).
- **Replacements:** 13,418 × `/Users/<username>` → `~/` · 22 × real-host LAN IP → `[REDACTED-LAN-IP]` · 2 × doc-example `.50`-class → `192.0.2.50` (TEST-NET-1). **Total 13,442.**
- **Not redacted (by design):** synthetic boundary fixtures; `.50` in probes/tests (boundary usage); source/tests code; Info.plist placeholders.
- **Not redactable:** `docs/merge-evidence/P11-T4/p11t4_g4_payload_probe` (Mach-O; embedded compile-time paths) → F-P13T4-01.
- **Post-redaction proof:** suite 908/908 + guards 5/5 green; docs-only change surface (`g3-regression.log`).

## 5. Findings register

| ID | Sev | Finding | Disposition / action |
|---|---|---|---|
| F-P13T4-01 | Medium (pre-push blocker) | Committed Mach-O arm64 probe binary `docs/merge-evidence/P11-T4/p11t4_g4_payload_probe` embeds `/Users/<username>` source paths (3 strings lines) + a truncated `192.168.` fragment; cannot be mechanically redacted without corrupting it | Orchestrator: `git rm` the binary + add `.gitignore` pattern for compiled probe artifacts; history rewrite (§6) scrubs its blob. Source `.swift` remains as evidence |
| F-P13T4-02 | Low (hygiene) | `.gitignore` gaps: `.iso-*`, `.build-p*`, `build-sim-*` dirs untracked-but-unignored (accidental-commit risk); committed venv shim `docs/merge-evidence/P12-T1/ttl-instance/.venv/bin/python` not covered by `bridge/.venv/` | Orchestrator: extend root `.gitignore` (`.venv/`, `.iso-*`, `.build-p*`, `build-sim-*`, compiled-probe pattern). Root file outside P13-T4 owned paths |
| F-P13T4-03 | Low (residual) | 7 out-of-scope `/Users/<username>` occurrences (Sources ×2, scripts ×3, Tests ×1) + binary embeds | Address by history rewrite (§6) and/or future placeholder pass; not secrets (provenance comments / defaults) |
| F-P13T4-04 | Info | `.50`-class IP retained in probes/tests/logs as RFC1918 allowlist boundary fixture | KEEP per amendment exclusion; if user rules it personal, blanket history rewrite (§6) covers tests+docs consistently |
| F-P13T4-05 | Info | `macbook.ts.net` Tailscale MagicDNS name in test fixtures | KEEP — generic device-model name, not personal |
| F-P13T4-06 | Info | Entropy canary `cnVuIH…[len=48]` ×10 in P12-T4 PII/wire-probe fixtures | KEEP — intentional prompt-injection/PII canary test data |

## 6. History scan + MANDATORY pre-push rewrite plan

History facts (138 revs): real-credential patterns = **0 hits**; LAN-IP history = 24 distinct values
(21 synthetic + the 3 real-host-class); user-path history = **440,314 occurrences**. Working-tree
redaction does NOT rewrite history — pre-redaction blobs remain in every prior revision.

**Push is FORBIDDEN until the rewrite below is executed AND explicitly authorized (R17/R1, PD-1).**
The rewrite REWRITES ALL COMMIT HASHES → requires a full re-verification pass (suite + guards +
parity + this gate's scans) and user authorization; it is NOT performed inside this goal (R1).

```bash
# 0. Prereqs: explicit user authorization; coordinate with DEV-2 (origin/main divergence —
#    rewrite touches shared ancestry). Work on a MIRROR clone, never the live repo.
python3 -m pip install git-filter-repo
git clone --mirror . /tmp/rolling-rewrite && cd /tmp/rolling-rewrite

# 1. Expressions file (literal replacements). The three real-host-class LAN IP literals are
#    masked in this doc per R7 — recover them from P11-T5 secrets-scan-summary.md §2a
#    file:line pointers (or `git grep` the pre-rewrite history) at execution time.
cat > /tmp/replace.expressions <<'EOF'
<REAL-LAN-IP-CURRENT>==>[REDACTED-LAN-IP]
<REAL-LAN-IP-EARLIER>==>[REDACTED-LAN-IP]
<REAL-LAN-IP-UNVERIFIED>==>192.0.2.50
/Users/<username>==~
EOF

# 2. Rewrite all refs (ALL commit hashes change)
git filter-repo --replace-text /tmp/replace.expressions --force

# 3. Pre-push hygiene (before or after, in a follow-up commit): remove F-P13T4-01 binary from
#    tracking + extend .gitignore (F-P13T4-02)

# 4. Re-verify on the rewritten tree: swift test 908/908 + guards 5/5 + bridge pytest 24/24
#    + re-run this gate's tree+history scans (expect zero real-host IPs / in-scope user paths)

# 5. ONLY THEN: explicit user authorization for the specific push; configure remote; push branch.
# BFG alternative: bfg --replace-text /tmp/replace.expressions --no-blob-protection OFF on a mirror.
```

## 7. .gitignore + binary-assets check

- **Covered today:** `bridge/.venv/`, `__pycache__/`, `bridge/*.log`, `.env*`, `*.pem/key/cer/p12/mobileprovision`, `*.ipa`, `*.zip`, `build_artifacts/`, `DerivedData/`, `.build/`.
- **Gaps:** F-P13T4-02 (untracked build/iso dirs unignored; committed venv shim path uncovered).
- **Release binaries:** xcarchive (45M) + unsigned IPA (7.9M) confirmed **OUTSIDE repo** — P13-T2 artifacts in `/private/var/folders/…/T/opencode/p13t2-artifacts/`; `git ls-files` contains no `.xcarchive`/`.ipa`/`.zip` (grep exit 1, no match).
- **Tracked binaries:** 1 Mach-O probe (F-P13T4-01) + 74 PNGs (app icons + simulator UI evidence, synthetic content verified). No binary secrets.

## 8. User-approval requirement (R17 / R1 / PD-1)

**NO PUSH has been performed or is authorized by this gate.** Any future push of
`merge/vision-bridge` (or publication) requires, in order: (1) redaction committed + re-verified
(suite/guards/scans green), (2) §6 history rewrite executed with explicit user authorization
(all hashes rewritten → full re-verification pass), (3) **explicit user authorization for the
specific push**. Until all three: push FORBIDDEN.

## 9. Gates + sign-off

| Gate | Verdict | Evidence |
|---|---|---|
| G1 Contract | pass | `docs/merge-evidence/P13-T4/README.md` |
| G2 TDD | n/a | scan/redaction documentation task; no behavior change |
| G3 Regression | pass (docs-only exception dispositioned F-P13T4-01) | `g3-regression.log` — 908/908 + guards 5/5 |
| G4 Independent | pass | `g4-independent.log` — different pattern set, same verdict |
| G5 Adversarial | n/a | this task IS the leak review; P11/P12 red-team covered attacks |
| G7 Leak | **CONDITIONAL PASS** — local/private repo clean; push FORBIDDEN until §8 conditions met | this doc |

**Sign-off:**
- Leak-gate auditor (sub-agent): complete 2026-12-10 — scans executed, redaction batch applied (working tree only), verdict documented. NO commits/push (R1).
- Orchestrator commit of redaction batch + ledger update: PENDING.
- User authorization for history rewrite + specific push: **NOT GIVEN — required before any push.**