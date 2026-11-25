# MERGE DEVIATIONS — ROLLING-VISION-MERGE

Καταγραφή κάθε απόκλισης από το master execution goal (`rolling_vision_merge_master_execution_goal.md`).
Κανένα DONE χωρίς καταγραφή here. Μορφή: `DEV-<n> | ημερομηνία | task | απόκλιση | αιτία | έγκριση`.

| ID | Ημερομηνία | Task | Απόκλιση | Αιτία | Έγκριση |
|---|---|---|---|---|---|
| DEV-1 | 2026-12-08 | P0-T1 | Όλες οι εντολές `swift`/`xcodebuild` τρέχουν με `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (Xcode 27.2) αντί για το default CLT. | Το CLT `swift-package` (Swift 6.3.3) αποτυγχάνει με dyld `Symbol not found: BuildServerProtocol…encodeToLSPAny` (exit 134) — προϋπάρχον environment defect, τεκμηριωμένο στο `docs/merge-evidence/P0-T1/swift-build-tests.log`. Το Xcode toolchain χτίζει πράσινο. | Environment workaround, καμία αλλαγή scope/κώδικα. Χρήστης ειδοποιημένος στο handoff. |
| DEV-2 | 2026-12-08 | P0-T1 | Baseline branch `merge/vision-bridge` από το **τοπικό** main `2d15951`, χωρίς fast-forward στο `origin/main` (που είναι 14 commits μπροστά). | Ρητή απόφαση χρήστη στο γκριλ (2026-12-08). | Χρήστης. |
| DEV-3 | 2026-12-08 | Όλες οι φάσεις | Testing **μόνο με simulator/VM** (iPhone 17/18 Pro simulators, iOS 27.x runtime). Φυσικά device probes (P1-T3, P3-T4, φυσικά μέρη P10-T3/P10-T6) θα σημειώνονται `BLOCKED` με αιτία «user policy: VM-only testing», ποτέ ψευδές pass. | Ρητή οδηγία χρήστη: «Για testing χρησιμοποιείς μόνο τα virtual machines τα οποία έχουμε.» | Χρήστης. |
| DEV-4 | 2026-12-08 | P0-T1 | Το §13 status ledger τηρείται στο repo copy `docs/MERGE_PLAN_R0LLING_VISION_BRIDGE.md` (εξ ολοκλήρου πίνακας 57 tasks), όχι στο πρωτότυπο `~/Downloads/rolling_vision_merge_master_execution_goal.md`. | R10: user αρχεία ανέπαφα. Το repo copy είναι ήδη παρόν (untracked) και το commitάρουμε ώστε το ledger να είναι trackable. Το Downloads αρχείο δεν αγγίζεται. | Αναγκαία προσαρμογή μηχανισμού ledger, καμία αλλαγή περιεχομένου πλάνου. |
| DEV-5 | 2026-12-08 | P0-T2 | Το parity sweep εντοπίζει **top-level non-private types**, όχι μόνο «public symbols» όπως λέει το γράμμα του contract. | Οι VB feature classes (RayBanManager, SpeechManager, ClaudeBridge κ.ά.) είναι *internal* στο app target· το G4 acceptance απαιτεί την ανίχνευσή τους ως gaps. Η απόφαση είναι τεκμηριωμένη στο docstring του `scripts/parity_sweep.py` και locked από test (d) με red proof. | Engineering decision εντός πλάνου (acceptance-driven), καμία αλλαγή scope. |
| DEV-6 | 2026-12-08 | P0-T2 | Γνωστή limitation του scanner: ομόωνυμα type ονόματα (π.χ. VB `SettingsView` vs R0lling `SettingsView`) ΔΕΝ FLAG-αρονται ως gap. | Name-collision by design· η semantic επαλήθευση παραπέμπεται ρητά στο P6-T2 (Settings consolidation) όπου ελέγχεται με πλήρη κατάλογο. | Τεκμηριωμένο στο `docs/MERGE_FEATURE_INVENTORY.md`· καλύπτεται από μεταγενέστερο task. |

## Χρήση
- Κάθε task που αποκλίνει από το πλάνο προσθέτει γραμμή ΕΔΩ πριν το commit.
- Κάθε φάση/audit ελέγχει ότι καμία απόκλιση δεν είναι anon.