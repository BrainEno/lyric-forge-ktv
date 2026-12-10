# 工作日志修正记录

本文件由 `tool/work_log.dart` 读取（#526）。条目文件的标题时间、文件名和 `Commit` 字段都不可修改（见 AGENTS.md）；
需要更正时在这里登记，检查器据此计算有效值。

- `## Timestamps`：标题时间晚于 Asia/Taipei 当前时间的条目（`future-timestamp`）。有效时间取其证据提交的 committer 时间（换算为 Asia/Taipei）。证据提交是引入该条目文件的最早提交（`git log --diff-filter=A`），该提交不晚于条目的实际记录时间，因此它是可核实的上界，而不是精确的完成时间。同一提交引入的条目可以共享有效时间。
- `## Commit links`：`Commit` 字段的主题不是 `origin/main` 上的提交主题（例如任务标题，或 squash 前的分支提交）时，登记实际交付该工作的 main 提交。链接的提交必须是 `origin/main` 的祖先。

## Timestamps

| Entry | Effective time (Asia/Taipei) | Evidence commit | Note |
|---|---|---|---|
| 2026-12-02-0930-move-the-recognition-settings-flows-out.md | 2026-11-20 01:03 | 4201251c | 标题时间 2026-12-02 09:30 晚于引入提交 |
| 2026-12-02-1100-give-editor-rows-one-spoken-label.md | 2026-11-20 01:03 | 4201251c | 标题时间 2026-12-02 11:00 晚于引入提交 |
| 2026-12-03-0930-read-tappable-cards-as-one-button.md | 2026-11-20 11:21 | 51a16c1b | 标题时间 2026-12-03 09:30 晚于引入提交 |
| 2026-12-04-0930-share-one-catalog-card-and-cover.md | 2026-11-20 12:40 | 1e72d016 | 标题时间 2026-12-04 09:30 晚于引入提交 |
| 2026-12-05-0930-split-the-asr-setup-dialog.md | 2026-11-20 13:34 | 2cd2dd5d | 标题时间 2026-12-05 09:30 晚于引入提交 |
| 2026-12-06-0930-split-the-lyric-list.md | 2026-11-20 15:27 | 2be2b4ce | 标题时间 2026-12-06 09:30 晚于引入提交 |
| 2026-12-07-0930-listening-first-phone-app.md | 2026-11-20 17:33 | 85d0d6cf | 标题时间 2026-12-07 09:30 晚于引入提交 |
| 2026-12-08-0930-switchable-light-and-dark-themes.md | 2026-11-20 20:30 | 22a9ea80 | 标题时间 2026-12-08 09:30 晚于引入提交 |
| 2026-12-09-0930-automatic-vocal-separation.md | 2026-11-21 01:31 | 2c300a57 | 标题时间 2026-12-09 09:30 晚于引入提交 |
| 2026-12-10-0930-vocal-check-on-the-separated-stem.md | 2026-11-21 02:34 | 4d4e3c4f | 标题时间 2026-12-10 09:30 晚于引入提交 |
| 2026-12-11-0930-vocal-check-one-click-follow-ups.md | 2026-11-21 12:43 | e763e624 | 标题时间 2026-12-11 09:30 晚于引入提交 |
| 2026-12-12-0930-recognise-all-unsung-gaps.md | 2026-11-21 13:08 | 8a855cef | 标题时间 2026-12-12 09:30 晚于引入提交 |
| 2026-12-13-0930-fill-missed-lines-during-recognition.md | 2026-11-21 14:09 | 5583c106 | 标题时间 2026-12-13 09:30 晚于引入提交 |
| 2026-12-14-0930-merge-nested-asr-runtime-copies.md | 2026-11-21 15:52 | 26d06044 | 标题时间 2026-12-14 09:30 晚于引入提交 |
| 2026-12-15-0930-clear-recognition-progress-and-one-model-folder.md | 2026-11-21 17:43 | 915fa833 | 标题时间 2026-12-15 09:30 晚于引入提交 |
| 2026-12-16-0930-one-chinese-typeface-per-label.md | 2026-11-21 19:04 | 58302346 | 标题时间 2026-12-16 09:30 晚于引入提交 |
| 2026-12-16-1030-resume-downloads-and-recover-runtime-install.md | 2026-11-21 19:04 | 58302346 | 标题时间 2026-12-16 10:30 晚于引入提交 |
| 2026-12-17-0930-one-click-proofread-with-online-lyrics.md | 2026-11-21 22:59 | 02838d79 | 标题时间 2026-12-17 09:30 晚于引入提交 |
| 2026-12-18-0930-simplify-the-proofreading-menu.md | 2026-11-22 00:25 | 136ed6cd | 标题时间 2026-12-18 09:30 晚于引入提交 |
| 2026-12-19-0930-untimed-reference-lyrics.md | 2026-11-22 01:58 | dd27bac6 | 标题时间 2026-12-19 09:30 晚于引入提交 |
| 2026-12-20-0930-song-tag-queries-and-tap-sync-prompt.md | 2026-11-22 09:58 | ffe3348f | 标题时间 2026-12-20 09:30 晚于引入提交 |
| 2026-12-21-0930-mobile-audio-and-video-import.md | 2026-11-22 14:33 | 1caa4d5b | 标题时间 2026-12-21 09:30 晚于引入提交 |
| 2026-12-22-0930-mobile-simplification-and-violet-vinyl.md | 2026-11-22 17:44 | 12134892 | 标题时间 2026-12-22 09:30 晚于引入提交 |
| 2026-12-23-0930-paused-bars-library-toolbar-song-info-sync.md | 2026-11-22 17:44 | 12134892 | 标题时间 2026-12-23 09:30 晚于引入提交 |
| 2026-12-24-0930-auto-separated-ktv-accompaniment.md | 2026-11-22 21:09 | 33a12854 | 标题时间 2026-12-24 09:30 晚于引入提交 |
| 2026-12-25-0930-sung-language-probe.md | 2026-11-23 01:15 | 45f0d8e0 | 标题时间 2026-12-25 09:30 晚于引入提交 |
| 2026-12-26-1000-per-song-sung-language.md | 2026-11-23 10:17 | b2ac4bca | 标题时间 2026-12-26 10:00 晚于引入提交 |
| 2026-12-27-1000-delete-and-dedupe-projects.md | 2026-11-23 11:33 | ba392de9 | 标题时间 2026-12-27 10:00 晚于引入提交 |
| 2026-12-28-1000-undoable-deletions.md | 2026-11-23 15:56 | e8bc8879 | 标题时间 2026-12-28 10:00 晚于引入提交 |
| 2026-12-29-1000-global-search-and-shortcuts.md | 2026-11-23 17:26 | ef2df4aa | 标题时间 2026-12-29 10:00 晚于引入提交 |
| 2026-12-30-1000-batch-line-editing.md | 2026-11-23 20:25 | 60973135 | 标题时间 2026-12-30 10:00 晚于引入提交 |
| 2026-12-31-1000-jump-to-line-and-follow-pause.md | 2026-11-23 21:34 | 85507315 | 标题时间 2026-12-31 10:00 晚于引入提交 |
| 2027-01-01-1000-single-suggested-review-filter.md | 2026-11-23 23:35 | 87bb65ef | 标题时间 2027-01-01 10:00 晚于引入提交 |
| 2027-01-02-1000-unify-suggested-review-wording.md | 2026-11-24 01:42 | 6d339737 | 标题时间 2027-01-02 10:00 晚于引入提交 |
| 2027-01-03-1000-dashboard-getting-started-checklist.md | 2026-11-24 14:09 | eccbaca1 | 标题时间 2027-01-03 10:00 晚于引入提交 |
| 2027-01-04-1000-phone-getting-started-checklist.md | 2026-11-24 16:17 | 57871298 | 标题时间 2027-01-04 10:00 晚于引入提交 |
| 2027-01-05-1000-split-listen-home-screen.md | 2026-11-24 22:24 | 7c6ebfc8 | 标题时间 2027-01-05 10:00 晚于引入提交 |
| 2027-01-06-1000-move-editor-save-and-audition-out-of-the-screen.md | 2026-11-24 22:24 | 7c6ebfc8 | 标题时间 2027-01-06 10:00 晚于引入提交 |
| 2027-01-07-1000-split-project-detail-and-budget-screens.md | 2026-11-24 22:24 | 7c6ebfc8 | 标题时间 2027-01-07 10:00 晚于引入提交 |

