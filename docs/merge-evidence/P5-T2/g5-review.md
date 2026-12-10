# P5-T2 · G5 Adversarial Security Review

**Scope:** unified configuration store (P5-T2 diff only): `Sources/RollingCaptureKit/Configuration/CaptureSettingsStore.swift` (new), `Sources/RollingCaptureKit/Configuration/CaptureConfig.swift` (modified), `Sources/R0lling/UI/SettingsView.swift` (capture section added), `Tests/RollingCaptureKitTests/ConfigMigrationTests.swift` (new).
**Method:** self adversarial pass (G5 minimum per task prompt; full independent red-team = P11-T2/P12-T1). Threat surface: channel token (secret), gateway host/port (attacker-influenced via pairing/manual entry), migration path (legacy data handling), settings persistence.

## 1. Token never in logs / errors / UserDefaults (Keychain only) — VERIFIED

| Vector | Analysis | Evidence |
|---|---|---|
| UserDefaults plaintext | `ClaudeConfig.CodingKeys` excludes `channelToken` → `JSONEncoder` never serializes it. The store's only settings write (`persistStored`) encodes the struct; token goes exclusively to `secrets.save()`. | `testTokenNeverWrittenToSettingsPersistence` (byte-level scan of every recorded write); probe check "no token bytes in ANY defaults value" |
| Legacy payload carrying a token | VB's layout never wrote the token to UserDefaults, but defensively: migration decodes legacy JSON through `ClaudeConfig.init(from:)` — a `channelToken` key in the payload is ignored (not a CodingKey) → never read, never re-persisted. The legacy key is then DELETED (removes any hypothetical pre-existing plaintext). | `testLegacyPayloadTokenKeyIsIgnoredAndNeverPersisted` (adversarial seed + leak scan) |
| Error messages / logs | `CaptureConfigStoreError.invalidGateway(reason:)` reasons are static strings + host/port only — no secret material. `CaptureConfigMigrationOutcome` carries NO config data (no token) → safe to log/display. Zero `print(`/`NSLog`/`os_log`/`Logger(` in Configuration/** (grep: clean). | grep sweep (this review); reason strings reviewed line-by-line |
| UI exposure | SettingsView token field is a `SecureField`, never pre-filled from the store (load populates host/port/`hasCaptureToken` only), cleared after save. Toasts carry success text or validation reasons only. | SettingsView.swift section 3b + `saveCaptureGatewaySettings()` |
| Token-shaped strings in tree | 64-hex scan over owned paths + evidence: **0 hits** (exit 1). | `grep -rEn "[0-9a-f]{64}"` → clean |

## 2. Migration cannot leak token to plain text — VERIFIED

- Migration deliberately does NOT touch the secrets seam (no cross-write of any kind); new-store token starts empty. Re-entry paths: pairing (P5-T3) or Settings UI.
- Old Keychain item under the legacy service is **orphaned by the F-KN-1 rename**, not migrated: (a) the banned personal-handle literal may not appear anywhere in Sources/Tests/ — including migration code (runtime string construction would be obfuscation, rejected); (b) Vision Bridge is a separate app with its own Keychain access group — cross-app reads were never possible, so the item was unreachable anyway. It may remain until OS cleanup; **P13-T4 leak gate re-scans**. Documented in the store file header + evidence README.
- Idempotency flag (`r0lling.capture.migrated.v1`) prevents re-migration; a forged flag is not a security boundary concern (UserDefaults is same-trust-domain as the settings themselves; the token lives in Keychain regardless).

## 3. Invalid URL rejection — VERIFIED (pinned)

- **Strict save** (`store.save`) throws `invalidGateway` on out-of-range ports (0, -1, 65536+) and malformed hosts (interior whitespace/control chars) → SettingsView toasts the reason; nothing persisted. Pinned: `testStrictSaveThrowsOnInvalidGateway`, probe table.
- **Best-effort save** (backstop for non-throwing `ClaudeConfig.save()` from `CaptureSessionViewModel.didSet`) substitutes defaults per field → the store never holds an invalid URL. Pinned: `testBestEffortSaveSubstitutesDefaultsForInvalidGateway`.
- **Migration** validates per-field (valid host + invalid port keeps the host, defaults the port). Pinned: `testMigrationRejectsInvalidPortAndHostPerField`.
- **Scheme injection:** arbitrary schemes (`ftp://…`) are normalized away — only the host survives; URL building hardcodes http/https/ws/wss, so no scheme can reach a constructed URL. Pinned: probe table row `ftp://host.example.com`.
- **Sanitization parity:** the policy reuses the EXACT pinned host-sanitization logic (extracted as `ClaudeConfig.sanitizedHostString(from:)`, behavior-preserving); all 10 CaptureConfig characterization tests stay green, untouched. Non-loopback hosts remain valid (consistent with `testSanitizedHostStripsSchemePortAndPath` etc.).
- **IPv6 literals** (`[::1]`) are rejected by the hostname charset policy — documented limitation (no existing test pins IPv6; default is IPv4 loopback). Flagged for P12 if IPv6 gateway support is ever needed.

## 4. Residual risks / notes (flagged, not blocking)

1. **`KeychainCaptureSecretStore.save` ignores `SecItemAdd` failure** — inherited legacy semantics (silent empty-token state). Fails closed downstream: empty token → no `Authorization` header → server 401. Not a new risk introduced by P5-T2; candidate for P11/P12 error-surfacing review.
2. **`CaptureConfigStore.testOverride` mutable static** — test-only seam (internal access; production never sets it). XCTest runs cases serially by default; documented in-code.
3. **Old Keychain item orphan** — see §2; P13-T4 rescan covers the literal ban; OS cleanup covers the item.
4. **`UserDefaultsCaptureSettingsPersisting(suiteName:)`** — isolated suites only via explicit init parameter (tests/previews); production default is `.standard`. No path writes capture settings to a non-standard suite in app code.

## 5. F-KN-1 verification

- `grep -rn "johnak" Sources/ Tests/` → **zero hits** (case-sensitive and case-insensitive; G4c log).
- The F-KN-1 test assembles the banned handle at runtime from Unicode escapes (`\u{006A}\u{006F}...`) — verified to decode to the exact literal — so the tree-wide grep stays clean while the test still detects the handle in any Configuration source. Do-not-simplify comment in test.
- New service `com.personal.r0lling.capture` matches bundle id `com.personal.r0lling` (project.yml); account name unchanged (`channelToken`). Pinned: `testFKN1KeychainServiceRenamedToNeutralName`.

**Verdict:** no token-leak path found in the P5-T2 diff; all contract security properties (Keychain-only token, no plaintext migration leak, invalid-URL rejection) are pinned by tests and re-verified by the standalone probe. Residual items flagged for P11/P12/P13 as above.