/// Per-engine execution evidence for one transcription task.
///
/// The acceptance report used to infer engine status from the final
/// `generatedBy` string, which reported Whisper as SKIPPED while its
/// full-song second-opinion process was actually running and its output was
/// being fused. These records are written from the real call lifecycle only:
/// a process that started can never be reported as SKIPPED, and a failed run
/// keeps its error instead of disappearing.
library;

/// What actually happened to one ASR engine during one task.
enum AsrEngineRunStatus {
  /// The engine was never invoked.
  notStarted('NOT_STARTED'),

  /// The engine has been invoked and is still running.
  started('STARTED'),

  /// The engine ran to the end of its invocation.
  completed('COMPLETED'),

  /// The engine was deliberately not invoked (a reason is mandatory).
  skipped('SKIPPED'),

  /// The engine was invoked and failed; [AsrEngineRunRecord.detail] keeps the
  /// failure evidence.
  failed('FAILED');

  const AsrEngineRunStatus(this.wireName);

  /// Upper-case name used in report JSON.
  final String wireName;
}

/// One engine's observed lifecycle for one transcription task.
class AsrEngineRunRecord {
  static const String metadataKey = 'asrEngineRuns';

  /// Stable engine id, e.g. `qwen3-asr` or `whisper`.
  final String engine;

  final AsrEngineRunStatus status;

  /// Why the engine was skipped. Required for [AsrEngineRunStatus.skipped].
  final String? skipReason;

  /// Wall-clock milliseconds since epoch; null until the engine starts.
  final int? startedAtEpochMs;

  /// Wall-clock milliseconds since epoch; null while still running.
  final int? endedAtEpochMs;

  /// End-to-end elapsed time of the invocation, once it ended.
  final int? elapsedMs;

  /// Exit code of the engine's child process, when the engine runs one and
  /// the platform contract exposes it.
  final int? exitCode;

  /// Whether the invocation produced a result usable as lyrics input.
  final bool producedValidResult;

  /// Whether the engine's output was fed into the fusion step.
  final bool participatedInFusion;

  /// Whether this engine's outcome triggered the fallback engine.
  final bool triggeredFallback;

  /// Milliseconds spent releasing the engine's resident runtime memory.
  final int? releaseMs;

  /// Milliseconds the engine spent loading its resident runtime on the most
  /// recent cold start (server boot + model load). Null when the engine does
  /// not report it; this is the measurable cost of a per-task reload.
  final int? loadMs;

  /// Free-form evidence: roles, fusion counts, failure messages.
  final String? detail;

  const AsrEngineRunRecord({
    required this.engine,
    required this.status,
    this.skipReason,
    this.startedAtEpochMs,
    this.endedAtEpochMs,
    this.elapsedMs,
    this.exitCode,
    this.producedValidResult = false,
    this.participatedInFusion = false,
    this.triggeredFallback = false,
    this.releaseMs,
    this.loadMs,
    this.detail,
  });

  Map<String, Object?> toJson() => {
    'engine': engine,
    'status': status.wireName,
    if (skipReason != null) 'skipReason': skipReason,
    if (startedAtEpochMs != null) 'startedAtEpochMs': startedAtEpochMs,
    if (endedAtEpochMs != null) 'endedAtEpochMs': endedAtEpochMs,
    if (elapsedMs != null) 'elapsedMs': elapsedMs,
    if (exitCode != null) 'exitCode': exitCode,
    'producedValidResult': producedValidResult,
    'participatedInFusion': participatedInFusion,
    'triggeredFallback': triggeredFallback,
    if (releaseMs != null) 'releaseMs': releaseMs,
    if (loadMs != null) 'loadMs': loadMs,
    if (detail != null) 'detail': detail,
  };

