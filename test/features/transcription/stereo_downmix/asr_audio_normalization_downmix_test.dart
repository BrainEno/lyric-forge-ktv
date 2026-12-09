import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/asr_audio_normalization.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/models/stereo_downmix.dart';

void main() {
  group('AsrAudioNormalization.ffmpegArguments', () {
    test('the average keeps the historical arguments byte for byte', () {
      expect(
        AsrAudioNormalization.ffmpegArguments(
          inputPath: 'in.wav',
          outputPath: 'out.wav',
        ),
        [
          '-y',
          '-i',
          'in.wav',
          '-vn',
          '-ar',
          '16000',
          '-ac',
          '1',
          '-c:a',
          'pcm_s16le',
          'out.wav',
        ],
      );
    });

    test('an explicit average matches the default exactly', () {
      expect(
        AsrAudioNormalization.ffmpegArguments(
          inputPath: 'in.wav',
          outputPath: 'out.wav',
          downmix: StereoDownmixMode.average,
        ),
        AsrAudioNormalization.ffmpegArguments(
          inputPath: 'in.wav',
          outputPath: 'out.wav',
        ),
      );
    });

    test('channel picks add a pan filter and keep the ASR contract', () {
      final left = AsrAudioNormalization.ffmpegArguments(
        inputPath: 'in.wav',
        outputPath: 'out.wav',
        downmix: StereoDownmixMode.left,
      );
      expect(left, containsAllInOrder(['-af', 'pan=mono|c0=1.0*c0']));
      expect(left, containsAllInOrder(['-ar', '16000', '-ac', '1']));
      expect(left, contains('-c:a'));
      expect(left, contains('pcm_s16le'));

      final right = AsrAudioNormalization.ffmpegArguments(
        inputPath: 'in.wav',
        outputPath: 'out.wav',
        downmix: StereoDownmixMode.right,
      );
      expect(right, contains('pan=mono|c0=1.0*c1'));
      expect(right, isNot(contains('pan=mono|c0=1.0*c0')));
    });
  });

  group('AsrAudioNormalization.chunkArguments', () {
    test('the default keeps the historical chunk arguments', () {
      expect(
        AsrAudioNormalization.chunkArguments(
          inputPath: 'in.wav',
          outputPath: 'chunk.wav',
          start: const Duration(seconds: 8),
          duration: const Duration(minutes: 20),
        ),
        [
          '-y',
          '-ss',
          '8.000',
          '-i',
          'in.wav',
          '-t',
          '1200.000',
          '-vn',
          '-ar',
          '16000',
          '-ac',
          '1',
          '-c:a',
          'pcm_s16le',
          'chunk.wav',
        ],
      );
    });

    test('a measured downmix reaches the chunk cut too', () {
      final arguments = AsrAudioNormalization.chunkArguments(
        inputPath: 'in.wav',
        outputPath: 'chunk.wav',
        start: Duration.zero,
        duration: const Duration(seconds: 20),
        downmix: StereoDownmixMode.right,
      );
      expect(arguments, contains('pan=mono|c0=1.0*c1'));
    });
  });
}
