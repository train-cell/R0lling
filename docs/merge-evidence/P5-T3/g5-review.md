# P5-T3 · G5 Self Adversarial Review — Pairing (F-KN-4 owner)

Date: 2026-12-09 · Agent: sub-agent general local-qwen/qwen4-35b-a3b
Scope: self adversarial pass over the P5-T3 pairing surface (G5 minimum per task
prompt; full independent red-team = P11-T2/P12-T1, R13).

## 1. Scheme-hijack attempts (F-KN-4 surface)

Any app on the device can declare `visionbridge://` in its Info.plist; the OS
delivers the URL to one app (no universal-link binding). Analysis:

- **Hijack by a foreign app**: the URL goes to the *hijacker*, not R0lling —
  R0lling never sees it. Residual risk = token disclosure to the hijacker at
  open time (user-initiated). This is inherent to custom-scheme pairing; the
  master plan defers the redesign (one-time code / universal links) to P12-T2
  ("URL scheme hijack") and P12-T3 ("pairing token reuse/expiry"). Documented,
  not mitigable inside P5-T3 owned paths.
- **Hostile URL reaching R0lling** (e.g., a webview that forwards it, or a
  second app posting into the same process — not possible cross-process;
  NotificationCenter.default is process-local): the P5-T3 sink validates host
  policy + required parameters BEFORE any store write, and rejects with static
  reasons. A hostile `visionbridge://pair?host=evil.com&token=X` is rejected
  (pinned: `testRejectedURLWritesNothing`).
- **Spoofed `pair` host spellings** (F-KN-2): `%70air` decodes to `pair` and is
  accepted — identical trust level as the literal (the route already accepted it
  in P2-T2; the sink adds no new surface). `%2570air` (double-encoded) decodes
  to `%70air` ≠ `pair` → rejected. Userinfo (`u:p@pair`, `pair@evil.com`) →
  rejected (exact decoded-host match + explicit userinfo check). Subdomain
  (`pair.evil.com`) → rejected. All pinned in `VisionBridgePairingParserTests`.

## 2. Pasteboard exposure notes (F-KN-4 surface, oracle-side)

