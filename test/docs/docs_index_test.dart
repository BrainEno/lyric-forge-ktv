import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Keeps docs/INDEX.md honest: every link resolves, every document on disk is
// listed exactly once with a valid status and verification date, and nothing
// is listed twice. Work-log entries under docs/log/ are navigated through
// docs/work_log_index.md and are intentionally out of scope here.
void main() {
  final indexFile = File('docs/INDEX.md');
  final indexUri = indexFile.absolute.uri;
  final markdown = indexFile.readAsStringSync();

  final rowPattern = RegExp(
    r'^\| \[[^\]]+\]\(([^)]+)\) \| (active|historical|superseded|archived) \| (\d{4}-\d{2}-\d{2}) \|',
    multiLine: true,
  );
  final linkPattern = RegExp(r'\]\(([^)\s]+)\)');

  List<String> listedTargets() {
    return [
      for (final match in rowPattern.allMatches(markdown)) match.group(1)!,
    ];
  }

  Set<String> documentsOnDisk() {
    final found = <String>{};
    for (final entity in Directory('docs').listSync(recursive: true)) {
      if (entity is! File) continue;
      final relative = entity.path
          .replaceAll('\\', '/')
          .replaceFirst('docs/', '');
      if (!relative.endsWith('.md')) continue;
      if (relative.startsWith('log/')) continue;
      if (relative == 'INDEX.md') continue;
      found.add(relative);
    }
    return found;
  }

  test('the index lists documents on disk', () {
    final onDisk = documentsOnDisk();
    expect(onDisk, isNotEmpty, reason: 'docs/ must contain Markdown files');
    expect(onDisk, contains('decisions.md'));
    expect(onDisk, contains('work_log_archive.md'));
  });

  test('every document on disk is listed exactly once', () {
    final targets = listedTargets();
    expect(
      targets.toSet().length,
      targets.length,
      reason: 'a document is listed more than once',
    );
    expect(targets.toSet(), unorderedEquals(documentsOnDisk()));
  });

  test('every link in the index resolves to an existing path', () {
    final links = [
      for (final match in linkPattern.allMatches(markdown)) match.group(1)!,
    ];
    expect(links, isNotEmpty);
    for (final target in links) {
      if (target.startsWith('http') || target.startsWith('#')) continue;
      final path = target.split('#').first;
      final resolved = indexUri.resolve(path).toFilePath();
      expect(
        File(resolved).existsSync() || Directory(resolved).existsSync(),
        isTrue,
        reason: 'dangling link: $target',
      );
    }
  });
}
