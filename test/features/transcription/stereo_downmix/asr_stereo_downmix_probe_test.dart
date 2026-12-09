import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/asr_process_supervisor.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/asr_stereo_downmix_probe.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/models/stereo_downmix.dart';

import '../vocal_check/wav_fixture.dart';

class _FakeProcess implements Process {
  final _stdout = StreamController<List<int>>();
  final _stderr = StreamController<List<int>>();
  final _exit = Completer<int>();

  void finish(int code) {
    if (_exit.isCompleted) return;
    unawaited(_stdout.close());
    unawaited(_stderr.close());
    _exit.complete(code);
  }

  @override
  Stream<List<int>> get stdout => _stdout.stream;
  @override
  Stream<List<int>> get stderr => _stderr.stream;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  int get pid => 4242;
  @override
  IOSink get stdin => throw UnsupportedError('stdin is not used');
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    finish(-1);
    return true;
  }
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('downmix-probe-');
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  Int16List antiPhaseSamples() {
    const frames = 800;
    final samples = Int16List(frames * 2);
    for (var i = 0; i < frames; i++) {
      final value = (0.5 * math.sin(2 * math.pi * 4 * i / frames) * 32767)
          .round();
      samples[i * 2] = value;
      samples[i * 2 + 1] = -value;
    }
    return samples;
  }

  AsrStereoDownmixProbe probeWriting(
    Future<void> Function(List<String> arguments) onRun,
  ) {
    final supervisor = AsrProcessSupervisor(
      startProcess: (executable, arguments) async {
        await onRun(arguments);
        final process = _FakeProcess();
        Timer.run(() => process.finish(0));
        return process;
      },
      streamDrainGrace: const Duration(milliseconds: 20),
    );
    return AsrStereoDownmixProbe(processSupervisor: supervisor);
  }

  test('a measured anti-phase probe flips the downmix', () async {
    final argumentsSeen = <List<String>>[];
    final probe = probeWriting((arguments) async {
      argumentsSeen.add(arguments);
      final output = File(arguments.last);
      await output.writeAsBytes(
        wavBytes(antiPhaseSamples(), sampleRate: 8000, channels: 2),
      );
    });

    final decision = await probe.decide(
      ffmpegExecutable: 'ffmpeg',
      inputPath: 'song.wav',
      workDirectory: root.path,
    );

    expect(decision.mode, StereoDownmixMode.left);
    expect(decision.reason, 'phase_cancellation');
    expect(decision.stats, isNotNull);
    expect(decision.stats!.correlation, lessThan(-0.99));

    // The probe decoded a bounded stereo window and cleaned up after itself.
    expect(argumentsSeen, hasLength(1));
    expect(argumentsSeen.single, containsAllInOrder(['-i', 'song.wav']));
    expect(argumentsSeen.single, containsAllInOrder(['-ac', '2']));
    final probeFile = File(
      '${root.path}${Platform.pathSeparator}downmix_probe.wav',
    );
    expect(probeFile.existsSync(), isFalse);
  });

  test('unmeasurable probe output keeps the historical average', () async {
    final probe = probeWriting((arguments) async {
      await File(arguments.last).writeAsBytes(List<int>.filled(300, 7));
    });

    final decision = await probe.decide(
      ffmpegExecutable: 'ffmpeg',
      inputPath: 'song.wav',
      workDirectory: root.path,
    );

    expect(decision.mode, StereoDownmixMode.average);
    expect(decision.reason, 'probe_failed');
  });

  test('a failing FFmpeg probe falls back to the average', () async {
    final supervisor = AsrProcessSupervisor(
      startProcess: (executable, arguments) async {
        final process = _FakeProcess();
        Timer.run(() => process.finish(1));
        return process;
      },
      streamDrainGrace: const Duration(milliseconds: 20),
    );
    final probe = AsrStereoDownmixProbe(processSupervisor: supervisor);

    final decision = await probe.decide(
      ffmpegExecutable: 'ffmpeg',
      inputPath: 'song.wav',
      workDirectory: root.path,
    );

    expect(decision.mode, StereoDownmixMode.average);
    expect(decision.reason, 'probe_failed');
  });

  test('a mono probe measures as correlated and keeps the average', () async {
    final probe = probeWriting((arguments) async {
      final output = File(arguments.last);
      await output.writeAsBytes(
        wavBytes(
          Int16List.fromList([1000, 2000, -1000, 0, 500, -500]),
          sampleRate: 8000,
          channels: 1,
        ),
      );
    });

    final decision = await probe.decide(
      ffmpegExecutable: 'ffmpeg',
      inputPath: 'song.wav',
      workDirectory: root.path,
    );

    expect(decision.mode, StereoDownmixMode.average);
    expect(decision.reason, 'correlated_stereo');
  });
}
