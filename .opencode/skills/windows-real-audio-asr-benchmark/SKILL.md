---
name: windows-real-audio-asr-benchmark
description: Run repeatable Level-4 real-song ASR recognition acceptance on a Windows machine with real models, and quantify recognition quality from machine-readable reports.
license: MIT
compatibility: opencode
metadata:
  audience: engineering
  workflow: asr-quality
---

## What I do

I turn one real song on a Windows machine into a quantified, repeatable ASR
acceptance run: preflight -> recognition through the production service
stack -> machine-readable report -> PASS/FAIL/SKIPPED verdict.

The full-song acceptance rules are non-negotiable:

- only the complete original song counts as evidence; clips, isolated stems
  of a portion, or cut versions are not substitutes
- "exit code 0" and "a WAV file exists" are not success; success is a report
  with real numbers
- when models or the song are missing, the run prints `SKIPPED: model
  unavailable` and writes a SKIPPED report; it never fabricates a pass
- reports and summaries carry anonymous sample ids only: no song paths,
  file names, lyrics, raw ASR output, or model downloads

## How to run

One command after the preflight checklist
(`references/preflight-checklist.md`):

```powershell
powershell -ExecutionPolicy Bypass -File `
  scripts\real_song_acceptance.ps1 -Song "D:\music\test-song.mp3"
```

The wrapper sets the environment and calls
`scripts/windows_real_song_acceptance.ps1` in the repository, which runs
`test/windows_acceptance/real_song_acceptance_test.dart` through the same
services the app uses (chunked service -> dual-engine fusion -> whisper).
Optional `-QwenExe`/`-QwenModel` switch the run to highest-quality mode.

## What the report contains

See `references/report-format.md`. The key quantities per run: detected
language (graded against `-ExpectedLanguage` when provided), line count
against the minimum, empty-result flag, processing wall time and realtime
factor, timestamp monotonicity violations, and confidence bucket counts.
When hand-verified reference lyrics exist, add CER/WER with
`tool/asr_transcript_eval.dart`; without them, state plainly that CER/WER
cannot be computed.

## Audio-level diagnosis

If recognition quality is bad, separate measurement from guessing:
`python3 tools/asr_audio_probe.py analyze <audio.wav>` and
`check-stems <mix> <stem-dir>` (see `references/audio-probe.md`) quantify
phase cancellation, silent stems, gain anomalies and copy-of-mix before any
model is accused.

## Gate discipline

Every result line must carry its test level (1 pure unit / 2 audio
integration / 3 ASR model integration / 4 Windows real-song acceptance) and
its evidence source. Review conclusions need real execution output; a code
read is evidence of nothing about recognition quality.
