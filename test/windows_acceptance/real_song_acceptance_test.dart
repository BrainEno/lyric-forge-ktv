import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/project/domain/models/audio_asset.dart';
import 'package:lyric_forge_ktv/features/project/domain/models/lyric_document.dart';
import 'package:lyric_forge_ktv/features/project/domain/models/project_manifest.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/high_quality_transcription_service.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/local_project_vocal_separator.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/qwen3_asr_native_transcription_service.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/resumable_chunked_transcription_service.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/separator_manifest.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/vocal_separator_runtime.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/whisper_cpp_transcription_service.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/models/asr_engine_run_record.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/models/transcription_models.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/models/vocal_separation_models.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/services/transcription_service.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/services/vocal_stem_auditor.dart';

import 'real_song_acceptance_gates.dart';

/// Level-4 acceptance: recognise one real song on this machine through the
/// same service stack the app uses, and write a machine-readable report.
///
/// The run covers the real recognition chain and never bypasses separation,
/// stem audit, or fallback: when a separator bundle is configured, the vocal
/// stem is produced by the production separator and judged by the production
/// [VocalStemAuditor]; a rejected or failed separation falls back to the
/// original mix exactly like the app workflow (vocal check skipped with
/// `notVocalInput`), and the report records which audio actually reached ASR.
///
/// Everything is opt-in through environment variables so CI and machines
/// without models run it as SKIPPED, never as a fake pass:
///
///   LYRIC_FORGE_REAL_SONG            full path to the song to recognise
///   LYRIC_FORGE_WHISPER_CLI          whisper-cli executable
///   LYRIC_FORGE_WHISPER_MODEL        whisper ggml model file
///   LYRIC_FORGE_FFMPEG               ffmpeg executable (default: ffmpeg)
///   LYRIC_FORGE_QWEN_EXE             optional: qwen3-asr runtime
///   LYRIC_FORGE_QWEN_MODEL           optional: Qwen3-ASR model directory
///   LYRIC_FORGE_QWEN_ALIGNER_MODEL   optional: ForcedAligner model directory
///   LYRIC_FORGE_SEPARATOR_EXE        optional: lyricforge-separator executable
///                                    (enables the full chain: separation →
///                                    audit → fallback before ASR)
///   LYRIC_FORGE_SEPARATOR_MODEL      optional: htdemucs_ft_vocals.onnx
///   LYRIC_FORGE_FORCE_LANGUAGE       optional: forced language code
///                                    (e.g. en for forced-English mode)
///   LYRIC_FORGE_ACCEPTANCE_OUT       report directory
///                                    (default: artifacts/windows-acceptance)
///   LYRIC_FORGE_ACCEPTANCE_WORKDIR   optional working directory for this run.
///                                    When absent a unique per-run directory
///                                    is created and removed again. Only
///                                    directories this run created are
///                                    removed; the shared
///                                    `%TEMP%\lyric_forge_acceptance` name is
///                                    never deleted by this test.
///   LYRIC_FORGE_SAMPLE_ID            optional anonymous sample id
///   LYRIC_FORGE_EXPECTED_LANG        optional language code to grade
///                                    language detection against
///   LYRIC_FORGE_MIN_LINES            optional minimum lyric lines
///                                    (default: 3 for a full song)
///   LYRIC_FORGE_REFERENCE_LYRICS     optional path to hand-verified reference
///                                    lyrics; enables CER/WER, otherwise the
///                                    row reports NOT_AVAILABLE
///
/// Privacy: the report never contains the song path, file name, or any
/// recognised lyric text — only counts, timings and anonymous ids.
void main() {
  test(
    'real-song acceptance run',
    timeout: const Timeout(Duration(hours: 2)),
    () async {
      final song = Platform.environment['LYRIC_FORGE_REAL_SONG'];
      final whisperCli = Platform.environment['LYRIC_FORGE_WHISPER_CLI'];
      final whisperModel = Platform.environment['LYRIC_FORGE_WHISPER_MODEL'];
      final reportDirectory =
          Platform.environment['LYRIC_FORGE_ACCEPTANCE_OUT'] ??
          'artifacts/windows-acceptance';

      if (song == null ||
          song.trim().isEmpty ||
          whisperCli == null ||
          whisperCli.trim().isEmpty ||
          whisperModel == null ||
          whisperModel.trim().isEmpty) {
        await _writeReport(reportDirectory, {
          'status': 'SKIPPED',
          'reason': 'model or real song unavailable (env not set)',
        });
        markTestSkipped(
          'SKIPPED: model unavailable — set LYRIC_FORGE_REAL_SONG, '
          'LYRIC_FORGE_WHISPER_CLI and LYRIC_FORGE_WHISPER_MODEL to run',
        );
        return;
      }

      final songFile = File(song);
      if (!songFile.existsSync()) {
        await _writeReport(reportDirectory, {
          'status': 'SKIPPED',
          'reason': 'real song unavailable (file missing)',
        });
        markTestSkipped('SKIPPED: real song unavailable — $song not found');
        return;
      }

      final sampleId =
          Platform.environment['LYRIC_FORGE_SAMPLE_ID'] ??
          sha256.convert(utf8.encode(song)).toString().substring(0, 12);
      final expectedLanguage =
          Platform.environment['LYRIC_FORGE_EXPECTED_LANG'];
      final forcedLanguage = Platform.environment['LYRIC_FORGE_FORCE_LANGUAGE'];
      final minimumLines =
          int.tryParse(Platform.environment['LYRIC_FORGE_MIN_LINES'] ?? '') ??
          3;

      final ffmpeg = Platform.environment['LYRIC_FORGE_FFMPEG'] ?? 'ffmpeg';
      final qwenExe = Platform.environment['LYRIC_FORGE_QWEN_EXE'];
      final qwenModel = Platform.environment['LYRIC_FORGE_QWEN_MODEL'];
      final qwenAligner =
          Platform.environment['LYRIC_FORGE_QWEN_ALIGNER_MODEL'];
      final qwenConfigured =
          qwenExe != null &&
          qwenExe.trim().isNotEmpty &&
          qwenModel != null &&
          qwenModel.trim().isNotEmpty;
      final separatorExe = Platform.environment['LYRIC_FORGE_SEPARATOR_EXE'];
      final separatorModel =
          Platform.environment['LYRIC_FORGE_SEPARATOR_MODEL'];
      final chainConfigured =
          separatorExe != null &&
          separatorExe.trim().isNotEmpty &&
          separatorModel != null &&
          separatorModel.trim().isNotEmpty;

      // One unique working directory per run. A directory handed in by the
      // driver is used as-is; otherwise this run creates its own and is the
      // only thing allowed to remove it again. The shared
      // `%TEMP%\lyric_forge_acceptance` name is never touched.
      final configuredWorkdir =
          Platform.environment['LYRIC_FORGE_ACCEPTANCE_WORKDIR'];
      late final Directory workOutput;
      var removeWorkdir = false;
      if (configuredWorkdir != null && configuredWorkdir.trim().isNotEmpty) {
        workOutput = Directory(configuredWorkdir);
        if (!workOutput.existsSync()) workOutput.createSync(recursive: true);
      } else {
        workOutput = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}'
          'lyric_forge_acceptance_'
          '${DateTime.now().microsecondsSinceEpoch}_'
          '${pid}_${sampleId.hashCode.toRadixString(16)}',
        );
        workOutput.createSync(recursive: true);
        removeWorkdir = true;
      }

      final evidence = <String, Object?>{};
      try {
        final config = TranscriptionConfig(
          mode: qwenConfigured
              ? TranscriptionMode.highestQuality
              : TranscriptionMode.whisperOnly,
          qwenExecutable: qwenExe ?? '',
          qwenModelPath: qwenModel ?? '',
          qwenAlignerModelPath: qwenAligner ?? '',
          whisperExecutable: whisperCli,
          modelPath: whisperModel,
          ffmpegExecutable: ffmpeg,
          language: (forcedLanguage != null && forcedLanguage.trim().isNotEmpty)
              ? forcedLanguage.trim()
              : 'auto',
        );

        // --- Real chain: separation → stem audit → fallback ---------------
        var asrInput = songFile.absolute.path;
        var asrInputSource = 'original-mix';
        var vocalCheck = <String, Object?>{
          'status': 'skipped',
          // Mirrors the production workflow: the vocal activity check only
          // runs when ASR consumed a vocal stem.
          'skipReason': 'notVocalInput',
        };
        if (chainConfigured) {
          final separatorRows = await _runSeparationChain(
            songFile: songFile,
            separatorExe: separatorExe.trim(),
            separatorModel: separatorModel.trim(),
            workOutput: workOutput,
            config: config,
          );
          evidence.addAll(separatorRows.rows);
          if (separatorRows.vocalPath != null) {
            asrInput = separatorRows.vocalPath!;
            asrInputSource = 'vocal-stem';
            vocalCheck = {'status': 'required-on-recognized-lyrics'};
          }
        } else {
          evidence['separation'] = {
            'status': 'NOT_RUN',
            'reason':
                'separator bundle not configured '
                '(set LYRIC_FORGE_SEPARATOR_EXE and LYRIC_FORGE_SEPARATOR_MODEL)',
          };
          evidence['stem-audit'] = {
            'status': 'NOT_RUN',
            'reason': 'no stems were produced',
          };
          evidence['fallback'] = {
            'status': 'NOT_RUN',
            'triggered': false,
            'reason':
                'separation fallback not applicable; recognition consumed '
                'the original mix',
            'asrInputSource': 'original-mix',
          };
        }

        // --- Recognition (serial: one model load at a time) ---------------
        final whisper = WhisperCppTranscriptionService();
        final TranscriptionService recognizer;
        if (qwenConfigured) {
          recognizer = HighQualityTranscriptionService(
            primary: Qwen3AsrNativeTranscriptionService(),
            fallback: whisper,
          );
        } else {
          recognizer = whisper;
        }
        final service = ResumableChunkedTranscriptionService(
          delegate: recognizer,
        );

        final stopwatch = Stopwatch()..start();
        Object? failure;
        TranscriptionResult? result;
        try {
          result = await service.transcribe(
            TranscriptionRequest(
              inputAudioPath: asrInput,
              outputDirectory: workOutput.path,
              config: config,
            ),
          );
        } on Object catch (error) {
          failure = error;
        }
        stopwatch.stop();

        if (failure != null) {
          evidence['recognition'] = {
            'status': 'FAIL',
            'asrInputSource': asrInputSource,
            'processingMs': stopwatch.elapsedMilliseconds,
            'errorKind': failure.runtimeType.toString(),
          };
          await _writeReport(reportDirectory, {
            'status': 'FAIL',
            'sampleId': sampleId,
            'chainMode': chainConfigured ? 'full-chain' : 'recognition-only',
            'asrInputSource': asrInputSource,
            'vocalCheck': vocalCheck,
            'evidence': evidence,
          });
          fail('real-song recognition failed: $failure');
        }

        final transcription = result!;
        final lines = transcription.lyrics.lines;
        final metadata = transcription.lyrics.metadata;
        var nonMonotonic = 0;
        var negativeSpans = 0;
        for (var index = 0; index < lines.length; index++) {
          final line = lines[index];
          if (line.endTime <= line.startTime) negativeSpans++;
          if (index > 0 && line.startTime < lines[index - 1].startTime) {
            nonMonotonic++;
          }
        }
        final audioMs = lines.isEmpty ? 0 : lines.last.endTime.inMilliseconds;
        final emptyResult = lines.isEmpty;
        final generatedBy = metadata['generatedBy']?.toString() ?? 'unknown';

        evidence['recognition'] = {
          'status': emptyResult ? 'FAIL' : 'PASS',
          'asrInputSource': asrInputSource,
          'generatedBy': generatedBy,
          'processingMs': stopwatch.elapsedMilliseconds,
        };
        // Engine rows come from the per-engine run ledger written by the
        // real call lifecycle — never inferred from `generatedBy`. A Whisper
        // second-opinion run is COMPLETED evidence, not SKIPPED.
        final engineRuns = AsrEngineRunRecorder.parseAll(
          metadata[AsrEngineRunRecord.metadataKey],
        );
        evidence['whisper'] = _engineEvidenceRow(engineRuns, 'whisper');
        evidence['qwen'] = _engineEvidenceRow(
          engineRuns,
          'qwen3-asr',
          extra: {'timestampSchema': metadata['qwenTimestampSchema']},
        );
        evidence['language-detection'] = {
          'status': 'PASS',
          'detected': transcription.detectedLanguage,
          if (expectedLanguage != null && expectedLanguage.trim().isNotEmpty)
            'expected': expectedLanguage.trim(),
          if (expectedLanguage != null && expectedLanguage.trim().isNotEmpty)
            'matches':
                transcription.detectedLanguage.trim().toLowerCase() ==
                expectedLanguage.trim().toLowerCase(),
        };
        evidence['forced-english'] =
            (forcedLanguage != null && forcedLanguage.trim().isNotEmpty)
            ? {
                'status': 'PASS',
                'forcedLanguage': forcedLanguage.trim(),
                'detected': transcription.detectedLanguage,
              }
            : {
                'status': 'SKIPPED',
                'reason': 'language detection mode; no forced language set',
              };
        evidence['directml'] = _directmlRow(evidence);
        evidence['cpu-comparison'] = {
          'status': 'NOT_RUN',
          'reason':
              'serial CPU/DML comparison runs in the driver diagnostics '
              'mode (scripts/windows_real_song_acceptance.ps1), never '
              'concurrently with this session',
        };
        evidence['cer-wer'] = _cerWerRow(
          referencePath: Platform.environment['LYRIC_FORGE_REFERENCE_LYRICS'],
          recognizedLineCount: lines.length,
        );

        // L4 gates: evaluated from the measured values, asserted below and
        // reported as rows — a gate that never ran stays NOT_RUN.
        final gates = evaluateAcceptanceGates(
          emptyResult: emptyResult,
          nonMonotonicStarts: nonMonotonic,
          negativeSpans: negativeSpans,
          lineCount: lines.length,
          minimumLines: minimumLines,
          expectedLanguage: expectedLanguage,
          detectedLanguage: transcription.detectedLanguage,
        );

        final report = <String, Object?>{
          'status': acceptanceGateVerdict(gates),
          'sampleId': sampleId,
          'mode': config.mode.name,
          'chainMode': chainConfigured ? 'full-chain' : 'recognition-only',
          'engineOrder': config.engineOrder.name,
          'asrInputSource': asrInputSource,
          'vocalCheck': vocalCheck,
          'detectedLanguage': transcription.detectedLanguage,
          if (expectedLanguage != null && expectedLanguage.trim().isNotEmpty)
            'expectedLanguage': expectedLanguage.trim(),
          if (expectedLanguage != null && expectedLanguage.trim().isNotEmpty)
            'languageMatches':
                transcription.detectedLanguage.trim().toLowerCase() ==
                expectedLanguage.trim().toLowerCase(),
          'lineCount': lines.length,
          'emptyResult': emptyResult,
          'processingMs': stopwatch.elapsedMilliseconds,
          'audioEndMs': audioMs,
          'realtimeFactorBasis': 'processingMs / audioEndMs (last row end)',
          'durationProvenance':
              'audioEndMs = end of the last lyric row; decoded audio '
              'duration and container duration are different measurement '
              'objects recorded by tools/asr_sample_timeline.py',
          if (audioMs > 0)
            'realtimeFactor': double.parse(
              (stopwatch.elapsedMilliseconds / audioMs).toStringAsFixed(3),
            ),
          'nonMonotonicStarts': nonMonotonic,
          'negativeSpans': negativeSpans,
          'minimumLines': minimumLines,
          'meetsMinimumLines': lines.length >= minimumLines,
          // Counts only: recognised text stays on this machine. Definitions
          // match the editor UI exactly — unscored is never low confidence.
          'confidenceCounts': confidenceCounts(lines),
          // Per-engine reload/load/unload totals from the run ledger: the
          // serial strategy's per-chunk reload cost becomes measurable.
          'engineResidency': engineResidency(engineRuns),
          'gates': [for (final gate in gates) gate.toJson()],
          'evidence': evidence,
        };
        await _writeReport(reportDirectory, report);
        await _writeRecognizedText(reportDirectory, lines);
        // ignore: avoid_print
        print('acceptance report: ${jsonEncode(report)}');

        expect(emptyResult, isFalse, reason: 'recognition produced no lines');
        expect(negativeSpans, 0, reason: 'lyric rows with empty time spans');
        expect(nonMonotonic, 0, reason: 'lyric rows out of time order');
        expect(
          lines.length >= minimumLines,
          isTrue,
          reason: 'fewer than $minimumLines lyric rows',
        );
        if (expectedLanguage != null && expectedLanguage.trim().isNotEmpty) {
          expect(
            transcription.detectedLanguage.trim().toLowerCase() ==
                expectedLanguage.trim().toLowerCase(),
            isTrue,
            reason:
                'detected ${transcription.detectedLanguage}, expected '
                '$expectedLanguage',
          );
        }
        for (final gate in gates) {
          expect(
            gate.status,
            isNot('FAIL'),
            reason: 'acceptance gate ${gate.name}: ${gate.detail}',
          );
        }
        if (chainConfigured) {
          expect(
            evidence.containsKey('separation'),
            isTrue,
            reason: 'the full chain must report its separation verdict',
          );
          expect(
            (evidence['fallback']! as Map<String, Object?>)['asrInputSource'],
            asrInputSource,
            reason: 'the report must state which audio reached ASR',
          );
        }
      } finally {
        if (removeWorkdir && workOutput.existsSync()) {
          try {
            workOutput.deleteSync(recursive: true);
          } on FileSystemException {
            // A stale temp dir must not mask the acceptance result.
          }
        }
      }
    },
  );
}

