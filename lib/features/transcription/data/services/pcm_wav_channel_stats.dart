import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../domain/models/stereo_downmix.dart';

/// Channel-level measurements of a 16-bit PCM WAV file.
class PcmWavChannelStats {
  const PcmWavChannelStats({
    required this.sampleRate,
    required this.channels,
    required this.frames,
    required this.channelRms,
    required this.channelPeak,
    required this.midRms,
    required this.energyRms,
    required this.correlation,
  });

  final int sampleRate;
  final int channels;
  final int frames;

  /// Linear RMS per channel, 0–1 full scale.
  final List<double> channelRms;

  /// Absolute peak per channel, 0–1 full scale.
  final List<double> channelPeak;

  /// RMS of the channel average `(L + R) / 2` (mono for >2 channels is not
  /// supported; see the reader).
  final double midRms;

  /// `sqrt(mean of per-channel variances)` — the signal the channels hold
  /// regardless of their phase relationship.
  final double energyRms;

  /// Pearson correlation between the two channels (1 for mono).
  final double correlation;

  Duration get duration => Duration(
    microseconds: frames <= 0 || sampleRate <= 0
        ? 0
        : (frames * 1000000 / sampleRate).round(),
  );

  /// Overall loudness for gain and silence checks: the energy RMS across all
  /// channels, matching `report.cpp` of the native separator.
  double get loudness => energyRms;

  double get peak =>
      channelPeak.isEmpty ? 0 : channelPeak.reduce((a, b) => a > b ? a : b);

  StereoChannelStats toStereoStats() {
    if (channels < 2) {
      return StereoChannelStats.mono(energyRms);
    }
    return StereoChannelStats(
      rmsLeft: channelRms[0],
      rmsRight: channelRms[1],
      midRms: midRms,
      energyRms: energyRms,
      correlation: correlation,
    );
  }
}

/// Reads channel statistics of a PCM WAV in bounded chunks (D-044's reader
/// covers loudness envelopes; this one answers "is this audio sane": levels,
/// peaks, phase relationship between channels).
///
/// Accepts 8/16/32-bit integer PCM and WAVE_FORMAT_EXTENSIBLE wrappers, mono
/// or stereo, the shapes FFmpeg and `lyricforge-separator` actually write.
/// Anything else is rejected with a [FormatException] so callers can treat
/// "unmeasurable" as its own diagnostic instead of trusting a zero.
class PcmWavChannelStatsReader {
  const PcmWavChannelStatsReader({this.chunkBytes = 1 << 20});

  final int chunkBytes;

  Future<PcmWavChannelStats> read(String path) async {
    final file = await File(path).open();
    try {
      final length = await file.length();
      final format = await _readFormat(file, length);
      return await _measure(file, format);
    } finally {
      await file.close();
    }
  }

  Future<PcmWavChannelStats> _measure(
    RandomAccessFile file,
    _WavFormat format,
  ) async {
    final channels = format.channels;
    final sums = List<double>.filled(channels, 0);
    final squares = List<double>.filled(channels, 0);
    final peaks = List<double>.filled(channels, 0);
    var midSumSquares = 0.0;
    var frames = 0;
    // Correlation accumulators on raw (uncentered) samples are corrected at
    // the end via the running means; keep the raw cross moments here.
    var leftMoment = 0.0;
    var rightMoment = 0.0;
    var leftSquareMoment = 0.0;
    var rightSquareMoment = 0.0;
    var crossMoment = 0.0;

    final block = format.blockAlign;
    final readSize = math.max(block, chunkBytes - chunkBytes % block);
    var remaining = format.dataBytes - format.dataBytes % block;
    // One reusable slot per channel: a song has millions of frames and a
    // per-frame allocation would only churn the garbage collector.
    final samples = Float64List(channels);
    await file.setPosition(format.dataOffset);
    while (remaining > 0) {
      final bytes = await file.read(math.min(readSize, remaining));
      if (bytes.isEmpty) break;
      final usable = bytes.length - bytes.length % block;
      remaining -= bytes.length;
      final data = ByteData.sublistView(bytes);
      for (var offset = 0; offset < usable; offset += block) {
        for (var channel = 0; channel < channels; channel++) {
          final sample = _decodeSample(
            data,
            offset + channel * format.bytesPerSample,
            format,
          );
          samples[channel] = sample;
          sums[channel] += sample;
          squares[channel] += sample * sample;
          final magnitude = sample.abs();
          if (magnitude > peaks[channel]) peaks[channel] = magnitude;
        }
        final mid = channels >= 2 ? (samples[0] + samples[1]) / 2 : samples[0];
        midSumSquares += mid * mid;
        if (channels >= 2) {
          leftMoment += samples[0];
          rightMoment += samples[1];
          leftSquareMoment += samples[0] * samples[0];
          rightSquareMoment += samples[1] * samples[1];
          crossMoment += samples[0] * samples[1];
        }
        frames++;
      }
      if (usable != bytes.length) break;
    }

    if (frames == 0) {
      throw const FormatException('WAV file has no complete frames');
    }
    final channelRms = [
      for (var channel = 0; channel < channels; channel++)
        math.sqrt(squares[channel] / frames),
    ];
    final energyRms = math.sqrt(
      squares.fold<double>(0, (sum, value) => sum + value) /
          (frames * channels),
    );
    var correlation = 1.0;
    if (channels >= 2) {
      final varianceLeft = leftSquareMoment - leftMoment * leftMoment / frames;
      final varianceRight =
          rightSquareMoment - rightMoment * rightMoment / frames;
      final covariance = crossMoment - leftMoment * rightMoment / frames;
      final denominator = math.sqrt(varianceLeft * varianceRight);
      // A channel without variance cannot show phase cancellation; keep 1.
      correlation = denominator <= 0
          ? 1.0
          : (covariance / denominator).clamp(-1.0, 1.0).toDouble();
    }
    return PcmWavChannelStats(
      sampleRate: format.sampleRate,
      channels: channels,
      frames: frames,
      channelRms: List.unmodifiable(channelRms),
      channelPeak: List.unmodifiable(peaks),
      midRms: math.sqrt(midSumSquares / frames),
      energyRms: energyRms,
      correlation: correlation,
    );
  }

