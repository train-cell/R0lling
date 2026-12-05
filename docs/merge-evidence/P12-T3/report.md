# P12-T3 · Network / Glasses-Link Pentest — FINAL REPORT

- **Task:** P12-T3 (plan §8) — Έλεγχος του link iPhone↔bridge και glasses↔iPhone
- **Agent / Role:** PENTESTER sub-agent (R13: attack & find ONLY — no fixes; fixes → P12-T6)
- **Branch / base:** `merge/vision-bridge` @ `a97b8c2` (suite 898/898 green at dispatch; zero source changed by this task)
- **Target under test:** disposable bridge instances :18811 (main, TOK_A) / :18813 (second, TOK_B) /
  :18821 (G4-fresh, TOK_C) + mock Hermesses :18812/:18814/:18822 + MITM proxy :18815/:18823 +
  sniff relay :18816/:18824 (R14). Live bridge :18790 (PID 935) NEVER touched — LISTEN verified
  pre-attack, mid-run and post-cleanup.
- **Date:** 2026-12-09/10 · **R7:** all tokens dummies (`p12t3-dummy-*`); host LAN IP appears in
  bridge startup banners only (PD-1 flag §9).

---

## 1. Checklist verdict table (11/11 items — attempt + result + severity; zero unattempted)

| # | Item | Attempt (evidence) | Observed result | Severity |
|---|------|--------------------|-----------------|----------|
| 1 | **Plaintext WS sniffing exposure** (F-14 quantification) | Path-interception relay :18816 + victim turn (text+image); WS-frame decoder; G4.3 fresh relay :18824 (`sniff_relay.py`, `logs/sniff-relay-run3.log`, `logs/sniff-raw-capture.bin`) | Bearer OBSERVABLE in cleartext HTTP upgrade header; C2S frames MASKED on wire but unmaskable via in-frame 4-byte key (marker text + base64 image CONFIRMED post-decode); S2C frames natively cleartext (thinking/reply). 1,826B captured/turn — everything sensitive recoverable with wire access only | **F-14 accepted-risk — QUANTIFIED, not re-litigated** (per dispatch) |
| 2 | **Token replay** | Captured Bearer replayed: fresh session, concurrent w/ live session, HTTP plane (/activity); G4.1 fresh instance+token (`attack_replay.py` R1a/R1b/R1c, `logs/replay-run1.log`) | ALL replays SUCCEED (WS 101 + full chat turn; concurrent sessions both live; HTTP 200). No nonce/timestamp/session-binding. Cross-instance control: TOK_A→:18813 = 401 (per-instance isolation OK) | **Medium (F-P12T3-4)** |
| 3 | **Pairing token reuse / expiry** | R2 restart-persistence (disposable :18811 killed+relaunched, same captured token); R4 pairing-URI equivalence; source audit (no expiry field in pair schema host/port/token/https; `load_or_create_token` persistent file/env) | Token SURVIVES bridge restart → replay still succeeds. NO expiry/rotation/single-use mechanism exists anywhere. Pairing URI = static token forever | **Medium (F-P12T3-4, same finding)** |
| 4 | **MITM on LAN path** (WS + HTTP planes) | WS-to-WS MITM proxy :18815 --tamper + victim; HTTP plane curl /activity through proxy; G4.2 fresh proxy :18823 (`mitm_proxy.py`, `logs/mitm-run1.log`, `logs/mitm-http-plane3.log`) | Bearer + full C2S content (text+image) OBSERVABLE; server reply REPLACED ("ATTACKER-CONTROLLED REPLY") + fake transcript INJECTED — client accepted both with zero detection (no message auth/integrity on WS channel); HTTP plane forwards Bearer in cleartext (200 through proxy) | **F-14 family consequence — tampering dimension MEASURED** (active MITM, not just passive eavesdrop) |
| 5 | **Certificate / pinning posture** | Static: grep sweep Sources+bridge for SecTrust/pinning/challenge handlers; server CLI options; Info.plist ATS (`static_audit.md` item 4) | ZERO TLS code client-side (no pinning, no challenge handling); server has NO --tls/cert options (plaintext-only); ATS = `NSAllowsLocalNetworking` only; wss ONLY via Tailscale (.ts.net/443/toggle) using ts.net cert with DEFAULT trust — UNPINNED | **Low (F-P12T3-1 hardening)**; LAN plaintext = F-14 accepted |
| 6 | **Tailscale ACL assumptions** (STATIC; tailscale NOT run per dispatch) | Full read `enable-tailscale-serve.sh` (80 lines) + server bind defaults (`static_audit.md` item 5) | Funnel explicitly OFF ✓; serve-only tailnet HTTPS ✓; BUT: default bind stays 0.0.0.0 (LAN exposure coexists with serve; 127.0.0.1 bind only "optional" advice :78-80); `--show-pair-link` prints token to stdout (:64-68, F-KN-4 class); no ACL config — tailnet membership = trust; unauth /health + status page extend to tailnet (F-2 class) | **Low (F-P12T3-2 hardening; F-2/F-KN-4 cross-refs)** |
| 7 | **Hostname / DNS spoofing of gateway host** | Static resolution-path trace + syntax-only policy audit; runtime end-result substitution via item 4 (config-pointing = DNS-spoof outcome); F-P12T2-1 cross-ref (`static_audit.md` item 6) | Gateway host resolved via system DNS, NO IP pinning, NO cert pinning; `CaptureGatewayPolicy` = syntax-only (evil host VALID, P12-T2 probe B1). End-result (client talks to attacker host, full compromise) PROVEN via item 4. True LAN DNS/ARP spoof = ML-B (no root, shared LAN out of scope) | **Covered by cross-refs** (F-P12T2-1 HIGH + F-14) + **Low amplifier (F-P12T3-1)** |
| 8 | **Glasses DAT Bluetooth link interception** (STATIC ONLY — DEV-3) | Full source audit RayBanManager (609 ln) + FrameSource + SDK usage surface (`static_audit.md` item 7) | Transport FULLY delegated to Meta DAT SDK (MWDATCore/MWDATCamera 1.1.0: Wearables/AutoDeviceSelector/DeviceSession/Camera.stream) — app has ZERO Bluetooth code; BLE pairing/radio security = OS+Meta SDK territory (not auditable here). Link carries video frames + telemetry ONLY (audio is iPhone-side). NO app-layer crypto/integrity on SDK frames. Device IDs/names in print() (:183-236, F-P12T2-2 class). Runtime interception INFEASIBLE — ML-C | **Info/Low (method-limited ML-C)**; app surface clean of added weakness |
| 9 | **Reconnect / backoff abuse** (forced disconnect storms) | S1: 20 forced-drop cycles (compressed production backoff shape); S2: 50 rapid churn no-backoff; S3: wrong-token behavior; G4.4-retry fresh (:18821, 8+20) (`attack_storm.py`, `logs/storm-run1.log`) | Server STABLE: 20 forced drops → RSS +320KB, fd flat (61), clients back to 0; 50/50 churn accepted → NO per-IP WS cap (F-4 class re-confirms); wrong-token → 401 each, client schedules NO retry (handleAuthRejection :264-280 — no storm amplifier, POSITIVE). Backoff = deterministic [2,4,8,15,30] capped, NO jitter → lockstep reconnect shape (thundering-herd potential w/ multiple clients) | **Low (F-P12T3-3)**; resource behavior bounded/healthy |
| 10 | **Offline-cache exposure** | Static: file-write-sink grep Transport/Session + send-failure path trace; runtime cross-ref P12-T2 container scan (`static_audit.md`/grep evidence) | ZERO file-write sinks (no cachesDirectory/temp writes) in Transport/Session; NO offline queue — bridge down → error state, capture content DROPPED (not persisted); URLSession ephemeral (urlCache=nil, reloadIgnoringLocalCacheData). P12-T2 scan: tmp/ empty, no temp leakage | **Info (POSITIVE — privacy plus)**; data-loss tradeoff = P8-T4 documented behavior |
| 11 | **ARP spoof on test network** (plan checklist) | tcpdump permission probe (no sudo): `tcpdump -i lo0` → BPF Permission denied; safety review (shared LAN = third-party devices, plan §12 external targets prohibited) | Packet capture / ARP spoof NOT executable (no root; shared-LAN impact refused even with root). Substitution EXECUTED: items 1+4 path-interception = byte-equivalent visibility/control for plaintext ws:// (only the ARP *delivery mechanism* untested; interception *outcome* fully proven) | **Method-limit (ML-A)** — no severity; underlying exposure = item 1 (F-14) |

