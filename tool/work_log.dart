// Tooling for the work-log harness.
//
// Usage:
//   dart run tool/work_log.dart write   Regenerate docs/work_log.md from the
//                                        entry files in docs/log/entries/.
//   dart run tool/work_log.dart check   Lint the harness and exit non-zero on
//                                        any violation.
//   dart run tool/work_log.dart print   Print the generated summary.
//   dart tool/work_log.dart new --timestamp 'YYYY-MM-DD HH:mm' --slug <ascii-slug> --title <title>
//                                        Create an entry with every required field.
//
// The harness keeps one immutable file per completed task under
// docs/log/entries/. This tool only reads those files and the navigation
// documents; it never rewrites an entry. A header time that was recorded in
// the future is corrected in docs/log/timestamp_corrections.md, which names
// the commit that introduced the entry as evidence.

import 'dart:io';

const int kDefaultActiveCount = 8;

const List<String> kEntryFields = <String>[
  'Scope',
  'Files',
  'Validation',
  'Notes',
  'Commit',
];

const List<String> kDecisionFields = <String>[
  '日期：',
  '背景：',
  '决定：',
  '影响：',
  '状态：',
];

const List<String> kHandoffSections = <String>[
  '## 目标',
  '## Git 现场',
  '## 已改文件',
  '## 检查结果',
  '## 下一步',
  '## 已知风险',
  '最后更新',
];

final RegExp _entryNamePattern = RegExp(
  r'^(\d{4}-\d{2}-\d{2})-(\d{4})-([a-z0-9]+(?:-[a-z0-9]+)*)\.md$',
);

final RegExp _entryHeaderPattern = RegExp(
  r'^# \[(\d{4}-\d{2}-\d{2}) (\d{2}:\d{2})\] (.+)$',
);

final RegExp _entryCommitPattern = RegExp(
  r'^- Commit: `(.+)`\s*$',
  multiLine: true,
);
final RegExp _legacyEntryCommitPattern = RegExp(
  r'^- Commit: (?!`)(.+?)\s*$',
  multiLine: true,
);

final RegExp _markdownLinkPattern = RegExp(r'\]\(([^)#]+?)\)');

final RegExp _indexSnapshotPattern = RegExp(
  r'Navigation snapshot through (\d{4}-\d{2}-\d{2})',
);

const String _autoArchiveStartMarker =
    '<!-- BEGIN AUTO-GENERATED WORK LOG REFERENCES -->';
const String _autoArchiveEndMarker =
    '<!-- END AUTO-GENERATED WORK LOG REFERENCES -->';
final RegExp _autoArchiveBlockPattern = RegExp(
  r'\n?<!-- BEGIN AUTO-GENERATED WORK LOG REFERENCES -->[\s\S]*?'
  r'<!-- END AUTO-GENERATED WORK LOG REFERENCES -->\s*',
);

final RegExp _correctionRowPattern = RegExp(
  r'^\|\s*([^|\s]+\.md)\s*\|\s*(\d{4}-\d{2}-\d{2} \d{2}:\d{2})\s*\|'
  r'\s*([0-9a-f]{7,40})\s*\|',
);

final RegExp _correctionCandidatePattern = RegExp(r'^\|\s*[^|\s]+\.md\s*\|');

final RegExp _commitLinkRowPattern = RegExp(
  r'^\|\s*([^|\s]+\.md)\s*\|\s*([0-9a-f]{7,40})\s*\|',
);

/// Section headings that select how a correction table row is read.
const String kTimestampSection = 'Timestamps';
const String kCommitLinksSection = 'Commit links';

final RegExp _stampPattern = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2})$',
);

/// Corrections for entries whose recorded data cannot change: the header and
/// file name are immutable, so the effective time and the Commit link are
/// supplied here, each backed by a git commit.
const String kCorrectionsPath = 'docs/log/timestamp_corrections.md';

/// Parsed contents of [kCorrectionsPath].
class CorrectionTable {
  CorrectionTable({
    required this.timestamps,
    required this.commitLinks,
    required this.malformed,
  });

  /// Effective time per entry file name.
  final Map<String, TimestampCorrection> timestamps;

  /// Main-branch commit hash per entry file name.
  final Map<String, String> commitLinks;

  /// Rows that could not be read; reported as errors, never ignored.
  final List<String> malformed;
}

