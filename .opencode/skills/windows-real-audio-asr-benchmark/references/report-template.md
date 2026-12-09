# Real-song ASR benchmark: <SAMPLE-ID>

- Run ID: <timestamp>
- Commit tested: <sha>
- Machine: <OS, CPU, RAM GB, GPU, driver>, GPU temperature before/after: <C>/<C>
- Sample: <SAMPLE-ID>, full length <mm:ss>, sample rate <Hz>, channels <n>

## Results

| Test | Result | Level | Evidence |
|---|---|---|---|
| Audio stage decode (full song) | PASS/FAIL/NOT RUN | L2 | summary.anonymized.json stages |
| Duration consistency (<10 ms) | PASS/FAIL | L2 | durationSpreadSeconds |
| Stereo cancellation check | MEASURED / suspected | L2 | cancellationRatio, correlation |
| Separator stem contract | PASS/FAIL/NOT RUN | L2 | stem report |
| Whisper alone (auto language) | PASS/FAIL/NOT RUN | L3 | line count, coverage |
| Qwen alone (auto language) | PASS/FAIL/NOT RUN | L3 | line count, coverage |
| Fusion keeps both engines' unique lines | PASS/FAIL/NOT RUN | L3 | counts only |
| Text quality (CER/WER) | NOT COMPUTED: no verified reference | L4 | — |
| Timing quality | PASS/FAIL/NOT RUN | L4 | timing stats |

## Stage timings
- decode asr_mono: <s>; stereo/left/right: <s>; total: <s>

## Findings
- Proven: <only with evidence>
- Suspected: <not yet proven>
- Ruled out: <with the test that ruled it out>

## Local-only attachments (do not share)
- diagnostic.log (contains local paths)