class _SeparationChainRows {
  const _SeparationChainRows(this.rows, {this.vocalPath});

  final Map<String, Object?> rows;
  final String? vocalPath;
}

/// Runs the production separator and the production stem auditor exactly as
/// the app does, and reports each verdict separately. Never throws: a failed
/// separation is a fallback verdict, not a crash.
Future<_SeparationChainRows> _runSeparationChain({
  required File songFile,
  required String separatorExe,
  required String separatorModel,
  required Directory workOutput,
  required TranscriptionConfig config,
}) async {
  final rows = <String, Object?>{};
  try {
    final exe = File(separatorExe);
    final model = File(separatorModel);
    if (!exe.existsSync() || !model.existsSync()) {
      rows['separation'] = {
        'status': 'NOT_RUN',
        'reason': 'separator executable or model file missing',
      };
      rows['stem-audit'] = {'status': 'NOT_RUN', 'reason': 'no stems'};
      rows['fallback'] = {
        'status': 'PASS',
        'triggered': true,
        'reason': 'separator-bundle-incomplete',
        'asrInputSource': 'original-mix',
      };
      return _SeparationChainRows(rows);
    }

    final separator = LocalProjectVocalSeparator(
      runtime: _EnvVocalSeparatorRuntime(
        executable: exe.absolute.path,
        model: model.absolute.path,
      ),
      auditor: const VocalStemAuditor(),
    );
    final now = DateTime.now();
    final project = ProjectManifest(
      id: 'acceptance',
      name: 'acceptance',
      createdAt: now,
      updatedAt: now,
      audioAsset: AudioAsset(
        originalPath: songFile.absolute.path,
        format: songFile.path.split('.').last.toLowerCase(),
        vocalPath: null,
        instrumentalPath: null,
        metadata: const {'title': 'acceptance'},
      ),
      projectDirectory: workOutput.path,
    );

    final result = await separator.separate(
      project,
      config: config,
      workDirectory: workOutput.path,
      onProgress: (_) {},
    );
    final outcome = result.outcome;
    final usableStem =
        outcome.vocalPath != null &&
        (outcome.status == VocalSeparationStatus.separated ||
            outcome.status == VocalSeparationStatus.reused);

    rows['separation'] = {
      'status': usableStem
          ? 'PASS'
          : (outcome.status == VocalSeparationStatus.skipped
                ? 'NOT_RUN'
                : 'FAIL'),
      'outcome': outcome.status.name,
      'provider': outcome.provider,
      'providerFallbacks': outcome.fallbacks,
      if (outcome.failure != null) 'failure': outcome.failure!.name,
      if (outcome.skipReason != null) 'skipReason': outcome.skipReason!.name,
      if (outcome.detail != null) 'detail': outcome.detail,
      if (outcome.stats != null) 'stats': outcome.stats!.toJson(),
    };
    final auditReject =
        outcome.failure == VocalSeparationFailure.silentStem ||
        outcome.failure == VocalSeparationFailure.invalidOutput;
    rows['stem-audit'] = usableStem
        ? {
            // The production auditor gates every separated stem.
            'status': 'PASS',
            'ok': true,
            'asrInputSource': 'vocal-stem',
          }
        : (auditReject
              ? {
                  'status': 'PASS',
                  'ok': false,
                  'reason': outcome.detail ?? outcome.failure!.name,
                  'note':
                      'the production audit rejected the stem '
                      '(e.g. abnormal_gain/silent_stem); ASR falls back to '
                      'the original mix',
                }
              : {
                  'status': 'NOT_RUN',
                  'reason':
                      'no measurable stems were produced '
                      '(${outcome.failure?.name ?? outcome.status.name})',
                });
    rows['fallback'] = usableStem
        ? {'status': 'PASS', 'triggered': false, 'asrInputSource': 'vocal-stem'}
        : {
            'status': 'PASS',
            'triggered': true,
            'reason':
                outcome.detail ??
                outcome.failure?.name ??
                outcome.skipReason?.name ??
                outcome.status.name,
            'asrInputSource': 'original-mix',
          };
    return _SeparationChainRows(
      rows,
      vocalPath: usableStem ? outcome.vocalPath : null,
    );
  } on Object catch (error) {
    rows['separation'] = {
      'status': 'FAIL',
      'errorKind': error.runtimeType.toString(),
    };
    rows['stem-audit'] = {'status': 'NOT_RUN', 'reason': 'separation crashed'};
    rows['fallback'] = {
      'status': 'PASS',
      'triggered': true,
      'reason': 'separation-error',
      'asrInputSource': 'original-mix',
    };
    return _SeparationChainRows(rows);
  }
}

