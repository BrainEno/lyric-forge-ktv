import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/lyrics/domain/models/lyric_review_queue.dart';
import 'package:lyric_forge_ktv/features/project/domain/models/lyric_document.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/models/asr_engine_run_record.dart';

import 'real_song_acceptance_gates.dart';

/// Counterexample tests for the L4 acceptance gates and the confidence
/// statistics. Every gate gets a passing case and a failing case that the
/// old report would have silently passed (recorded-but-not-asserted, or an
/// unscored line folded into "low confidence review").
void main() {
  LyricLine line(int confidence, LyricConfidenceSource source) {
    return LyricLine(
      text: 'row',
      startTime: Duration.zero,
      endTime: const Duration(seconds: 1),
      confidence: confidence,
      confidenceSource: source,
    );
  }

  group('evaluateAcceptanceGates', () {
    test('all gates pass on a clean run', () {
      final gates = evaluateAcceptanceGates(
        emptyResult: false,
        nonMonotonicStarts: 0,
        negativeSpans: 0,
        lineCount: 27,
        minimumLines: 3,
        expectedLanguage: 'en',
        detectedLanguage: 'en',
      );
      expect(acceptanceGateVerdict(gates), 'PASS');
      for (final gate in gates) {
        expect(gate.status, 'PASS', reason: gate.name);
      }
    });

    test('empty result fails the empty-result gate', () {
      final gates = evaluateAcceptanceGates(
        emptyResult: true,
        nonMonotonicStarts: 0,
        negativeSpans: 0,
        lineCount: 0,
        minimumLines: 3,
      );
      expect(acceptanceGateVerdict(gates), 'FAIL');
      final byName = {for (final gate in gates) gate.name: gate};
      expect(byName['empty-result']!.status, 'FAIL');
    });

    test('negative spans fail instead of being recorded only', () {
      final gates = evaluateAcceptanceGates(
        emptyResult: false,
        nonMonotonicStarts: 0,
        negativeSpans: 2,
        lineCount: 27,
        minimumLines: 3,
      );
      expect(acceptanceGateVerdict(gates), 'FAIL');
      final byName = {for (final gate in gates) gate.name: gate};
      expect(byName['negative-spans']!.status, 'FAIL');
    });

    test('disallowed non-monotonic starts fail the gate', () {
      final gates = evaluateAcceptanceGates(
        emptyResult: false,
        nonMonotonicStarts: 1,
        negativeSpans: 0,
        lineCount: 27,
        minimumLines: 3,
      );
      expect(acceptanceGateVerdict(gates), 'FAIL');
      final byName = {for (final gate in gates) gate.name: gate};
      expect(byName['non-monotonic-starts']!.status, 'FAIL');
    });

    test('lines below the minimum fail instead of passing silently', () {
      final gates = evaluateAcceptanceGates(
        emptyResult: false,
        nonMonotonicStarts: 0,
        negativeSpans: 0,
        lineCount: 2,
        minimumLines: 3,
      );
      expect(acceptanceGateVerdict(gates), 'FAIL');
      final byName = {for (final gate in gates) gate.name: gate};
      expect(byName['meets-minimum-lines']!.status, 'FAIL');
    });

    test('a language mismatch fails instead of passing silently', () {
      final gates = evaluateAcceptanceGates(
        emptyResult: false,
        nonMonotonicStarts: 0,
        negativeSpans: 0,
        lineCount: 27,
        minimumLines: 3,
        expectedLanguage: 'en',
        detectedLanguage: 'ja',
      );
      expect(acceptanceGateVerdict(gates), 'FAIL');
      final byName = {for (final gate in gates) gate.name: gate};
      expect(byName['language-matches']!.status, 'FAIL');
    });

    test('without an expected language the gate is NOT_RUN, never PASS', () {
      final gates = evaluateAcceptanceGates(
        emptyResult: false,
        nonMonotonicStarts: 0,
        negativeSpans: 0,
        lineCount: 27,
        minimumLines: 3,
      );
      final byName = {for (final gate in gates) gate.name: gate};
      expect(byName['language-matches']!.status, 'NOT_RUN');
      expect(byName['language-matches']!.status, isNot('PASS'));
    });
  });

  group('acceptanceGateVerdict', () {
    test('NOT_RUN rows never convert into a PASS verdict', () {
      const gates = [
        AcceptanceGate(name: 'a', status: 'NOT_RUN'),
        AcceptanceGate(name: 'b', status: 'NOT_AVAILABLE'),
      ];
      expect(acceptanceGateVerdict(gates), 'NOT_RUN');
    });

    test('one FAIL outweighs any PASS rows', () {
      const gates = [
        AcceptanceGate(name: 'a', status: 'PASS'),
        AcceptanceGate(name: 'b', status: 'FAIL'),
      ];
      expect(acceptanceGateVerdict(gates), 'FAIL');
    });
  });

  group('confidenceCounts', () {
    test('unscored rows are never low-confidence rows', () {
      final counts = confidenceCounts([
        line(50, LyricConfidenceSource.model),
        line(80, LyricConfidenceSource.model),
        line(12, LyricConfidenceSource.unscored),
      ]);
      expect(counts['scored'], 2);
      expect(counts['unscored'], 1);
      // The unscored row has confidence 12 — below any threshold — yet it is
      // NOT a low-confidence scored row; it is unscored.
      expect(counts['lowConfidenceScored'], 1);
      expect(counts['reviewRequired'], 2);
      final reasons = counts['reviewReasons']! as Map<String, Object?>;
      expect(reasons['unscoredConfidence'], 1);
      expect(reasons['lowConfidenceScored'], 1);
    });

    test('the threshold is the shared UI constant', () {
      final counts = confidenceCounts([
        line(kLyricReviewConfidenceThreshold, LyricConfidenceSource.model),
        line(kLyricReviewConfidenceThreshold - 1, LyricConfidenceSource.model),
      ]);
      expect(counts['threshold'], kLyricReviewConfidenceThreshold);
      // Exactly at the threshold is not low (UI uses strict less-than).
      expect(counts['lowConfidenceScored'], 1);
      expect(counts['scored'], 2);
      expect(counts['reviewRequired'], 1);
    });
  });

  group('engineResidency', () {
    AsrEngineRunRecord run(String engine, {int? loadMs, int? releaseMs}) {
      return AsrEngineRunRecord(
        engine: engine,
        status: AsrEngineRunStatus.completed,
        startedAtEpochMs: 1000,
        endedAtEpochMs: 2000,
        elapsedMs: 1000,
        loadMs: loadMs,
        releaseMs: releaseMs,
      );
    }

    test('reloads and load costs are summed per engine', () {
      final residency = engineResidency([
        run('qwen3-asr', loadMs: 840, releaseMs: 30),
        run('qwen3-asr', loadMs: 760, releaseMs: 25),
        run('whisper', releaseMs: 5),
      ]);
      final qwen = residency['qwen3-asr']! as Map<String, Object?>;
      expect(qwen['invocations'], 2);
      // The second invocation after a release is a reload: this is the
      // measurable per-chunk cost of the serial strategy.
      expect(qwen['reloadCount'], 1);
      expect(qwen['loadCount'], 2);
      expect(qwen['loadMsTotal'], 1600);
      expect(qwen['elapsedMsTotal'], 2000);
      expect(qwen['releaseMsTotal'], 55);
      final whisper = residency['whisper']! as Map<String, Object?>;
      expect(whisper['invocations'], 1);
      expect(whisper['reloadCount'], 0);
      expect(whisper['loadMsTotal'], 0);
    });

    test('a single invocation is not a reload', () {
      final residency = engineResidency([run('qwen3-asr', loadMs: 500)]);
      final qwen = residency['qwen3-asr']! as Map<String, Object?>;
      expect(qwen['reloadCount'], 0);
      expect(qwen['loadMsTotal'], 500);
    });
  });
}
