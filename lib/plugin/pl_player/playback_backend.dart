import 'package:PiliPlus/plugin/pl_player/media3_protocol.dart';

enum PlaybackBackendType { mpv, media3 }

enum PlaybackCommandStatus {
  executed,
  rejectedForeground,
  unsupported,
  staleSession,
  failed,
}

class PlaybackCommandResult {
  const PlaybackCommandResult({
    required this.status,
    this.message,
  });

  const PlaybackCommandResult.executed()
    : this(status: PlaybackCommandStatus.executed);

  const PlaybackCommandResult.rejectedForeground([String? message])
    : this(status: PlaybackCommandStatus.rejectedForeground, message: message);

  const PlaybackCommandResult.unsupported([String? message])
    : this(status: PlaybackCommandStatus.unsupported, message: message);

  const PlaybackCommandResult.staleSession([String? message])
    : this(status: PlaybackCommandStatus.staleSession, message: message);

  const PlaybackCommandResult.failed([String? message])
    : this(status: PlaybackCommandStatus.failed, message: message);

  factory PlaybackCommandResult.fromMedia3(Media3CommandResult result) {
    return PlaybackCommandResult(
      status: switch (result.status) {
        Media3CommandStatus.executed => PlaybackCommandStatus.executed,
        Media3CommandStatus.rejectedForeground =>
          PlaybackCommandStatus.rejectedForeground,
        Media3CommandStatus.unsupported => PlaybackCommandStatus.unsupported,
        Media3CommandStatus.staleSession => PlaybackCommandStatus.staleSession,
      },
      message: result.message,
    );
  }

  final PlaybackCommandStatus status;
  final String? message;

  bool get isExecuted => status == PlaybackCommandStatus.executed;
  bool get isRejectedForeground =>
      status == PlaybackCommandStatus.rejectedForeground;
  bool get isUnsupported => status == PlaybackCommandStatus.unsupported;
  bool get isStaleSession => status == PlaybackCommandStatus.staleSession;
  bool get isFailed => status == PlaybackCommandStatus.failed;
}

enum PlaybackSeekReason { seek, seekAdjustment }

enum PlaybackCloseReason { completed, closed, failed }

class PlaybackSnapshot {
  const PlaybackSnapshot({
    this.position,
    this.duration,
    this.buffered,
    this.speed,
    this.effectiveSpeed,
    this.temporarySpeedBoost = false,
    this.playing = false,
    this.buffering = false,
    this.completed = false,
  });

  static const empty = PlaybackSnapshot();
  static const _unset = Object();

  final Duration? position;
  final Duration? duration;
  final Duration? buffered;
  final double? speed;
  final double? effectiveSpeed;
  final bool temporarySpeedBoost;
  final bool playing;
  final bool buffering;
  final bool completed;

  PlaybackSnapshot copyWith({
    Object? position = _unset,
    Object? duration = _unset,
    Object? buffered = _unset,
    Object? speed = _unset,
    Object? effectiveSpeed = _unset,
    bool? temporarySpeedBoost,
    bool? playing,
    bool? buffering,
    bool? completed,
  }) {
    return PlaybackSnapshot(
      position: identical(position, _unset)
          ? this.position
          : position as Duration?,
      duration: identical(duration, _unset)
          ? this.duration
          : duration as Duration?,
      buffered: identical(buffered, _unset)
          ? this.buffered
          : buffered as Duration?,
      speed: identical(speed, _unset) ? this.speed : speed as double?,
      effectiveSpeed: identical(effectiveSpeed, _unset)
          ? this.effectiveSpeed
          : effectiveSpeed as double?,
      temporarySpeedBoost: temporarySpeedBoost ?? this.temporarySpeedBoost,
      playing: playing ?? this.playing,
      buffering: buffering ?? this.buffering,
      completed: completed ?? this.completed,
    );
  }
}

sealed class PlaybackEvent {
  const PlaybackEvent({this.sourceGeneration});

  final int? sourceGeneration;
}

final class PlaybackReadyEvent extends PlaybackEvent {
  const PlaybackReadyEvent({super.sourceGeneration});
}

final class PlaybackSnapshotEvent extends PlaybackEvent {
  const PlaybackSnapshotEvent(this.snapshot, {super.sourceGeneration});

  final PlaybackSnapshot snapshot;
}

final class PlaybackSeekEvent extends PlaybackEvent {
  const PlaybackSeekEvent({
    required this.position,
    required this.reason,
    super.sourceGeneration,
  });

  final Duration position;
  final PlaybackSeekReason reason;
}

final class PlaybackLockEvent extends PlaybackEvent {
  const PlaybackLockEvent({
    required this.locked,
    super.sourceGeneration,
  });

  final bool locked;
}

final class PlaybackFullscreenRequestEvent extends PlaybackEvent {
  const PlaybackFullscreenRequestEvent({super.sourceGeneration});
}

final class PlaybackBackRequestEvent extends PlaybackEvent {
  const PlaybackBackRequestEvent({super.sourceGeneration});
}

