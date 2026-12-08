# Changelog

All notable changes to this project are documented in this file.
Versioning: `CFBundleShortVersionString` (marketing version, semantic) + `CFBundleVersion`
(monotonic integer build number, incremented by 1 per build) in `Apps/R0llingApp/Info.plist`.

## [1.1.0] — 2026-12-10 · Vision Bridge merge milestone

First release of the merged **Rolling** app: the R0lling journal and Vision Bridge are now one
application. Built from branch `merge/vision-bridge` (75 local commits over baseline `2d15951`;
nothing pushed — see PD-1 below). Final audit: `docs/MERGE_FINAL_AUDIT.md` (DoD 15/15 PASS).

### Merge highlights by phase (P0–P13)

- **P0 — Governance & baseline:** feature inventory (103 rows), parity oracle against both source
  repos, agent protocol + evidence schema.
- **P1 — DAT unification:** Meta DAT SDK unified on **1.1.0** (from 1.0.1), guarded by tests.
- **P2 — CaptureKit extraction:** new autonomous `RollingCaptureKit` package (DAT, Camera, Audio,
  Transport, Session) — the app no longer imports Meta SDKs directly.
- **P3 — Live glasses & camera:** `LiveMetaGlassesAdapter`, camera source switching + high-res
  snap, telemetry & permissions consolidation.
- **P4 — Audio/voice:** mic capture, STT (server + Apple Speech), TTS; owner-bug fixes from
  red-team repros (media-services reset, interruption resume, stale profile).
- **P5 — Transport & configuration:** WS/REST to the local bridge, 1-tap pairing
  (`visionbridge://pair?…`), host policy + token redaction.
- **P6 — Assistant UI:** assistant destination, modes and settings integration.
- **P7 — Journal, media & clips:** journal/media/clip flows on the new capture stack.
- **P8 — AI unification:** single AI text/summaries/context surface.
- **P9 — Bridge server & local CI:** Python bridge ported (`bridge/`), pytest suite, local
  parity checks (`scripts/merge-check.sh`).
- **P10 — Independent verification:** simulator device matrix (VM-only per user policy DEV-3),
  UI functional flows, REAL Cohere STT + Chatterbox TTS contract verification (25/25 ×2),
  performance within ≤10% of baseline (several metrics improved).
- **P11 — Red team:** 38 severity-ranked findings — **0 Critical/High**, all with owner or
  written acceptance.
- **P12 — Penetration testing & closure:** the single HIGH (pairing host-policy bypass) fixed
  and retested (evil-host exploit REJECTED 13/13); all remediation-scope Mediums fixed +
  retested. **Zero open Critical/High.**
- **P13 — Release readiness:** final audit (DoD 15/15), this packaging task, handoff + leak gate
  (P13-T3/T4 pending).

### User-facing changes (UD tasks)

- **UD-1:** ~90 user-facing strings localized to **Greek** (assistant UI, settings, prompts).
- **UD-2:** Ray-Ban connection instructions ported + translated (`RayBanInstructionsView`,
  12 steps + troubleshooting), entry «Οδηγίες σύνδεσης» in Settings.
- **UD-3:** accessibility fixes — chat bubble contrast 3.92:1 → **7.21:1** (PASS), safe
  link-injection seam, reduce-motion guard.

### Quality gates at this release

- Swift test suite: **908/908** (RollingCaptureKit 304 + R0lling 604), 0 failures.
- Bridge pytest: **24/24** passed.
- Feature parity: **21/21** Vision Bridge features PORTED (inventory: 82 VERIFIED + 21 PORTED,
  0 MISSING) — parity COMPLETE at P12.

### Known residuals (non-blocking, owners in `docs/MERGE_FINAL_AUDIT.md` §5)

Low/Info findings remain open with owners: dead `.gateway` REST branch (F-15), `print()` prefixes
in VisionBridgeClient, reconnect backoff jitter, tailscale pair-link token on stdout (F-P12T3-2),
legacy token-file mode (F-7), syntax-only `CaptureGatewayPolicy`, status-page health panel trim.
Accepted risk **F-14**: plaintext WS+bearer on LAN (user decision 2026-12-09, trusted home LAN;
hardened path loopback/Tailscale serve; `--token-ttl` bounds replay window).

### Distribution note (PD-1 push gate)

This is a **local-only** build milestone. No push, TestFlight or App Store publication has
occurred. Before ANY future public push: LAN-IP redaction (25 files), user-path redaction
(155 files) and git-history rewrite are REQUIRED (P13-T4 leak gate, R17), plus explicit user
approval.

## [1.0.0] — pre-merge baseline

R0lling journal app as it existed on local `main` (`2d15951`) before the Vision Bridge merge:
notes, media, health (HealthKit read), encrypted stores, Obsidian export, rolling clips, AI text
summaries. iOS host target 17.2.