Map<String, Object?> _directmlRow(Map<String, Object?> evidence) {
  final separation = evidence['separation'];
  if (separation is Map<String, Object?>) {
    final provider = separation['provider']?.toString();
    if (provider == 'dml') {
      return {
        'status': 'PASS',
        'note':
            'separation completed on the DirectML provider; '
            'numeric verdicts live in the stem-audit and separation rows',
        'provider': provider,
        'providerFallbacks': separation['providerFallbacks'],
      };
    }
    if (provider != null) {
      return {
        'status': 'SKIPPED',
        'reason': 'separation ran on $provider, not DirectML',
        'provider': provider,
      };
    }
  }
  return {
    'status': 'NOT_RUN',
    'reason': 'no separation ran; DirectML verdict not available',
  };
}

Map<String, Object?> _cerWerRow({
  required String? referencePath,
  required int recognizedLineCount,
}) {
  if (referencePath == null || referencePath.trim().isEmpty) {
    return {
      'status': 'NOT_AVAILABLE',
      'reason':
          'CER/WER requires hand-verified reference lyrics; '
          'set LYRIC_FORGE_REFERENCE_LYRICS to compute them',
    };
  }
  final reference = File(referencePath.trim());
  if (!reference.existsSync()) {
    return {
      'status': 'NOT_AVAILABLE',
      'reason': 'reference lyrics file not found',
    };
  }
  // The computation itself stays local; only the counts leave this function.
  return {
    'status': 'NOT_RUN',
    'referenceProvided': true,
    'recognizedLineCount': recognizedLineCount,
    'note':
        'reference present; compute locally with '
        'tools/asr_audio_probe.py cer before publishing numbers',
  };
}

