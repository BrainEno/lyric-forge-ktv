import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/models/transcription_queue_models.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/services/asr_download_connection_checker.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/services/asr_managed_storage_service.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/services/asr_runtime_manager.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/services/asr_storage_preflight_service.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/services/batch_transcription_queue.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/services/transcription_profile_resolver.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/services/transcription_settings_store.dart';
import 'package:lyric_forge_ktv/features/transcription/presentation/transcription_screen_dependencies.dart';
import 'package:lyric_forge_ktv/features/transcription/presentation/widgets/transcription_queue_panel.dart';

void main() {
  testWidgets('completed row centres its status and close button', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1366, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pumpPanel(tester, _Queue(_snapshot(_completedItems(1))));

    final list = find.byType(ListView);
    final status = tester.getCenter(find.text('完成'));
    final close = tester.getCenter(
      find.descendant(of: list, matching: find.byIcon(Icons.close_rounded)),
    );
    final leading = tester.getCenter(
      find.descendant(of: list, matching: find.byIcon(Icons.check_rounded)),
    );

    expect(status.dy, closeTo(close.dy, 1));
    expect(leading.dy, closeTo(close.dy, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('all-complete queue reports completion, not waiting', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1366, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pumpPanel(tester, _Queue(_snapshot(_completedItems(2))));

    expect(find.text('已完成'), findsOneWidget);
    expect(find.text('等待中'), findsNothing);
    expect(find.text('全部 2 首歌曲已解析完成'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

List<TranscriptionQueueItem> _completedItems(int count) {
  return [
    for (var i = 0; i < count; i++)
      TranscriptionQueueItem(
        id: 'done-$i',
        sourcePath: 'song-$i.wav',
        projectName: 'song-$i',
        status: TranscriptionQueueItemStatus.completed,
        progress: 1,
        message: '歌词识别完成',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
  ];
}

TranscriptionQueueSnapshot _snapshot(List<TranscriptionQueueItem> items) {
  return TranscriptionQueueSnapshot(
    items: items,
    isPaused: false,
    isProcessing: false,
  );
}

Future<void> _pumpPanel(WidgetTester tester, _Queue queue) {
  return tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: TranscriptionQueuePanel(
            queue: queue,
            setupDependencies: AsrRuntimeSetupDependencies(
              asrRuntimeManager: _Runtime(),
              asrStoragePreflightService: _StoragePreflight(),
              asrManagedStorageService: _Storage(),
              transcriptionSettingsStore: _Settings(),
              configDialogDependencies: TranscriptionConfigDialogDependencies(
                profileResolver: _Profiles(),
                downloadConnectionChecker: _Checker(),
                downloadProxyStore: _Proxy(),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Queue implements BatchTranscriptionQueue {
  _Queue(this._snapshot);

  final TranscriptionQueueSnapshot _snapshot;

  @override
  Stream<TranscriptionQueueSnapshot> get snapshots => const Stream.empty();

  @override
  TranscriptionQueueSnapshot get current => _snapshot;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// The panel only reaches these collaborators through dialogs that these
// tests never open, so each fake throws if it is ever actually used.
class _Runtime implements AsrRuntimeManager {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StoragePreflight implements AsrStoragePreflightService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Storage implements AsrManagedStorageService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Settings implements TranscriptionSettingsStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Profiles implements TranscriptionProfileResolver {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Checker implements AsrDownloadConnectionChecker {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Proxy implements TranscriptionDownloadProxyStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
