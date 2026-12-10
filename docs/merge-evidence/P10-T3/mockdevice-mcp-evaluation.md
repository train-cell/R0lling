# MockDevice MCP Evaluation — P10-T3 (DAT 1.1.0)

**Question:** Can the DAT 1.1.0 bundled MockDevice MCP server be located, run, and used
IN THIS VM to execute DAT-dependent contract scenarios (registration flow, camera stream
frames, disconnect) against the R0lling app?

**Verdict: NOT FEASIBLE in this VM.** Two independent hard blockers (B1, B2 below), each
sufficient on its own. Evidence for every claim is a command + output recorded here (R9:
read from the actual package, nothing guessed).

---

## 1. What the MockDevice MCP is (per the resolved package's own README)

Source: `.build/checkouts/meta-wearables-dat-ios/README.md` @ `2c772e03` (tag 1.1.0,
the exact revision in `Package.resolved`):

- `README.md:102` — table row: "MockDevice MCP | `plugins/mwdat-ios/mcp/mockdevice/mockdevice_mcp_server.py` | Registered when you install the plugin in Muse Code, Claude Code, or Codex".
- `README.md:104` — "Muse Code, Claude Code, and Codex install from the plugin payload under `plugins/`."
- `README.md:106` — "The MockDevice MCP runs locally and **drives a simulated pair of glasses inside your app** … It needs Python 3.8+ and nothing else — no pip, uv, or node. **Your app must start the MockDevice test server first by calling `startTestServer`**; the `CameraAccess` sample does this in a debug build launched with `--ui-testing`. The MockDevice MCP sends nothing off your machine…"
- `README.md:191` — the plugin exposes `mock_*` tools (pair device, power/wear/hinge state, camera feed config, captouch/input/motion/speech simulation, permission results, display tap).
- `README.md:108` — plugin install path is the marketplace: `muse plugins marketplace add mwdat-ios-marketplace https://github.com/meta/meta-wearables-dat-ios` (Muse Code shown; Claude Code/Codex analogous).

Test-server contract (verified in the binary interfaces of the resolved package):

- `MWDATMockDevice.xcframework/ios-arm64/…/arm64-apple-ios.swiftinterface:89-96` —
  `MockDeviceKit.startTestServer(port:portFilePath:) async throws -> UInt16` (in-app server;
  returns the bound port or writes a port file).
- `MWDATMockDeviceTestClient.xcframework/ios-arm64/…/arm64-apple-ios.swiftinterface:10-15` —
  `MockDeviceTestClient(port:)` / `(portFilePath:)` + `healthCheck()` / `waitForServer(timeout:)`
  — a CLIENT that connects to the in-app test server and drives the simulated glasses via `kit`.

So the architecture is: **app hosts test server → MCP server (or test client) connects to it
→ simulated glasses events flow INTO the running app**. The MCP is only meaningful against an
app that hosts the test server.

## 2. Blocker B1 — the MCP server script is NOT in the resolved DAT package

The task directed: "locate the MCP server in the resolved DAT package
(`.build/checkouts/meta-wearables-dat-ios`)". It is not there:

1. `git ls-tree --name-only HEAD` in the checkout → exactly:
   `CHANGELOG.md, LICENSE, MWDATCamera.xcframework, MWDATCore.xcframework, MWDATDisplay.xcframework,
   MWDATInputs.xcframework, MWDATMockDevice.xcframework, MWDATMockDeviceTestClient.xcframework,
   MWDATMotion.xcframework, MWDATSpeech.xcframework, NOTICE, Package.swift, README.md`.
   **No `plugins/` directory.** (Single-commit SPM checkout @ `2c772e0`, tag 1.1.0.)
2. `find . -iname "*mcp*" -not -path "./.git/*"` in the checkout → **0 hits**.
3. Machine-wide: `mdfind -name "mockdevice_mcp_server"` → **0 hits**.
4. The only other DAT checkout on disk — `~/vision-bridge/ios/build/SourcePackages/checkouts/meta-wearables-dat-ios`
   (read-only oracle, R10; same revision `2c772e0`) — has the **identical** tree: no `plugins/`,
   `find -iname "*mcp*"` → 0 hits. The SPM distribution simply does not ship the script;
   it ships only the 8 binary xcframeworks + manifest + docs.