## Commit links

| Entry | Main commit | Note |
|---|---|---|
| 2026-11-29-0930-let-the-library-take-back-paired-lyrics.md | 55b70b33 | 引入提交 UI/UX audit round 12 (#484)，已在 main |
| 2026-11-29-1100-tidy-reorder-callbacks-and-pending-colours.md | 55b70b33 | 引入提交 UI/UX audit round 12 (#484)，已在 main |
| 2026-11-30-0930-show-automatic-pairings-in-settings.md | c4c73dd1 | 引入提交 UI/UX audit round 13 (#485)，已在 main |
| 2026-11-30-1100-tidy-the-desktop-transfer-hub.md | c4c73dd1 | 引入提交 UI/UX audit round 13 (#485)，已在 main |
| 2026-12-09-2350-asr-recognition-quality-root-cause-fixes.md | 327fd7e1 | squash 合并为 main 提交 Fix ASR recognition root causes with the regression harness (#549) |
| 2026-12-01-0930-drop-the-version-suffix-from-smart-proofreading.md | 84a50ae6 | 引入提交 UI/UX audit round 14 (#486)，已在 main |
| 2026-12-01-1100-group-review-and-playback-inputs.md | 84a50ae6 | 引入提交 UI/UX audit round 14 (#486)，已在 main |
| 2026-12-01-1140-lrc-offset-standard-direction.md | da98c3d | #525 squash 合入 main（与分支提交 d95b7633 内容一致，仅有格式修正） |
| 2026-12-01-1200-correct-review-report-and-issues.md | 781691f8 | PR #531 squash 合入 main，其中包含分支提交 1c88338 的内容 |
