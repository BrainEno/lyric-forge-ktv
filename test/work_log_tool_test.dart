import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tool/work_log.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('lyricforge-work-log-');
  });

  tearDown(() {
    if (root.existsSync()) {
      root.deleteSync(recursive: true);
    }
  });

  void writeFile(String relativePath, String content) {
    final file = File('${root.path}${Platform.pathSeparator}$relativePath');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  String entryBody({
    required String timestamp,
    required String title,
    bool withNotes = true,
    String commit = 'Fixture commit',
  }) {
    return '# [$timestamp] $title\n'
        '\n'
        '- Scope: fixture scope\n'
        '- Files: fixture file\n'
        '- Validation:\n'
        '  - `fixture` => ok\n'
        '${withNotes ? '- Notes: fixture note\n' : ''}'
        '- Commit: `$commit`\n';
  }

  /// Creates a complete, valid harness with [entryCount] entries.
  void createValidHarness({int entryCount = 10}) {
    final stamps = <String>[];
    for (var i = 0; i < entryCount; i++) {
      final hour = 9 + (i ~/ 6);
      final minute = i % 6;
      final stamp =
          '2026-01-01 ${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
      stamps.add(stamp);
      final compact =
          '${stamp.split(' ').first}-${stamp.split(' ').last.replaceAll(':', '')}';
      writeFile(
        'docs/log/entries/$compact-fixture-entry-$i.md',
        entryBody(timestamp: stamp, title: 'Fixture entry $i'),
      );
    }

    final harness = WorkLogHarness(root);
    final entries = harness.readEntries();
    writeFile('docs/work_log.md', harness.buildSummary(entries));

    final archive = StringBuffer('# Work Log Archive\n\n');
    for (final entry in harness.sortedEntries(entries).skip(8)) {
      archive.writeln(
        '- [${entry.timestamp}] ${entry.title} '
        '([entry](log/entries/${entry.fileName}))',
      );
    }
    writeFile('docs/work_log_archive.md', archive.toString());
    writeFile(
      'docs/work_log_index.md',
      '> Navigation snapshot through 2026-01-01\n',
    );
    writeFile(
      'docs/decisions.md',
      '# Decisions\n\n'
          '## D-001 Fixture\n'
          '- 日期：2026-01-01\n'
          '- 背景：background\n'
          '- 决定：decision\n'
          '- 影响：impact\n'
          '- 状态：生效\n',
    );
    writeFile(
      'docs/handoff.md',
      '# Handoff\n\n'
          '## 目标\n'
          '## Git 现场\n'
          '## 已改文件\n'
          '## 检查结果\n'
          '## 下一步\n'
          '## 已知风险\n'
          '最后更新：2026-01-01 09:00\n',
    );
  }

  List<String> rulesOf(List<LogProblem> problems) =>
      problems.map((problem) => problem.rule).toSet().toList();

  test('accepts a complete harness', () {
    createValidHarness();
    final problems = WorkLogHarness(root).lint(lookupCommits: false);
    expect(problems, isEmpty);
  });

  // Fixed instant for lint calls: every fixture entry (2026-01-01) is past.
  final DateTime fixedNow = DateTime.utc(2026, 1, 2);

  /// Writes the correction table with the given rows (each ends in '\n').
  void writeCorrections({String timestamps = '', String links = ''}) {
    writeFile(
      'docs/log/timestamp_corrections.md',
      '# Corrections\n\n'
          '## Timestamps\n\n'
          '| Entry | Effective time | Evidence commit | Note |\n'
          '|---|---|---|---|\n'
          '$timestamps\n'
          '## Commit links\n\n'
          '| Entry | Main commit | Note |\n'
          '|---|---|---|\n'
          '$links',
    );
  }

  /// Creates a git repository: [mainSubjects] are committed on `main`, and
  /// [featureSubjects] on a `feature` branch that is not merged into main.
  /// Returns the commit hash for every subject.
  Map<String, String> createGitHistory({
    required List<String> mainSubjects,
    List<String> featureSubjects = const <String>[],
  }) {
    void runGit(List<String> arguments) {
      final result = Process.runSync('git', <String>[
        '-C',
        root.path,
        ...arguments,
      ]);
      expect(
        result.exitCode,
        0,
        reason: 'git ${arguments.join(' ')} failed: ${result.stderr}',
      );
    }

    String head() {
      final result = Process.runSync('git', <String>[
        '-C',
        root.path,
        'rev-parse',
        'HEAD',
      ]);
      return (result.stdout as String).trim();
    }

    final hashes = <String, String>{};
    runGit(['init', '-b', 'main']);
    runGit(['config', 'user.name', 'Work Log Test']);
    runGit(['config', 'user.email', 'work-log-test@example.invalid']);
    for (final subject in mainSubjects) {
      runGit(['commit', '--allow-empty', '-m', subject]);
      hashes[subject] = head();
    }
    if (featureSubjects.isNotEmpty) {
      runGit(['checkout', '-b', 'feature']);
      for (final subject in featureSubjects) {
        runGit(['commit', '--allow-empty', '-m', subject]);
        hashes[subject] = head();
      }
      runGit(['checkout', 'main']);
    }
    return hashes;
  }

  /// Points the newest fixture entry's Commit field at [subject].
  void setNewestCommit(String subject) {
    final harness = WorkLogHarness(root);
    final newest = harness.sortedEntries(harness.readEntries()).first;
    writeFile(
      'docs/log/entries/${newest.fileName}',
      entryBody(
        timestamp: newest.timestamp!,
        title: newest.title!,
        commit: subject,
      ),
    );
    writeFile('docs/work_log.md', harness.buildSummary(harness.readEntries()));
  }

  test('active entry commits resolve to main', () {
    createValidHarness();
    setNewestCommit('Newest fixture commit');
    createGitHistory(
      mainSubjects: ['Base commit', 'Fixture commit', 'Newest fixture commit'],
      featureSubjects: ['Unmerged commit'],
    );

    final problems = WorkLogHarness(root).lint(now: fixedNow);
    expect(problems, isEmpty);
  });

  test('active entry commit that exists only on a feature branch fails', () {
    createValidHarness();
    setNewestCommit('Unmerged commit');
    createGitHistory(
      mainSubjects: ['Base commit', 'Fixture commit'],
      featureSubjects: ['Unmerged commit'],
    );

    final problems = WorkLogHarness(root).lint(now: fixedNow);
    final commitProblems = problems
        .where((problem) => problem.rule == 'commit-subject')
        .toList();
    expect(commitProblems, hasLength(1));
    expect(commitProblems.single.isWarning, isFalse);
    expect(commitProblems.single.message, contains('Unmerged commit'));
  });

  test('a commit link resolves an entry through a main commit', () {
    createValidHarness();
    setNewestCommit('Task title that is not a subject');
    final hashes = createGitHistory(
      mainSubjects: ['Base commit', 'Fixture commit', 'Newest fixture commit'],
      featureSubjects: ['Unmerged commit'],
    );
    final newestFile = WorkLogHarness(
      root,
    ).sortedEntries(WorkLogHarness(root).readEntries()).first.fileName;

    writeCorrections(
      links: '| $newestFile | ${hashes['Newest fixture commit']} | fixture |\n',
    );
    expect(
      WorkLogHarness(root).lint(now: fixedNow),
      isEmpty,
      reason: 'a link to a main commit should satisfy the entry',
    );

    writeCorrections(
      links: '| $newestFile | ${hashes['Unmerged commit']} | fixture |\n',
    );
    expect(
      rulesOf(WorkLogHarness(root).lint(now: fixedNow)),
      contains('commit-subject'),
      reason: 'a link to an unmerged commit must fail',
    );
  });

  test('detects an entry dated after now, in Asia/Taipei time', () {
    createValidHarness();
    // 2026-01-01 01:00 UTC is 09:00 in Taipei: the 09:00 entry is not
    // future, but every later entry is.
    final problems = WorkLogHarness(
      root,
    ).lint(lookupCommits: false, now: DateTime.utc(2026, 1, 1, 1));
    final future = problems
        .where((problem) => problem.rule == 'future-timestamp')
        .toList();
    expect(future, hasLength(9));
    expect(
      future.any((problem) => problem.message.contains('fixture-entry-0.md')),
      isFalse,
    );
  });

  test('a correction supplies the effective time of a future entry', () {
    createValidHarness();
    writeCorrections(
      timestamps:
          '| 2026-01-01-1003-fixture-entry-9.md | 2025-12-30 15:00 | abcdef1 | fixture |\n',
    );
    final harness = WorkLogHarness(root);
    final entry = harness.readEntries().singleWhere(
      (item) => item.fileName == '2026-01-01-1003-fixture-entry-9.md',
    );
    expect(entry.timestamp, '2026-01-01 10:03', reason: 'header is immutable');
    expect(entry.effectiveTimestamp, '2025-12-30 15:00');

    // At 09:00 Taipei, nine fixture entries are future; the correction must
    // remove exactly the corrected entry from that set.
    final problems = harness.lint(
      lookupCommits: false,
      now: DateTime.utc(2026, 1, 1, 1),
    );
    final future = problems
        .where((problem) => problem.rule == 'future-timestamp')
        .toList();
    expect(future, hasLength(8));
    expect(
      future.any((problem) => problem.message.contains('fixture-entry-9')),
      isFalse,
    );
    // The corrected entry is now the oldest, so it leaves the active summary
    // and is ordered last.
    final ordered = harness.sortedEntries(harness.readEntries());
    expect(ordered.last.fileName, '2026-01-01-1003-fixture-entry-9.md');
    expect(
      harness.buildSummary(harness.readEntries()),
      isNot(contains('[2026-01-01 10:03]')),
    );
  });

  test('detects malformed and orphan correction rows', () {
    createValidHarness();
    writeCorrections(
      timestamps:
          '| 2026-01-01-1003-fixture-entry-9.md | not-a-time | abcdef1 | bad |\n'
          '| missing-entry.md | 2025-12-30 15:00 | abcdef1 | orphan |\n',
    );
    final problems = WorkLogHarness(
      root,
    ).lint(lookupCommits: false, now: fixedNow);
    expect(
      rulesOf(problems),
      containsAll(['correction-invalid', 'correction-orphan']),
    );
  });

  test('entries sharing one evidence commit may share an effective time', () {
    createValidHarness();
    const shared =
        '| 2026-01-01-1002-fixture-entry-8.md | 2025-12-30 15:00 | abcdef1 | a |\n'
        '| 2026-01-01-1003-fixture-entry-9.md | 2025-12-30 15:00 | abcdef1 | b |\n';
    writeCorrections(timestamps: shared);
    expect(
      rulesOf(WorkLogHarness(root).lint(lookupCommits: false, now: fixedNow)),
      isNot(contains('entry-duplicate')),
    );

    writeCorrections(
      timestamps:
          '| 2026-01-01-1002-fixture-entry-8.md | 2025-12-30 15:00 | abcdef1 | a |\n'
          '| 2026-01-01-1003-fixture-entry-9.md | 2025-12-30 15:00 | fedcba2 | b |\n',
    );
    expect(
      rulesOf(WorkLogHarness(root).lint(lookupCommits: false, now: fixedNow)),
      contains('entry-duplicate'),
    );
  });

  test('a correction evidence commit must exist in git history', () {
    createValidHarness();
    createGitHistory(
      mainSubjects: ['Base commit', 'Fixture commit', 'Newest fixture commit'],
    );
    writeCorrections(
      timestamps:
          '| 2026-01-01-1003-fixture-entry-9.md | 2025-12-30 15:00 | deadbee | fixture |\n',
    );
    expect(
      rulesOf(WorkLogHarness(root).lint(now: fixedNow)),
      contains('correction-commit'),
    );
  });

  test('summary lists newest entries first and counts the archive', () {
    createValidHarness();
    final harness = WorkLogHarness(root);
    final summary = harness.buildSummary(harness.readEntries());
    expect(
      summary,
      contains('<!-- 10 entries total: 8 active, 2 archived. -->'),
    );
    expect(
      summary.indexOf('[2026-01-01 10:03]'),
      lessThan(summary.indexOf('[2026-01-01 09:02]')),
    );
    expect(summary, isNot(contains('[2026-01-01 09:00]')));
  });

  test('summary preserves legacy plain-text commit fields', () {
    createValidHarness();
    writeFile(
      'docs/log/entries/2026-01-02-0800-legacy-entry.md',
      entryBody(
        timestamp: '2026-01-02 08:00',
        title: 'Legacy entry',
        commit: 'Legacy subject',
      ).replaceAll('- Commit: `Legacy subject`', '- Commit: Legacy subject'),
    );

    final harness = WorkLogHarness(root);
    final entry = harness.readEntries().singleWhere(
      (item) => item.fileName == '2026-01-02-0800-legacy-entry.md',
    );
    expect(entry.commit, 'Legacy subject');
    expect(entry.commitIsExplicit, isFalse);
    expect(
      harness.buildSummary(harness.readEntries()),
      contains('Legacy entry `Legacy subject`'),
    );
  });

  test('detects a stale summary', () {
    createValidHarness();
    writeFile('docs/work_log.md', '# Work Log (Active)\n\nstale\n');
    final problems = WorkLogHarness(root).lint(lookupCommits: false);
    expect(rulesOf(problems), contains('summary-stale'));
  });

  test('entry template includes every required field', () {
    final harness = WorkLogHarness(root);
    final file = harness.createEntry(
      timestamp: '2026-10-26 14:30',
      slug: 'harden-work-log',
      title: 'Harden work-log lint workflow',
    );

    expect(file.uri.pathSegments.last, '2026-10-26-1430-harden-work-log.md');
    final entry = harness.readEntries().single;
    expect(entry.hasValidHeader, isTrue);
    expect(entry.missingFields, isEmpty);
    expect(file.readAsStringSync(), contains('- Notes: TODO'));
    expect(file.readAsStringSync(), contains('- Commit:'));
    expect(
      () => harness.createEntry(
        timestamp: '2026-10-26 14:30',
        slug: 'another-entry',
        title: 'Duplicate timestamp',
      ),
      throwsArgumentError,
    );
  });

  test(
    'entry template rejects invalid timestamp, slug, and multiline title',
    () {
      final harness = WorkLogHarness(root);
      expect(
        () => harness.createEntry(
          timestamp: '2026-02-30 14:30',
          slug: 'valid-slug',
          title: 'Title',
        ),
        throwsArgumentError,
      );
      expect(
        () => harness.createEntry(
          timestamp: '2026-10-26 14:30',
          slug: '../unsafe',
          title: 'Title',
        ),
        throwsArgumentError,
      );
      expect(
        () => harness.createEntry(
          timestamp: '2026-10-26 14:30',
          slug: 'valid-slug',
          title: 'Two\nlines',
        ),
        throwsArgumentError,
      );
    },
  );

  test('detects an entry without the required fields', () {
    createValidHarness();
    writeFile(
      'docs/log/entries/2026-01-01-1010-fixture-entry-10.md',
      entryBody(
        timestamp: '2026-01-01 10:10',
        title: 'Fixture entry 10',
        withNotes: false,
      ),
    );
    final problems = WorkLogHarness(root).lint(lookupCommits: false);
    expect(rulesOf(problems), contains('entry-fields'));
  });

  test('detects an invalid entry file name', () {
    createValidHarness();
    writeFile(
      'docs/log/entries/2026-01-01-1011-Bad Name!.md',
      entryBody(timestamp: '2026-01-01 10:11', title: 'Bad name'),
    );
    final problems = WorkLogHarness(root).lint(lookupCommits: false);
    expect(rulesOf(problems), contains('entry-name'));
  });

  test('detects duplicate entry timestamps', () {
    createValidHarness();
    writeFile(
      'docs/log/entries/2026-01-01-0900-duplicate-entry.md',
      entryBody(timestamp: '2026-01-01 09:00', title: 'Duplicate'),
    );
    final problems = WorkLogHarness(root).lint(lookupCommits: false);
    expect(rulesOf(problems), contains('entry-duplicate'));
  });

  test('detects an entry that no document references', () {
    createValidHarness();
    writeFile(
      'docs/log/entries/2026-01-02-0800-orphan-entry.md',
      entryBody(timestamp: '2026-01-02 08:00', title: 'Orphan'),
    );
    final problems = WorkLogHarness(root).lint(lookupCommits: false);
    expect(rulesOf(problems), contains('entry-unreferenced'));
  });

  test('detects a broken markdown link', () {
    createValidHarness();
    writeFile(
      'docs/work_log_index.md',
      '> Navigation snapshot through 2026-01-01\n'
          '\n'
          '- [missing](log/entries/does-not-exist.md)\n',
    );
    final problems = WorkLogHarness(root).lint(lookupCommits: false);
    expect(rulesOf(problems), contains('broken-link'));
  });

  test('detects an index snapshot that does not match the newest entry', () {
    createValidHarness();
    writeFile(
      'docs/work_log_index.md',
      '> Navigation snapshot through 2025-05-05\n',
    );
    final problems = WorkLogHarness(root).lint(lookupCommits: false);
    expect(rulesOf(problems), contains('index-snapshot'));
  });

  test('write syncs summary, index snapshot, and aged-out archive references', () {
    createValidHarness();
    writeFile(
      'docs/log/entries/2026-01-02-0800-new-entry.md',
      entryBody(timestamp: '2026-01-02 08:00', title: 'New entry'),
    );

    final harness = WorkLogHarness(root);
    harness.writeGeneratedFiles();
    harness.writeGeneratedFiles();

    final summary = File(
      '${root.path}${Platform.pathSeparator}docs${Platform.pathSeparator}work_log.md',
    ).readAsStringSync();
    final index = File(
      '${root.path}${Platform.pathSeparator}docs${Platform.pathSeparator}work_log_index.md',
    ).readAsStringSync();
    final archive = File(
      '${root.path}${Platform.pathSeparator}docs${Platform.pathSeparator}work_log_archive.md',
    ).readAsStringSync();

    expect(summary, contains('[2026-01-02 08:00] New entry'));
    expect(summary, isNot(contains('[2026-01-01 09:02]')));
    expect(index, contains('Navigation snapshot through 2026-01-02'));
    expect(archive, contains('2026-01-01-0902-fixture-entry-2.md'));
    expect(
      RegExp(
        'BEGIN AUTO-GENERATED WORK LOG REFERENCES',
      ).allMatches(archive).length,
      1,
    );
    expect(
      harness.lint(lookupCommits: false).where((problem) => !problem.isWarning),
      isEmpty,
    );
  });

  test('detects a decision without all fields', () {
    createValidHarness();
    writeFile(
      'docs/decisions.md',
      '# Decisions\n\n'
          '## D-001 Fixture\n'
          '- 日期：2026-01-01\n'
          '- 背景：background\n',
    );
    final problems = WorkLogHarness(root).lint(lookupCommits: false);
    expect(rulesOf(problems), contains('decisions-fields'));
  });

  test('detects a handoff that lost a section', () {
    createValidHarness();
    writeFile('docs/handoff.md', '# Handoff\n\n## 目标\n');
    final problems = WorkLogHarness(root).lint(lookupCommits: false);
    expect(rulesOf(problems), contains('handoff-sections'));
  });
}
