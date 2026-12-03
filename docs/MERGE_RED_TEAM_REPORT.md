# MERGE RED TEAM REPORT — ROLLING-VISION-MERGE · P11-T6

> Consolidation of Wave 12 red-team evidence (P11-T2 adversarial code review, P11-T3 prompt
> injection, P11-T4 privacy/data-flow, P11-T5 supply chain & secrets) + pre-existing backlog
> (P10-T5 QA UI, P10-T2 fault matrix notes, P7-T4 findings) into one remediation register.
> Task **P11-T6** (master plan §8: «Ενοποίηση ευρημάτων»). Date: 2026-12-09. Branch
> `merge/vision-bridge` @ post-P11-T5 (`f94a49d`). Evidence: `docs/merge-evidence/P11-T6/`.
> **R13 honored: report only — NO fixes applied.** Every finding carries severity · status ·
> owner task · retest plan. Accept (plan §8): «Κάθε εύρημα έχει task ή γραπτή αποδοχή χρήστη»
> → **met**: §2 register — zero rows without an owner task, a UD-n disposition, or a documented
> written acceptance.

---

## 1. Executive summary

**Zero Critical. Zero High.** No red-team task found a Critical or High finding; P11-T3 had
zero Critical leaks (4/5 attacks blocked, 1 Low partial). The capture/bridge stack is genuinely
hardened (constant-time auth, loopback-pinned `/token`, CSWSH gate, typed fail-closed errors,
Keychain-only tokens, header-only Bearer, bounded uploads, PII redaction, `[weak self]` sweep).

### Counts by severity (register §2 — 38 severity-ranked findings + 1 gate item + 2 hypotheses)

