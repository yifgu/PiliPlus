import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/playback_backend.dart';
import 'package:media_kit/media_kit.dart';

class MpvPlaybackBackend implements PlaybackBackend {
  MpvPlaybackBackend({
    Player? player,
    this.ownsPlayer = false,
    PlaybackSnapshot initialSnapshot = PlaybackSnapshot.empty,
  }) : _snapshot = initialSnapshot {
    if (player != null) {
      attachPlayer(player);
    }
  }

  final bool ownsPlayer;
  Player? _player;
  PlaybackSnapshot _snapshot;
  bool _locked = false;
  bool _disposed = false;
  Completer<void> _closedCompleter = Completer<void>();
  final StreamController<PlaybackEvent> _events =
      StreamController<PlaybackEvent>.broadcast();
  final List<StreamSubscription<Object?>> _subscriptions = [];

  /// Escape hatch for mpv-only features (shaders, screenshots, tracks, etc.).
  Player? get rawPlayer => _player;

  bool get isLocked => _locked;

  @override
  PlaybackBackendType get type => PlaybackBackendType.mpv;

  @override
  bool get isActive => !_disposed && _player != null;

  @override
  bool get isReady => !_disposed && _player != null;

  @override
  PlaybackSnapshot get snapshot => _snapshot;

  @override
  Stream<PlaybackEvent> get events => _events.stream;

  @override
  Future<void> get closed => _closedCompleter.future;

  @override
  PlaybackCapabilities capabilities({
    required bool isLive,
    required bool onlyPlayAudio,
    required bool isDesktop,
  }) => PlaybackCapabilities.forMpv(
    isLive: isLive,
    onlyPlayAudio: onlyPlayAudio,
    isDesktop: isDesktop,
  );

  void attachPlayer(Player player) {
    if (_disposed) {
      throw StateError('MpvPlaybackBackend is disposed');
    }
    if (identical(_player, player)) {
      return;
    }
    unawaited(_cancelSubscriptions());
    _player = player;
    if (_closedCompleter.isCompleted) {
      _closedCompleter = Completer<void>();
    }

    final state = player.state;
    _snapshot = PlaybackSnapshot(
      position: state.position,
      duration: state.duration,
      buffered: state.buffer,
      speed: state.rate,
      effectiveSpeed: state.rate,
      temporarySpeedBoost: false,
      playing: state.playing,
      buffering: state.buffering,
      completed: state.completed,
    );

    final stream = player.stream;
    _subscriptions.addAll([
      stream.playing.listen((playing) {
        _updateSnapshot(_snapshot.copyWith(playing: playing));
      }),
      stream.completed.listen((completed) {
        _updateSnapshot(_snapshot.copyWith(completed: completed));
        if (completed && !_events.isClosed) {
          _events.add(PlaybackCompletedEvent(snapshot: _snapshot));
        }
      }),
      stream.position.listen((position) {
        _updateSnapshot(_snapshot.copyWith(position: position));
      }),
      stream.duration.listen((duration) {
        _updateSnapshot(_snapshot.copyWith(duration: duration));
      }),
      stream.buffer.listen((buffer) {
        _updateSnapshot(_snapshot.copyWith(buffered: buffer));
      }),
      stream.buffering.listen((buffering) {
        _updateSnapshot(_snapshot.copyWith(buffering: buffering));
      }),
      stream.error.listen((error) {
        if (!_events.isClosed) {
          _events.add(
            PlaybackErrorEvent(
              error: error,
              stackTrace: null,
              fatal: false,
            ),
          );
        }
      }),
    ]);

    if (!_events.isClosed) {
      _events
        ..add(const PlaybackReadyEvent())
        ..add(PlaybackSnapshotEvent(_snapshot));
    }
  }

  Future<void> detachPlayer({bool disposePlayer = false}) async {
    await _cancelSubscriptions();
    final player = _player;
    _player = null;
    if (disposePlayer && player != null) {
      await player.dispose();
    }
  }

  void _updateSnapshot(PlaybackSnapshot next) {
    _snapshot = next;
    if (!_events.isClosed) {
      _events.add(PlaybackSnapshotEvent(next));
    }
  }

  Future<void> _cancelSubscriptions() async {
    if (_subscriptions.isEmpty) {
      return;
    }
    final subs = List<StreamSubscription<Object?>>.of(_subscriptions);
    _subscriptions.clear();
    await Future.wait(subs.map((sub) => sub.cancel()));
  }

