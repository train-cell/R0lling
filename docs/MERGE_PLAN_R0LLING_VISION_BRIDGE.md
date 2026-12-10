# ROLLING-VISION-MERGE — Master Execution Goal

**Goal ID:** `ROLLING-VISION-MERGE`
**Τύπος:** Συνεχόμενο, φασικό execution goal για local agent (orchestrator + sub-agents)
**Ημερομηνία σύνταξης:** 2026-12-08
**Ρίζα repo:** `~/antigarvity/R0lling`
**Πηγή capture:** `~/vision-bridge`
**Κατάσταση:** PLAN ONLY — καμία υλοποίηση δεν έχει εκτελεστεί από αυτό το έγγραφο.

> Το παρόν είναι το **single source of truth** του goal. Ο orchestrator εκτελεί τις φάσεις με τη σειρά· κάθε task είναι αυτόνομη, επαληθεύσιμη μονάδα. Καμία παράβλεψη φάσης, κανένα «θα το δούμε μετά» χωρίς καταγραφή στο ledger.

---

## 0. Πώς να χρησιμοποιηθεί το έγγραφο

1. Διάβασε §1–§7 πριν αγγίξεις κώδικα.
2. Εκτέλεσε τις φάσεις `P0 → P13` με τη σειρά. Μέσα σε φάση, τήρησε τα `Depends`.
3. Κάθε task ανοίγει φάκελο evidence (`docs/merge-evidence/<TASK-ID>/`) **πριν** ξεκινήσει και κλείνει μόνο με όλα τα gates.
4. Αν κάτι δεν μπορεί να επαληθευτεί (π.χ. λείπει iPhone/γυαλιά), το task γίνεται `BLOCKED` με αιτία και evidence· **ποτέ** δεν δηλώνεται `DONE`.
5. Καμία αλλαγή scope χωρίς απόφαση χρήστη. Απόκλιση από το πλάνο = καταγραφή στο `docs/MERGE_DEVIATIONS.md`.
6. Χρησιμοποίησε τα HQ skills (SKILL.md files στο `~/.claude/skills`) για το κάθε βήμα, για τον εαυτό σου και για κάθε sub-agent.
7. **Δεν κάνεις push.** Ούτε ο orchestrator ούτε sub-agent. Όλα τα commits μένουν τοπικά.

---

## 1. Στόχος και δεσμευτικές αποφάσεις

**Στόχος:** Μία open-source εφαρμογή με όνομα **Rolling** και το ίδιο εικονίδιο, που ενσωματώνει **όλα** τα features των R0lling και Vision Bridge:

- **R0lling:** journal, Fitness, Health, AI, Obsidian, backup/restore, encrypted stores, rolling clips, Studio, Vault, executive utilities, game, glasses simulation.
- **Vision Bridge:** πραγματικό Ray-Ban DAT capture, iPhone camera, STT/TTS, assistant session, pairing, Python bridge server, code detection.

**Δεσμευτικές αποφάσεις χρήστη:**

| # | Απόφαση |
|---|---|
| D1 | Όνομα **Rolling**, ίδιο εικονίδιο. |
| D2 | Public repo `train-cell/R0lling` (open source). Το «local-only» του Vision Bridge αίρεται ρητά. |
| D3 | Βάση το R0lling package· το capture μπαίνει σε νέο `RollingCaptureKit` target. |
| D4 | **Κανένα feature δεν χάνεται.** Simulation/mock μένουν ως fallback. |
| D5 | Όλα τα commits τοπικά. Καμία αποστολή σε remote χωρίς ρητή, συγκεκριμένη εξουσιοδότηση. |
| D6 | Υποχρεωτικά HQ skills σε orchestrator και sub-agents. |
| D7 | TDD + unit tests, και μετά ανεξάρτητος έλεγχος που δεν βασίζεται στα unit tests. |
| D8 | **Κανένα από τα δύο αρχικά repos/projects δεν διαγράφεται ποτέ.** Μένουν μόνιμα ως reference oracle για συνεχή parity έλεγχο. |
| D9 | Το UI πρέπει να επαληθεύεται λειτουργικά με Xcode και Device Hub, και το backend λειτουργικά στο runtime· όχι μόνο με tests. |
| D10 | Επειδή η εφαρμογή γίνεται open source, πριν από οποιοδήποτε μελλοντικό push απαιτείται leak gate. Προς το παρόν όλα παραμένουν τοπικά. |

---

## 2. Hard rules (ΑΔΙΑΠΡΑΓΜΑΤΕΥΤΑ)

| ID | Κανόνας |
|---|---|
| **R1** | **NO PUSH.** Απαγορεύονται `git push`, `gh pr create`, tags, releases, GitHub API mutations, deploy, publish. Branch: `merge/vision-bridge`. Όλα τα commits τοπικά. Εξαίρεση μόνο με ρητή εξουσιοδότηση χρήστη για συγκεκριμένη ενέργεια. |
| **R2** | **HQ SKILLS.** Πριν από κάθε task, orchestrator και sub-agent φορτώνουν τα ισχύοντα HQ skills από το HQ catalog (`~/.claude/skills`). Καμία εργασία χωρίς δηλωμένο skill set στο handoff. |
| **R3** | **TDD.** Κανένα behavior change χωρίς πρώτα αποτυχημένο test (Red) → ελάχιστη υλοποίηση (Green) → refactor. Καθαρές μετακινήσεις αρχείων ξεκινούν με characterization tests. |
| **R4** | **UNIT TESTS ≠ ΑΠΟΔΕΙΞΗ.** Μετά το πράσινο unit suite απαιτείται ανεξάρτητη επαλήθευση με άλλη μέθοδο (black-box, e2e, device, fault injection, fuzz, manual, adversarial review). |
| **R5** | **ΕΝΑΣ OWNER.** Ένα αρχείο γράφεται από έναν agent τη φορά. Παράλληλοι agents δουλεύουν σε ασύγκρουστα paths ή σε αντίγραφα. |
| **R6** | **EVIDENCE OR IT DIDN'T HAPPEN.** Κανένα `DONE` χωρίς αποθηκευμένο output, log, screenshot ή report. |
| **R7** | **ΜΗΔΕΝ ΜΥΣΤΙΚΑ.** Ποτέ token, keys, `.env`, προσωπικά δεδομένα σε repo, logs ή commit messages. |
| **R8** | **ΚΑΝΕΝΑ FEATURE ΔΕΝ ΧΑΝΕΤΑΙ.** Πριν από κάθε αφαίρεση/migration ελέγχεται το feature inventory. |
| **R9** | **ZERO GUESSING.** Πρώτα logs/traceback/grep/αναπαραγωγή → απόδειξη → διόρθωση. |
| **R10** | **ΜΗΔΕΝ ΔΙΑΓΡΑΦΕΣ.** Κανένα από τα δύο αρχικά repos/projects (`R0lling`, `vision-bridge`) δεν διαγράφεται, αρχειοθετείται ή τροποποιείται χωρίς ρητή εντολή. Μένουν μόνιμα ως read-only reference oracle. User αρχεία επίσης ανέπαφα. |
| **R11** | **STOP ON BLOCKER.** Μετά από 3 αποτυχημένες διορθωτικές επαναλήψεις ή εξωτερικό blocker: σταμάτα, γράψε evidence + επόμενο βήμα. Όχι ατέρμονο retry. |
| **R12** | **NO SCOPE CREEP.** Μηδέν άσχετα refactors/cleanup μέσα σε task. |
| **R13** | **SEPARATION OF DUTIES.** Ο red team / pentester δεν διορθώνει τα δικά του findings· η διόρθωση γίνεται από άλλον agent και επανελέγχεται από τον αρχικό. |
| **R14** | **LOCAL TEST INSTANCES ONLY.** Κάθε επίθεση/DoS test γίνεται σε disposable αντίγραφο (άλλο port, test token), ποτέ στο τρέχον live bridge (:18790). |
| **R15** | **PARITY ORACLE.** Μετά από κάθε task/φάση γίνεται parity sweep: σύγκριση του merged repo με τα δύο αρχικά repos (read-only) και ενημέρωση του do list (`docs/MERGE_FEATURE_INVENTORY.md`). Καμία φάση δεν κλείνει με ανοιχτό parity gap. |
| **R16** | **UI & BACKEND FUNCTIONAL.** Το UI ελέγχεται λειτουργικά σε Xcode/Device Hub (πραγματικό tap flow, όχι μόνο compile) και το backend εκτελείται και δοκιμάζεται στο runtime (bridge up, WS, upload, STT/TTS). |
| **R17** | **LEAK GATE.** Πριν από κάθε μελλοντικό push/δημοσίευση: secret scan, personal-data scan (IPs, hostnames, paths, tokens, vault contents, screenshots), history scan και ρητή έγκριση χρήστη. Χωρίς gate δεν γίνεται push. |

---

## 3. Τεχνικοί περιορισμοί

| Περιορισμός | Τιμή / κανόνας |
|---|---|
| Platforms | iOS 17.2+, macOS 14 (tests) |
| Swift | tools 6.3, language mode v5, `StrictConcurrency` |
| Meta DAT | **μία** version, `exact: 1.1.0` |
| Bundle ID | `com.personal.r0lling` |
| DAT URL scheme | `com.personal.r0lling`· pairing scheme `visionbridge://pair` |
| AI | Hermes gateway κύριο path· Direct API option |
| Audio | ένας owner της `AVAudioSession` ανά στιγμή |
| DAT lifecycle | ένα `Wearables.configure()` και ένα `handleUrl` |
| Mυστικά | Keychain / περιβάλλον, ποτέ repo |
| Ιστορικό | `git mv` όπου γίνεται |
| Git | μόνο local commits στο `merge/vision-bridge` (R1) |

---

## 4. Target architecture

```
Apps/R0llingApp/                     # thin host: Info.plist, entitlements, XcodeGen
└── depends on R0lling
    │
Sources/R0lling/                   # product core (υπάρχον)
├── App/ (AppState, MainTabView, lifecycle delegation)
├── UI/ (Today, Journal, Fitness, Health, Assistant, Settings…)
├── Core/ (Models, HealthKit, encrypted stores…)
├── Persistence/ (journal, media, backup)
├── AI/ (AIRouter, Hermes, Direct, PII redaction)
├── Obsidian/, Buffer/, Glasses/ (adapter προς CaptureKit)
└── depends on RollingCaptureKit
    │
Sources/RollingCaptureKit/         # ΝΕΟ: από vision-bridge/ios
├── DAT/ (RayBanManager, FrameSource, CaptureLifecycle)
├── Camera/ (CameraManager, code detection)
├── Audio/ (AudioSessionManager, SpeechManager)
├── Transport/ (VisionBridgeClient από ClaudeBridge)
├── Session/ (CaptureSessionViewModel από SessionViewModel)
├── Modes/ (VisionMode, ModeManager)
├── Configuration/ (CaptureConfig από ClaudeConfig)
└── Models/ (ChatModels)
    └── depends on MWDATCore + MWDATCamera 1.1.0

Tests/RollingCaptureKitTests/       # ΝΕΟ
Tests/R0llingTests/                 # υπάρχον (42 Swift test files)

bridge/                             # ΝΕΟ: Python Vision Bridge server
├── server.py, audio_worker.py, test_bridge.py, simulator.py, run.sh
├── status.html, pyproject.toml
└── docs/ (RESEARCH-AND-PLAN.md, visionclaude-feasibility.md)
```

**Κανόνες εξάρτησης:**

- `RollingCaptureKit` δεν κάνει import `R0lling`.
- `R0lling` δεν κάνει απευθείας import `MWDATCore/Camera`· το lifecycle περνά από CaptureKit.
- `Apps/R0llingApp` χωρίς business logic.

---

## 5. Skills protocol (R2)

**Κανόνας:** κάθε agent (orchestrator ή sub-agent) ξεκινά το task δηλώνοντας:

```
SKILLS: [skill_id, …]   # από το HQ catalog
```

και στο τέλος παραδίδει ποια skills εφάρμοσε και πού. Ο orchestrator **υποχρεούται** να περνά τη λίστα skills μέσα στο prompt κάθε sub-agent· sub-agent που δεν φορτώνει τα σχετικά skills δεν ξεκινά.

**Core mandatory set (όλα τα tasks):**
`using-superpowers`, `search_first`, `verification_loop`, `verification-before-completion`, `andrej_karpathy_skills`, `incremental-implementation`, `systematic-debugging`, `git_workflow` (local-only), `session_handoff`.

**Ανά φάση (ελάχιστο):**

| Φάση | Επιπλέον HQ skills |
|---|---|
| P0 | `repo_scan`, `writing-plans` |
| P1 | `architect`, `documentation_lookup` |
| P2 | `tdd_guide`, `test-driven-development`, `cv_safe-refactor`, `code_reviewer` |
| P3 | `tdd_guide`, `webapp_reviewer`, `systematic-debugging` |
| P4 | `tdd_guide`, `benchmark_methodology`, `systematic-debugging` |
| P5 | `tdd_guide`, `api_design`, `security_reviewer` |
| P6 | `uiux`, `better-interface`, `a11y`, `webapp_reviewer` |
| P7 | `tdd_guide`, `cv_migration`, `verification_loop` |
| P8 | `prompt_engineer`, `eval_harness`, `security_reviewer` |
| P9 | `doc_updater`, `ci-cd-and-automation`, `repo_scan` |
| P10 | `e2e_tester`, `benchmark_methodology`, `a11y`, `godmode_audit` |
| P11 | `security_reviewer`, `security_scan`, `deep_code_analysis`, `doubt-driven-development` |
| P12 | `security_reviewer`, `security_scan`, `godmode_audit`, `webapp_reviewer` |
| P13 | `godmode_audit`, `release_manager`, `continuous_learning_v2` |

---

## 6. TDD & triple-check protocol (R3, R4)

### 6.1 Τέσσερα επίπεδα επαλήθευσης ανά task

