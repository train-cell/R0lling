# Contributing to Rolling

Thanks for your interest in improving Rolling! Rolling is a **local-first** personal journal and
AI capture assistant (iOS app + a local Python bridge you run yourself).

## Ground rules

- **Local-first & privacy:** journal, media and encrypted stores stay on-device. Do not add
  network egress, telemetry of personal content, or third-party cloud dependencies without an open
  design discussion first.
- **No personal data in commits:** never commit real IPs, hostnames, home paths, tokens or keys.
  Use placeholders / fixtures. The leak-gate and CI scan for these.
- **Tests are mandatory:** new behavior ships with tests; `swift test` must stay green.

## Getting started

1. Mac with a full Xcode (Swift 6.3 toolchain) + XcodeGen.
2. `swift build`, then `cd Apps/R0llingApp && xcodegen generate && open R0llingApp.xcodeproj`.
3. Run the suite: `swift test` (RollingCaptureKit + R0lling targets).
4. Optional bridge: `cd bridge`, create a Python 3.11+ venv, install deps, `bash run.sh`.
   Full walkthrough: [docs/SETUP.md](docs/SETUP.md) and
   [docs/SETUP_AI_HERMES.md](docs/SETUP_AI_HERMES.md).

## Before opening a PR

- [ ] `swift test` green (and `cd bridge && python -m pytest` if you touched the bridge).
- [ ] No personal data / secrets / IPs / home paths in the diff.
- [ ] `CHANGELOG.md` updated for user-facing changes.
- [ ] Docs / README updated if behavior or setup changed.
- [ ] Local-first & privacy invariants preserved (no new egress, no PII telemetry).

## License

By contributing you agree your contributions are licensed under the MIT License (see `LICENSE`).