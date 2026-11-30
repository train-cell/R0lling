# Rolling — Attribution & Licenses

This repository is released under the **MIT License** (see [LICENSE](../LICENSE),
`Copyright (c) 2026 R0lling Authors`). It merges two upstream projects; their notices and
terms are preserved below.

## 1. Vision Bridge (upstream: ClaudeVision) — MIT © MR Dula Solutions

The capture side of Rolling (Meta Ray-Ban DAT capture, iPhone camera source, STT/TTS voice
assistant, assistant session UI, bridge pairing client) and the entire Python bridge were
merged from the **Vision Bridge** project, copyright:

```text
MIT License
Copyright (c) 2026 MR Dula Solutions
```

The full upstream license text is preserved verbatim at
[`UPSTREAM-LICENSE-VISIONCLAUDE.txt`](../UPSTREAM-LICENSE-VISIONCLAUDE.txt) (byte-identical
copy of the source repository's license file).

What was taken from Vision Bridge (clean copies — no git-history merge):

| Component | Destination in this repo |
|---|---|
| iOS capture app features (Ray-Ban/DAT manager, camera manager, audio session, bridge client, frame source, session view model, capture UI, settings controls, pairing) | `Sources/RollingCaptureKit/**` + `Sources/R0lling/UI/Capture/**` (re-implemented against the merged architecture per the merge plan) |
| Python bridge (`server.py`, `audio_worker.py`, `simulator.py`, `test_bridge.py`, `run.sh`, `pyproject.toml`, `status.html`, `enable-tailscale-serve.sh`) | `bridge/` (byte-identical copies except documented personal-data redactions in copied docs/scripts — merge task P9-T1) |
| Research/feasibility docs | `docs/RESEARCH-AND-PLAN.md`, `docs/visionclaude-feasibility.md` (copies with redactions) |

The upstream project's original "local-only" deployment constraint was explicitly lifted by
the repository owner for this open-source merge — see
[PUBLIC-REPO-DECISION.md](PUBLIC-REPO-DECISION.md).

## 2. Meta Wearables Device Access Toolkit (DAT) SDK — Meta platform terms

The app integrates the official **Meta Wearables DAT SDK** for Ray-Ban glasses capture:

- Package: `meta-wearables-dat-ios`, pinned `exact: "1.1.0"` in
  [`Package.swift`](../Package.swift) (revision `2c772e03…` in `Package.resolved`).
- Products linked (iOS-only): `MWDATCore`, `MWDATCamera` — shipped as **binary xcframeworks**.
- Source repository: `https://github.com/facebook/meta-wearables-dat-ios` (upstream moved
  to the `meta/` organization; the pinned `facebook/` URL still resolves).
- **Terms:** the SDK is distributed under the **Meta Wearables Developer Terms**
  (`https://wearables.developer.meta.com/terms`) and its **Acceptable Use Policy**
  (`https://wearables.developer.meta.com/acceptable-use-policy`), as stated in the SDK's
  own `LICENSE` file. These terms are **not** part of this repository's MIT license; the
  SDK is fetched by the Swift Package Manager at resolve time and is **not vendored** here.
  Users building this app must agree to Meta's terms and configure their own Meta Developer
  Center credentials (see [SETUP.md](SETUP.md) §3).

## 3. Runtime AI models (not vendored)

The bridge's speech pipeline loads models **at runtime** from a local directory (the audio
worker's `LAB` path — default `~/AI-Lab/models/audio/…`); no model weights are committed to
this repository:

| Model | Role | License |
|---|---|---|
| Cohere Transcribe 2 (`cohere-transcribe-2.0`) | STT (primary) | Governed by its upstream publisher — consult before use |
| whisper-large-v3-turbo | STT (fallback) | Governed by its upstream publisher — consult before use |
| Chatterbox Multilingual v3 (`chatterbox-multilingual-v3`) | TTS (local MLX) | Governed by its upstream publisher — consult before use |

Loaded via the `mlx-audio` Python package (Apple Silicon MLX runtime).

## 4. Third-party Swift packages

The only third-party SPM dependency is the Meta DAT SDK above (verified against
`Package.swift`). All other code in `Sources/`, `Tests/`, `Apps/`, `bridge/` and
`verification/` is first-party to this repository.

## 5. Vendored assets

- **App icon:** the original R0lling AppIcon assets are preserved unchanged (user decision
  D1 — same app name and icon).
- No other third-party vendored assets are present in the tracked tree.

## 6. Summary table

| Component | Author / source | License | Location of notice |
|---|---|---|---|
| This repository (Rolling) | R0lling Authors | MIT | `LICENSE` |
| Vision Bridge / ClaudeVision code & bridge | MR Dula Solutions | MIT © 2026 | `UPSTREAM-LICENSE-VISIONCLAUDE.txt` |
| Meta Wearables DAT SDK 1.1.0 | Meta Platforms | Meta Wearables Developer Terms + AUP (not MIT) | SDK's own `LICENSE` (fetched via SPM, not vendored) |
| STT/TTS models | Upstream publishers | Per model | Runtime-loaded, not in repo |