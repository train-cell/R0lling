# MERGE FAULT MATRIX — ROLLING-VISION-MERGE · P10-T2

> Συμπεριφορά του merged stack κάτω από συνθήκες αποτυχίας (plan §8 P10-T2).
> Μέθοδος ανά σενάριο: (a) υπάρχοντα unit/probe tests που_pin-αρον τη συμπεριφορά — επανεκτελέστηκαν,
> (b) ΝΕΑ standalone probes στο `docs/merge-evidence/P10-T2/` (swiftc + libR0lling.a/libRollingCaptureKit.a,
> P7-T4 pattern), (c) black-box κατά disposable bridge/mock Hermes (:18801–:18803, dummy tokens, R14 — ποτέ :18790),
> (d) BLOCKED-with-substitution για hardware-only πλεύρες (DEV-3 VM-only — ποτέ ψευδές pass).
> Κάθε γραμμή: injection method → observed behavior (typed error/state, no crash, no data loss) → recovery path → verdict.
> Ημερομηνία εκτέλεσης: 2026-12-09 · tree @ `1ccb8f3` (merge/vision-bridge) · suite baseline 870/870 (P10-T1, ίδιο tree).

**Verdict legend:** `PASS` = πλήρως εκτελέστηκε στο VM με passing evidence · `BLOCKED-substituted` =
hardware-only σενάριο (DEV-3 «user policy: VM-only testing») — το software fault-handling επιβεβαιώθηκε
με τεκμηριωμένο VM substitute, το φυσικό κομμάτι παραπέμπεται στο P10-T3 device matrix.
**Κανένα crash / κανένα data loss σε NONE από τα 17 σενάρια** (G3 acceptance).

---

## 1. Bridge down

- **Owning code:** `ReconnectBackoff` (capped schedule 2/4/8/15/30s, «never gives up» — `Transport/ReconnectBackoff.swift`) · `ClaudeBridge.attemptReconnect` (offline pause) · client typed failure on connect.
- **Injection:** (black-box) TCP connect σε dead port :18999 · **SIGKILL του bridge process mid-session** (real OS process via `p10t2-bridge-launcher.py`, dummy token) · restart στο ίδιο port. (tests) `TransportResilienceTests` scenario A: offline pause, capped backoff no-tight-loop, recovery resets counter.
- **Observed:** dead port → typed `ConnectionRefused` (client-side, no crash). SIGKILL mid-session → process dead, ECONNREFUSED while down. Backoff schedule deterministic (2,4,8,15,30 capped), exactly one pending retry per loss, stale retries no-op.
- **Recovery:** restart στο ίδιο port → reconnect + functional session (`status:connected`). Offline→online transition forces fresh connect, counter reset.
- **Verdict:** **PASS** — evidence: `probe-blackbox.log` (28/28), `g3-batch1.log` (TransportResilienceTests 21/21).

## 2. WS drop mid-utterance

- **Owning code:** transport generation guards (stale events dropped — `TransportResilienceTests` scenario B/E) · bridge `_cancel_active_turn`/barge-in (`server.py:1089`) · orphaned turn completes without client.
- **Injection:** (black-box) client disconnects ενώ turn σε εγρήγορση (slow-Hermes stub :18802 κρατά το turn in-flight· `thinking` frame επιβεβαιώνει έναρξη). (tests) rapid-fire disconnect ×5, cancel/reset frames under load, deinit during backoff.
- **Observed:** bridge επιβιώνει: new WS session connects, `/health` 200, orphaned turn ολοκληρώνεται καθαρά (~6s), process alive throughout. Stale events από superseded sessions δεν φτάνουν σε callbacks, δεν schedule-άρουν reconnect. Rapid disconnect idempotent (no zombie reconnect).
- **Recovery:** αυτόματη — new session αμέσως λειτουργική· pending retry after cancel no-ops.
- **Verdict:** **PASS** — evidence: `probe-blackbox.log`, `g3-batch1.log` (scenarios B/E/F). *Substitution note:* public `ws.close()` αντί hard TCP abort — ο bridge disconnect path είναι ίδιος (`async for` exit → finally discard).

