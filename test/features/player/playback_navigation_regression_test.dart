import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/player/data/services/default_playback_session_service.dart';
import 'package:lyric_forge_ktv/features/player/domain/models/playback_state.dart';
import 'package:lyric_forge_ktv/features/player/domain/services/audio_player_service.dart';
import 'package:lyric_forge_ktv/features/player/domain/services/playback_session_service.dart';
import 'package:lyric_forge_ktv/features/project/domain/models/audio_asset.dart';

// Regression coverage for queue navigation that the existing queue tests do
// not pin down: the skipPrevious position threshold, and shuffle cycles under
// repeat-all. Behaviour the code does not yet define (for example a failed
// audio load during navigation) is intentionally not asserted here.
void main() {
  group('skipPrevious position threshold', () {
    late _RecordingAudioPlayer audio;
    late DefaultPlaybackSessionService session;

    setUp(() {
      audio = _RecordingAudioPlayer();
      session = DefaultPlaybackSessionService(audio, random: Random(7));
    });

    tearDown(() async {
      await session.dispose();
      await audio.dispose();
    });

    test(
      'past three seconds restarts the current song instead of going back',
      () async {
        final items = [_item('a'), _item('b'), _item('c')];
        await session.setQueue(items, startIndex: 1);
        await audio.setPosition(const Duration(seconds: 10));
        final loadsBefore = audio.loadedIds.length;

        await session.skipPrevious();

        expect(session.currentState.currentItem?.id, 'b');
        expect(session.currentState.currentIndex, 1);
        expect(audio.seeks.last, Duration.zero);
        expect(audio.loadedIds.length, loadsBefore);
      },
    );

    test('within three seconds goes to the previous song', () async {
      final items = [_item('a'), _item('b'), _item('c')];
      await session.setQueue(items, startIndex: 1);
      await audio.setPosition(const Duration(seconds: 2));

      await session.skipPrevious();

      expect(session.currentState.currentItem?.id, 'a');
      expect(audio.loadedIds.last, 'a');
    });

    test(
      'first song without repeat rewinds in place and does not wrap',
      () async {
        await session.setQueue([_item('a'), _item('b')]);
        await audio.setPosition(const Duration(seconds: 2));
        final loadsBefore = audio.loadedIds.length;

        await session.skipPrevious();

        expect(session.currentState.currentItem?.id, 'a');
        expect(session.currentState.currentIndex, 0);
        expect(audio.seeks.last, Duration.zero);
        expect(audio.loadedIds.length, loadsBefore);
      },
    );
  });

  group('shuffle cycles under repeat all', () {
    test(
      'a new shuffle cycle never starts with the song that just finished',
      () async {
        const ids = ['a', 'b', 'c', 'd', 'e'];
        for (var seed = 1; seed <= 25; seed++) {
          final audio = _RecordingAudioPlayer();
          final session = DefaultPlaybackSessionService(
            audio,
            random: Random(seed),
          );

          final items = ids.map(_item).toList();
          await session.setQueue(items, startIndex: ids.length - 1);
          await session.setRepeatMode(PlaybackRepeatMode.all);
          await session.setShuffleEnabled(true);
          final finished = session.currentState.currentItem!.id;

          await session.skipNext();

          final state = session.currentState;
          expect(
            state.currentItem?.id,
            isNot(finished),
            reason: 'seed $seed repeated the finished song',
          );
          expect(state.currentIndex, 0, reason: 'seed $seed');

          final queueIds = state.queue.map((item) => item.id).toList()..sort();
          expect(
            queueIds,
            ids,
            reason: 'seed $seed must keep every song exactly once',
          );

          await session.dispose();
          await audio.dispose();
        }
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

class _RecordingAudioPlayer implements AudioPlayerService {
  final _stateController = StreamController<PlaybackState>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();

  PlaybackState _state = const PlaybackState.idle();
  final List<String> loadedIds = [];
  final List<Duration> seeks = [];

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
    loadedIds.add(audioAsset.metadata['testId'] as String);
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