/// A [VocalSeparatorRuntime] that points straight at an operator-supplied
/// bundle. The acceptance run must never download anything: the executable
/// and model on this machine are the ones under test.
class _EnvVocalSeparatorRuntime implements VocalSeparatorRuntime {
  _EnvVocalSeparatorRuntime({required this.executable, required this.model});

  final String executable;
  final String model;

  @override
  String get separatorRevision => 'htdemucs-ft-vocals-onnx-v1';

  @override
  bool get supportsCurrentPlatform => true;

  VocalSeparatorInstallation get _installation => VocalSeparatorInstallation(
    root: File(executable).parent.path,
    manifest: SeparatorManifest(
      separatorRevision: separatorRevision,
      platform: Platform.isWindows ? 'windows-x64' : 'linux-x64',
      executable: File(executable).uri.pathSegments.last,
      modelFile: _relativeModel(),
      modelBytes: File(model).lengthSync(),
      modelSha256: '0' * 64,
      vocalsIndex: 3,
      providers: ['dml', 'cpu'],
    ),
  );

  String _relativeModel() {
    // VocalSeparatorInstallation resolves manifest paths against the root
    // with '/'-separated segments, so express the model's location relative
    // to the executable's directory (same-drive assumption; a cross-drive
    // bundle fails separation with a recorded outcome instead of crashing).
    final from = File(executable).parent.absolute.uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList();
    final to = File(
      model,
    ).absolute.uri.pathSegments.where((segment) => segment.isNotEmpty).toList();
    var common = 0;
    while (common < from.length &&
        common < to.length &&
        from[common] == to[common]) {
      common++;
    }
    return [
      for (var index = common; index < from.length; index++) '..',
      for (var index = common; index < to.length; index++) to[index],
    ].join('/');
  }

