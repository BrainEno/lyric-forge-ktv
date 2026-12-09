import 'dart:io';

import '../../domain/models/stereo_downmix.dart';
import 'asr_audio_normalization.dart';
import 'asr_process_supervisor.dart';
import 'pcm_wav_channel_stats.dart';

/// Measures the source audio's channel relationship before normalization and
/// decides how it becomes the mono signal ASR reads (see
/// [StereoDownmixPolicy] for why the average cannot always be trusted).
///
/// One FFmpeg probe decodes at most [probeLimit] of the input to 16 kHz
/// stereo PCM; the stats reader measures it; the policy decides; the probe
/// file is deleted. Every failure falls back to the unchanged production
/// average with reason `probe_failed` — the probe is evidence for the run,
/// never a new way for the run to fail.
class AsrStereoDownmixProbe {
  AsrStereoDownmixProbe({
    AsrProcessSupervisor? processSupervisor,
    PcmWavChannelStatsReader statsReader = const PcmWavChannelStatsReader(),
    this.probeLimit = const Duration(minutes: 10),
  }) : _processSupervisor = processSupervisor ?? AsrProcessSupervisor(),
       _statsReader = statsReader;

  /// Decoding this much audio is enough to measure any song and keeps the
  /// probe cheap on audiobooks and hour-long mixes.
  final Duration probeLimit;

  final AsrProcessSupervisor _processSupervisor;
  final PcmWavChannelStatsReader _statsReader;

  /// A [StereoDownmixDecision] for [inputPath], or the unchanged average
  /// when the input cannot be measured.
  Future<StereoDownmixDecision> decide({
    required String ffmpegExecutable,
    required String inputPath,
    required String workDirectory,
  }) async {
    final probeWav = '$workDirectory${Platform.pathSeparator}downmix_probe.wav';
    final probeFile = File(probeWav);
    try {
      final result = await _processSupervisor.run(
        ffmpegExecutable,
        [
          '-nostdin',
          '-hide_banner',
          '-loglevel',
          'error',
          '-y',
          '-i',
          inputPath,
          '-t',
          (probeLimit.inMilliseconds / 1000).toStringAsFixed(3),
          '-vn',
          '-ar',
          AsrAudioNormalization.sampleRateHz.toString(),
          '-ac',
          '2',
          '-c:a',
          AsrAudioNormalization.sampleFormat,
          probeWav,
        ],
        timeout: await AsrProcessTimeoutPolicy.ffmpegPreprocessingForFile(
          inputPath,
        ),
        operation: 'FFmpeg 立体声声道检测',
      );
      if (result.exitCode != 0 || !await probeFile.exists()) {
        return const StereoDownmixDecision(
          mode: StereoDownmixMode.average,
          reason: 'probe_failed',
        );
      }
      final stats = await _statsReader.read(probeWav);
      return const StereoDownmixPolicy().decide(stats.toStereoStats());
    } on Object {
      // Measurement problems must not block recognition: the production
      // downmix is always a valid choice, only sometimes a worse one.
      return const StereoDownmixDecision(
        mode: StereoDownmixMode.average,
        reason: 'probe_failed',
      );
    } finally {
      try {
        if (await probeFile.exists()) await probeFile.delete();
      } on FileSystemException {
        // A leftover probe WAV is disk space only; the run is unaffected.
      }
    }
  }
}