## 3. Token expired

- **Owning code:** `VisionBridgeAuthError.tokenRejected` → typed error, **NO retry loop** (P5-T4) · bridge: 401 pre-upgrade (`server.py:542-570`) + bounded per-IP rate limit (12 failures/60s → 429).
- **Injection:** (black-box) wrong token σε `/activity` + `/ws` handshake · 12+ wrong attempts. (tests) scenario C: typed auth error, no backoff entry, dedup per generation, stale-after-manual-disconnect ignored, token-free error message, `/activity` probe URL derivation, rotation recovery.
- **Observed:** 401 `{"error":"unauthorized"}` pre-upgrade (URLSession surfacing -1011 → production confirms via authenticated `/activity` probe — R9 log P5-T4). Typed `VisionBridgeAuthError.tokenRejected` surfacing, zero reconnect scheduling, session torn down (no zombie). Rate limit: μετά το bound, **και το σωστό token** ← 429 (bounded brute-force). Error messages static, token-free (R7).
- **Recovery:** token rotation via store seam → fresh connect με το new Bearer token (rejection ≠ persistent lock). Manual disconnect wins over rotation.
- **Verdict:** **PASS** — evidence: `probe-blackbox.log`, `g3-batch1.log` (scenario C 6/6), G4.1 fresh re-run 6/6 exit 0.

## 4. Disk full

- **Owning code:** `MediaStorageService.saveMediaFile` free-space precheck (injectable `availableFreeDiskSpaceProvider`) → `MediaApothikeusiError.anepikisXoros(diathesima:apaitoumena:)` typed · 50 MiB floor (`ELAXISTOS_ELEUTHEROS_XOROS_BYTES`) · `MediaImportPreflight` (2 copies για Photos).
- **Injection:** (probe) simulated volume με 1 KiB free · payload 1 MB. (tests) `MediaStorageTests` capacity pins, `BackupRestoreTests` anepikisXoros pins.
- **Observed:** typed `anepikisXoros` με ακριβή diathesima=1024 και apaitoumena ≥ payload+50MiB. **Κανένα partial file** στον Photos φάκελο. Oversized journal → code 4, προηγούμενη εγγραφή διατηρείται (`JournalStorageTests`).
- **Recovery:** με επαρκή χώρο η εγγραφή πετυχαίνει (recovery check στο probe).
- **Verdict:** **PASS** — evidence: `probe-persistence.log` (15/15), `g3-batch2.log` (MediaStorageTests 17/17, JournalStorageTests 14/14).

## 5. Permission denied

- **Owning code:** `MediaStorageService` write path → `MediaApothikeusiError.egrafiApetixe` typed wrap · raw POSIX/Cocoa errors propagates (no crash) · `GlassesTelemetryMapping.permissionDisplay` denial copy («Camera permission denied. Grant in Meta AI app.» — ποτέ fake "granted", nil = «not verified»).
- **Injection:** (probe) read-only base directory (0o500) · read-only media dir. (tests) TelemetryMapping permissionDisplay pins.
- **Observed:** ro base → typed NSCocoaErrorDomain/POSIX throw, nothing written. Ro dir → wrapped `egrafiApetixe`. Denial mapping always visible+honest, zero traps στο pure layer.
- **Recovery:** restore permissions → writes ξαναπετυχαίνουν (recovery check).
- **Verdict:** **PASS** (storage-level, πλήρως VM) — hardware TCC prompt flow (iOS camera/mic denial dialog) BLOCKED-substituted per DEV-3 → P10-T3. Evidence: `probe-persistence.log`, `g3-batch1.log` (TelemetryMappingTests 23/23).

## 6. Camera busy

