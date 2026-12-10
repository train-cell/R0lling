# MERGE PERFORMANCE — ROLLING-VISION-MERGE

> Μετρημένα latency/quality αποτελέσματα ανά φάση του merge. Κάθε φάση
> προσαρτά εδώ ένα `## <Area> (<Task-ID>)` section με τον μετρημένο πίνακα.
> Κανένας αριθμός χωρίς ιχνηλασιμότητα στο `docs/merge-evidence/<TASK-ID>/results/`
> (raw JSONL + logs). ZERO GUESSING (R9): ότι δεν μετρήθηκε, σημειώνεται ως
> blocker/limitation — ποτέ εκτίμηση. Mocks vs real: ρητά label-αρισμένα.

---

## Audio (P4-T4)

**Ημερομηνία μέτρησης:** 2026-12-09 (03:48–04:05 local)
**Scope:** `utterance → transcript → reply → TTS start` του merged bridge
(`bridge/server.py` + `bridge/audio_worker.py`), black-box μέσω HTTP/WS.

### Environment

| Πεδίο | Τιμή |
|---|---|
| Host | Apple M5 Max, 128 GB RAM, macOS 26.6 (25G72) — policy DEV-3 VM-only: **όχι** μετρήσεις σε φυσικά devices (device-side playback latency εκτός scope) |
| Bridge revision | `merge/vision-bridge` — ο κώδικας `bridge/` είναι ταυτόσημος στο `8e095cc` (base κατά τη μέτρηση) και στο `3ec9be2` (HEAD κατά τη συγγραφή· `git diff 8e095cc..3ec9be2 -- bridge/` κενό) |
| Python | 3.12.15 (`bridge/.venv`), aiohttp 3.14.5, mlx-audio 0.6.10 |
| STT engine | Cohere Transcribe 2 (MLX, local) — `~/AI-Lab/models/audio/cohere-transcribe-2.0` |
| TTS engine | Chatterbox Multilingual v3 (MLX, local) — `~/AI-Lab/models/audio/chatterbox-multilingual-v3` |
| Hermes | **MOCK** (`docs/merge-evidence/P4-T4/mock_hermes.py`, αντίγραφο του P9-T1 με port 18798→18802, fixed short reply και `[el]` marker mode) — **δεν** μετρήθηκε πραγματικό LLM latency (βλ. Limitations) |
| Instance | Disposable: bridge `127.0.0.1:18801`, mock Hermes `127.0.0.1:18802`, dummy token μέσω env (R7/R14). Το live bridge `:18790` δεν άγγιχθηκε ποτέ. Ports verified free μετά το cleanup. |

### Methodology (benchmark_methodology)

- Fixtures: 16kHz mono `pcm_s16le` WAV (ακριβώς το format που εξήγει ο iOS VAD
  path — passthrough στο `_to_wav16k`, χωρίς server-side re-encoding).
  `en-short-16k.wav` = macOS `say` (~3.4s, γνωστό κείμενο),
  `el-short-16k.wav` = **Chatterbox-generated ελληνική ομιλία** (round-trip μέσω
  του ίδιου του bridge· δεν υπάρχει el voice στο `say` της host — P4-T2
  precedent), `tone-16k.wav` = 440Hz sine (normalization probes).
- **10 warm runs ανά σενάριο** (median/p95/min/max· p95 = R-7 linear
  interpolation). Cold παρατηρήσεις (n=1) αναφέρονται **χωριστά** — το cold
  model load κυριαρχεί και δεν ανακατεύεται με τα warm stats.
- Δύο bridge instances: #1 χωρίς preload (STT cold + TTS cold observation),
  #2 με `--preload-stt --preload-tts` (clean warm μετρήσεις — η συνιστώμενη
  production διάταξη στο VB README).
- Client-side chrono: `time.perf_counter()` (loopback, ένας μόνος client).
  Server-side: raw `ms` πεδία από `/transcribe` responses και `/activity`
  entries (`stt_ms`, `hermes_ms`, `tts_ms`, `total_ms`) — ιχνηλασίματα στα
  bridge logs.
- Raw results: `docs/merge-evidence/P4-T4/results/*.jsonl` (per-run timestamps
  και τιμές), `results/summary.md` (auto-generated πίνακας).

### Results — warm (10 runs ανά σενάριο· ms)

