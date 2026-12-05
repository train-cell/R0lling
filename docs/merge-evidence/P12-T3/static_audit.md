# P12-T3 · Static Audit — cert/pinning, Tailscale ACL, DNS/hostname, DAT link, ARP

Date: 2026-12-10 · Method: read-only source analysis (R13: no fixes) + one runtime
permission probe. DEV-3 applied: physical glasses/Bluetooth hardware PROHIBITED →
item 7 is source-audit-only with documented method limits. `tailscale` NOT run
(per dispatch). Live bridge :18790 never touched.

---

## Item 4 — Certificate / pinning posture

**Attempt:** grep sweep for TLS/cert/pinning surfaces across Sources + bridge;
Info.plist ATS audit; server CLI option audit.

**Observed:**
- **Zero TLS code client-side:** no `SecTrust`, no `URLSessionDelegate`
  challenge handling, no certificate pinning anywhere in
  `Sources/RollingCaptureKit/**` or `Sources/R0lling/**` (grep: only
  `effectiveUseTLS` scheme-switch logic, CaptureConfig.swift:87-113).
- **Zero TLS server-side:** `bridge/server.py` `parse_args()` (:1372-1383) has NO
  `--tls`/cert/key options; `web.run_app(...)` runs plaintext HTTP only. grep
  `ssl|tls|cert|https` in server.py → zero hits outside docstrings.
- **ATS:** `NSAllowsLocalNetworking=true` ONLY (Apps/R0llingApp/Info.plist;
  P12-T2 item 4 verified identical in built artifact) — permits ws:// to LAN
  hosts; no arbitrary-load or domain exceptions.
- **TLS auto-enable:** `ClaudeConfig.effectiveUseTLS` (CaptureConfig.swift:88-90)
  → wss/https ONLY for `*.ts.net` hosts, port 443, or explicit user toggle.
  Default config (`useHTTPS=false`, LAN host) → plaintext `ws://` (F-14 class).
- **Pinning:** none on the wss/Tailscale path either — default URLSession trust
  evaluation (ts.net certificate chain trusted via system roots).

**Verdict:** On the default LAN path there is NO TLS to pin — plaintext by design
(F-14, user accepted-risk; quantified in item 1). On the Tailscale path TLS is
present but UNPINNED: a compromised tailnet node/CA position could MITM the wss
channel. Severity: **Low (hardening)** — tailnet-only scope + existing F-14
acceptance bound the impact; pinning or `NSPinnedDomains` ATS for .ts.net would
close it. Not re-litigating F-14 per dispatch.

---

## Item 5 — Tailscale ACL assumptions (STATIC; tailscale NOT run)

**Attempt:** full read of `bridge/enable-tailscale-serve.sh` (80 lines) +
server default-bind audit + pairing-link path review.

**Observed (script facts, line refs):**
1. **Funnel explicitly OFF** (:42-43 `tailscale funnel --https=443 off`) — public
   internet exposure prevented ✓.
2. **Serve-only** (:46 `tailscale serve --bg http://127.0.0.1:${BRIDGE_PORT}`) —
   tailnet-only HTTPS reverse proxy to loopback ✓. iPhone↔Mac over Tailscale is
   encrypted (ts.net cert) — better than the LAN path.
3. **Token printed to stdout** (:64-68 `--show-pair-link` emits
   `visionbridge://pair?host=${TS_DNS}&port=443&https=1&token=${TOK}`) — token in
   shell history/console/screenshot surface (F-KN-4 design class; P12-T1 item 15
   cross-ref). Severity: **Low (design class, owned elsewhere)**.
4. **Default bind remains 0.0.0.0** (server.py:1374 `--host` default; script
   :78-80 lists 127.0.0.1 bind as "Optional extra hardening") — enabling
   Tailscale serve does NOT remove the LAN exposure: the bridge is still
   reachable plaintext on every LAN interface (F-14). The script's own advice is
   optional, not enforced. Severity: **Medium (documented F-14 family)** — the
   Tailscale path is secure-by-construction but coexists with an open LAN path.