- **Owning code:** `CameraManager.start()` → `CameraError.noCameraAvailable` typed throw όταν device μη διαθέσιμο (συμπεριλαμβανομένου contention). `CaptureSourceCoordinator.activate`: start error → **known idle state** (`activeSourceType == nil`), error propagates, retry succeeds.
- **Injection:** (tests) fake sources που throw στο start · unregistered source · double-activate · teardown-incomplete. (hardware) πραγματικό contention με άλλη app — **BLOCKED**.
- **Observed:** failed switch αφήνει known-idle state (κανένα source active), error propagates typed, retry succeeds. Teardown incomplete → αρνείται δεύτερο session (no zombie). Start error στο FrameSource → source μένει stopped.
- **Recovery:** retry μετά από failure πετυχαίνει (pinned).
- **Verdict:** **BLOCKED-substituted** (hardware contention slice, DEV-3) — VM substitute: `CameraSourceSwitchingTests` 14/14 + `FrameSourceContractTests` 9/9 (`g3-batch2.log`). Physical slice → P10-T3.

## 7. Glasses disconnect mid-clip

- **Owning code:** FrameSource contract (`stop` → disconnected, **retains last frame**) · `RayBanManager` errorPublisher/stream.errorPublisher → `DATStreamErrorKind` discriminated copy (`deviceNotConnected`: «Glasses disconnected. Reconnect them in the Meta AI app.») · `connectionStatus = .disconnected`.
- **Injection:** (tests) stop中途, start error propagation, error status never-connected. (hardware) πραγματικό Bluetooth disconnect mid-clip — **BLOCKED**.
- **Observed:** stop → disconnected state με last frame retained (no frame loss για το τρέχον clip) · start error propagates, source stopped · error status never reports connected · StreamError copy discriminated (όχι raw localizedDescription).
- **Recovery:** reconnect flow via Meta AI app copy; source restart idempotent.
- **Verdict:** **BLOCKED-substituted** (hardware slice, DEV-3) — VM substitute: `FrameSourceContractTests` 9/9 + TelemetryMapping streamError pins (`g3-batch1/batch2.log`); fake-source probe pattern P3-T1/T2. Physical slice → P10-T3.

## 8. Low battery / thermal

- **Owning code:** `TelemetryMapping.thermalDisplay` (8 επιπεδα unknown→shutdown) · `batteryDisplay` (≤20% warning, **nil hidden-with-reason — never fabricate a percent**) · `streamErrorDisplay` thermalHot/batteryLow/peakPowerLimit discriminated copy · `thermalWarningText` single source of truth (RayBanManager parity).
- **Injection:** (tests) όλα τα thermal/battery states μέσω pure mapping. (hardware) πραγματικά glasses battery/thermal — **BLOCKED**.
- **Observed:** κάθε thermal level → διακριτό label + severity escalation (moderate=warning, critical/emergency/shutdown=critical) · battery nil → hidden με γραπτό λόγο (no fabricated %) · ≤20% warning (VB precedent) · thermalHot → «Glasses are too hot to stream. Let them cool down.» (critical) · batteryLow → charge-before-resume copy · peakPowerLimit → device-protection pause copy. DeviceSessionError (thermalCritical κ.ά.) ΟΧΙ συγχέεται με StreamError (§5.2 divergence respected).
- **Recovery:** mapping layer pure — καμία state δεν_crash-άρει· nil degrade graceful.
- **Verdict:** **BLOCKED-substituted** (hardware slice, DEV-3) — VM substitute: `TelemetryMappingTests` 23/23 (`g3-batch1.log`). Physical slice → P10-T3/P10-T4 (thermal/battery metrics).

## 9. Background / lock

