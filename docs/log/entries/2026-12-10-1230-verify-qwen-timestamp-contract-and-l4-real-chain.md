# [2026-12-10 12:30] Verify the Qwen timestamp contract and harden the L4 real-song chain

- Scope: Phase-2 acceptance closure on the arena branch after main sync
  (`82dc959`): (A) sample identity and stage-duration tooling for the
  221.496 s vs 244.9 s discrepancy; (B) DirectML root-cause evidence chain
  and a serial CPU-vs-DML comparison harness (root cause NOT claimed); (C)
  an explicit Qwen3-ASR timestamp schema adapter with a nine-case fixture
  matrix and downstream checks; (D) the L4 acceptance chain rewritten to
  cover separation → stem audit → fallback without bypasses and to obey
  the twelve script-discipline rules; (E) an anonymous five-state evidence
  report. Windows/GPU items stay NOT_RUN in the report; nothing unrun is
  reported as passed.
- Files:
  - `lib/features/transcription/data/services/qwen_timestamp_parser.dart`
    (new): explicit timestamp contract — seconds-only units with a loud
    milliseconds-as-seconds guard, alias table, counted rejects, negative
    and inverted spans rejected or normalised, audio-duration bounds.
  - `lib/features/transcription/data/services/qwen3_asr_native_transcription_service.dart`:
    parsing delegates to the parser; publishes `qwenTimestampSchema`
    diagnostics in the recognition metadata.
  - `test/features/transcription/qwen_timestamp_parser_test.dart` (new):
    fixture matrix (normal / empty / missing / wrong types / negative /
    out-of-range / inverted / duplicated-non-monotonic / wrong unit) plus
    downstream row validity, grouping, nested words, schema-separation.
  - `test/windows_acceptance/real_song_acceptance_test.dart`: full-chain
    mode (production separator + VocalStemAuditor + fallback with
    `notVocalInput`), unique per-run work directory (the shared
    `%TEMP%\lyric_forge_acceptance` is never deleted), five-state evidence
    rows, CER/WER NOT_AVAILABLE contract.
  - `scripts/windows_real_song_acceptance.ps1`: twelve-discipline driver
    (exit-code-and-content checks, check-stems double check, unique temp,
    abnormal-exit cleanup, RAM guard, serial model loads, separated
    FAIL/SKIPPED/NOT_RUN rows, preconditions never counted as evidence).
  - `scripts/real_song_acceptance.ps1` (new): thin wrapper named by the
    skill and the brief.
  - `scripts/compare_separator_providers.ps1` (new): serial
    `--provider cpu` then `--provider dml` on one converted input with
    anonymous LF_STATS comparison and check-stems double checks.
  - `tools/asr_sample_timeline.py` (new): four measurement stages and a
    boolean-only identity comparison (`timeline --compare`); file hashes
    stay in memory and are never emitted.
  - `tools/asr_audio_probe.py`: `cer` sub-command (numbers only).
  - `tools/tests/test_asr_sample_timeline.py` (new),
    `tools/tests/test_asr_audio_probe.py`: CER cases and a check-stems
    error-path exit-code case.
  - `.opencode/skills/windows-real-audio-asr-benchmark/SKILL.md`: two
    report modes, five-state rows, discipline list, tool entry points.
  - `docs/asr_phase2_directml_qwen_l4_report.md` (new): anonymous
    acceptance report with the evidence matrix.
  - `docs/log/timestamp_corrections.md`: Commit links row registering
    `327fd7e1` for the phase-1 entry.
- Validation:
  - `python3 -m unittest discover -s tools/tests -p "test_*.py"` => 24
    tests passed (2 FFmpeg-conditional skips) on this machine.
  - Dart changes run through CI (`flutter analyze --no-pub
    --no-fatal-infos`, full `flutter test`): all green on the final
    branch head — Flutter Quality Gate run 48481585562 (5m40s),
    ASR audio regression validation run 48481585537 (dart-asr-regression
    2m0s, python-audio-probe 44s).
  - Windows L4, DirectML CPU comparison, and the sample-identity check are
    NOT_RUN here (no Windows/GPU/real song in the sandbox) and are marked
    so in the report; the GUI real-E2E numbers in the report are the
    user's own Windows runs.
- Notes:
  - The DirectML anomaly is localised to the ONNX Run outputs on the DML
    execution provider (writer clamps, LF_STATS is pre-clamp, one shared
    exported model, deterministic numbers); three hypotheses stay
    explicitly unverified until the serial CPU/DML comparison runs.
  - 221.496 s vs 244.9 s: different measurement stages (decoded-WAV
    duration vs lyrics reach); sample identity across rounds is recorded
    as NOT CONFIRMED until `timeline --compare` settles it.
  - Two confirmed parser defects (negative times leaking, inverted spans
    producing end-before-start rows) are fixed with tests; no threshold or
    fallback/audit behaviour was relaxed.
  - Reports and the PR use anonymous sample ids only; no audio, lyrics,
    paths or model files are committed.
- Commit: Verify the Qwen timestamp contract and harden the L4 real-song chain
