# ASR audio QC (verification tool)

Standard-library Python tool that measures ASR input audio and checks
separator stem contracts. It is a **measurement aid**, not the production
audio path: the Dart pipeline in `lib/features/transcription/` remains the
implementation under test.

```bash
python3 -m unittest discover -s tool/asr_audio_qc -p 'test_*.py' -v   # 18 tests, synthetic fixtures only
python3 tool/asr_audio_qc/audio_qc.py path/to/file.wav                 # JSON report
```

Supported input: RIFF WAV, integer PCM 8/16/24/32-bit, IEEE float 32/64-bit,
WAVE_FORMAT_EXTENSIBLE. Full-length songs must be measured on Windows using
the Skill in `.opencode/skills/windows-real-audio-asr-benchmark/`.

Thresholds and their rationale are documented next to each constant in
`audio_qc.py`: `SILENCE_RMS`, `CLIP_LEVEL`, `CANCELLATION_RATIO`.
