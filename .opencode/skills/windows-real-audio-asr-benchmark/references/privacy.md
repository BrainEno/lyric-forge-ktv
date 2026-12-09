# Privacy rules for the benchmark

Never leave the machine, and never commit:

- audio files, including excerpts and FFmpeg intermediates;
- file names, song titles, artist names, album names;
- lyrics, reference lyrics, or any recognised text;
- raw ASR JSON (`whisper_result.json`, `qwen3_asr_result.json`, chunk files);
- absolute paths such as `D:\music\...` or user profile folders;
- model file paths, tokens, cookies or any credentials.

Allowed in shared output: sample IDs (`SAMPLE-A`), durations rounded to the
second, sample rates, channel counts, peak/RMS/clipping/silence/ratios,
aggregated counts (line counts, missing-line counts), timing in milliseconds,
and the commit SHA.

The stage script writes its diagnostic log under `%LOCALAPPDATA%` by default,
outside the repository. The anonymised summary holds no paths or names.
Before sharing any report, check it for these patterns (for example
`D:\`, `C:\Users\`, the original file name).
