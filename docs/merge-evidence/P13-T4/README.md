# Evidence — P13-T4 · Pre-push leak gate (G7)

- **Status:** DONE
- **Agent / Role:** sub-agent LEAK-GATE AUDITOR (orchestrator + 1 agent policy)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, security_scan, security_reviewer, repo_scan
- **Owned Paths Touched:** docs/MERGE_LEAK_GATE.md · docs/merge-evidence/P13-T4/** · authorized redaction batch (192 files under docs/** — see redaction-filelist.txt)
- **Commit Hash (local):** N/A (R1 — sub-agent never commits; orchestrator owns commits)

## Contract (plan §8 P13-T4 + R17)
- Secret scan: working tree AND full git history. ✔ (tree + 138 revs; zero real credentials)
- Personal-data scan: IPs, hostnames, emails, usernames, absolute paths, tokens, vault/journal contents, logs, screenshots. ✔ (§3 of gate doc; all findings dispositioned)
- .gitignore + binary-assets check (xcarchive/IPA OUTSIDE repo). ✔ (verified; gaps = F-P13T4-02)
- Explicit user approval required for any push; NO push inside this goal (R1). ✔ (gate doc §8: push FORBIDDEN until rewrite + authorization)
- Accept: zero findings OR every finding dispositioned. ✔ (6 findings, all dispositioned; verdict doc docs/MERGE_LEAK_GATE.md)

## Authorized narrow amendment (ORCH — DEV-15 candidate)
Mechanical masked redaction of REAL host LAN IPs + /Users/<name> absolute paths in docs/merge-evidence/** and docs/** only; synthetic fixtures / source-tests code / Info.plist placeholders excluded. Applied: 192 files, 13,442 replacements (13,418 user paths → `~/`, 22 real LAN IPs → `[REDACTED-LAN-IP]`, 2 doc-example `.50`-class → `192.0.2.50` TEST-NET-1). Post-redaction suite + guards re-run green (docs-only proof in g3-regression.log).

## Gates
- **G1 Contract:** pass (this README)
- **G2 TDD:** n/a (`g2-tdd.log` not applicable — scan/redaction documentation task, no behavior change)
- **G3 Regression:** pass (`g3-regression.log` — swift test 908/908 exit 0 + guards 5/5 exit 0, post-redaction; docs-only change surface)
- **G4 Independent:** pass (`g4-independent.log` — different pattern set: octet-bounded IPv4 validator, any-username path regex, 3-stage entropy battery; same verdict)
- **G5 Adversarial:** n/a (this task IS the leak review; P11/P12 red-team covered attacks)
- **G7 Leak:** CONDITIONAL PASS — docs/MERGE_LEAK_GATE.md (§8: push FORBIDDEN until redaction commit + history rewrite + explicit user authorization)

## Commands Run
1. `git grep -I -l/-n/-o -E <LAN-IP + user-path batteries>` (inventory, tree) → exit 0
2. `sed -i ''` redaction batch over docs/** (3 passes: user paths, real LAN IPs, TEST-NET-1 doc examples) → exit 0
3. `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer swift test --scratch-path .build-p13t4` → exit 0 (908/908; full output g3-swift-test.log)
4. `python3 verification/verify_{all_subsystems,theme_apple_meta_compliance,assistant_chat_context,transcript_keyword_tagging,ui_source_contracts}.py` → exit 0 ×5
5. `git grep -I -E <real-credential patterns> $(git rev-list --all)` (138 revs) → 0 hits, exit 0
6. `git grep -I -h -o -E <LAN-IP/user-path> $(git rev-list --all)` → history counts (24 distinct IPs; 440,314 user-path occ)
7. Delta battery `git grep … $(git rev-list f843f9e..HEAD)` (19 commits) → dummies only, exit 0
8. G4: IPv4 validator + any-username regex + `strings` on Mach-O + 3-stage entropy python scan → exit 0 (g4-independent.log)
9. `git ls-files | grep -E "\.(xcarchive|ipa|zip)$"` → no match (exit 1) — binaries outside repo
10. `git status --short | grep '^ M'` → 192 files, all docs/** (scope proof)

## Notes / Deviations
- **DEV-15 candidate:** orchestrator-authorized narrow redaction amendment (gate doc §4).
- Findings register F-P13T4-01..06 in docs/MERGE_LEAK_GATE.md §5 (Mach-O binary, .gitignore gaps, out-of-scope path residuals, `.50` probe usage, MagicDNS name, PII canary).
- History rewrite plan (filter-repo/BFG) documented in gate doc §6 — NOT executed (R1); rewrites all hashes; requires user authorization + re-verification.