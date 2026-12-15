import 'package:flutter/services.dart';

/// Typed contract between Dart and Android Media3 over
/// [Media3Protocol.channelName].
///
/// ## Methods (Dart -> Kotlin, every call requires positive `sessionId: int`)
/// | Method | Arguments | Reply (`Map<String, Object?>`) | Units / Notes |
/// | --- | --- | --- | --- |
/// | `open` | `sessionId`, `video`, `audio?`, `positionMs`, `speed`, `headers`, `title`, `speeds`, `seekStepMs`, `controlsTimeoutMs`, `quickDoubleTap`, `longPressSpeed`, `accentColor` | [Media3CommandResult] | `positionMs >= 0`, `seekStepMs > 0`, `controlsTimeoutMs > 0`, `speed > 0`, `longPressSpeed >= 0`, `audio` omitted when null/empty |
/// | `play` | `sessionId` | [Media3CommandResult] | Returns `rejectedForeground` when Activity is not foregrounded |
/// | `pause` | `sessionId` | [Media3CommandResult] | |
/// | `seek` | `sessionId`, `positionMs` | [Media3CommandResult] | `positionMs >= 0` (ms) |
/// | `speed` | `sessionId`, `speed` | [Media3CommandResult] | `speed` finite `> 0` |
/// | `lock` | `sessionId`, `locked` | [Media3CommandResult] | Unlock ack completes after orientation restore |
/// | `close` | `sessionId` | [Media3CommandResult] | |
///
/// ## Events (Kotlin -> Dart, every event requires positive `sessionId: int`)
/// | Event | Required fields | Optional / Nullable fields | Notes |
/// | --- | --- | --- | --- |
/// | `ready` | `sessionId` | — | Command target is ready |
/// | `snapshot` | `sessionId`, `positionMs`, `speed`, `effectiveSpeed`, `temporarySpeedBoost`, `playing`, `buffering` | `durationMs: int?` (`>= 0` or null) | Periodic / state snapshot; does not reset heartbeat baseline |
/// | `seek` | `sessionId`, `positionMs`, `reason` | — | Discrete seek (`seek` / `seekAdjustment`) |
/// | `lock` | `sessionId`, `locked` | — | Native control lock change |
/// | `fullscreen` | `sessionId` | — | Native fullscreen toggle request |
/// | `back` | `sessionId` | — | Native back navigation request |
/// | `closed` | `sessionId`, `reason`, `positionMs`, `speed` | `durationMs: int?`, `error: String?` | `reason`: `completed` / `closed` / `failed` |
///
/// ## Error codes (`PlatformException.code`)
/// `detached`, `busy`, `invalid_session`, `invalid_source`, `invalid_position`,
/// `invalid_speed`, `invalid_lock`.
abstract final class Media3Protocol {
  static const String channelName = 'com.example.piliplus/media3';
  static const String viewType = 'com.example.piliplus/media3_view';

  static const String open = 'open';
  static const String play = 'play';
  static const String pause = 'pause';
  static const String seek = 'seek';
  static const String speed = 'speed';
  static const String lock = 'lock';
  static const String close = 'close';

  static const String readyEvent = 'ready';
  static const String snapshotEvent = 'snapshot';
  static const String seekEvent = 'seek';
  static const String lockEvent = 'lock';
  static const String fullscreenEvent = 'fullscreen';
  static const String backEvent = 'back';
  static const String closedEvent = 'closed';

  static const String detached = 'detached';
  static const String busy = 'busy';
  static const String invalidSession = 'invalid_session';
  static const String invalidSource = 'invalid_source';
  static const String invalidPosition = 'invalid_position';
  static const String invalidSpeed = 'invalid_speed';
  static const String invalidLock = 'invalid_lock';
}

enum Media3CommandStatus {
  executed('executed'),
  rejectedForeground('rejectedForeground'),
  unsupported('unsupported'),
  staleSession('staleSession'),
  ;

  const Media3CommandStatus(this.wire);

  final String wire;

  static Media3CommandStatus fromWire(Object? value) {
    if (value is! String) {
      throw FormatException('Invalid Media3 command status: $value');
    }
    for (final status in values) {
      if (status.wire == value) {
        return status;
      }
    }
    throw FormatException('Unknown Media3 command status: $value');
  }
}

class Media3CommandResult {
  const Media3CommandResult({
    required this.status,
    this.message,
  });

  const Media3CommandResult.executed()
    : this(status: Media3CommandStatus.executed);

  const Media3CommandResult.rejectedForeground([String? message])
    : this(status: Media3CommandStatus.rejectedForeground, message: message);

  const Media3CommandResult.unsupported([String? message])
    : this(status: Media3CommandStatus.unsupported, message: message);

  const Media3CommandResult.staleSession([String? message])
    : this(status: Media3CommandStatus.staleSession, message: message);