| Σενάριο | Fixture | Γλώσσα | Metric | n | median | p95 | min | max |
|---|---|---|---|---|---|---|---|---|
| S1 utterance→transcript | en-short-16k | en-US | client (HTTP) | 10 | **127.2** | 130.0 | 124.2 | 130.2 |
| S1 utterance→transcript | en-short-16k | en-US | server (`ms`) | 10 | 122.5 | 126.1 | 120 | 127 |
| S1 utterance→transcript | el-short-16k | el-GR | client (HTTP) | 10 | **152.4** | 159.2 | 149.6 | 164.1 |
| S1 utterance→transcript | el-short-16k | el-GR | server (`ms`) | 10 | 148.5 | 156.6 | 146 | 162 |
| S2 transcript→reply (MOCK Hermes) | — | — | client (POST→WS reply) | 10 | 1483.1 | 2170.4* | 1209.8 | 2697.8* |
| S2 transcript→reply (MOCK Hermes) | — | — | server `hermes_ms` | 10 | 1.0 | 1.0 | 1 | 1 |
| S3 reply→TTS start | — | — | client (POST→WS reply w/ audio_url) | 10 | **1555.3** | 1593.8 | 1527.3 | 1600.8 |
| S3 reply→TTS start | — | — | server `tts_ms` | 10 | 1553.0 | 1591.8 | 1525 | 1599 |
| S3 reply→TTS start | — | — | ephemeral file fetch | 10 | 0.5 | 0.6 | 0.5 | 0.6 |
| S4 end-to-end (audio→TTS start) | en-short-16k | en-US | post→transcript | 10 | 157.9 | 164.2 | 155.2 | 164.8 |
| S4 end-to-end (audio→TTS start) | en-short-16k | en-US | **post→reply (E2E)** | 10 | **1731.5** | 1753.9 | 1703.8 | 1756.5 |
| S4 end-to-end (audio→TTS start) | en-short-16k | en-US | server `total_ms` | 10 | 1728.5 | 1750.3 | 1701 | 1753 |
| S4 end-to-end (audio→TTS start) | el-short-16k | el-GR | post→transcript | 10 | 181.7 | 187.5 | 179.6 | 189.3 |
| S4 end-to-end (audio→TTS start) | el-short-16k | el-GR | **post→reply (E2E)** | 10 | **1744.8** | 1762.2 | 1725.3 | 1767.6 |
| S4 end-to-end (audio→TTS start) | el-short-16k | el-GR | server `total_ms` | 10 | 1741.5 | 1758.6 | 1723 | 1764 |

\* To S2 run #1 (2697.8ms) περιλάμβανε **chatterbox reload 0.82s** (ο worker
είχε γίνει reset μετά το TTS-cold timeout) — ημι-cold παρατήρηση. Warm-only
runs 2–10: n=9, median **1481.4**, p95 **1520.4**, min 1209.8, max 1525.8
(raw: `results/s2.jsonl`, πεδίο `run`).

**Αποσύνθεση S4 (server-side, median):** en — stt 154.0 + hermes 1.0 (mock) +
tts 1573.5 ≈ total 1728.5 · el — stt 178.5 + hermes ~1 + tts 1563.5 ≈ total
1741.5. Το STT του ελληνικού fixture είναι ~24ms αργότερο από το αγγλικό· το
TTS είναι κυρίαρχο (~91% του E2E) και ανεξάρτητο γλώσσας (~1.55s για τη
fixed 8-λέξη απάντηση του mock).

### Cold observations (n=1 — εκτός warm stats)