  static AsrEngineRunRecord? tryParse(Object? json) {
    if (json is! Map) return null;
    final engine = json['engine'];
    final statusName = json['status'];
    if (engine is! String || statusName is! String) return null;
    AsrEngineRunStatus? status;
    for (final value in AsrEngineRunStatus.values) {
      if (value.wireName == statusName) {
        status = value;
        break;
      }
    }
    if (status == null) return null;
    final rawSkip = json['skipReason'];
    final rawStarted = json['startedAtEpochMs'];
    final rawEnded = json['endedAtEpochMs'];
    final rawElapsed = json['elapsedMs'];
    final rawExit = json['exitCode'];
    final rawRelease = json['releaseMs'];
    final rawLoad = json['loadMs'];
    final rawDetail = json['detail'];
    return AsrEngineRunRecord(
      engine: engine,
      status: status,
      skipReason: rawSkip is String ? rawSkip : null,
      startedAtEpochMs: rawStarted is int ? rawStarted : null,
      endedAtEpochMs: rawEnded is int ? rawEnded : null,
      elapsedMs: rawElapsed is int ? rawElapsed : null,
      exitCode: rawExit is int ? rawExit : null,
      producedValidResult: json['producedValidResult'] == true,
      participatedInFusion: json['participatedInFusion'] == true,
      triggeredFallback: json['triggeredFallback'] == true,
      releaseMs: rawRelease is int ? rawRelease : null,
      loadMs: rawLoad is int ? rawLoad : null,
      detail: rawDetail is String ? rawDetail : null,
    );
  }

  @override
  String toString() => 'AsrEngineRunRecord(${toJson()})';
}

/// Optional control surface an ASR engine service may expose so the
/// orchestrator can serialise model residency: release one engine's runtime
/// memory before loading the next one, and observe child-process exit codes.
abstract interface class AsrEngineRuntimeControl {
  /// Stable engine identity for run evidence, e.g. `qwen3-asr` or `whisper`.
  String get engineName;

  /// Frees the engine's resident runtime memory (stops its server process,
  /// cancels warm-keep timers). Must be idempotent and safe to call whether
  /// or not the engine has run.
  Future<void> releaseEngineResources();

  /// Exit code of the last child process this engine ran, or null when the
  /// engine has not run one (or the platform contract does not expose it).
  int? get lastProcessExitCode;

  /// Milliseconds the engine spent loading its resident runtime on the most
  /// recent cold start (server boot + model load), or null when this engine
  /// does not measure it (e.g. a per-call process whose load is inseparable
  /// from inference). This makes per-task reload cost measurable.
  int? get lastLoadMs;
}