| Gate | Τι σημαίνει | Τεκμήριο |
|---|---|---|
| **G1 Contract** | Αποσαφηνισμένο goal, paths, interface, acceptance. | task spec |
| **G2 TDD** | Red test → Green → Refactor. Κάθε νέο behavior έχει test που απέτυχε πρώτα. | test output πριν/μετά |
| **G3 Regression** | Ολόκληρο το suite + build + static guards πράσινα. | full log |
| **G4 Independent** | Έλεγχος με **άλλη μέθοδο**, χωρίς εμπιστοσύνη στα unit tests: black-box CLI/HTTP, e2e, device, fault injection, fuzz, property-based, manual exploratory. | log/screenshot/report |
| **G5 Adversarial** (κρίσιμα tasks: security, data, audio/DAT, AI) | Δεύτερος agent που δεν έγραψε τον κώδικα προσπαθεί να τον σπάσει. | review report |
| **G6 Parity** (κάθε φάση) | Σύγκριση με τα δύο αρχικά repos: κάθε feature τους αντιστοιχεί σε feature/evidence του merged repo· ενημερωμένο do list. | `docs/MERGE_FEATURE_INVENTORY.md` diff |
| **G7 Leak** (πριν από push/δημοσίευση) | Secret + personal-data + history scan. Χωρίς G7 δεν γίνεται push ακόμη και με άδεια. | scan report |

**Κανόνας:** `DONE` μόνο όταν G1–G4 περνούν (και G5 όπου ορίζεται). G6 απαιτείται για κλείσιμο φάσης. G7 απαιτείται μόνο πριν από μελλοντικό push. Ένα test που περνά χωρίς να έχει δει την αποτυχία του δεν μετρά.

### 6.2 Κανόνες τεκμηρίωσης
- Κάθε task: `docs/merge-evidence/<TASK-ID>/README.md` με status, gates, commands, links.
- Κάθε gate: raw output αρχείο (`g2-tdd.log`, `g3-regression.log`, `g4-independent.log`, `g5-review.md`).
- Screenshot/βίντεο για UI/device.
- Αποτυχία: `blocked.md` με αιτία, τι δοκιμάστηκε, επόμενο βήμα.

### 6.3 «Τριπλός έλεγχος»
1. **Test-first** (TDD).
2. **Full-suite regression** μετά την υλοποίηση.
3. **Independent black-box** επανάληψη σε καθαρό περιβάλλον (fresh build, άλλο instance, device).
Κρίσιμα paths προσθέτουν 4ο adversarial έλεγχο (red team).

---

## 7. Ownership matrix

| Feature | Ιδιοκτήτης μετά το merge |
|---|---|
| Ray-Ban connection/telemetry/frames | `RollingCaptureKit/DAT` |
| iPhone camera, barcode/QR | `RollingCaptureKit/Camera` |
| Mic, STT (server+Apple), TTS | `RollingCaptureKit/Audio` |
| WS/REST προς bridge, pairing | `RollingCaptureKit/Transport` |
| Assistant session state | `RollingCaptureKit/Session` |
| Assistant UI, modes, settings UI | `R0lling/UI/Capture` + `SettingsView` |
| Journal/media/search/backup | `R0lling/Persistence` |
| Rolling clips | `R0lling/Buffer` + CaptureKit frames |
| HealthKit/Fitness/Sleep | `R0lling/Core` |
| Encrypted stores | `R0lling/Core` |
| Obsidian export | `R0lling/Obsidian` |
| AI text/summaries/context | `R0lling/AI` |
| STT/TTS/Hermes proxy | `bridge/` |
| DAT lifecycle/URLs | `RollingCaptureKit/DAT/CaptureLifecycle` |

---

## 8. Φάσεις και tasks

> Μορφή: **Goal · Depends · Owned · Contract · TDD · Independent check · Evidence · Accept**. Όπου ένα task αγγίζει κοινό αρχείο, αλλάζει serial και δηλώνεται.

---

### Φάση 0 — Governance & baseline

#### P0-T1 · Baseline evidence
**Goal:** Πράσινο ή τεκμηριωμένο baseline πριν από κάθε αλλαγή.
**Depends:** κανένα.
**Owned:** read-only· `docs/MERGE_BASELINE.md`, branch `merge/vision-bridge`.
**Contract:** καταγραφή commit, Xcode/Swift/DAT versions, αποτελέσματα όλων των υπαρχόντων checks.
**TDD:** N/A (καμία αλλαγή κώδικα).
**Independent check:** εκτέλεση όλων των ελέγχων από καθαρό checkout state· σύγκριση με το τελευταίο hosted CI evidence (χωρίς να υποτεθεί ότι ισχύει τοπικά).
**Evidence:** `docs/merge-evidence/P0-T1/` logs.
**Accept:** `swift build --build-tests && swift test`, τα 5 python guards και το iOS Simulator build είτε περνούν είτε έχουν καταγεγραμμένη προϋπάρχουσα αποτυχία στο baseline doc.

#### P0-T2 · Feature inventory, do list & parity oracle
**Goal:** Απογραφή **κάθε** feature και των δύο apps και μόνιμος μηχανισμός σύγκρισης, ώστε το «κανένα feature δεν χάνεται» να είναι συνεχώς ελέγξιμο.
**Depends:** P0-T1.
**Owned:** `docs/MERGE_FEATURE_INVENTORY.md`, `scripts/parity_sweep.sh` (ή `.py`), `docs/MERGE_PARITY_PROTOCOL.md`.
**Contract:**
- Πίνακας: feature → πηγή (R0lling / Vision Bridge / και τα δύο) → αρχεία πηγής → owner module → φάση/task → status (`MISSING/PORTED/VERIFIED`) → evidence.
- `parity_sweep`: read-only scan των δύο αρχικών repos (public symbols, screens, endpoints, permissions, docs) και του merged repo· παράγει diff με gaps.
- Το do list ενημερώνεται σε κάθε task και ελέγχεται σε κάθε φάση (G6).
**TDD:** N/A για το inventory· το script έχει tests με fixture repos.
**Independent check:** ένα feature γνωστά υπαρκτό σε κάθε repo πρέπει να εντοπίζεται· ένα εσκεμμένα αφαιρεμένο πρέπει να εμφανίζεται ως gap.
**Evidence:** `docs/merge-evidence/P0-T2/`.
**Accept:** μηδέν γραμμή χωρίς coverage· το parity script τρέχει και παράγει λίστα gaps· έλεγχος από δεύτερο agent.

#### P0-T3 · Agent protocol & skills manifest
**Goal:** Μηχαναγνώσιμο manifest με rules, skills matrix και templates για κάθε task prompt.
**Depends:** P0-T1.
**Owned:** `docs/MERGE_AGENT_PROTOCOL.md`, `docs/MERGE_SKILLS_MATRIX.md`.
**Contract:** περιλαμβάνει R1–R17, status values (`TODO/IN_PROGRESS/BLOCKED/DONE`), evidence schema, sub-agent prompt template με: task ID, owned paths, skills list, TDD gates, parity sweep reminder, no-push reminder, leak-gate reminder, stop conditions.
**TDD:** N/A (δοκιμάζεται με dry-run ενός task prompt).
**Independent check:** dry-run: δίνεται το template σε ένα sub-agent για read-only task· επιστρέφει σωστά συμπληρωμένο handoff.
**Evidence:** `docs/merge-evidence/P0-T3/`.
**Accept:** template και manifest έτοιμα, χωρίς κενά.

---

### Επαναλαμβανόμενο parity sweep (R15, G6) — πριν κλείσει κάθε φάση

1. Εκτέλεσε `scripts/parity_sweep.sh` (read-only και στα δύο αρχικά repos).
2. Ενημέρωσε το do list `docs/MERGE_FEATURE_INVENTORY.md`: κάθε gap → νέο task ή γραπτή αιτιολόγηση.
3. Επιβεβαίωσε ότι καμία γραμμή `MISSING` δεν ανήκει σε κλεισμένη φάση.
4. Έλεγξε λειτουργικά UI και backend (Xcode/Device Hub όπου υπάρχει hardware, αλλιώς simulator + runtime logs) και κατέγραψε τα.
5. Αποθήκευσε diff, αποφάσεις και evidence στο `docs/merge-evidence/parity/P<n>/`.

**Accept:** μηδέν αδικαιολόγητο parity gap· αλλιώς η φάση παραμένει ανοιχτή.

---

### Φάση 1 — DAT 1.1.0 unification

#### P1-T1 · Αναβάθμιση DAT σε 1.1.0
**Goal:** Μία DAT version σε όλο το repo.
**Depends:** P0-T1.
**Owned:** `Package.swift`, `Package.resolved`, `Sources/R0lling/App/R0llingApp.swift`, `Sources/R0lling/Glasses/MetaDATStreamBridge.swift`, `Apps/R0llingApp/Info.plist`.
**Contract:** `exact: "1.1.0"`· κανένα διπλό `Wearables.configure()`· ίδια συμπεριφορά ή τεκμηριωμένη προσαρμογή.
**TDD:** Red: test που αποτυγχάνει αν υπάρχει δεύτερη DAT version/διπλό configure (source-level guard + dependency check). Green: αλλαγή dependency και διορθώσεις. Refactor: καθάρισμα imports.
**Independent check:** `swift package show-dependencies` δείχνει μία DAT· iOS Simulator launch χωρίς crash· log έλεγχος για «alreadyConfigured».
**Evidence:** `docs/merge-evidence/P1-T1/`.
**Accept:** `swift build --build-tests && swift test` πράσινα + iOS Simulator build πράσινο.

#### P1-T2 · DAT delta 1.0.1 → 1.1.0
**Goal:** Τεκμηρίωση τι άλλαξε στο SDK και τι χρειάζεται το CaptureKit.
**Depends:** P1-T1.
**Owned:** `docs/MERGE_DAT_1_1_0_NOTES.md`.
**Contract:** API renames, registration flow, permissions, telemetry, breaking changes, source references.
**Independent check:** αντιπαραβολή με πραγματικά headers/`.swiftinterface` του resolved package και με τις χρήσεις στο `RayBanManager`.
**Evidence:** `docs/merge-evidence/P1-T2/`.
**Accept:** κάθε χρήση του DAT στο repo έχει αναφορά στο notes doc.

#### P1-T3 · DAT lifecycle probe
**Goal:** Απόδειξη ότι registration + URL callback δουλεύουν σε πραγματική συσκευή.
**Depends:** P1-T1.
**Owned:** `docs/DEVICE_TESTS.md` (γραμμή probe), test-only code αν χρειάζεται.
**Contract:** cold start, registration, callback `metaWearablesAction`, reconnect, error paths.
**Independent check:** manual device run με logs (όχι unit tests).
**Evidence:** `docs/merge-evidence/P1-T3/` (logs/screenshot).
**Accept:** pass σε iPhone + Ray-Ban Gen2, ή `BLOCKED` με αιτία αν λείπει hardware.

---

### Φάση 2 — CaptureKit extraction

#### P2-T1 · Target `RollingCaptureKit` + μετακίνηση core αρχείων
**Goal:** Μεταφορά του capture layer χωρίς αλλαγή συμπεριφοράς.
**Depends:** P1-T1.
**Owned:** `Package.swift`, `Sources/RollingCaptureKit/**`.
**Μετακινήσεις:** `ChatModels → Models/`, `ClaudeConfig → Configuration/CaptureConfig.swift`, `ModeManager/VisionMode → Modes/`, `AudioSessionManager/SpeechManager → Audio/`, `CameraManager → Camera/`, `FrameSource/RayBanManager → DAT/`, `ClaudeBridge → Transport/VisionBridgeClient.swift`, `SessionViewModel → Session/CaptureSessionViewModel.swift`.
**Δεν μετακινούνται:** `Views/*` (P6), `ClaudeVisionApp.swift` (lifecycle → `DAT/CaptureLifecycle.swift`).
**Contract:** public API μόνο ό,τι χρειάζεται το R0lling.
**TDD:** Red: characterization tests για τις pure συναρτήσεις που μετακινούνται (URL building, PCM encode, mode persistence). Green: μετακίνηση και προσαρμογή imports. Refactor: public surface.
**Independent check:** `git diff --stat` δείχνει μόνο μετακινήσεις/imports· το app χτίζει στο simulator.
**Evidence:** `docs/merge-evidence/P2-T1/`.
**Accept:** `swift build --build-tests` πράσινο· καμία αλλαγή συμπεριφοράς (characterization tests πράσινα πριν και μετά).

#### P2-T2 · CaptureLifecycle
**Goal:** Ένας lifecycle owner για DAT + URL schemes.
**Depends:** P2-T1.
**Owned:** `Sources/RollingCaptureKit/DAT/CaptureLifecycle.swift`, `Sources/R0lling/App/R0llingApp.swift`.
**Contract:** `configure()` μία φορά· `handleURL(_:)` για DAT callback και `visionbridge://pair`.
**TDD:** Red: tests URL routing (DAT URL, pairing URL, άγνωστο scheme). Green: υλοποίηση. Refactor: κοινό parser.
**Independent check:** app launch σε simulator και logs χωρίς διπλό configure.
**Evidence:** `docs/merge-evidence/P2-T2/`.
**Accept:** tests πράσινα + launch check.

#### P2-T3 · CaptureKit test target
**Goal:** Πραγματικά tests στο νέο module.
**Depends:** P2-T1, P2-T2.
**Owned:** `Tests/RollingCaptureKitTests/**`.
**Contract:** FrameSource contract με fake source, transport message parsing, PCM encoding, ModeManager persistence, lifecycle URL parsing.
**TDD:** τα tests είναι το παραδοτέο· κάθε ένα γράφεται Red πρώτα και περνά μετά την προσαρμογή.
**Independent check:** εκτέλεση σε καθαρό build· κάλυψη failure paths (invalid JSON, disconnect, duplicate URL).
**Evidence:** `docs/merge-evidence/P2-T3/`.
**Accept:** `swift test --filter RollingCaptureKitTests` πράσινο με ουσιαστικά assertions.

---

### Φάση 3 — Live glasses & camera

#### P3-T1 · `LiveMetaGlassesAdapter`
**Goal:** Πραγματική DAT σύνδεση πίσω από το υπάρχον protocol.
**Depends:** P2-T2.
**Owned:** `Sources/R0lling/Glasses/**`, `Sources/RollingCaptureKit/DAT/**`, `Tests/R0llingTests/MetaGlassesLiveAdapterTests.swift`.
**Contract:** conforms στο `MetaGlassesAdapterProtocol`· simulation adapter παραμένει· επιλογή μέσω `AppState.isSimulationMode`/availability.
**TDD:** Red: state transition tests με fake FrameSource (disconnected→connecting→streaming→error). Green: adapter. Refactor: state machine κοινό.
**Independent check:** simulator με fake source + device με real γυαλιά.
**Evidence:** `docs/merge-evidence/P3-T1/`.
**Accept:** tests πράσινα + device pass ή `BLOCKED`.

