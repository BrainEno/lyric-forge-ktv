import '../../../project/domain/models/lyric_document.dart';
import '../../domain/models/aligner_word_timing_repair.dart';
import '../../domain/models/asr_confidence.dart';

/// Everything the timestamp contract rejected or flagged, counted instead
/// of silently dropped or altered. The recognition metadata publishes these
/// numbers so a schema drift (wrong key, wrong unit, negative times) stays
/// visible instead of
/// turning into plausible-looking lyric rows.
class QwenTimestampDiagnostics {
  const QwenTimestampDiagnostics({
    this.notAnObject = 0,
    this.blankText = 0,
    this.missingTime = 0,
    this.negativeTime = 0,
    this.emptySpan = 0,
    this.invertedWordSpans = 0,
    this.zeroLengthWords = 0,
    this.startsBeyondAudio = 0,
    this.endsBeyondAudio = 0,
    this.unitMismatch = 0,
  });

  /// Timestamp items that were not JSON objects.
  final int notAnObject;

  /// Items without usable text.
  final int blankText;

  /// Items whose start/end were missing or not numeric.
  final int missingTime;

  /// Items with a negative start or end.
  final int negativeTime;

  /// Segment rows with end at or before start.
  final int emptySpan;

  /// Words whose end preceded their start; normalised to zero length and
  /// left to [AlignerWordTimingRepair] to place.
  final int invertedWordSpans;

  /// Words that arrived with no length (kept and repaired downstream).
  final int zeroLengthWords;

  /// Items that started after the audio ended (audio duration known).
  /// Kept in the rows and counted here; never dropped silently.
  final int startsBeyondAudio;

  /// Items whose end ran past the audio (audio duration known). Kept
  /// unchanged and counted here; never clamped silently.
  final int endsBeyondAudio;

  /// Items rejected because the whole batch looked like another time unit
  /// (see [QwenTimestampParser] for the detection rule).
  final int unitMismatch;

  Map<String, Object?> toJson() => {
    'notAnObject': notAnObject,
    'blankText': blankText,
    'missingTime': missingTime,
    'negativeTime': negativeTime,
    'emptySpan': emptySpan,
    'invertedWordSpans': invertedWordSpans,
    'zeroLengthWords': zeroLengthWords,
    'startsBeyondAudio': startsBeyondAudio,
    'endsBeyondAudio': endsBeyondAudio,
    'unitMismatch': unitMismatch,
  };

  @override
  String toString() => 'QwenTimestampDiagnostics(${toJson()})';
}

/// The result of one parse: lyric rows plus the contract diagnostics.
class QwenTimestampParseResult {
  const QwenTimestampParseResult({
    required this.segmentLines,
    required this.wordLines,
    required this.diagnostics,
    required this.unitSuspect,
    required this.inputSegmentItems,
    required this.inputWordItems,
  });

  /// Rows built from segment-level timestamp items.
  final List<LyricLine> segmentLines;

  /// Rows grouped from word-level timestamp items.
  final List<LyricLine> wordLines;

  final QwenTimestampDiagnostics diagnostics;

  /// True when the batch looked like milliseconds read as seconds; no rows
  /// are produced from such a batch, so the caller falls back to plain text
  /// instead of publishing timestamps 1000x too long.
  final bool unitSuspect;

  final int inputSegmentItems;
  final int inputWordItems;

  /// Rows for the caller to use: segments win when present, exactly as the
  /// native runtime documents its response.
  List<LyricLine> get preferredLines =>
      segmentLines.isNotEmpty ? segmentLines : wordLines;

  Map<String, Object?> toJson() => {
    'unitSuspect': unitSuspect,
    'inputSegmentItems': inputSegmentItems,
    'inputWordItems': inputWordItems,
    'segmentRows': segmentLines.length,
    'wordRows': wordLines.length,
    'diagnostics': diagnostics.toJson(),
  };
}

