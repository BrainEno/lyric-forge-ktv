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
stack (separation -> stem audit -> fallback -> ASR) -> machine-readable
report -> per-evidence verdicts.

The full-song acceptance rules are non-negotiable:

- only the complete original song counts as evidence; clips, isolated stems
  of a portion, or cut versions are not substitutes
- "exit code 0", "CLI help printed", "a model file exists", "the process
  started" and "a WAV file exists" are not success; every subprocess is
  judged by BOTH its process exit code and its content (JSON ok / LF_STATS)
- report rows use the five states PASS / FAIL / NOT_RUN / SKIPPED /
  NOT_AVAILABLE and are reported separately — never merge a NOT_RUN into a
  pass, and never present one sample as a general accuracy improvement
- when models or the song are missing, the run prints `SKIPPED: model
  unavailable` and writes a SKIPPED report; it never fabricates a pass
- under 4 GB of total RAM no inference runs at all
- whisper and Qwen models load serially — never concurrently
- each run uses its own unique temp directory and removes only directories
  it created; the shared `%TEMP%\lyric_forge_acceptance` is never deleted
- CER/WER are NOT_AVAILABLE until hand-verified reference lyrics exist
- reports and summaries carry anonymous sample ids only: no song paths,
  file names, lyrics, raw ASR output, or model downloads

## How to run

One command after the preflight checklist
(`references/preflight-checklist.md`):

```powershell
powershell -ExecutionPolicy Bypass -File `
  scripts\real_song_acceptance.ps1 -Song "D:\music\test-song.mp3"
```

(`scripts\real_song_acceptance.ps1` is a thin wrapper around
`scripts\windows_real_song_acceptance.ps1`; both accept the same
parameters.) `-Mode gui-e2e` runs only the app service stack,
`-Mode diagnostics` only the independent model diagnostics, `-Mode both`
(default) runs each and reports them in separate rows. Optional
`-QwenExe`/`-QwenModel` switch recognition to highest-quality mode;
`-SeparatorCli`/`-SeparatorModel` enable the real chain (separation ->
stem audit -> fallback) before ASR.

## What the report contains

See `references/report-format.md`. One row per evidence item: gui-e2e,
stem audit (JSON ok + exit code), fallback (trigger and the audio that
actually reached ASR), whisper, qwen (schema diagnostics), language
detection, forced English, DirectML (provider run + numeric diagnostics),
CPU comparison (serial CPU/DML on the same input), CER/WER. The key
quantities per run: detected language (graded against `-ExpectedLanguage`
when provided), line count against the minimum, empty-result flag,
processing wall time and realtime factor, timestamp monotonicity
violations, and confidence bucket counts. CER/WER are computed only from
hand-verified reference lyrics (`tools/asr_audio_probe.py cer`); without
them the row states NOT_AVAILABLE.

## Audio-level diagnosis

If recognition quality is bad, separate measurement from guessing:
`python3 tools/asr_audio_probe.py analyze <audio.wav>` and
`check-stems <mix.wav> <stem-dir>` (see `references/audio-probe.md`)
quantify phase cancellation, silent stems, gain anomalies and copy-of-mix
before any model is accused. `python3 tools/asr_sample_timeline.py
timeline --compare <round1.wav> <round2.wav>` proves whether two rounds
used the same sample and reports each measurement stage's duration
(container vs decoded vs WAV header vs lyrics reach). For the DirectML
question, `scripts\compare_separator_providers.ps1` runs the separator
serially with `--provider cpu` then `--provider dml` on the same converted
input and compares the anonymous LF_STATS numbers — models are never
loaded concurrently.

## Gate discipline

Every result line must carry its test level (1 pure unit / 2 audio
integration / 3 ASR model integration / 4 Windows real-song acceptance),
its evidence source, and which mode produced it (GUI real E2E / harness /
static or synthetic). Review conclusions need real execution output; a code
read is evidence of nothing about recognition quality.
