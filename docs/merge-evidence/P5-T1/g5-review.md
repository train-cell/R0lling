# P5-T1 G5 — Adversarial self-review (transport security surface)

- **Reviewer:** the implementing agent (self-pass). Per the task prompt this is the G5 MINIMUM for a critical/security-surface task (plan §6.1); the full independent red-team is P11-T2/P12-T1 (R13 separation of duties applies to THEM fixing findings, not to this minimum pass).
- **Scope:** `Sources/RollingCaptureKit/Transport/**` as rewired by P5-T1 (protocol seam, pure parser/builders, backoff, cancel/reset, token handling) + `Tests/RollingCaptureKitTests/TransportTests.swift`.
- **Method:** attack-path tracing (entrypoint → sink) over every token read, every error/log string, every URL construction; race analysis of the connection state machine; malformed-input enumeration against the parser; greps recorded in the commands log.

## 1. Token-leak attack surface (R7)

**Every `config.channelToken` read in Transport/** is header-only — verified by grep (6 sites):**

| Site | Sink |
|---|---|
| `VisionBridgeClient.swift:184-185` (WS connect, NEW P5-T1) | `VisionBridgeConnectRequest.headers["Authorization"]` → URLSession request header |
| `:341-342` uploadImage, `:369-370` uploadAudio, `:427-428` checkAuth, `:446-447` fetchHermesInfo, `:465-466` syncRuntimeConfig (pre-existing REST paths, untouched) | `setValue(..., forHTTPHeaderField: "Authorization")` |

- **URLs:** `wsURL`/`uploadURL`/`baseURL` are built by `ClaudeConfig` from host/port/path only — the token never enters any URL string. P2-T3 finding F3 (Foundation percent-decodes URL hosts) is therefore moot for the token: there is no token material in any host to be decoded. Pinned by `testConnectRequestKeepsTokenOutOfURL` + `testConnectEstablishesSessionWithBearerHeaderAndTokenFreeURL`.
- **Error messages:** all client-generated error strings are static (`ClaudeBridgeError` descriptions, `VisionBridgeTransportError.noActiveSession`, `BridgeMessageParseError` structural descriptions). The only dynamic error text is `error.localizedDescription` passed through from the transport layer — URLSession errors carry URLs, never request headers. Pinned by `testTokenNeverLeaksIntoCallbacksOrRequestArtifacts` (full-lifecycle sweep: connect/status/reply/send/session-loss/reconnect — token appears ONLY in connect-request headers).
- **Logs:** every `print` in Transport/** is `[Bridge]`-prefixed and carries host/port/path, status strings, reply prefixes (≤80 chars), sizes, or error descriptions — no token. Grep-verified.
- **Evidence hygiene (R7):** G4 ran against a disposable instance with `VISION_BRIDGE_TOKEN=test-token-not-real`; the server itself logs `Token: [configured]` (no value). A 64-hex (real-token shape) scan over owned paths + evidence found only SDK cache hashes in compiler command lines — no secrets.
- **Considered & dismissed:** a hostile/broken server echoing the `Authorization` header value back inside a `status` frame would surface it via `onStatus`/print. Dismissed because (a) the threat model is the trusted local bridge, (b) the server can only echo a token it already possesses — the client discloses nothing new, (c) any hardening belongs to the trust boundary and is flagged for P11-T2/P12-T1.

## 2. Malformed-frame handling

- Invalid JSON / truncated / empty → `BridgeMessageParseError.invalidJSON` → client ignores, session survives (canary-pattern unit tests: `testInvalidJsonFrameIgnoredSessionSurvives`).
- Valid JSON, wrong shape (array/scalar/null) → `.notAnObject` (`.allowFragments` taxonomy: invalidJSON = unparseable, notAnObject = parsed-wrong-shape) → ignored.
- Object without usable string `type` → `.missingType` → ignored.
- Unknown future `type` → `.unknown(type:)` → ignored safely (future-proof; pre-P5 `default: break` behavior preserved, pinned).
- Non-UTF-8 binary frames → transport drops them (`String(data:encoding:.utf8)` nil guard, pre-P5 behavior).
- **Residual risk (documented, out of P5-T1 scope):** no client-side max frame size — a hostile server could stream very large frames. The bridge itself caps WS messages at 10 MB (`max_msg_size`, server.py:1013). Trust boundary = local bridge; flagged for P11-T2/P12-T1.

## 3. Duplicate-connect / race analysis

- **Generation bookkeeping:** every `connectWebSocket` bumps `sessionGeneration`; event closures capture their generation and are dropped on the main queue if stale. Superseded-session events cannot mutate state (pinned: `testDuplicateConnectSupersedesStaleSession` delivers a stale "connected" through the parked handler → ignored; current session keeps working).
- **Session-lost dedup:** `.failure` + `.closed` racing for the same generation → first processes, second drops (`sessionLostHandledGeneration`; reproduces pre-P5 `webSocket = nil` guards). New generation fires again (pinned: `testSessionLostEventsDeduplicatedPerGeneration`).
- **Pending-reconnect token:** single slot; `attemptReconnect` dedups via `pendingReconnectToken == nil`; disconnect/connect/fire clear it; the closure re-checks token + `isManualDisconnect`, so a late-fired cancelled retry no-ops (pinned: `testDisconnectCancelsPendingReconnect`, `testReconnectSchedulePinsThroughFakeScheduler`).
- **Zombie prevention:** `handleSessionLost` tears the dead session down (`transport.cancel()`); `deinit` cancels the transport; the URLSession transport drops stale receive/close callbacks via task-identity guards (pre-P5 `task === webSocket` pattern moved into the transport).
- **Ping liveness:** timer invalidated on connect/disconnect/session-lost; in-flight ping completions from superseded generations drop on the generation check.
- **NWPathMonitor transitions:** route through the same `connectWebSocket` → same guards (monitor itself not injectable — pre-existing, unchanged).

## 4. Intentional behavior deltas from pre-P5 (all within the rewired paths)

1. Dead sessions are now torn down on receive-failure/close (pre-P5 leaked the socket until the next connect) — required by "no zombie tasks" (requirement 4).
2. `deinit` cancels the transport (pre-P5 leaked the socket on dealloc).
3. Ping timer is invalidated on every session-lost path (pre-P5 only on the ping-failure path; the leftover timer was a no-op tick — unobservable cleanup).
4. `DispatchWorkItem`-based pending reconnect replaced by an explicit token (equivalent semantics; cancellation no longer relies on `asyncAfter` honoring cancelled items; testable via the injected scheduler).
5. `URLSessionWebSocketDelegate` conformance moved from `ClaudeBridge` into `URLSessionVisionBridgeTransport` (internal wiring; the delegate methods were only ever invoked by URLSession — no public API or feature change).

## 5. Verdict & handoffs

- **Verdict:** no token-leak path found in code, errors, logs or URLs; malformed frames fail safe; connection races are guarded and pinned by tests. G5 minimum PASS.
- **Handoff P5-T4 (reconnect/offline/token rotation):** `updateConfig(_:)` swaps config without reconnecting — a rotated token takes effect on the NEXT connect. Pre-existing semantics, preserved; rotation flow is P5-T4's job.
- **Handoff P11-T2/P12-T1 (independent red-team):** frame-size limit (above), server-echo trust boundary (above), and the Keychain service-name unification flag (P5-T2/P13-T4 own it; P5-T1 deliberately did NOT rename `com.johnak.visionbridge`).