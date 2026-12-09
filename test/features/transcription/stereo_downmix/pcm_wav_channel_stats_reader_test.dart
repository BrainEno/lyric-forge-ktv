import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/pcm_wav_channel_stats.dart';

import '../vocal_check/wav_fixture.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('channel-stats-');
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  Int16List interleave(List<List<double>> perChannel) {
    final frames = perChannel.first.length;
    final samples = Int16List(frames * perChannel.length);
    for (var frame = 0; frame < frames; frame++) {
      for (var channel = 0; channel < perChannel.length; channel++) {
        final value = perChannel[channel][frame];
        final target = frame * perChannel.length + channel;
        samples[target] = (value * 32767).round();
      }
    }
    return samples;
  }

  List<double> tone(double amplitude) => [
    for (var i = 0; i < 800; i++)
      amplitude * math.sin(2 * math.pi * 4 * i / 800),
  ];

  Future<PcmWavChannelStats> read(Int16List samples, {int channels = 2}) async {
    final file = File('${root.path}/fixture.wav');
    await file.writeAsBytes(
      wavBytes(samples, sampleRate: 8000, channels: channels),
    );
    return const PcmWavChannelStatsReader().read(file.path);
  }

  test('anti-phase stereo reads as cancellation, not silence', () async {
    // L = −R: the channel average reads zero while the channels hold full
    // energy — the measurement the downmix policy must act on.
    final signal = tone(0.5);
    final stats = await read(
      interleave([
        signal,
        [for (final v in signal) -v],
      ]),
    );
    expect(stats.channels, 2);
    expect(stats.frames, 800);
    expect(stats.midRms, lessThan(0.01));
    expect(stats.energyRms, greaterThan(0.3));
    expect(stats.correlation, lessThan(-0.99));
    expect(stats.toStereoStats().midRetention, lessThan(0.1));
  });

  test('identical channels measure as fully correlated', () async {
    final signal = tone(0.5);
    final stats = await read(interleave([signal, signal]));
    expect(stats.correlation, closeTo(1, 1e-6));
    expect(stats.midRms, closeTo(stats.energyRms, 1e-6));
    // A sine at amplitude 0.5 has an RMS of 0.5 / sqrt(2).
    expect(stats.channelRms[0], closeTo(0.5 / math.sqrt2, 0.01));
  });

  test('mono input is measured as its own energy', () async {
    final stats = await read(interleave([tone(0.5)]), channels: 1);
    expect(stats.channels, 1);
    expect(stats.correlation, 1);
    expect(stats.energyRms, closeTo(stats.midRms, 1e-9));
    expect(stats.toStereoStats().correlation, 1);
  });

  test('peaks and duration come from the file itself', () async {
    final stats = await read(
      interleave([
        [1.0, -1.0, 0.5, 0.0],
        [0.0, 0.25, -0.5, 0.0],
      ]),
    );
    expect(stats.peak, closeTo(1, 1e-3));
    expect(stats.frames, 4);
    // 4 frames at 8 kHz is 500 µs.
    expect(stats.duration.inMicroseconds, 500);
  });

  test('garbage bytes are rejected, not measured as silence', () async {
    final file = File('${root.path}/junk.wav');
    await file.writeAsBytes(List<int>.filled(500, 2));
    await expectLater(
      const PcmWavChannelStatsReader().read(file.path),
      throwsA(isA<FormatException>()),
    );
  });

  test('float WAV is rejected with a format error', () async {
    final file = File('${root.path}/float.wav');
    final body = BytesBuilder()
      ..add('RIFF'.codeUnits)
      ..add(_u32(36 + 8))
      ..add('WAVEfmt '.codeUnits)
      ..add(_u32(16))
      ..add(_u16(3))
      ..add(_u16(1))
      ..add(_u32(8000))
      ..add(_u32(32000))
      ..add(_u16(4))
      ..add(_u16(32))
      ..add('data'.codeUnits)
      ..add(_u32(8))
      ..add(List<int>.filled(8, 0));
    await file.writeAsBytes(body.toBytes());
    await expectLater(
      const PcmWavChannelStatsReader().read(file.path),
      throwsA(isA<FormatException>()),
    );
  });
}

List<int> _u16(int value) => [value & 0xFF, (value >> 8) & 0xFF];

List<int> _u32(int value) => [
  value & 0xFF,
  (value >> 8) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 24) & 0xFF,
];
