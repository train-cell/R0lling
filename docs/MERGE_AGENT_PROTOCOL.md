# MERGE AGENT PROTOCOL — ROLLING-VISION-MERGE

> Μηχανικά αναγνώσιμο protocol για κάθε task του goal `ROLLING-VISION-MERGE`.
> Πηγή: master plan `rolling_vision_merge_master_execution_goal.md` (§0, §2, §4, §5, §6, §7, §9, §13).
> Γλώσσα: Greek prose, English technical terms. Δεν είναι μέρος του ledger (§13) — αυτός ο πίνακας ανήκει στον orchestrator.

---

## 1. Hard rules (R1–R17) — verbatim από plan §2

| ID | Κανόνας | Επεξήγηση / Τι απαγορεύεται |
|---|---|---|
| **R1** | **NO PUSH.** Απαγορεύονται `git push`, `gh pr create`, tags, releases, GitHub API mutations, deploy, publish. Branch: `merge/vision-bridge`. Όλα τα commits τοπικά. Εξαίρεση μόνο με ρητή εξουσιοδότηση χρήστη για συγκεκριμένη ενέργεια. | Μην τρέξεις καμία εντολή που στέλνει δεδομένα στο GitHub ή σε remote server. |
| **R2** | **HQ SKILLS.** Πριν από κάθε task, orchestrator και sub-agent φορτώνουν τα ισχύοντα HQ skills από το HQ catalog (`~/.claude/skills`). Καμία εργασία χωρίς δηλωμένο skill set στο handoff. | Διάβασε τα αρχεία `SKILL.md` πριν γράψεις κώδικα και γράψε στο report ποια χρησιμοποίησες. |
| **R3** | **TDD.** Κανένα behavior change χωρίς πρώτα αποτυχημένο test (Red) → ελάχιστη υλοποίηση (Green) → refactor. Καθαρές μετακινήσεις αρχείων ξεκινούν με characterization tests. | Μην γράφεις πρώτα την υλοποίηση και μετά το test. Πρώτα πρέπει να δεις το test να αποτυγχάνει. |
| **R4** | **UNIT TESTS ≠ ΑΠΟΔΕΙΞΗ.** Μετά το πράσινο unit suite απαιτείται ανεξάρτητη επαλήθευση με άλλη μέθοδο (black-box, e2e, device, fault injection, fuzz, manual, adversarial review). | Ένα mock test μπορεί να περνάει ενώ η εφαρμογή κρασάρει. Δοκίμασε πάντα και έξω από τα unit tests. |
| **R5** | **ΕΝΑΣ OWNER.** Ένα αρχείο γράφεται από έναν agent τη φορά. Παράλληλοι agents δουλεύουν σε ασύγκρουστα paths ή σε αντίγραφα. | Μην αφήνεις 2 sub-agents να κάνουν edit το ίδιο αρχείο (π.χ. `Package.swift` ή `AppState.swift`) ταυτόχρονα. |
| **R6** | **EVIDENCE OR IT DIDN'T HAPPEN.** Κανένα `DONE` χωρίς αποθηκευμένο output, log, screenshot ή report. | Μην γράφεις «τα tests πέρασαν». Αποθήκευσε το ακριβές terminal output στο `docs/merge-evidence/<TASK-ID>/`. |
| **R7** | **ΜΗΔΕΝ ΜΥΣΤΙΚΑ.** Ποτέ token, keys, `.env`, προσωπικά δεδομένα σε repo, logs ή commit messages. | Αν δεις token ή API key σε output, κάνε redact (`[REDACTED]`) πριν το αποθηκεύσεις. |
| **R8** | **ΚΑΝΕΝΑ FEATURE ΔΕΝ ΧΑΝΕΤΑΙ.** Πριν από κάθε αφαίρεση/migration ελέγχεται το feature inventory. | Μην σβήνεις screens, κουμπιά, ρυθμίσεις ή endpoints χωρίς να ελέγξεις το `MERGE_FEATURE_INVENTORY.md`. |
| **R9** | **ZERO GUESSING.** Πρώτα logs/traceback/grep/αναπαραγωγή → απόδειξη → διόρθωση. | Αν κάτι αποτύχει, διάβασε το ακριβές error/stacktrace. Μην αλλάζεις κώδικα «στα τυφλά». |
| **R10** | **ΜΗΔΕΝ ΔΙΑΓΡΑΦΕΣ.** Κανένα από τα δύο αρχικά repos/projects (`R0lling`, `vision-bridge`) δεν διαγράφεται, αρχειοθετείται ή τροποποιείται χωρίς ρητή εντολή. Μένουν μόνιμα ως read-only reference oracle. User αρχεία επίσης ανέπαφα. | Το `~/vision-bridge` είναι αυστηρά **read-only**. Μόνο αντιγραφή αρχείων από εκεί, ποτέ edit ή delete. |
| **R11** | **STOP ON BLOCKER.** Μετά από 3 αποτυχημένες διορθωτικές επαναλήψεις ή εξωτερικό blocker: σταμάτα, γράψε evidence + επόμενο βήμα. Όχι ατέρμονο retry. | Αν το ίδιο build/test σπάσει 3 φορές σερί, σταμάτα, γράψε `blocked.md` και ενημέρωσε τον orchestrator/χρήστη. |
| **R12** | **NO SCOPE CREEP.** Μηδέν άσχετα refactors/cleanup μέσα σε task. | Άγγιξε **μόνο** τα αρχεία που αναφέρονται στο `Owned` του τρέχοντος task. |
| **R13** | **SEPARATION OF DUTIES.** Ο red team / pentester δεν διορθώνει τα δικά του findings· η διόρθωση γίνεται από άλλον agent και επανελέγχεται από τον αρχικό. | Agent A βρίσκει το bug -> Agent B το διορθώνει -> Agent A ξανατρέχει το exploit για επιβεβαίωση. |
| **R14** | **LOCAL TEST INSTANCES ONLY.** Κάθε επίθεση/DoS test γίνεται σε disposable αντίγραφο (άλλο port, test token), ποτέ στο τρέχον live bridge (:18790). | Ποτέ μην χτυπάς το port `18790`. Σήκωσε ξεχωριστό instance π.χ. στο port `18799` με dummy token. |
| **R15** | **PARITY ORACLE.** Μετά από κάθε task/φάση γίνεται parity sweep: σύγκριση του merged repo με τα δύο αρχικά repos (read-only) και ενημέρωση του do list (`docs/MERGE_FEATURE_INVENTORY.md`). Καμία φάση δεν κλείνει με ανοιχτό parity gap. | Τρέξε το `scripts/parity_sweep.sh` στο τέλος κάθε φάσης πριν πας στην επόμενη. |
| **R16** | **UI & BACKEND FUNCTIONAL.** Το UI ελέγχεται λειτουργικά σε Xcode/Device Hub (πραγματικό tap flow, όχι μόνο compile) και το backend εκτελείται και δοκιμάζεται στο runtime (bridge up, WS, upload, STT/TTS). | Compile success ≠ λειτουργική εφαρμογή. Πρέπει να ανοίξει η οθόνη και να ανταποκριθεί. |
| **R17** | **LEAK GATE.** Πριν από κάθε μελλοντικό push/δημοσίευση: secret scan, personal-data scan (IPs, hostnames, paths, tokens, vault contents, screenshots), history scan και ρητή έγκριση χρήστη. Χωρίς gate δεν γίνεται push. | Ελέγχεις και το working tree και όλο το git history πριν από οποιοδήποτε push. |

