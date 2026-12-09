# Windows acceptance: status of each layer

| Layer | Automated here? | Entry point | Status in cloud sandbox |
|---|---|---|---|
| L1 pure unit (Dart) | Yes, `flutter test` | existing `test/**` | NOT RUN (no Flutter SDK) |
| L1 pure unit (audio QC) | Yes | `python -m unittest discover -s tool/asr_audio_qc` | PASS (18 tests, synthetic) |
| L2 audio stage measurement | Yes | `scripts/Invoke-RealSongAudioQc.ps1` | NOT RUN (no Windows, no FFmpeg, no full song) |
| L2 separator contract (native) | Partly | `native/vocal_separator` build + app test | NOT RUN (no CMake, no ONNX runtime) |
| L3 Whisper / Qwen single-engine | Not yet | no app-level harness exists in this revision | NOT RUN |
| L3 language detection, chunk, fusion | Partly (pure Dart logic) | existing `test/` files | NOT RUN (no SDK) |
| L4 full-song acceptance | Not yet | none | NOT RUN |
| L4 Windows UI | Not implemented | computer-use is unavailable in this environment | NOT RUN |

## What is missing for a complete L3/L4 run

A repeatable app-level harness needs one thing that the repository does not
yet provide: a way to run `TranscriptionService` on a file path from a Windows
command line and write the structured result (lines, timestamps, metadata,
degradation reasons) to JSON, outside the UI. `tool/asr_preprocessing_ab_eval.dart`
and `tool/asr_transcript_eval.dart` cover parts of this, but they are not wired
to the separator, to the language probe, or to the fusion stage. Adding such a
harness is the next step; until then ASR rows must stay NOT RUN.

## Serial execution order (when the harness exists)

1. Audio stages (script above).
2. Separator on the full song, then stem contract checks.
3. Whisper alone, language auto, on the mix.
4. Qwen alone, on the mix, if configured.
5. Whisper on the vocal stem, then Qwen on the vocal stem.
6. Fusion over the stored raw results (no re-decoding).

Each step must finish, release its process and VRAM, and write its log before the next step starts.
