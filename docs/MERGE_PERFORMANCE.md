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

*(Μελλοντικά phases προσαρτούν εδώ τα δικά τους sections — π.χ. Transport,
Capture/UI latency — με ίδια methodology και baseline-table format.)*