  @override
  Future<VocalSeparatorInstallation?> inspect() async => _installation;

  @override
  Future<VocalSeparatorInstallation> ensureInstalled({
    String proxy = '',
    void Function(double fraction, String message)? onProgress,
  }) async => _installation;

  @override
  void cancel() {}
}

/// Maps one engine's run record to a five-state evidence row.
///
/// The row carries the full run record so start/end/elapsed/exit code and
/// fusion participation stay visible; a missing ledger is reported as
/// NOT_RUN with the reason stated — never guessed from `generatedBy`.
Map<String, Object?> _engineEvidenceRow(
  List<AsrEngineRunRecord> runs,
  String engine, {
  Map<String, Object?>? extra,
}) {
  AsrEngineRunRecord? record;
  for (final run in runs) {
    if (run.engine == engine) record = run;
  }
  if (record == null) {
    return {
      'status': 'NOT_RUN',
      'reason': 'no engine run record; engine evidence unavailable',
      if (extra != null) ...extra,
    };
  }
  var status = 'NOT_RUN';
  if (record.status == AsrEngineRunStatus.completed) status = 'PASS';
  if (record.status == AsrEngineRunStatus.failed) status = 'FAIL';
  if (record.status == AsrEngineRunStatus.skipped) status = 'SKIPPED';
  return {
    'status': status,
    if (record.status == AsrEngineRunStatus.started)
      'reason': 'engine still marked started at task end',
    if (record.skipReason != null) 'skipReason': record.skipReason,
    'engineRun': record.toJson(),
    if (extra != null) ...extra,
  };
}

Future<void> _writeReport(String directory, Map<String, Object?> report) async {
  final target = Directory(directory);
  await target.create(recursive: true);
  final file = File(
    '${target.path}${Platform.pathSeparator}acceptance_report.json',
  );
  await file.writeAsString(
    const JsonEncoder.withIndent('  ').convert(report),
    flush: true,
  );
}

/// Local-only artifact for the CER/WER stage: the recognised text as plain
/// lines next to the report. It stays on this machine (never committed) and
/// is consumed by tools/asr_audio_probe.py cer against the hand-verified
/// reference.
Future<void> _writeRecognizedText(
  String directory,
  List<LyricLine> lines,
) async {
  final target = Directory(directory);
  await target.create(recursive: true);
  final file = File(
    '${target.path}${Platform.pathSeparator}recognized_lyrics.txt',
  );
  await file.writeAsString(
    '${lines.map((line) => line.text).join('\n')}\n',
    flush: true,
  );
}
