import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/transcription/data/services/managed_asr_runtime_manager.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/models/transcription_models.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/services/asr_runtime_manager.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/services/transcription_profile_resolver.dart';

const _intelMac = TranscriptionProfilePreference.intelMacHighQuality;

/// Test double for the profile resolver. Returns the profile it was built
/// with. It can also hold `resolve` open so a test can observe the install
/// lock while an install is in flight.
class _FakeProfileResolver implements TranscriptionProfileResolver {
  _FakeProfileResolver(this.profile, {this.gate});

  final TranscriptionProfilePreference profile;
  final Completer<void>? gate;
  int resolveCount = 0;

  static const _hardware = TranscriptionHardwareInfo(
    operatingSystem: 'test',
    architecture: 'test',
  );

  @override
  Future<TranscriptionHardwareInfo> detectHardware() async => _hardware;

  @override
  Future<ResolvedTranscriptionProfile> resolve(
    TranscriptionConfig config,
  ) async {
    resolveCount++;
    await gate?.future;
    return ResolvedTranscriptionProfile(
      profile: profile,
      label: 'test',
      description: 'test',
      hardware: _hardware,
      config: config,
    );
  }
}

AsrRuntimeComponentStatus _componentOf(
  AsrRuntimeStatus status,
  AsrRuntimeComponent component,
) {
  return status.components.firstWhere((c) => c.component == component);
}

void main() {
  late Directory root;
  late ManagedAsrRuntimeManager manager;

  // Whisper runtime file name follows the platform, mirroring production.
  final whisperName = Platform.isWindows ? 'whisper-cli.exe' : 'whisper-cli';

  // Mirrors the production `_join` layout for managed paths.
  String managed(List<String> parts) {
    return [root.path, ...parts].join(Platform.pathSeparator);
  }

  // A path-like value that never exists, so lookups cannot fall back to PATH.
  const missingWhisper = '/nonexistent-asr-test/whisper-cli';
  const missingModel = '/nonexistent-asr-test/ggml-large-v3.bin';

  TranscriptionConfig whisperOnlyConfig({
    String whisper = missingWhisper,
    String modelPath = missingModel,
  }) {
    return TranscriptionConfig(
      mode: TranscriptionMode.whisperOnly,
      profilePreference: TranscriptionProfilePreference.intelMacHighQuality,
      whisperExecutable: whisper,
      modelPath: modelPath,
    );
  }

  ManagedAsrRuntimeManager build(_FakeProfileResolver resolver) {
    return ManagedAsrRuntimeManager(
      profileResolver: resolver,
      managedRootResolver: () async => root,
    );
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('asr_runtime_char_');
  });

  tearDown(() async {
    await manager.dispose();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test(
    'inspect reports the managed root and no model when empty',
    () async {
      manager = build(_FakeProfileResolver(_intelMac));

      final status = await manager.inspect(whisperOnlyConfig());

      expect(status.managedRoot, root.path);
      final model = _componentOf(status, AsrRuntimeComponent.whisperModel);
      expect(model.state, AsrRuntimeComponentState.missing);
      expect(model.resolvedPath, isNull);
    },
  );

  test(
    'inspect finds whisper in the managed bundle when config is missing',
    () async {
      final runtimePath = managed(['bundle', 'bin', whisperName]);
      final runtimePathFile = File(runtimePath);
      runtimePathFile.createSync(recursive: true);
      runtimePathFile.writeAsBytesSync([0]);
      manager = build(_FakeProfileResolver(_intelMac));

      final status = await manager.inspect(whisperOnlyConfig());

      final engine = _componentOf(status, AsrRuntimeComponent.whisperRuntime);
      expect(engine.state, AsrRuntimeComponentState.ready);
      expect(engine.resolvedPath, runtimePath);
    },
  );

  test(
    'inspect rejects an undersized whisper model even if the file exists',
    () async {
      final modelPath = managed(['models', 'whisper', 'ggml-large-v3.bin']);
      final modelPathFile = File(modelPath);
      modelPathFile.createSync(recursive: true);
      modelPathFile.writeAsBytesSync([1, 2, 3]);
      manager = build(_FakeProfileResolver(_intelMac));

      final status = await manager.inspect(whisperOnlyConfig());

      final model = _componentOf(status, AsrRuntimeComponent.whisperModel);
      // The size gate rejects anything at or under 2 GiB, so a tiny file must
      // never be reported as a usable model.
      expect(model.state, AsrRuntimeComponentState.missing);
      expect(model.resolvedPath, isNull);
    },
  );

  test(
    'repair points the model at the managed copy when config is missing',
    () async {
      final modelPath = managed(['models', 'whisper', 'ggml-large-v3.bin']);
      final modelPathFile = File(modelPath);
      modelPathFile.createSync(recursive: true);
      modelPathFile.writeAsBytesSync([0]);
      manager = build(_FakeProfileResolver(_intelMac));

      final repaired = await manager.repair(whisperOnlyConfig());

      expect(repaired.modelPath, modelPath);
    },
  );

  test(
    'repair keeps a configured model path that already exists',
    () async {
      final configuredPath = '${root.path}${Platform.pathSeparator}mine.bin';
      final configured = File(configuredPath);
      configured.writeAsBytesSync([0]);
      manager = build(_FakeProfileResolver(_intelMac));

      final repaired = await manager.repair(
        whisperOnlyConfig(modelPath: configured.path),
      );

      expect(repaired.modelPath, configured.path);
    },
  );

  test(
    'repair leaves configured paths unchanged when nothing is managed',
    () async {
      manager = build(_FakeProfileResolver(_intelMac));
      final config = whisperOnlyConfig();

      final repaired = await manager.repair(config);

      expect(repaired.modelPath, config.modelPath);
      expect(repaired.whisperExecutable, config.whisperExecutable);
    },
  );

  test(
    'installRecommended refuses custom profiles before any download',
    () async {
      manager = build(
        _FakeProfileResolver(TranscriptionProfilePreference.custom),
      );

      await expectLater(
        manager.installRecommended(whisperOnlyConfig()),
        throwsA(isA<TranscriptionException>()),
      );
    },
  );

  test(
    'a concurrent install is rejected and the lock is released after',
    () async {
      final gate = Completer<void>();
      final resolver = _FakeProfileResolver(
        TranscriptionProfilePreference.custom,
        gate: gate,
      );
      manager = build(resolver);
      final config = whisperOnlyConfig();

      // Holds the first install open inside profile resolution.
      final first = manager.installRecommended(config);
      final firstOutcome = expectLater(
        first,
        throwsA(isA<TranscriptionException>()),
      );

      await expectLater(
        manager.installRecommended(config),
        throwsA(
          isA<TranscriptionException>().having(
            (e) => e.message,
            'message',
            contains('正在安装'),
          ),
        ),
      );

      gate.complete();
      await firstOutcome;

      // Once the first install ends, the lock is free again: the next call
      // reaches profile validation instead of the in-flight rejection.
      await expectLater(
        manager.installRecommended(config),
        throwsA(
          isA<TranscriptionException>().having(
            (e) => e.message,
            'message',
            isNot(contains('正在安装')),
          ),
        ),
      );
      expect(resolver.resolveCount, 2);
    },
  );

  test(
    'cancel is a no-op when no install is running',
    () async {
      manager = build(_FakeProfileResolver(_intelMac));

      await expectLater(manager.cancel(), completes);
    },
  );

  test(
    'dispose closes the progress stream',
    () async {
      manager = build(_FakeProfileResolver(_intelMac));

      final done = expectLater(manager.progressStream, emitsDone);
      await manager.dispose();
      await done;
    },
  );
}