The Mac status page (`bridge/status.html:341`, read-only oracle) builds the
pairing URI and copies it via `safeCopy` → pasteboard residue (clipboard
history, other apps reading the pasteboard). Mitigations present: `/token`
endpoint is loopback-hardened (threat model asset 7); the URI is single-use
per token rotation (P12-T3). **No owned-path mitigation possible** (status page
is not in R0lling's owned paths); documented for P12-T3.

## 3. Token-in-error/log sweep (contract: token NEVER in logs or errors)

- `VisionBridgePairingParser`: every `.failure(reason:)` is a STATIC string —
  no URL component (host/port/token) is interpolated. Pinned by
  `testFailureReasonsNeverContainToken` (8 hostile URLs × reason sweep, also
  asserts no host interpolation).
- `VisionBridgePairingHandler.handle`: success log = `host=… port=…` only;
  rejection log = static reason + `CaptureLifecycle.redactedLogString`
  (`scheme://host`, P2-T2 pinned redaction). The `catch` path uses
  `CaptureConfigStoreError.errorDescription`, which is a static UI-safe string
  (P5-T2 contract) — never the token.
- `VisionBridgePairingOutcome`: `.paired` carries host/port only — the token is
  not a field of any outcome type, so `String(describing:)` cannot leak it
  (pinned: `testOutcomeDescriptionsNeverContainToken`).
- Store path: token → `CaptureSecretStoring.save` (Keychain in production)
  ONLY; `ClaudeConfig.CodingKeys` excludes `channelToken`, so the UserDefaults
  settings bytes never contain it (pinned: `testValidURLStoresTokenViaSecretsSeam`
  asserts the persisted settings Data has no token substring).
- G4 runtime proof: sim `log show` scan for the dummy token value → ZERO hits
  (see g4-independent.log).
- Grep sweep over owned paths (`grep -n "token" VisionBridgePairing.swift |
  grep -iE "logger|print|reason|error"`): only the static reason string and a
  comment — clean.

## 4. Host-spoofing matrix (policy: loopback + RFC1918 + link-local + CGNAT + .ts.net/.tailnet)

| Attempt | Result | Pinned by |
|---|---|---|
| `host=evil.com`, `8.8.8.8` (public) | rejected | testAllowedPrivateRangesParse / policy tests |
| `172.32.0.1` (outside /12), `192.169.0.1`, `11.0.0.1` | rejected | testRFC1918BoundaryOutsideRangeRejected |
| `010.1.1.1`, `127.000.000.001` (leading-zero octal trick) | rejected | testRejectedHosts |
| `ts.net` bare, `.ts.net`, `evil-ts.net`, `ts.net.evil.com` (suffix tricks) | rejected | testRejectedHosts |
| unicode host (`%CF%80…` → παράδειγμα.com) | rejected (char policy) | testUnicodeHostRejected |
| percent residue `127.0.0.1%` | rejected | testPercentResidueInGatewayHostRejected |
| `::1`, `fe80::1` (IPv6) | rejected — matches P5-T2 store's documented IPv6-unsupported limitation (sink never more permissive than the store it feeds) | testIPv6UnsupportedByDesign |
| `127.0.0.1`, `192.168.x`, `10.x`, `172.16-31.x`, `169.254.x`, `100.64-127.x`, `*.ts.net`, `*.tailnet` | allowed | testAllowedHosts |

## 5. Double-consumer divergence (Session, NOT owned — P6-T1 handoff)

`CaptureSessionViewModel.applyPairingURL` (Session/**, read-only here) also
observes `.visionBridgePairingURL`: it applies host/port/token to its in-memory
config and persists via `config.save()` → `saveBestEffort` — WITHOUT the P5-T3
host policy (the store's `CaptureGatewayPolicy` allows arbitrary hostnames).
Consequence: a pairing URL with a disallowed gateway host is rejected by the
P5-T3 sink (no P5-T3 write) but may still be applied/persisted by the Session
consumer's best-effort save. **Handoff P6-T1**: gate the Session consumer with
`VisionBridgePairingParser.parse` (or route persistence through the handler) so
exactly one policy-enforced consumer owns pairing. Not fixable inside owned
paths (R12).

## 6. Observer lifetime / threading

- Production wiring: `VisionBridgePairingHandler.start()` — static-let guard
  (exactly-once, mirrors `CaptureLifecycle.configure`); the handler is retained
  by `productionHandler` static let, so the `[weak self]` observer block cannot
  outlive a deallocated handler. Idempotent re-pairing converges (pinned:
  `testIdempotentRePairing`, `testRePairingWithNewTokenReplacesOld`).
- Observer queue = nil → handling runs on the posting thread (main, from
  `.onOpenURL`). Store ops are synchronous UserDefaults/Keychain — no UI-thread
  hazard introduced; noted for P6-T1 if pairing is ever moved off-main.

## 7. Residual risks flagged (beyond P5-T3 scope)

- R1: scheme hijack at open time (P12-T2 universal links / one-time code).
- R2: pasteboard residue of the pairing URI (P12-T3 token rotation/expiry).
- R3: Session consumer bypass (P6-T1, §5 above).
- R4: `CaptureGatewayPolicy` (store-level) still allows arbitrary hostnames for
  the SettingsView manual path — manual entry is a deliberate user action with
  up-front validation, so this is by design; the pairing sink is the stricter
  surface. No change requested (P5-T2 owned, committed).

## Verdict

Pairing sink enforces the F-KN-4 contract within owned paths: strict host
allowlist (F-KN-2 decoded-value normalization), required host/port/token, static
UI-safe rejection reasons, token only through the P5-T2 secrets seam, zero token
in logs/errors/outcomes (unit-pinned + G4 runtime log-scan proof). Residual
design-level risks are assigned to P6-T1/P12-T2/P12-T3 with evidence.