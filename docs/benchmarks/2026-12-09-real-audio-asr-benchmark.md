# Real-audio ASR benchmark (privacy-redacted)

- Date: 2026-12-09
- Baseline: `main` at `dcc9ff58` (GitHub latest at test start)
- Input: 5 local MP3 files; 1 same-folder LRC sidecar
- Models: local Whisper large-v3; local Qwen3-ASR 1.7B + Qwen ForcedAligner 0.6B
- Runtime: Whisper CPU build; Qwen CUDA/BF16 on RTX 5080
- No model downloads were performed.

## Privacy boundary

This report intentionally omits all song titles, artist names, source filenames, lyrics, local paths, audio hashes, and raw transcripts. Audio and raw intermediate artifacts stayed on the local machine. Only this aggregate report is intended for GitHub.

## Whisper large-v3: all five inputs

All 5/5 runs completed with exit code 0. Completion means the CLI finished, not that the transcript is correct.

| Sample | Detected language | Segments | Approx. words | Observation |
|---|---:|---:|---:|---|
| sample-01 | English | 33 | 211 | Main phrases detected; several substitutions, omissions and repeated/extra lines |
| sample-02 | English | 25 | 161 | Best Whisper result in this set; mostly coherent, with a few word-level errors and extra tail text |
| sample-03 | Norwegian (nn) | 13 | 52 | Repeated the same unrelated subtitle-like phrase; no usable lyric transcript |
| sample-04 | English | 46 | 145 | Main sections partly recognized; several important word substitutions and non-lyric insertions |
| sample-05 | English | 42 | 172 | Partial lyric coverage; multiple substitutions in the refrain and closing section |

The sample-03 language detection is a clear failure: the available lyric context is mixed-language, but Whisper selected Norwegian and repeated unrelated text.

## Qwen3-ASR 1.7B: four-input spot check

| Sample | Detected language | Output words | Timestamp spans | Zero/invalid spans | Longest span | Observation |
|---|---:|---:|---:|---:|---:|---|
| sample-01 | English | 141 | 128 | 27 | 6.40 s | CLI returned non-zero after emitting text; transcript contains substantial substitutions/hallucinations and timestamp coverage ends at 89.68 s |
| sample-03 | English | 16 | 0 | — | — | Returned only a short English phrase; missed the majority of the mixed-language track |
| sample-04 | English | 108 | 105 | 32 | 22.48 s | Some lines are recognizable, but important words are substituted; many zero-length or implausibly long spans |
| sample-05 | English | 152 | 147 | 51 | 72.56 s | Several lyric substitutions; timestamp output contains many zero-length spans and a span exceeding one minute |

Qwen's successful process exit on samples 03–05 did not imply usable lyric coverage or timing. On samples 04 and 05, roughly 30–35% of returned word spans were invalid/zero-length by the simple duration check.

## Reference-based diagnostic (sample-04 only)

Only one local LRC sidecar was available. It has not been manually checked against the exact recording, so these are **diagnostic comparisons, not ground-truth accuracy scores**.

Using the project's `tool/asr_transcript_eval.dart`:

| Engine | Word error rate (WER) | Interpretation |
|---|---:|---|
| Whisper large-v3 | 54.3% | Large mismatch against the unverified local LRC |
| Qwen3-ASR 1.7B | 44.9% | Lower WER in this one comparison, but still a large mismatch |

The project evaluator correctly flags the reference as not reviewed. Do not convert these one-sample figures into a product-wide accuracy claim.

Using `tool/forced_alignment_eval.dart` against the same unverified LRC:

| Engine | Text recall | Text precision | Median boundary error | Boundaries within 150 ms |
|---|---:|---:|---:|---:|
| Whisper large-v3 | 55.5% | 48.3% | 1.08 s | 15.4% |
| Qwen3-ASR 1.7B | 19.7% | 33.7% | 191.71 s | 0% |

The very large Qwen boundary error is a serious warning, but the LRC timing itself has not been human-verified against this exact audio cut. Treat the result as a mismatch requiring investigation, not as a final model ranking.

## Conclusions

1. The current run does **not** support a defensible overall lyric-accuracy percentage: four recordings have no manually reviewed, recording-matched reference.
2. Whisper is the more dependable baseline for this small set, especially on sample-02, but sample-03 demonstrates severe language-detection/hallucination failure.
3. Qwen's text output is inconsistent, and its word timestamps are not safe to apply automatically: zero-length spans and implausibly long spans occur in multiple samples.
4. A zero exit code or non-empty transcript is not an acceptance criterion. KTV output must be checked for lyric coverage, word substitutions, hallucinated text, and timestamp boundaries independently.

## Recommended next benchmark gate

- Build a small, manually checked reference set for every tested recording and exact cut; store only anonymous sample IDs in public artifacts.
- Test vocal isolation / source separation as a separate A/B condition, not mixed into the baseline score.
- Record language selection explicitly and compare auto-detection with user-selected language for mixed-language tracks.
- Reject zero-length, out-of-audio, overlapping, or implausibly long word spans before they can enter the lyric editor.
- Keep all ASR candidates review-only until text and timing pass independent thresholds.
- Re-run the transcript and forced-alignment evaluators with reviewed references before claiming a product accuracy percentage.
