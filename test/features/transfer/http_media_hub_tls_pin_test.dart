import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/transfer/data/services/http_media_hub_client_service.dart';
import 'package:lyric_forge_ktv/features/transfer/data/services/http_media_hub_service.dart';
import 'package:lyric_forge_ktv/features/transfer/data/services/media_hub_tls_identity_store.dart';
import 'package:lyric_forge_ktv/features/transfer/domain/models/media_hub_connection.dart';
import 'package:lyric_forge_ktv/features/transfer/domain/models/shared_audio_track.dart';

void main() {
  late Directory temp;
  final hubs = <HttpMediaHubService>[];

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('elysium-media-hub-pin-');
  });

  tearDown(() async {
    for (final hub in hubs) {
      await hub.stopSharing();
    }
    hubs.clear();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<MediaHubConnection> startDesktop(String name) async {
    // Each desktop gets its own TLS identity, so each has its own fingerprint.
    final root = Directory('${temp.path}${Platform.pathSeparator}$name');
    final audio = File('${root.path}${Platform.pathSeparator}song.mp3');
    await audio.create(recursive: true);
    await audio.writeAsBytes(const [1, 2, 3]);
    final hub = HttpMediaHubService(
      tlsIdentityStore: MediaHubTlsIdentityStore(
        rootDirectory: Directory('${root.path}${Platform.pathSeparator}tls'),
      ),
    );
    hubs.add(hub);
    final session = await hub.startSharing([
      SharedAudioTrack(
        id: 'track-1',
        title: 'Song',
        localPath: audio.path,
        format: 'mp3',
        byteLength: 3,
      ),
    ]);
    return MediaHubConnection(
      host: InternetAddress.loopbackIPv4.address,
      port: session.port,
      token: session.token,
      tlsFingerprint: session.tlsFingerprint,
    );
  }

  test('concurrent connections keep the TLS pin of each desktop', () async {
    final first = await startDesktop('first');
    final second = await startDesktop('second');
    expect(first.tlsFingerprint, isNot(second.tlsFingerprint));

    final client = HttpMediaHubClientService();

    // Both connections begin before either handshake completes. With a single
    // shared pin, the first handshake would be checked against the second
    // desktop's fingerprint and fail.
    await Future.wait([client.connectTo(first), client.connectTo(second)]);
  });
}
