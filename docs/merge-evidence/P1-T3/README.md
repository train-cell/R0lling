# Evidence — P1-T3 (DAT lifecycle probe)

- **Status:** BLOCKED (βλ. `blocked.md` — hardware policy DEV-3, ποτέ ψευδές DONE)
- **Agent / Role:** orchestrator (local agent) — εκτέλεση VM-only probe
- **Skills Loaded:** [using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff]
- **Owned Paths Touched:** `docs/DEVICE_TESTS.md` (γραμμή DEV-16 + stale αναφορές DAT 1.0.1/CrashReporting που ακυρώθηκαν από το P1-T1), `docs/merge-evidence/P1-T3/**`
- **Commit Hash (local):** βλ. git log μετά το commit

## Gates
- **G1 Contract:** pass — plan §8 P1-T3 διαβασμένο· contract: cold start/registration/callback/reconnect/error paths σε πραγματική συσκευή.
- **G2 TDD:** n/a (hardware probe, καμία αλλαγή κώδικα).
- **G3 Regression:** n/a (docs-only αλλαγές· κανένα Swift αρχείο δεν πειράχθηκε — οι 5 guards και το suite επηρεάζονται μόνο από κώδικα).
- **G4 Independent Check:** pass (μερικό, VM-only) — black-box simulator probe με simctl: install/launch/openurl `metaWearablesAction` exit 0, app alive (PID 6166), 0 crash signatures, graceful DAT configure failure log. `g4-independent.log`.
- **G5 Adversarial:** n/a.

## Commands Run
1. `xcrun simctl boot EAE185CF-3E58-405F-BD6F-AB0AB2BDE439` → exit 0
2. `xcrun simctl install <sim> Apps/R0llingApp/build-sim/Debug-iphonesimulator/R0llingApp.app` → exit 0
3. `xcrun simctl launch <sim> com.personal.r0lling` → exit 0 (PID 6166)
4. `xcrun simctl openurl <sim> "com.personal.r0lling://dat-callback?metaWearablesAction=registrationComplete"` → exit 0
5. `xcrun simctl spawn <sim> launchctl list | grep r0lling` → PID 6166, status 0 (alive)
6. `xcrun simctl spawn <sim> log show --last 3m --predicate 'subsystem == "com.personal.r0lling"'` → MetaDAT configure-failure line (caught), 0 crash signatures
7. `xcrun simctl shutdown <sim>` → exit 0 (state restored)

## Notes / Deviations
- DEV-3 (VM-only policy): το physical-device σκέλος του P1-T3 είναι αδύνατο → BLOCKED με blocked.md (αιτία, τι δοκιμάστηκε, επόμενο βήμα).
- Το VM probe δεν υποκαθιστά το hardware pass· καταγράφεται ως ενισχυτικό evidence για το URL-routing/error-path behaviour στο simulator.
- Stale αναφορές στο DEVICE_TESTS.md που διορθώθηκαν εδώ (απευθείας συνέπεια P1-T1): header «DAT 1.0.1» → 1.1.0, DEV-01 «resolve DAT 1.0.1» → 1.1.0 + τοπικά αποτελέσματα P0-T1/P1-T1, DEV-14 CrashReporting OptOut (removed upstream στο 1.1.0), §4 εμβέλεια DEV-01…DEV-16.
- MockDevice MCP (DAT 1.1.0) προτείνεται ως VM-only alternative για το registration/callback probe στο P3-T4/P10-T3 — αναλυτική EVAL στο P1-T2 notes.