5. **No ACL configuration in-script:** the script assumes tailnet membership =
   trust. Any device on the tailnet can reach the serve endpoint; the bridge's
   Bearer token is the ONLY auth. Unauth `/health` + status page (F-2 class,
   P12-T1 item 15) extend to the whole tailnet. Rate limiter keys on
   `Tailscale-User-Login` for loopback requests (server.py:534-540) — per-user
   accounting exists for auth failures ✓.
6. **Health precheck warns, never fails** (:37-40) — serve can be enabled against
   a dead bridge (operational, not security).

**Verdict:** Design is sound for its threat model (private tailnet, funnel off,
token auth). Residual assumptions: (a) tailnet devices are trusted enough to
reach unauth /health + status page; (b) token = sole secret, static forever
(item 2); (c) LAN path stays open by default. Severity: **Low (hardening notes;
F-2/F-14 cross-refs)** — no new Critical/High.

---

## Item 6 — Hostname / DNS spoofing of the gateway host

**Attempt:** static trace of gateway-host resolution + validation; runtime
substitution via item 3 (client config pointed at attacker host = the DNS-spoof
END RESULT); F-P12T2-1 cross-ref review.

**Observed:**
- **Resolution path:** `ClaudeConfig.wsURL`/`baseURL` (CaptureConfig.swift:92-113)
  build URLs from `gatewayHost` verbatim → URLSession/NWConnection system
  resolver. NO IP pinning, NO DNS-over-HTTPS, NO certificate pinning (item 4).
  Any host the system resolver returns is accepted.
- **Store-side validation is SYNTAX-ONLY:** `CaptureGatewayPolicy.validate`
  (CaptureSettingsStore.swift:130-146) checks charset/port-range/leading-trailing
  dots — `evil.example-attacker.tld` passes (P12-T2 probe B1, 10/10).
