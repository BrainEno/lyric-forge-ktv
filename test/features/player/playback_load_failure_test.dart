import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/player/data/services/default_playback_session_service.dart';
import 'package:lyric_forge_ktv/features/player/domain/models/playback_state.dart';
import 'package:lyric_forge_ktv/features/player/domain/services/audio_player_service.dart';
import 'package:lyric_forge_ktv/features/player/domain/services/playback_session_service.dart';
import 'package:lyric_forge_ktv/features/project/domain/models/audio_asset.dart';

// When the audio player cannot load a song during navigation, the queue must
// go back to the song that was playing, and the caller must not see an
// unhandled error. Keyboard shortcuts call navigation unawaited.
void main() {
  group('navigation onto an unplayable song', () {
    late _FailingAudioPlayer audio;
    late DefaultPlaybackSessionService session;

    setUp(() {
      audio = _FailingAudioPlayer();
      session = DefaultPlaybackSessionService(audio, random: Random(11));
    });

    tearDown(() async {
      await session.dispose();
      await audio.dispose();
    });

    test(
      'skipNext rolls back to the playing song and keeps playing it',
      () async {
        final items = [_item('a'), _item('b'), _item('c')];
        await session.setQueue(items);
        audio.unplayableIds.add('b');

        await session.skipNext();

        expect(session.currentState.currentIndex, 0);
        expect(session.currentState.currentItem?.id, 'a');
        expect(audio.loadedIds, ['a', 'b', 'a']);
        expect(audio.currentState.isPlaying, isTrue);
      },
    );

    test('playAt keeps the queue position of the song still playing', () async {
      final items = [_item('a'), _item('b'), _item('c')];
      await session.setQueue(items, startIndex: 1);
      audio.unplayableIds.add('c');

      await session.playAt(2);

      expect(session.currentState.currentIndex, 1);
      expect(session.currentState.currentItem?.id, 'b');
      expect(audio.loadedIds.last, 'b');
    });

    test('rollback resumes the previous song at its position', () async {
      final items = [_item('a'), _item('b')];
      await session.setQueue(items);
      await audio.setPosition(const Duration(seconds: 45));
      audio.unplayableIds.add('b');

      await session.skipNext();

      expect(audio.seeks.last, const Duration(seconds: 45));
      expect(session.currentState.currentItem?.id, 'a');
    });

    test(
      'a failed shuffle cycle leaves the queue order and index unchanged',
      () async {
        final items = [_item('a'), _item('b'), _item('c')];
        await session.setQueue(items, startIndex: 2);
        await session.setRepeatMode(PlaybackRepeatMode.all);
        await session.setShuffleEnabled(true);
        // The new cycle never starts with 'c', so its first song is 'a' or
        // 'b'. Both fail, whatever the shuffle produces.
        audio.unplayableIds.addAll(['a', 'b']);

        await session.skipNext();

        expect(
          session.currentState.queue.map((item) => item.id).toList(),
          ['a', 'b', 'c'],
        );
        expect(session.currentState.currentIndex, 2);
        expect(session.currentState.currentItem?.id, 'c');
        expect(audio.loadedIds.last, 'c');
      },
    );
  });
}

PlaybackItem _item(String id) {
  return PlaybackItem(
    id: id,
    title: id.toUpperCase(),
    audioAsset: AudioAsset(
      originalPath: '/tmp/$id.mp3',
      format: 'mp3',
      metadata: {'testId': id},
    ),
  );
}

class _FailingAudioPlayer implements AudioPlayerService {
  final _stateController = StreamController<PlaybackState>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();

  PlaybackState _state = const PlaybackState.idle();
  final List<String> loadedIds = [];
  final List<Duration> seeks = [];
  final Set<String> unplayableIds = {};

  @override
  PlaybackState get currentState => _state;

  @override
  Stream<PlaybackState> get stateStream => _stateController.stream;

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  Stream<Duration?> get durationStream => _durationController.stream;

  @override
  Future<void> loadProjectAudio({
    required AudioAsset audioAsset,
    AudioSourceType preferredSource = AudioSourceType.instrumental,
  }) async {
    final id = audioAsset.metadata['testId'] as String;
    loadedIds.add(id);
    // Like the real player, a failed load leaves the previous state in place
    // and throws.
    if (unplayableIds.contains(id)) {
      throw StateError('cannot decode $id');
    }
    _state = PlaybackState(
      isPlaying: false,
      isBuffering: false,
      isCompleted: false,
      isLoading: false,
      position: Duration.zero,
      duration: const Duration(minutes: 3),
      bufferedPosition: Duration.zero,
      speed: 1,
      volume: 1,
      currentSource: preferredSource,
    );
    _stateController.add(_state);
  }

  Future<void> setPosition(Duration position) async {
    _state = _state.copyWith(position: position, isCompleted: false);
    _positionController.add(position);
    _stateController.add(_state);
  }

  @override
  Future<void> loadAudioUri({
    required Uri uri,
    AudioSourceType source = AudioSourceType.original,
  }) async {}

  @override
  Future<void> play() async {
    _state = _state.copyWith(isPlaying: true, isCompleted: false);
    _stateController.add(_state);
  }

  @override
  Future<void> pause() async {
    _state = _state.copyWith(isPlaying: false);
    _stateController.add(_state);
  }

  @override
  Future<void> stop() async {
    _state = const PlaybackState.idle();
    _stateController.add(_state);
  }

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    _state = _state.copyWith(position: position, isCompleted: false);
    _positionController.add(position);
    _stateController.add(_state);
  }

  @override
  Future<void> switchSource(AudioSourceType source) async {
    _state = _state.copyWith(currentSource: source);
    _stateController.add(_state);
  }

  @override
  Future<void> setSpeed(double speed) async {
    _state = _state.copyWith(speed: speed);
    _stateController.add(_state);
  }

  @override
  Future<void> setVolume(double volume) async {
    _state = _state.copyWith(volume: volume);
    _stateController.add(_state);
  }

  @override
  Future<void> dispose() async {
    await _stateController.close();
    await _positionController.close();
    await _durationController.close();
  }
}