---

## 2. Status & gate values (§13)

**Status values:** `TODO` | `IN_PROGRESS` | `BLOCKED` | `DONE`
**Gate values:** `pass` | `fail` | `blocked` | `n/a`

- **Missing gate ≠ pass.** Ένα gate που δεν έχει καταγραφεί δεν μετρά ως `pass`.
- **A test that never failed does not count for G2.** Ένα test που ποτέ δεν αποδείχθηκε red (αποτυχημένο) πριν το green δεν μετράει για G2 — βλ. plan §6.1 («Ένα test που περνά χωρίς να έχει δει την αποτυχία του δεν μετρά για G2»).
- **DONE** μόνο όταν G1–G4 περνούν (και G5 όπου ορίζεται). G6 απαιτείται για κλείσιμο φάσης. G7 απαιτείται μόνο πριν από μελλοντικό push.
- Task με αποτυχημένο ή μη ελέγξιμο gate → `BLOCKED` με `blocked.md`, ποτέ ψευδές `DONE`.

---

## 3. Evidence schema (plan §6.2)

Κάθε task ανοίγει τον φάκελο `docs/merge-evidence/<TASK-ID>/` πριν ξεκινήσει και κλείνει μόνο όταν περάσουν όλα τα απαιτούμενα gates. Template:

```markdown
# Evidence — <TASK-ID>

- **Status:** IN_PROGRESS | DONE | BLOCKED
- **Agent / Role:** <orchestrator ή sub-agent role>
- **Skills Loaded:** [skill_1, skill_2, ...]
- **Owned Paths Touched:** <λίστα αρχείων>
- **Commit Hash (local):** <hash ή N/A>

## Gates
- **G1 Contract:** pass
- **G2 TDD (Red → Green):** pass | n/a (`g2-tdd.log`)
- **G3 Regression:** pass (`g3-regression.log`)
- **G4 Independent Check:** pass | blocked (`g4-independent.log`)
- **G5 Adversarial:** pass | n/a (`g5-review.md`)

## Commands Run
1. `<εντολή 1>` → exit code 0
2. `<εντολή 2>` → exit code 0

## Notes / Deviations
- <τίποτα ή παραπομπή στο docs/MERGE_DEVIATIONS.md>
```

**Gate → αρχείο απόδειξης (plan §6.1):** G1→`README.md` · G2→`g2-tdd.log` · G3→`g3-regression.log` · G4→`g4-independent.log` (+ screenshots για UI/device) · G5→`g5-review.md` · G6→`docs/MERGE_FEATURE_INVENTORY.md` diff + `docs/merge-evidence/parity/P<n>/` · G7→`docs/MERGE_LEAK_GATE.md`.

**Blocked.md requirements (R11):** σε περίπτωση αποτυχίας/blocker, δημιούργησε `docs/merge-evidence/<TASK-ID>/blocked.md` με:
1. Ακριβές error/αιτία (πλήρες λάθος/stacktrace, redacted σε secrets).
2. Τι δοκιμάστηκε — έως 3 προσπάθειες (αριθμημένα, με αποτέλεσμα).
3. Προτεινόμενο επόμενο βήμα (ακριβής εντολή/αρχείο/κώδικας + αναμενόμενο signal).

Για UI/device tasks: αποθήκευσε και screenshots/βίντεο μέσα στον ίδιο φάκελο.

---

## 4. 8-step task execution cycle (plan §0.1)