- **Owning code:** `AudioSessionManager` interruption state machine (began → interrupted, no session calls · ended+shouldResume → re-apply profile · ended-without-resume → neutralize claim, F-P4T3-3) · `R0llingFileProtection` = `completeUntilFirstUserAuthentication` (journal/media OS-encrypted rest until first unlock).
- **Injection:** (tests) interruption began/ended/races, activation-during-interruption, media-services reset. (hardware) φυσικό lock/background switch — **BLOCKED**.
- **Observed:** interruption began ενώ active → μηδέν session calls · resume re-applies ACTIVE profile (όχι voice-chat) · ended-without-began no-op · activation during interruption preserves pending resume (F-P2 pinned) · deactive during interruption clears pending · media-services reset clears stale claim (F-P1 pinned) · reactivation after non-resumed interruption recovers (F-P3 pinned). File protection pins: journal/media use DataProtectionUntilFirstUserAuthentication.
- **Recovery:** resume path re-activates πλήρως· reset → deactivate → recover fully (pinned).
- **Verdict:** **BLOCKED-substituted** (physical slice, DEV-3) — VM substitute: `AudioSessionTests` 16/16 (`g3-batch2.log`) + protection pins `JournalStorageTests`/`MediaStorageTests`. Physical slice → P10-T3.

## 10. Wi-Fi ↔ Tailscale ↔ offline

- **Owning code:** `applyNetworkRecovery` extracted seam (supersession, backoff reset, stale-retry cancel) · `effectiveUseTLS` (ts.net → wss:443) · offline pause (`networkSatisfied` guard).
- **Injection:** (tests) network transition mid-session, loss-then-switch race, gateway coordinate change (host/port → ts.net), offline drop + recovery.
- **Observed:** switch mid-session supersession: stale events (message+failure) από parked handler dropping, zero callbacks, zero reconnect scheduling · loss-then-switch race → ΑΚΡΙΒΩΣ ένα fresh connect (no storm) · gateway change → wss + new host, port 443 default omission correct · offline → reconnects PAUSE (no tight loop), network return → fresh connect + counter reset. Non-connection config changes ΔΕΝ churn the socket.
- **Recovery:** transition-driven fresh connect; stale pending retry no-ops via token re-check.
- **Verdict:** **PASS** — evidence: `g3-batch1.log` (scenarios A/B/D 21/21 suite).

## 11. Corrupted journal JSON

- **Owning code:** `JSONFileStorageService.ensureLoaded` (:45-78) — unparseable file → `NSError(R0lling.Journal, code 2)` «Η εγγραφή αποκλείστηκε για προστασία των δεδομένων» · bad schema/duplicate IDs → code 1 (wrapped作为 underlying) · oversize → code 4.
- **Injection:** (probe) garbage bytes στο journal.json · valid JSON με schemaVersion 99. (tests) oversize rejection pins.
- **Observed:** garbage → saveEntry AND getAllEntries blocked με typed code 2, **file bytes UNCHANGED** (fail-closed, data protected). Bad schema → code 2 wrapping underlying code 1 (η code-1 throw发生在 within the do-block → outer catch rewraps — actual shape documented στο probe). Oversize → code 4, previous write preserved.
- **Recovery:** corrupted file παραμένει άθικτο για external recovery· clean path accepts writes (recovery check στο probe).
- **Verdict:** **PASS** — evidence: `probe-persistence.log` (15/15), `g3-batch2.log` (JournalStorageTests 14/14).

## 12. Corrupted backup

- **Owning code:** `BackupRestoreEngine` fail-closed (typed errors, target untouched) · manifest v1 byteSize checks.
- **Injection:** (tests) corrupted manifest variants · truncated/zero-byte/directory-at-media-path. (prior probe) P7-T4 26/26 two-process stage→verify.
- **Observed:** corrupted manifest → typed error, **pre-seeded target data UNTOUCHED**, no leftovers · truncated bundled media → typed error, no silent loss · zero-byte → fail-closed without overwrite · directory-at-media-path → rejected. Stale backup δεν overwrite existing entries.
- **Recovery:** fail-closed = target remains valid; clean bundle restores byte-identical (P7-T4 round-trip pins).
- **Verdict:** **PASS** — evidence: `g3-batch2.log` (BackupCorruptionRoundTripTests 9/9), G4.2 fresh re-run 9/9 exit 0; P7-T4 probe 26/26 (cited, `docs/merge-evidence/P7-T4/g4-independent.log`). *Scope limit (documented στο P7-T4):* manifest v1 lacks per-file content hashes → same-size content corruption inside a bundle undetectable by design.

