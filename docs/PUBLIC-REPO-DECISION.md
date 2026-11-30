# Public-Repo Decision Record (D2)

**Status:** DECIDED — recorded 2026-12-08 (user decision), documented 2026-12-09 (P9-T3).

## The decision

This repository (`R0lling`, merged project name **Rolling**) is **intended to be public
open source** at `train-cell/R0lling`, released under the MIT License.

The Vision Bridge upstream project carried a **local-only** deployment constraint. That
constraint is **explicitly lifted by the repository owner's decision of 2026-12-08**
(master plan §1, decision D2): the Vision Bridge code is transferred cleanly into Rolling
and may be published — **never together with personal data or secrets**.

Binding consequences of the decision:

1. **Clean transfer only.** Vision Bridge code was copied cleanly (no git-history merge,
   no personal data). Copied docs/scripts received documented personal-data redactions
   (merge task P9-T1, redaction table in its evidence README).
2. **Leak gate is REQUIRED before any push (D10 / R17 / G7).** Because the app becomes
   open source, any future push/publication must first pass merge task **P13-T4**
   (leak gate, evidence `docs/MERGE_LEAK_GATE.md`): secret scan, personal-data scan
   (IPs, hostnames, paths, tokens, vault contents, screenshots), full git-history scan,
   and **explicit user approval**. No gate → no push. This applies to the working tree
   *and* the entire git history.
3. **Everything stays local until then (R1 / D5).** All merge commits are local on
   branch `merge/vision-bridge`. No `git push`, tags, releases, PRs or GitHub API
   mutations without explicit, specific user authorization for that action.
4. **Documentation hygiene (this task, P9-T3).** New public-facing docs use `~/` or
   relative paths only — no absolute home paths, no host IPs beyond `127.0.0.1`/localhost
   examples, no tokens. Verified by secret scan in the P9-T3 evidence.

## Related decisions

| ID | Decision | Source |
|---|---|---|
| D1 | App name **Rolling**, same icon; display name/bundle ID preserved (`R0lling`, `com.personal.r0lling`) | Master plan §1 |
| D2 | Public repo `train-cell/R0lling`; Vision Bridge local-only lifted | Master plan §1 (2026-12-08) |
| D5 | All commits local; no remote actions without explicit authorization | Master plan §1 |
| D10 | Leak gate required before any future push (P13-T4 / G7) | Master plan §1 |
| R17 | Leak gate mechanics: secret + personal-data + history scan + user approval | Master plan §2 |

## Current state

- Branch `merge/vision-bridge`; all work local; **no push has occurred**.
- Pre-push leak gate (P13-T4): **pending** — required before publication.
- Known pre-existing personal-path references in older repo docs (flagged by P9-T1) are
  within the leak gate's scope for resolution before any push.