1. **Έλεγχος Dependencies:** Επιβεβαίωσε στο §13 ledger ότι όλα τα `Depends` του task έχουν status `DONE`. Αν όχι → σταμάτα, μην ξεκινήσεις.
2. **Φόρτωση Skills (R2):** Διάβασε τα σχετικά `SKILL.md` από `~/.claude/skills` και γράψε στην αρχή του handoff: `SKILLS: [...]`.
3. **Άνοιγμα Evidence (G1):** Δημιούργησε τον φάκελο `docs/merge-evidence/<TASK-ID>/` και το `README.md` με status `IN_PROGRESS`. Ενημέρωσε το §13 σε `IN_PROGRESS` (orchestrator — όχι sub-agent).
4. **Red Step — TDD (R3, G2):** Πριν αλλάξεις κώδικα παραγωγής, γράψε το test που αποτυγχάνει (ή characterization test για μετακινήσεις). Τρέξε το και αποθήκευσε την αποτυχία στο `g2-tdd.log`.
5. **Green + Refactor Step:** Ελάχιστη υλοποίηση ώστε να περάσει το test. Refactor χωρίς να σπάσεις το test. Αποθήκευσε το pass output στο `g2-tdd.log`.
6. **Full Regression (G3):** Όλο το σχετικό test suite + build + static guards. Αποθήκευσε το πλήρες output στο `g3-regression.log`.
7. **Independent Check (R4, G4):** Έλεγχος **χωρίς** να βασίζεσαι στα unit tests (π.χ. black-box εντολή, simulator run, curl, fault injection, manual flow). Αποθήκευσε την απόδειξη στο `g4-independent.log` (και screenshots αν αφορά UI).
8. **Commit & Ledger Update:** Τοπικό git commit με μήνυμα `merge(<TASK-ID>): <σύντομη περιγραφή>`, ενημέρωση του `docs/MERGE_FEATURE_INVENTORY.md`, κλείσιμο του `docs/merge-evidence/<TASK-ID>/README.md` και status `DONE` στο §13 — **orchestrator only**, όχι sub-agent.

---

## 5. Sub-agent prompt template

Ο orchestrator **υποχρεούται** να περνά τη λίστα skills μέσα στο prompt κάθε sub-agent· sub-agent που δεν φορτώνει τα σχετικά skills δεν ξεκινά (plan §5, D6). Πρότυπο:

```text
TASK <TASK-ID> · <σύντομος τίτλος>
Workdir: ~/antigarvity/R0lling (branch merge/vision-bridge @ <base-commit>)

OWNED PATHS (ONLY these; R12):
- <path 1>
- <path 2>

SKILLS (R2 — read these SKILL.md files FIRST):
- ~/.claude/skills/<skill-id>/SKILL.md
- ...

TDD GATES:
- G2: <Red test → Green → Refactor, g2-tdd.log> | n/a (documentation/infra task)
- G3: <suite/build/static guards>
- G4: <independent black-box method> (g4-independent.log)
- G5: <adversarial review> | n/a

PARITY SWEEP REMINDER (R15/G6): μετά την ολοκλήρωση — parity sweep & ενημέρωση του feature inventory (orchestrator).
NO-PUSH REMINDER (R1): NO git commits/push/state-changing git. Read-only git OK.
LEAK-GATE REMINDER (R17): before any future push — secret scan, personal-data scan, history scan, explicit user approval.
STOP CONDITIONS (R11): 3 failed correction iterations → blocked.md (exact error, ≤3 attempts, next step). Never fake DONE.
EVIDENCE FOLDER (R6): docs/merge-evidence/<TASK-ID>/ with README.md (status IN_PROGRESS → DONE) + logs.
RULE: sub-agents NEVER commit or touch the §13 ledger (orchestrator does — R5 single owner).

CONTRACT:
1. <...>
2. <...>
```

**Rules:**
- Sub-agents **never** commit, push, tag, or modify the §13 ledger — ο orchestrator είναι ο μοναδικός owner (R5).
- Sub-agents **never** touch files outside their Owned Paths (R12).
- Sub-agents **never** edit `~/vision-bridge` (R10) or the Downloads master plan (R10 — user αρχείο).
- Sub-agents **never** put secrets in outputs/logs (R7) — redact with `[REDACTED]`.
- Stop conditions: R11 (3 failed correction iterations → `blocked.md`), εξωτερικός blocker → `BLOCKED` status.

---

## 6. Ownership matrix (plan §7)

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

## 7. Dependency boundaries (plan §4)

- `RollingCaptureKit` **δεν** κάνει `import R0lling`. Είναι αυτόνομο χαμηλότερο layer.
- `R0lling` **δεν** κάνει απευθείας `import MWDATCore` ή `import MWDATCamera`· όλο το DAT lifecycle περνά μέσα από το `RollingCaptureKit`.
- `Apps/R0llingApp` **δεν** περιέχει business logic (μόνο app entry point, Info.plist, entitlements, XcodeGen config).

---

## 8. Quick reference — gates (plan §6.1)