/// One row of `docs/log/timestamp_corrections.md`.
class TimestampCorrection {
  TimestampCorrection({
    required this.fileName,
    required this.timestamp,
    required this.commit,
  });

  final String fileName;
  final String timestamp;
  final String commit;
}

/// A single task entry parsed from `docs/log/entries/`.
class LogEntry {
  LogEntry({
    required this.fileName,
    required this.path,
    this.timestamp,
    this.title,
    this.commit,
    this.commitIsExplicit = false,
    this.missingFields = const <String>[],
    this.correction,
  });

  final String fileName;
  final String path;

  /// The time written in the entry header (immutable).
  final String? timestamp;
  final String? title;
  final String? commit;

  /// True when the entry explicitly marks the value as a literal Git subject.
  /// Legacy plain-text values are displayed but aren't checked against history,
  /// because older entries often used task titles rather than commit subjects.
  final bool commitIsExplicit;
  final List<String> missingFields;

  /// A correction from `timestamp_corrections.md`, if one exists.
  final TimestampCorrection? correction;

  bool get hasValidHeader => timestamp != null && title != null;

  /// The time used for ordering, the summary, and the duplicate check.
  String? get effectiveTimestamp => correction?.timestamp ?? timestamp;

  /// `2026-10-19-2130` style prefix used by the entry file name.
  String? get fileStamp {
    final value = timestamp;
    if (value == null) {
      return null;
    }
    final parts = value.split(' ');
    if (parts.length != 2) {
      return null;
    }
    return '${parts[0]}-${parts[1].replaceAll(':', '')}';
  }
}

/// A single lint finding.
class LogProblem {
  LogProblem(this.rule, this.message, {this.isWarning = false});

  final String rule;
  final String message;
  final bool isWarning;

  @override
  String toString() => '[$rule] $message';
}

/// Reads and validates the work-log documents of a repository.
class WorkLogHarness {
  WorkLogHarness(this.root);

  final Directory root;

  static final String _sep = Platform.pathSeparator;

  Directory get docsDir => Directory(
    '${root.path}$_sep'
    'docs',
  );

  Directory get entriesDir => Directory(
    '${root.path}$_sep'
    'docs$_sep'
    'log$_sep'
    'entries',
  );

  File get summaryFile => File(
    '${root.path}$_sep'
    'docs$_sep'
    'work_log.md',
  );

  File get archiveFile => File(
    '${root.path}$_sep'
    'docs$_sep'
    'work_log_archive.md',
  );

  File get indexFile => File(
    '${root.path}$_sep'
    'docs$_sep'
    'work_log_index.md',
  );

  File get decisionsFile => File(
    '${root.path}$_sep'
    'docs$_sep'
    'decisions.md',
  );

  File get handoffFile => File(
    '${root.path}$_sep'
    'docs$_sep'
    'handoff.md',
  );

  File get correctionsFile =>
      File('${root.path}$_sep${kCorrectionsPath.replaceAll('/', _sep)}');

  /// Reads the correction table. Malformed rows are returned, not ignored.
  CorrectionTable readCorrections() {
    final timestamps = <String, TimestampCorrection>{};
    final commitLinks = <String, String>{};
    final malformed = <String>[];
    if (!correctionsFile.existsSync()) {
      return CorrectionTable(
        timestamps: timestamps,
        commitLinks: commitLinks,
        malformed: malformed,
      );
    }
    var section = '';
    for (final line in readText(correctionsFile).split('\n')) {
      if (line.startsWith('## ')) {
        section = line.substring(3).trim();
        continue;
      }
      if (!_correctionCandidatePattern.hasMatch(line)) {
        continue;
      }
      if (section == kTimestampSection) {
        final match = _correctionRowPattern.firstMatch(line);
        if (match == null) {
          malformed.add(line.trim());
          continue;
        }
        timestamps[match.group(1)!] = TimestampCorrection(
          fileName: match.group(1)!,
          timestamp: match.group(2)!,
          commit: match.group(3)!,
        );
      } else if (section == kCommitLinksSection) {
        final match = _commitLinkRowPattern.firstMatch(line);
        if (match == null) {
          malformed.add(line.trim());
          continue;
        }
        commitLinks[match.group(1)!] = match.group(2)!;
      } else {
        malformed.add(line.trim());
      }
    }
    return CorrectionTable(
      timestamps: timestamps,
      commitLinks: commitLinks,
      malformed: malformed,
    );
  }

