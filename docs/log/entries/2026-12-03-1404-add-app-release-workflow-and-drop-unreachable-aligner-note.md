# [2026-12-03 14:04] Add the app release workflow and drop the unreachable ForcedAligner note

- Scope: Merged into main through PR #531 (squash 781691f). Adds `.github/workflows/app-release.yml` and removes the `forcedAlignmentIgnoredByReference` explanation, which never fired because the plan built by `build` is always non-null (#319 dead code).
- Files:
  - New: `.github/workflows/app-release.yml`
  - Changed: `lib/features/lyrics/domain/proofreading/proofread_review_assembler.dart`, `proofread_review_proposal.dart`, `run_proofread_use_case.dart`, `lib/features/lyrics/presentation/lyric_review_strings.dart`
  - Tests: `test/features/lyrics/domain/proofreading/proofread_evidence_selection_test.dart`, `test/features/lyrics/presentation/lyric_review_strings_test.dart`, `test/features/lyrics/presentation/widgets/proofread_review_evidence_accessibility_test.dart`
- Validation:
  - PR #531 head `aeb4cd7`: `format-analyze-test-worklog` success (run `47045420711`).
  - Release workflow: pre-merge dispatch run `47037074065` on the branch succeeded and published prerelease `v1.0.0-rc.1` (3 assets, target `66230bb`).
  - Dart was not run locally (no SDK in this sandbox).
- Notes:
  - The squash message lists earlier branch commits (review report, LRC offset, Media Hub hardening, Windows names, format probes). Their file changes are already on main through #529 and #530; the file diff against `e0ae3c0` contains only the 8 files above.
  - Tag `v1.0.0-rc.1` points to `66230bb`, which predates the publish fixes. It was not moved.
  - #319 remains open: the design question (automatic versus explicit adoption of the Whisper second opinion and reference-timing proposals) is undecided.
- Commit: `Add app release workflow and remove the unreachable ForcedAligner explanation (#319) (#531)`