  factory Media3CommandResult.fromMap(Object? value) {
    if (value is! Map) {
      throw const FormatException('Missing or invalid Media3 command result');
    }
    if (!value.containsKey('status')) {
      throw const FormatException('Missing Media3 command result status');
    }
    final status = Media3CommandStatus.fromWire(value['status']);
    final message = value['message'];
    if (message is! String?) {
      throw const FormatException('Invalid Media3 command result message');
    }
    return Media3CommandResult(
      status: status,
      message: message,
    );
  }

  final Media3CommandStatus status;
  final String? message;

  bool get isExecuted => status == Media3CommandStatus.executed;
  bool get isRejectedForeground =>
      status == Media3CommandStatus.rejectedForeground;
  bool get isUnsupported => status == Media3CommandStatus.unsupported;
  bool get isStaleSession => status == Media3CommandStatus.staleSession;

  Map<String, Object?> toMap() => {
    'status': status.wire,
    'message': ?message,
  };
}

enum Media3SeekReason {
  seek('seek'),
  seekAdjustment('seekAdjustment'),
  ;

  const Media3SeekReason(this.wire);

  final String wire;

  static Media3SeekReason fromWire(Object? value) {
    if (value is! String) {
      throw FormatException('Invalid Media3 seek reason: $value');
    }
    for (final reason in values) {
      if (reason.wire == value) {
        return reason;
      }
    }
    throw FormatException('Unknown Media3 seek reason: $value');
  }
}

enum Media3CloseReason {
  completed('completed'),
  closed('closed'),
  failed('failed'),
  ;

  const Media3CloseReason(this.wire);

  final String wire;

  static Media3CloseReason fromWire(Object? value) {
    if (value is! String) {
      throw FormatException('Invalid Media3 close reason: $value');
    }
    for (final reason in values) {
      if (reason.wire == value) {
        return reason;
      }
    }
    throw FormatException('Unknown Media3 close reason: $value');
  }
}

void validateSessionId(int sessionId) {
  if (sessionId <= 0) {
    throw ArgumentError.value(sessionId, 'sessionId', 'Must be positive');
  }
}

void validatePosition(Duration position) {
  if (position < Duration.zero) {
    throw ArgumentError.value(position, 'position', 'Must be non-negative');
  }
}

void validateSpeed(double speed) {
  if (!speed.isFinite || speed <= 0) {
    throw ArgumentError.value(
      speed,
      'speed',
      'Must be finite and positive',
    );
  }
}

class Media3OpenRequest {
  const Media3OpenRequest({
    required this.video,
    this.audio,
    required this.position,
    required this.speed,
    required this.headers,
    this.title = '',
    this.speeds = const [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 3],
    this.seekStep = const Duration(seconds: 10),
    this.controlsTimeout = const Duration(seconds: 3),
    this.quickDoubleTap = true,
    this.longPressSpeed = 3,
    this.accentColor = 0xFFFFFFFF,
  });

  final String video;
  final String? audio;
  final Duration position;
  final double speed;
  final Map<String, String> headers;
  final String title;
  final List<double> speeds;
  final Duration seekStep;
  final Duration controlsTimeout;
  final bool quickDoubleTap;
  final double longPressSpeed;
  final int accentColor;

  Map<String, Object?> toChannelArguments(int sessionId) {
    validateSessionId(sessionId);
    validatePosition(position);
    validateSpeed(speed);
    if (seekStep <= Duration.zero) {
      throw ArgumentError.value(seekStep, 'seekStep', 'Must be positive');
    }
    if (controlsTimeout <= Duration.zero) {
      throw ArgumentError.value(
        controlsTimeout,
        'controlsTimeout',
        'Must be positive',
      );
    }
    if (!longPressSpeed.isFinite || longPressSpeed < 0) {
      throw ArgumentError.value(
        longPressSpeed,
        'longPressSpeed',
        'Must be finite and non-negative',
      );
    }
    for (final entry in speeds) {
      validateSpeed(entry);
    }
    return {
      'sessionId': sessionId,
      'video': video,
      if (audio case final audio? when audio.isNotEmpty) 'audio': audio,
      'positionMs': position.inMilliseconds,
      'speed': speed,
      'headers': headers,
      'title': title,
      'speeds': speeds,
      'seekStepMs': seekStep.inMilliseconds,
      'controlsTimeoutMs': controlsTimeout.inMilliseconds,
      'quickDoubleTap': quickDoubleTap,
      'longPressSpeed': longPressSpeed,
      'accentColor': accentColor,
    };
  }
}

sealed class Media3Event {
  const Media3Event({required this.sessionId});

  final int sessionId;

