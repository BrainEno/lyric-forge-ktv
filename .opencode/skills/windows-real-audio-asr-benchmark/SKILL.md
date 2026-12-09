# windows-real-audio-asr-benchmark

Measure how Lyric Forge KTV's ASR pipeline handles a **full-length real song**
on a Windows PC, and produce an anonymised report. Written so a local agent
(OpenCode or similar) can run it. Every step reports PASS / FAIL / SKIPPED /
NOT RUN; nothing is reported as passed unless it actually ran.

## When to use

- The user asks to test recognition on a real song, or to verify an ASR fix.
- A change touches `lib/features/transcription/`, `native/vocal_separator/`,
  or the fusion code in `lib/features/transcription/data/services/high_quality_transcription_service.dart`.
- Before and after comparison of a fix on the same song is needed.

## Hard rules

1. **Full song only.** Never use a 30 s clip, a 245 s isolated copy, or any
   other trimmed version as a stand-in for the full recording.
2. **No downloads.** Use the audio the user already has. If none is given, ask
   for a path. Do not fetch audio or lyrics from the internet.
3. **No fabricated reference.** CER/WER are computed only against a
   human-verified reference that matches the exact recording version. Without
   one, report counts, coverage, timing and anomalies only.
4. **Privacy.** Never commit or upload the audio, file names, lyrics, raw ASR
   output, private paths or credentials. Public output uses sample IDs such as
   `SAMPLE-A`.
5. **Serial execution.** One heavy model at a time. Do not run the separator,
   Whisper and Qwen concurrently.
6. **Exit code is not evidence.** A separator or FFmpeg exit code 0 proves
   nothing about content. Check the measured output.

## Pre-flight checks

| Check | How | If it fails |
|---|---|---|
| Git state | `git status`, `git branch --show-current` | Ask the user to commit or stash. Do not switch branches. |
| Latest code | `git fetch` and compare to the branch | Report the commit tested. |
| FFmpeg | `ffmpeg -version` | Install it, or pass `-FfmpegPath`. |
| Python 3 | `python --version` | Install Python 3.11+. |
| Flutter/Dart | `flutter --version` | Needed only for app-level runs. Otherwise mark those rows NOT RUN. |
| Models | Check the paths in app settings; do not download | Mark ASR rows SKIPPED: model unavailable. |
| RAM | Win32_OperatingSystem (done by the script) | Warn if under 16 GB free. |
| VRAM / GPU temp | `nvidia-smi --query-gpu=name,memory.free,temperature.gpu --format=csv` | Pause if temperature is high, and report it. |

## Procedure

1. Run pre-flight checks above. Record the commit SHA.
2. Run the audio stage check on the full song:
   ```powershell
   .opencode\skills\windows-real-audio-asr-benchmark\scripts\Invoke-RealSongAudioQc.ps1 `
     -AudioPath "<path-to-full-song>" -SampleId SAMPLE-A
   ```
   It decodes asr_mono (production `-ac 1`), stereo, left and right, measures
   each, and writes `summary.anonymized.json` plus a local `diagnostic.log`.
3. Run the unit and audio contract tests:
   ```powershell
   python -m unittest discover -s tool\asr_audio_qc -p "test_*.py" -v
   ```
4. Run the app-level ASR harness only if it exists for the current revision
   (see `references/windows-acceptance.md` for the status). Otherwise mark
   Whisper, Qwen, fusion and UI rows NOT RUN and say why.
5. Compare with the previous run for the same SAMPLE ID, if there is one.
6. Write the report using `references/report-template.md`. Keep only anonymised
   numbers in anything that might be shared.

## Failure handling

- FFmpeg fails on a stage: record the stage as FAIL with the reason code. Do
  not continue silently, and do not substitute another file.
- QC reports non-finite samples, clipping above 0.1%, or a stem that is
  entirely silent: FAIL that stage. Do not retry the separator with wider
  tolerances.
- Stereo `cancellationSuspected` is true: this is a finding, not an automatic
  bug. Compare the stereo, left and right stage RMS and report it. Do not
  change the production downmix on this evidence alone.
- Timeouts or out-of-memory: stop the run, stop the child processes the run
  started, delete temporary WAV files in the run folder, and keep the log.

## Acceptance criteria

- Every stage is MEASURED with duration matching the source within 10 ms
  (`durationSpreadSeconds`), no non-finite samples, and sample rate 16 kHz for
  ASR stages.
- The Python unit tests pass on the machine that ran the benchmark.
- Recognition-level rows are PASS only when the app harness ran on the full
  song and produced output that was checked against a verified reference, or
  against the stated coverage/count thresholds for a reference-free run.

## Report format

Use `references/report-template.md`. Each row states: test name, result
(PASS/FAIL/SKIPPED/NOT RUN), environment (OS, GPU, commit SHA), and evidence
(sample ID plus the file or metric name). Do not include song titles, lyrics or
local paths.

## Files

- `scripts/Invoke-RealSongAudioQc.ps1`: Windows stage decoding and measurement.
- `tool/asr_audio_qc/audio_qc.py`: the measurement tool it calls (repo root).
- `references/windows-acceptance.md`: what is automated, what is not, and why.
- `references/report-template.md`: the anonymised report layout.
- `references/privacy.md`: what may and may not leave the machine.