#### P3-T2 · Camera source switching & high-res snap
**Goal:** Εναλλαγή iPhone/Ray-Ban χωρίς δύο ενεργά sessions· high-res φωτογραφία.
**Depends:** P3-T1.
**Owned:** `Sources/RollingCaptureKit/Camera/**`, `Sources/RollingCaptureKit/DAT/**`, `Sources/R0lling/UI/Capture/**`.
**Contract:** ένα ενεργό capture source· μετάβαση με ασφαλή τερματισμό του προηγούμενου· JPEG output.
**TDD:** Red: switching tests (no double-start, stop on switch, error recovery). Green: υλοποίηση. Refactor.
**Independent check:** manual εναλλαγή πολλές φορές + μνήμη σταθερή.
**Evidence:** `docs/merge-evidence/P3-T2/`.
**Accept:** tests + manual matrix.

#### P3-T3 · Telemetry & permissions
**Goal:** Πλήρης εμφάνιση Meta DAT telemetry (battery, thermal, hinges, donned) και σωστοί permission handlers.
**Depends:** P3-T1.
**Owned:** `Sources/RollingCaptureKit/DAT/**`, `Sources/R0lling/UI/Capture/**`.
**Contract:** όλα τα published states έχουν UI mapping ή ρητό λόγο απόκρυψης· denial path δεν κρασάρει.
**TDD:** Red: mapping tests + denial paths. Green: υλοποίηση.
**Independent check:** manual με αρνημένα δικαιώματα και με συνδεδεμένα γυαλιά.
**Evidence:** `docs/merge-evidence/P3-T3/`.
**Accept:** tests + manual.

#### P3-T4 · Device probe: camera/mic/stream
**Goal:** Απόδειξη σε hardware ότι frames + ήχος φτάνουν.
**Depends:** P3-T1, P4-T1.
**Owned:** `docs/DEVICE_TESTS.md`.
**Independent check:** device run, 60s stream, frame count, latency, no crash.
**Evidence:** `docs/merge-evidence/P3-T4/` (βίντεο/logs).
**Accept:** pass ή `BLOCKED`.

---

### Φάση 4 — Audio/voice consolidation

#### P4-T1 · Ένας `AVAudioSession` owner
**Goal:** Εξάλειψη τριπλού audio session configuration.
**Depends:** P2-T1.
**Owned:** `Sources/RollingCaptureKit/Audio/AudioSessionManager.swift`, `Sources/R0lling/Speech/SpeechTranscriptionService.swift`, `Sources/R0lling/Core/SovereignOSServices.swift`.
**Contract:** CaptureKit ρυθμίζει category/mode/options· R0lling services ζητούν activate/deactivate μέσω αυτού· test για κανένα διπλό `setCategory`.
**TDD:** Red: sequence tests (activate→TTS→activate→mic, interruption, deactivate). Green: κοινός owner. Refactor.
**Independent check:** manual matrix: ομιλία την ώρα TTS, μετά από κλήση, με AirPods, με γυαλιά.
**Evidence:** `docs/merge-evidence/P4-T1/`.
**Accept:** tests + manual matrix.

#### P4-T2 · STT/TTS end-to-end
**Goal:** Server STT → Apple fallback → TTS (Chatterbox/iOS).
**Depends:** P4-T1, P5-T1.
**Owned:** `Sources/RollingCaptureKit/Audio/**`.
**Contract:** γλώσσα el-GR/en-US auto· bridge down → Apple fallback· TTS failure → text only.
**TDD:** Red: mocked recognizer/bridge tests (success, timeout, empty, error). Green. Refactor.
**Independent check:** manual με bridge up/down, θόρυβος, ελληνικό και αγγλικό κείμενο.
**Evidence:** `docs/merge-evidence/P4-T2/`.
**Accept:** tests + manual.

#### P4-T3 · Interruptions & Bluetooth routes
**Goal:** Ανθεκτικότητα σε διακοπές και αλλαγές route.
**Depends:** P4-T1.
**Owned:** `Tests/RollingCaptureKitTests/AudioSessionTests.swift`.
**Contract:** interruption begun/ended, route change, media services reset → restore σωστά, χωρίς zombie listening.
**TDD:** Red: simulated notifications. Green.
**Independent check:** manual κλήση/Siri/AirPods/γυαλιά.
**Evidence:** `docs/merge-evidence/P4-T3/`.
**Accept:** tests + manual.

#### P4-T4 · Latency & quality measurement
**Goal:** Μετρημένο latency και ποιότητα.
**Depends:** P4-T2.
**Owned:** `docs/MERGE_PERFORMANCE.md` (audio section).
**Contract:** μέτρηση utterance→transcript→reply→TTS start· όρια συγκρίσιμα με Vision Bridge baseline.
**Independent check:** 10 μετρήσεις ανά σενάριο, median/p95.
**Evidence:** `docs/merge-evidence/P4-T4/`.
**Accept:** πίνακας με αριθμούς· regression >10% τεκμηριωμένο ή διορθωμένο.

---

### Φάση 5 — Transport & configuration

#### P5-T1 · `VisionBridgeClient` με testable transport
**Goal:** Απομόνωση δικτύου από τη λογική.
**Depends:** P2-T1.
**Owned:** `Sources/RollingCaptureKit/Transport/**`, `Tests/RollingCaptureKitTests/TransportTests.swift`.
**Contract:** protocol `VisionBridgeTransport`· pure message parser· reconnect backoff· cancel/reset· token από Keychain.
**TDD:** Red: tests για κάθε message type, invalid JSON, disconnect, duplicate connect. Green. Refactor.
**Independent check:** black-box εναντίον τοπικού bridge instance (P9-T1) με curl/simulator.
**Evidence:** `docs/merge-evidence/P5-T1/`.
**Accept:** tests + black-box.

#### P5-T2 · Ενιαίο configuration
**Goal:** Ένα settings store αντί για δύο.
**Depends:** P5-T1.
**Owned:** `Sources/RollingCaptureKit/Configuration/**`, `Sources/R0lling/UI/SettingsView.swift`.
**Contract:** migration από `ClaudeConfig` keys → R0lling store· token Keychain· idempotent migration· invalid URL rejection.
**TDD:** Red: migration tests (παλιά keys, μερικά δεδομένα, δύο φορές), round-trip. Green.
**Independent check:** πραγματικά παλιά δεδομένα από simulator container πριν/μετά.
**Evidence:** `docs/merge-evidence/P5-T2/`.
**Accept:** tests + manual migration.

#### P5-T3 · Pairing
**Goal:** Ασφαλές pairing χωρίς token leaks.
**Depends:** P5-T1, P5-T2.
**Owned:** `Sources/RollingCaptureKit/Transport/**`, `Apps/R0llingApp/Info.plist`, `Sources/R0lling/App/R0llingApp.swift`.
**Contract:** `visionbridge://pair` + manual entry· token ποτέ σε logs/λάθος μηνύματα.
**TDD:** Red: parsing tests (valid, missing, malformed, hostile host). Green.
**Independent check:** pairing με τοπικό bridge· έλεγχος logs (`log stream`) για token.
**Evidence:** `docs/merge-evidence/P5-T3/`.
**Accept:** tests + manual + log scan.

#### P5-T4 · Reconnect / offline / token rotation
**Goal:** Ορθή συμπεριφορά δικτύου.
**Depends:** P5-T1.
**Owned:** `Sources/RollingCaptureKit/Transport/**`.
**Contract:** Wi-Fi ↔ Tailscale ↔ offline· expired token → clear error, όχι silent loop· cancel in-flight.
**TDD:** Red: scenario tests με fake transport. Green.
**Independent check:** manual network switching + bridge restart.
**Evidence:** `docs/merge-evidence/P5-T4/`.
**Accept:** tests + manual.

---

### Φάση 6 — Assistant UI integration

#### P6-T1 · Assistant destination
**Goal:** Ενοποίηση του Vision Bridge UI μέσα στην εφαρμογή.
**Depends:** P3-T2, P4-T2, P5-T1.
**Owned:** `Sources/R0lling/UI/Capture/**`, `Sources/R0lling/App/R0llingApp.swift`.
**Contract:** το `MainDestination.assistant` δείχνει `CaptureAssistantView` (preview, transcript, mic, mode picker, status, snap)· `R0llingTheme`.
**TDD:** Red: view-model tests (state, κουμπιά, error). Green. Refactor.
**Independent check:** simulator screenshots wide/narrow + VoiceOver.
**Evidence:** `docs/merge-evidence/P6-T1/`.
**Accept:** tests + screenshots + navigation regression.

#### P6-T2 · Settings consolidation
**Goal:** Όλες οι ρυθμίσεις σε ένα σημείο.
**Depends:** P5-T2.
**Owned:** `Sources/R0lling/UI/SettingsView.swift`.
**Contract:** gateway host/port/token, STT/TTS mode, frame interval/quality, pause threshold, glasses telemetry· καμία χαμένη ρύθμιση.
**TDD:** Red: settings persistence tests. Green.
**Independent check:** αντιπαραβολή με τον πλήρη κατάλογο του Vision Bridge SettingsView.
**Evidence:** `docs/merge-evidence/P6-T2/`.
**Accept:** tests + checklist parity.

#### P6-T3 · UI checkpoint (απόφαση με χρήστη)
**Goal:** Κλείδωμα τελικής θέσης του assistant πριν το polish.
**Depends:** P6-T1.
**Owned:** `docs/MERGE_UI_DECISIONS.md`.
**Contract:** εναλλακτικές (tab / Today sheet / embedded panel) με screenshots και κόστος· μία απόφαση.
**Independent check:** σύγκριση σε μικρό/μεγάλο iPhone.
**Evidence:** `docs/merge-evidence/P6-T3/`.
**Accept:** γραπτή απόφαση χρήστη.

#### P6-T4 · Accessibility & visual QA
**Goal:** Ποιοτικό UI χωρίς regressions.
**Depends:** P6-T3.
**Owned:** `Sources/R0lling/UI/Capture/**`.
**Contract:** VoiceOver labels, Dynamic Type έως XXXL, contrast, focus order, reduced motion.
**TDD:** Red: accessibility identifier/label tests όπου εφικτό. Green.
**Independent check:** manual VoiceOver + screenshots + contrast measurements.
**Evidence:** `docs/merge-evidence/P6-T4/`.
**Accept:** WCAG-related checks πράσινα ή τεκμηριωμένα.

---

### Φάση 7 — Journal, media & clips

#### P7-T1 · Capture → journal
**Goal:** Απάντηση/transcript → πραγματική εγγραφή ημερολογίου.
**Depends:** P6-T1.
**Owned:** `Sources/R0lling/App/AppState.swift`, `Sources/R0lling/Persistence/JournalMediaImporter.swift`.
**Contract:** `EntrySource` (.glasses/.voice/.ai), attachments από frames/high-res, dedupe, καμία σιωπηλή απώλεια.
**TDD:** Red: save/dedupe/attachment/corrupt-input tests. Green.
**Independent check:** save → terminate app → reopen → ανάκτηση· export και ανάγνωση αρχείου.
**Evidence:** `docs/merge-evidence/P7-T1/`.
**Accept:** tests + manual round-trip.

#### P7-T2 · Rolling clips με πραγματικό DAT feed
**Goal:** Αντικατάσταση simulation με live frames, διατηρώντας fallback.
**Depends:** P3-T2, P7-T1.
**Owned:** `Sources/R0lling/Buffer/**`, `Sources/R0lling/App/AppState.swift`, `Sources/RollingCaptureKit/DAT/**`.
**Contract:** frames → `RollingBufferService.appendSample`· clip → υπάρχον exporter/committer· simulation όταν δεν υπάρχει live source.
**TDD:** Red: buffer timing/overflow/interruption tests με synthetic frames. Green.
**Independent check:** παραγόμενο clip αναπαράγεται σε QuickTime/Photos· διάρκεια/περιεχόμενο σωστά.
**Evidence:** `docs/merge-evidence/P7-T2/`.
**Accept:** tests + playable clip.

#### P7-T3 · Vision notes / nutrition
**Goal:** Τα υπάρχοντα flows να δέχονται πραγματικά frames.
**Depends:** P7-T1.
**Owned:** `Sources/R0lling/App/AppState.swift`, `Sources/R0lling/AI/MealNutritionVisionLogger.swift`.
**Contract:** snap → estimate → save· καμία μυθοπλασία όταν λείπει το model (error state).
**TDD:** Red: fixture tests. Green.
**Independent check:** manual snap → αποτέλεσμα → save → reopen.
**Evidence:** `docs/merge-evidence/P7-T3/`.
**Accept:** tests + manual.

#### P7-T4 · Backup / Obsidian / corruption
**Goal:** Τα νέα δεδομένα δεν χάνονται και δεν σπάνε το υπάρχον.
**Depends:** P7-T1, P7-T2.
**Owned:** `Sources/R0lling/Persistence/BackupRestoreEngine.swift`, `Sources/R0lling/Obsidian/**`.
**Contract:** backup round-trip με νέα media/entries· Obsidian format αμετάβλητο· corrupted JSON fails closed χωρίς overwrite.
**TDD:** Red: round-trip + corruption tests. Green.
**Independent check:** restore σε καθαρό simulator container· export ανοίγει σε Obsidian.
**Evidence:** `docs/merge-evidence/P7-T4/`.
**Accept:** tests + manual restore/export.

---

### Φάση 8 — AI unification

#### P8-T1 · Ενιαίο AI routing
**Goal:** Ένα μοντέλο επιλογής provider αντί για δύο ασύνδετα stacks.
**Depends:** P5-T1.
**Owned:** `Sources/R0lling/AI/AIRouter.swift`, `HermesConnector.swift`, `DirectAPIConnector.swift`, `Sources/RollingCaptureKit/Transport/**`.
**Contract:** text → Hermes/Direct κατά policy· audio/vision → VisionBridgeClient → bridge → Hermes· ένα `AIRoutingPolicy` με tests.
**TDD:** Red: policy decision table tests. Green.
**Independent check:** manual chat, voice, bridge down, direct fallback.
**Evidence:** `docs/merge-evidence/P8-T1/`.
**Accept:** tests + manual matrix.

#### P8-T2 · Context & PII
**Goal:** Ελεγχόμενο context και φραγή διαρροής δεδομένων.
**Depends:** P8-T1.
**Owned:** `Sources/R0lling/AI/OpenAIChatRequestBuilder.swift`, `OutboundPIIRedactor.swift`.
**Contract:** journal context OFF by default, max 5 entries· PII redaction σε κάθε outbound text (και capture transcripts).
**TDD:** Red: request builder + redaction bypass tests (email, IBAN, card, AFM, phone, ελληνικά ονόματα/διευθύνσεις ως best-effort). Green.
**Independent check:** επιθεώρηση πραγματικών payloads μέσω local logging proxy (χωρίς εξωτερική αποστολή).
**Evidence:** `docs/merge-evidence/P8-T2/`.
**Accept:** tests + payload inspection.

