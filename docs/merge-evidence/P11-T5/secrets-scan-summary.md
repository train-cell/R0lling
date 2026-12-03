# P11-T5 — Secrets scan summary & personal-data disposition

Date: 2026-12-09 · HEAD f843f9e · Scope: tracked working tree + FULL history (119 revs)
+ all 1,593 git objects (incl. 1 unreachable commit). R7: values masked; file:line pointers
+ repro commands preserved. Harness: `secrets_scan.py` + `scan_patterns.txt` (this folder);
raw outputs lived OUTSIDE the repo (disposable), reproducible via harness.

## 1. Credential scan verdict: ZERO real secrets (tree + history + all objects)

| Pattern class | Tree | History (119 revs) | All-object blobs | Triage |
|---|---|---|---|---|
| sk- keys (A1) | clean | clean | clean | — |
| Private-key headers (A2) | clean | clean | clean | — |
| Provider tokens ghp_/github_pat_/sk-ant-/xox/AKIA/AIza (B1) | clean | clean | clean | — |
| JWT eyJ… (B2) | clean | clean | clean | — |
| Conn strings w/ creds (B3) | clean | clean | clean | — |
| password= assigns (A4) | clean | clean | 19 hits | ALL code-syntax FP: `verification/*.py` git-credential-fill idiom `if line.startswith("password="):` — regex spanned newline into adjacent code; 19/19 classified non-credential |
| Bearer tokens (A3) | 20 hits | 722 hits / 11 files | 0 opaque-long | ALL dummies: test fixtures + evidence (`P5T3-DUMMY-…`, `DUMMY_TEST_TOKEN_NOT_A_SECRET`, readable-word test tokens) |
| Token literals api_key/token/secret= (A7) | 5 hits | 55 hits / 5 files | 5 hits | ALL self-named dummies: `p8t4-dummy-key-not-real`, `p11t3/p11t4g4/p11t4/p8t2-dummy-token-not-real` (AIFailureBehaviorTests.swift:215 + 4 payload probes) |
| Generic secret assigns (B4) | 82 hits | 2,255 hits / 19 files | — | ALL test fixtures (Shamir/Transport/Diary tests, `bridge/test_bridge.py` `test-secret-token-…`) |
| High-entropy ≥40 (B5) | 32,655 | 923,945 / 331 files | — | 100% FP classes: identifiers 522K, paths 773K, SHA1 2.8K, SHA256 692; residual 3 distinct tokens = dyld symbol name (P0-T1 log, DEV-1 string) + ARM64 instruction bytes (P6-T1 .ips crash report) |

Method notes: gitleaks/trufflehog NOT installed → manual battery (orchestrator recon, confirmed).
Two scan-method gaps found & closed via G4 independence: (1) `\b` unsupported in macOS
git grep -E → A5 false negative caught by literal cross-check; (2) git grep line-based →
cross-line patterns only visible to whole-blob scan. See g4-independent.log.

## 2. Personal-data inventory (R17 scope — NOT secrets; feeds P13-T4 leak gate)

### 2a. Host LAN IPs in TRACKED files (values masked; locate via pointers)
| IP (masked) | Where (file:line class) | Nature |
|---|---|---|
| 192.168.1.[REDACTED] (current lease) | P2-T1/README.md:38,78 + g4-independent.log:26 (redaction NOTES describing the P2-T1 source redaction); P11-T3/run1-bridge.log:1 + run2-bridge.log:1 (runtime startup line `LAN: …:188xx`) | Host device IP. Ironic exposure: redaction docs contain the redacted value; runtime logs print it |
| 192.168.1.[REDACTED] (earlier same-day lease) | P4-T4/g4-independent.log:99 (redaction note `[REDACTED-IP]` still names the IP); P8-T3/g4-bridge.out:1 (runtime `LAN: …:18800`) | Host device IP (DHCP changed during 2026-12-09) |
| 192.168.1.[REDACTED] (.50-class) | docs/SETUP_AI_HERMES.md:26 (cleartext-HTTP example), docs/AUDIT_SECURITY.md, docs/TECHNICAL_BLUEPRINT.md; test fixtures (AISettingsTests, ApplePlatformComplianceTests, CaptureSettingsIntegrationTests); verification scripts; ALSO older Sources/ revisions (pre-merge R0lling history) | Host-device status UNVERIFIED (current lease differs) — treat as personal data until proven otherwise |

