# [2026-12-06 18:21] Apply pinned dart format to the remaining 52 files and drop the 8-file PR cap

- Scope: Final formatter batch for #230: 52 Dart files reformatted with the pinned formatter (+2545 / -1950 lines). In `AGENTS.md` the "more than 8 files" split criterion was removed at the maintainer's request; the ~300-line criterion was kept.
- Files:
  - Changed: 52 Dart files under `lib/` and `test/` (formatting only)
  - Docs: `AGENTS.md` (one clause removed)
- Validation:
  - Patch measured in CI on the full tree after `pub get`; sha256 `445fa1dfeec23154ba7e58845818dc4b7cb824a69cf0a3fc07f934dd0dd41874`; the 52 files match the list exactly.
  - PR #535 head `bd1ae1d`: 8 success, including `format-analyze-test-worklog` run `47619982048` and `flutter` run `47619982016`.
- Notes:
  - Earlier remaining-file counts (55 and 47) were wrong; the correct count after batches 1 and 2 was 52.
  - The AGENTS.md ~300-line split rule still applies and this change exceeds it; whether it should be relaxed for pure formatting is not decided.
  - A temporary probe workflow was used to measure the tree and was removed in the same PR.
- Commit: `Apply pinned dart format to the remaining 52 files (#230); drop the 8-file PR cap (#535)`
