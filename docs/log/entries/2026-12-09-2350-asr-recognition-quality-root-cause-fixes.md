# [2026-12-09 23:50] Fix ASR recognition root causes with the regression harness

- Scope: full investigation and root-cause fix for real-song recognition quality
  (sample A: complete song; symptoms: `en` misdetected as `nn`, one
  subtitle/credit-like line instead of lyrics).
  - Confirmed root causes fixed at the implementation level:
    F-2 phase-cancelling `(L+R)/2` downmix (anti-phase vocals lost 100%),
    F-1 content-unaudited vocal stems (silent/copied stems reached ASR),
    F-2b mono-only language-probe normalization, F-4 suspect drafts saved
    with no signal. Suspected/excluded causes are separated in
    `docs/asr_root_cause_investigation.md`.
  - New measurement pipeline: `StereoDownmixPolicy` + `PcmWavChannelStats`
    + `AsrStereoDownmixProbe` (8 s stereo probe, one decision reused across
    engine, shared-audio and chunk paths) + `VocalStemAuditor` (measured
    stem contract) + `TranscriptSanity` (flag-only draft assessment).
  - Thresholds justified in code comments and covered by boundary tests:
    correlation <= -0.30, mid retention 0.50, silent energy 1e-5, sparse
    45 s/line, credit-like only when <= 2 lines.
  - Four-level regression harness: Level 1/2 Dart tests with real WAV
    fixtures (anti-phase, silent, mono, malformed, truncated stems),
    Level 3 env-gated SKIPPED convention, Level 4 Windows real-song
    acceptance entry (`scripts/windows_real_song_acceptance.ps1` + skill
    `.opencode/skills/windows-real-audio-asr-benchmark/`).
- Files:
  - New: `lib/features/transcription/domain/models/stereo_downmix.dart`,
    `lib/features/transcription/domain/models/transcript_sanity.dart`,
    `lib/features/transcription/domain/services/vocal_stem_auditor.dart`,
    `lib/features/transcription/data/services/pcm_wav_channel_stats.dart`,
    `lib/features/transcription/data/services/asr_stereo_downmix_probe.dart`,
    `tools/asr_audio_probe.py`, `tools/tests/test_asr_audio_probe.py`,
    `docs/asr_root_cause_investigation.md`,
    `scripts/windows_real_song_acceptance.ps1`, the
    `windows-real-audio-asr-benchmark` skill, 8 test files under
    `test/features/transcription/{stereo_downmix,vocal_separation}`,
    `test/features/transcription/transcript_sanity_test.dart`,
    `test/windows_acceptance/real_song_acceptance_test.dart`,
    `.github/workflows/asr-audio-regression-validation.yml`.
  - Changed: `asr_audio_normalization.dart` (downmix parameter, average
    byte-identical), `high_quality_transcription_service.dart`,
    `whisper_cpp_transcription_service.dart`,
    `qwen3_asr_native_transcription_service.dart`,
    `resumable_chunked_transcription_service.dart` (checkpoint fingerprint
    keeps old checkpoints valid),
    `whisper_spoken_language_detector.dart`,
    `local_project_vocal_separator.dart` (auditor + input measured before
    deletion), `local_project_transcription_workflow.dart`,
    `lib/app/app_services.dart` (shared probe/auditor wiring).
- Validation:
  - `python3 tools/asr_audio_probe.py self-test` => 12/12 synthetic checks
    passed (anti-phase, Haas, NaN/Inf, mono RMS, clipping).
  - `python3 tools/tests/test_asr_audio_probe.py` with local FFmpeg v9.0.2
    => 12 tests passed (incl. real production-arg decode integration).
  - No Flutter/Dart SDK in the sandbox; the temporary branch CI
    (`arena-asr-validation.yml`) ran `dart format`, `flutter analyze`
    (0 errors, 0 warnings), and this work-log check. Run 48347481312:
    `flutter test test/features/transcription test/windows_acceptance`
    all passed. Run 48350986953: the complete `flutter test` suite through
    `scripts/quality_gate.sh` passed (including docs/INDEX contract).
  - Level 3/4 real-song runs stay SKIPPED until a Windows machine with
    models executes `scripts/windows_real_song_acceptance.ps1`.
- Notes:
  - DI keeps legacy behaviour when the probe/auditor is not injected, so
    existing tests keep their meaning; the app assembly injects real ones.
  - Average downmix remains the default; overrides are
    `stereoDownmix: auto|average|left|right` and always reversible.
  - Reports and the PR use anonymous sample ids only; no real audio,
    lyrics, paths or model files are committed anywhere.
  - The Commit subject names the branch commit that introduced this entry
    (the work is unmerged at authoring time). After the squash merge, the
    delivering main commit is registered in the `Commit links` table of
    `docs/log/timestamp_corrections.md` per its #526 convention.
- Commit: Fix ASR recognition root causes with the regression harness