/// The explicit timestamp contract of the Qwen3-ASR native runtime and of
/// its ForcedAligner, in one place.
///
/// Contract (pinned by `qwen_timestamp_parser_test.dart`):
///
/// * Time values are in **seconds** (fractional allowed; numeric strings are
///   accepted). Milliseconds are not a supported unit. When the audio length
///   is known and a batch carries the milliseconds-as-seconds signature
///   (any `end` beyond ten times the audio length), the whole batch is
///   rejected with [QwenTimestampDiagnostics.unitMismatch] — reinterpreting the
///   numbers would silently fabricate times.
/// * Accepted item shapes are the documented aliases of both producers:
///   text `text`/`word`, start `start`/`start_time`/`begin`, end
///   `end`/`end_time`/`finish`, confidence `confidence`/`score`/
///   `probability`/`p` (values <= 1 are read as fractions).
/// * Segment sources, in priority order: `segments`, `timestamps.segment`,
///   `timestamps.segments`. Word sources: `words`, `time_stamps`,
///   `timestamps.word`, `timestamps.words`, `timestamps.items`, or a bare
///   `timestamps` list. The first source that yields usable items wins.
/// * Negative times are rejected. Segment rows need `end > start`. Words
///   with `end <= start` are kept at zero length for
///   [AlignerWordTimingRepair]; words with `end < start` are normalised to
///   zero length first and counted as inverted.
/// * When the audio length is known, items starting after it (with one
///   second of tolerance) and word ends beyond it are kept unchanged and
///   counted: a batch that runs past the audio is a duration or timeline
///   mismatch to surface, not something to silently drop or clamp (the
///   D-083 flag-only rule).
/// * Every rejection is counted in [QwenTimestampDiagnostics]; nothing is
///   silently dropped and no missing value is defaulted.
///
/// The ForcedAligner's `/v1/align` response is parsed by
/// `ForcedAlignmentHttpClient`, not here. The two schemas must not be
/// merged: this parser is for recognition timestamps; the aligner returns
/// `AlignedWord` spans for text it was given.
class QwenTimestampParser {
  const QwenTimestampParser({this.repair = const AlignerWordTimingRepair()});

  final AlignerWordTimingRepair repair;

  QwenTimestampParseResult parse(
    Map<String, dynamic> response, {
    Duration? audioDuration,
  }) {
    final segmentCandidates = <dynamic>[
      response['segments'],
      if (response['timestamps'] is Map)
        (response['timestamps'] as Map)['segment'],
      if (response['timestamps'] is Map)
        (response['timestamps'] as Map)['segments'],
    ];
    final wordCandidates = <dynamic>[
      response['words'],
      response['time_stamps'],
      if (response['timestamps'] is Map)
        (response['timestamps'] as Map)['word'],
      if (response['timestamps'] is Map)
        (response['timestamps'] as Map)['words'],
      if (response['timestamps'] is Map)
        (response['timestamps'] as Map)['items'],
      if (response['timestamps'] is List) response['timestamps'],
    ];

    var notAnObject = 0;
    var blankText = 0;
    var missingTime = 0;
    var negativeTime = 0;
    var emptySpan = 0;
    var invertedWordSpans = 0;
    var zeroLengthWords = 0;
    var startsBeyondAudio = 0;
    var endsBeyondAudio = 0;

    _Item? readItem(dynamic raw, {required bool segment}) {
      if (raw is! Map) {
        notAnObject++;
        return null;
      }
      final item = Map<String, dynamic>.from(raw);
      final text = (item['text'] ?? item['word'])?.toString().trim();
      if (text == null || text.isEmpty) {
        blankText++;
        return null;
      }
      final start = _readSeconds(
        item['start'] ?? item['start_time'] ?? item['begin'],
      );
      final end = _readSeconds(
        item['end'] ?? item['end_time'] ?? item['finish'],
      );
      if (start == null || end == null) {
        missingTime++;
        return null;
      }
      if (start < 0 || end < 0) {
        negativeTime++;
        return null;
      }
      if (audioDuration != null && audioDuration > Duration.zero) {
        final durationSeconds = audioDuration.inMilliseconds / 1000;
        // Items beyond the audio are kept and counted, never dropped or
        // clamped: a batch that runs past the audio is a duration or
        // timeline mismatch to surface in diagnostics (the D-083 flag-only
        // rule), and the aligner-repair contract keeps such items.
        if (start > durationSeconds + 1) startsBeyondAudio++;
        if (end > durationSeconds) endsBeyondAudio++;
      }
      final startMs = (start * 1000).round();
      var endMs = (end * 1000).round();
      var endMs = (endSeconds * 1000).round();
      if (segment && endMs <= startMs) {
        emptySpan++;
        return null;
      }
      if (!segment && endMs < startMs) {
        // Inverted word span: normalise to zero length; the repair spreads
        // it instead of losing the word.
        invertedWordSpans++;
        endMs = startMs;
      }
      if (!segment && endMs == startMs) {
        zeroLengthWords++;
      }
      return _Item(
        text: text,
        start: Duration(milliseconds: startMs),
        end: Duration(milliseconds: endMs),
        confidence: _readConfidence(item),
        source: item,
      );
    }

    // First usable source wins per level, matching the native runtime's
    // documented alternatives.
    List<_Item> readLevel(List<dynamic> candidates, {required bool segment}) {
      for (final candidate in candidates) {
        if (candidate is! List || candidate.isEmpty) continue;
        final items = <_Item>[];
        for (final raw in candidate) {
          final item = readItem(raw, segment: segment);
          if (item != null) items.add(item);
        }
        if (items.isNotEmpty) return items;
      }
      return const [];
    }

    // Milliseconds-as-seconds signature: one batch, one unit. If any raw
    // item's end lands beyond ten times the audio length the whole batch is
    // rejected loudly instead of reinterpreted.
    var unitSuspect = false;
    if (audioDuration != null && audioDuration > Duration.zero) {
      final limitSeconds = audioDuration.inMilliseconds / 1000 * 10;
      for (final candidates in [segmentCandidates, wordCandidates]) {
        for (final candidate in candidates) {
          if (candidate is! List) continue;
          for (final raw in candidate) {
            if (raw is! Map) continue;
            final item = Map<String, dynamic>.from(raw);
            final end = _readSeconds(
              item['end'] ?? item['end_time'] ?? item['finish'],
            );
            if (end != null && end > limitSeconds) {
              unitSuspect = true;
              break;
            }
          }
          if (unitSuspect) break;
        }
        if (unitSuspect) break;
      }
    }

    if (unitSuspect) {
      var rejectedItems = 0;
      for (final candidates in [segmentCandidates, wordCandidates]) {
        for (final candidate in candidates) {
          if (candidate is List) rejectedItems += candidate.length;
        }
      }
      return QwenTimestampParseResult(
        segmentLines: const [],
        wordLines: const [],
        diagnostics: QwenTimestampDiagnostics(unitMismatch: rejectedItems),
        unitSuspect: true,
        inputSegmentItems: 0,
        inputWordItems: 0,
      );
    }

    final segments = readLevel(segmentCandidates, segment: true);
    final words = readLevel(wordCandidates, segment: false);

    final segmentLines = [for (final item in segments) _segmentLine(item)];
    final wordLines = _groupWords(words);

    return QwenTimestampParseResult(
      segmentLines: segmentLines,
      wordLines: wordLines,
      diagnostics: QwenTimestampDiagnostics(
        notAnObject: notAnObject,
        blankText: blankText,
        missingTime: missingTime,
        negativeTime: negativeTime,
        emptySpan: emptySpan,
        invertedWordSpans: invertedWordSpans,
        zeroLengthWords: zeroLengthWords,
        startsBeyondAudio: startsBeyondAudio,
        endsBeyondAudio: endsBeyondAudio,
      ),
      unitSuspect: false,
      inputSegmentItems: segments.length,
      inputWordItems: words.length,
    );
  }