  void _completeClosed() {
    if (!_closedCompleter.isCompleted) {
      _closedCompleter.complete();
    }
  }

  @override
  Future<PlaybackCommandResult> play() async {
    final player = _player;
    if (_disposed || player == null) {
      return const PlaybackCommandResult.staleSession('No active mpv player');
    }
    try {
      await player.play();
      _snapshot = _snapshot.copyWith(playing: true, completed: false);
      return const PlaybackCommandResult.executed();
    } catch (error, stackTrace) {
      if (!_events.isClosed) {
        _events.add(
          PlaybackErrorEvent(
            error: error,
            stackTrace: stackTrace,
            fatal: false,
          ),
        );
      }
      return PlaybackCommandResult.failed(error.toString());
    }
  }

  @override
  Future<PlaybackCommandResult> pause() async {
    final player = _player;
    if (_disposed || player == null) {
      return const PlaybackCommandResult.staleSession('No active mpv player');
    }
    try {
      await player.pause();
      _snapshot = _snapshot.copyWith(playing: false);
      return const PlaybackCommandResult.executed();
    } catch (error, stackTrace) {
      if (!_events.isClosed) {
        _events.add(
          PlaybackErrorEvent(
            error: error,
            stackTrace: stackTrace,
            fatal: false,
          ),
        );
      }
      return PlaybackCommandResult.failed(error.toString());
    }
  }

  @override
  Future<PlaybackCommandResult> seek(Duration position) async {
    final player = _player;
    if (_disposed || player == null) {
      return const PlaybackCommandResult.staleSession('No active mpv player');
    }
    final target = position < Duration.zero ? Duration.zero : position;
    try {
      await player.seek(target);
      _snapshot = _snapshot.copyWith(position: target, completed: false);
      return const PlaybackCommandResult.executed();
    } catch (error, stackTrace) {
      if (!_events.isClosed) {
        _events.add(
          PlaybackErrorEvent(
            error: error,
            stackTrace: stackTrace,
            fatal: false,
          ),
        );
      }
      return PlaybackCommandResult.failed(error.toString());
    }
  }

  @override
  Future<PlaybackCommandResult> setSpeed(double speed) async {
    final player = _player;
    if (_disposed || player == null) {
      return const PlaybackCommandResult.staleSession('No active mpv player');
    }
    if (!speed.isFinite || speed <= 0) {
      throw ArgumentError.value(speed, 'speed', 'Must be finite and positive');
    }
    try {
      await player.setRate(speed);
      _snapshot = _snapshot.copyWith(
        speed: speed,
        effectiveSpeed: speed,
        temporarySpeedBoost: false,
      );
      return const PlaybackCommandResult.executed();
    } catch (error, stackTrace) {
      if (!_events.isClosed) {
        _events.add(
          PlaybackErrorEvent(
            error: error,
            stackTrace: stackTrace,
            fatal: false,
          ),
        );
      }
      return PlaybackCommandResult.failed(error.toString());
    }
  }

  @override
  Future<PlaybackCommandResult> setLocked(bool locked) {
    if (_disposed) {
      return Future<PlaybackCommandResult>.value(
        const PlaybackCommandResult.staleSession('Backend is disposed'),
      );
    }
    _locked = locked;
    if (!_events.isClosed) {
      _events.add(PlaybackLockEvent(locked: locked));
    }
    return Future<PlaybackCommandResult>.value(
      const PlaybackCommandResult.executed(),
    );
  }

  @override
  Future<PlaybackCommandResult> close() async {
    final player = _player;
    if (_disposed || player == null) {
      _completeClosed();
      return const PlaybackCommandResult.staleSession('No active mpv player');
    }
    try {
      await player.stop();
      _snapshot = _snapshot.copyWith(playing: false, buffering: false);
      _completeClosed();
      if (!_events.isClosed) {
        _events.add(
          PlaybackClosedEvent(
            reason: PlaybackCloseReason.closed,
            snapshot: _snapshot,
          ),
        );
      }
      return const PlaybackCommandResult.executed();
    } catch (error, stackTrace) {
      _completeClosed();
      if (!_events.isClosed) {
        _events.add(
          PlaybackErrorEvent(
            error: error,
            stackTrace: stackTrace,
            fatal: false,
          ),
        );
      }
      return PlaybackCommandResult.failed(error.toString());
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await _cancelSubscriptions();
    final player = _player;
    _player = null;
    if (ownsPlayer && player != null) {
      await player.dispose();
    }
    _completeClosed();
    await _events.close();
  }
}
