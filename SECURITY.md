# Security Policy

## Reporting a vulnerability

Please **do not** open a public issue for security vulnerabilities. Report privately via GitHub
**Security tab → Report a vulnerability** (security advisory), or contact the maintainers directly.
We aim to acknowledge within 72 hours and ship a fix or mitigation promptly for confirmed issues.

## Scope & security model

Rolling is **local-first**: journal, media and encrypted stores stay on-device; the only network
egress is explicit user action or a bridge **you** run yourself. The threat model, red-team results
and residual risks are documented in `docs/MERGE_LEAK_GATE.md` and the audit reports under `docs/`.

## Supported versions

| Version | Supported          |
| ------- | ------------------ |
| 1.3.x   | :white_check_mark: |
| < 1.3   | :x:                |

## Secrets & telemetry handling

- AI-provider and Hermes tokens live in the **iOS Keychain** / the bridge's local token file —
  never in the repository.
- Telemetry is **Zero-PII by design**: structured metadata and durations only; no note content,
  transcripts or tokens are logged.
- At-rest: diary stores use AES-GCM authenticated encryption; hardware-vault items use
  Secure Enclave-derived keys.