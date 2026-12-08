# Release Notes — Rolling 1.1.0 (build 2)

**Date:** 2026-12-10 · **Branch:** `merge/vision-bridge` · **Status:** local-only artifact
(unsigned; not published — see Distribution)

Rolling 1.1.0 is the first release of the merged app: the R0lling journal and Vision Bridge in
one local-first iOS application. Full merge record: `CHANGELOG.md` and
`docs/MERGE_FINAL_AUDIT.md`.

## What's new

### Capture stack (from Vision Bridge)
- **Meta Ray-Ban DAT capture** — live glasses connection via the Meta Wearables DAT SDK
  (unified on 1.1.0), frames and telemetry through the new autonomous `RollingCaptureKit`.
- **iPhone camera** — source switching between glasses and phone camera, high-res snap,
  barcode/QR support.
- **Voice pipeline** — mic capture with STT (local bridge server + Apple Speech) and TTS;
  voice notes land directly in the journal.
- **Local bridge pairing** — 1-tap pairing (`visionbridge://pair?…`) with host policy and
  token redaction; the Python bridge (`bridge/`) runs on your own machine (default
  `0.0.0.0:18790`, Hermes at `127.0.0.1:8642`).

### Assistant UI
- Assistant destination with modes and settings integration.
- **Greek-localized UI** (~90 user-facing strings: assistant, settings, prompts).
- **Ray-Ban connection instructions** — «Οδηγίες σύνδεσης» in Settings (12 steps +
  troubleshooting + Meta AI link), translated.
- **Telemetry panel** — live glasses telemetry & permissions view (P3-T3).

### From the journal side (unchanged core)
- Notes, media, health metrics (HealthKit read), encrypted stores, Obsidian export,
  rolling clips — all preserved and verified (82 inventory rows VERIFIED).

### Accessibility & quality
- Chat bubble contrast fixed to 7.21:1 (WCAG AA+), safe link rendering, reduce-motion support.
- 908/908 Swift tests + 24/24 bridge pytest green; red-team/pentest closure with **zero open
  Critical/High findings**; feature parity 21/21 Vision Bridge features PORTED.

## Known limitations

- **Hardware not verified on physical devices** — testing policy is VM/simulator-only
  (DEV-3, user directive). Physical device probes (P1-T3, P3-T4, hardware slices of
  P10-T3/P10-T6) are documented BLOCKED, never faked. Real-tap XCUITest E2E is post-merge
  backlog.
- **F-14 accepted risk** — the bridge uses plaintext WS+bearer on the LAN (user decision
  2026-12-09, trusted home network). Hardened path: loopback/Tailscale serve; `--token-ttl`
  bounds the replay window. Details: `docs/PRIVACY-SECURITY.md` §6 L1.
- **Residual Low/Info findings** (owners in `docs/MERGE_FINAL_AUDIT.md` §5.1): dead `.gateway`
  REST branch (F-15), `print()` prefixes in VisionBridgeClient, reconnect backoff jitter,
  tailscale pair-link token printed to stdout (F-P12T3-2), legacy token-file mode (F-7),
  syntax-only `CaptureGatewayPolicy`, status-page health panel trim.
- **MWDAT production credentials** — `MetaAppID`/`ClientToken` in Info.plist are placeholders;
  production use requires your own Meta Developer Center project.
- TimeCapsuleEngine has no committed unit tests (probe-based evidence; backlog).

## Distribution

This artifact is **unsigned and local-only**: `xcodebuild archive` with
`CODE_SIGNING_ALLOWED=NO`, packaged manually as an unsigned IPA (`Payload/` + zip). No
TestFlight/App Store upload has been performed and none is authorized by this task. Publishing
requires: code signing with a real identity, the **P13-T4 leak gate** (LAN-IP + user-path
redaction, git-history rewrite, secret scan — PD-1/R17), and explicit user approval.

## Build provenance

- Source: `merge/vision-bridge` @ `243241b` (working tree at packaging time).
- Toolchain: Xcode 27.2 (27B52) via `DEVELOPER_DIR` (DEV-1), Swift tools 6.3, iOS host target 17.2.
- Version keys: `CFBundleShortVersionString=1.1.0`, `CFBundleVersion=2` (`Apps/R0llingApp/Info.plist`).