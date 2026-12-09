# Report format (acceptance_report.json)

The acceptance test writes `acceptance_report.json` under
`LYRIC_FORGE_ACCEPTANCE_OUT` (default `artifacts/windows-acceptance`).
Every field is quantitative and path-free.

## Fields

| field | meaning |
| --- | --- |
| `status` | `PASS`, `FAIL`, or `SKIPPED` (with `reason`) |
| `sampleId` | anonymous id (hash or run-scoped `sample-*`) |
| `mode` | `whisperOnly` or `highestQuality` |
| `engineOrder` | which engine ran first |
| `detectedLanguage` | recognition-run language; with `expectedLanguage` the `languageMatches` boolean grades the language probe |
| `lineCount` | recognised lyric lines |
| `emptyResult` | true when nothing was recognised |
| `processingMs` | wall time of the recognition run |
| `audioEndMs` | end timestamp of the last line (song length actually covered) |
| `realtimeFactor` | `processingMs / audioEndMs` (1.0 = realtime) |
| `nonMonotonicStarts` | lines whose start goes backwards (stitching health) |
| `negativeSpans` | lines with empty time spans (aligner/draft health) |
| `minimumLines` / `meetsMinimumLines` | configured floor (default 3) and whether it is met |
| `confidenceCounts` | `scored` / `unscored` / `review` (confidence <= 60) line counts |

## Verdict rules

- `PASS`: run completed, `emptyResult` false, `negativeSpans` 0
- `FAIL`: run threw, produced no lines, or wrote broken time spans
- `SKIPPED`: env or song missing - written with `reason`, test prints
  `SKIPPED: model unavailable` / `SKIPPED: real song unavailable`

## Aggregate tables

For multi-run summaries group by engine (Qwen/Whisper/fused), language
(`en`/`zh`/...), and clip length (`0-10s`/`10s+`): CER/WER mean, median,
P95, sample counts. Without hand-verified reference lyrics, report
"cannot compute CER/WER" instead of numbers.
