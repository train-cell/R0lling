# BLOCKED — P3-T4 (Device probe: camera/mic/stream on hardware)

## (1) Exact request / blocker reason
P3-T4 requires proof **on hardware** that frames + audio arrive: device run, 60s stream,
frame count, latency, no crash (plan §8 P3-T4: "Απόδειξη σε hardware ότι frames + ήχος
φτάνουν" — iPhone + Ray-Ban Gen2).

**Blocker:** DEV-3 (user decision 2026-12-08, `docs/MERGE_DEVIATIONS.md`): testing is
**VM/simulator-only**. A physical iPhone 16 Pro is paired and available, but the policy
forbids physical-device testing, and **no Ray-Ban Gen2 glasses** are present. DAT frame
capture from real glasses cannot be probed in a simulator (no DAT hardware stack).

## (2) VM-level evidence gathered instead (never a fake hardware pass)
- **P3-T1** (`ac848f6`): simulator launch (app alive, no crash, simulation default) + 17 fake-FrameSource state-transition tests (disconnected → connecting → streaming → error) — the adapter's state machine is proven against fakes.
- **P3-T2** (`085fd20`): 50× rapid source-switch stress probe — zombies=0, exact start/stop accounting, stable frame-buffer counters; JPEG structural probes with negative controls.
- **P4-T2** (`0e9cf4a`): **REAL Cohere STT black-box** — generated 16kHz WAV transcribed end-to-end through the repo bridge ("Hello world. This is a test of the speech pipeline.") + el-GR/en-US normalization live-verified — proves the AUDIO pipeline reaches the bridge and returns (VM-level, not glasses-mic).
- **P1-T1** (`62a4f45`): simulator launch, single graceful DAT configure, 0 crashes.
- **P4-T4** (in flight): pipeline latency numbers on a disposable bridge instance.

## (3) What remains UNPROVEN (requires hardware)
Real DAT frame arrival from Ray-Ban Gen2, glasses-mic audio capture, on-device stream
latency/frame counts, thermal/battery telemetry from real hardware.

## (4) Recommended next step
1. **When the user authorizes physical testing** and Ray-Ban Gen2 + registered Meta DAT app
   are available: run the probe on iPhone 16 Pro (paired): 60s stream, frame count,
   latency, no crash — logs/screenshots into `docs/merge-evidence/P3-T4/`.
2. **VM-only alternative (preferred under DEV-3):** DAT 1.1.0 bundles the **MockDevice MCP
   server** (Python 3.8+ stdlib) that drives a simulated device without physical glasses
   (CHANGELOG 1.1.0 "Added"; see `docs/MERGE_DAT_1_1_0_NOTES.md` §3). Evaluate/wire it in
   **P10-T3** for stream/telemetry probes within VM policy.
3. Until then: ledger status **BLOCKED** (never DONE), DEVICE_TESTS row DEV-17 marked blocked
   with VM substitutions referenced.
## (4) Addendum 2026-12-10 — code parity verified + owner hardware available
- **Code parity:** RayBanManager (RCKT/DAT) is a strict superset of the vision-bridge oracle
  (all 13 oracle functions + requestCameraPermission + structured DAT link/charging/hinge/don/
  thermal/permission telemetry). The frame/audio/stream live path is complete and matches the
  proven Vision Bridge implementation; **nothing left to port**.
- **Owner hardware:** owner HAS real Ray-Ban Meta Gen2 devices (2026-12-10), superseding the
  earlier "no glasses present" blocker note.
- **Remaining:** the 60s hardware stream/frame-count probe is a **user-side** verification (run on
  device with DAT); agent env stays VM-only per DEV-3.