| Gate | Τι σημαίνει | Τεκμήριο |
|---|---|---|
| G1 Contract | Αποσαφηνισμένο goal, owned paths, interface, acceptance criteria πριν ξεκινήσει ο κώδικας. | `docs/merge-evidence/<TASK-ID>/README.md` |
| G2 TDD | Red → Green → Refactor. Κάθε νέο behavior έχει test που απέτυχε πρώτα. | `docs/merge-evidence/<TASK-ID>/g2-tdd.log` |
| G3 Regression | Ολόκληρο το suite + build + static guards πράσινα. | `docs/merge-evidence/<TASK-ID>/g3-regression.log` |
| G4 Independent | Έλεγχος με **άλλη μέθοδο**, χωρίς εμπιστοσύνη στα unit tests. | `docs/merge-evidence/<TASK-ID>/g4-independent.log` |
| G5 Adversarial | Δεύτερος agent που δεν έγραψε τον κώδικα προσπαθεί να τον σπάσει. | `docs/merge-evidence/<TASK-ID>/g5-review.md` |
| G6 Parity | Σύγκριση με τα δύο αρχικά repos· ενημερωμένο do list. | `docs/MERGE_FEATURE_INVENTORY.md` diff + `docs/merge-evidence/parity/P<n>/` |
| G7 Leak | Secret + personal-data + history scan. | `docs/MERGE_LEAK_GATE.md` |

---

## 9. Parallelization rules (plan §9) — verbatim

| Wave | Tasks | Σημείωση |
|---|---|---|
| 0 | `P0-T1` | Μόνο του |
| 1 | `P0-T2`, `P0-T3` | Παράλληλα (διαφορετικά docs) |
| 2 | `P1-T1 → P1-T2 → P1-T3` | `Package.swift` shared· device probe στο τέλος |
| 3 | `P2-T1 → P2-T2 → P2-T3` | CaptureKit skeleton |
| 4 | `P3-T1`, `P4-T1`, `P5-T1`, `P9-T1`, `P11-T1` | Διαφορετικά directories (DAT, Audio, Transport, bridge, docs) |
| 5 | `P3-T2`, `P4-T2`, `P5-T2` | Το `P5-T2` και `P6-T2` αγγίζουν `SettingsView` → serial |
| 6 | `P3-T3`, `P4-T3`, `P5-T3`, `P5-T4` | Ασύγκρουστα paths |
| 7 | `P6-T1 → P6-T2 → P6-T3 → P6-T4` | UI shared → serial |
| 8 | `P7-T1`, `P8-T1` | `AppState` owner: `P7-T1`· `P8` μόνο AI paths |
| 9 | `P7-T2`, `P7-T3`, `P8-T2`, `P8-T3` | Μετά το `P7-T1` |
| 10 | `P7-T4`, `P8-T4`, `P9-T2`, `P9-T3` | |
| 11 | `P10-T1 → P10-T2 → P10-T3 → P10-T4, P10-T5, P10-T6, P10-T7` | Device matrix όπου υπάρχει hardware |
| 12 | `P11-T2..P11-T5` παράλληλα → `P11-T6` | Red team ανεξάρτητοι reviewers |
| 13 | `P12-T1, P12-T2, P12-T3, P12-T4, P12-T5 → P12-T6` | Disposable instances |
| 14 | `P13-T1 → P13-T2 → P13-T3 → P13-T4` (μόνο με εξουσιοδότηση) | |

**Κανόνας R5:** Ένας agent γράφει κοινό αρχείο· οι άλλοι παραδίδουν patch/proposal ή δουλεύουν σε αντίγραφο.

**Εφαρμογή:** ο orchestrator μοιράζει *ασύγκρουστα* Owned Paths ανά wave (R12)· κοινό αρχείο (π.χ. `Package.swift`, `AppState.swift`, `SettingsView`) έχει έναν owner ανά wave. Sub-agents δεν κάνουν commit και δεν αγγίζουν το §13 ledger — αποκλειστική ευθύνη του orchestrator (R5).
