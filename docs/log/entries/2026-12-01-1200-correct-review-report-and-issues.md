# [2026-12-01 12:00] Correct the review report and verified Issue claims

- Scope: Re-verified the claims in the code-review report and in Issues #525, #526 and #528 against source and GitHub, and corrected the ones that were wrong or unverified. No business code changed.
- Files:
  - Changed: `docs/full-code-review.md` (Media Hub token claim, #222 wording, offset baseline and PR #529 status, PR #524 CI association, PR #523 failing run, corrections 10–13).
  - Issues (GitHub, not files): #526 body (commit-subject matching now stated as exact 0/8 and 0/39 over all 1,623 `main` subjects; the earlier 19/39 came from a loose prefix match), #525 comment (fix status, PR #529), #528 comment (static check of `_safeIncomingName`).
  - Docs: `docs/log/entries/2026-12-01-1200-correct-review-report-and-issues.md`, `docs/work_log.md`, `docs/work_log_archive.md`.
- Validation:
  - `gh api` checks: PR #524 head `60aafe112` and `pull_request` run `46134598746` (Flutter Quality Gate, success); PR #523 run `45981798635` failed at "Format check for changed Dart files"; the other run on SHA `8570a7fc3` is `KTV history and recovery validation` (success); commit `87bb65e` is PR #516, titled with D-068, merged 2026-11-23.
  - Token: `lib/features/transfer/domain/models/media_hub_connection.dart:70` reads `token` from the query string; `media_hub_rebinding_audio_player_service.dart:156-160` removes it from the upstream URL.
  - Work-log summary: the active-entry block was reproduced with the generator's rule (newest first, skip 8 active, keep entries not already in the stable text). Result: 356 of 356 entries matched, zero mismatches, before and after this entry.
  - Dart was not run in this sandbox. `dart tool/work_log.dart write` could not be executed here; the generated files were updated and checked by reproduction instead, and the `check` step in CI verifies the summary.
- Notes:
  - The report's earlier "the token is no longer accepted" statement was wrong. The #222 closure was listed as verified, but the pairing link still reads `token`; its intent is still to be confirmed by a maintainer.
  - `_safeIncomingName` does not handle Windows reserved names or trailing dots (hypothesis for #528, not yet tested).
  - `tool/work_log.dart` has no check that rejects future-dated entries (#526).
- Commit: `Correct review report and verified Issue claims`
