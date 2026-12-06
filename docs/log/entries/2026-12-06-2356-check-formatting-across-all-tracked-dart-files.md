# [2026-12-06 23:56] Check formatting across all tracked Dart files

- Scope: Changed the CI format gate from changed files to every tracked Dart file (`git ls-files`), so formatter debt cannot persist unnoticed. An empty file list now fails. Closes the format part of #322 and the gate part of #230; both issues were closed after this merge.
- Files:
  - CI: `.github/workflows/flutter-quality.yml` (format step)
  - Docs: `docs/development-environment.md` (local command now covers all tracked Dart files)
- Validation:
  - PR #536 head `09a3215`: `Flutter Quality Gate` run `47649238534` success, with the step `Format check for all tracked Dart files` successful; `flutter` run `47649238507` success.
  - The gate passed on the full tree, which shows that all 1140 tracked Dart files are formatted after #533-#535.
- Notes:
  - `AGENTS.md` still says "dart format for changed Dart files" (not changed here).
  - The earlier issue #322 comment named the wrong source for the app-release workflow; a correction comment was posted on #322.
  - Dart was not run locally.
- Commit: `Check formatting across all tracked Dart files (#230, #322) (#536)`