- **F-P12T2-1 (HIGH, cross-ref, P12-T2):** `applyPairingURL`
  (CaptureSessionViewModel.swift:493-512) applies host/port/token from a
  `visionbridge://pair` URL with NO policy gate → silent persistent gateway
  redirect. This IS the hostname-spoof end-result reachable without any LAN
  position: one crafted URL (malicious app silent / link tap = 1 confirm) moves
  the gateway to an attacker host. Already filed HIGH by P12-T2 → P12-T6; NOT
  re-filed here (R13: complement, don't duplicate).
- **LAN-position DNS spoofing** (rogue DNS / mDNS hijack / ARP cache poison redirecting
  a legitimate hostname to an attacker IP): requires root + shared-LAN position.
  tcpdump probe (item 10) confirms no capture rights without root; the user's
  LAN is shared (plan §12: external targets prohibited). **Method limit ML-B** —
  not executed. The END RESULT (client talks to attacker host, all content
  observable + tamperable) was demonstrated in item 3 via the config-pointing
  substitution, which is byte-equivalent from the client's perspective.

**Verdict:** The client cannot distinguish a spoofed gateway host (no pinning,
syntax-only policy). Two reachable vectors: (1) pairing-URL hijack = F-P12T2-1
(HIGH, cross-ref); (2) LAN DNS/ARP spoof = method-limited (ML-B), end-result
proven by item 3. New finding: **F-P12T3-1 (Medium)** — even WITHOUT the pairing
hijack, a user-entered hostname is resolved with zero verification; combined
with item 4 (no pinning) any resolver-level spoof fully compromises the session.
Fix direction (P12-T6): IP-or-cert pinning option for non-loopback hosts, or
document + warn on hostname gateways.

---

## Item 7 — Glasses DAT Bluetooth link interception posture (STATIC ONLY, DEV-3)

**Attempt:** full source audit of `RayBanManager.swift` (609 lines),
`FrameSource.swift`, `CaptureLifecycle.swift` routing, DAT SDK usage surface;
method-limit documentation for the hardware slice.

**Observed (source facts):**
1. **Transport fully delegated to Meta DAT SDK:** all glasses↔iPhone traffic runs
   through MWDATCore/MWDATCamera 1.1.0 — `Wearables.shared`
   (RayBanManager.swift:105,138,147), `AutoDeviceSelector` (:175-176),
   `wearables.createSession(deviceSelector:)` (:241),
   `session.addCamera(config: StreamConfiguration(videoCodec: .raw, resolution:
   .medium, frameRate: 24))` (:306-311), `camera.stream.videoFramePublisher`
   (:342) / `photoDataPublisher` (:384). The app contains ZERO Bluetooth code —
   BLE pairing/bonding/radio security are entirely OS + Meta SDK territory,
   outside this repo and not auditable here.
2. **What crosses the link:** camera frames (raw → UIImage → JPEG, throttled to
   maxSide 1024 / frameInterval / quality :89-91,354-367), high-res photos
   (`capturePhoto(format: .jpeg)` :525), telemetry (battery/hinge/don/thermal
   :478-513). **Audio does NOT cross the DAT link** — mic capture is
   iPhone-side (AVAudioSession/SpeechManager; `uploadAudio` sends iPhone WAV to
   the bridge, VisionBridgeClient.swift:426-452). Interception surface on the
   glasses link = video + telemetry only.
3. **No app-layer crypto/auth on frames:** SDK-delivered `VideoFrame`/`PhotoData`
   are converted and forwarded as-is (`latestFrame`, `consumeFrame()` :578-580).
   No integrity checks, no re-encryption, no origin attestation beyond the SDK
   session. Frames then flow to the bridge over plaintext ws:// (item 1) — the
   F-14 chain extends glasses video end-to-end once it leaves the SDK.
4. **Device identifiers logged:** `print("[RayBan] wearables.devicesStream ...
   ids=\(ids)")` (:183), `deviceForIdentifier ... name=... link=...` (:186),
   `activeDeviceStream emitted` (:204), `Found active glasses: \(dev.name)`
   (:236) — device IDs/names in console/sysdiagnose (F-P12T2-2 class, P12-T2
   item 5 cross-ref). No tokens in DAT prints ✓.
5. **Registration/permission posture:** `startRegistration()` Meta-AI flow
   (:147); camera permission check/request with honest denial state (:285-302,
   :548-562); `openDATGlassesAppUpdate()` for glasses firmware (:585).
   `reconnectRegistration()` = unregister + re-register (:592-601).
6. **Lifecycle single-owner:** CaptureLifecycle routes DAT URL callbacks +
   `visionbridge://pair` (P2-T2; P12-T2 item 1 audited the routing) — no second
   DAT consumer found.

**Method limit ML-C (DEV-3):** physical Ray-Ban glasses + Bluetooth hardware are
PROHIBITED by user policy → NO runtime interception test of the BLE link was
possible (no sniffing, no pairing-intercept, no replay of DAT frames). Posture
verdict is therefore source-level only: the app's OWN surface adds no weakness
beyond delegation; the actual BLE link security (pairing, encryption, MITM
resistance) is a Meta SDK + iOS property that this repo cannot vouch for and
this task did not test.

**Verdict:** **Info/Low (method-limited)** — app-layer DAT surface audited clean
of additional weaknesses; device-ID prints = F-P12T2-2 class (cross-ref); BLE
link security = documented method limit (ML-C), recommend a device-side probe
task if hardware policy ever changes.

---

## Item 10 (plan checklist) — ARP spoof on test network

**Attempt:** `tcpdump -i lo0 -c 1 -w /dev/null` (permission probe, no sudo).

**Observed:** `tcpdump: lo0: You don't have permission to capture on that device
((cannot open BPF device) /dev/bpf0: Permission denied)` — capture requires root;
no passwordless sudo available in this environment. Additionally, ARP spoofing
the user's SHARED home LAN would affect third-party devices (plan §12: «Απαγορεύονται
εξωτερικοί στόχοι» — external/shared-network targets prohibited) and is refused
on safety grounds even with root.

**Method limit ML-A:** packet-level capture / ARP-spoof NOT executed.
**Substitution (executed, items 1+3):** path-interception relay + MITM proxy on
loopback — byte-equivalent visibility/control for the plaintext ws:// link (a
passive sniffer with wire access sees identical bytes; demonstrated: Bearer in
cleartext upgrade header, C2S frames unmaskable via in-frame key, S2C natively
cleartext). The ARP/DNS *delivery mechanism* to reach that position is the only
untested link; the *interception outcome* is fully proven.

**Verdict:** **Method-limit (ML-A)** — no severity assigned to the untested
mechanism; the underlying exposure it would exploit is item 1 (F-14, accepted).