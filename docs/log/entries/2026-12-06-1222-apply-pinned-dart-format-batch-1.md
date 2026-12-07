# [2026-12-06 12:22] Apply pinned dart format to five files (batch 1 of #230)

- Scope: First batch of the #230 formatter debt: five Dart files reformatted with the pinned formatter (Flutter 3.47.7) after `pub get --enforce-lockfile`, measured on the full tracked tree (60 of 1140 files need formatting). Formatting only; no semantic change.
- Files:
  - Changed: `lib/features/player/data/services/file_ktv_microphone_preference_store.dart`, `ktv_project_storage.dart`, `lib/features/player/presentation/widgets/playback_action_feedback.dart`, `lib/features/transcription/domain/services/transcription_profile_resolver.dart`
  - Tests: `test/features/lyrics/presentation/widgets/smart_review_audition_button_test.dart`
- Validation:
  - Measured in CI: 60 of 1140 tracked Dart files need formatting; full-patch sha256 `1ee02388755c86224befaa1750633c0c58f0a887b2e09e97550f83d1ab4383fe`.
  - PR-replica probe on `bc863a3`: `Formatted 5 files (0 changed)`.
  - PR #533 head `5322704`: `Flutter Quality Gate` run `47603369940` success. Two cancelled duplicate runs on the same head were superseded by these.
- Notes:
  - The first attempt covered eight files; three of them (`file_log_sink.dart`, `app_navigation_shell.dart`, `getting_started_card.dart`) failed the PR-environment check and were reverted in `bc863a3`.
  - Earlier counts (71 from a non-faithful proxy, 302 without `pub get`) were invalid and were not used.
  - #230 remained open until batch 2 onward; it was closed after #536.
- Commit: `Apply pinned dart format to five files (batch 1 of #230) (#533)`