  /// Reads every entry file, ordered by file name.
  List<LogEntry> readEntries() {
    final entries = <LogEntry>[];
    if (!entriesDir.existsSync()) {
      return entries;
    }
    final files =
        entriesDir
            .listSync()
            .whereType<File>()
            .where((file) => file.path.toLowerCase().endsWith('.md'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    final corrections = readCorrections().timestamps;
    for (final file in files) {
      final parsed = _parseEntry(file);
      entries.add(
        LogEntry(
          fileName: parsed.fileName,
          path: parsed.path,
          timestamp: parsed.timestamp,
          title: parsed.title,
          commit: parsed.commit,
          commitIsExplicit: parsed.commitIsExplicit,
          missingFields: parsed.missingFields,
          correction: corrections[parsed.fileName],
        ),
      );
    }
    return entries;
  }

  LogEntry _parseEntry(File file) {
    final text = readText(file);
    final header = _entryHeaderPattern.firstMatch(text.split('\n').first);
    final explicitCommit = _entryCommitPattern.firstMatch(text);
    final legacyCommit = _legacyEntryCommitPattern.firstMatch(text);
    final commit = explicitCommit?.group(1) ?? legacyCommit?.group(1)?.trim();
    final missing = <String>[
      for (final field in kEntryFields)
        if (!RegExp('^- $field:', multiLine: true).hasMatch(text)) field,
    ];
    return LogEntry(
      fileName: file.uri.pathSegments.last,
      path: file.path,
      timestamp: header?.group(1) == null
          ? null
          : '${header!.group(1)} ${header.group(2)}',
      title: header?.group(3),
      commit: commit,
      commitIsExplicit: explicitCommit != null,
      missingFields: missing,
    );
  }

  /// Entries sorted newest first.
  List<LogEntry> sortedEntries(List<LogEntry> entries) {
    final valid = entries.where((entry) => entry.hasValidHeader).toList()
      // The file name is a deterministic tie-breaker: entries introduced in
      // the same commit can share an effective time.
      ..sort((a, b) {
        final byTime = b.effectiveTimestamp!.compareTo(a.effectiveTimestamp!);
        return byTime != 0 ? byTime : b.fileName.compareTo(a.fileName);
      });
    return valid;
  }

  /// The text of the generated active summary.
  String buildSummary(
    List<LogEntry> entries, {
    int activeCount = kDefaultActiveCount,
  }) {
    final ordered = sortedEntries(entries);
    final active = ordered.take(activeCount).toList();
    final archived = ordered.skip(activeCount).toList();
    final buffer = StringBuffer()
      ..writeln('# Work Log (Active)')
      ..writeln()
      ..writeln(
        '<!-- Generated by `dart run tool/work_log.dart write`. Do not edit by hand. -->',
      )
      ..writeln();
    for (final entry in active) {
      final commit = entry.commit == null ? '' : ' `${entry.commit}`';
      buffer.writeln(
        '- [${entry.effectiveTimestamp}] ${entry.title}$commit '
        '([entry](log/entries/${entry.fileName}))',
      );
    }
    buffer
      ..writeln()
      ..writeln(
        '<!-- ${ordered.length} entries total: ${active.length} active, '
        '${archived.length} archived. -->',
      )
      ..writeln()
      ..writeln('- Full entries: `docs/log/entries/`')
      ..writeln(
        '- Older entries: [archive](work_log_archive.md) | '
        'stable decisions: [decisions](decisions.md)',
      );
    return buffer.toString();
  }

  /// Regenerates the active summary and its derived navigation metadata.
  ///
  /// Only the index snapshot date is changed; the index's curated content is
  /// left intact. Archive links are managed in a marked block so existing
  /// stage-grouped history is preserved.
  void writeGeneratedFiles({int activeCount = kDefaultActiveCount}) {
    final entries = readEntries();
    final ordered = sortedEntries(entries);
    summaryFile.writeAsStringSync(
      buildSummary(entries, activeCount: activeCount),
    );
    _syncIndexSnapshot(ordered);
    _syncArchiveReferences(ordered, activeCount: activeCount);
  }

  void _syncIndexSnapshot(List<LogEntry> ordered) {
    if (!indexFile.existsSync() || ordered.isEmpty) return;
    final text = readText(indexFile);
    final newestDate = ordered.first.effectiveTimestamp!.split(' ').first;
    final updated = text.replaceFirstMapped(
      _indexSnapshotPattern,
      (_) => 'Navigation snapshot through $newestDate',
    );
    if (updated != text) indexFile.writeAsStringSync(updated);
  }

  void _syncArchiveReferences(
    List<LogEntry> ordered, {
    required int activeCount,
  }) {
    final original = archiveFile.existsSync()
        ? readText(archiveFile)
        : '# Work Log Archive\n\n'
              '> Navigation only. Full entries live under '
              '`docs/log/entries/`.\n';
    final stableContent = original
        .replaceAll(_autoArchiveBlockPattern, '')
        .trimRight();
    final missing = ordered
        .skip(activeCount)
        .where((entry) => !stableContent.contains(entry.fileName))
        .toList();
    final buffer = StringBuffer(stableContent);
    if (missing.isNotEmpty) {
      if (buffer.length > 0) {
        buffer.writeln();
        buffer.writeln();
      }
      buffer
        ..writeln(_autoArchiveStartMarker)
        ..writeln('## Additional archived entries (auto-generated)');
      for (final entry in missing) {
        buffer.writeln(
          '- [${entry.effectiveTimestamp}] ${entry.title} '
          '([entry](log/entries/${entry.fileName}))',
        );
      }
      buffer.writeln(_autoArchiveEndMarker);
    }
    final updated = '${buffer.toString().trimRight()}\n';
    if (updated != original) archiveFile.writeAsStringSync(updated);
  }

  /// Runs every harness rule and returns the findings.
  List<LogProblem> lint({
    int activeCount = kDefaultActiveCount,
    bool lookupCommits = true,
    DateTime? now,
  }) {
    final problems = <LogProblem>[];
    if (!entriesDir.existsSync()) {
      problems.add(
        LogProblem(
          'entry-name',
          'Entry directory not found: ${entriesDir.path}',
        ),
      );
      return problems;
    }

    final entries = readEntries();
    final ordered = sortedEntries(entries);
    final active = ordered.take(activeCount).toList();
    final seen = <String, LogEntry>{};
    final nowTaipei = _taipeiClock(now ?? DateTime.now());

    final corrections = readCorrections();
    for (final row in corrections.malformed) {
      problems.add(
        LogProblem(
          'correction-invalid',
          'Malformed row in ${_relative(correctionsFile.path)}: $row',
        ),
      );
    }
    final entryNames = entries.map((entry) => entry.fileName).toSet();
    final targets = <String, String>{
      for (final correction in corrections.timestamps.values)
        correction.fileName: correction.commit,
    };
    for (final fileName in corrections.timestamps.keys) {
      if (!entryNames.contains(fileName)) {
        problems.add(
          LogProblem(
            'correction-orphan',
            'Correction targets a missing entry: $fileName',
          ),
        );
      }
    }
    for (final link in corrections.commitLinks.entries) {
      if (!entryNames.contains(link.key)) {
        problems.add(
          LogProblem(
            'correction-orphan',
            'Commit link targets a missing entry: ${link.key}',
          ),
        );
      }
    }
    if (lookupCommits) {
      for (final evidence in targets.entries) {
        if (!_commitExists(evidence.value)) {
          problems.add(
            LogProblem(
              'correction-commit',
              'Correction evidence commit not found in git history: '
                  '${evidence.value} (${evidence.key})',
            ),
          );
        }
      }
      for (final link in corrections.commitLinks.entries) {
        if (!_commitExists(link.value)) {
          problems.add(
            LogProblem(
              'correction-commit',
              'Commit link not found in git history: ${link.value} (${link.key})',
            ),
          );
        }
      }
    }

    for (final entry in entries) {
      if (!_entryNamePattern.hasMatch(entry.fileName)) {
        problems.add(
          LogProblem(
            'entry-name',
            'Invalid entry file name: ${entry.fileName}',
          ),
        );
      }
      if (!entry.hasValidHeader) {
        problems.add(
          LogProblem(
            'entry-timestamp',
            "Entry has no valid '# [yyyy-mm-dd hh:mm] Title' header: ${entry.fileName}",
          ),
        );
        continue;
      }
      final stamp = entry.fileStamp!;
      if (!entry.fileName.startsWith('$stamp-')) {
        problems.add(
          LogProblem(
            'entry-timestamp',
            'File name and header disagree on the timestamp: ${entry.fileName}',
          ),
        );
      }
      final timestamp = entry.effectiveTimestamp!;
      if (_parseStamp(timestamp).isAfter(nowTaipei)) {
        problems.add(
          LogProblem(
            'future-timestamp',
            'Entry is dated after now ($timestamp > '
                '${_formatStamp(nowTaipei)}): ${entry.fileName}. Add a correction '
                'backed by its introducing commit to $kCorrectionsPath.',
          ),
        );
      }
      final previous = seen[timestamp];
      if (previous != null) {
        // Entries introduced by one commit may share an evidence time.
        final sharedEvidence =
            entry.correction != null &&
            previous.correction != null &&
            entry.correction!.commit == previous.correction!.commit;
        if (!sharedEvidence) {
          problems.add(
            LogProblem(
              'entry-duplicate',
              'Duplicate entry timestamp $timestamp: '
                  '${entry.fileName} and ${previous.fileName}',
            ),
          );
        }
      } else {
        seen[timestamp] = entry;
      }
      if (entry.missingFields.isNotEmpty) {
        problems.add(
          LogProblem(
            'entry-fields',
            'Entry is missing ${entry.missingFields.join(', ')}: ${entry.fileName}',
          ),
        );
      }
    }

    final generated = buildSummary(entries, activeCount: activeCount);
    final summaryText = readText(summaryFile);
    if (summaryText != generated) {
      problems.add(
        LogProblem(
          'summary-stale',
          'Generated work-log files are out of sync. Do not edit docs/work_log.md by hand; run `dart tool/work_log.dart write`, review the generated diff, and commit the result.',
        ),
      );
    }

    final archiveText = readText(archiveFile);
    for (final entry in entries) {
      if (!summaryText.contains(entry.fileName) &&
          !archiveText.contains(entry.fileName)) {
        problems.add(
          LogProblem(
            'entry-unreferenced',
            'Entry file is not referenced from work_log.md or '
                'work_log_archive.md: ${entry.fileName}',
          ),
        );
      }
    }

    for (final doc in <File>[
      summaryFile,
      archiveFile,
      indexFile,
      decisionsFile,
    ]) {
      if (!doc.existsSync()) {
        continue;
      }
      final text = readText(doc);
      for (final match in _markdownLinkPattern.allMatches(text)) {
        final target = match.group(1)!;
        if (target.startsWith('http://') ||
            target.startsWith('https://') ||
            target.startsWith('mailto:')) {
          continue;
        }
        final resolved = File('${doc.parent.path}$_sep$target');
        if (!resolved.existsSync()) {
          problems.add(
            LogProblem(
              'broken-link',
              'Broken link in ${_relative(doc.path)}: $target',
            ),
          );
        }
      }
    }

    final indexText = readText(indexFile);
    final snapshot = _indexSnapshotPattern.firstMatch(indexText)?.group(1);
    if (snapshot == null) {
      problems.add(
        LogProblem(
          'index-snapshot',
          'Index is missing the "Navigation snapshot through <date>" line',
        ),
      );
    } else if (active.isNotEmpty) {
      final newest = active.first.effectiveTimestamp!.split(' ').first;
      if (snapshot != newest) {
        problems.add(
          LogProblem(
            'index-snapshot',
            'Index snapshot says $snapshot but the newest active entry is $newest',
          ),
        );
      }
    }

    final decisionsText = readText(decisionsFile);
    for (final block in decisionsText.split(RegExp('^## ', multiLine: true))) {
      if (!block.startsWith(RegExp(r'D-\d+'))) {
        continue;
      }
      final title = block.split('\n').first.trim();
      for (final field in kDecisionFields) {
        if (!block.contains('- $field')) {
          problems.add(
            LogProblem(
              'decisions-fields',
              "Decision $title is missing '- $field'",
            ),
          );
        }
      }
    }

    final handoffText = readText(handoffFile);
    for (final section in kHandoffSections) {
      if (!handoffText.contains(section)) {
        problems.add(
          LogProblem(
            'handoff-sections',
            "Handoff is missing section '$section'",
          ),
        );
      }
    }

    if (lookupCommits) {
      // Active entries must name a commit that is on main. A subject that
      // exists only on a feature branch means the entry describes unmerged
      // or unrecorded work.
      final mainRef = _mainRef();
      if (mainRef == null) {
        problems.add(
          LogProblem(
            'commit-main-missing',
            'Cannot resolve origin/main or main. Fetch full history '
                '(fetch-depth: 0) before checking entry commits.',
          ),
        );
      } else {
        final subjects = _gitSubjects(mainRef).toSet();
        final activeNames = active.map((entry) => entry.fileName).toSet();
        for (final entry in entries) {
          final commit = entry.commit;
          if (commit == null ||
              !entry.commitIsExplicit ||
              !activeNames.contains(entry.fileName)) {
            continue;
          }
          // A commit link names the main commit that delivered the work when
          // the Commit subject does not match a main subject (for example, a
          // task title or a pre-squash commit). The link must be on main.
          final link = corrections.commitLinks[entry.fileName];
          final resolved = link != null
              ? _gitSucceeds(['merge-base', '--is-ancestor', link, mainRef])
              : subjects.contains(commit);
          if (!resolved) {
            problems.add(
              LogProblem(
                'commit-subject',
                link != null
                    ? 'Linked commit $link is not on $mainRef '
                          '(${entry.fileName})'
                    : 'Entry commit subject is not on $mainRef: $commit '
                          '(${entry.fileName})',
              ),
            );
          }
        }
      }
    }

    return problems;
  }

  /// Creates a canonical entry skeleton so required fields aren't forgotten.
  /// Call this only for a completed task, then fill in concrete evidence.
  File createEntry({
    required String timestamp,
    required String slug,
    required String title,
  }) {
    final match = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2})$',
    ).firstMatch(timestamp);
    if (match == null) {
      throw ArgumentError.value(
        timestamp,
        'timestamp',
        'Expected YYYY-MM-DD HH:mm.',
      );
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final date = DateTime(year, month, day, hour, minute);
    if (date.year != year ||
        date.month != month ||
        date.day != day ||
        date.hour != hour ||
        date.minute != minute) {
      throw ArgumentError.value(timestamp, 'timestamp', 'Invalid date/time.');
    }
    if (!RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$').hasMatch(slug)) {
      throw ArgumentError.value(
        slug,
        'slug',
        'Use lowercase ASCII words separated by single hyphens.',
      );
    }
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty ||
        cleanTitle.contains('\n') ||
        cleanTitle.contains('\r')) {
      throw ArgumentError.value(
        title,
        'title',
        'Must be a non-empty single line.',
      );
    }

