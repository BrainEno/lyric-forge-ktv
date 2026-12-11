import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/models/asr_engine_run_record.dart';

/// Contract tests for the engine run ledger: statuses come from the real
/// call lifecycle, a started engine can never be reported SKIPPED, and
/// failures keep their evidence.
void main() {
  group('AsrEngineRunRecorder', () {
    test('a started engine can never be reported SKIPPED', () {
      final recorder = AsrEngineRunRecorder();
      recorder.markStarted('whisper');
      expect(
        () => recorder.markSkipped('whisper', reason: 'not used'),
        throwsStateError,
      );
    });

    test('a completed engine keeps timing and exit evidence', () {
      var nowMs = 1000;
      final recorder = AsrEngineRunRecorder(
        now: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
      );
      recorder.markStarted('qwen3-asr');
      nowMs = 4200;
      recorder.markCompleted('qwen3-asr', exitCode: 0);
      final record = recorder.build().single;
      expect(record.status, AsrEngineRunStatus.completed);
      expect(record.startedAtEpochMs, 1000);
      expect(record.endedAtEpochMs, 4200);
      expect(record.elapsedMs, 3200);
      expect(record.exitCode, 0);
      expect(record.producedValidResult, isTrue);
    });

    test('load time is recorded apart from inference time', () {
      final recorder = AsrEngineRunRecorder();
      recorder.markStarted('qwen3-asr');
      recorder.noteLoad('qwen3-asr', 840);
      recorder.markCompleted('qwen3-asr', exitCode: 0);
      final record = recorder.build().single;
      expect(record.loadMs, 840);
      expect(record.elapsedMs, isNotNull);
      final parsed = AsrEngineRunRecord.tryParse(record.toJson());
      expect(parsed?.loadMs, 840);
    });

    test('a failed engine keeps the failure evidence', () {
      final recorder = AsrEngineRunRecorder();
      recorder.markStarted('qwen3-asr');
      recorder.markFailed('qwen3-asr', detail: 'boom');
      recorder.noteTriggeredFallback('qwen3-asr');
      final record = recorder.build().single;
      expect(record.status, AsrEngineRunStatus.failed);
      expect(record.detail, contains('boom'));
      expect(record.triggeredFallback, isTrue);
    });

    test('skips require a reason and never follow a start', () {
      final recorder = AsrEngineRunRecorder();
      recorder.markSkipped('qwen3-asr', reason: 'qwen not configured');
      final record = recorder.build().single;
      expect(record.status, AsrEngineRunStatus.skipped);
      expect(record.skipReason, 'qwen not configured');
      expect(
        () => recorder.markStarted('qwen3-asr'),
        returnsNormally,
        reason: 'real lifecycle wins over a stale skip claim',
      );
    });

    test('fusion participation and unload time are recorded', () {
      final recorder = AsrEngineRunRecorder();
      recorder.markStarted('whisper');
      recorder.markCompleted('whisper');
      recorder.noteFusion('whisper', participated: true, appliedCount: 2);
      recorder.noteRelease('whisper', 350);
      final record = recorder.build().single;
      expect(record.participatedInFusion, isTrue);
      expect(record.releaseMs, 350);
      expect(record.detail, contains('fusionAppliedCount=2'));
      expect(record.detail, contains('released'));
    });

    test('json round-trip preserves every evidence field', () {
      final recorder = AsrEngineRunRecorder();
      recorder.markStarted('whisper');
      recorder.markCompleted('whisper', exitCode: 3);
      final json = recorder.toJson();
      final parsed = AsrEngineRunRecorder.parseAll(json);
      final record = parsed.single;
      expect(record.engine, 'whisper');
      expect(record.status, AsrEngineRunStatus.completed);
      expect(record.exitCode, 3);
    });

    test('parseAll rejects malformed rows without crashing', () {
      final parsed = AsrEngineRunRecorder.parseAll([
        'not a map',
        {'engine': 'x'},
        {'status': 'COMPLETED'},
        {'engine': 'ok', 'status': 'NOT_STARTED'},
      ]);
      expect(parsed, hasLength(1));
      expect(parsed.single.status, AsrEngineRunStatus.notStarted);
    });
  });
}
