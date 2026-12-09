import '../../domain/models/stereo_downmix.dart';

/// Canonical FFmpeg arguments for the audio supplied to local ASR engines.
///
/// Keep this shared by Qwen and Whisper so their input normalization cannot
/// silently drift when either adapter is changed.
class AsrAudioNormalization {
  AsrAudioNormalization._();

  static const int sampleRateHz = 16000;
  static const int channelCount = 1;
  static const String sampleFormat = 'pcm_s16le';

  /// [downmix] defaults to [StereoDownmixMode.average], whose arguments are
  /// exactly FFmpeg's `-ac 1` rematrix — byte-compatible with every earlier
  /// run. The other modes add a `pan` filter and are chosen only from a
  /// measurement (see `AsrStereoDownmixProbe`), never guessed.
  static List<String> ffmpegArguments({
    required String inputPath,
    required String outputPath,
    StereoDownmixMode downmix = StereoDownmixMode.average,
  }) {
    return ['-y', '-i', inputPath, ..._audioOutputOptions(downmix), outputPath];
  }

  static List<String> chunkArguments({
    required String inputPath,
    required String outputPath,
    required Duration start,
    required Duration duration,
    StereoDownmixMode downmix = StereoDownmixMode.average,
  }) {
    return [
      '-y',
      '-ss',
      _seconds(start),
      '-i',
      inputPath,
      '-t',
      _seconds(duration),
      ..._audioOutputOptions(downmix),
      outputPath,
    ];
  }

  static List<String> _audioOutputOptions(StereoDownmixMode downmix) => [
    '-vn',
    // average keeps no filter at all: `-ac 1` alone is the historical
    // contract and changing it would change every normalised byte.
    if (downmix != StereoDownmixMode.average) ...[
      '-af',
      switch (downmix) {
        StereoDownmixMode.left => 'pan=mono|c0=1.0*c0',
        StereoDownmixMode.right => 'pan=mono|c0=1.0*c1',
        StereoDownmixMode.average => '',
      },
    ],
    '-ar',
    sampleRateHz.toString(),
    '-ac',
    channelCount.toString(),
    '-c:a',
    sampleFormat,
  ];

  static String _seconds(Duration value) =>
      (value.inMilliseconds / 1000).toStringAsFixed(3);
}
