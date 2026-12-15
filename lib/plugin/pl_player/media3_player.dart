import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/media3_protocol.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

class Media3OpenSession {
  const Media3OpenSession({
    required this.sessionId,
    required this.openResult,
    required this.closed,
  });

  final int sessionId;
  final Media3CommandResult openResult;
  final Future<Media3ClosedEvent> closed;
}

class Media3Player {
  static const channel = MethodChannel(Media3Protocol.channelName);

  static int _nextSessionId = 0;
  static int? _activeSessionId;
  static void Function(Media3Event event)? _activeEventHandler;
  static Completer<Media3ClosedEvent>? _activeClosedCompleter;
  static Media3OpenRequest? _activeOpenRequest;

  static int allocateSessionId() => ++_nextSessionId;

  static void _clearActiveSession(int sessionId) {
    if (_activeSessionId != sessionId) {
      return;
    }
    _activeSessionId = null;
    _activeEventHandler = null;
    _activeClosedCompleter = null;
    _activeOpenRequest = null;
    channel.setMethodCallHandler(null);
  }

  static Future<Media3OpenSession> open(
    Media3OpenRequest request, {
    int? sessionId,
    void Function(Media3Event event)? onEvent,
  }) async {
    if (_activeSessionId != null) {
      throw PlatformException(
        code: Media3Protocol.busy,
        message: 'Media3 is already open',
      );
    }
    final resolvedSessionId = sessionId ?? allocateSessionId();
    validateSessionId(resolvedSessionId);
    if (resolvedSessionId > _nextSessionId) {
      _nextSessionId = resolvedSessionId;
    }

    final closedCompleter = Completer<Media3ClosedEvent>();
    _activeSessionId = resolvedSessionId;
    _activeEventHandler = onEvent;
    _activeClosedCompleter = closedCompleter;
    _activeOpenRequest = request;

    channel.setMethodCallHandler((call) async {
      final event = Media3Event.parse(call.method, call.arguments);
      if (event.sessionId != resolvedSessionId) {
        return null;
      }
      final handler = _activeEventHandler;
      if (event is Media3ClosedEvent) {
        // Clear session state before notifying listeners so repeat handlers can reopen immediately.
        _clearActiveSession(resolvedSessionId);
        handler?.call(event);
        if (!closedCompleter.isCompleted) {
          closedCompleter.complete(event);
        }
      } else {
        handler?.call(event);
      }
      return null;
    });

    try {
      final raw = await channel.invokeMethod<Object?>(
        Media3Protocol.open,
        request.toChannelArguments(resolvedSessionId),
      );
      final openResult = Media3CommandResult.fromMap(raw);
      if (!openResult.isExecuted) {
        _clearActiveSession(resolvedSessionId);
        if (!closedCompleter.isCompleted) {
          closedCompleter.complete(
            Media3ClosedEvent(
              sessionId: resolvedSessionId,
              reason: Media3CloseReason.closed,
              position: request.position,
              duration: null,
              speed: request.speed,
            ),
          );
        }
      }
      return Media3OpenSession(
        sessionId: resolvedSessionId,
        openResult: openResult,
        closed: closedCompleter.future,
      );
    } catch (_) {
      _clearActiveSession(resolvedSessionId);
      rethrow;
    }
  }

  static Future<Media3CommandResult> play(int sessionId) {
    validateSessionId(sessionId);
    return _invokeCommand(Media3Protocol.play, {'sessionId': sessionId});
  }

  static Future<Media3CommandResult> pause(int sessionId) {
    validateSessionId(sessionId);
    return _invokeCommand(Media3Protocol.pause, {'sessionId': sessionId});
  }

  static Future<Media3CommandResult> seek(int sessionId, Duration position) {
    validateSessionId(sessionId);
    validatePosition(position);
    return _invokeCommand(Media3Protocol.seek, {
      'sessionId': sessionId,
      'positionMs': position.inMilliseconds,
    });
  }

  static Future<Media3CommandResult> setSpeed(int sessionId, double speed) {
    validateSessionId(sessionId);
    validateSpeed(speed);
    return _invokeCommand(Media3Protocol.speed, {
      'sessionId': sessionId,
      'speed': speed,
    });
  }

  static Future<Media3CommandResult> setLocked(int sessionId, bool locked) {
    validateSessionId(sessionId);
    return _invokeCommand(Media3Protocol.lock, {
      'sessionId': sessionId,
      'locked': locked,
    });
  }

  static Future<Media3CommandResult> close(int sessionId) async {
    validateSessionId(sessionId);
    final result = await _invokeCommand(Media3Protocol.close, {
      'sessionId': sessionId,
    });
    if (!result.isExecuted && _activeSessionId == sessionId) {
      final completer = _activeClosedCompleter;
      final request = _activeOpenRequest;
      _clearActiveSession(sessionId);
      if (completer != null && !completer.isCompleted) {
        completer.complete(
          Media3ClosedEvent(
            sessionId: sessionId,
            reason: Media3CloseReason.closed,
            position: request?.position ?? Duration.zero,
            duration: null,
            speed: request?.speed ?? 1.0,
          ),
        );
      }
    }
    return result;
  }

  static Future<Media3CommandResult> _invokeCommand(
    String method,
    Map<String, Object?> arguments,
  ) async {
    final raw = await channel.invokeMethod<Object?>(method, arguments);
    return Media3CommandResult.fromMap(raw);
  }

  @visibleForTesting
  static void resetForTesting() {
    _activeSessionId = null;
    _activeEventHandler = null;
    _activeClosedCompleter = null;
    _activeOpenRequest = null;
    _nextSessionId = 0;
    channel.setMethodCallHandler(null);
  }
}
