import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/qwen_timestamp_parser.dart';

/// Contract tests for the Qwen3-ASR native runtime's timestamp JSON schema.
///
/// The matrix mirrors the phase-2 acceptance requirement: normal items,
/// empty timestamps, missing fields, wrong types, negative times, times
/// beyond the audio, inverted start/end, duplicated / non-monotonic
/// sequences, and a different time unit. Every case is verified at the
/// downstream business level (lyric rows with valid spans, grouping, word
/// order, confidence source), not merely "the JSON decodes".
void main() {
  const parser = QwenTimestampParser();
  const audio = Duration(milliseconds: 244900); // 244.9 s

  group('QwenTimestampParser schema matrix', () {
    test('normal segment-level JSON builds rows with seconds as units', () {
      final result = parser.parse({
        'language': 'en',
        'segments': [
          {'text': 'first line', 'start': 0.5, 'end': 3.25, 'confidence': 0.8},
          {'text': 'second line', 'start': 4.0, 'end': 7.0},
        ],
      }, audioDuration: audio);

      expect(result.unitSuspect, isFalse);
      expect(result.segmentLines, hasLength(2));
      expect(result.wordLines, isEmpty);
      expect(result.preferredLines, hasLength(2));
      final first = result.segmentLines.first;
      expect(first.text, 'first line');
      expect(first.startTime, const Duration(milliseconds: 500));
      expect(first.endTime, const Duration(milliseconds: 3250));
      // Confidence values <= 1 are fractions of 100.
      expect(first.confidence, 80);
      final second = result.segmentLines[1];
      expect(
        second.confidenceSource.name,
        isNot('model'),
        reason: 'a missing score must stay visibly missing, not fake',
      );
      expect(result.diagnostics.toJson().values, everyElement(0));
    });

    test('normal word-level JSON groups words into lines downstream', () {
      final result = parser.parse({
        'words': [
          {'text': 'hello', 'start': 1.0, 'end': 1.4},
          {'text': 'world', 'start': 1.5, 'end': 1.9},
          // A 650ms+ gap opens a new line.
          {'text': 'again', 'start': 3.0, 'end': 3.4},
        ],
      }, audioDuration: audio);

      expect(result.segmentLines, isEmpty);
      expect(result.wordLines, hasLength(2));
      final first = result.wordLines.first;
      expect(first.text, 'hello world');
      expect(first.startTime, const Duration(milliseconds: 1000));
      expect(first.endTime, const Duration(milliseconds: 1900));
      expect(first.words.map((w) => w.text), ['hello', 'world']);
      expect(result.wordLines.last.text, 'again');
    });

    test('bare timestamps list and alias keys are accepted', () {
      final result = parser.parse({
        'timestamps': [
          {'word': 'loose', 'start_time': 0.2, 'end_time': 0.9},
        ],
      }, audioDuration: audio);
      expect(result.wordLines, hasLength(1));
      expect(result.wordLines.single.text, 'loose');

      final viaBeginFinish = parser.parse({
        'time_stamps': [
          {'text': 'aliased', 'begin': 1, 'finish': 2},
        ],
      }, audioDuration: audio);
      expect(
        viaBeginFinish.wordLines.single.startTime,
        const Duration(seconds: 1),
      );
    });

    test('empty timestamps stay empty with zero rejects', () {
      for (final response in [
        <String, dynamic>{'text': 'plain text only', 'timestamps': <dynamic>[]},
        <String, dynamic>{
          'text': 'plain text',
          'timestamps': {'word': <dynamic>[]},
        },
        <String, dynamic>{},
      ]) {
        final result = parser.parse(response, audioDuration: audio);
        expect(result.preferredLines, isEmpty);
        expect(result.unitSuspect, isFalse);
        expect(result.diagnostics.toJson().values, everyElement(0));
      }
    });

    test('missing fields are rejected and counted, never defaulted', () {
      final result = parser.parse({
        'words': [
          {'text': 'no end', 'start': 1.0},
          {'text': 'no start', 'end': 2.0},
          {'start': 1.0, 'end': 2.0}, // no text
          {'text': '   ', 'start': 1.0, 'end': 2.0}, // blank text
          {'text': 'good', 'start': 3.0, 'end': 3.5},
        ],
      }, audioDuration: audio);

      expect(result.wordLines, hasLength(1));
      expect(result.wordLines.single.text, 'good');
      expect(result.diagnostics.missingTime, 2);
      expect(result.diagnostics.blankText, 2);
      expect(result.diagnostics.negativeTime, 0);
    });

    test('wrong value types are rejected and counted', () {
      final result = parser.parse({
        'words': [
          {'text': 'bool time', 'start': true, 'end': 2.0},
          {'text': 'map time', 'start': 1.0, 'end': <String, dynamic>{}},
          {'text': 'list time', 'start': <dynamic>[], 'end': 2.0},
          'not-an-object',
          {'text': 'numeric string ok', 'start': '1.5', 'end': '2.5'},
        ],
      }, audioDuration: audio);

      expect(result.wordLines, hasLength(1));
      expect(result.wordLines.single.text, 'numeric string ok');
      expect(result.diagnostics.missingTime, 3);
      expect(result.diagnostics.notAnObject, 1);
    });

    test('negative times are rejected at both levels', () {
      final result = parser.parse({
        'segments': [
          {'text': 'before zero', 'start': -1.0, 'end': 2.0},
          {'text': 'all negative', 'start': -5.0, 'end': -1.0},
        ],
        'words': [
          {'text': 'neg start', 'start': -0.5, 'end': 1.0},
          {'text': 'ok', 'start': 1.0, 'end': 1.5},
        ],
      }, audioDuration: audio);

      expect(result.segmentLines, isEmpty);
      expect(result.wordLines, hasLength(1));
      expect(result.wordLines.single.text, 'ok');
      expect(result.diagnostics.negativeTime, 3);
    });

    test('items beyond the audio are kept and counted', () {
      final result = parser.parse({
        'words': [
          // Starts 55s after the 244.9s audio ended.
          {'text': 'way past', 'start': 300.0, 'end': 305.0},
          // Ends past the audio: kept unchanged, counted too.
          {'text': 'tail', 'start': 240.0, 'end': 250.0},
        ],
      }, audioDuration: audio);

      // Both items survive untouched: a batch running past the audio is a
      // duration mismatch surfaced through diagnostics (D-083 flag-only),
      // and the aligner-repair contract keeps such rows.
      final words = [for (final line in result.wordLines) ...line.words];
      expect(words.map((word) => word.text), ['way past', 'tail']);
      expect(words[0].start, const Duration(seconds: 300));
      expect(words[1].end, const Duration(seconds: 250));
      expect(result.diagnostics.startsBeyondAudio, 1);
      expect(result.diagnostics.endsBeyondAudio, 2);
      expect(result.wordLines, hasLength(1));
      expect(result.wordLines.single.endTime, const Duration(seconds: 305));
    });

    test(
      'inverted start/end is repaired at word level, dropped at segment level',
      () {
        final result = parser.parse({
          'segments': [
            {'text': 'inverted row', 'start': 5.0, 'end': 3.0},
            {'text': 'zero row', 'start': 2.0, 'end': 2.0},
          ],
          'words': [
            {'text': 'inverted', 'start': 5.0, 'end': 3.0},
            {'text': 'next', 'start': 6.0, 'end': 6.5},
          ],
        }, audioDuration: audio);

        expect(result.segmentLines, isEmpty);
        expect(result.diagnostics.emptySpan, 2);
        expect(result.diagnostics.invertedWordSpans, 1);
        // The inverted word is normalised to zero length, kept, and placed by
        // the repair; both words survive in order with valid spans.
        final words = [for (final line in result.wordLines) ...line.words];
        expect(words.map((w) => w.text), ['inverted', 'next']);
        for (final line in result.wordLines) {
          expect(line.endTime >= line.startTime, isTrue);
        }
      },
    );

    test(
      'duplicated and non-monotonic sequences never publish invalid spans',
      () {
        final result = parser.parse({
          'words': [
            // A repeated chant: many words piled at one instant.
            {'text': 'oh', 'start': 10.0, 'end': 10.0},
            {'text': 'oh', 'start': 10.0, 'end': 10.0},
            {'text': 'oh', 'start': 10.0, 'end': 10.0},
            {'text': 'fire', 'start': 10.0, 'end': 12.0},
            // Then a non-monotonic step backwards.
            {'text': 'back', 'start': 8.0, 'end': 9.0},
          ],
        }, audioDuration: audio);

        final words = [for (final line in result.wordLines) ...line.words];
        expect(words.map((w) => w.text), [
          'oh',
          'oh',
          'oh',
          'fire',
          'back',
        ], reason: 'word order and duplicates are preserved, never merged');
        for (final line in result.wordLines) {
          expect(line.endTime >= line.startTime, isTrue);
          expect(line.startTime >= Duration.zero, isTrue);
        }
      },
    );

    test(
      'milliseconds read as seconds are rejected loudly, not reinterpreted',
      () {
        final result = parser.parse({
          'words': [
            {'text': 'ms one', 'start': 0, 'end': 1200}, // 1200 "seconds"
            {'text': 'ms two', 'start': 1300, 'end': 2500},
          ],
        }, audioDuration: audio);

        expect(result.unitSuspect, isTrue);
        expect(result.preferredLines, isEmpty);
        expect(result.diagnostics.unitMismatch, 2);
      },
    );

    test('seconds that merely reach the end are not unit-suspect', () {
      final result = parser.parse({
        'words': [
          {'text': 'outro', 'start': 243.0, 'end': 244.9},
        ],
      }, audioDuration: audio);
      expect(result.unitSuspect, isFalse);
      expect(result.wordLines, hasLength(1));
    });
  });

  group('QwenTimestampParser nested-word and alias diagnostics', () {
    test('nested word anomalies are counted, never silently skipped', () {
      final result = parser.parse({
        'segments': [
          {
            'text': 'hello world',
            'start': 0.0,
            'end': 3.0,
            'words': [
              {'text': 'hello', 'start': 0.0, 'end': 1.0},
              {'text': 'world', 'start': 1.2},
              {'text': 'bad', 'start': -0.5, 'end': 1.0},
              {'text': '', 'start': 1.5, 'end': 1.7},
              42,
            ],
          },
        ],
      }, audioDuration: audio);
      final d = result.diagnostics;
      expect(d.nestedWordsMissingTime, 1);
      expect(d.nestedWordsNegativeTime, 1);
      expect(d.nestedWordsBlankText, 1);
      expect(d.nestedWordsNotAnObject, 1);
      final line = result.segmentLines.single;
      expect(line.words.map((word) => word.text), ['hello']);
    });

    test('nested inverted and zero-length words are counted and repaired', () {
      final result = parser.parse({
        'segments': [
          {
            'text': 'a b c',
            'start': 0.0,
            'end': 3.0,
            'words': [
              {'text': 'a', 'start': 0.0, 'end': 1.0},
              {'text': 'b', 'start': 1.5, 'end': 1.2},
              {'text': 'c', 'start': 2.0, 'end': 2.0},
            ],
          },
        ],
      }, audioDuration: audio);
      final d = result.diagnostics;
      // The inverted span is the original anomaly; after normalising it is
      // also zero length, matching the top-level contract counters.
      expect(d.nestedWordsInvertedSpans, 1);
      expect(d.nestedWordsZeroLength, 2);
      // Repairs are recorded apart from the original anomalies above.
      expect(d.nestedWordsRepaired, 2);
      final line = result.segmentLines.single;
      expect(line.words, hasLength(3));
    });

    test('nested beyond-audio spans are kept and counted', () {
      final result = parser.parse({
        'segments': [
          {
            'text': 'past',
            'start': 240.0,
            'end': 250.0,
            'words': [
              {'text': 'past', 'start': 246.5, 'end': 255.0},
            ],
          },
        ],
      }, audioDuration: audio);
      final d = result.diagnostics;
      expect(d.nestedWordsStartsBeyondAudio, 1);
      expect(d.nestedWordsEndsBeyondAudio, 1);
      final line = result.segmentLines.single;
      expect(line.words, hasLength(1));
    });

    test('nested ms-unit spans are skipped and counted, not reinterpreted', () {
      final result = parser.parse({
        'segments': [
          {
            'text': 'hello',
            'start': 0.0,
            'end': 3.0,
            'words': [
              {'text': 'ms', 'start': 1500.0, 'end': 3000.0},
            ],
          },
        ],
      }, audioDuration: audio);
      expect(result.unitSuspect, isFalse);
      final d = result.diagnostics;
      expect(d.nestedWordsUnitSuspect, 1);
      expect(result.segmentLines.single.words, isEmpty);
    });

    test('an unselected ms alias never triggers the unit alarm', () {
      final result = parser.parse({
        'segments': [
          {
            'text': 'hello',
            'start': 0.0,
            'end': 3.0,
            'finish': 3000.0,
          },
        ],
      }, audioDuration: audio);
      expect(result.unitSuspect, isFalse);
      expect(result.diagnostics.unitMismatch, 0);
      // The disagreement is recorded instead of being read as a unit error.
      expect(result.diagnostics.aliasTimeMismatch, 1);
      expect(result.segmentLines, hasLength(1));
      expect(result.segmentLines.single.endTime, const Duration(seconds: 3));
    });

    test('a selected ms field still trips the alarm, aliases recorded', () {
      final result = parser.parse({
        'segments': [
          {
            'text': 'hello',
            'end_time': 3000.0,
            'finish': 3.0,
            'start': 0.0,
          },
        ],
      }, audioDuration: audio);
      // The SELECTED end is 3000 s: the batch unit verdict stands. The
      // disagreeing alias is recorded but never changes that verdict.
      expect(result.unitSuspect, isTrue);
      expect(result.diagnostics.unitMismatch, greaterThan(0));
      expect(result.diagnostics.aliasTimeMismatch, 1);
    });
  });

  group('QwenTimestampParser downstream business behaviour', () {
    test(
      'nested word timings in segment rows survive for karaoke consumers',
      () {
        final result = parser.parse({
          'segments': [
            {
              'text': 'two words',
              'start': 1.0,
              'end': 3.0,
              'words': [
                {'text': 'two', 'start': 1.0, 'end': 1.9},
                {'text': 'words', 'start': 2.0, 'end': 3.0},
              ],
            },
          ],
        }, audioDuration: audio);

        final line = result.segmentLines.single;
        expect(line.words.map((w) => w.text), ['two', 'words']);
        expect(line.words.last.end, const Duration(seconds: 3));
      },
    );

    test('grouping boundaries: phrase end and line length split rows', () {
      final result = parser.parse({
        'words': [
          {'text': 'Stop!', 'start': 1.0, 'end': 1.4},
          {'text': 'then', 'start': 1.5, 'end': 1.8},
        ],
      }, audioDuration: audio);
      expect(
        result.wordLines,
        hasLength(2),
        reason: 'a phrase-final word closes the line',
      );
    });

    test('diagnostics are published in machine-readable form', () {
      final result = parser.parse({
        'words': [
          {'text': 'x', 'start': -1, 'end': 1},
          {'text': 'y', 'start': 1},
        ],
      }, audioDuration: audio);
      final json = result.toJson();
      expect(json['unitSuspect'], isFalse);
      expect(json['diagnostics'], isA<Map<String, Object?>>());
      final diagnostics = json['diagnostics']! as Map<String, Object?>;
      expect(diagnostics['negativeTime'], 1);
      expect(diagnostics['missingTime'], 1);
    });

    test(
      'schema separation: aligner envelopes are recognition input, not the aligner contract',
      () {
        // The ForcedAligner (/v1/align) is consumed by ForcedAlignmentHttpClient,
        // which hard-fails on negative intervals and unordered spans with
        // microsecond precision. Recognition timestamps are consumed here with
        // counted rejects at millisecond precision. The two policies must stay
        // separate; this test pins the recognition side of that boundary.
        final alignerShaped = {
          'words': [
            {'text': 'given', 'start_time': 1.0, 'end_time': 1.5},
            {'text': 'text', 'start_time': 0.5, 'end_time': 1.0}, // unordered
          ],
        };
        final result = parser.parse(alignerShaped, audioDuration: audio);
        // Shared aliases parse, but the recognition pipeline keeps the words
        // in order and publishes valid spans instead of throwing.
        expect(result.wordLines, isNotEmpty);
        for (final line in result.wordLines) {
          expect(line.endTime >= line.startTime, isTrue);
        }
      },
    );
  });
}
