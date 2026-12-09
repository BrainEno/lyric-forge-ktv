---
name: windows-real-audio-asr-benchmark
description: Run privacy-preserving, full-file Windows ASR preflight and Flutter regression tests; use before/after transcription pipeline changes or for user-authorized real-song validation.
---

# Windows real-audio ASR benchmark

## Trigger

Use for ASR/audio-pipeline changes, a suspected real-song regression, or a user-requested local Windows acceptance run. Do not claim recognition quality from preflight or unit tests alone.

## Before running

1. Confirm the repository and active branch; do not switch branches or discard work.
2. Obtain the user's explicit selection of an original, complete audio file. `-AudioPath` is local input only. The script never uploads it, downloads models, or emits its name/path/hash/transcript in the summary.
3. Ensure Flutter (the version pinned by `.fvmrc`), Dart, FFmpeg/ffprobe, and the local ASR models/runtime are installed. Pass model-cache roots only as local command-line arguments; the report reveals availability, not paths.
4. Close unrelated GPU-intensive applications. The harness runs regression tests serially and checks available RAM, GPU availability, VRAM and temperature when `nvidia-smi` is available. A missing GPU temperature reading is `unknown`, not a pass.
5. Confirm the user has enough disk space for private logs and application output. No model is downloaded by this skill.

## Run

From the repository root in PowerShell:

```powershell
.opencode/skills/windows-real-audio-asr-benchmark/scripts/Invoke-WindowsAsrBenchmark.ps1 `
  -AudioPath 'D:\your-private-library\complete-song.flac' `
  -ExpectedFullDurationMs 245123 `
  -ConfirmFullOriginal `
  -ModelCacheRoot @('D:\LyricForge\models')
```

Replace the example `245123` with the duration in milliseconds of the user's complete original recording; do not use an excerpt's duration. The script checks the probed file against that user-supplied value (±500 ms) and requires `-ConfirmFullOriginal`; this is an explicit user assertion, not cryptographic proof that the file is an unedited commercial master.

Use `-LaunchApp` to start the Windows Flutter application after the preflight and focused tests. Import the exact selected file in the app and run recognition using the desired settings. UI interaction is manual: this skill does not claim computer-use automation or recognition completion. The real song must remain the full original file; no excerpt or clip is accepted by this harness.

The script runs focused fusion, language-detection-policy, chunk, audio-energy, vocal-separation contract and workflow tests serially. If CMake is present, it also builds/runs the native separator's synthetic WAV/protocol tests in a unique temporary directory and removes only that directory afterward; those tests do not run ONNX inference or establish separation quality. It records a local console log and emits a compact JSON report under the selected output directory. Review the app's actual recognition output and diagnostics locally; use `tool/asr_quality_report.dart` only when there is a manually verified reference for this exact recording. Never invent a reference or derive one from the hypothesis.

## Data handling and privacy

- The source audio remains on the Windows computer. Do not upload it, its filename, private path, lyrics, raw ASR output, or model files.
- The machine-local log is for private troubleshooting and may contain local test diagnostics. Keep it out of GitHub issues, PRs, CI artifacts, and shared folders.
- The JSON summary contains a random sample ID, audio technical metadata, test statuses, aggregate timing/resource readings, and model/runtime availability flags only. It must not contain audio filename/path/hash or transcript text.
- If a reference is used, store it locally with its exact recording provenance and human review. Do not publish it.

## Failure handling

- Missing SDK, FFmpeg, audio, or selected model: report `SKIPPED` or `FAIL` with the missing capability; do not download or silently switch models.
- Any Flutter test failure is `FAIL`; do not reduce assertions or remove samples.
- The harness does not invoke production separation or ASR by itself. Do not mark vocal separation, model integration, full-song transcription, or UI recognition as passed unless those stages were actually run and their evidence reviewed.
- Unknown GPU temperature/provider parity must remain unknown. Do not treat a successful process exit or generated stem as evidence of clean vocals.
- Preserve logs locally and remove only temporary files created by the harness. Do not delete app/model caches.

## Acceptance levels

1. **Unit/contract tests:** `PASS` only when all focused Flutter tests pass.
2. **Audio processing integration:** `NOT RUN` unless real decoding and separator outputs are inspected for duration, rate, channels, amplitude/energy and audible content.
3. **ASR model integration:** `NOT RUN` unless Whisper and Qwen were individually executed and their actual inputs/outputs retained locally.
4. **Full-song Windows acceptance:** `NOT RUN` until the complete selected original was recognized in the app and the result/logs were inspected. UI interaction remains manual without a computer-use tool or a production integration-test API.

Report text accuracy and timing separately. CER/WER require an exact-recording human reference; otherwise mark them `NOT COMPUTABLE`. Record processing time and real-time factor only from the completed full-song run.

## Report format

Include: sample ID; exact full-file duration and audio technical metadata; branch/commit; Flutter/Dart/FFmpeg and runtime/model availability; RAM/VRAM/GPU-temperature readings; each test level as `PASS`, `FAIL`, `SKIPPED`, or `NOT RUN`; Whisper/Qwen language and line counts only when genuinely observed; separation content inspection status; processing time/RTF; CER/WER/coverage only with approved reference; evidence paths only in the private local log (never in shared reports); and unresolved issues.