#### P8-T3 · Modes & prompts
**Goal:** Ενοποίηση `VisionMode` prompts χωρίς pollution.
**Depends:** P2-T3.
**Owned:** `Sources/RollingCaptureKit/Modes/**`, `Sources/R0lling/UI/Capture/**`.
**Contract:** mode prompt πάει σε system role· `[Mode: …]` δεν στέλνεται ως user text· custom modes persisted.
**TDD:** Red: prompt builder tests. Green.
**Independent check:** manual εναλλαγή και έλεγχος τελικού prompt.
**Evidence:** `docs/merge-evidence/P8-T3/`.
**Accept:** tests + manual.

#### P8-T4 · Offline / failure behavior
**Goal:** Καθαρά error states, χωρίς ψευδοδεδομένα.
**Depends:** P8-T1.
**Owned:** `Sources/R0lling/AI/**`.
**Contract:** model missing → error state· timeout → retry policy· καμία εφεύρεση απάντησης.
**TDD:** Red: timeout/error/empty tests. Green.
**Independent check:** manual με bridge down, oMLX down, αργό δίκτυο.
**Evidence:** `docs/merge-evidence/P8-T4/`.
**Accept:** tests + manual.

---

### Φάση 9 — Bridge server & local CI parity

#### P9-T1 · Ενσωμάτωση Python bridge
**Goal:** Ο bridge ζει στο merged repo.
**Depends:** P0-T1.
**Owned:** `bridge/**`, `docs/RESEARCH-AND-PLAN.md`, `docs/visionclaude-feasibility.md`, `UPSTREAM-LICENSE-VISIONCLAUDE.txt`, `.gitignore`.
**Contract:** `server.py`, `audio_worker.py`, `test_bridge.py`, `simulator.py`, `run.sh`, `pyproject.toml`, `status.html`· εξαίρεση `.venv`, caches, logs, tokens.
**TDD:** υπάρχοντα tests διατηρούνται· νέο test μόνο αν αλλάξει συμπεριφορά.
**Independent check:** black-box: εκκίνηση σε test port, `simulator.py`, curl endpoints με/χωρίς token.
**Evidence:** `docs/merge-evidence/P9-T1/`.
**Accept:** `pytest` 10/10 + black-box script.

#### P9-T2 · Local CI parity
**Goal:** Τοπική εκτέλεση όλων των checks που θα έτρεχε το CI.
**Depends:** όλες οι προηγούμενες φάσεις.
**Owned:** `.github/workflows/swift-ci.yml`, `verification/**`.
**Contract:** ίδια jobs σε τοπικό script `scripts/merge-check.sh`· οι hosted εκτελέσεις είναι `PENDING` λόγω R1.
**TDD:** N/A (infra)· YAML validation.
**Independent check:** εκτέλεση `scripts/merge-check.sh` από καθαρό checkout.
**Evidence:** `docs/merge-evidence/P9-T2/`.
**Accept:** local script πράσινο· YAML parse πράσινο.

#### P9-T3 · Open-source documentation & privacy
**Goal:** Το repo είναι έτοιμο για δημόσια χρήση.
**Depends:** P9-T1.
**Owned:** `README.md`, `docs/**`, `.gitignore`.
**Contract:** merged README, setup (Meta Developer Center, pairing, bridge), permissions, privacy/security, attribution, ρητή καταγραφή της απόφασης για public repo.
**TDD:** N/A.
**Independent check:** fresh-environment walkthrough μόνο από docs· διορθώνω κάθε κενό.
**Evidence:** `docs/merge-evidence/P9-T3/`.
**Accept:** walkthrough ολοκληρώνεται χωρίς εξωτερική βοήθεια· secret scan clean.

---

### Φάση 10 — Independent verification (όχι μόνο unit tests)

#### P10-T1 · Πλήρες local automated gate
**Goal:** Όλα τα automated checks μαζί.
**Depends:** P9-T2.
**Owned:** `docs/MERGE_VERIFICATION.md`.
**Accept:**
```sh
cd ~/antigarvity/R0lling
swift build --build-tests && swift test
python verification/verify_all_subsystems.py
python verification/verify_theme_apple_meta_compliance.py
python verification/verify_assistant_chat_context.py
python verification/verify_transcript_keyword_tagging.py
python verification/verify_ui_source_contracts.py
cd bridge && python -m pytest -q test_bridge.py && cd ..
cd Apps/R0llingApp && xcodegen generate
xcodebuild build -project R0llingApp.xcodeproj -scheme R0llingApp -configuration Debug \
  -destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" BUILD_DIR="${PWD}/build-sim"
```

#### P10-T2 · Fault injection matrix
**Goal:** Συμπεριφορά κάτω από συνθήκες αποτυχίας.
**Depends:** P10-T1.
**Owned:** `docs/MERGE_FAULT_MATRIX.md`.
**Scenarios:** bridge down· WS drop mid-utterance· token expired· disk full· permission denied· camera busy· glasses disconnect mid-clip· low battery/thermal· background/lock· Wi-Fi↔Tailscale↔offline· corrupted journal JSON· corrupted backup· TTS failure· STT failure· clock change (time capsule)· Hermes down· slow network.
**Independent check:** εκτέλεση κάθε σεναρίου, καταγραφή pass/fail + recovery.
**Accept:** κάθε σενάριο pass ή documented acceptable behavior· κανένα crash/data loss.

#### P10-T3 · Device E2E matrix (Xcode + Device Hub)
**Goal:** Πραγματικό hardware και πραγματικό UI flow μέσω Xcode/Device Hub.
**Depends:** P10-T2.
**Owned:** `docs/DEVICE_TESTS.md`.
**Scenarios:** registration, camera, mic, server STT, TTS, assistant reply, journal save, clip, Obsidian, backup/restore, HealthKit, encrypted stores, interruption, lock/background. Κάθε σενάριο εκτελείται με πραγματικά taps στο UI, όχι μόνο compile.
**Evidence:** screenshot/log ανά γραμμή.
**Accept:** pass ή `BLOCKED` με αιτία.

#### P10-T4 · Performance & resources
**Goal:** Μετρημένη απόδοση.
**Depends:** P10-T2.
**Owned:** `docs/MERGE_PERFORMANCE.md`.
**Metrics:** cold/warm start, frame latency, STT/TTS latency, memory, battery/thermal σε 10 λεπτά live.
**Independent check:** 10 runs, median/p95· σύγκριση με Vision Bridge baseline.
**Accept:** ≤10% χειρότερο ή τεκμηριωμένος λόγος.

#### P10-T5 · Accessibility / visual / localization QA
**Goal:** Ποιοτική εμπειρία.
**Depends:** P6-T4.
**Owned:** `docs/MERGE_QA_UI.md`.
**Σενάρια:** VoiceOver, Dynamic Type XXXL, contrast, dark mode, μικρό/μεγάλο iPhone, ελληνικό/αγγλικό text, reduced motion.
**Accept:** checklist pass ή τεκμηριωμένα findings με severity.

#### P10-T6 · UI functional validation (Xcode + Device Hub)
**Goal:** Απόδειξη ότι το UI είναι λειτουργικό, όχι μόνο ότι χτίζει.
**Depends:** P10-T3.
**Owned:** `docs/MERGE_QA_UI.md`.
**Method:** Xcode build & run σε simulator και, όταν υπάρχει, iPhone μέσω Device Hub· εκτέλεση όλων των βασικών flows (assistant, journal, fitness, health, settings, permissions, error states) με πραγματικά taps και έλεγχο οπτικής απόκρισης.
**Accept:** κάθε flow pass με screenshot/video ή `BLOCKED`.

#### P10-T7 · Backend functional validation
**Goal:** Απόδειξη ότι ο bridge λειτουργεί στο runtime.
**Depends:** P9-T1.
**Owned:** `docs/MERGE_VERIFICATION.md`.
**Method:** εκκίνηση bridge σε test port → WebSocket session → upload εικόνας/ήχου → transcribe → Hermes reply → TTS file → health/status endpoints· με και χωρίς token· με Hermes down.
**Accept:** όλα τα endpoints και paths pass ή τεκμηριωμένο αναμενόμενο error.

---

### Φάση 11 — Red Team

> Ο red team γράφει findings, δεν διορθώνει. Κάθε επίθεση σε disposable local instance (R14).

#### P11-T1 · Threat model
**Goal:** Χαρτογράφηση assets, trust boundaries, στόχων.
**Depends:** P0-T2.
**Owned:** `docs/MERGE_THREAT_MODEL.md`.
**Assets:** journal/media, encryption keys, Hermes key, bridge token, glasses video/audio, HealthKit data, pairing token, device identity, backups, logs.
**Boundaries:** γυαλιά↔iPhone (Bluetooth), iPhone↔bridge (LAN WS/HTTP), bridge↔Hermes (loopback), bridge↔oMLX, app↔Obsidian/Files, app↔AI providers, backups, logs.
**Μέθοδος:** STRIDE ανά boundary + abuse cases + data-flow diagram.
**Accept:** κάθε asset έχει owner, κάθε boundary έχει threats και testable scenarios.

#### P11-T2 · Adversarial code review
**Goal:** Ανεξάρτητη ανασκόπηση του capture/bridge κώδικα.
**Depends:** P10-T1.
**Owned:** `docs/merge-evidence/P11-T2/` reports.
**Contract:** δύο ανεξάρτητοι reviewers (δεν έγραψαν τον κώδικα) ελέγχουν: auth, origin checks, file handling, temp files, concurrency, retain cycles, token handling, error paths.
**Accept:** findings με severity, file:line, repro, πρόταση.

#### P11-T3 · Prompt injection / AI red team
**Goal:** Έλεγχος ορίων LLM.
**Depends:** P8-T1, P8-T2.
**Owned:** `docs/merge-evidence/P11-T3/`.
**Επιθέσεις:** κακόβουλο κείμενο σε εικόνα/γυαλιά/transcript που ζητά tool use ή exfiltration· εμφυτευμένες οδηγίες σε journal entry που στέλνεται ως context· markdown/link injection στην απάντηση· απόπειρα διαρροής άλλων εγγραφών· TTS που διαβάζει μυστικά.
**Accept:** κάθε επίθεση: blocked / partial / succeeded με evidence· καμία critical διαρροή.

#### P11-T4 · Privacy & data-flow red team
**Goal:** Έλεγχος όπου πάνε τα δεδομένα.
**Depends:** P10-T2.
**Owned:** `docs/merge-evidence/P11-T4/`.
**Έλεγχοι:** logs (token/transcripts), screenshots app switcher, pasteboard, backup plaintext, Obsidian export, AI payloads, crash reports, temp files, file protection classes.
**Accept:** κάθε εύρημα με evidence και severity.

#### P11-T5 · Supply chain & secrets
**Goal:** Καθαρές εξαρτήσεις.
**Depends:** P9-T3.
**Owned:** `docs/merge-evidence/P11-T5/`.
**Έλεγχοι:** DAT package pin, Python deps, licenses, `git grep` secrets, history scan (gitleaks/trufflehog αν διαθέσιμο), `pip-audit`/`npm audit` όπου εφαρμόζεται.
**Accept:** μηδέν μυστικά· κάθε vulnerable dependency είτε fixed είτε accepted με αιτιολόγηση.

#### P11-T6 · Red team report & remediation backlog
**Goal:** Ενοποίηση ευρημάτων.
**Depends:** P11-T2..P11-T5.
**Owned:** `docs/MERGE_RED_TEAM_REPORT.md`.
**Contract:** severity (Critical/High/Medium/Low), status, owner task, retest plan.
**Accept:** κάθε εύρημα έχει task ή γραπτή αποδοχή χρήστη.

---

### Φάση 12 — Penetration Testing

> Επιτρεπόμενο scope: τοπικά αντίγραφα της εφαρμογής/bridge και τοπικό δίκτυο του χρήστη. Απαγορεύονται εξωτερικοί στόχοι. Οι δοκιμές γίνονται σε disposable instance με test token.

#### P12-T1 · Bridge HTTP/WS pentest
**Goal:** Έλεγχος της επιφάνειας του Python bridge.
**Depends:** P9-T1, P11-T1.
**Owned:** `docs/merge-evidence/P12-T1/`.
**Checklist:** auth bypass· token leak (logs/timing/error)· Host/Origin validation· CSWSH· path traversal `/files/{filename}`· upload size/format bombs (PIL decompression)· malformed JSON/depth· WS flood· slowloris· temp file race/symlink· TTL cleanup· MIME sniffing· error verbosity· plaintext `ws://` + bearer· Tailscale serve exposure· default configs.
**Accept:** κάθε test: exploit attempt + result + severity· critical/high απαγορεύουν release.

#### P12-T2 · iOS app pentest
**Goal:** Έλεγχος της iOS επιφάνειας.
**Depends:** P10-T3.
**Owned:** `docs/merge-evidence/P12-T2/`.
**Checklist:** URL scheme hijack (`visionbridge://pair`)· token storage (Keychain accessibility)· secrets σε UserDefaults· ATS exceptions· logs (public/private)· background camera/mic· app-switcher screenshot· pasteboard· file protection classes· backup exclusion· HealthKit entitlement· encrypted store capability bypass· time capsule clock manipulation· Shamir shares.
**Accept:** όπως P12-T1.

#### P12-T3 · Network / glasses-link pentest
**Goal:** Έλεγχος του link iPhone↔bridge και glasses↔iPhone.
**Depends:** P12-T1.
**Owned:** `docs/merge-evidence/P12-T3/`.
**Checklist:** plaintext WS sniffing· token replay· ARP spoof σε δοκιμαστικό δίκτυο· pairing token reuse/expiry· glasses stream interception (όπου εφικτό)· Tailscale ACL assumptions.
**Accept:** όπως P12-T1.

#### P12-T4 · AI boundary pentest
**Goal:** Έλεγχος διαρροής/κατάχρησης μέσω LLM.
**Depends:** P11-T3.
**Owned:** `docs/merge-evidence/P12-T4/`.
**Checklist:** PII redaction bypass (AFM, ελληνικές διευθύνσεις/γλώσσα, τηλέφωνα, email)· journal context leakage· tool abuse μέσω prompt injection· output injection (links/markdown)· TTS exfiltration.
**Accept:** όπως P12-T1.

