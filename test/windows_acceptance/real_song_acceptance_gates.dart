/// Pure gate and statistics logic for the Windows real-song acceptance run.
///
/// Kept out of the test body so the L4 discipline is unit-testable with
/// counterexamples: a gate that lives only in report prose can silently stop
/// being enforced, so every gate here has both a passing and a failing case
/// in `real_song_acceptance_gates_test.dart`. Report rows carry five-state
/// values; nothing that never ran may count as PASS.
library;

import 'package:lyric_forge_ktv/features/lyrics/domain/models/lyric_review_queue.dart';
import 'package:lyric_forge_ktv/features/project/domain/models/lyric_document.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/models/asr_engine_run_record.dart';

/// One evaluated acceptance gate with its five-state verdict.
class AcceptanceGate {
  const AcceptanceGate({required this.name, required this.status, this.detail});

  final String name;

  /// PASS, FAIL, NOT_RUN or NOT_AVAILABLE.
  final String status;

  final String? detail;

  Map<String, Object?> toJson() => {
    'name': name,
    'status': status,
    if (detail != null) 'detail': detail,
  };
}

/// Evaluates the L4 structural gates from measured values only.
///
/// `emptyResult`, `nonMonotonicStarts` and `negativeSpans` are computed from
/// the actual rows; `lineCount` is compared against `minimumLines`; the
/// language gate runs only when an expected language was configured —
/// without one it is NOT_RUN, never PASS.
List<AcceptanceGate> evaluateAcceptanceGates({
  required bool emptyResult,
  required int nonMonotonicStarts,
  required int negativeSpans,
  required int lineCount,
  required int minimumLines,
  String? expectedLanguage,
  String? detectedLanguage,
}) {
  final gates = <AcceptanceGate>[
    AcceptanceGate(
      name: 'empty-result',
      status: emptyResult ? 'FAIL' : 'PASS',
      detail: emptyResult ? 'recognition produced no lines' : null,
    ),
    AcceptanceGate(
      name: 'negative-spans',
      status: negativeSpans > 0 ? 'FAIL' : 'PASS',
      detail: negativeSpans > 0 ? '$negativeSpans rows with empty spans' : null,
    ),
    AcceptanceGate(
      name: 'non-monotonic-starts',
      status: nonMonotonicStarts > 0 ? 'FAIL' : 'PASS',
      detail: nonMonotonicStarts > 0
          ? '$nonMonotonicStarts rows out of time order'
          : null,
    ),
    AcceptanceGate(
      name: 'meets-minimum-lines',
      status: lineCount < minimumLines ? 'FAIL' : 'PASS',
      detail: lineCount < minimumLines
          ? 'got $lineCount lines, need at least $minimumLines'
          : null,
    ),
  ];
  final expected = expectedLanguage?.trim();
  if (expected == null || expected.isEmpty) {
    gates.add(
      const AcceptanceGate(
        name: 'language-matches',
        status: 'NOT_RUN',
        detail: 'no expected language configured; gate cannot run',
      ),
    );
  } else {
    final detected = (detectedLanguage ?? '').trim().toLowerCase();
    final matches = detected == expected.toLowerCase();
    gates.add(
      AcceptanceGate(
        name: 'language-matches',
        status: matches ? 'PASS' : 'FAIL',
        detail: matches ? null : 'detected "$detected", expected "$expected"',
      ),
    );
  }
  return gates;
}

/// Overall verdict from gate rows only. A FAIL is a FAIL; rows that never
/// ran (NOT_RUN / NOT_AVAILABLE) cannot be counted as PASS — if nothing was
/// evaluated at all the verdict is NOT_RUN, not a silent pass.
String acceptanceGateVerdict(List<AcceptanceGate> gates) {
  for (final gate in gates) {
    if (gate.status == 'FAIL') return 'FAIL';
  }
  for (final gate in gates) {
    if (gate.status == 'PASS') return 'PASS';
  }
  return 'NOT_RUN';
}

/// Confidence statistics with the exact definitions the editor UI uses:
/// a line without a confidence score is never "low confidence" — it is
/// unscored. Review-required combines both reasons and reports them apart.
Map<String, Object?> confidenceCounts(List<LyricLine> lines) {
  final scored = lines.where((line) => line.hasConfidenceScore).length;
  final unscored = lines.length - scored;
  var low = 0;
  for (final line in lines) {
    if (line.isLowConfidence(kLyricReviewConfidenceThreshold)) low++;
  }
  return {
    'scored': scored,
    'unscored': unscored,
    'lowConfidenceScored': low,
    'reviewRequired': unscored + low,
    'reviewReasons': {
      'unscoredConfidence': unscored,
      'lowConfidenceScored': low,
    },
    'threshold': kLyricReviewConfidenceThreshold,
  };
}

/// Per-engine residency aggregates from the run ledger: how often each
/// engine loaded (a reload is any invocation after the first), and what the
/// loads, invocations and unloads cost. This is what makes the per-chunk
/// reload cost of the serial strategy measurable instead of anecdotal.
Map<String, Object?> engineResidency(List<AsrEngineRunRecord> runs) {
  final byEngine = <String, List<AsrEngineRunRecord>>{};
  for (final run in runs) {
    byEngine.putIfAbsent(run.engine, () => <AsrEngineRunRecord>[]).add(run);
  }
  final result = <String, Object?>{};
  for (final entry in byEngine.entries) {
    final invocations = entry.value.where(
      (run) => run.startedAtEpochMs != null,
    );
    var loadMsTotal = 0;
    var loadCount = 0;
    var elapsedMsTotal = 0;
    var releaseMsTotal = 0;
    for (final run in entry.value) {
      if (run.loadMs != null) {
        loadMsTotal += run.loadMs!;
        loadCount++;
      }
      if (run.elapsedMs != null) elapsedMsTotal += run.elapsedMs!;
      if (run.releaseMs != null) releaseMsTotal += run.releaseMs!;
    }
    final invocationCount = invocations.length;
    result[entry.key] = {
      'invocations': invocationCount,
      'reloadCount': invocationCount > 0 ? invocationCount - 1 : 0,
      'loadCount': loadCount,
      'loadMsTotal': loadMsTotal,
      'elapsedMsTotal': elapsedMsTotal,
      'releaseMsTotal': releaseMsTotal,
    };
  }
  return result;
}