**Orchestrator recon correction:** P5-T2/T3 evidence contains ONLY synthetic fixture IPs
(10.0.0.x, 192.168.1.5/.99, 172.x boundary values) — NO host LAN IPs found there. Actual
host-IP exposure files: P2-T1, P4-T4, P8-T3, P11-T3 (above).

### 2b. Synthetic fixture IPs — NOT personal, keep
10.0.0.1/.5/.7/.9 · 10.1.1.1 · 10.1.2.3 · 10.255.255.255 · 172.16.0.0/.1 · 172.16.5.4 ·
172.31.255.254 · 192.168.0.0/.1 · 192.168.1.5/.99/.100 · 192.168.001.001 — test/boundary
fixtures in Tests/, verification probes, RFC1918 range comments (HermesEndpointAsfaleia.swift,
VisionBridgePairing.swift). 21 distinct IP values total in history; the 3 above are the only
non-synthetic candidates.

### 2c. Home paths `/Users/[username]`
Tree: 8,798 hits / History: ~252K hits across 146 files — dominated by evidence build logs
(xcodebuild/swift-test output: P0-T1, P1-T1, P9-T2, P10-T1…) + protocol/deviations docs
(MERGE_AGENT_PROTOCOL.md, MERGE_DEVIATIONS.md) + source comments (oracle paths). Username
embeds personal identifier. Not secrets; personal data per R17.

### 2d. Other
- Personal `.local` hostnames: NONE (scan clean; only service-discovery strings).
- Unreachable commit 3a514b7 (P1-T3-era): blobs scanned, no hits; never pushed by git push.

## 3. LAN-IP disposition recommendation (verdict feeds P11-T6; gate = P13-T4/R17)

**Verdict: ACCEPTABLE for the local/private repo as-is; MUST NOT push publicly without
redaction + history rewrite.** Rationale: D2 decision context = repo currently local-only;
IPs are RFC1918 (non-routable) and identify at most the user's home-LAN topology; all
credential-class scans are clean. However R17 explicitly lists IPs as personal-data gate
scope, and these values are in COMMITTED history (119 revs) — tree-only redaction is
insufficient for a public push.

Required before any future push (P13-T4 checklist input):
1. Redact runtime LAN IPs: P8-T3/g4-bridge.out:1, P11-T3/run1-bridge.log:1, run2-bridge.log:1
   (and any future bridge logs — consider making the server's LAN banner opt-in/loopback-only).
2. Redact IPs inside redaction notes: P2-T1/README.md:38,78 + g4-independent.log:26,
   P4-T4/g4-independent.log:99 (the notes should say `[REDACTED-IP]` without naming the value).
3. Decide the 192.168.1.[REDACTED]-class IP (third distinct value, §2a row 3) in docs/tests: confirm host-device status; if
   personal, replace with TEST-NET-1 (192.0.2.x) examples or `<lan-host>` placeholders
   (docs + test fixtures + verification scripts; older Sources/ revisions need history rewrite).
4. Scrub/exclude `/Users/[username]` paths: evidence build logs (146 files) — either
   gitignore+exclude from public tree or path-scrub; docs/comments need placeholder pass.
5. History rewrite (git filter-repo/BFG) over all 119 revs for items 1–4 — user approval
   required (R17); coordinate with DEV-2 (origin/main divergence) since rewrite touches
   shared ancestry.
6. Hygiene: add `.iso-*`/`.build-p*`/`build-sim-*` to .gitignore (L-2) so build/iso dirs
   can't be accidentally committed; align package.json license ISC→MIT (I-1); optional
   `git gc --prune=now` to drop unreachable commit 3a514b7 before publishing.

## 4. Repro commands (exit codes in g3/g4 logs)
```
python3 docs/merge-evidence/P11-T5/secrets_scan.py A   # SET-A tree+history (harness exit 0)
python3 docs/merge-evidence/P11-T5/secrets_scan.py B   # SET-B tree+history (harness exit 0)
git grep -I -n -F "192.168." --                        # literal LAN cross-check (found hits)
git grep -I -h -o -E "<A5-fixed>" $(git rev-list --all) # 21 distinct IPs / 6536 occ
git cat-file --batch-all-objects --batch-check          # 1593 blobs / 120 commits / 846 trees
pip-audit -r docs/merge-evidence/P11-T5/requirements-audit-freeze.txt --strict  # exit 0
```