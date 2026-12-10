# BLOCKED — P1-T3 (DAT lifecycle probe σε πραγματική συσκευή)

## (1) Ακριβές αίτημα / αιτία
Το P1-T3 απαιτεί απόδειξη ότι **registration + URL callback δουλεύουν σε πραγματική συσκευή**
(cold start, registration, callback `metaWearablesAction`, reconnect, error paths) σε
iPhone + Ray-Ban Meta Gen2 με registered Meta DAT app.

**Αιτία blocker:** Ο χρήστης (γκριλ 2026-12-08, καταγεγραμμένο ως DEV-3 στο
`docs/MERGE_DEVIATIONS.md`) όρισε ρητή policy: **«Για testing χρησιμοποιείς μόνο τα virtual
machines τα οποία έχουμε»** — απαγορεύεται το physical-device testing. Παρότι υπάρχει paired
φυσικό iPhone 16 Pro (devicectl: "iPhone Pro – John", available), **δεν υπάρχουν Ray-Ban Gen2
γυαλιά**, και η policy απαγορεύει κάθε physical probe. Χωρίς hardware + άδεια, το task δεν
μπορεί να επαληθευτεί κατά γράμμα → **BLOCKED, ποτέ ψευδές DONE** (plan §0.4).

## (2) Τι εκτελέστηκε αντί γι' αυτό (VM-only evidence, 2026-12-08)
Black-box simulator probe (μέθοδος != unit tests, άρα μετρά για G4):
- `xcrun simctl boot EAE185CF…` (iPhone 17, iOS 27.x) → install `R0llingApp.app` (build-sim, DAT 1.1.0) → exit 0
- `simctl launch com.personal.r0lling` → exit 0, PID 6166
- `simctl openurl "com.personal.r0lling://dat-callback?metaWearablesAction=registrationComplete"` → exit 0
- App **alive** μετά το callback (ίδιο PID, launchctl status 0) · **0 crash signatures** στα logs
- MetaDAT log: `DAT SDK configuration failed: WearablesError(rawValue: 4397700576)` —
  **caught & logged** (κενό ClientToken σε simulator· simulation-mode fallback by design,
  σύμφωνα με το contract στο R0llingApp.swift:13-20)
- Simulator shutdown μετά το probe (αρχική κατάσταση restoration)
- Πλήρες output: `docs/merge-evidence/P1-T3/g4-independent.log`
- Συμπληρωματικό: P1-T1 G4 launch check (screenshot `simulator-launch.png`, 0 matches
  `alreadyConfigured`, ακριβώς ένα configure log line) — `docs/merge-evidence/P1-T1/g4-independent.log`

**Τι δεν αποδείχθηκε:** πραγματικό registration round-trip με Meta AI, DAT callback από τα
γυαλιά, reconnect σε αποσύνδεση, error paths με πραγματικό SDK state. Αυτά απαιτούν hardware.

## (3) Προτεινόμενο επόμενο βήμα
1. **Όταν ο χρήστης εξουσιοδοτήσει physical testing και υπάρχουν Ray-Ban Gen2 + registered
   Meta DAT app:** εκτέλεση της DEV-16/DEV-03 procedure σε iPhone 16 Pro: cold start →
   «Σύνδεση Γυαλιών» → registration → callback round-trip (`metaWearablesAction`) → reconnect
   → error paths, με logs/screenshot ανά βήμα στο `docs/merge-evidence/P1-T3/`.
2. **VM-only εναλλακτική (προτεινόμενη εντός DEV-3):** το DAT 1.1.0 περιλαμβάνει bundled
   **MockDevice MCP server** (Python 3.8+ stdlib) που οδηγεί simulated device χωρίς φυσικά
   γυαλιά (CHANGELOG 1.1.0, ενότητα "Added"). Αξιοποίηση στο P3-T4/P10-T3 για
   registration/callback/error-path probes εντός VM policy — η αξιολόγησή του καταγράφηκε
   στο `docs/MERGE_DAT_1_1_0_NOTES.md` (P1-T2).
3. Μέχρι τότε: η γραμμή DEV-16 στο `docs/DEVICE_TESTS.md` μένει 🚫 BLOCKED με το VM evidence
   παραπάνω.
## (4) Addendum 2026-12-10 — code parity verified + owner hardware available
- **Code parity:** `RollingCaptureKit/DAT/RayBanManager.swift` is a strict superset of the
  read-only oracle `vision-bridge/ios/ClaudeVision/Services/RayBanManager.swift` — all 13 oracle
  functions present (configure, start, stop, register, reconnectRegistration, captureHighResPhoto,
  consumeFrame, downscale, cleanup, startMonitoringRegistration, openGlassesAppUpdate,
  applyDeviceTelemetry, applyRegistrationState) PLUS `requestCameraPermission`, plus extra
  structured DAT telemetry (linkState / chargingState / hingeState / donState / thermalLevel /
  cameraPermissionStatus). **Nothing left to port; the live path matches/exceeds Vision Bridge.**
- **Owner hardware:** as of 2026-12-10 the owner HAS real Ray-Ban Meta Gen2 devices in hand,
  superseding the earlier "no glasses present" note.
- **Remaining:** real-hardware verification is a **user-side** action (build with the Meta
  Wearables DAT package + run on device; the live adapter activates when DAT is available). The
  agent environment stays VM-only per DEV-3, so no hardware probe is executed here.