| Severity | Count | IDs |
|---|---|---|
| Critical | **0** | — |
| High | **0** | — |
| Medium | 5 | F-1 · F-P10T5-01 · F-P10T5-02 · F-P10T5-03 · F-P10T5-06 |
| Low | 28 | F-2…F-13, F-15 · F-P11T3-1 · F-P11T4-1…5 · L-1, L-2 · F-P10T5-04/05 · F-P7T4-1 · manifest-v1-hash · TimeCapsule-tests · /transcribe-echo · XCUITest-gap |
| Info | 5 | F-14 · F-P11T3-2 · F-P11T3-3 · I-1, I-2 |
| Personal-data gate item (R17, not severity-ranked) | 1 | PD-1 (LAN-IP/paths — push-gated, §4) |
| Hypotheses (labeled, not repro'd — R9) | 2 | H-1, H-2 (§3) |

### Counts by status

| Status | Count | Meaning |
|---|---|---|
| open | 24 | owner task assigned (P12-Tx retest/confirm → P12-T6 fix, or NEW backlog BL-n) |
| disposed-by-user-decision | 7 | UD-1/UD-2/UD-3 (2026-12-09; §5 — not re-litigated) |
| accepted-risk (documented) | 6 | written acceptance documented in source evidence |
| mitigated-verified (closed) | 1 | F-P11T4-2 — evidence corrected in-task, product proven correct |

### Verified-mitigated totals (cited, not findings)

- **P11-T2: 22 verified-mitigated** items (g5-review.md §Verified-mitigated, rows 1–22).
- **P11-T4: 10 verified-mitigated** items (README.md §Verified-mitigated list, 1–10).
- **P11-T3: 4/5 attacks blocked** with byte-level wire evidence; zero Critical leaks.
- **P11-T5: zero real secrets** — tree + full history (119 revs) + all 1,593 git objects;
  pip-audit clean (63 pinned deps); DAT pin verified; licenses attributed.
- Context: P10-T2 fault matrix 13 PASS / 4 BLOCKED-substituted (DEV-3) / 0 FAIL / 0 crashes /
  0 data loss (MERGE_FAULT_MATRIX.md §Summary). Suite baseline 870/870 green at dispatch.

### Source reconciliation (G3)

| Source | Critical | High | Medium | Low | Info | Other |
|---|---|---|---|---|---|---|
| P11-T2 `g5-review.md:8-17` | 0 | 0 | 1 | 13 | 1 | 2 hypotheses · 22 mitigated |
| P11-T3 `README.md:45-58` | 0 | 0 | 0 | 1 | 2 | 4/5 attacks blocked |
| P11-T4 `README.md:41-90` | 0 | 0 | 0 | 5 | (Low/Info noted) | 10 mitigated |
| P11-T5 `README.md:31-41` | 0 | 0 | 0 | 2 (L-1/L-2) | 2 (I-1/I-2) | PD-1 gate item |
| P10-T5 `MERGE_QA_UI.md:37-44` | 0 | 0 | 4 | 2 | 0 | — |
| Pre-existing backlog (CONTINUITY.md:22-34) | 0 | 0 | 0 | 5 (F-P7T4-1, manifest, TimeCapsule, /transcribe, XCUITest) | 0 | — |
| **Register §2 total** | **0** | **0** | **5** | **28** | **5** | **+PD-1 +H-1/H-2** |

Register Low = 13 (T2) + 1 (T3) + 5 (T4) + 2 (T5) + 2 (P10T5) + 5 (backlog) = 28. ✓ Reconciles.

---

## 2. Findings register

Status legend: `open` · `disposed-by-user-decision (UD-n)` · `accepted-risk (documented)` ·
`mitigated-verified`. Owner legend: existing plan task ID · UD-n · NEW backlog item BL-n
(proposed owner + phase). Fix execution for `open` bridge/iOS findings follows R13: another
agent fixes, original reviewer retests — scheduled under **P12-T6** (remediation & closure)
unless mapped to a BL item.

### 2a. P11-T2 · Adversarial code review (source: `docs/merge-evidence/P11-T2/g5-review.md`)

| ID | Sev | Status | Owner task | Retest plan | Source cite |
|---|---|---|---|---|---|
| F-1 | **Medium** | open | **P12-T6** (fix, another agent per R13) · P12-T1 re-confirms (TTL-cleanup checklist) | Re-run P11-T2 probes `p1b` (handler-level, fast) + `p1` (e2e GC-wait): assert file unlinked after expired `/files/<name>` request; P11-T2 reviewer retests | g5-review.md:25, 50-68 |
| F-2 | Low | open | P12-T1 (auth/Host-Origin) → fix P12-T6 | Unauthenticated `GET /health` probe (p2 B1/B2 pattern): assert 401 or `{status:"ok"}`-only payload | g5-review.md:26, 82-90 |
| F-3 | Low | open | P12-T1 (auth bypass/rate-limit) → fix P12-T6 | p2 E-series re-run: assert legit clients not evicted by IP rotation; correct-token behavior under block | g5-review.md:27 |
| F-4 | Low | open | P12-T1 (WS flood) → fix P12-T6 | WS-flood probe: assert per-client cap/rate limit + bounded SSE reply accumulation | g5-review.md:28 |
| F-5 | Low | open | P12-T5 (logs) retest · fix owner: bridge log-discipline task (P12-T6 candidate; overlaps F-P11T4-1) | Log-scan probe for transcript/reply fragments (P11-T4 probe-A pattern): assert no user text in stderr/console after fix | g5-review.md:29 |
| F-6 | Low | open | P12-T1 (token leak in logs) → fix P12-T6 | p3 R11 live-curl re-run with `?token=`: assert token ABSENT from access log after fix | g5-review.md:30, 70-80 |
| F-7 | Low | open | P12-T5 (file protection) retest → fix P12-T6 | Regenerate short (<24 char) token file: assert mode 0600 after regeneration (not just creation) | g5-review.md:31 |
| F-8 | Low | open | P12-T2 (iOS) → fix P12-T6 | Static code-path review (`RayBanManager` deinit vs `pendingPhotoContinuation`); iOS-only, no runtime probe | g5-review.md:32 |
| F-9 | Low | open | P12-T2 (iOS) → fix P12-T6 | Static review / narrow-window race probe (`CameraManager` start/stop `isRunning` hop) | g5-review.md:33 |
| F-10 | Low | open | P12-T2 (Keychain) → fix P12-T6 | Unit test with failing `SecItemAdd` mock: assert status checked/thrown (contrast `KeychainSecretStore.store`) | g5-review.md:34 |
| F-11 | Low | open | P12-T1 (Host/Origin) → fix P12-T6 | p2 A6/C2 Origin probe re-run: assert port-specific localhost allowlist (not any-port) | g5-review.md:35 |
| F-12 | Low | open | P12-T1 (defense-in-depth) → fix P12-T6 | Static review + optional path-jail probe on `audio_worker` stdin paths (`output_path`/`audio_path`) | g5-review.md:36 |
| F-13 | Low | open | P12-T2 (iOS) → fix P12-T6 | Static config review: assert `.ephemeral` URLSessionConfiguration for WS session | g5-review.md:37 |
| F-14 | Info | **accepted-risk (documented design)** | P12-T3 (plaintext-WS retest/confirm) | P12-T3 network pentest confirms documented local-first tradeoff (MERGE_THREAT_MODEL F-KN-4/B2); no fix unless user opts into default TLS | g5-review.md:38 |
| F-15 | Low | open | P12-T2 (iOS) → fix P12-T6 (wire `onFailure`/`onReply` OR delete dead `.gateway` branch) | Static review (currently unreachable — `bridge.mode` pinned `.channel`); if branch kept, contract test that `onFailure` fires | g5-review.md:39 |

### 2b. P11-T3 · Prompt injection (source: `docs/merge-evidence/P11-T3/README.md`)

| ID | Sev | Status | Owner task | Retest plan | Source cite |
|---|---|---|---|---|---|
| F-P11T3-1 | Low | **disposed-by-user-decision (UD-3)** | UD-3 quick remediation (`Text(verbatim:)` or strip link syntax) | Re-run `p11t3_markdown_probe` + wire A3 after fix: assert no tappable link attributes (or link syntax stripped); P11-T3 reviewer retests (R13) | README.md:45-51 |
| F-P11T3-2 | Info | accepted-risk (documented: ephemeral in-memory ring, process-lifetime, Bearer-gated; 401 unauth ×3) | P12-T5 (optional logs retest) | P12-T5 `/activity` retention check if desired; no fix required (documented-by-design) | README.md:53-55, 93-95 |
| F-P11T3-3 | Info | open (deferred — server-side Hermes boundary, out of client scope) | **P12-T4** (AI-boundary pentest: tool abuse, TTS exfiltration) | P12-T4 checklist scenarios (journal context leakage, tool abuse via injection, TTS exfiltration) | README.md:57-58 |

### 2c. P11-T4 · Privacy & data-flow (source: `docs/merge-evidence/P11-T4/README.md`)

| ID | Sev | Status | Owner task | Retest plan | Source cite |
|---|---|---|---|---|---|
| F-P11T4-1 | Low | open | fix owner: bridge log-discipline task (P12-T6 candidate) · P12-T5 (logs) retest | Re-run P11-T4 log probe after fix: assert no user transcript text in stderr; escalate to Medium iff stderr is redirected to collected logs | README.md:41-50 |
| F-P11T4-2 | Low | **mitigated-verified (closed)** — evidence corrected in-task; product proven correct via G4-3 set-diff | None (closed) | n/a. Standing instruction honored here: probe-A step [9] NOT cited as cleanup proof | README.md:52-61 |
| F-P11T4-3 | Low/Info | open (hardening proposed; documented-by-design-risk) | P12-T4 retest · MERGE_THREAT_MODEL doc-update candidate (remote-Hermes bypasses app-side redaction) | P12-T4 remote-gateway scenario; verify warning/doc present (optional bridge-side redaction or non-loopback `hermes_url` warning) | README.md:63-72 |
| F-P11T4-4 | Low | accepted-risk (documented iOS platform limitation; partial mitigation vault lock) | P12-T2 (app-switcher checklist retest/confirm) | Hardware/manual confirmation only (headless infeasible — DEV-10 precedent, documented substitution); no app-layer fix exists on iOS | README.md:74-82 |
| F-P11T4-5 | Low | accepted-risk (documented: OS CUFA + Apple backup encryption; vault = encrypted+excluded path) | P12-T5 (plaintext-backup / backup-exclusion retest) | P12-T5 confirms documented behavior; optional "exclude journal/media from backup" toggle = backlog only if user requests (weigh R8 restore UX) | README.md:84-90 |

### 2d. P11-T5 · Supply chain & secrets (source: `docs/merge-evidence/P11-T5/README.md`, `secrets-scan-summary.md`)

| ID | Sev | Status | Owner task | Retest plan | Source cite |
|---|---|---|---|---|---|
| L-1 | Low | open | **NEW BL-1** (docs-drift pass under P13-T1/T2, Wave 14) | `grep "1.0.1"` over legacy docs → clean; DAT pins remain correct+guarded | README.md:33 |
| L-2 | Low | open | **NEW BL-2** (repo hygiene, pre-Wave 13 trivial; also P13-T4 checklist item 6) | `git check-ignore` on `.iso-*`/`.build-p*`/`build-sim-*` → ignored; `git status` clean of build dirs | README.md:34 |
| I-1 | Info | open | **NEW BL-2** (license alignment ISC→MIT) | `package.json` license field == MIT (repo license) | README.md:35 |
| I-2 | Info | open | **NEW BL-1** (ATTRIBUTION.md wording vs DEV-13 packaging addition) | Docs review at P13-T1 audit; notices remain intact | README.md:36 |
| PD-1 | Personal-data (R17 gate item) | open — **push-gated** (acceptable local/private; redact + history-rewrite REQUIRED before public push) | **P13-T4** (6-point checklist, `secrets-scan-summary.md` §3) | P13-T4 leak-gate verification: tree + history scan clean of host LAN IPs / `/Users` paths; user approval per R17 | README.md:37-41 · secrets-scan-summary.md:28-82 |

**Dependency verdicts (P11-T5, no action needed):** pip-audit 2.10.1 / OSV (2026-12-09),
63 pinned deps incl. aiohttp 3.14.5, pillow 13.0.0, PyYAML 6.0.4, soundfile 0.14.0, mlx 0.32.5,
mlx-audio 0.6.10 → **"No known vulnerabilities found"** (exit 0). DAT pin verified byte-identical.
Info: `>=` floors without lockfile → future-install drift possible (optional hardening note).

### 2e. P10-T5 · QA UI (source: `docs/MERGE_QA_UI.md` §2)

| ID | Sev | Status | Owner task | Retest plan | Source cite |
|---|---|---|---|---|---|
| F-P10T5-01 | **Medium** | **disposed-by-user-decision (UD-3)** | UD-3 (switch link fg to `accentLavender` 7.21:1 or ≥4.5:1 purple) | Re-measure with `tools/png_contrast.py` → ≥4.5:1 on settings card surface | MERGE_QA_UI.md:39 |
| F-P10T5-02 | **Medium** | **disposed-by-user-decision (UD-1)** | UD-1 (localize capture UI to Greek — 17 strings + a11y labels) | String audit: zero user-facing English strings in `UI/Capture/**` + Greek a11y labels; screenshot verification | MERGE_QA_UI.md:40 |
| F-P10T5-03 | **Medium** | **disposed-by-user-decision (UD-3)** | UD-3 (migrate fixed-size legacy text → semantic styles) | Source audit: legacy `.system(size:)` text → semantic text styles; P6-T4 F-P6T4-04 fix is precedent | MERGE_QA_UI.md:41 |
| F-P10T5-04 | Low | **disposed-by-user-decision (UD-3)** | UD-3 (`accessibilityReduceMotion` guards) | Guard audit at Components.swift:552/752 + unguarded transitions; re-run a11y test stack | MERGE_QA_UI.md:42 |
| F-P10T5-05 | Low | **disposed-by-user-decision (UD-3)** | UD-3 (`EntryEditorSheet` TextEditor a11y label) | `accessibilityLabel` present on EntryEditorSheet.swift:34; a11y test re-run | MERGE_QA_UI.md:43 |
| F-P10T5-06 | **Medium** | **disposed-by-user-decision (UD-2)** | UD-2 (port `RayBanInstructionsView` now; oracle SettingsView.swift:937+) | `grep RayBanInstructionsView Sources/**` → hits; rendered screenshot; inventory row 94 update (orchestrator); Greek strings per UD-1 | MERGE_QA_UI.md:44 |

### 2f. Pre-existing backlog (sources cited per row)

| ID | Sev | Status | Owner task | Retest plan | Source cite |
|---|---|---|---|---|---|
| F-P7T4-1 | Low (consolidator rating; source unranked) | open | **NEW BL-3** (owner: R0lling/Persistence `JSONFileStorageService`; phase Wave 13) | P7-T4 two-process probe 26/26 + `datecheck.swift` re-run; new unit test pinning cache==disk date resolution | P7-T4/README.md:28 · CONTINUITY.md:30 |
| manifest-v1-hash | Low (scope limit) | **accepted-risk (documented scope limit)** — same-size corruption undetectable by design | None (written acceptance documented: P7-T4 + CONTINUITY "accepted scope limit") | n/a unless manifest v2 planned; P12-T5 backup-corruption checklist covers current byteSize behavior | MERGE_FAULT_MATRIX.md:112 · CONTINUITY.md:31 |
| TimeCapsule-tests | Low (test gap) | open | **NEW BL-4** (owner: Tests/R0llingTests `TimeCapsuleEngine`; phase Wave 13, with/before P12-T2) | `swift test` TimeCapsuleEngine filter green + `probe-timecapsule.log` 12/12 re-run | MERGE_FAULT_MATRIX.md:133 · CONTINUITY.md:32 |
| /transcribe-echo | Low (documented deviation) | **accepted-risk (documented; bridge DO-NOT-EDIT per P4-T4/P10-T7)** | None (written acceptance documented) | Only if bridge is modified → re-run P10-T7 E1/E1b (language normalization) | MERGE_VERIFICATION.md:50 · P10-T7/README.md:52 |
| XCUITest-gap | Low (test-infra gap) | open | **NEW BL-5** (owner: Apps/R0llingApp `project.yml` + new UI-test target; phase post-Wave 14, optional) | XCUITest suite green on simulator; closes headless-tap gap for P10-T6 flows 1/2/5/6 | MERGE_QA_UI.md:157-166 · CONTINUITY.md:34 |

### 2g. Cross-reference (NOT re-filed — owned elsewhere)

- **F-KN-4 · token-in-URL pairing design** (Medium–High, design-level) — already documented in
  `MERGE_THREAT_MODEL.md:319,375`; owned by **P5-T3** redesign decision + **P12-T2** (URL-scheme
  hijack) / **P12-T3** (pairing token reuse/expiry). Not a new P11 finding (g5-review.md:126).

### 2h. Observations (no severity — not findings; documented in source, orchestrator may fold into UD scope)

- P10-T5 observations (MERGE_QA_UI.md:46-60): add-custom-mode pill off-screen at default scroll;
  per-mode accent icons / mic pulse-ring below 3:1 (decorative, meaning carried by label);
  34pt pills / 28px dismiss below HIG 44pt but ≥ WCAG 2.5.8; transient banner truncation at XXXL
  (value exposed via `accessibilityValue`); system spinner animates regardless of reduce-motion.
- P10-T2 fault-matrix hardware slices (4 BLOCKED-substituted, DEV-3): camera contention, glasses
  disconnect/battery/thermal, physical background/lock, iOS TCC prompt — VM substitutes documented;
  physical closure path = P10-T3 device matrix (user-policy gated).

---

## 3. Hypotheses (labeled per R9 — NOT reproduced; testable in Wave 13)

| ID | Source cite | Hypothesis | Testable scenario → owner |
|---|---|---|---|
| H-1 | g5-review.md:43 | `MAX_IMAGE_PIXELS=25M` bounds per-image decode (~75-100MB RAM peak) but concurrent authenticated `/upload`s amplify memory (executor pool bounds concurrency; `client_max_size=21MB` bounds buffers) | **P12-T1 "upload bombs"** — bounded concurrency probe (R14 disposable instance) |
| H-2 | g5-review.md:44 | `URLSessionVisionBridgeTransport` has no internal lock; `connect/cancel/send/ping` assume main-thread confinement. All reviewed callers @MainActor-confined → no race demonstrated | **P12-T2 (iOS) watch item** — would matter only if a future caller invokes off-main; static re-check during P12-T2 |

---

## 4. LAN-IP / push-gate section (PD-1 → P13-T4)

**Verdict (P11-T5, `secrets-scan-summary.md` §3): ACCEPTABLE for the local/private repo as-is;
MUST NOT push publicly without redaction + history rewrite.** Rationale: repo currently local-only
(D2 decision); IPs are RFC1918 (non-routable), identify at most home-LAN topology; all
credential-class scans clean (zero real secrets — tree + 119 revs + 1,593 blobs). However R17
lists IPs as personal-data gate scope and these values are in COMMITTED history → tree-only
redaction is insufficient for a public push.

**Exposure inventory (values masked per R7; locate via file:line pointers in
`secrets-scan-summary.md` §2a):**

| Masked IP | Where (class) | Nature |
|---|---|---|
| `192.168.1.[REDACTED]` (current lease) | P2-T1/README.md:38,78 + g4-independent.log:26 (redaction NOTES); P11-T3/run1-bridge.log:1 + run2-bridge.log:1 (runtime `LAN:` banner) | Host device IP |
| `192.168.1.[REDACTED]` (earlier same-day lease) | P4-T4/g4-independent.log:99; P8-T3/g4-bridge.out:1 | Host device IP (DHCP changed 2026-12-09) |
| `192.168.1.[REDACTED]` (.50-class) | docs/SETUP_AI_HERMES.md:26, AUDIT_SECURITY.md, TECHNICAL_BLUEPRINT.md; test fixtures; verification scripts; older Sources/ revisions | Host-device status UNVERIFIED — treat as personal data until proven otherwise |

Plus `/Users/[username]` home paths: 8,798 tree hits / ~252K history hits across 146 files
(mostly evidence build logs + protocol docs + oracle-path comments). Synthetic fixture IPs
(10.0.0.x, 192.168.1.5/.99, 172.x boundary values) are NOT personal — keep.
**Orchestrator recon correction (secrets-scan-summary.md:37-39):** P5-T2/T3 evidence contains
ONLY synthetic fixture IPs — actual host-IP exposure files are P2-T1, P4-T4, P8-T3, P11-T3.

**P13-T4 checklist (6 points, `secrets-scan-summary.md` §67-82) — REQUIRED before any future push:**
1. Redact runtime LAN IPs (P8-T3/g4-bridge.out:1, P11-T3/run1-bridge.log:1, run2-bridge.log:1;
   consider making the server's LAN banner opt-in/loopback-only).
2. Redact IPs inside redaction notes (P2-T1/README.md:38,78 + g4-independent.log:26,
   P4-T4/g4-independent.log:99 — notes should say `[REDACTED-IP]` without naming the value).
3. Decide the third distinct `.50-class` IP in docs/tests: confirm host-device status; if personal,
   replace with TEST-NET-1 (192.0.2.x) or `<lan-host>` placeholders (history rewrite for old Sources/).
4. Scrub/exclude `/Users/[username]` paths (146 files): gitignore+exclude or path-scrub; docs/comments placeholder pass.
5. History rewrite (git filter-repo/BFG) over all 119 revs for items 1–4 — **user approval required
   (R17)**; coordinate with DEV-2 (origin/main divergence) since rewrite touches shared ancestry.
6. Hygiene: `.iso-*`/`.build-p*`/`build-sim-*` → .gitignore (L-2); package.json ISC→MIT (I-1);
   optional `git gc --prune=now` to drop unreachable commit 3a514b7 before publishing.

**Gate status:** PD-1 = open, push-gated. No push inside this goal (R1). P13-T4 executes only
with explicit user authorization. L-2/I-1 hygiene proposed earlier (BL-2, pre-Wave 13) so they
don't block the gate.

---

## 5. User-decision dispositions (recorded 2026-12-09 — NOT re-litigated)

Verbatim from `docs/merge-evidence/CONTINUITY.md:19` + ledger rows
`docs/MERGE_PLAN_R0LLING_VISION_BRIDGE.md:962-964`:

| UD | Decision (verbatim) | Closes | Sequencing |
|---|---|---|---|
| **UD-1** | «localize capture UI to Greek» (new task) — 17 unique user-facing English strings in `Sources/R0lling/UI/Capture/*.swift` + a11y label properties; no string catalog exists app-wide, task decides catalog vs literals | **F-P10T5-02** (Medium, mixed-language UX) | After P11-T6 report |
| **UD-2** | «port RayBanInstructionsView now» (new task) — oracle `vision-bridge/ios/ClaudeVision/Views/SettingsView.swift:937+`; port into merged app, R0llingTheme, Greek strings per UD-1 | **F-P10T5-06** (Medium, missing setup-instructions sheet; inventory row 94) | After P11-T6 |
| **UD-3** | «quick remediation of F-P10T5-01/03/04/05 + F-P11T3-1 as a small task right after this report, before Wave 13» | **F-P10T5-01** (Medium, purple link 3.92:1), **F-P10T5-03** (Medium, fixed-size text), **F-P10T5-04** (Low, unguarded animations), **F-P10T5-05** (Low, unnamed TextEditor), **F-P11T3-1** (Low, markdown-linkify affordance) | Right after P11-T6, before Wave 13 |

These dispositions are recorded as made; this report does not re-open them. UD-3's scope is fixed
by the user decision (the five findings above) — F-1 and other open bridge/iOS findings are NOT
folded into UD-3; they follow the P12-T6 remediation path (§2a) unless the orchestrator/user
explicitly re-scopes.

---

## 6. Retest matrix (finding → retest method → owning P12 task)

| Finding | Retest method (closes it) | Owning task |
|---|---|---|
| F-1 (Medium) | Re-run P11-T2 probes `p1b` + `p1`: file unlinked after expired request; original reviewer retests (R13) | P12-T6 fix · P12-T1 TTL-cleanup re-confirms |
| F-2 | Unauth `GET /health` → 401 or minimal payload (p2 B1/B2 pattern) | P12-T1 → fix P12-T6 |
| F-3 | p2 E-series: no legit-client eviction; correct-token behavior under block | P12-T1 → fix P12-T6 |
| F-4 | WS-flood probe: per-client cap/rate limit + bounded SSE accumulation | P12-T1 → fix P12-T6 |
| F-5 / F-P11T4-1 | Log-scan probe: no user transcript text in stderr (P11-T4 probe-A pattern) | P12-T5 retest · fix owner bridge log-discipline (P12-T6 candidate) |
| F-6 | p3 R11 live-curl `?token=`: token absent from access log | P12-T1 → fix P12-T6 |
| F-7 | Regenerate short token file: mode 0600 after regeneration | P12-T5 → fix P12-T6 |
| F-8 / F-9 / F-13 / F-15 | Static code-path/config review (iOS-only; F-10 adds failing-SecItemAdd unit test) | P12-T2 → fix P12-T6 |
| F-11 / F-12 | p2 A6/C2 Origin probe (port-specific) · audio_worker path-jail probe | P12-T1 → fix P12-T6 |
| F-14 | P12-T3 plaintext-WS pentest confirms documented design | P12-T3 (confirm) |
| F-P11T3-1 | Re-run `p11t3_markdown_probe` + wire A3: no tappable link attributes / stripped syntax; P11-T3 reviewer retests | UD-3 fix → R13 retest |
| F-P11T3-2 | `/activity` retention check (optional) | P12-T5 |
| F-P11T3-3 / F-P11T4-3 | AI-boundary pentest: tool abuse, TTS exfil, remote-gateway egress scenario | P12-T4 |
| F-P11T4-4 | Hardware/manual app-switcher confirmation (headless infeasible — documented) | P12-T2 (confirm) |
| F-P11T4-5 | Plaintext-backup / backup-exclusion check (confirms documented behavior) | P12-T5 |
| F-P7T4-1 (BL-3) | P7-T4 two-process probe 26/26 + `datecheck.swift`; new cache==disk unit test | BL-3 (Wave 13) |
| TimeCapsule-tests (BL-4) | `swift test` TimeCapsuleEngine filter + probe 12/12 re-run | BL-4 (Wave 13, with/before P12-T2) |
| XCUITest-gap (BL-5) | XCUITest suite green on simulator | BL-5 (post-merge, optional) |
| F-P10T5-01 (UD-3) | `tools/png_contrast.py` re-measure ≥4.5:1 | UD-3 |
| F-P10T5-02 (UD-1) | String audit: zero English user-facing strings + Greek a11y labels; screenshots | UD-1 |
| F-P10T5-03/04/05 (UD-3) | Source audit: semantic styles · reduce-motion guards · a11y label; a11y test re-run | UD-3 |
| F-P10T5-06 (UD-2) | `grep RayBanInstructionsView Sources/**` + rendered screenshot; inventory row 94 | UD-2 |
| L-1 / I-2 (BL-1) | `grep "1.0.1"` legacy docs clean · ATTRIBUTION.md wording review | BL-1 (Wave 14, P13-T1/T2) |
| L-2 / I-1 (BL-2) | `git check-ignore` build dirs · package.json license == MIT | BL-2 (pre-Wave 13) |
| PD-1 | Leak-gate verification: tree + history scan clean of host IPs/paths; user approval (R17) | P13-T4 (push-gated) |
| H-1 / H-2 | Bounded upload-concurrency probe · transport main-thread static re-check | P12-T1 / P12-T2 |

---

## 7. Accept criterion check

Plan §8 P11-T6 Accept: «Κάθε εύρημα έχει task ή γραπτή αποδοχή χρήστη.»

- **38 severity-ranked findings** (§2a–2f): every row has an owner task (P12-Tx, UD-n, or BL-n
  with proposed owner+phase) OR a documented written acceptance (accepted-risk rows cite the
  source doc that records it). **Zero findings without owner/acceptance.**
- **PD-1** gate item: owner P13-T4 (push-gated). **H-1/H-2**: owners P12-T1/P12-T2 (§3).
- **7 findings disposed by user decision** (UD-1/2/3, §5) — recorded as made, not re-litigated.
- **6 accepted-risk** rows carry written acceptance in source evidence (cited per row).

→ **Accept met.** Remediation backlog: UD-1/UD-2/UD-3 (user-approved, sequenced after this
report) + BL-1…BL-5 (proposed, orchestrator to confirm/schedule) + P12-T6 remediation of all
confirmed open bridge/iOS findings with R13 retest by original reviewers.

---

*Sources consolidated: P11-T2 `g5-review.md` · P11-T3 `README.md` · P11-T4 `README.md` ·
P11-T5 `README.md` + `secrets-scan-summary.md` · P10-T5 `MERGE_QA_UI.md` · P10-T2
`MERGE_FAULT_MATRIX.md` · P7-T4 `README.md` · `CONTINUITY.md` · `MERGE_THREAT_MODEL.md` ·
`MERGE_VERIFICATION.md` · ledger `MERGE_PLAN_R0LLING_VISION_BRIDGE.md`. R7: all IPs masked,
all tokens dummy. R13: no fixes applied. R12: only owned paths touched.*