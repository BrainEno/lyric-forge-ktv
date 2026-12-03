import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/transfer/data/services/http_media_hub_service.dart';
import 'package:lyric_forge_ktv/features/transfer/data/services/media_hub_tls_identity_store.dart';
import 'package:lyric_forge_ktv/features/transfer/domain/models/shared_audio_track.dart';

void main() {
  late Directory temp;
  late HttpMediaHubService service;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('elysium-media-hub-life-');
    service = HttpMediaHubService(
      tlsIdentityStore: MediaHubTlsIdentityStore(
        rootDirectory: Directory('${temp.path}${Platform.pathSeparator}tls'),
      ),
    );
  });

  tearDown(() async {
    await service.stopSharing();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('overlapping startSharing calls leave one running session', () async {
    final audio = File('${temp.path}${Platform.pathSeparator}song.mp3');
    await audio.writeAsBytes(const [1, 2, 3, 4]);
    final tracks = [
      SharedAudioTrack(
        id: 'track-1',
        title: 'Song',
        localPath: audio.path,
        format: 'mp3',
        byteLength: 4,
      ),
    ];

    final sessions = await Future.wait([
      service.startSharing(tracks),
      service.startSharing(tracks),
    ]);

    expect(service.isRunning, isTrue);
    expect(service.currentSession?.token, sessions.last.token);

    await service.stopSharing();
    expect(service.isRunning, isFalse);
    // Every server from every overlapping start must be closed, not only the
    // one referenced by the final session.
    for (final session in sessions) {
      await expectLater(
        Socket.connect(InternetAddress.loopbackIPv4, session.port),
        throwsA(isA<SocketException>()),
      );
    }
  });
}