  static double _decodeSample(ByteData data, int offset, _WavFormat format) {
    switch (format.bitsPerSample) {
      case 8:
        return (data.getUint8(offset) - 128) / 128.0;
      case 16:
        return data.getInt16(offset, Endian.little) / 32768.0;
      case 32:
        return data.getInt32(offset, Endian.little) / 2147483648.0;
      default:
        throw FormatException(
          'Unsupported PCM width ${format.bitsPerSample} bit',
        );
    }
  }

  Future<_WavFormat> _readFormat(RandomAccessFile file, int length) async {
    final header = await file.read(12);
    if (header.length < 12 ||
        _tag(header, 0) != 'RIFF' ||
        _tag(header, 8) != 'WAVE') {
      throw const FormatException('Not a RIFF/WAVE file');
    }
    var position = 12;
    _WavFormat? format;
    while (position + 8 <= length) {
      await file.setPosition(position);
      final chunk = await file.read(8);
      if (chunk.length < 8) break;
      final id = _tag(chunk, 0);
      final size = ByteData.sublistView(chunk).getUint32(4, Endian.little);
      final body = position + 8;
      if (id == 'fmt ') {
        if (size < 16) throw const FormatException('Truncated fmt chunk');
        final fmt = ByteData.sublistView(await file.read(math.min(size, 40)));
        var code = fmt.getUint16(0, Endian.little);
        if (code == _extensible && fmt.lengthInBytes >= 26) {
          code = fmt.getUint16(24, Endian.little);
        }
        final channels = fmt.getUint16(2, Endian.little);
        final sampleRate = fmt.getUint32(4, Endian.little);
        final blockAlign = fmt.getUint16(12, Endian.little);
        final bits = fmt.getUint16(14, Endian.little);
        final bytesPerSample = bits ~/ 8;
        if (code != _pcm) {
          throw FormatException('Unsupported WAV encoding $code');
        }
        if (bits != 8 && bits != 16 && bits != 32) {
          throw FormatException('Unsupported PCM width $bits bit');
        }
        if (channels == 0 ||
            sampleRate == 0 ||
            blockAlign != channels * bytesPerSample) {
          throw const FormatException('Inconsistent WAV format');
        }
        format = _WavFormat(
          channels: channels,
          sampleRate: sampleRate,
          blockAlign: blockAlign,
          bitsPerSample: bits,
        );
      } else if (id == 'data') {
        if (format == null) {
          throw const FormatException('WAV data before its format');
        }
        // Streamed writers leave the size 0 or 0xFFFFFFFF; trust the file.
        final available = length - body;
        final bytes = size == 0 || size == 0xFFFFFFFF || size > available
            ? available
            : size;
        return format.withData(body, bytes);
      }
      position = body + size + size % 2;
    }
    throw const FormatException('WAV file has no data chunk');
  }

  static String _tag(Uint8List bytes, int offset) =>
      String.fromCharCodes(bytes, offset, offset + 4);

  static const int _pcm = 1;
  static const int _extensible = 0xFFFE;
}

class _WavFormat {
  final int channels;
  final int sampleRate;
  final int blockAlign;
  final int bitsPerSample;
  final int dataOffset;
  final int dataBytes;

  const _WavFormat({
    required this.channels,
    required this.sampleRate,
    required this.blockAlign,
    required this.bitsPerSample,
    this.dataOffset = 0,
    this.dataBytes = 0,
  });

  int get bytesPerSample => bitsPerSample ~/ 8;

  _WavFormat withData(int offset, int bytes) => _WavFormat(
    channels: channels,
    sampleRate: sampleRate,
    blockAlign: blockAlign,
    bitsPerSample: bitsPerSample,
    dataOffset: offset,
    dataBytes: bytes,
  );
}
