# P10-T4 results summary (auto-generated from raw JSONL)

Consistency check vs P4-T4 internal baseline (warm medians, client-side ms).
Regression rule: median >10% worse → τεκμηρίωση (docs/MERGE_PERFORMANCE.md).

| scenario | fixture | lang | metric | n | median | p95 | min | max | P4-T4 baseline | Δ% | verdict |
|---|---|---|---|---|---|---|---|---|---|---|---|
| s1-utt-to-transcript | en-short-16k.wav | en-US | client_ms | 10 | 117.8 | 143.3 | 94.3 | 157.5 | 127.2 | -7.4% | IMPROVED (-7.4%) |
| s1-utt-to-transcript | en-short-16k.wav | en-US | server_ms | 10 | 114.0 | 139.6 | 92 | 154 | — | — | — (no baseline for this field) |
| s1-utt-to-transcript | el-short-16k.wav | el-GR | client_ms | 10 | 141.2 | 193.5 | 138.0 | 216.3 | 152.4 | -7.3% | IMPROVED (-7.3%) |
| s1-utt-to-transcript | el-short-16k.wav | el-GR | server_ms | 10 | 137.5 | 190.6 | 135 | 214 | — | — | — (no baseline for this field) |
| s4-end-to-end | en-short-16k.wav | en-US | client_post_to_reply_ms | 10 | 1654.1 | 1847.3 | 1414.0 | 1932.6 | 1731.5 | -4.5% | IMPROVED (-4.5%) |
| s4-end-to-end | en-short-16k.wav | en-US | server_total_ms | 10 | 1651.0 | 1843.5 | 1411 | 1929 | — | — | — (no baseline for this field) |
| s4-end-to-end | en-short-16k.wav | en-US | server_tts_ms | 10 | 1504.5 | 1685.4 | 1271 | 1811 | 1553.0 | -3.1% | IMPROVED (-3.1%) |
| s4-end-to-end | el-short-16k.wav | el-GR | client_post_to_reply_ms | 10 | 1635.8 | 1779.3 | 1418.6 | 1814.4 | 1744.8 | -6.2% | IMPROVED (-6.2%) |
| s4-end-to-end | el-short-16k.wav | el-GR | server_total_ms | 10 | 1632.5 | 1775.9 | 1416 | 1811 | — | — | — (no baseline for this field) |