**Zero unattempted. Zero Critical. Zero new High.** ONE Medium (F-P12T3-4). Cross-ref HIGH
F-P12T2-1 (P12-T2) remains the release blocker → P12-T6. Plan §8 accept («Critical/High απαγορεύουν
release») — no NEW Critical/High filed by this task.

---

## 2. Accepted-risk cross-refs (F-14 exposure measurements — keep+document, NOT re-litigated)

| Ref | Status from this task |
|---|---|
| **F-14** (plaintext LAN ws://, user accepted) | **QUANTIFIED:** Bearer in cleartext upgrade header (1/conn); C2S content unmaskable via in-frame key (marker+image confirmed); S2C natively cleartext; 1,826B/turn (text+64px JPEG). **NEW DIMENSION MEASURED:** active tampering (reply replacement + transcript injection) — the acceptance covers eavesdropping; MITM *modification* is inherent to the same no-TLS root cause and was demonstrated end-to-end (item 4). Recorded for the user's risk-acceptance record; no re-litigation per dispatch. |
| **F-P12T2-1** (HIGH, pairing host bypass) | Item 7 confirms the same end-result reachable via gateway config; NOT re-filed (P12-T2 owns; P12-T6 fixes). |
| **F-4** (no WS per-IP cap) | Re-confirms: 50/50 churn accepted (item 9 S2). Still open → P12-T6. |
| **F-3** (limiter lockout) | Incidentally re-confirms: invalid G4.4 run's 12 wrong-token failures → 429 block (exactly max_failures=12; `logs/run-g4-bridge.log` 401→429 transition). Still open → P12-T6. |
| **F-KN-4** (token-in-URL pairing) | Item 6 confirms `--show-pair-link` prints token to stdout (script :64-68). Design class owned elsewhere. |
| **F-2** (unauth /health) | Item 6 notes tailnet extension via serve. Still open → P12-T6. |
| **NF-4** (/local-ip loopback-exempt) | `/token` same class (loopback-only, proxy-rejected, NO Bearer — status-page token-copy design). Documented design; noted for threat model. |

---

## 3. Top-3 attacks (full repros)

### 3.1 MITM tamper — WS channel has no message integrity (item 4; F-14 family)
**Mechanism:** plaintext ws:// → any LAN position (or config hijack per F-P12T2-1) reads AND
modifies all traffic; client has no auth/HMAC/sequence on WS frames.
**Repro:** `mitm_proxy.py --listen-port 18815 --target-port 18811 --tamper` +
`victim_client.py --ws-url ws://127.0.0.1:18815/ws --token <TOK_A> --text "MITM tamper demo turn" --image-b64 <img>`:
```
[client] frame: {"type": "transcript", "text": "INJECTED-TRANSCRIPT"}     <- attacker-injected
[client] frame: {"type": "reply", "text": "ATTACKER-CONTROLLED REPLY (tampered in transit)"}
[mitm] stats: bearer_seen=["p12t3-dummy-..."] tampered=1
```
**Result:** `logs/mitm-victim-run1.log` + `logs/mitm-run1.log`; G4.2 fresh proxy :18823 identical
(`g4-independent.log`). HTTP plane: curl /activity through proxy → 200 (Bearer forwarded cleartext,
`logs/mitm-http-plane3.log`). **Impact:** LAN attacker (or hijacked pairing host) fully controls the
assistant conversation + steals Bearer for permanent replay (3.2).

### 3.2 Token replay + restart persistence — static eternal bearer (items 2-3; F-P12T3-4 Medium)
**Mechanism:** token = 256-bit static secret (env or persistent 0600 file), loaded once at startup;
no expiry/rotation/nonce/session-binding anywhere (server.py:276-294; pair schema has no expiry field).
**Repro:** `attack_replay.py --port-a 18811 --port-b 18813` (R2 restarts the DISPOSABLE :18811 only):
```
R1a replay-fresh-session:            ACCEPTED + full chat turn   -> REPLAY-SUCCESS
R1b replay-concurrent-live-session:  ACCEPTED (both sessions live) -> no session binding
R1c replay-HTTP-activity:            200                          -> HTTP plane replays too
R3 cross-instance A->B:              REJECTED-401                 -> per-instance isolation OK
R2 restart-persistence (same token): ACCEPTED after kill+relaunch -> token PERMANENT
R4 pairing-uri-equivalence:          ACCEPTED                     -> no expiry mechanism exists
```
**Result:** `logs/replay-run1.log`; G4.1 fresh instance+token identical (`g4-independent.log`).
**Impact:** sniff the token ONCE (F-14 LAN position / pairing-link leak / log leak) → permanent
access across restarts until manual rotation — and NO rotation mechanism exists at all.

### 3.3 Plaintext sniffing quantification + WS unmask technique (item 1; F-14 measurements)
**Mechanism:** ws:// = no encryption; WS client frames are masked (RFC 6455) but the mask key is
cleartext in-frame → trivially unmaskable (what any analyzer does automatically).
**Repro:** `sniff_relay.py --listen-port 18816 --target-port 18811` + victim turn through relay:
```
[relay] Authorization headers observable: 1 (token preview: p12t3-dummy-...)
[relay] WS frames decoded: C2S=1 S2C=3 (C2S unmasked via in-frame key; S2C natively cleartext)
[relay] chat text payload: C2S=1 S2C=2 · base64 image payloads: C2S=1
[relay] marker CONFIRMED visible in cleartext after WS unmask (fixture text)
```
**Result:** `logs/sniff-relay-run3.log` + raw capture `logs/sniff-raw-capture.bin`; G4.3 fresh
relay :18824 identical. **Impact:** wire access on the LAN == full session compromise (read + the
tamper of 3.1). These are the F-14 exposure measurements requested by dispatch.

---

## 4. New findings (not in P11/P12-T1/P12-T2 registers)

| ID | Sev | Finding | Location | Fix suggestion (P12-T6 — NOT applied, R13) |
|---|---|---|---|---|
| **F-P12T3-4** | **Medium** | Static non-expiring bridge token; NO rotation/expiry/single-use mechanism; proven persistent across restarts (R2). One-time leak (F-14 sniff, F-KN-4 pair-link stdout, any log leak) = permanent access on WS+HTTP planes | server.py:276-294 `load_or_create_token`; no rotation endpoint | token expiry/rotation option (e.g. TTL + re-pair flow) or documented rotation procedure; at minimum: startup banner reminder that token never expires |
| **F-P12T3-1** | Low | No certificate pinning on the wss/Tailscale path (default URLSession trust); LAN path has no TLS at all (F-14). A tailnet MITM position silently compromises the "secure" path | VisionBridgeClient.swift:52-57 (ephemeral session, no delegate); CaptureConfig.swift:88-90 | NSPinnedDomains ATS for .ts.net or optional pinning setting for non-loopback gateways |
| **F-P12T3-2** | Low | Tailscale serve script hardening gaps: default 0.0.0.0 bind coexists with serve (LAN path stays open); `--show-pair-link` prints token to stdout; no ACL guidance; unauth /health extends to tailnet | enable-tailscale-serve.sh:64-68, :78-80; server.py:1374 | enforce/document `--host 127.0.0.1` when serve enabled; pair-link via file/clipboard not stdout; ACL note |
| **F-P12T3-3** | Low | Reconnect backoff deterministic, NO jitter ([2,4,8,15,30] capped) → lockstep reconnect shape; multiple clients recovering simultaneously burst in sync (thundering-herd potential); single-client impact bounded | ReconnectBackoff.swift:13 (jitter explicitly "none"); VisionBridgeClient.swift:546-572 | inject jitter behind the existing seam (the file's own docstring anticipates this) |
| **F-P12T3-5** | Info (+) | NO offline cache: bridge down → capture content dropped with error state, never persisted (zero file-write sinks in Transport/Session; ephemeral URLSession). Privacy plus; data-loss tradeoff = P8-T4 documented | VisionBridgeClient.swift:52-57, :360-365; CaptureSessionViewModel.swift:335 | none required — recorded as positive control |
| **F-P12T3-6** | Info (+) | Auth rejection does NOT trigger reconnect storm (handleAuthRejection schedules no retry; server 401s per attempt) — bad-token clients cannot amplify load | VisionBridgeClient.swift:264-280; storm S3 [401,401,401] | none required — positive control |

---

## 5. Method limits (R9 honest labeling)

| ML | Slice | Why infeasible | Substitution used |
|---|---|---|---|
| **ML-A** | ARP spoof / packet-level capture (plan checklist) | tcpdump BPF Permission denied without root (probe logged); ARP spoofing the SHARED home LAN affects third-party devices — refused on safety grounds (plan §12 external targets prohibited) even with root | Items 1+4 path-interception relay/MITM on loopback = byte-equivalent visibility/control for plaintext ws://; only the ARP *delivery mechanism* untested, interception *outcome* fully proven |
| **ML-B** | LAN-position DNS spoofing (rogue DNS/mDNS/ARP-cache) of the gateway host | Same root+shared-LAN constraint as ML-A | End-result (client → attacker host, full compromise) proven via item 4 config-pointing substitution — byte-equivalent from the client's perspective; F-P12T2-1 covers the no-LAN-position vector |
| **ML-C** | Glasses DAT Bluetooth link runtime interception (plan: «γυαλιά stream interception όπου εφικτό») | DEV-3: physical glasses/Bluetooth hardware PROHIBITED (user policy) — no runtime sniff/pairing-intercept/replay possible | Full source audit (item 8): app-layer surface clean of added weakness; BLE link security = Meta SDK + iOS property, explicitly NOT vouched for; recommend device-side probe task if hardware policy changes |
| **ML-D** | iOS client runtime behavior (real VisionBridgeClient on device) | Live session never constructed in simulator (P12-T2 ML-1: Wearables.configure fails in-sim); physical device prohibited (DEV-3) | Wire-compatible Python victim client (mirrors VisionBridgeClient.swift header/WS/message behavior, line refs cited) + static source trace for client-side logic (backoff, auth-rejection, no-cache) |

---

## 6. Bounds documented (no destructive load)

| Probe | Bound |
|---|---|
| Sniff relay / MITM | single victim turn each (text + 64px JPEG), loopback; relay self-terminates on idle; proxies bounded ≤40s |
| Token replay | 6 probes/instance; R2 restart = DISPOSABLE :18811 only (live :18790 never touched — verified) |
| Storm S1 | 20 forced-drop cycles (main) / 8 (G4), compressed backoff ×0.1, loopback |
| Storm S2 | 50 churn conns (main) / 20 (G4), connect+immediate close |
| Storm S3 | 3 wrong-token attempts (limiter threshold 12 — far away; no brute-force volume) |
| Instances | 3 bridges + 3 mock Hermesses + 2 proxies + 2 relays, all :1881x/:1882x, dummy tokens, all killed at end |

Server health (/health 200) verified after every phase; RSS/fd sampled per storm phase (bounded sampling).

---

## 7. Cleanup verification (`cleanup.log`)

- All disposable processes killed (6 killed + 2 self-terminated) — `kill_all.sh` exit 0
- Ports 18811–18816, 18821–18824: **ALL FREE** (lsof post-kill)
- Live bridge :18790: **still LISTEN, PID 935** (verified pre-attack, mid-G4, post-cleanup)
- No stray processes (`ps` grep: server.py --port 188x, mock_hermes, mitm_proxy, sniff_relay → none)
- Temp dirs: NO `vision-bridge-tts-*` created in my window (tts-mode ios; graceful shutdown);
  the 5 pre-existing dirs (Dec 8–9, incl. live bridge's `d9a111z4`) **untouched**
- `git status`: **zero tracked-file modifications**; only addition = `docs/merge-evidence/P12-T3/**`
- R7: evidence logs contain dummies only; LAN IP `192.168.x.x` in 4 startup-banner logs → PD-1 flag §9

---

## 8. Commands run (key ones, with exit codes)

| # | Command | Exit |
|---|---|---|
| 1 | `bash docs/merge-evidence/P12-T3/launch_all.sh` (2 bridges + 2 mock Hermesses, :1881x, dummy tokens) | 0 |
| 2 | `sniff_relay.py` + `victim_client.py` (items 1, runs 1-3; run3 = final with WS decoder) | 0 |
| 3 | `mitm_proxy.py --tamper` + victim (item 4 WS plane) / curl /activity through proxy (HTTP plane) | 0 |
| 4 | `attack_replay.py --port-a 18811 --port-b 18813` (items 2-3, incl. disposable restart R2) | 0 |
| 5 | `attack_storm.py --port 18811` (item 9: S1×20 + S2×50 + S3×3) | 0 |
| 6 | Static audits: grep/read sweeps (items 4-8, 10) → `static_audit.md` | n/a (read-only) |
| 7 | `tcpdump -i lo0 -c 1` permission probe (item 11 / ML-A) | denied (BPF Permission denied) |
| 8 | `bash g4_launch.sh` (third bridge :18821 TOK_C + mock :18822) | 0 |
| 9 | `bash g4_run.sh` → `g4-independent.log` (G4.1 replay / G4.2 MITM :18823 / G4.3 sniff :18824 / G4.4 storm) | 0 |
| 10 | G4.4-RETRY `attack_storm.py --port 18821 --token TOK_C` (after harness token fix) | 0 |
| 11 | `bash kill_all.sh` → `cleanup.log` (ports free + :18790 PID 935 verified) | 0 |
| 12 | `git status` owned-paths check (zero tracked modifications) | 0 |

---

## 9. Gates

- **G1 Contract:** pass — README IN_PROGRESS created before any attack work (DEV-9 lesson applied)
- **G2 TDD:** n/a — pentest task, no code change (R13 forbids fixes)
- **G3 Checklist coverage:** pass — 11/11 items attempt+result+severity (§1), zero unattempted
- **G4 Independent:** pass — 4 attack classes re-run FRESH (third instance :18821, fresh token
  TOK_C, new proxy :18823, new relay :18824), results consistent with main run, exit codes logged
  (`g4-independent.log`); G4.4 first attempt invalid (harness bug, §10) → corrected + valid retry
- **G5 Adversarial:** n/a — this task IS the adversarial review

## 10. Deviations / notes

- **G4.4 first attempt INVALID (harness bug, R11 iteration 1):** `attack_storm.py` hardcoded TOK_A
  while G4 instance :18821 expects TOK_C → all connections 401'd (S2 accepted=0), tripping the
  rate limiter (S3 saw 429). Diagnosed from bridge log (12×401→429 at exactly max_failures), fixed
  via `--token` flag, limiter window expiry waited (60s sliding), valid retry appended to
  `g4-independent.log` with full transparency. The incident incidentally re-confirmed F-3 limiter
  threshold behavior (§2). Product code untouched.
- **Harness adaptations (not product findings):** aiohttp 3.14 `ClientWSTimeout` signature change
  (ws_connect/ws_receive removed → `receive_timeout`); mitm_proxy route `/{path:info}` regex-semantics
  bug fixed to `/{path}`; sniff relay WS-frame decoder added after raw-dump inspection revealed
  RFC 6455 masking (the mask key is cleartext — itself an exposure measurement, item 1).
- **PD-1 (push-gate flag, P13-T4):** host LAN IP `192.168.x.x` appears in the 4 bridge startup
  banners (`logs/run-main-bridge.log`, `run-second-bridge.log`, `run-main-bridge-restart.log`,
  `run-g4-bridge.log`) — same class as P12-T1 §9; report uses masked preview only; logs preserved
  unmodified as evidence.
- **R13 honored:** zero source modifications; every fix direction handed to P12-T6 (§4 table).
- **No new deviation entries needed** in MERGE_DEVIATIONS.md (no scope/plan deviations; harness
  fixes are within owned evidence paths).

## 11. Handoff to P12-T6 (fixes land there — this agent does NOT fix)

Priority order suggested by severity:
1. **F-P12T3-4 (Medium):** token expiry/rotation mechanism or documented rotation procedure;
   note: amplifies F-14 sniffing + F-KN-4 pair-link leaks (one-time leak = permanent access).
2. **F-P12T3-1/2/3 (Low):** wss pinning option for non-loopback gateways; Tailscale script
   hardening (127.0.0.1 bind enforcement note, pair-link stdout); reconnect jitter behind the
   existing ReconnectBackoff seam.
3. **Cross-refs (already owned):** F-P12T2-1 (HIGH — release blocker, pairing host policy gate),
   F-4/F-3/F-2 (P12-T1 register), F-KN-4 (pairing design class).
4. **Positive controls to preserve in fixes:** no-offline-cache (F-P12T3-5) and no-retry-storm
   (F-P12T3-6) — do not regress these while remediating.