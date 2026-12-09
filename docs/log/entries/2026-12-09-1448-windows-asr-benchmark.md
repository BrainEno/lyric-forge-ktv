# [2026-12-09 14:48] Add Windows real-audio ASR benchmark harness

- Scope: Add a reusable, privacy-aware local Windows preflight and test entry point, and document the current ASR data-flow evidence and limitations. This is not a verified real-song root-cause fix.
- Files: `.opencode/skills/windows-real-audio-asr-benchmark/SKILL.md`, `scripts/Invoke-WindowsAsrBenchmark.ps1`, `references/pipeline-audit.md`.
- Validation:
  - `git diff --check` and a separate whitespace/NUL scan of all new text files => PASS.
  - Python JSON fixture parsing and Windows harness static-contract/path checks => PASS; no PowerShell runtime is installed, so PowerShell parsing/execution is NOT RUN.
  - Direct g++ build and run of the self-contained native separator synthetic WAV/protocol tests => PASS, 154 checks, 0 failures; this does not run ONNX inference or test DirectML/CPU parity.
  - `dart format`, `flutter analyze`, Flutter tests => NOT RUN (Flutter and Dart SDK unavailable in this Linux cloud environment).
  - Real audio, local model integration, complete Roadhouse Blues, and Windows UI recognition => NOT RUN (audio/models/Windows UI unavailable; no audio fixtures were fabricated).
- Notes: Source audit confirms the current fusion path keeps unmatched secondary rows as low-confidence review suggestions and records disagreements; existing regression tests cover the historical Qwen-primary omission concern. It does not establish why Roadhouse Blues was previously labeled `nn` or returned a single row. Proven source gaps include missing Dart-level independent stem waveform/metadata inspection and no channel-correlation-aware mono conversion; neither has been demonstrated as the cause for the unavailable real recording. The harness requires the user to confirm the original full recording and provide its expected duration, runs tests serially, emits an aggregate-only JSON report, and leaves app recognition/UI interaction explicitly manual. Its Windows/PowerShell behavior requires local verification.
- Commit: `Add Windows real-audio ASR benchmark harness`
