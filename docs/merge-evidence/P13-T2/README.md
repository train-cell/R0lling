# Evidence — P13-T2 · Release packaging (LOCAL ONLY)

- **Status:** DONE
- **Agent / Role:** sub-agent RELEASE PACKAGER (orchestrator + 1 agent policy)
- **Skills Loaded:** using-superpowers, search_first, verification_loop, verification-before-completion, andrej_karpathy_skills, incremental-implementation, systematic-debugging, git_workflow, session_handoff, release_manager, ci-cd-and-automation
- **Owned Paths Touched:** `docs/RELEASE_NOTES.md` (NEW), `CHANGELOG.md` (NEW), `Apps/R0llingApp/Info.plist` (VERSION KEYS ONLY), `docs/merge-evidence/P13-T2/**`. Build artifacts OUTSIDE repo: `/private/var/folders/wh/r6p39p_14955ntkrfjt6ks8w0000gn/T/opencode/p13t2-artifacts/`
- **Commit Hash (local):** N/A — sub-agent, NO commits/push per R1/protocol §5
- **Date:** 2026-12-10 · branch `merge/vision-bridge` @ 243241b

## Contract (plan §8 P13-T2)
- Version bump, changelog, IPA/TestFlight package **τοπικά** (locally); κανένα upload.
- Accept: Τοπικό archive builds · notes σωστά.
- **R1 (dispatch):** NO upload/push of ANY kind — TestFlight/App Store publication OUT OF SCOPE and FORBIDDEN; local artifacts only.

## Gates
- **G1 Contract:** pass (this README, IN_PROGRESS first)
- **G2 TDD:** n/a (packaging/metadata task — no behavior change; version keys + docs only)
- **G3 Regression:** pass (`g3-regression.log` — ARCHIVE SUCCEEDED exit 0 + unsigned IPA `R0lling-merge-1.1.0-unsigned.ipa` 7.9M exists outside repo + plutil version inside = 1.1.0/2 matches bump)
- **G4 Independent:** pass (`g4-independent.log` — fresh second archive build at separate path `R0lling-merge-g4.xcarchive` exit 0 + identical main-executable SHA-256 `b0b6c89c…` + plutil 1.1.0/2 on both archives and shipped IPA)
- **G5 Adversarial:** n/a (packaging task; no production code authored)

## Commands Run
1. `plutil -lint Apps/R0llingApp/Info.plist` → exit 0 (OK; 1.1.0 / 2)
2. `xcodebuild -project R0llingApp.xcodeproj -scheme R0llingApp -configuration Release -destination "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" -archivePath <artifacts>/R0lling-merge.xcarchive archive` (DEV-1 DEVELOPER_DIR) → exit 0 — `g3-archive-build.log`
3. `ditto <archive>/R0llingApp.app <staging>/Payload/ && zip -qry R0lling-merge-1.1.0-unsigned.ipa Payload` → exit 0
4. `plutil -extract … raw` on archive .app + extracted IPA Info.plist → 1.1.0 / 2 / com.personal.r0lling — `g3-regression.log`
5. Fresh second archive build (G4, separate `-archivePath`) → exit 0 — `g4-archive-build.log`
6. `shasum -a 256` main executable both archives → identical `b0b6c89c…` (arm64 Mach-O) — `g4-independent.log`

## Deliverables
- `Apps/R0llingApp/Info.plist`: CFBundleShortVersionString 1.0.0→**1.1.0**, CFBundleVersion 1→**2** (version keys only; 2-line diff).
- `CHANGELOG.md` (NEW): merge summary P0–P13, UD tasks, quality gates, residuals, PD-1 note.
- `docs/RELEASE_NOTES.md` (NEW): 1.1.0 what's-new + known limitations + distribution/provenance.
- Local artifacts (OUTSIDE repo, `/private/var/folders/.../T/opencode/p13t2-artifacts/`): `R0lling-merge.xcarchive` (45M), `R0lling-merge-1.1.0-unsigned.ipa` (7.9M), `R0lling-merge-g4.xcarchive` (reproducibility). No binaries committed.

## Notes / Deviations
- DEV-1: all xcodebuild commands with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (Xcode 27.2).
- IPA method: manual `Payload/` + `zip` (NOT `xcodebuild -exportArchive`) — exportArchive requires a signing identity/method and cannot export an unsigned archive without re-signing; manual assembly is the deterministic unsigned-IPA path. Documented in `g3-regression.log` §3.
- R10: oracles (`~/vision-bridge`, Downloads master plan) read-only.
- R1: NO commits/push/upload/state-changing git. Read-only git only (`status`/`diff`).

## Version bump decision
- `CFBundleShortVersionString`: 1.0.0 → **1.1.0** — minor bump marking the Vision Bridge merge milestone (new user-facing feature areas: Ray-Ban DAT capture stack, voice assistant UI, local bridge; backward-compatible, no breaking change → not 2.0.0).
- `CFBundleVersion`: 1 → **2** — monotonic integer build number (Apple: period-separated non-negative integers); scheme = increment by 1 per build, documented in CHANGELOG.
- Info.plist is the sole version source (verified: no MARKETING_VERSION/CURRENT_PROJECT_VERSION in pbxproj; project.yml has no version keys — INFOPLIST_FILE points at the checked-in file).

## No-upload attestation (scope)
- Only local commands will be used: `xcodebuild archive` (local), manual `Payload/` + `zip` IPA assembly, `plutil`, `ls`/`shasum`. NO `xcrun altool`/`notarytool`, NO Transporter, NO TestFlight/App Store Connect API, NO `git push`.
- Artifacts are unsigned and local-only; publishing requires signing + explicit user authorization (future task, after R17/PD-1 leak gate).

## Notes / Deviations
- DEV-1: all xcodebuild commands with `DEVELOPER_DIR=~/Downloads/Xcode.app/Contents/Developer` (Xcode 27.2).
- R10: oracles (`~/vision-bridge`, Downloads master plan) read-only.