final class PlaybackCompletedEvent extends PlaybackEvent {
  const PlaybackCompletedEvent({
    required this.snapshot,
    super.sourceGeneration,
  });

  final PlaybackSnapshot snapshot;
}

final class PlaybackClosedEvent extends PlaybackEvent {
  const PlaybackClosedEvent({
    required this.reason,
    required this.snapshot,
    this.error,
    super.sourceGeneration,
  });

  final PlaybackCloseReason reason;
  final PlaybackSnapshot snapshot;
  final String? error;
}

final class PlaybackErrorEvent extends PlaybackEvent {
  const PlaybackErrorEvent({
    required this.error,
    required this.stackTrace,
    this.fatal = false,
    super.sourceGeneration,
  });

  final Object error;
  final StackTrace? stackTrace;
  final bool fatal;
}

class PlaybackCapabilities {
  const PlaybackCapabilities({
    required this.canPlayPause,
    required this.canSeek,
    required this.canChangeSpeed,
    required this.canLockControls,
    required this.supportsScreenshot,
    required this.supportsSubtitles,
    required this.supportsDanmaku,
    required this.supportsShaders,
    required this.supportsPip,
    required this.supportsDesktopPip,
    required this.supportsBackgroundPlay,
    required this.supportsAudioOnlySwitch,
    required this.supportsPlayerVolume,
    required this.supportsMute,
    required this.supportsRotate,
    required this.supportsPlaybackInfo,
    required this.supportsSponsorBlock,
  });

  static const none = PlaybackCapabilities(
    canPlayPause: false,
    canSeek: false,
    canChangeSpeed: false,
    canLockControls: false,
    supportsScreenshot: false,
    supportsSubtitles: false,
    supportsDanmaku: false,
    supportsShaders: false,
    supportsPip: false,
    supportsDesktopPip: false,
    supportsBackgroundPlay: false,
    supportsAudioOnlySwitch: false,
    supportsPlayerVolume: false,
    supportsMute: false,
    supportsRotate: false,
    supportsPlaybackInfo: false,
    supportsSponsorBlock: false,
  );

  factory PlaybackCapabilities.forMpv({
    required bool isLive,
    required bool onlyPlayAudio,
    required bool isDesktop,
  }) {
    return PlaybackCapabilities(
      canPlayPause: true,
      canSeek: !isLive,
      canChangeSpeed: !isLive,
      canLockControls: true,
      supportsScreenshot: !onlyPlayAudio,
      supportsSubtitles: !isLive,
      supportsDanmaku: true,
      supportsShaders: !onlyPlayAudio,
      supportsPip: !isDesktop && !onlyPlayAudio,
      supportsDesktopPip: isDesktop && !onlyPlayAudio,
      supportsBackgroundPlay: true,
      supportsAudioOnlySwitch: !isLive,
      supportsPlayerVolume: true,
      supportsMute: true,
      supportsRotate: isDesktop,
      supportsPlaybackInfo: true,
      supportsSponsorBlock: !isLive,
    );
  }

  factory PlaybackCapabilities.forMedia3({
    required bool isLive,
    required bool onlyPlayAudio,
    required bool isDesktop,
  }) {
    return PlaybackCapabilities(
      canPlayPause: true,
      canSeek: !isLive,
      canChangeSpeed: !isLive,
      canLockControls: true,
      supportsScreenshot: false,
      supportsSubtitles: false,
      supportsDanmaku: false,
      supportsShaders: false,
      supportsPip: false,
      supportsDesktopPip: false,
      supportsBackgroundPlay: false,
      supportsAudioOnlySwitch: false,
      supportsPlayerVolume: false,
      supportsMute: false,
      supportsRotate: false,
      supportsPlaybackInfo: false,
      supportsSponsorBlock: false,
    );
  }

  final bool canPlayPause;
  final bool canSeek;
  final bool canChangeSpeed;
  final bool canLockControls;
  final bool supportsScreenshot;
  final bool supportsSubtitles;
  final bool supportsDanmaku;
  final bool supportsShaders;
  final bool supportsPip;
  final bool supportsDesktopPip;
  final bool supportsBackgroundPlay;
  final bool supportsAudioOnlySwitch;
  final bool supportsPlayerVolume;
  final bool supportsMute;
  final bool supportsRotate;
  final bool supportsPlaybackInfo;
  final bool supportsSponsorBlock;
}

abstract interface class PlaybackBackend {
  PlaybackBackendType get type;
  bool get isActive;
  bool get isReady;
  PlaybackSnapshot get snapshot;
  Stream<PlaybackEvent> get events;
  Future<void> get closed;

  PlaybackCapabilities capabilities({
    required bool isLive,
    required bool onlyPlayAudio,
    required bool isDesktop,
  });

  Future<PlaybackCommandResult> play();
  Future<PlaybackCommandResult> pause();
  Future<PlaybackCommandResult> seek(Duration position);
  Future<PlaybackCommandResult> setSpeed(double speed);
  Future<PlaybackCommandResult> setLocked(bool locked);
  Future<PlaybackCommandResult> close();
  Future<void> dispose();
}
