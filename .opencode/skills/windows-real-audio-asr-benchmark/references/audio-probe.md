# Audio-level diagnosis (Level-2 evidence before blaming models)

`tools/asr_audio_probe.py` (Python 3, stdlib-only, optional FFmpeg via
`FFMPEG=` or PATH) measures audio the way the production pipeline sees it.

## Commands

```bash
python3 tools/asr_audio_probe.py analyze <input.wav|->            # one file
python3 tools/asr_audio_probe.py compare <a.wav> <b.wav>          # A/B check
python3 tools/asr_audio_probe.py check-stems <mix.wav> <stems-dir>
python3 tools/asr_audio_probe.py self-test                        # fixtures
python3 tools/tests/test_asr_audio_probe.py                       # unittest
```

`check-stems` enforces the vocal-separation contract with reasons
(`format_mismatch`, `duration_mismatch`, `silent_stem`, `abnormal_gain`,
`copy_of_mix`) - exit 1 and per-file reasons when the stems would poison
ASR. `analyze`/`compare` also decode with the exact production FFmpeg
arguments when `--ffmpeg` is given.

## What it proves (and what it does not)

The tool is a verification mirror of the production measurement code; its
thresholds are labelled verification-only. It gives Level-2 evidence about
phase cancellation, silent/copy stems and gain anomalies. It is never
evidence that production recognition is correct - that claim needs
Level-3/Level-4 runs. Conversely, a failing probe report is Level-2
evidence that ASR input was poisoned before any model ran.