    if (readEntries().any((entry) => entry.effectiveTimestamp == timestamp)) {
      throw ArgumentError.value(
        timestamp,
        'timestamp',
        'An entry already exists at this timestamp; choose a unique time.',
      );
    }
    final fileName =
        '${match.group(1)}-${match.group(2)}-${match.group(3)}-'
        '${match.group(4)}${match.group(5)}-$slug.md';
    final file = File('${entriesDir.path}$_sep$fileName');
    if (file.existsSync()) {
      throw FileSystemException('Entry already exists.', file.path);
    }
    entriesDir.createSync(recursive: true);
    file.writeAsStringSync(
      '# [$timestamp] $cleanTitle\n'
      '\n'
      '- Scope: TODO — describe the task purpose.\n'
      '- Files: TODO — list changed files.\n'
      '- Validation:\n'
      '  - dart format ... => TODO\n'
      '  - flutter analyze ... => TODO\n'
      '  - flutter test ... => TODO\n'
      '- Notes: TODO — record risks and unverified behavior.\n'
      '- Commit: `TODO: replace with the actual English imperative subject`\n',
    );
    return file;
  }

  /// The main-branch ref to check commit subjects against, or null when the
  /// repository has no usable history (for example, a shallow clone).
  String? _mainRef() {
    for (final candidate in const <String>['origin/main', 'main']) {
      if (_gitSucceeds([
        'rev-parse',
        '--verify',
        '-q',
        '$candidate^{commit}',
      ])) {
        return candidate;
      }
    }
    return null;
  }

  bool _commitExists(String commit) =>
      _gitSucceeds(['cat-file', '-e', '$commit^{commit}']);

  bool _gitSucceeds(List<String> arguments) {
    try {
      final result = Process.runSync('git', <String>[
        '-C',
        root.path,
        ...arguments,
      ]);
      return result.exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  /// Every commit subject reachable from [ref].
  List<String> _gitSubjects(String ref) {
    try {
      final result = Process.runSync('git', <String>[
        '-C',
        root.path,
        'log',
        ref,
        '--pretty=format:%s',
      ]);
      if (result.exitCode != 0) {
        return const <String>[];
      }
      return (result.stdout as String)
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();
    } on ProcessException {
      return const <String>[];
    }
  }

  /// Converts an instant to the naive Asia/Taipei wall clock used by headers.
  static DateTime _taipeiClock(DateTime instant) {
    final taipei = instant.toUtc().add(const Duration(hours: 8));
    return DateTime(
      taipei.year,
      taipei.month,
      taipei.day,
      taipei.hour,
      taipei.minute,
    );
  }

  static DateTime _parseStamp(String stamp) {
    final match = _stampPattern.firstMatch(stamp)!;
    return DateTime(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      int.parse(match.group(4)!),
      int.parse(match.group(5)!),
    );
  }

  static String _formatStamp(DateTime value) {
    String two(int number) => number.toString().padLeft(2, '0');
    return '${value.year}-${two(value.month)}-${two(value.day)} '
        '${two(value.hour)}:${two(value.minute)}';
  }

  String _relative(String path) {
    final prefix = '${root.path}$_sep';
    final normalized = path.replaceAll('/', _sep);
    if (normalized.startsWith(prefix)) {
      return normalized.substring(prefix.length).replaceAll(_sep, '/');
    }
    return normalized;
  }

  /// Reads a file as UTF-8 and normalizes line endings to `\n`.
  static String readText(File file) {
    if (!file.existsSync()) {
      return '';
    }
    return file.readAsStringSync().replaceAll('\r\n', '\n');
  }
}

int _run(List<String> args) {
  final root = Directory.current;
  final harness = WorkLogHarness(root);

  if (args.isEmpty) {
    stdout.writeln('Usage: dart tool/work_log.dart <write|check|print|new>');
    return 2;
  }

  switch (args.first) {
    case 'write':
      final entries = harness.sortedEntries(harness.readEntries());
      harness.writeGeneratedFiles();
      stdout.writeln(
        'Wrote work-log navigation (summary, index snapshot, and archive refs; '
        '${entries.take(kDefaultActiveCount).length} active of ${entries.length} entries).',
      );
      return 0;
    case 'print':
      stdout.write(harness.buildSummary(harness.readEntries()));
      return 0;
    case 'new':
      final options = <String, String>{};
      for (var index = 1; index < args.length; index += 2) {
        if (index + 1 >= args.length ||
            !const {'--timestamp', '--slug', '--title'}.contains(args[index]) ||
            options.containsKey(args[index])) {
          stderr.writeln(
            'Usage: dart tool/work_log.dart new --timestamp "YYYY-MM-DD HH:mm" --slug <ascii-slug> --title <title>',
          );
          return 2;
        }
        options[args[index]] = args[index + 1];
      }
      final missingOptions = const [
        '--timestamp',
        '--slug',
        '--title',
      ].where((option) => !options.containsKey(option)).toList();
      if (missingOptions.isNotEmpty) {
        stderr.writeln(
          'Missing required options: ${missingOptions.join(', ')}',
        );
        return 2;
      }
      try {
        final file = harness.createEntry(
          timestamp: options['--timestamp']!,
          slug: options['--slug']!,
          title: options['--title']!,
        );
        stdout.writeln('Created entry template: ${file.path}');
        stdout.writeln(
          'Fill all TODOs, then run dart tool/work_log.dart write and dart tool/work_log.dart check.',
        );
        return 0;
      } on ArgumentError catch (error) {
        stderr.writeln('Invalid work-log entry options: $error');
        return 2;
      } on FileSystemException catch (error) {
        stderr.writeln(error.message);
        return 2;
      }
    case 'check':
      final problems = harness.lint();
      final errors = problems.where((problem) => !problem.isWarning).toList();
      final warnings = problems.where((problem) => problem.isWarning).toList();
      if (errors.isNotEmpty) {
        stdout.writeln(
          'Work log lint failed (${errors.length} error(s), ${warnings.length} warning(s)):',
        );
        for (final problem in errors) {
          stdout.writeln('  $problem');
        }
      }
      if (warnings.isNotEmpty) {
        stdout.writeln('Warnings (${warnings.length}):');
        for (final problem in warnings) {
          stdout.writeln('  $problem');
        }
      }
      if (errors.isNotEmpty) {
        return 1;
      }
      stdout.writeln(
        'Work log lint passed (0 errors, ${warnings.length} warning(s)).',
      );
      return 0;
    default:
      stdout.writeln('Unknown command: ${args.first}');
      stdout.writeln('Usage: dart tool/work_log.dart <write|check|print|new>');
      return 2;
  }
}

void main(List<String> args) {
  exitCode = _run(args);
}