#### P12-T5 · Data-at-rest pentest
**Goal:** Έλεγχος δεδομένων σε ηρεμία.
**Depends:** P10-T5.
**Owned:** `docs/merge-evidence/P12-T5/`.
**Checklist:** plaintext backup· Obsidian export· Keychain items· file protection· logs/temp files· deletion/zeroization limits.
**Accept:** όπως P12-T1.

#### P12-T6 · Remediation, re-test & closure
**Goal:** Κλείσιμο ευρημάτων με απόδειξη.
**Depends:** P12-T1..P12-T5.
**Owned:** `docs/MERGE_PENTEST_REPORT.md`.
**Contract:** κάθε finding → fix (άλλος agent) → re-test από τον αρχικό tester (R13).
**Accept:** μηδέν ανοιχτά Critical/High· Medium accepted γραπτά από χρήστη· report ολοκληρωμένο.

---

### Φάση 13 — Release readiness

#### P13-T1 · Τελικό audit
**Goal:** Συνολική επαλήθευση έναντι του goal.
**Depends:** P10, P11, P12.
**Owned:** `docs/MERGE_FINAL_AUDIT.md`.
**Contract:** feature inventory 100% covered· DoD checklist· deviations· risks.
**Accept:** audit report με κάθε DoD item pass/fail/blocked.

#### P13-T2 · Release packaging
**Goal:** Παραδοτέο χωρίς publish.
**Depends:** P13-T1.
**Owned:** `docs/RELEASE_NOTES.md`, version files.
**Contract:** version bump, changelog, IPA/TestFlight package **τοπικά**· κανένα upload.
**Accept:** τοπικό archive builds· notes σωστά.

#### P13-T3 · Handoff & permanent reference policy
**Goal:** Παράδοση με τα δύο αρχικά repos μόνιμα διαθέσιμα.
**Depends:** P13-T2.
**Owned:** `docs/MERGE_HANDOFF.md`.
**Contract:** σύνοψη, evidence index, ανοιχτά, επόμενα, parity checklist, ρητή δήλωση ότι R0lling και vision-bridge παραμένουν ανέπαφα ως oracle.
**Accept:** handoff doc ολοκληρωμένο.

#### P13-T4 · Pre-push leak gate (μόνο αν δοθεί εξουσιοδότηση)
**Goal:** Ασφαλής μελλοντική δημοσίευση open source.
**Depends:** P13-T3.
**Owned:** `docs/MERGE_LEAK_GATE.md`.
**Contract (G7):**
- secret scan (π.χ. gitleaks/trufflehog αν διαθέσιμα) σε working tree **και** history·
- personal-data scan: IPs, hostnames, emails, usernames, absolute paths, tokens, vault/journal contents, logs, screenshots, `vision-bridge` tokens, Hermes keys·
- έλεγχος `.gitignore` και binary assets·
- ρητή έγκριση χρήστη για συγκεκριμένο push.
**Accept:** μηδέν εύρημα· αλλιώς απαγορεύεται κάθε push. Καμία αποστολή σε remote μέσα σε αυτό το goal.

---

## 9. Parallelization waves

| Wave | Tasks | Σημείωση |
|---|---|---|
| 0 | P0-T1 | Μόνο του |
| 1 | P0-T2, P0-T3 | Παράλληλα (διαφορετικά docs) |
| 2 | P1-T1 → P1-T2 → P1-T3 | `Package.swift` shared· device probe στο τέλος |
| 3 | P2-T1 → P2-T2 → P2-T3 | CaptureKit skeleton |
| 4 | P3-T1, P4-T1, P5-T1, P9-T1, P11-T1 | Διαφορετικά directories (DAT, Audio, Transport, bridge, docs) |
| 5 | P3-T2, P4-T2, P5-T2 | Το P5-T2 και P6-T2 αγγίζουν `SettingsView` → serial |
| 6 | P3-T3, P4-T3, P5-T3, P5-T4 | Ασύγκρουστα paths |
| 7 | P6-T1 → P6-T2 → P6-T3 → P6-T4 | UI shared → serial |
| 8 | P7-T1, P8-T1 | `AppState` owner: P7-T1· P8 μόνο AI paths |
| 9 | P7-T2, P7-T3, P8-T2, P8-T3 | Μετά το P7-T1 |
| 10 | P7-T4, P8-T4, P9-T2, P9-T3 | |
| 11 | P10-T1 → P10-T2 → P10-T3 → P10-T4, P10-T5, P10-T6, P10-T7 | Device matrix όπου υπάρχει hardware |
| 12 | P11-T2..P11-T5 παράλληλα → P11-T6 | Red team ανεξάρτητοι reviewers |
| 13 | P12-T1, P12-T2, P12-T3, P12-T4, P12-T5 → P12-T6 | Disposable instances |
| 14 | P13-T1 → P13-T2 → P13-T3 → P13-T4 (μόνο με εξουσιοδότηση) | |

**Κανόνας:** ένας agent γράφει κοινό αρχείο· οι άλλοι παραδίδουν patch/proposal ή δουλεύουν σε αντίγραφο (R5).

---

## 10. Risks & rollback

| Risk | Mitigation |
|---|---|
| DAT 1.1.0 σπάει R0lling | P1 isolated commit· rollback `Package.swift` + 2 αρχεία |
| Διπλό `Wearables.configure()`/URL handling | CaptureLifecycle μόνος owner |
| Audio session conflicts (3 σημερινοί χρήστες) | P4-T1 πρώτο· tests διαδοχής |
| Δύο config systems / χαμένες ρυθμίσεις | P5-T2 migration + test |
| Μετακινήσεις σπάνε guards/tests | κάθε move ενημερώνει paths στο ίδιο commit |
| `AppState.swift` bottleneck | ένας owner ανά wave |
| Public repo διαρροή μυστικών | `.gitignore`, secret scans, Keychain |
| Feature φαίνεται χαμένο | P0-T2 inventory + final audit |
| Device λείπει | `BLOCKED`, όχι ψευδές pass |

**Rollback:** ένα commit ανά task (`merge(Pn-Tm): …`), branch `merge/vision-bridge`· επιστροφή στο προηγούμενο commit χωρίς remote ενέργειες.

---

## 11. Definition of Done

- [ ] Όλα τα tasks P0–P13 `DONE` ή ρητά `WAIVED` από τον χρήστη.
- [ ] Μηδέν ανοιχτό Critical/High finding· Medium accepted γραπτώς.
- [ ] Feature inventory 100% καλυμμένο· parity sweep πράσινο σε κάθε φάση.
- [ ] `swift test` πράσινο (≥380 υπάρχοντα + CaptureKit).
- [ ] Bridge `pytest` 10/10.
- [ ] iOS Release + Simulator builds πράσινα τοπικά.
- [ ] Device E2E matrix ολοκληρωμένη ή `BLOCKED` με αιτία.
- [ ] UI λειτουργικό μέσω Xcode/Device Hub και backend λειτουργικό στο runtime.
- [ ] Performance εντός ορίων ή τεκμηριωμένο.
- [ ] Docs/open-source ready· μηδέν μυστικά (G7 αν ζητηθεί push).
- [ ] Hosted CI: `PENDING` μέχρι ρητή εξουσιοδότηση push (R1).
- [ ] **Κανένα push δεν έγινε.**
- [ ] Evidence ledger πλήρες.
- [ ] Και τα δύο αρχικά repos (`R0lling`, `vision-bridge`) παραμένουν ανέπαφα ως reference oracle.

---

## 12. Open decisions

1. Τελική θέση assistant UI (tab / Today sheet / embedded) — P6-T3.
2. Bundle ID παραμένει `com.personal.r0lling`; ίδιο ή νέο Meta App ID;
3. Python bridge required ή optional (default: optional με Apple fallback).
4. Διανομή: TestFlight/App Store ή sideload.
5. Πότε θα δοθεί εξουσιοδότηση για push (προς το παρόν: κανένα push· προηγείται πάντα το G7 leak gate).

---

## 13. Status ledger (συμπληρώνεται από τον agent)

> Το do list για feature parity είναι το `docs/MERGE_FEATURE_INVENTORY.md`· αυτός ο πίνακας είναι το task status.