5. Plugin registration state on this machine: `~/.claude/plugins/known_marketplaces.json`
   contains exactly one marketplace — `claude-plugins-official` (anthropics/claude-plugins-official).
   The `mwdat-ios-marketplace` / `mwdat-ios` plugin is **not installed** in Claude Code here.

The script exists only inside the upstream GitHub repo's plugin payload
(`plugins/mwdat-ios/mcp/mockdevice/mockdevice_mcp_server.py`), reachable by installing the
plugin via marketplace or cloning the full repo. Neither is available/authorized here:
R1 forbids anything that talks to GitHub remotes as part of task execution, and no local
copy exists (checks 3–4).

## 3. Blocker B2 — the R0lling app hosts NO MockDevice test server (decisive even if B1 were solved)

Even with the script in hand, the MCP would have nothing to drive:

1. `Package.swift:36-37` — the R0lling target links **only** `MWDATCore` + `MWDATCamera`
   (iOS-conditioned). `MWDATMockDevice` / `MWDATMockDeviceTestClient` are NOT linked.
2. `grep -rn "MockDevice|startTestServer" Sources/ Tests/` → **0 code hits**. The single match
   is a comment: `Sources/R0lling/UI/Capture/CaptureAssistantViewModel.swift:557` —
   "MWDATMockDevice, which Package.swift does not link (MERGE_DAT_1_1_0_NOTES.md §B6)".
   No `startTestServer` call exists anywhere in the app or tests.
3. Therefore the running app never starts a test server → `MockDeviceTestClient.healthCheck()` /
   `waitForServer()` (and any MCP `mock_*` tool) would fail to connect. There is no simulated
   device inside the app to drive.
4. Fixing this requires modifying `Package.swift` + `Sources/**` (link the mock products,
   add a debug-only `--ui-testing`-style test-server bootstrap). **R12 forbids it**: P10-T3
   owned paths are `docs/DEVICE_TESTS.md` + `docs/merge-evidence/P10-T3/**` only.

## 4. Considered-and-rejected alternative (no faking)

A standalone Swift probe linking `MWDATMockDevice` + `MWDATMockDeviceTestClient` (both are
products of the resolved package) could start a test server **inside the probe process** and
drive simulated glasses against it. Rejected as evidence: that would exercise **Meta's mock
SDK itself**, not R0lling — the app under test would still host no server and see none of the
simulated events. Presenting it as "DAT-dependent scenario executed" would be misleading
(violates the DEV-3 never-fake rule and R6 evidence honesty). Recorded here so no future agent
re-attempts it as a shortcut.

## 5. Environment facts (for the record)

- Python runtime present: `python3 --version` → 3.9.6 (≥ 3.8 stdlib-only requirement) — the
  ONLY prerequisite that is satisfied; irrelevant given B1+B2.
- DAT revision verified: `git rev-parse HEAD` → `2c772e03e6a2e74282ac6564c2424acf6e58d8f0` =
  `Package.resolved` pin = upstream tag 1.1.0 (both checkouts).

## 6. Substitute actually used (documented, per dispatch)

DAT-dependent contract scenarios are covered by the existing VM substitutes instead:

| Contract scenario (DAT-dependent) | Substitute evidence |
|---|---|
| registration flow (URL callback, state handling) | P1-T3 simulator probe: install/launch/`openurl metaWearablesAction` exit 0, app alive, 0 crashes, DAT configure failure caught & logged — `docs/merge-evidence/P1-T3/g4-independent.log` |
| camera stream frames (pipeline) | P3-T1 fake-source state tests ×17 + P3-T2 50× switch stress (zombies=0) — `docs/merge-evidence/P3-T1/`, `P3-T2/`; P10-T2 rows 6/7 substitutes |
| disconnect handling | P10-T2 row 7 (FrameSourceContractTests 9/9 + TelemetryMapping streamError pins) — `docs/MERGE_FAULT_MATRIX.md` §7 |
| simulator UI flows (headless-tap blocked) | DEV-10 hook `R0LLING_INITIAL_DESTINATION` + simctl screenshots — this task, `sim-ui-evidence/` |

**Future path (if ever authorized):** install the `mwdat-ios` plugin from
`mwdat-ios-marketplace` (github.com/meta/meta-wearables-dat-ios) into the agent runtime AND
add a debug-only test-server bootstrap to the app (link `MWDATMockDevice`, call
`startTestServer` under a `--ui-testing`-style flag) — the latter is a code change outside
P10-T3 scope and would need its own task + owner approval.