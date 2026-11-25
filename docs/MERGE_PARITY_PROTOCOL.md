# MERGE PARITY PROTOCOL — πώς τρέχουμε και διατηρούμε το parity sweep

Πρότυπο λειτουργίας για το μόνιμο μηχάνημα σύγκρισης «κανένα feature δεν χάνεται» (R15, G6). Εργαλείο: `scripts/parity_sweep.py` (read-only, stdlib-only, Python 3.9). Αναφορά απογραφής: `docs/MERGE_FEATURE_INVENTORY.md`.

## 1. Πότε τρέχει (υποχρεωτικό)

Στο **τέλος κάθε φάσης P1–P13** του master execution goal (§8), πριν κλείσει η φάση:

1. Τρέξε το sweep (βλ. §2).
2. Ενημέρωσε το `docs/MERGE_FEATURE_INVENTORY.md`: **κάθε gap → νέο task** στον §13 ledger **ή γραπτή αιτιολόγηση** (written justification) στη στήλη evidence της αντίστοιχης γραμμής.
3. Επιβεβαίωσε ότι **καμία γραμμή `MISSING` δεν ανήκει σε ήδη κλειστή φάση** — αλλιώς η φάση παραμένει ανοιχτή και δεν προχωράς στην επόμενη.
4. Έλεγξε λειτουργικά UI/backend (simulator + runtime logs κατά DEV-3· physical device probes μόνο όπου επιτρέπεται) και κατέγραψε αποτελέσματα.
5. Αποθήκευσε diff, αποφάσεις και evidence στο `docs/merge-evidence/parity/P<n>/`.

Επιπλέον runs: μετά από κάθε task που αγγίζει Swift sources ή bridge routes (προαιρετικό αλλά συνιστώμενο), και στο P10-T1 ως μέρος του πλήρους local gate.

## 2. Πώς τρέχει

```sh
cd ~/antigarvity/R0lling
python3 scripts/parity_sweep.py                      # markdown report στο stdout, exit 1 αν υπάρχουν gaps
python3 scripts/parity_sweep.py --json                # machine-readable output (για automation/CI)
python3 scripts/parity_sweep.py --out /path/report.md # εγγράφει και σε αρχείο
```

- **Default paths:** `--source-a` = το R0lling repo (πίνακας του script), `--source-b` = `~/vision-bridge` (override: flag ή env `PARITY_VB_REPO`), `--merged` = `--source-a` (baseline κατάσταση — το merged repo είναι το ίδιο το R0lling branch `merge/vision-bridge`).
- **Μετά το P9-T1** (που φέρνει το `bridge/` μέσα στο merged repo) το sweep παραμένει έγκυρο: τα bridge endpoints του source B θα σταματήσουν να είναι gaps μόλις εμφανιστούν στο merged repo.
- **Read-only εγγύηση:** το script δεν γράφει σε κανένα scanned repo (μόνο stdout/--out). Μην το τρέχεις με `--out` μέσα στο `~/vision-bridge` (R10).
- **Exit codes:** `0` = πλήρες parity (κανένα gap) · `1` = βρέθηκαν gaps (αναμενόμενο κατά τη διάρκεια του merge) · `2` = error (missing/unreadable path).
- **Tests:** `python3 -m pytest scripts/test_parity_sweep.py -q` (fixture repos στο tmp_path· ποτέ αγγίζει το πραγματικό vision-bridge).

## 3. Τι συγκρίνει (signals)

| Kind | Περιεχόμενο |
|---|---|
| `swift_type` | public/open Swift types (struct/class/enum/protocol/actor) ανά module |
| `swift_func` | public/open Swift functions |
| `swift_view` | SwiftUI `struct X: View` / `struct X: App` |
| `endpoint` | bridge routes: aiohttp `add_get/add_post/...`, `add_route("*",…)`, `request.path ==`, Flask `@app.route` |
| `plist_usage` / `plist_scheme` / `plist_query_scheme` / `plist_bgmode` | Info.plist permissions, URL schemes, queried schemes, background modes |
| `bundle_id` | literal CFBundleIdentifier ή PRODUCT_BUNDLE_IDENTIFIER (project.yml) |

Gaps = signals στα (A ∪ B) που λείπουν από το merged repo M. Γνωστοί περιορισμοί (multi-line conformances, comments/strings false positives) είναι τεκμηριωμένοι στο docstring του `scripts/parity_sweep.py` — το oracle είναι σκόπιμα απλό· η σημασιολογική επαλήθευση γίνεται στα functional checks των φάσεων.

## 4. Ροή gap → task / αιτιολόγηση

Για **κάθε** gap που εμφανίζεται σε phase sweep:

1. **Χαρτογράφηση:** βρες την αντίστοιχη γραμμή στο `docs/MERGE_FEATURE_INVENTORY.md` (ή πρόσθεσε νέα γραμμή με πλήρη coverage — feature, πηγή, αρχεία, owner, φάση).
2. **Απόφαση (μία από δύο):**
   - **Νέο task:** το feature πρέπει να φτάσει στο merged repo → πρόσθεσε γραμμή στον §13 ledger (`docs/MERGE_PLAN_R0LLING_VISION_BRIDGE.md`) με task ID, owned paths και acceptance.
   - **Written justification:** το gap είναι σκόπιμο (π.χ. bundle id divergence, test files, DAT version που δεν είναι signal) → κατέγραψε την αιτιολόγηση στη στήλη evidence της γραμμής του inventory. Παράδειγμα baseline: bundle id `com.johnak.visionbridge` δεν μετεγγράφεται (το merged app κρατά `com.personal.r0lling`).
3. **Καμία γραμμή `MISSING` μιας κλειστής φάσης δεν περνάει** (βήμα 3 του §1). Αν εμφανιστεί, η φάση reopen-άρεται και παραμένει ανοιχτή.
4. **Evidence:** το diff του sweep αποθηκεύεται στο `docs/merge-evidence/parity/P<n>/` (markdown ή `--json`).

## 5. Ποιος συντηρεί τι (ownership)

- **Orchestrator:** τρέχει το sweep στο τέλος κάθε φάσης, ενημερώνει το `docs/MERGE_FEATURE_INVENTORY.md` (μήτε sub-agent το αλλάζει εκτός αν του δοθεί ρητά ownership), κρατά τον §13 ledger και τις αποφάσεις gap→task/justification.
- **Sub-agents:** τρέχουν το sweep για task τους και αναφέρουν gaps στο handoff τους· δεν επεξεργάζονται το inventory ή τον ledger εκτός άδειας.
- **`scripts/parity_sweep.py` + tests:** κάθε change σε αυτά = task με TDD (red→green) και regression στα `scripts/test_parity_sweep.py`.

## 6. Συνδεδεμένα έγγραφα

- Master plan: `rolling_vision_merge_master_execution_goal.md` §8 (parity sweep block), §7 (ownership matrix).
- Deviations: `docs/MERGE_DEVIATIONS.md` (DEV-1..4· το DEV-3 επιβάλλει simulator-only testing).
- Baseline: `docs/merge-evidence/P0-T1/`· P0-T2 evidence: `docs/merge-evidence/P0-T2/`.