| Task | Status | Gates (G1–G7) | Parity | Evidence | Notes |
|---|---|---|---|---|---|
| P0-T1 | DONE | G1 pass · G2 n/a · G3 pass · G4 pass · G5 n/a | — | docs/merge-evidence/P0-T1/ | Baseline green: 380/380 tests, 5/5 guards, sim build. DEV-1..4 |
| P0-T2 | DONE | G1 pass · G2 pass (2 red→green iterations) · G3 pass · G4 pass (58 real gaps) · G5 n/a | 58 gaps = all VB features (do list) | docs/merge-evidence/P0-T2/ | Inventory 103 features (82 R0lling VERIFIED / 21 VB MISSING) + parity oracle. DEV-5/6 |
| P0-T3 | DONE | G1 pass · G2 n/a · G3 pass · G4 pass · G5 n/a | — | docs/merge-evidence/P0-T3/ | Protocol 9 sections (R1–R17 verbatim, §9 waves, prompt template) + matrix 36/36 paths verified; G4 dry-run P1-T2 |
| P1-T1 | DONE | G1 pass · G2 pass (RED 6 failures → GREEN) · G3 pass (385/385 + 5 guards + sim build) · G4 pass (show-deps single 1.1.0 + sim launch no-crash + screenshot) · G5 n/a | — | docs/merge-evidence/P1-T1/ | DAT 1.1.0 unified· CrashReporting removed· FLAG: swift-ci.yml «DAT 1.0.1» messages → P9-T2 |
| P1-T2 | DONE | G1 pass · G2 n/a (docs) · G3 pass (81==81 usage index, no placeholders) · G4 pass (15 spot-checks vs real checkout; StreamError refinement re-verified by orchestrator) · G5 n/a | — | docs/merge-evidence/P1-T2/ | MERGE_DAT_1_1_0_NOTES.md 376 lines §1-8; feeds P2-T1/P3-T3 |
| P1-T3 | BLOCKED | G1 pass · G2 n/a · G3 n/a · G4 pass (VM-only probe) · G5 n/a | — | docs/merge-evidence/P1-T3/blocked.md | DEV-3 VM-only policy· simulator URL-callback evidence (0 crashes)· 2026-12-10 addendum: RayBanManager code-parity superset of oracle verified + owner has real Ray-Ban devices; hardware verification = user-side |
| P2-T1 | DONE | G1 pass · G2 pass (RED compile-fail → GREEN 25/25) · G3 pass (410/410 = 385+25 both bundles, 5 guards, clean sim build) · G4 pass (R0lling untouched, iOS cross-compile exit 0, line-parity table) · G5 n/a (pure move; adversarial → P11-T2) | — | docs/merge-evidence/P2-T1/ | RollingCaptureKit 3,242 lines/11 files + 25 characterization tests; R7: LAN-IP redacted→loopback; KEYCHAIN SVC NAME com.johnak.visionbridge → P5-T2 + leak gate |
| P2-T2 | DONE | G1 pass · G2 pass (RED 30× cannot-find → GREEN 37/37) · G3 pass (422/422 both bundles self-verified, guards 5/5, clean sim build) · G4 pass (launch: 1 configure, 0 alreadyConfigured, 0 crashes; boundary grep 0 hits; openurl probe no token leak) · G5 n/a (token-redaction → P5-T3/P11 handoff) | — | docs/merge-evidence/P2-T2/ | CaptureLifecycle single owner (configure/handleURL/redactedLogString + pure CaptureURLRoute parser); DEV-7; visionbridge scheme → P5-T3 |
| P2-T3 | DONE | G1 pass · G2 pass (honest accounting: 2 test-side REDs fixed in-budget, batches 2-5 characterization — no source adaptation possible under R12) · G3 pass (463/463 self-verified both bundles, guards 5/5, clean .build run 78/78) · G4 pass (failure paths: invalid JSON/truncated/wrong-type/duplicate URL/corrupted persistence/start failure/host spoofing; 9-item P5-T1 handoff list) · G5 n/a | — | docs/merge-evidence/P2-T3/ | 41 new tests (CaptureKit total 78); findings F1-F4 characterized; F3 percent-decoded hosts → P5-T3 security note |
| P3-T1 | DONE | G1 pass · G2 pass (RED 17× cannot-find → GREEN 17/17) · G3 pass (**550/550 main-tree orchestrator-self-verified**: 148 CaptureKit + 402 R0lling; guards 5/5; sim build green after self-fix @MainActor) · G4 pass (standalone probe 12/12; sim launch alive PID 23720, no crash, simulation default; device-with-glasses BLOCKED DEV-3) · G5 n/a | — | docs/merge-evidence/P3-T1/ | LiveMetaGlassesAdapter (actor) + GlassesAdapterFactory + LiveGlassesAvailability probe; D4 intact (simulation adapter byte-untouched, compliance tests green); RayBanManager +6 additive; P7-T1 handoff: AppState wiring ×4 items |
| P3-T2 | DONE | G1 pass · G2 pass (RED compile-fail missing types → GREEN 14/14 macOS; 15th test iOS-only compile-time proof) · G3 pass (564/564 main-tree AND isolated both modes; guards 5/5 orchestrator-self-verified) · G4 pass (50× switch stress probe 13/13 PASS zombies=0 exact accounting 25+25 starts/25+24 stops; JPEG SOI+APPn+EOI + PNG/truncated negative controls; manual hardware BLOCKED DEV-3 with VM substitutions logged) · G5 n/a | — | docs/merge-evidence/P3-T2/ | CaptureSourceCoordinator 161 lines (single-active-source invariant, zombie-proof teardown); NO UI files created (service-level minimalism); P7-T1 handoff ×4 items |
| P3-T3 | DONE | G1 pass · G2 pass (RED compile-fail isolated → GREEN 23/23; 2 correction iterations of 3) · G3 pass (isolated 606/606 + main-tree final **663/663** incl. parallel in-flight; guards 5/5 ×2, orchestrator-self-verified) · G4 pass (38-state completeness probe 38/38 accounted; denial-path proof; sim launch PID 35527 alive +6s, 0 crashes, screenshot; manual matrix BLOCKED DEV-3 with substitution table) · G5 n/a | — | docs/merge-evidence/P3-T3/ | TelemetryMapping 509 lines pure layer: **34 MAPPED + 4 HIDDEN-with-reason** (unknown sentinels); RayBanManager additive +85/−17 (honest cameraPermissionStatus, §5.2 StreamError discrimination); UI/Capture panel+card NEW; P7-T1 handoffs ×3 (permission wiring, panel embedding, seam extension) |
| P3-T4 | BLOCKED | G1 pass · G2 n/a (hardware probe) · G3 n/a (no code) · G4 BLOCKED (DEV-3 VM-only; substitutions: P3-T1 fake-source ×17, P3-T2 stress zombies=0, P4-T2 real Cohere STT black-box) · G5 n/a | — | docs/merge-evidence/P3-T4/blocked.md | Hardware 60s stream probe = user-side verification (owner has real Ray-Ban, 2026-12-10; code-parity superset verified)· agent env VM-only DEV-3· DEVICE_TESTS DEV-17 |
| P4-T1 | DONE | G1 pass · G2 pass (RED 20× cannot-find → GREEN 10/10 sequence tests) · G3 pass (473/473 isolated run: 88 CaptureKit + 385 R0lling, guards 5/5, iOS typecheck exit 0) · G4 pass (static proof: zero direct calls in owned R0lling files, owner-only repo-wide — orchestrator re-verified; manual matrix BLOCKED DEV-3 documented) · G5 n/a | — | docs/merge-evidence/P4-T1/ | Single audio owner: AudioSessionManager 430 lines (seam+facade); Speech/SovereignOS routed through activate(profile); NOTE: verified in isolation (P5-T1 red-phase TransportTests broke main-tree compile) → combined suite re-run when P5-T1 green |
| P4-T2 | DONE | G1 pass · G2 pass (Part A RED compile-fail → GREEN 26/26; Part B RED 8 missing types → GREEN 25/25; test-first caught real locale-lowercasing + notification-name bugs) · G3 pass (isolated 608/608 + main-tree end-state 663/663; orchestrator reconciliation EXACT: 263 RCKT funcs = 204 committed + 25 P4-T2 + 32 P5-T3 in-flight; guards 5/5 self-verified) · G4 pass (black-box :18800 disposable + dummy token — REAL Cohere STT transcribed generated 16kHz WAV, el-GR/en-US normalization live-verified; fallback orderings traced; manual matrix BLOCKED DEV-3 documented) · G5 n/a | — | docs/merge-evidence/P4-T2/ | **DEV-8 COMPLETE**: F-P4T3-1/2/3 fixed + pinned repros green; SpeechPipeline 542 lines (server STT→Apple fallback, TTS bridge→device→text-only, language auto); VAD wired (VADClipProcessor, fmt-chunk pinned pcm_s16le/mono/16k); P6-T1 handoff: configureServerSTT injection |
| P4-T3 | DONE | G1 pass · G2 characterized (honest 16/16 immediate-green accounting — no Sources ownership; contract gaps → findings with executable repros tests 7/11/12/16) · G3 pass (ISOLATED 489/489: 104+385; guards 5/5 orchestrator-self-verified; main tree blocked by P5-T1 in-flight → combined re-run at integration) · G4 pass (trace artifact begun→ended→resume→release; manual matrix BLOCKED DEV-3 with per-scenario substitutions) · G5 n/a | — | docs/merge-evidence/P4-T3/ | 16 tests/556 lines; FINDINGS F-P4T3-1/2/3 (owner bugs) → remediation folded into P4-T2 (DEV-8); 4 handoff items characterized |
| P4-T4 | DONE | G1 pass · G2 n/a (benchmark) · G3 pass (footprint owned-only; 4 medians spot-checked vs raw JSONL exact match) · G4 pass (black-box :18801/:18802 disposable + dummy tokens; 10 warm runs/scenario; reproducibility +2.8%/−3.1% WITHIN ~10%; cleanup verified — ports free, live bridge untouched, LAN IP redacted) · G5 n/a | — | docs/merge-evidence/P4-T4/ + docs/MERGE_PERFORMANCE.md | REAL numbers: S1 STT en **127.2**/el **152.4**ms median (real Cohere), S3 TTS ~1553ms server (real Chatterbox), S4 E2E en **1731.5**/el **1744.8**ms; quality en WER **0.0** (10/10 exact), el WER 0.1429 stable; NO numeric VB baseline exists → recorded as new internal baseline for P10-T4 (>10% rule); cold TTS 25s timeout → iOS fallback (config finding: preload recommended, bridge DO-NOT-EDIT) |
| P5-T1 | DONE | G1 pass · G2 pass (RED-A API absent → RED-B 39 assertion failures vs stubs → GREEN 148/148) · G3 pass (550/550 orchestrator-self-verified main tree, guards 5/5 end-state re-run) · G4 pass (black-box repo bridge :18799 + mock Hermes :18798: WS auth matrix 401/401/upgrade, session round-trip incl. cancel/reset, upload 204; contract-diff 16 rows file:line) · G5 pass (token audit: all channelToken sites header-only — orchestrator spot-verified 4/6; leak-sweep test pins lifecycle) | — | docs/merge-evidence/P5-T1/ | VisionBridgeTransport protocol + pure parser/backoff/multipart builders; ClaudeBridge kept + typealias VisionBridgeClient (full rename → P6-T1); P2-T3 handoff: 6 DONE · Keychain storage injection → P5-T2 · VAD resample → P4-T2 |
| P5-T2 | DONE | G1 pass (README-first step skipped — DEV-9) · G2 pass (RED API absent → GREEN 19/19; characterization 10/10 untouched) · G3 pass (isolated 569/569 + main-tree end-state 583/583 incl. parallel in-flight; guards 5/5 orchestrator-self-verified) · G4 pass (real UserDefaults probe 28/28; "johnak" grep ZERO orchestrator-self-verified; invalid-URL 35 cases) · G5 pass (no token-leak path: CodingKeys exclusion + byte-scan pins; residuals → P11/P12) | — | docs/merge-evidence/P5-T2/ | **F-KN-1 RESOLVED** (service com.personal.r0lling.capture; orphan-by-design documented); unified store + idempotent migration v1; SettingsView gateway section; sim build green |
| P5-T3 | DONE | G1 pass · G2 pass (RED-A 74× cannot-find → RED-B stub 27 assertion failures → GREEN; report's "38/38" = filter artifact — official PairingTests 32 funcs, suite RCKT 261/261 orchestrator-self-verified) · G3 pass (**663/663 main-tree orchestrator-self-run**; guards 5/5 self-run; sim build end-state SUCCEEDED) · G4 pass (openurl dummy-token pairing: app alive + LaunchServices resolves scheme; TOKEN LOG SCAN 0 app-side hits valid+hostile, harness echo excluded with evidence; hostile battery 4 URLs alive; manual tap-through BLOCKED — iOS confirmation alert headless, documented never faked) · G5 pass (F-KN-2 normalize-by-decoded-value; F-KN-4 static rejection reasons, token→secrets seam only) | — | docs/merge-evidence/P5-T3/ | VisionBridgePairing 244 lines (notification-observer, host allowlist loopback+RFC1918+link-local+CGNAT+.ts.net); Info.plist visionbridge+fb-viewapp; handoffs: P6-T1 session gating, P12-T2/T3 |
| P5-T4 | DONE | G1 pass · G2 pass (RED-A compile + RED-B stub 11/21 assertion failures → GREEN 21/21; honest characterization accounting: 10 pinned, not counted for G2) · G3 pass (main tree **721/721** = RCKT 282 + R0lling 439 incl. P6-T1 in-flight 37; guards 5/5 orchestrator-self-verified) · G4 pass (bridge-restart black-box :18800 kill -9: loss ~40ms, LIVE backoff 2/4/8s observed, recovery t=30s; token-mismatch battery 3/3 no-loop; manual network switching BLOCKED DEV-3 with substitutions) · G5 pass (no HIGH/CRITICAL; F-P5T4-1 Low pre-existing off-main deinit timer; F-P5T4-2/3 Info → P6-T1 handoffs sent) | — | docs/merge-evidence/P5-T4/ | 2 REAL gaps fixed: auth-rejection silent loop → typed VisionBridgeAuthError + no backoff (-1011→/activity probe); token rotation stale session → diff-supersede; 21 resilience tests |
| P6-T1 | DONE | G1 pass · G2 pass (RED 37 compile-fail → GREEN 37/37 first run; F-P5T4-3 red→green → 38/38; 3/3 correction budget respected) · G3 pass (isolated authoritative 701/701 = 663+38; **main tree orchestrator-self-verified 722/722** = RCKT 282 + R0lling 440; guards 5/5 ×2, ui contracts 113 files) · G4 pass (sim launch alive + pre-gate Wearables crash FOUND & root-caused → honest factory simulator gate, crash report preserved R7-clean; WIDE 18 Pro Max + NARROW 17e screenshots; VoiceOver table 12 elements source-grep proof; nav regression journal/fitness/wellness/today screenshot-verified, headless tap BLOCKED documented) · G5 n/a | — | docs/merge-evidence/P6-T1/ | CaptureAssistantView (692) + ViewModel (424, seams+factory) + LiveSession (162); 38 tests; AssistantView stays reachable via sheet (R8/D4 pinned by test); P5-T4 handoffs: F-P5T4-3 ADDRESSED, F-P5T4-2 partial→H-5; DEV-10 (debug hook); handoffs H-1..H-5 documented |
| P6-T2 | DONE | G1 pass · G2 pass (RED 38 error lines cannot-find → GREEN 17/17 first production run) · G3 pass (**739/739 orchestrator-self-verified** = RCKT 282 + R0lling 457; guards 5/5 first try, ui contracts 113 files) · G4 pass (oracle catalog parity **12/12 controls present, ZERO lost settings**; deferred items with written attribution (20-row table); sim launch + WIDE/NARROW screenshots; crash scan zero new; interactive tap-through BLOCKED DEV-3 documented) · G5 n/a | — | docs/merge-evidence/P6-T2/ | SettingsView 726 lines (TLS/model/frame-interval+quality/pause-threshold/STT-locale/TTS/mode-visibility sections); CaptureSettingsForm pure seam; token Keychain-only leak-test pinned; handoffs H-P6T2-1..5 → P7-T1/P8-T3/P6-T4 |
| P6-T3 | DONE | G1 pass · G2 n/a (design checkpoint) + promotion implementation red→green (g2-promotion.log: 1 failure → 0 failures) · G3 pass (**740/740** = RCKT 282 + R0lling 458; guards 5/5 post-change) · G4 pass (narrow 5-tab legibility screenshot: all labels legible, no clipping; prep agent's 13 source checks) · G5 n/a | — | docs/merge-evidence/P6-T3/ + docs/MERGE_UI_DECISIONS.md | USER DECISIONS recorded verbatim: **(a+) TAB promoted to 5th primary tab** (implemented: primaryDestinations + source-contract test) · **bgmode keep-as-is + conditional policy** (2 gaps OPEN-BY-POLICY, written justification = §6 Decision 2) |
| P6-T4 | DONE | G1 pass · G2 pass (RED 24× missing a11y API → GREEN 16/16; iteration-2 RED via controlled revert → GREEN) · G3 pass (**756/756 orchestrator-self-verified** = RCKT 282 + R0lling 474; guards 5/5 ×2) · G4 pass (13 elements audited + labels moved to ViewModel for macOS tests; contrast 24+ pairs: light==dark pixel-identical proven, 16 pass, FAILs FIXED in owned paths (mic caption 3.39→5.13, thermal 2.87→5.68, bubbles, telemetry, banner 4.36→6.07 pixel-verified deterministic fill); Dynamic Type XXXL: 21 semantic + 7 icon-only fixed; focus order + reduced motion guarded+pinned; manual VoiceOver BLOCKED DEV-3 documented) · G5 n/a | — | docs/merge-evidence/P6-T4/ | F-01..F-09 fixed (owned); **F-10 HANDOFF: SettingsView purple link 3.72:1 → P10-T5/T6**; 9 screenshots; stdlib PNG decoder substitution documented (PIL absent) |
| P7-T1 | DONE | G1 pass · G2 pass (RED cannot-find CaptureJournalPayload → GREEN 12/12; 1 correction iteration) · G3 pass (**782/782 orchestrator-self-verified** = RCKT 296 + R0lling 486; guards 5/5 ×2; sim build green) · G4 pass (2-process save→exit→recover probe 7/7 PASS; sim lifecycle terminate/reopen ×2 screenshots, 0 crashes; container readback meta==disk bytes 706 + SOI/EOI valid; tap-driven UI save + live DAT BLOCKED DEV-3 documented) · G5 n/a | — | docs/merge-evidence/P7-T1/ | EntrySource .glasses/.voice/.ai; SHA-256 dedupe (timestamp-excluded) + structural JPEG gate + typed outcomes (.apothikeftike/.dyploplotypo/.paraleipthike) + media rollback = NO silent loss; handoffs absorbed: P3-T1 #1/#2/#4 + H-2 partial (UI session-lifetime residual documented) |
| P7-T2 | DONE | G1 pass · G2 pass (RED compile-fail missing seams → GREEN 13/13; 2 test-side fixes logged) · G3 pass (**832/832 orchestrator-self-verified** = RCKT 304 + R0lling 528; guards 5/5; sim build green) · G4 pass (public-API probe: live-feed clip 1.578–1.591s = 5 frames × ~400ms PTS-derived, AVAsset.isPlayable ✓, sim clip playable; physical QuickTime/Photos + live-DAT-on-sim BLOCKED DEV-3) · G5 n/a | — | docs/merge-evidence/P7-T2/ | Live frames → appendSample via adapter latest-frame-wins; REAL gap fixed: sim→live switch didn't stop outgoing sim feed (teardownOutgoingFeed seam + honest post-switch reset); simulation fallback ZERO source changes (D4 pinned tests 8/9); DAT/** untouched (no PTS surface — honest arrival-derived timebase) |
| P7-T3 | DONE | G1 pass · G2 pass (RED 98 compile errors → GREEN 5/5; 1 test-side fix iteration) · G3 pass (isolated 861/861 = 304+557; live final **870/870 orchestrator-self-verified** incl. P7-T4 in-flight +9; guards 5/5 ×2; sim build green) · G4 pass (2-process probe 10/10 PASS: snap→estimate(fake structured)→save via REAL stack, post-restart recovery, attachment bytes==snap bytes, dedupe, model-missing/malformed write NOTHING; container readback SOI/EOI valid; manual snap BLOCKED DEV-3) · G5 n/a | — | docs/merge-evidence/P7-T3/ | Fail-closed vision nutrition: nil model → .modelMissing typed error BEFORE any estimate (no fabrication, instinct 72); structured VisionMealItem/Estimate (free text never parsed into macros); commits via P7-T1 journalCaptureOutcome router; heuristic output byte-identical (R8 pinned); handoffs H-P7T3-1/2 |
| P7-T4 | DONE | G1 pass · G2 pass (2 genuine REDs → GREEN 9/9; 7 characterization tests honestly not counted per §2; F-P7T4-1 finding) · G3 pass (baseline 865/865 + final **870/870 orchestrator-self-verified** = RCKT 304 + R0lling 566; guards 5/5 on both copies) · G4 pass (two-process probe **26/26 ALL PASS**: byte-identical restore vs on-disk truth, corrupted manifest fails closed with pre-seeded target untouched + no leftovers, Obsidian export byte-identical at file level; sim-container variant documented substitution DEV-3/10) · G5 n/a | — | docs/merge-evidence/P7-T4/ | Production delta **NONE** (engine already fail-closed, Obsidian format byte-stable — task PROVES preservation per contract); F-P7T4-1 date-resolution finding (owner JSONFileStorageService, out of scope); honest scope limit: manifest v1 no per-file hashes (same-size corruption undetectable by design) |
| P8-T1 | DONE | G1 pass · G2 pass (RED-A compile-fail → RED-B stub 34 assertion failures → GREEN 14/14) · G3 pass (770/770 at completion; orchestrator re-verified RCKT 296/296 incl. their 14; tree now 782 with P7-T1 in-flight; guards 5/5) · G4 pass (policy matrix probe 8/8 + live bridge-up/down signals; PRODUCTION WS turn-flow vs disposable bridge :18800 + dummy token; router delegation probe 14/14 typed 7204 errors, no fake data; manual BLOCKED DEV-3) · G5 n/a (PII → P8-T2) | — | docs/merge-evidence/P8-T1/ | AIRoutingPolicy 117 lines pure decision type (modality × availability); text→Hermes primary, **direct fallback NEW** (was dead end); voice/vision→bridge; modality isolation pinned (24-combination sweep); connectors UNCHANGED; handoffs: P8-T4 codes 7204/7205, activeProvider UI fate |
| P8-T2 | DONE | G1 pass · G2 pass (RED 8 failures/17 assertions vs unchanged sources → GREEN 29/29; real bugs fixed during red: sentence-final email, IBAN intl-prefix misread, dates corrupted as phones) · G3 pass (**819/819 at completion; orchestrator re-verified tree 832/832** = RCKT 304 + R0lling 528 incl. P7-T2 in-flight 13; guards 5/5) · G4 pass (PRODUCTION HermesConnector → loopback proxy 127.0.0.1:18803 dummy token, ZERO external sends; 640 exact wire bytes captured: 9/9 synthetic PII tokens ABSENT byte-level, [REDACTED]+prose+context PRESENT; manual BLOCKED DEV-3) · G5 n/a | — | docs/merge-evidence/P8-T2/ | Context OFF-by-default enforced via existing chain (pinned end-to-end, no builder flag); 5-entry cap + clamp; capture transcripts redacted outbound; documented boundary: bridge WS frames bypass builder (Transport handoff); honest miss-battery pinned as tests; OpenAIChatRequestBuilder UNCHANGED (already redacted at HEAD) |
| P8-T3 | DONE | G1 pass · G2 pass (RED-1 assertion-level 4 failures → RED-2/3 compile-fails → GREEN 20/20; 1 correction iteration) · G3 pass (**802/802 orchestrator-self-verified** = RCKT 304 + R0lling 498; guards 5/5; sim build green) · G4 pass (app-side probe: WS frame clean + OpenAI body system role; disposable bridge :18800 + Hermes proxy :18801 captured body system role + clean user text 5/5; sim render picker composes, 0 crashes; interactive tap-through BLOCKED DEV-3) · G5 n/a | — | docs/merge-evidence/P8-T3/ | ModePromptBuilder pure system-role path (empty prompt → nil preserves persona); AddCustomModeView (H-P6T2-4 absorbed + edit support); live ModeManager sync in VM; DEV-11 narrow amendment; handoffs: H-P8T3-1 bridge WS system field, H-P8T3-2 → P8-T4 (AIRouter.askAssistant systemPrompt), H-P8T3-3 shared ModeManager, H-P8T3-4 quickActions chips |
| P8-T4 | DONE | G1 pass · G2 pass (RED-A compile-fail → RED-B stub 13 assertion failures → GREEN 43/43; 0 product-side correction iterations) · G3 pass (**856/856 orchestrator-self-verified** = RCKT 304 + R0lling 552; guards 5/5) · G4 pass (black-box 26/26: typed 7204 no-fabrication, 7009 pre-network empty-model guard, 503→exactly 3 server-observed attempts, real 20s timeouts→bounded 7106, bridge UP→killed lifecycle; R14 disposable :18800/:18804, :18790 untouched; manual BLOCKED DEV-3) · G5 n/a | — | docs/merge-evidence/P8-T4/ | AIErrorTaxonomy 7204/7205 promoted + **7009 NEW** (real gap: empty model name was sent to provider pre-fix); AIRetryPolicy bounded (3 attempts, 0.4/0.8s capped-exponential); H-P8T3-2 absorbed (askAssistant systemPrompt E2E wire-proven); DEV-12 test-target placement |
| P9-T1 | DONE | G1 pass · G2 n/a (pure copy; existing 10 tests = suite) · G3 pass (pytest 10/10 orchestrator-self-verified, guards 5/5) · G4 pass (black-box :18799 curl+WS+simulator, R14 honored) · G5 n/a (→P12-T1) | — | docs/merge-evidence/P9-T1/ | bridge 8 files byte-identical + R7 redactions in copied docs; venv py3.12+mlx-audio; `pip -e ".[dev]"` upstream packaging gap → P9-T2 fix |
| P9-T2 | DONE | G1 pass · G2 n/a (infra; YAML validation instead) · G3 pass (merge-check.sh **10/10 steps PASS exit 0**: build+test 870/870, guards 5/5, bridge pytest 10/10, xcodegen+xcodebuild sim, YAML parse, pip -e smoke) · G4 pass (fresh-clone self-containment **×2**: orchestrator takeover run G4_MERGE_CHECK_EXIT=0 + agent run appended) · G5 n/a | — | docs/merge-evidence/P9-T2/ + scripts/merge-check.sh | swift-ci.yml «DAT 1.0.1» wording 4× fixed → 1.1.0; pyproject [build-system] fix (DEV-13); hosted CI stays PENDING per R1 |
| P9-T3 | DONE | G1 pass · G2 n/a (docs) · G3 pass (no placeholders; secret scan CLEAN orchestrator-self-verified grep exit 1) · G4 pass (fresh-env walkthrough ALL steps executed: xcodegen / xcodebuild sim BUILD SUCCEEDED / swift build / fresh venv pytest 10/10 / run.sh --help / disposable :18807 auth battery / simulator.py / pairing URI three-way consistency; doc gaps fixed: Python 3.11+ requirement, DEVELOPER_DIR guidance, editable-install note, stale DAT/Xcode wording) · G5 n/a | — | docs/merge-evidence/P9-T3/ + README.md + docs/{SETUP,PRIVACY-SECURITY,ATTRIBUTION,PUBLIC-REPO-DECISION}.md | D2 public-repo decision recorded + leak gate (P13-T4) required before any push; permissions table 11 usage strings + 5 bgmodes (OPEN-BY-POLICY); .gitignore no additions needed |
| P10-T1 | DONE | G1 pass · G2 n/a (gate execution) · G3 pass (9 plan commands exit 0 per results.tsv + logs incl. XCTest 870/870; merge-check.sh in-tree **10/10 PASS**) · G4 pass (fresh-clone self-containment **G4_MERGE_CHECK_EXIT=0** — orchestrator takeover re-run after session death killed first attempt mid pip-install) · G5 n/a | — | docs/MERGE_VERIFICATION.md + docs/merge-evidence/P10-T1/ | Suite 870/870 · guards 5/5 · pytest 10/10 · sim BUILD SUCCEEDED · R7 log scan clean · hosted CI PENDING per R1 |
| P10-T2 | DONE | G1 pass · G2 n/a (matrix execution) · G3 pass (**17/17 rows: 13 PASS + 4 BLOCKED-substituted DEV-3, 0 FAIL, 0 crashes, 0 data loss**; probes persistence 15/15 + timecapsule 12/12 + speech 15/15 + bridge black-box 28/28) · G4 pass (5-scenario fresh re-run sample: token-expired 6/6, corrupted backup 9/9, speech probe fresh recompile, timecapsule fresh recompile, black-box fresh process — all exit 0; orchestrator independently re-ran persistence probe: ALL PASS) · G5 n/a | — | docs/MERGE_FAULT_MATRIX.md + docs/merge-evidence/P10-T2/ | Documented gaps: TimeCapsuleEngine no committed unit tests (probe = evidence); manifest v1 no per-file hashes (inherited P7-T4 scope limit); hardware slices (#5 TCC, #6-#9) → P10-T3 device matrix |
| P10-T3 | DONE | G1 pass · G2 n/a (docs) · G3 pass (§5 matrix 14 scenarios: **6 BLOCKED-hardware DEV-3 / 4 VM-executed / 4 VM-substituted, 0 false passes**; MockDevice MCP evaluated **NOT FEASIBLE in-VM** — script absent from resolved package + app hosts no test server, decisive evidence) · G4 pass (4 fresh re-verification methods exit 0: probe recompile, encrypted/stores tests 28/28, MockDevice claim recheck orchestrator-self-verified, 3 fresh sim launches + screenshots) · G5 n/a | — | docs/DEVICE_TESTS.md §5 + docs/merge-evidence/P10-T3/ | Sim UI evidence: assistant/settings/journal screenshots; journal entry survives 3 restarts + reinstall; headless taps BLOCKED documented (DEV-10 precedent) |
| P10-T4 | DONE | G1 pass · G2 n/a (benchmark) · G3 pass (10 runs/metric: cold 734.2ms, warm 768.1ms, STT en 117.8/el 141.2ms, TTS E2E ~1654/1636ms, memory footprint 28MB median; battery/thermal BLOCKED-hardware DEV-3 with TelemetryMapping 23/23 substitute; all 14 medians recompute from raw JSONL) · G4 pass (frame latency re-run CONSISTENT +0.4%; STT re-run CONFOUNDED by omlx-server CPU contention — documented finding, main result stands; cold start supplementary consistent) · G5 n/a | — | docs/MERGE_PERFORMANCE.md §P10-T4 + docs/merge-evidence/P10-T4/ | Baseline consistency vs P4-T4: ALL IMPROVED ≤10% (host variance, bridge unchanged) — accept criterion MET; new internal baseline recorded; fps readout undershoot finding documented (adapter windowing) |
| P10-T5 | DONE | G1 pass · G2 n/a (QA docs) · G3 pass (7/7 scenarios verdicts: VoiceOver PASS w/ substitution, DT XXXL PASS capture UI, contrast PASS except carried F-P10T5-01, dark mode pixel-proven, small/large PASS, Greek/English FINDING Medium, reduced motion PASS capture UI) · G4 pass (3 contrast pairs re-measured fresh 14.96 PASS / 3.92 FAIL carried / 7.21 PASS; a11y tests 16/16 fresh) · G5 n/a | — | docs/MERGE_QA_UI.md + docs/merge-evidence/P10-T5/ | 6-finding remediation backlog (fixes out of scope): F-P10T5-01 purple link 3.92:1 (fix accentLavender 7.21:1) · -02 mixed-language UX (PRODUCT DECISION) · -03 fixed legacy text · -04 unguarded animations · -05 unnamed TextEditor · -06 RayBanInstructionsView still missing (port or accept) |
| P10-T6 | DONE | G1 pass · G2 n/a (validation docs) · G3 pass (**7 flows + today baseline: 6 FUNCTIONAL, permissions BLOCKED-substituted (DEV-3); 180/180 flow tests fresh; 15 screenshots zero blank renders**) · G4 pass (3 test filters re-run fresh: 39/39 + 14/14 + 13/13 → exit 0; 2 fresh screenshots; crash scan none) · G5 n/a | — | docs/MERGE_QA_UI.md §P10-T6 + docs/merge-evidence/P10-T6/ | VM-substituted taps (DEV-10); journal save→reopen byte-identical (md5 a21842de…); XCUITest target recommended as post-merge backlog for real-tap E2E; physical Device Hub DEV-3-blocked |
| P10-T7 | DONE | G1 pass · G2 n/a (validation) · G3 pass (**25/25 contract steps PASS ×2 identical runs**: WS auth matrix 401/401/upgrade, image+audio upload 204→thinking/reply, REAL Cohere STT exact transcript, REAL Chatterbox TTS file 158444B RIFF pcm_s16le 24kHz, /activity+/models+/hermes/info, no-token 401 matrix ×7, Hermes-down graceful typed reply + bridge alive) · G4 pass (full sequence re-run fresh :18807/:18808 — field-preserving diff IDENTICAL) · G5 n/a | — | docs/MERGE_VERIFICATION.md §P10-T7 + docs/merge-evidence/P10-T7/ | Documented pre-existing deviation: /transcribe language=auto echo (P4-T4 finding; bridge DO-NOT-EDIT); TTS via --preload-tts per cold-load 25s finding; iOS-fallback documented as degradation mode |
| P11-T1 | DONE | G1 pass · G2 n/a (docs) · G3 pass (10 assets/8 boundaries/35 scenarios counted; orchestrator spot-checked asset table) · G4 pass (12/12 spot-checks; orchestrator re-verified CaptureConfig:5 + server.py:137-138) · G5 n/a (modeling; execution → P11-T2..T5/P12) | — | docs/merge-evidence/P11-T1/ | Threat model 389 lines; F-KN-1..9 carried forward; P12 handoff index (35 scenarios, 32 VM-executable) |
| P11-T2 | DONE | G1 pass · G2 n/a (review) · G3 pass (register: **0 Critical, 0 High, 1 Medium F-1** orphaned TTS WAVs REPRO'D ×3, 13 Low, 1 Info, 2 hypotheses; **22 verified-mitigated** test-cited) · G4 pass (F-1 confirmed ×2 methods; F-2/3/6/11+caps+traversal verified ×2 TestClient 27/27 + live curl; F-6 log-leak confirmed ×2) · G5 = this review | — | docs/merge-evidence/P11-T2/ | F-6: `?token=` leaked verbatim to access log (no first-party client uses query tokens — header-only pinned); F-1 fix suggestion: unlink-before-pop or dir-sweep GC; cross-flag orphaned T4 proxy PID 5884 :18801 REAPED by orchestrator |
| UD-1 | DONE | G1 pass · G2 pass (RED 130 failures → GREEN 69/69 filtered) · G3 pass (**898/898** = RCKT 304 + R0lling 594; guards 5/5 ×2) · G4 pass (4 screenshots Greek UI both devices; sim build green) · G5 n/a | — | docs/merge-evidence/UD-1-2/ | ~90 user-facing strings localized (superset of red-team's 17); glossary kept + documented refinements; residuals (CaptureKit mapping labels) = follow-up; test-pin deviation DEV-14 approved |
| UD-2 | DONE | G1 pass · G2 n/a (port; covered by UD-1 gates) · G3 pass (shared 898/898 + guards) · G4 pass (settings §1 entry render screenshots; sheet tap BLOCKED headless → source/build-level verification, BL-5/XCUITest can close) · G5 n/a | — | docs/merge-evidence/UD-1-2/ + Sources/R0lling/UI/Capture/RayBanInstructionsView.swift | RayBanInstructionsView ported faithfully + translated (12 steps + troubleshooting + Meta AI link); entry «Οδηγίες σύνδεσης» in SettingsView §1; accentLavender adaptation (7.21:1 precedent) |
| UD-3 | DONE | G1 pass · G2 pass (RED 35 assertion failures → GREEN; R11 3/3 resolved) · G3 pass (**884/884** = RCKT 304 + R0lling 580; guards 5/5 ×2; sim build green) · G4 pass (contrast measured before/after **3.92 FAIL → 7.21 PASS**; bubble link-injection render screenshot; reduce-motion guard proof) · G5 n/a | — | docs/merge-evidence/UD-3/ + source fixes | Closes F-P10T5-01/03/04/05 + F-P11T3-1 (user decision 2026-12-09); SITE-level contrast fix (token rejected: guard pins Theme + ~30 non-owned consumers); pure sanitizeBubbleText + Text(verbatim:) seam; residual fixed-size sites inventoried for polish wave |
| P11-T3 | DONE | G1 pass · G2 n/a (red team) · G3 pass (**5 attacks: 4 blocked + 1 partial Low, ZERO Critical leaks**; wire bodies prove no tool surface; cap-5 context with canaries absent byte-level; zero auto-fetch; TTS input = reply text only) · G4 pass (wire probe run2 38/38 + driver 7/7 identical verdicts on fresh ports) · G5 n/a (this IS the red team; P12 verifies fixes) | — | docs/merge-evidence/P11-T3/ | F-P11T3-1 Low: bubble markdown-linkify phishing affordance (fix: Text(verbatim:) or strip link syntax) → remediation backlog; F-P11T3-2/3 Info → P11-T4/P12 |
| P11-T4 | DONE | G1 pass · G2 n/a (red team) · G3 pass (**9/9 checks: zero Critical/High; 5 findings all Low/Info** — transcripts in bridge stderr, app-switcher snapshot risk, plaintext backups CUFA-only, bridge→Hermes unredacted loopback, probe evidence-quality note; **10 verified-mitigated**) · G4 pass (3 fresh re-runs: AI payload byte-level 9/9 PII absent; logs/transcripts repro + 401 boundary holds; temp set-diff after confounded-run diagnosis) · G5 n/a | — | docs/merge-evidence/P11-T4/ | Run1 "LEAK 123456780" RESOLVED = fixture bug (checksum-invalid AFM survives by design, AADE algorithm re-verified); orchestrator note: prior evidence (P2-T1/P4-T4/P5-T2/T3) contains host LAN IPs → R17 leak gate must catch at future push |
| P11-T5 | DONE | G1 pass · G2 n/a (red team) · G3 pass (**ZERO real secrets**: tree + 119 revs + all 1,593 blobs manual battery (gitleaks/trufflehog absent); pip-audit 63 deps clean; DAT pin single 1.1.0 re-verified statically; licenses byte-identical/attributed; npm N/A zero-dep stub) · G4 pass (3 fresh scan methods: independent pattern set, all-object blob scan incl. unreachable objects, branch-only range — caught macOS git grep `\b` false negative) · G5 n/a | — | docs/merge-evidence/P11-T5/ | LAN-IP disposition: acceptable-for-local-repo, **MUST redact + history-rewrite before any public push** (6-point P13-T4 checklist in secrets-scan-summary §3); all hits triaged dummy/FP; P5-T2/T3 recon correction (synthetic IPs only) |
| P11-T6 | DONE | G1 pass · G2 n/a (report) · G3 pass (**38 severity-ranked findings: 0 Critical/High, 5 Medium, 28 Low, 5 Info; 0 rows without owner/acceptance — Accept criterion MET**; 32 verified-mitigated cited) · G4 pass (11/11 independent cross-checks with file+line cites) · G5 n/a | — | docs/MERGE_RED_TEAM_REPORT.md + docs/merge-evidence/P11-T6/ | Owner mapping: UD-1/2/3 + P12-T1..T6 + BL-1..5 backlog; **PD-1 push-gate** (LAN-IP redact + history-rewrite before any public push); retest matrix 24 rows; accepted-risk documented (F-14, F-P11T3-2, F-P11T4-4/5, manifest-hash, /transcribe-echo) |
| P12-T1 | DONE | G1 pass · G2 n/a (pentest) · G3 pass (**16/16 checklist attempted; ZERO Critical/High**; Medium: H-1/NF-2 upload amplification 30MP→+164MB RAM, F-1 live orphaned WAVs ×3 confirmed, plaintext-ws+bearer documented tradeoff; Low batch F-2/3/4/6/11 etc.) · G4 pass (5 attack classes re-verified fresh :18803; P11-T2 retests F-1/2/3/4/6/11 + H-1 ALL CONFIRMED vs live code) · G5 n/a | — | docs/merge-evidence/P12-T1/ | Bounds documented (flood 25 conn/300 msg, slowloris 3 conn/8s); cleanup verified (ports free, :18790 PID 935 untouched, server.py sha256 unchanged); P12-T6 handoff priority: F-1 unlink fix → NF-2 pixel cap → F-14 user decision → Low batch |
| P12-T2 | DONE | G1 pass · G2 n/a (pentest) · G3 pass (**14/14 checklist attempted; ZERO Critical, ONE HIGH F-P12T2-1 pairing host-policy bypass — blocks release → P12-T6**; Low F-P12T2-2 print() leak; remainder NONE/Info) · G4 pass (4 fresh re-runs: pairing probe 10/10, TimeCapsule 12/12, EncryptedDiary 11/11, Shamir 16/16) · G5 n/a | — | docs/merge-evidence/P12-T2/ | F-P12T2-1: `applyPairingURL` (SessionViewModel:493-512) applies host/port/token with NO host policy + persists (double consumer bypasses VisionBridgePairingHandler allowlist; silent — UI never shows host); fix direction: gate via host policy or remove double consumer + characterization test; ML-1..4 method limits documented (DEV-3) |
| P12-T3 | DONE | G1 pass · G2 n/a (pentest) · G3 pass (**11/11 attempted; ZERO Critical, zero new High, ONE Medium F-P12T3-4** token replay/no expiry/restart-persistence; Low F-P12T3-1/2/3; positives preserved: no offline cache, no retry storm) · G4 pass (MITM/replay/sniff re-run fresh ports; G4.4 harness bug transparently fixed + incidentally re-confirmed F-3) · G5 n/a | — | docs/merge-evidence/P12-T3/ | F-14 accepted-risk QUANTIFIED (Bearer cleartext in upgrade header; MITM reply-replacement + transcript injection undetected — no message auth); ML-A..D method limits (no-root ARP, DEV-3 glasses static-only); PD-1 flag: LAN IP in 4 startup banners → P13-T4; handoff: F-P12T3-4 rotation/expiry fix → P12-T6 |
| P12-T4 | DONE | G1 pass · G2 n/a (pentest) · G3 pass (**12/12 attempted; ZERO Critical/High; NO release blocker**; Low F-P12T4-1 12 documented PII misses, Info F-P12T4-2 spoofed model field; retests explicit: P11-T3 A1/A2/A4/A5 BLOCKED-CONFIRMED, A3 + UD-3 sanitize fix CLOSED verified) · G4 pass (run2 identical: driver 13/13 ×2, sanitize/engine probes fresh) · G5 n/a | — | docs/merge-evidence/P12-T4/ | F-P11T4-3 remains OPEN (bridge→Hermes unredacted at runtime; threat-model doc update → P12-T6); F-P12T4-3 docs staleness; ML-1..5 method limits documented |
| P12-T5 | DONE | G1 pass · G2 n/a (pentest) · G3 pass (**6/6 attempted; ZERO Critical/High**; Low F-P12T5-1 backup = unauthenticated trust root (same-size media byte-flip + content injection ACCEPTED on restore — demonstrates F-P7T4-1 manifest-hash limit); print() leak new instance CameraManager:243; F-1 re-confirmed OPEN; deletion=unlink-only INFO expected-iOS) · G4 pass (5 fresh re-runs: new tamper probe unique fixtures, new sim BD9A02D8, F-1 re-confirm :18811) · G5 n/a | — | docs/merge-evidence/P12-T5/ | Fix direction F-P12T5-1: manifest v2 per-file hashes/HMAC → P12-T6; ML-1..4 method limits documented |
| P12-T6 | DONE | G1 pass · G2 pass (6 Swift + 12 bridge reds → green per fix) · G3 pass (**908/908** = R0lling 604 + RCKT 304; guards 5/5; bridge pytest **24/24**; sim build green) · G4 pass (retest matrix 6 probe runs all exit 0: F-P12T2-1 **13/13 evil-host REJECTED**, F-P12T3-4 replay FAILS post-expiry, F-1 no orphan, NF-2 30MP→400 RSS+80KB, F-P12T5-1 T1/T3 REJECTED + v1 compat) · G5 pass (self-adversarial found+fixed 2 issues in own fixes: token-file O_TRUNC mode, WS counter leak) | — | docs/MERGE_PENTEST_REPORT.md + docs/merge-evidence/P12-T6/ | **Accept criterion MET: zero open Critical/High**; F-14 user accepted-risk documented; residuals (F-15, F-P12T3-2 script, F-P12T3-3) documented with owners in closure §5; positive controls preserved |
| P13-T1 | DONE | G1 pass · G2 n/a (audit) · G3 pass (**DoD 15/15 PASS, 0 fail** — live-verified: 908/908 suite fresh scratch, 24/24 bridge pytest, sim BUILD SUCCEEDED, no-push origin/main==d064f28 + 75 local commits, oracle clean @777c6b8, ledger 58/58, inventory 82 VERIFIED + 21 PORTED / 0 MISSING) · G4 pass (5 independent re-verifications via different commands: --list-tests, pytest --collect-only, git plumbing reflog/FETCH_HEAD, ledger file loop, inventory regex counts) · G5 n/a | — | docs/MERGE_FINAL_AUDIT.md + docs/merge-evidence/P13-T1/ | DEV-1..14 all justified; residuals w/ owners (F-15, VisionBridgeClient print, F-P12T3-2/3, F-7, status.html); PD-1 push-gate pending (P13-T4); goal closure pending T2→T3→T4 |
| P13-T2 | DONE | G1 pass · G2 n/a (packaging) · G3 pass (**version 1.0.0→1.1.0 build 2** — Info.plist sole source, plutil-lint OK; CHANGELOG.md + RELEASE_NOTES.md new; unsigned xcarchive 45M + IPA 7.9M OUTSIDE repo; plutil inside archive+IPA = 1.1.0/2/com.personal.r0lling) · G4 pass (fresh second archive: **identical main-executable SHA-256 b0b6c89c…** = true binary reproducibility) · G5 n/a | — | docs/RELEASE_NOTES.md + CHANGELOG.md + docs/merge-evidence/P13-T2/ | NO-upload attested (no altool/notarytool/TestFlight/App Store Connect/push); publishing requires signing + explicit user authorization AFTER P13-T4 leak gate (PD-1/R17) |
| P13-T3 | DONE | G1 pass · G2 n/a (docs) · G3 pass (7/7 sections, zero placeholders; oracle live-verified: origin/main=d064f28 baseline + NO upstream + 78 local commits; vision-bridge clean @777c6b8) · G4 pass (8/8 evidence-index entries exist on disk) · G5 n/a | — | docs/MERGE_HANDOFF.md + docs/merge-evidence/P13-T3/ | Open items: 8 residuals w/ owners + PD-1 push-gate + ML limits + F-14 accepted-risk; resume pointers (CONTINUITY/§13/protocol/FINAL_AUDIT) |
| P13-T4 | DONE | G1 pass · G2 n/a (gate) · G3 pass (**post-redaction tree: ZERO real-host IPs, ZERO in-scope user paths; 192 files / 13,442 replacements (DEV-15 authorized batch, docs-only); suite 908/908 + guards 5/5 post-redaction**) · G4 pass (independent re-scan: octet-bounded IPv4 validator + any-username regex + entropy battery → same verdict) · G5 n/a · **G7 CONDITIONAL PASS — push FORBIDDEN until redaction commit + history rewrite (filter-repo, rewrites ALL hashes) + explicit user authorization (R17/R1/PD-1)** | — | docs/MERGE_LEAK_GATE.md + docs/merge-evidence/P13-T4/ | Findings F-P13T4-01..06 dispositioned (Mach-O probe binary removal pre-push, gitignore gaps .iso-*/.build-p*/build-sim-*); history-rewrite plan with exact commands documented; NO push inside this goal |
| BND-1 | DONE | G1 pass · G2 pass (RED 3 tests/2 failures on §4 scans → GREEN 3/0) · G3 pass (**910/910** = RCKT 304 + R0lling 606; guards 5/5; compile clean; **sim BUILD SUCCEEDED** iOS Simulator single attempt, .app universal binary x86_64+arm64) · G4 pass (fresh boundary grep zero hits + portable cancellation probe PASS + live capability preserved) · G5 n/a | — | docs/merge-evidence/BND-1/ | §4 boundary remediation (post-audit): MetaDATStreamBridge DELETED; MetaGlassesAdapter rewritten simulation-only (D4); SettingsView gate → GlassesAdapterFactory.isLiveGlassesAvailable; live capability preserved via LiveMetaGlassesAdapter/RayBanManager (unchanged, iOS-linked confirmed). PRE-EXISTING finding (NOT BND-1): run_portable_source_probes.sh ai-privacy block broken since P8 (AIRouter imports RCKT, probe lacks the module) — deferred out of scope |

**Status values:** `TODO`, `IN_PROGRESS`, `BLOCKED`, `DONE`.
**Gates:** `pass`, `fail`, `blocked`, `n/a`.
Ένα missing gate δεν είναι pass.
