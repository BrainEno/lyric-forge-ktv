# [2026-12-03 12:09] Harden Media Hub and roll back failed project saves

- Scope: Merged into main through PR #530 (squash e0ae3c0): Media Hub hardening for #528 (lifecycle, no echo of exception text in error responses, per-host TLS pins) and the failed-save rollback for #527 (a failed save restores the last durable record). Issues #527 and #528 remain open.
- Files:
  - Changed: `lib/features/project/data/repositories/file_project_repository.dart`
  - Changed: `lib/features/transfer/data/services/http_media_hub_client_service.dart`, `http_media_hub_incoming_upload_handler.dart`, `http_media_hub_service.dart`
  - Tests: `test/features/transfer/http_media_hub_lifecycle_test.dart`, `http_media_hub_tls_pin_test.dart`, `http_media_hub_upload_test.dart`, `test/file_project_repository_test.dart`
  - Docs: `docs/full-code-review.md`, `docs/log/entries/2026-12-01-1200-correct-review-report-and-issues.md`, `docs/work_log.md`, `docs/work_log_archive.md`
- Validation:
  - GitHub checks on PR #530 head `c6179f4`: 3 success, including `format-analyze-test-worklog` (run `47028083559`) and `windows-debug` (run `47028083464`).
  - Dart was not run locally (no SDK in this sandbox). Test results above are CI results only.
- Notes:
  - The squash commit replaces four branch commits (`a85e366`, `e7e7f43`, `4e2c8e0`, `1420886`); those hashes are not on main.
  - Behaviour beyond the static checks and the CI tests is unverified on a device.
- Commit: `Fix Media Hub hardening (#528) and failed-save rollback (#527) (#530)`
