# Preflight checklist (Windows Level-4 acceptance)

Run through this list before claiming any real-song recognition result.

## Machine

- [ ] Windows machine, plugged in; GPU drivers current (DirectML runs)
- [ ] At least 4 GB RAM free (`Get-CimInstance Win32_OperatingSystem`)
- [ ] GPU visible: `nvidia-smi` (or equivalent) shows VRAM and temperature
- [ ] No other recognition run active (the suite is serial by design)

## Toolchain

- [ ] Flutter SDK on PATH matching `.fvmrc`
- [ ] `flutter pub get` has been run once in the checkout
- [ ] FFmpeg on PATH (or `LYRIC_FORGE_FFMPEG` set)

## Models (downloaded once via the app; never fetched by the test)

- [ ] `LYRIC_FORGE_WHISPER_CLI` points at whisper-cli/whisper.exe
- [ ] `LYRIC_FORGE_WHISPER_MODEL` points at a ggml model file
- [ ] Optional for highest quality: `LYRIC_FORGE_QWEN_EXE`,
      `LYRIC_FORGE_QWEN_MODEL`, `LYRIC_FORGE_QWEN_ALIGNER_MODEL`
- [ ] Optional: a vocal-separator install as configured in the app

## Test material

- [ ] The COMPLETE original song file (full duration), stored locally
- [ ] NOT a clip, isolated-stem excerpt, silence-cut copy, or re-encode of
      a portion
- [ ] If no complete song is available: report "missing real test material"
      and stop - do not download, guess, or fabricate

## Privacy before sharing anything

- [ ] Reports share only: anonymous sample id, counts, timings, flags
- [ ] Never share: song path, file name, lyrics, raw ASR output, model
      files, credentials