  LyricLine _segmentLine(_Item item) {
    // The native response usually has no calibrated lexical confidence; see
    // [scoreAsrLine] for how a missing score stays visibly missing.
    final score = scoreAsrLine(
      text: item.text,
      start: item.start,
      end: item.end,
      explicitConfidence: item.confidence,
    );
    return LyricLine(
      text: item.text,
      startTime: item.start,
      endTime: item.end,
      confidence: score.value,
      confidenceSource: score.source,
      words: _nestedWords(item.source),
    );
  }

  /// Word timing nested in a segment (`words` / `tokens`), kept so karaoke
  /// export and splitting can use the aligner's real times.
  List<LyricWordTiming> _nestedWords(Map<String, dynamic> raw) {
    final nested = raw['words'] ?? raw['tokens'];
    if (nested is! List) return const [];
    final items = <_Item>[];
    for (final entry in nested) {
      if (entry is! Map) continue;
      final item = Map<String, dynamic>.from(entry);
      final text = (item['text'] ?? item['word'])?.toString().trim();
      if (text == null || text.isEmpty) continue;
      final start = _readSeconds(
        item['start'] ?? item['start_time'] ?? item['begin'],
      );
      final end = _readSeconds(
        item['end'] ?? item['end_time'] ?? item['finish'],
      );
      if (start == null || end == null || start < 0 || end < 0) continue;
      items.add(
        _Item(
          text: text,
          start: Duration(milliseconds: (start * 1000).round()),
          end: Duration(milliseconds: (end * 1000).round()),
          confidence: _readConfidence(item),
          source: item,
        ),
      );
    }
    if (items.isEmpty) return const [];
    final repaired = repair.repair([
      for (final item in items)
        AlignedWord(text: item.text, start: item.start, end: item.end),
    ]).words;
    if (repaired.length != items.length) {
      return List.unmodifiable([
        for (final item in items)
          LyricWordTiming(text: item.text, start: item.start, end: item.end),
      ]);
    }
    return List.unmodifiable([
      for (var index = 0; index < items.length; index++)
        LyricWordTiming(
          text: items[index].text,
          start: repaired[index].start,
          end: repaired[index].end,
        ),
    ]);
  }

