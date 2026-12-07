# [2026-12-06 10:58] Reject future work-log times and resolve packages in the Flutter setup action

- Scope: Merged into main through PR #532 (squash 31e92f2). #526: the work-log check fails on future-dated entries and requires each Commit to resolve to main; 39 future-dated entries are corrected in `docs/log/timestamp_corrections.md` instead of being rewritten. #322: the setup-flutter action gained a `resolve-packages` input, replacing duplicated SDK and `pub get` steps in 15 workflows.
- Files:
  - Tooling and tests: `tool/work_log.dart`, `test/work_log_tool_test.dart`, `test/file_project_repository_test.dart`
  - Corrections and generated docs: `docs/log/timestamp_corrections.md`, `docs/work_log.md`, `docs/work_log_archive.md`, `docs/work_log_index.md`, `docs/decisions.md` (D-079)
  - CI: `.github/actions/setup-flutter/action.yml` and 15 `.github/workflows/*.yml` files (duplicated pub-get steps removed)
- Validation:
  - PR #532 head `9565d30`: 22 success, 1 skipped; `Flutter analyze and tests` run `47049553944` success.
  - Dart was not run locally. `dart tool/work_log.dart write` could not run in this sandbox; the generated docs were produced by a Python reproduction verified byte-for-byte against the committed docs before the change.
- Notes:
  - First CI run on `473150a5` failed on a work-log test assertion and on a timing wait in `file_project_repository_test.dart`; `9565d30` fixed both (a bounded background-save wait replaced `pumpEventQueue`).
  - The Commit subjects of about 213 historical entries are not on main; they are outside the active window and were not registered individually.
  - #526 and #322 remain open until the user confirms closure.
- Commit: `Reject future work-log times and non-main commits (#526); resolve Flutter packages in the setup action (#322) (#532)`
