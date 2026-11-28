# P4-T4 results summary (auto-generated from raw JSONL)

| scenario | fixture | lang | phase | metric | n | median | p95 | min | max |
|---|---|---|---|---|---|---|---|---|---|
| s1-utt-to-transcript | el-short-16k.wav | el-GR | warm | client_ms | 10 | 152.4 | 159.2 | 149.6 | 164.1 |
| s1-utt-to-transcript | el-short-16k.wav | el-GR | warm | server_ms | 10 | 148.5 | 156.6 | 146 | 162 |
| s1-utt-to-transcript | en-short-16k.wav | en-US | cold | client_ms | 1 | 778.9 | 778.9 | 778.9 | 778.9 |
| s1-utt-to-transcript | en-short-16k.wav | en-US | cold | server_ms | 1 | 748 | 748 | 748 | 748 |
| s1-utt-to-transcript | en-short-16k.wav | en-US | warm | client_ms | 10 | 127.2 | 130.0 | 124.2 | 130.2 |
| s1-utt-to-transcript | en-short-16k.wav | en-US | warm | server_ms | 10 | 122.5 | 126.1 | 120 | 127 |
| s2-transcript-to-reply | - | - | warm | client_reply_ms | 10 | 1483.1 | 2170.4 | 1209.8 | 2697.8 |
| s2-transcript-to-reply | - | - | warm | server_hermes_ms | 10 | 1.0 | 1.0 | 1 | 1 |
| s3-reply-to-tts-start | - | - | warm | client_reply_ms | 10 | 1555.3 | 1593.8 | 1527.3 | 1600.8 |
| s3-reply-to-tts-start | - | - | warm | server_tts_ms | 10 | 1553.0 | 1591.8 | 1525 | 1599 |
| s3-reply-to-tts-start | - | - | warm | fetch_ms | 10 | 0.5 | 0.6 | 0.5 | 0.6 |
| s4-end-to-end | el-short-16k.wav | el-GR | warm | client_post_to_transcript_ms | 10 | 181.7 | 187.5 | 179.6 | 189.3 |
| s4-end-to-end | el-short-16k.wav | el-GR | warm | client_post_to_reply_ms | 10 | 1744.8 | 1762.2 | 1725.3 | 1767.6 |
| s4-end-to-end | el-short-16k.wav | el-GR | warm | client_transcript_to_reply_ms | 10 | 1564.2 | 1577.1 | 1543.5 | 1578.3 |
| s4-end-to-end | el-short-16k.wav | el-GR | warm | server_stt_ms | 10 | 178.5 | 184.2 | 176 | 186 |
| s4-end-to-end | el-short-16k.wav | el-GR | warm | server_hermes_ms | 10 | 1.0 | 1.0 | 0 | 1 |
| s4-end-to-end | el-short-16k.wav | el-GR | warm | server_tts_ms | 10 | 1563.5 | 1576.1 | 1543 | 1577 |
| s4-end-to-end | el-short-16k.wav | el-GR | warm | server_total_ms | 10 | 1741.5 | 1758.6 | 1723 | 1764 |
| s4-end-to-end | en-short-16k.wav | en-US | warm | client_post_to_transcript_ms | 10 | 157.9 | 164.2 | 155.2 | 164.8 |
| s4-end-to-end | en-short-16k.wav | en-US | warm | client_post_to_reply_ms | 10 | 1731.5 | 1753.9 | 1703.8 | 1756.5 |
| s4-end-to-end | en-short-16k.wav | en-US | warm | client_transcript_to_reply_ms | 10 | 1574.2 | 1596.2 | 1548.4 | 1600.5 |
| s4-end-to-end | en-short-16k.wav | en-US | warm | server_stt_ms | 10 | 154.0 | 161.1 | 152 | 162 |
| s4-end-to-end | en-short-16k.wav | en-US | warm | server_hermes_ms | 10 | 1.0 | 1.0 | 0 | 1 |
| s4-end-to-end | en-short-16k.wav | en-US | warm | server_tts_ms | 10 | 1573.5 | 1595.5 | 1548 | 1600 |
| s4-end-to-end | en-short-16k.wav | en-US | warm | server_total_ms | 10 | 1728.5 | 1750.3 | 1701 | 1753 |

Cold/warm single observations (n=1, not included in warm stats):
- s1 STT cold (instance #1, fresh worker): client=778.9ms server=748ms ok=True — Cohere load 0.57s (bridge log)
- TTS cold (instance #1, no preload): client_reply=25043.1ms server_tts=25039ms ok=False — load 17.83s + gen exceeded 25s tts_timeout -> iOS fallback (bridge log)
- TTS warm fixture-gen (instance #2, preloaded): client_reply=1708.8ms server_tts=1705ms ok=True -> el-short-16k.wav
- probe system-voice: lang=auto ms=167 text='Hello. This is a short test of the local audio laboratory on'

## S5 quality
```json
{
 "scenario": "s5-quality",
 "exact_match": {
  "en": {
   "runs": 10,
   "exact": 10,
   "rate": 1.0
  },
  "el": {
   "runs": 10,
   "exact": 0,
   "rate": 0.0,
   "caveat": "fixture is Chatterbox-generated speech; TTS pronunciation variance affects WER"
  }
 },
 "wer": {
  "en": {
   "runs": 10,
   "median": 0.0,
   "max": 0.0,
   "samples": [
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0,
    0.0
   ]
  },
  "el": {
   "runs": 10,
   "median": 0.1429,
   "max": 0.1429
  }
 },
 "normalization": {
  "el-GR->el": true,
  "en-US->en": true,
  "auto+tone": false,
  "observed": {
   "el-GR": "el",
   "en-US": "en",
   "auto": "auto"
  }
 }
}
```

## Reproducibility (median original vs re-run)
- s1 en warm client_ms: original median=127.2ms (n=10) vs repro median=130.8ms (n=10) → delta=+2.8% → WITHIN ~10%
- s4 en post->reply client ms: original median=1731.5ms (n=10) vs repro median=1677.8ms (n=10) → delta=-3.1% → WITHIN ~10%