| Observation | Αποτέλεσμα | Σημείωση |
|---|---|---|
| STT cold (instance #1, fresh worker) | client 778.9ms / server 748ms | Cohere Transcribe 2 **load = 0.57s** (bridge log) + inference ~0.13s |
| TTS cold (instance #1, χωρίς preload) | **timeout 25039ms → iOS fallback** | Chatterbox load = **17.83s** (bridge log) + first generation > 25s `tts_timeout` budget → worker reset. Finding: το cold TTS δεν χωράει στο τρέχον timeout. |
| TTS warm reload (instance #1, page cache warm) | load 0.82s | έναντι 17.83s cold — το cold load είναι I/O-bound στο πρώτο διάβασμα των weights |
| Preload startup (instance #2, `--preload-stt --preload-tts`) | Cohere 0.35s + Chatterbox 0.82s στο startup | Όλα τα warm runs παραπάνω εκτελέστηκαν σε preload-warm κατάσταση |

### Quality (S5)

| Έλεγχος | Αποτέλεσμα |
|---|---|
| EN transcript exact-match | **10/10** runs ακριβές match («Hello world. This is a test of the speech pipeline.») |
| EN word-level WER | median 0.0, max 0.0 (10/10 samples) |
| EL transcript exact-match | 0/10 — σταθερή απόκλιση: το transcript βγάζει «**μία**» έναντι «μια» στο fixture text (1/7 λέξεις) |
| EL word-level WER | median 0.1429, max 0.1429 (10/10 samples — σταθερό, όχι flaky) |
| Language normalization | `el-GR → "el"` ✓ · `en-US → "en"` ✓ (tone fixture, empty transcript) |
| `auto` + tone | response `language: "auto"` (echo) — το Cohere branch του `handle_transcribe` επιστρέφει την normalized request, όχι την detected γλώσσα (finding· ο whisper-fallback branch επιστρέφει detected). Raw: `results/s1.jsonl` (`s1-lang-normalization`). |

**EL caveat:** το el fixture είναι Chatterbox-generated ομιλία (δεν υπάρχει el
`say` voice στη host). Το WER 0.1429 ανακλά από κοινού την pronunciation του
TTS και το STT — δεν είναι απλώς STT λάθος σε genuine human ομιλία. Η
text-path normalization (el-GR/en-US) επαληθεύτηκε κανονικά (P4-T2 precedent).

### Baseline status & regression verdicts

**ΔΕΝ υπάρχει αριθμητικό Vision Bridge baseline** στα repo docs ούτε στο
read-only `~/vision-bridge` (ελέγχθηκαν `docs/`, `README.md`,
`docs/visionclaude-feasibility.md`, `docs/RESEARCH-AND-PLAN.md` και τα
`docs/MERGE_*.md` του merged repo). Υπάρχουν μόνο ποιοτικές αναφορές:
«~1.5s latency» (model-profile note στο `server.py`, όχι μετρημένο pipeline),
«0s Mac TTS latency» / preload (VB README, feature description), «+1-2imes gia
latency tuning» (feasibility doc). **Επομένως**, σύμφωνα με το contract,
καταγράφονται τα παραπάνω μετρημένα internals ως **new baseline για P10-T4**.

**Internal baseline (warm medians, client-side ms):**

| Metric | Baseline value |
|---|---|
| S1 en utterance→transcript | 127.2 |
| S1 el utterance→transcript | 152.4 |
| S3 reply→TTS start (server `tts_ms`) | 1553.0 |
| S4 en E2E (post→reply) | 1731.5 |
| S4 el E2E (post→reply) | 1744.8 |

**Regression rule για P10-T4:** median >10% worse από τα παραπάνω (ίδια
fixtures, warm state, ίδια host class) → τεκμηρίωση ή διόρθωση. Επειδή αυτή
είναι η πρώτη μέτρηση, **δεν υπάρχει regression προς κριτική** — οι παραπάνω
τιμές είναι το όριο αναφοράς.

**Configuration finding (όχι regression):** το cold TTS (load + first gen)
υπερβαίνει το `tts_timeout=25s` → iOS fallback στο πρώτο voice turn μετά από
restart. Το VB README συνιστά ήδη το `--preload-tts`· με preload, το πρώτο
μετρημένο TTS = 1527ms (S3 run 1). Συστήνεται το preload ως default stance
για το P10-T4 (απόφαση: orchestrator).

### Reproducibility check

Επανάληψη 2 σεναρίων (10 runs έκαστο, ίδιο preload-warm instance):

| Σενάριο | Original median | Repro median | Delta | Verdict |
|---|---|---|---|---|
| S1 en warm (client) | 127.2ms (n=10) | 130.8ms (n=10) | +2.8% | **WITHIN ~10%** |
| S4 en E2E (post→reply) | 1731.5ms (n=10) | 1677.8ms (n=10) | −3.1% | **WITHIN ~10%** |

Raw: `results/s1-repro.jsonl`, `results/s4-repro.jsonl`· η σύγκριση
υπολογίζεται αυτόματα στο `results/summary.md` (§ Reproducibility).

### Limitations & honest labels

1. **MOCK Hermes:** το `hermes_ms=1ms` μετρά orchestration overhead, όχι
   πραγματικό LLM latency. Πραγματικά Hermes numbers απαιτούν load στο live
   service (out of scope για this task· το P4-T2 precedent επίσης χρησιμοποίησε
   mock). Το E2E S4 περιλαμβάνει mock-reply path — με πραγματικό LLM το reply
   stage θα κυριαρχείται από τη inference.
2. **TTS είναι non-streaming:** το Chatterbox γραφεί ολόκληρο το WAV πριν γίνει
   broadcast το reply (με `audio_url`). «TTS start» από client = άφιξη
   reply-with-audio_url (+0.5ms fetch). Πραγματικό first-byte streaming ΔΕΝ
   υπάρχει στην τρέχουσα αρχιτεκτονική — καταγράφεται για το P10-T4.
3. **EL fixture = TTS-generated** (δεν υπάρχει el `say` voice στη host) — δεν
   αναπαράγει genuine human Greek speech. Real-device ελληνικά utterances απαιτούν
   hardware capture (DEV-3: εκτός scope).
4. **VM-only host (DEV-3):** όλα τα numbers είναι server-side στο Mac. Το
   device-side pipeline (mic capture → network → playback) δεν μετρήθηκε.
5. Το `system-test-voice.wav` probe έδειξε **αγγλική** ομιλία («Hello. This is
   a short test...»), όχι ελληνική — δεν χρησιμοποιήθηκε ως el fixture (raw:
   `results/probe.jsonl`).

### Evidence pointers

- Raw per-run: `docs/merge-evidence/P4-T4/results/*.jsonl` (s1 24 recs, s2 10,
  s3 10, s4 20, repro 10+10, setup-el 2, probe 1, s5 1)
- Auto summary: `docs/merge-evidence/P4-T4/results/summary.md`
- Bridge logs (IPs redacted): `bridge-p4t4.log` (instance #1),
  `bridge-p4t4-warm.log` (instance #2) — περιλαμβάνουν τα model-load timings
- Driver: `docs/merge-evidence/P4-T4/bench_p4t4.py`· mock: `mock_hermes.py`
- Fixtures: `docs/merge-evidence/P4-T4/results/fixtures/*.wav`

---

## Performance & resources (P10-T4)

**Ημερομηνία μέτρησης:** 2026-12-09 (14:55–15:25 local)
**Scope:** cold/warm start · frame latency · STT/TTS latency · memory · battery/thermal.
**Contract:** plan §8 P10-T4 — 10 runs/metric, median/p95· σύγκριση με Vision Bridge
baseline· accept ≤10% χειρότερο ή τεκμηριωμένος λόγος.

### Environment

| Πεδίο | Τιμή |
|---|---|
| Host | Apple M5 Max, 128 GB RAM, macOS 26.6 — policy **DEV-3 VM-only**: simulator/VM μετρήσεις μόνο, όχι φυσικά devices |
| Simulator | iPhone 17 (iOS 27.2 runtime), UDID `EAE185CF-…BDE439`, booted |
| App bundle | `Apps/R0llingApp/build-sim/…/R0llingApp.app` (built 14:16, current vs HEAD `15a98b5` — docs-only commits μετά· δεν υπάρχουν νεότερα source από το binary) |
| Bridge revision | `merge/vision-bridge` HEAD `15a98b5`· `bridge/` αμετάβλητο από το P4-T4 (docs-only commits) |
| Python | 3.12 (`bridge/.venv`), aiohttp 3.14.5 |
| STT/TTS engines | Cohere Transcribe 2 + Chatterbox Multilingual v3 (MLX, local) — REAL |
| Hermes | **MOCK** (`mock_hermes.py`, P4-T4/P9-T1 copy, :18802) — δεν μετρήθηκε πραγματικό LLM |
| Instances | Disposable: bridge `127.0.0.1:18801` (preload STT+TTS), mock Hermes `:18802`, dummy token env-only (R7/R14). Live bridge `:18790` (PID 935/1148) **δεν** άγγιχθηκε· ports verified FREE μετά cleanup· δεν υπάρχουν orphan workers. |

### Methodology (benchmark_methodology)

- **Cold/warm start:** `simctl` timing στο iPhone 17 simulator. COLD = `terminate` →
  wait process gone → baseline screenshot → `launch` → poll screenshots (~0.4s/cadence)
  έως το hash differs από baseline = first rendered screenshot. WARM (resume) = launch
  MobileSafari (backgrounds app) → `launch` app (resume, ίδιο pid) → poll έως app-UI.
  Render-detection = md5 PNG bytes· resolution bounded by screenshot cadence (~0.4s).
  Memory capture στο fixed point (render + 3s settle). Raw: `results/start.jsonl`.
- **Frame latency:** fake-source cadence probe (P3-T2/P7-T2 pattern, fresh): 10 frames ×
  300ms (> 250ms poll → no coalescing) μέσω REAL `LiveMetaGlassesAdapter` →
  `RollingBufferService` → `triggerClip`. Μετράται το adapter-reported fps + PTS-derived
  clip duration + cadence fidelity (observed/expected). Raw: `results/frame-cadence.jsonl`.
- **STT/TTS latency:** ίδια black-box μέθοδος με P4-T4 (16kHz mono pcm_s16le fixtures,
  client `perf_counter`, server `ms` fields, warm-only μετά preload). **Warmup run**
  (discarded) απομονώνει το one-time first-request overhead (P4-T4 also separation cold/warm).
  10 warm runs/scenario. Raw: `results/s1-{en,el}.jsonl`, `s4-{en,el}.jsonl`, `summary.md`.
- **Memory:** το simulator app τρέχει ως HOST macOS process (PID ορατό σε `ps`) →
  `footprint <pid>` (iOS-style dirty MB) + `ps -o rss=`. Captured μετά από κάθε cold-start
  render+settle (10 samples). Buffer/queue bounded-ness: cite P3-T2 (frame-buffer counters
  linear/bounded) + P7-T2 (clip PTS trimming). Raw: `results/start.jsonl` (footprint_mb, rss_kb).
- **Battery/thermal 10-min live:** **BLOCKED-hardware (DEV-3)** — substitute BELOW.
- Stats: median = statistics.median· p95 = R-7 linear interpolation (ίδια με P4-T4).

### Results — metrics table (10 runs/metric· ms unless noted)

| Metric | Σενάριο | n | median | p95 | min | max | Unit |
|---|---|---|---|---|---|---|---|
| **cold start** | launch_cmd wall | 10 | 244.6 | 293.3 | 129.8 | 294.7 | ms |
| **cold start** | time_to_render (από launch completion) | 10 | 481.6 | 555.5 | 391.6 | 559.9 | ms |
| **cold start** | total wall (πρό launch → render) | 10 | 734.2 | 848.6 | 523.3 | 851.5 | ms |
| **warm start (resume)** | launch_cmd wall | 10 | 268.6 | 471.2 | 159.2 | 546.3 | ms |
| **warm start (resume)** | time_to_render | 10 | 493.2 | 1359.3 | 444.4 | 1851.6 | ms |
| **warm start (resume)** | total wall | 10 | 768.1 | 1811.9 | 603.7 | 2400.0 | ms |
| **frame latency** | adapter-reported fps | 10 | 1.927 | 1.949 | 1.875 | 1.949 | fps |
| **frame latency** | clip duration (PTS-derived) | 10 | 2.876 | 2.889 | 2.832 | 2.893 | s |
| **frame latency** | cadence fidelity (obs/exp) | 10 | 1.0653 | 1.0701 | 1.0491 | 1.0714 | ratio |
| **frame latency** | frames ingested | 10 | 10/10 | — | 10 | 10 | count |
| **STT latency** | S1 en utterance→transcript (client) | 10 | **117.8** | 143.3 | 94.3 | 157.5 | ms |
| **STT latency** | S1 en (server `ms`) | 10 | 114.0 | 139.6 | 92 | 154 | ms |
| **STT latency** | S1 el utterance→transcript (client) | 10 | **141.2** | 193.5 | 138.0 | 216.3 | ms |
| **STT latency** | S1 el (server `ms`) | 10 | 137.5 | 190.6 | 135 | 214 | ms |
| **TTS latency** | S4 en E2E post→reply (client) | 10 | **1654.1** | 1847.3 | 1414.0 | 1932.6 | ms |
| **TTS latency** | S4 en server `tts_ms` | 10 | **1504.5** | 1685.4 | 1271 | 1811 | ms |
| **TTS latency** | S4 en server `total_ms` | 10 | 1651.0 | 1843.5 | 1411 | 1929 | ms |
| **TTS latency** | S4 el E2E post→reply (client) | 10 | **1635.8** | 1779.3 | 1418.6 | 1814.4 | ms |
| **TTS latency** | S4 el server `total_ms` | 10 | 1632.5 | 1775.9 | 1416 | 1811 | ms |
| **memory** | app footprint (dirty, `footprint`) | 10 | **28.0** | 30.0 | 25.0 | 30.0 | MB |
| **memory** | app RSS (`ps`, shared+dirty) | 10 | 308648 | 317019 | 301552 | 317120 | KB |
| **battery/thermal** | 10-min live | — | **BLOCKED-hardware (DEV-3)** | — | — | — | substitute below |

**Semi-cold observation (n=1, εκτός warm stats):** STT first-request overhead —
warmup run client 1123.5ms / server 196ms (fresh bridge process). Ο server-side inference
(196ms) είναι φυσιολογικός· το ~930ms client-gap είναι one-time first-request overhead
(worker wake / connection init), απομονωμένο από το warmup run. Το ίδιο pattern στο G4
re-run (1478.5ms/178ms). P4-T4 also separation cold/warm· here isolates it via discard-warmup.

### Frame-latency interpretation (honest labels)

- **Cadence fidelity median 1.065** (clip duration 2.876s vs expected 2.700s): η pipeline
  διατηρεί τη delivery cadence· το +6.5% είναι `Task.sleep(300ms)` imprecision (actual
  ~319ms) + arrival-derived PTS jitter, **όχι** pipeline-added latency. Frame counts 10/10
  (δεν υπάρχει coalescing στο 300ms > 250ms poll).
- **Adapter-reported fps median 1.93** undershoots the true ingestion rate (~3.1 fps από
  clip duration/9 gaps). Αιτία: το fps windowing της adapter (`minimumFrameRateWindowSeconds
  = 0.5`, sample update ανά ingest) underreports το true rate όταν frames.arrive < window.
  Το clip-derived PTS duration είναι το honest throughput measure· το fps readout είναι
  windowed estimate (adapter internal — δεν έχει instrument-ωθεί, R12). **Finding (όχι regression):**
  το fps readout undershoots· καταγράφεται για μελλοντική telemetry review.
- **Frame-latency characteristic (από source, δεν είναι per-frame measurement):**
  `LiveMetaGlassesAdapter.framePollIntervalNanoseconds = 250ms` bounds per-frame ingestion
  latency (frame picked up at next poll tick). DAT JPEG frames δεν φέρουν per-frame PTS
  (P7-T2 README)· arrival-derived timestamps = honest real-timebase. Physical DAT/device-side
  frame latency: **BLOCKED DEV-3**.

### Baseline status & consistency verdicts

**ΔΕΝ υπάρχει αριθμητικό Vision Bridge baseline** (επιβεβαιώθηκε στο P4-T4· repo docs +
read-only `~/vision-bridge`). Τα P4-T4 measured warm medians είναι το
**internal baseline**. Consistency check (P10-T4 fresh 10-run medians vs P4-T4):

| Metric | P4-T4 baseline | P10-T4 median | Δ% | Verdict |
|---|---|---|---|---|
| S1 en utterance→transcript (client) | 127.2 | 117.8 | **−7.4%** | IMPROVED · WITHIN ≤10% |
| S1 el utterance→transcript (client) | 152.4 | 141.2 | **−7.3%** | IMPROVED · WITHIN ≤10% |
| S4 en E2E post→reply (client) | 1731.5 | 1654.1 | **−4.5%** | IMPROVED · WITHIN ≤10% |
| S4 en server `tts_ms` | 1553.0 | 1504.5 | **−3.1%** | IMPROVED · WITHIN ≤10% |
| S4 el E2E post→reply (client) | 1744.8 | 1635.8 | **−6.2%** | IMPROVED · WITHIN ≤10% |

**Accept criterion Met:** όλα τα medians ≤10% (actually improved −3.1% έως −7.4%). Το
`bridge/` code είναι **αμετάβλητο** από το P4-T4 (docs-only commits P10-T1..T3) → η
βελτίωση είναι host-state variance (thermal/Metal cache/warmer disk), **όχι** code
optimization. Το consistency check περνά: ίδια fixtures, ίδια μέθοδος, ίδια host class.

**New internal baseline (P10-T4 warm medians, client-side ms)** για μελλοντικά tasks:
S1 en 117.8 · S1 el 141.2 · S4 en E2E 1654.1 · S4 el E2E 1635.8 · tts_ms 1504.5 ·
cold-start total 734.2 · warm-resume total 768.1 · frame fps 1.93 · footprint 28 MB.

### BLOCKED slices + VM substitutes (DEV-3)

| Contract metric | Status | VM substitute (executed) |
|---|---|---|
| battery/thermal σε 10 λεπτά live | **BLOCKED-hardware (DEV-3)** — physical glasses battery/thermal + 10-min live run prohibition | `TelemetryMappingTests` **23/23 fresh re-run, exit 0** (`results/telemetry-mapping-rerun.log`): all 8 thermal levels (unknown→shutdown) mapped + severity escalation· battery nil hidden-with-reason (never fabricate %)· ≤20% warning· StreamError thermalHot/batteryLow/peakPowerLimit discrimination. + P10-T2 fault matrix row #8 (BLOCKED-substituted, `docs/MERGE_FAULT_MATRIX.md`). |
| device-side playback latency (mic→network→playback) | **BLOCKED-hardware (DEV-3)** | Server-side STT/TTS pipeline measured (black-box bridge); device-side audio path εκτός VM scope. |
| physical DAT frame latency (real glasses) | **BLOCKED-hardware (DEV-3)** | Fake-source cadence probe through REAL adapter+buffer pipeline (PTS-derived); 250ms poll bound documented από source. |

### Limitations & honest labels

1. **Simulator cold start ≠ device cold start:** simulator benefits από warm host disk
   cache (dyld shared cache built, app binary cached). «Cold» εδώ = terminate+relaunch
   (task definition), όχι first-launch-after-install. Device cold start (flash read + dyld
   rebuild) θα είναι chậmότερο· BLOCKED DEV-3.
2. **omlx-server contention confounder:** το `omlx-server` (the agent's own LLM server,
   PID 16904)was observed at **63.4% CPU / 30% mem** κατά το G4 STT re-run → MLX inference
   latency είναι sensitive σε concurrent Metal/GPU load. G4 fresh STT (n=5) έδειξε ~299ms
   median (vs MAIN 117.8ms) under that load. **MAIN measurements** (117.8ms κ.λπ.) έγιναν
   under lighter load· το G4 variance είναι measurement-environment confounder, δεν είναι bridge
   regression. Finding: STT/TTS latency requires controlled host load για stable numbers.
3. **MOCK Hermes:** `hermes_ms ~1ms` = orchestration overhead, δεν είναι real LLM latency.
   E2E S4 περιλαμβάνει mock-reply path (P4-T4 precedent).
4. **TTS non-streaming:** Chatterbox γραφεί ολόκληρο το WAV πριν broadcast· «TTS start» =
   reply-with-audio_url arrival (P4-T4 architectural note είναι still true).
5. **EL fixture = TTS-generated** (δεν υπάρχει el `say` voice στη host) — δεν αναπαράγει genuine
   human Greek speech (P4-T4 caveat είναι still true).
6. **Memory = host-process footprint:** simulator app τρέχει ως host process· `footprint`
   dirty MB (28 median) + RSS (~301 MB, shared+dirty). Device-side memory jetsam/thermal
   memory pressure: BLOCKED DEV-3. Buffer bounded-ness cite P3-T2/P7-T2 (δεν έχουν μετρηθεί εδώ).
7. **Cold/warm start resolution:** render-detection bounded by screenshot cadence (~0.4s)·
   times είναι quantized σε ~0.4s steps. Warm resume #4 outlier (2400ms total) = simulator
   IPC variance under rapid background/foreground cycling — kept (δεν απορρίφθηκαν σιωπηλά).

### Evidence pointers

- Raw per-run: `docs/merge-evidence/P10-T4/results/*.jsonl` (start 20, frame-cadence 10+10 main/g4,
  s1-en/el 11+6 main/g4, s4-en/el 10+10 warmup-discarded, telemetry-mapping-rerun.log)
- Auto summary: `docs/merge-evidence/P10-T4/results/summary.md`
- Drivers: `p10t4-start-probe.py`· `p10t4-frame-cadence-probe.swift`· `bench_p10t4.py`· `mock_hermes.py`
- Bridge logs (R7 clean — loopback only, token env-only): `bridge-p10t4.log`, `bridge-p10t4-g4.log`
- Fixtures: `docs/merge-evidence/P10-T4/results/fixtures/*.wav` (md5-identical to P4-T4)

---

*(Μελλοντικά phases προσαρτούν εδώ τα δικά τους sections — π.χ. Transport,
Capture/UI latency — με ίδια methodology και baseline-table format.)*