  static Media3Event parse(String method, Object? arguments) {
    switch (method) {
      case Media3Protocol.readyEvent:
      case Media3Protocol.snapshotEvent:
      case Media3Protocol.seekEvent:
      case Media3Protocol.lockEvent:
      case Media3Protocol.fullscreenEvent:
      case Media3Protocol.backEvent:
      case Media3Protocol.closedEvent:
        break;
      default:
        throw MissingPluginException('Unknown Media3 event: $method');
    }

    if (arguments is! Map) {
      throw const FormatException('Invalid Media3 event arguments');
    }
    final sessionId = arguments['sessionId'];
    if (sessionId is! int || sessionId <= 0) {
      throw const FormatException('Invalid Media3 event sessionId');
    }

    return switch (method) {
      Media3Protocol.readyEvent => Media3ReadyEvent(sessionId: sessionId),
      Media3Protocol.snapshotEvent => Media3SnapshotEvent(
        sessionId: sessionId,
        position: _requireDuration(arguments, 'positionMs'),
        duration: _optionalDuration(arguments, 'durationMs'),
        speed: _requireSpeed(arguments, 'speed'),
        effectiveSpeed: _requireSpeed(arguments, 'effectiveSpeed'),
        temporarySpeedBoost: _requireBool(arguments, 'temporarySpeedBoost'),
        playing: _requireBool(arguments, 'playing'),
        buffering: _requireBool(arguments, 'buffering'),
      ),
      Media3Protocol.seekEvent => Media3SeekEvent(
        sessionId: sessionId,
        position: _requireDuration(arguments, 'positionMs'),
        reason: Media3SeekReason.fromWire(arguments['reason']),
      ),
      Media3Protocol.lockEvent => Media3LockEvent(
        sessionId: sessionId,
        locked: _requireBool(arguments, 'locked'),
      ),
      Media3Protocol.fullscreenEvent => Media3FullscreenEvent(
        sessionId: sessionId,
      ),
      Media3Protocol.backEvent => Media3BackEvent(sessionId: sessionId),
      Media3Protocol.closedEvent => Media3ClosedEvent(
        sessionId: sessionId,
        reason: Media3CloseReason.fromWire(arguments['reason']),
        position: _requireDuration(arguments, 'positionMs'),
        duration: _optionalDuration(arguments, 'durationMs'),
        speed: _requireSpeed(arguments, 'speed'),
        error: _optionalString(arguments, 'error'),
      ),
      _ => throw MissingPluginException('Unknown Media3 event: $method'),
    };
  }

  static Duration _requireDuration(Map<Object?, Object?> map, String key) {
    final raw = map[key];
    if (raw is! int || raw < 0) {
      throw FormatException('Invalid Media3 $key');
    }
    return Duration(milliseconds: raw);
  }

  static Duration? _optionalDuration(Map<Object?, Object?> map, String key) {
    final raw = map[key];
    if (raw == null) {
      return null;
    }
    if (raw is! int || raw < 0) {
      throw FormatException('Invalid Media3 $key');
    }
    return Duration(milliseconds: raw);
  }

  static double _requireSpeed(Map<Object?, Object?> map, String key) {
    final raw = map[key];
    if (raw is! num || !raw.isFinite || raw <= 0) {
      throw FormatException('Invalid Media3 $key');
    }
    return raw.toDouble();
  }

  static bool _requireBool(Map<Object?, Object?> map, String key) {
    final raw = map[key];
    if (raw is! bool) {
      throw FormatException('Invalid Media3 $key');
    }
    return raw;
  }

  static String? _optionalString(Map<Object?, Object?> map, String key) {
    final raw = map[key];
    if (raw is! String?) {
      throw FormatException('Invalid Media3 $key');
    }
    return raw;
  }
}

final class Media3ReadyEvent extends Media3Event {
  const Media3ReadyEvent({required super.sessionId});
}

final class Media3SnapshotEvent extends Media3Event {
  const Media3SnapshotEvent({
    required super.sessionId,
    required this.position,
    required this.duration,
    required this.speed,
    required this.effectiveSpeed,
    required this.temporarySpeedBoost,
    required this.playing,
    required this.buffering,
  });

  final Duration position;
  final Duration? duration;
  final double speed;
  final double effectiveSpeed;
  final bool temporarySpeedBoost;
  final bool playing;
  final bool buffering;
}

final class Media3SeekEvent extends Media3Event {
  const Media3SeekEvent({
    required super.sessionId,
    required this.position,
    required this.reason,
  });

  final Duration position;
  final Media3SeekReason reason;
}

final class Media3LockEvent extends Media3Event {
  const Media3LockEvent({
    required super.sessionId,
    required this.locked,
  });

  final bool locked;
}

final class Media3FullscreenEvent extends Media3Event {
  const Media3FullscreenEvent({required super.sessionId});
}

final class Media3BackEvent extends Media3Event {
  const Media3BackEvent({required super.sessionId});
}

final class Media3ClosedEvent extends Media3Event {
  const Media3ClosedEvent({
    required super.sessionId,
    required this.reason,
    required this.position,
    required this.duration,
    required this.speed,
    this.error,
  });

  final Media3CloseReason reason;
  final Duration position;
  final Duration? duration;
  final double speed;
  final String? error;

  bool get completed => reason == Media3CloseReason.completed;
}
