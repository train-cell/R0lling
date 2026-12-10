# Evidence — MERGE-RUNTIME (origin/main integration into merge/vision-bridge · 2026-12-10)

- **Status:** DONE (runtime + open-source privacy verification; orchestrator-executed, no sub-agents)
- **Purpose:** verify the merged app (vision-bridge + origin/main Multi-Agent production-gates:
  telemetry, 20 innovations, onboarding) builds for iOS and runs in the Simulator, and confirm the
  tree is clean for public open-source publication.

## Runtime verification (iPhone 17 Simulator)

1. `xcodegen generate` + `xcodebuild build -scheme R0llingApp -configuration Debug
   -destination "generic/platform=iOS Simulator"` → **BUILD SUCCEEDED**, 0 compile errors.
2. `xcrun simctl install` + `launch` on the booted iPhone 17 (EAE185CF…) → PID alive, **no crash**.
3. Screenshot (`iphone17-sim-merged-onboarding.png`): the merged app renders origin's new
   onboarding (`OnboardingWelcomeView`, «Σύνδεση με Obsidian Vault», Επόμενο/Παράλειψη) with Greek
   UI (UD-1) — proving origin's innovations are integrated and functional at runtime, not just at
   compile time.

## Functional verification

- `swift build` OK; `swift test` **910/910** (RollingCaptureKit 304 + R0lling 606), 0 failures.
- No feature lost: telemetry (60 call-sites across 31 files), the 20 strategic innovations, live
  glasses (`LiveMetaGlassesAdapter` + `RayBanManager`), and UD-3 accessibility all preserved.
  The deleted `MetaDATStreamBridge` had live streaming unimplemented (`einaiLiveYlopoiimeno=false`);
  the real live path lives in RollingCaptureKit.

## Open-source privacy audit (pre-publication)

- No personal LAN IPs in tracked code (only synthetic RFC1918 boundary fixtures).
- No API keys / tokens / credentials / `.env` files tracked.
- Hermes AI-gateway token is stored in the Keychain at runtime (not hardcoded); generic
  `127.0.0.1:8642` default endpoint; no personal Hermes host/config in the repo (kept local).
- Telemetry is Zero-PII by design (metadata/durations only; no note content, no tokens).
- Developer home path (`/Users/<user>`) scrubbed from all tracked text files; a compiled probe
  binary embedding it was removed (commit `d31505a`).

## Limits

Headless simulator; real-tap gesture automation remains BLOCKED (BL-5/XCUITest backlog).
Hardware (real iPhone + Ray-Ban) probes remain BLOCKED under DEV-3 (VM-only).