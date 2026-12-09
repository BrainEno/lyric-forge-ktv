import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/high_quality_transcription_service.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/qwen3_asr_native_transcription_service.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/resumable_chunked_transcription_service.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/whisper_cpp_transcription_service.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/models/transcription_models.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/services/transcription_service.dart';

/// Level-4 acceptance: recognise one real song on this machine through the
/// same service stack the app uses, and write a machine-readable report.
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
///   LYRIC_FORGE_ACCEPTANCE_OUT       report directory
///                                    (default: artifacts/windows-acceptance)
///   LYRIC_FORGE_SAMPLE_ID            optional anonymous sample id
///   LYRIC_FORGE_EXPECTED_LANG        optional language code to grade
///                                    language detection against
///   LYRIC_FORGE_MIN_LINES            optional minimum lyric lines
///                                    (default: 3 for a full song)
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
      );

      final output = Directory(
        '${Directory.systemTemp.path}'
        '${Platform.pathSeparator}lyric_forge_acceptance',
      );
      if (output.existsSync()) output.deleteSync(recursive: true);
      output.createSync(recursive: true);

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
            inputAudioPath: songFile.absolute.path,
            outputDirectory: output.path,
            config: config,
          ),
        );
      } on Object catch (error) {
        failure = error;
      }
      stopwatch.stop();

      if (failure != null) {
        await _writeReport(reportDirectory, {
          'status': 'FAIL',
          'sampleId': sampleId,
          'processingMs': stopwatch.elapsedMilliseconds,
          'errorKind': failure.runtimeType.toString(),
        });
        fail('real-song recognition failed: $failure');
      }

      final transcription = result!;
      final lines = transcription.lyrics.lines;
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
      final report = <String, Object?>{
        'status': emptyResult ? 'FAIL' : 'PASS',
        'sampleId': sampleId,
        'mode': config.mode.name,
        'engineOrder': config.engineOrder.name,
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
        if (audioMs > 0)
          'realtimeFactor': double.parse(
            (stopwatch.elapsedMilliseconds / audioMs).toStringAsFixed(3),
          ),
        'nonMonotonicStarts': nonMonotonic,
        'negativeSpans': negativeSpans,
        'minimumLines': minimumLines,
        'meetsMinimumLines': lines.length >= minimumLines,
        // Counts only: recognised text stays on this machine.
        'confidenceCounts': {
          'scored': lines.where((line) => line.hasConfidenceScore).length,
          'unscored': lines.where((line) => !line.hasConfidenceScore).length,
          'review': lines.where((line) => line.confidence <= 60).length,
        },
      };
      await _writeReport(reportDirectory, report);
      // ignore: avoid_print
      print('acceptance report: ${jsonEncode(report)}');

      expect(emptyResult, isFalse, reason: 'recognition produced no lines');
      expect(negativeSpans, 0, reason: 'lyric rows with empty time spans');
    },
  );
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