  List<LyricLine> _groupWords(List<_Item> items) {
    if (items.isEmpty) return const [];
    // Word timing nested in segments is parsed by the service; here the
    // aligner's zero-length words are kept and spread out (see
    // [AlignerWordTimingRepair]).
    final repaired = repair.repair([
      for (final item in items)
        AlignedWord(text: item.text, start: item.start, end: item.end),
    ]).words;
    // The repair keeps every non-blank word in order, and parsing already
    // dropped blank ones, so the lists line up one to one.
    final tokens = repaired.length == items.length
        ? [
            for (var index = 0; index < items.length; index++)
              _Item(
                text: items[index].text,
                start: repaired[index].start,
                end: repaired[index].end,
                confidence: items[index].confidence,
                source: items[index].source,
              ),
          ]
        : items;

    final lines = <LyricLine>[];
    final buffer = <_Item>[];

    void flush() {
      if (buffer.isEmpty) return;

      final text = _joinTokens([for (final token in buffer) token.text]);
      if (text.isEmpty) {
        buffer.clear();
        return;
      }

      // The row's end is the latest end in the group, never before its
      // start: a non-monotonic token sequence must not publish a row whose
      // end precedes its start.
      var lineEnd = buffer.first.end;
      for (final token in buffer) {
        if (token.end > lineEnd) lineEnd = token.end;
      }
      if (lineEnd < buffer.first.start) lineEnd = buffer.first.start;

      final confidences = [
        for (final token in buffer)
          if (token.confidence != null) token.confidence!,
      ];
      final explicitConfidence = confidences.isEmpty
          ? null
          : (confidences.reduce((a, b) => a + b) / confidences.length).round();

      final score = scoreAsrLine(
        text: text,
        start: buffer.first.start,
        end: lineEnd,
        explicitConfidence: explicitConfidence,
      );
      lines.add(
        LyricLine(
          text: text,
          startTime: buffer.first.start,
          endTime: lineEnd,
          confidence: score.value,
          confidenceSource: score.source,
          words: List.unmodifiable([
            for (final token in buffer)
              LyricWordTiming(
                text: token.text,
                start: token.start,
                end: token.end,
              ),
          ]),
        ),
      );
      buffer.clear();
    }

    for (final token in tokens) {
      if (buffer.isNotEmpty) {
        final previous = buffer.last;
        final gap = token.start - previous.end;
        final lineDuration = previous.end - buffer.first.start;
        final currentText = _joinTokens([for (final item in buffer) item.text]);

        if (gap >= const Duration(milliseconds: 650) ||
            lineDuration >= const Duration(seconds: 7) ||
            currentText.length >= 54 ||
            _endsPhrase(previous.text)) {
          flush();
        }
      }

      buffer.add(token);
    }

    flush();
    return lines;
  }

  String _joinTokens(List<String> tokens) {
    final buffer = StringBuffer();

    for (final raw in tokens) {
      final token = raw.trim();
      if (token.isEmpty) continue;

      if (buffer.isNotEmpty && _needsSpace(buffer.toString(), token)) {
        buffer.write(' ');
      }
      buffer.write(token);
    }

    return buffer.toString().trim();
  }

  bool _needsSpace(String previous, String next) {
    final nextStartsLatin = RegExp(r'^[A-Za-z0-9]').hasMatch(next);
    if (!nextStartsLatin) return false;

    return RegExp(r'[A-Za-z0-9]$').hasMatch(previous) ||
        RegExp(r'[,.;:!?]$').hasMatch(previous);
  }

  bool _endsPhrase(String text) {
    return RegExp(r'[。！？!?；;]$').hasMatch(text.trim());
  }

  static double? _readSeconds(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  static int? _readConfidence(Map<String, dynamic> item) {
    final raw =
        item['confidence'] ?? item['score'] ?? item['probability'] ?? item['p'];
    if (raw is! num) return null;

    final value = raw.toDouble();
    final normalized = value <= 1 ? value * 100 : value;
    return normalized.round().clamp(0, 100).toInt();
  }
}

class _Item {
  const _Item({
    required this.text,
    required this.start,
    required this.end,
    required this.source,
    this.confidence,
  });

  final String text;
  final Duration start;
  final Duration end;
  final int? confidence;

  /// The raw JSON map, kept for nested word timings in segments.
  final Map<String, dynamic> source;
}
