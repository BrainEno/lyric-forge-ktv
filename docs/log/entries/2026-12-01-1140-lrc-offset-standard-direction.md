# [2026-12-01 11:40] Apply the standard LRC offset direction on import

- Scope: Fixes Issue #525. An LRC file with `[offset:N]` was imported with the opposite sign: a positive N delayed every line by N ms, while the common LRC convention shows the lines N ms earlier. Files with an offset tag therefore played about 2×N ms late compared with standard players. The importer now stores `globalOffset = -N`, and pasted reference lyrics with an offset tag follow the same rule. Decision D-078 records the direction.
- Files:
  - Changed: `lib/features/lyrics/data/services/local_lyric_file_import_service.dart` (negates the LRC offset before it becomes `globalOffset`).
  - Tests: `test/local_lyric_file_import_service_test.dart` (the offset assertion now expects -250 ms; new cases check the effective start times for positive and negative offsets), `test/features/lyrics/domain/services/reference_lyric_text_parser_test.dart` (the combined offset case now expects +400 ms; a new case covers clamping at zero for an advancing offset).
  - Docs: `docs/decisions.md` (D-078), `docs/lyric-export-format.md` (import direction), `docs/work_log.md`, `docs/work_log_archive.md`.
- Validation:
  - The Dart SDK is not available in this sandbox, so `dart format`, `flutter analyze` and `flutter test` were not run locally. Validation relies on the pull request's Flutter Quality Gate.
  - Static check: the reference parser computes `globalOffset + user offset`, so it needs no separate change; `_shift` clamps negative results to zero as before.
- Notes:
  - Projects that were imported from LRC files with an offset tag before this change keep their stored `globalOffset`. They are not corrected automatically; re-importing the file applies the new direction.
  - Export is unchanged: it still bakes the effective offset into each timestamp and does not write `[offset]` (D-001).
  - Not verified on a device or against a standard player.
- Commit: `Apply the standard LRC offset direction on import`
