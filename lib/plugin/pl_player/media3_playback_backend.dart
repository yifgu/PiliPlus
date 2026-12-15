import 'package:PiliPlus/plugin/pl_player/media3_session_manager.dart';
import 'package:PiliPlus/plugin/pl_player/playback_backend.dart';

class Media3PlaybackBackend implements PlaybackBackend {
  Media3PlaybackBackend(this._sessionManager);

  final Media3SessionManager _sessionManager;

  Media3SessionManager get sessionManager => _sessionManager;
  Media3SessionState get sessionState => _sessionManager.state;

  @override
  PlaybackBackendType get type => PlaybackBackendType.media3;

  @override
  bool get isActive => _sessionManager.isActive;

  @override
  bool get isReady => _sessionManager.isReady;

  @override
  PlaybackSnapshot get snapshot => _sessionManager.snapshot;

  @override
  Stream<PlaybackEvent> get events => _sessionManager.events;

  @override
  Future<void> get closed => _sessionManager.closed;

  @override
  PlaybackCapabilities capabilities({
    required bool isLive,
    required bool onlyPlayAudio,
    required bool isDesktop,
  }) => PlaybackCapabilities.forMedia3(
    isLive: isLive,
    onlyPlayAudio: onlyPlayAudio,
    isDesktop: isDesktop,
  );

  @override
  Future<PlaybackCommandResult> play() => _sessionManager.play();

  @override
  Future<PlaybackCommandResult> pause() => _sessionManager.pause();

  @override
  Future<PlaybackCommandResult> seek(Duration position) =>
      _sessionManager.seek(position);

  @override
  Future<PlaybackCommandResult> setSpeed(double speed) =>
      _sessionManager.setSpeed(speed);

  @override
  Future<PlaybackCommandResult> setLocked(bool locked) =>
      _sessionManager.setLocked(locked);

  @override
  Future<PlaybackCommandResult> close() => _sessionManager.close();

  @override
  Future<void> dispose() => _sessionManager.dispose();
}