/// Collects [AsrEngineRunRecord]s from the real call lifecycle.
///
/// The API encodes the evidence rules: a started engine cannot be marked
/// skipped, skipping requires a reason, and completing/failing requires an
/// observed invocation.
class AsrEngineRunRecorder {
  AsrEngineRunRecorder({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final Map<String, _MutableRun> _runs = <String, _MutableRun>{};

  _MutableRun _run(String engine) =>
      _runs.putIfAbsent(engine, () => _MutableRun(engine));

  /// Records that the engine's process/task has been invoked.
  void markStarted(String engine) {
    final run = _run(engine);
    if (run.startedAtEpochMs != null) return;
    run
      ..startedAtEpochMs = _now().millisecondsSinceEpoch
      ..status = AsrEngineRunStatus.started;
  }

  /// Records a finished invocation. [producedValidResult] says the output is
  /// usable as lyrics input; [participatedInFusion] says it entered fusion.
  void markCompleted(
    String engine, {
    bool producedValidResult = true,
    bool participatedInFusion = false,
    bool triggeredFallback = false,
    int? exitCode,
    String? detail,
  }) {
    final run = _run(engine);
    if (run.status == AsrEngineRunStatus.skipped) {
      throw StateError('engine $engine was skipped and cannot complete');
    }
    run
      ..status = AsrEngineRunStatus.completed
      ..producedValidResult = producedValidResult
      ..participatedInFusion = participatedInFusion
      ..triggeredFallback = triggeredFallback
      ..exitCode = exitCode ?? run.exitCode
      ..detail = detail ?? run.detail
      ..endedAtEpochMs = _now().millisecondsSinceEpoch;
    run.elapsedMs = (run.startedAtEpochMs == null)
        ? null
        : run.endedAtEpochMs! - run.startedAtEpochMs!;
  }

  /// Records a failed invocation, keeping the failure evidence.
  void markFailed(
    String engine, {
    required String detail,
    bool triggeredFallback = false,
    int? exitCode,
  }) {
    final run = _run(engine);
    if (run.status == AsrEngineRunStatus.skipped) {
      throw StateError('engine $engine was skipped and cannot fail');
    }
    run
      ..status = AsrEngineRunStatus.failed
      ..detail = _joinDetail(run.detail, detail)
      ..triggeredFallback = triggeredFallback
      ..exitCode = exitCode ?? run.exitCode
      ..endedAtEpochMs = _now().millisecondsSinceEpoch;
    run.elapsedMs = (run.startedAtEpochMs == null)
        ? null
        : run.endedAtEpochMs! - run.startedAtEpochMs!;
  }

  /// Records a deliberate non-invocation. Only legal before the engine has
  /// started: a process that ran must never be reported as skipped.
  void markSkipped(String engine, {required String reason}) {
    final run = _run(engine);
    if (run.startedAtEpochMs != null) {
      throw StateError('engine $engine already started and cannot be skipped');
    }
    run
      ..status = AsrEngineRunStatus.skipped
      ..skipReason = reason;
  }

  /// Records that the engine never started (e.g. the task failed before its
  /// turn). Distinct from a deliberate skip; the reason stays as detail.
  void markNotStarted(String engine, {required String reason}) {
    final run = _run(engine);
    if (run.startedAtEpochMs != null) {
      throw StateError(
        'engine $engine already started; NOT_STARTED would be false',
      );
    }
    run.detail = _joinDetail(run.detail, reason);
  }

  /// Notes how the engine's output took part in fusion, after fusion ran.
  void noteFusion(
    String engine, {
    required bool participated,
    int? appliedCount,
  }) {
    final run = _run(engine);
    run.participatedInFusion = participated;
    if (appliedCount != null) {
      run.detail = _joinDetail(run.detail, 'fusionAppliedCount=$appliedCount');
    }
  }

  /// Notes the exit code of the child process the engine observed.
  void noteExitCode(String engine, int? exitCode) {
    if (exitCode == null) return;
    _run(engine).exitCode = exitCode;
  }

  /// Marks that this engine's outcome triggered the fallback engine.
  void noteTriggeredFallback(String engine) {
    _run(engine).triggeredFallback = true;
  }

  /// Notes how long releasing the engine's resident memory took.
  void noteRelease(String engine, int releaseMs) {
    _run(engine)
      ..releaseMs = (_run(engine).releaseMs ?? 0) + releaseMs
      ..detail = _joinDetail(_run(engine).detail, 'released');
  }

  /// Free-form note appended to the record's detail.
  void noteDetail(String engine, String detail) {
    final run = _run(engine);
    run.detail = _joinDetail(run.detail, detail);
  }

  /// Records how long the engine's most recent cold load took. Reload cost
  /// lives here; inference time stays in elapsedMs.
  void noteLoad(String engine, int loadMs) {
    _run(engine).loadMs = loadMs;
  }

  static String? _joinDetail(String? existing, String addition) =>
      existing == null || existing.isEmpty ? addition : '$existing; $addition';

  /// Snapshot of everything observed so far, in stable engine order.
  List<AsrEngineRunRecord> build() => [
    for (final run in _runs.values)
      AsrEngineRunRecord(
        engine: run.engine,
        status: run.status,
        skipReason: run.skipReason,
        startedAtEpochMs: run.startedAtEpochMs,
        endedAtEpochMs: run.endedAtEpochMs,
        elapsedMs: run.elapsedMs,
        exitCode: run.exitCode,
        producedValidResult: run.producedValidResult,
        participatedInFusion: run.participatedInFusion,
        triggeredFallback: run.triggeredFallback,
        releaseMs: run.releaseMs,
        loadMs: run.loadMs,
        detail: run.detail,
      ),
  ];

  List<Map<String, Object?>> toJson() => [
    for (final record in build()) record.toJson(),
  ];

  static List<AsrEngineRunRecord> parseAll(Object? json) {
    if (json is! List) return const [];
    return [
      for (final entry in json)
        if (AsrEngineRunRecord.tryParse(entry) case final record?) record,
    ];
  }
}

class _MutableRun {
  _MutableRun(this.engine);

  final String engine;
  AsrEngineRunStatus status = AsrEngineRunStatus.notStarted;
  String? skipReason;
  int? startedAtEpochMs;
  int? endedAtEpochMs;
  int? elapsedMs;
  int? exitCode;
  bool producedValidResult = false;
  bool participatedInFusion = false;
  bool triggeredFallback = false;
  int? releaseMs;
  int? loadMs;
  String? detail;
}