## 13. TTS failure

- **Owning code:** `TTSPipeline` ordering: bridge Chatterbox audio → Apple device voice → text-only. Empty audio NEVER played (`TTSPipelineError.emptyAudio`) · player failure falls back (όχι silent fake success) · cancellation stays silent.
- **Injection:** (probe) failing fetcher, empty fetcher, throwing player, unavailable device speaker, failing synthesis provider. (black-box) bridge με audio worker unavailable → reply ΧΩΡΙΣ audio_url. (tests) SpeechPipelineTests TTS ordering pins.
- **Observed:** fetch failure → deviceVoiceSpoken (player never played — no fake audio) · total failure → textOnly · empty audio → device fallback, zero plays · player throw → deviceVoiceSpoken (όχι silent success) · speaker unavailable → textOnly · synthesis failure → device fallback. Black-box: degraded bridge reply carries NO audio_url (iOS fallback path). Healthy path still bridgeAudioPlayed.
- **Recovery:** cascading fallback always terminates in text — never silent, never fake audio.
- **Verdict:** **PASS** — evidence: `probe-speech.log` (15/15), `g3-batch1.log` (SpeechPipelineTests 25/25), `probe-blackbox.log`.

## 14. STT failure

- **Owning code:** `ServerSTTPipeline.classify` (:106-180) — throws/timeout/empty → `.fallbackRequired(reason)` (transportFailed/timedOut/emptyTranscript) → Apple on-device fallback. Never fabricates a transcript. Bridge: `/transcribe` 503 «local STT worker unavailable» όταν worker runtime missing.
- **Injection:** (probe) throwing client, unconfigured client, empty-transcript client. (black-box) /transcribe με dummy audio, worker unavailable. (tests) SpeechPipelineTests + AIFailureBehavior STT routing pins.
- **Observed:** transport failure → fallbackRequired(transportFailed) · unconfigured → fallback (no fabrication) · empty/whitespace transcript → fallbackRequired(emptyTranscript) · bridge 503 typed. Healthy client → transcript delivered (fault probes δεν έσπασαν το success path). Client-side: `ServerSTTPipeline` maps bridge 503/httpStatus/invalidPayload/serverReported → same fallback trigger.
- **Recovery:** SpeechManager maps .fallbackRequired → startAppleOnDeviceSTT() (source-level routing pinned).
- **Verdict:** **PASS** — evidence: `probe-speech.log`, `g3-batch1.log`, `g3-batch3.log` (AIFailureBehavior 24/24), `probe-blackbox.log`, `g3-pytest.log` (10/10).

## 15. Clock change (time capsule)

- **Owning code:** `TimeCapsuleEngine.findTimeCapsuleEntries(today:allEntries:displayTimeZone:)` — PURE calendar function: entry day/month/year στο TZ της εγγραφής, «σήμερα» στο injected `today` + displayTimeZone. **Διαβάζει το system clock ποτέ** → clock changes enter via injection.
- **Injection:** (probe) injected «today» values: normal, BACKWARD (2025-12-09), FORWARD (2028-12-09), DST boundary (Athens 2026-03-30), empty input. *Δεν υπάρχει υπάρχον unit test για το engine (gap) — το probe είναι το evidence· Tests/** read-only per dispatch.*
- **Observed:** normal → 1y+2y+1m+2m memories, sorted newest-first, correct yearsAgo/monthsAgo labels. Clock BACKWARD → future-dated entries ΔΕΝ surface, no negative ages (all yearsAgo ≥ 0). Clock FORWARD → correct anniversaries (3y/4y), month-anchors other years excluded. DST boundary → anniversary found, no crash. Empty → empty array.
- **Recovery:** N/A — pure function, stateless; clock correction simply yields different (correct) injection values.
- **Verdict:** **PASS** — evidence: `probe-timecapsule.log` (12/12), G4.4 fresh recompile+run exit 0.

## 16. Hermes down

- **Owning code:** bridge `_run_turn` (:1120-1245): `asyncio.TimeoutError` → «Το Hermes άργησε να απαντήσει. Δοκίμασε ξανά.» · `Exception` (connection refused κ.ά.) → «Υπήρξε ένα πρόβλημα σύνδεσης με το Hermes. Δοκίμασε ξανά σε λίγο.» · empty reply → «Δεν πήρα απάντηση…». Client-side: `AIFailureBehaviorTests` voice routing bridge-down → typed error, NOT fabrication.
- **Injection:** (black-box) bridge process με hermes-url → dead port :9 (instant refusal), dummy hermes_key. (tests) AIFailureBehavior bridge-down routing.
- **Observed:** graceful typed reply frame με connection-problem copy — **no crash, no silence, no fabricated answer**. Reply carries NO audio_url (TTS skipped — worker unavailable). `/health` 200 με hermes status field. Bridge process alive μετά το failed turn. Client side: typed error state, never pseudo-data (instinct 72 parity).
- **Recovery:** bridge παραμένει healthy → επόμενο turn après Hermes restoration πετυχαίνει (turn isolation pinned: `_active_turns` cleanup in finally).
- **Verdict:** **PASS** — evidence: `probe-blackbox.log`, `g3-batch3.log` (24/24), `g3-pytest.log` (10/10).

## 17. Slow network

- **Owning code:** `ServerSTTPipeline.withTimeout` client bound (default 20s; server worker bounded 45s — client fails over EARLIER) · `HTTPBridgeSTTClient.timeoutInterval` 45s · bridge `hermes_timeout` 70s + `ClientTimeout(connect=5, sock_read=35)` · retry policy bounded capped-exponential (P8-T4).
- **Injection:** (probe) hanging STT client (10s sleep) με 0.3s bound. (tests) timeout classification + retry policy bounds.
- **Observed:** hanging client → `.fallbackRequired(.timedOut)` σε **0.32s** (bound respected, loser task cancelled — race hygiene pinned). Retry policy: production bounded, backoff capped exponential, retryable statuses only, non-retryable fails fast. Hermes slow → 70s hard total timeout → typed «άργησε» reply (bridge side, scenario 16 path).
- **Recovery:** timeout → Apple on-device STT fallback (same trigger as failure); retries bounded → typed `retryExhausted`/`httpRejected`, never infinite loop.
- **Verdict:** **PASS** — evidence: `probe-speech.log`, `g3-batch1.log`, `g3-batch3.log` (RetryPolicy pins).

---

## Summary table

| # | Σενάριο | Verdict | Primary evidence (docs/merge-evidence/P10-T2/) |
|---|---------|---------|-----------------------------------------------|
| 1 | Bridge down | PASS | probe-blackbox.log · g3-batch1.log |
| 2 | WS drop mid-utterance | PASS | probe-blackbox.log · g3-batch1.log |
| 3 | Token expired | PASS | probe-blackbox.log · g3-batch1.log (C 6/6) · g4-independent.log |
| 4 | Disk full | PASS | probe-persistence.log · g3-batch2.log |
| 5 | Permission denied | PASS (TCC slice → P10-T3, DEV-3) | probe-persistence.log · g3-batch1.log |
| 6 | Camera busy | BLOCKED-substituted (DEV-3) | g3-batch2.log (Camera 14/14 + FrameSource 9/9) |
| 7 | Glasses disconnect mid-clip | BLOCKED-substituted (DEV-3) | g3-batch2.log · g3-batch1.log |
| 8 | Low battery/thermal | BLOCKED-substituted (DEV-3) | g3-batch1.log (TelemetryMapping 23/23) |
| 9 | Background/lock | BLOCKED-substituted (DEV-3) | g3-batch2.log (AudioSession 16/16) |
| 10 | Wi-Fi↔Tailscale↔offline | PASS | g3-batch1.log (A/B/D) |
| 11 | Corrupted journal JSON | PASS | probe-persistence.log · g3-batch2.log |
| 12 | Corrupted backup | PASS | g3-batch2.log (9/9) · g4-independent.log · P7-T4 probe |
| 13 | TTS failure | PASS | probe-speech.log · g3-batch1.log · probe-blackbox.log |
| 14 | STT failure | PASS | probe-speech.log · g3-batch3.log · probe-blackbox.log |
| 15 | Clock change (time capsule) | PASS | probe-timecapsule.log · g4-independent.log |
| 16 | Hermes down | PASS | probe-blackbox.log · g3-batch3.log · g3-pytest.log |
| 17 | Slow network | PASS | probe-speech.log · g3-batch3.log |

**13 PASS · 4 BLOCKED-substituted (DEV-3 hardware slices, VM substitutes documented) · 0 FAIL · 0 crashes · 0 data loss.**

## Cross-cutting observations

- **Typed errors everywhere:** κάθε fault path surfacing typed error/state (NSError domains `R0lling.Journal`/Cocoa/POSIX, `MediaApothikeusiError`, `VisionBridgeAuthError`, `ServerSTTFallbackReason`, `TTSPipelineError`, AI codes 7001-7205) — κανένα bare crash, κανένα silent fake success.
- **Fail-closed persistence:** corrupted journal/backup.block writes με target άθικτο· disk-full precheck με 50MiB floor· permission errors wrapped, ποτέ partial data.
- **No fabrication:** STT/TTS/AI failure paths fallback ή typed error — ποτέ pseudo-transcript/pseudo-audio/pseudo-answer (instinct 72 parity).
- **Bounded everything:** reconnect backoff capped (30s), auth rate limit 12/60s, STT client 20s < server 45s, Hermes 70s total, retries bounded capped-exponential.
- **Generation guards:** superseded/cancelled sessions drop stale events, cancel pending retries, no zombie connects (P5-T4 pins).

## Probes & drivers (this task)

| File | Purpose | Result |
|------|---------|--------|
| `p10t2-persistence-faults.swift` | corrupted journal JSON · disk full · permission denied (public API, no XCTest) | 15/15 PASS, exit 0 |
| `p10t2-timecapsule-clock.swift` | clock change forward/backward/DST (no existing unit tests — gap documented) | 12/12 PASS, exit 0 |
| `p10t2-speech-faults.swift` | STT failure · slow network timeout · TTS failure chain | 15/15 PASS, exit 0 |
| `p10t2-bridge-blackbox.py` + `p10t2-bridge-launcher.py` | disposable bridge processes (:18801/:18803, dummy tokens, R14) · token 401/429 · Hermes down · STT 503 · TTS skip · WS drop mid-turn · SIGKILL bridge-down + recovery | 28/28 PASS, exit 0 |

Compile pattern (P7-T4): `xcrun swiftc -sdk $(xcrun --show-sdk-path) -target arm64-apple-macos14.0 -I .build-p10t2/out/Products/Debug <probe> .build-p10t2/debug/libR0lling.a .build-p10t2/debug/libRollingCaptureKit.a -o <bin>`.

## Hardware slices deferred to P10-T3 (DEV-3)

Real glasses Bluetooth disconnect mid-clip · real glasses low-battery/thermal states · physical background/lock · real camera contention (another app holding the device) · iOS TCC permission-denial prompt flow. Κάθε ένα έχει VM substitute τεκμηριωμένο παραπάνω + το software fault-handling του επιβεβαιώθηκε· τα φυσικά σενάρια εκτελούνται στο P10-T3 device matrix (Xcode + Device Hub) με screenshot/log ανά γραμμή.