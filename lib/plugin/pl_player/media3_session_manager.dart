import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/media3_player.dart';
import 'package:PiliPlus/plugin/pl_player/media3_protocol.dart';
import 'package:PiliPlus/plugin/pl_player/playback_backend.dart';

/// Lifecycle states of a Media3 playback session.
///
/// ## State Transitions
/// | From | Event / Trigger | To | Notes |
/// | --- | --- | --- | --- |
/// | `idle`, `failed` | `play()` | `opening` | Runs `prepare()` once per generation, then opens native session |
/// | `opening` | `Media3ReadyEvent` / `Media3SnapshotEvent` | `ready` | Emits `PlaybackReadyEvent`, flushes `seek -> speed -> lock -> playing` |
/// | `opening` | `open` returns `rejectedForeground` / non-`executed` | `idle` | Clears pending intents, completes `closed`, emits snapshot (`playing: false`) |
/// | `opening` | `prepare()` returns `false` | `idle` | Stale/cancelled preparation; returns `staleSession` |
/// | `opening` | `open` throws | `failed` | Emits fatal `PlaybackErrorEvent`, completes `closed` |
/// | `opening`, `ready` | `close()` / `resetForSource()` | `closing` | Clears intents, requests native close; transitions to `idle` on close |
/// | `opening`, `ready`, `closing` | `Media3ClosedEvent` (`completed` / `closed`) | `idle` | Single-close cleanup, completes `closed`, emits `PlaybackClosedEvent` |
/// | `opening`, `ready`, `closing` | `Media3ClosedEvent` (`failed`) | `failed` | Single-close cleanup, completes `closed`, emits `PlaybackClosedEvent` |
/// | any | `dispose()` | `disposed` | Terminal state; increments generation, closes active session & stream |
enum Media3SessionState {
  idle,
  opening,
  ready,
  closing,
  failed,
  disposed,
}

abstract interface class Media3Transport {
  int allocateSessionId();

  Future<Media3OpenSession> open(
    Media3OpenRequest request, {
    int? sessionId,
    void Function(Media3Event event)? onEvent,
  });

  Future<Media3CommandResult> play(int sessionId);
  Future<Media3CommandResult> pause(int sessionId);
  Future<Media3CommandResult> seek(int sessionId, Duration position);
  Future<Media3CommandResult> setSpeed(int sessionId, double speed);
  Future<Media3CommandResult> setLocked(int sessionId, bool locked);
  Future<Media3CommandResult> close(int sessionId);
}

class Media3PlayerTransport implements Media3Transport {
  const Media3PlayerTransport();

  @override
  int allocateSessionId() => Media3Player.allocateSessionId();

  @override
  Future<Media3OpenSession> open(
    Media3OpenRequest request, {
    int? sessionId,
    void Function(Media3Event event)? onEvent,
  }) => Media3Player.open(request, sessionId: sessionId, onEvent: onEvent);

  @override
  Future<Media3CommandResult> play(int sessionId) =>
      Media3Player.play(sessionId);

  @override
  Future<Media3CommandResult> pause(int sessionId) =>
      Media3Player.pause(sessionId);

  @override
  Future<Media3CommandResult> seek(int sessionId, Duration position) =>
      Media3Player.seek(sessionId, position);

  @override
  Future<Media3CommandResult> setSpeed(int sessionId, double speed) =>
      Media3Player.setSpeed(sessionId, speed);

  @override
  Future<Media3CommandResult> setLocked(int sessionId, bool locked) =>
      Media3Player.setLocked(sessionId, locked);

  @override
  Future<Media3CommandResult> close(int sessionId) =>
      Media3Player.close(sessionId);
}

class Media3SessionManager {
  Media3SessionManager({
    required Future<bool> Function(int generation) prepareSource,
    required Media3OpenRequest Function(Duration position, double speed)
    buildOpenRequest,
    void Function(Media3SessionState state)? onStateChanged,
    Media3Transport transport = const Media3PlayerTransport(),
    PlaybackSnapshot initialSnapshot = PlaybackSnapshot.empty,
    int? initialSourceGeneration,
  }) : _prepareSource = prepareSource,
       _buildOpenRequest = buildOpenRequest,
       _onStateChanged = onStateChanged,
       _transport = transport,
       _snapshot = initialSnapshot,
       _sourceGeneration = initialSourceGeneration;

  final Future<bool> Function(int generation) _prepareSource;
  final Media3OpenRequest Function(Duration position, double speed)
  _buildOpenRequest;
  final void Function(Media3SessionState state)? _onStateChanged;
  final Media3Transport _transport;

  final StreamController<PlaybackEvent> _events =
      StreamController<PlaybackEvent>.broadcast();

  Media3SessionState _state = Media3SessionState.idle;
  int _generation = 0;
  int? _sourceGeneration;
  int? _activeSessionId;
  bool _replacing = false;
  final Set<int> _closeRequestedSessionIds = <int>{};
  final Set<int> _inFlightOpenSessionIds = <int>{};
  Future<bool>? _preparation;
  Completer<void>? _closedCompleter;
  Future<Media3CommandResult>? _openingCommand;

  Duration? _pendingSeek;
  double? _pendingSpeed;
  bool? _pendingPlaying;
  bool? _pendingLock;

  Duration? _inFlightSeek;
  int _inFlightSeekToken = 0;
  double? _inFlightSpeed;
  int _inFlightSpeedToken = 0;
  bool? _inFlightPlaying;
  int _inFlightPlayingToken = 0;
  bool? _inFlightLock;
  int _inFlightLockToken = 0;
  Future<void>? _lockChain;

  PlaybackSnapshot _snapshot;

  Media3SessionState get state => _state;
  int get generation => _generation;
  int? get activeSessionId => _activeSessionId;
  bool get isOpening => _state == Media3SessionState.opening;
  bool get isReady => _state == Media3SessionState.ready;
  bool get isClosing => _state == Media3SessionState.closing;
  bool get isActive => _state == Media3SessionState.ready;
  bool get hasPendingOrInFlightLock =>
      _pendingLock == true || _inFlightLock == true;
  PlaybackSnapshot get snapshot => _snapshot;
  Stream<PlaybackEvent> get events => _events.stream;
  Future<void> get closed => _closedCompleter?.future ?? Future<void>.value();

  void _setState(Media3SessionState next) {
    if (_state == next) {
      return;
    }
    _state = next;
    _onStateChanged?.call(next);
  }

  bool _markCloseRequested(int sessionId) =>
      _closeRequestedSessionIds.add(sessionId);

  void _cleanupCloseTracking(int sessionId) {
    if (!_inFlightOpenSessionIds.contains(sessionId) &&
        _activeSessionId != sessionId) {
      _closeRequestedSessionIds.remove(sessionId);
    }
  }

  void _clearPendingIntents() {
    _pendingSeek = null;
    _pendingSpeed = null;
    _pendingPlaying = null;
    _pendingLock = null;
  }

  void _clearInFlightIntents() {
    _inFlightSeek = null;
    _inFlightSeekToken++;
    _inFlightSpeed = null;
    _inFlightSpeedToken++;
    _inFlightPlaying = null;
    _inFlightPlayingToken++;
    _inFlightLock = null;
    _inFlightLockToken++;
  }

  void _completeClosed([Completer<void>? completer]) {
    final target = completer ?? _closedCompleter;
    if (target != null && !target.isCompleted) {
      target.complete();
    }
  }

  void _emitEvent(PlaybackEvent event) {
    if (!_events.isClosed) {
      _events.add(event);
    }
  }

  void _emitSnapshot({int? sourceGeneration}) {
    _emitEvent(
      PlaybackSnapshotEvent(
        _snapshot,
        sourceGeneration: sourceGeneration ?? _sourceGeneration,
      ),
    );
  }

  Future<bool> prepare() {
    if (_state == Media3SessionState.disposed) {
      return Future<bool>.value(false);
    }
    final generation = _generation;
    final existing = _preparation;
    if (existing != null) {
      return existing;
    }
    late final Future<bool> future;
    future = _prepareSource(generation).then(
      (ready) {
        if (_state == Media3SessionState.disposed || generation != _generation) {
          return false;
        }
        return ready;
      },
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_preparation, future)) {
          _preparation = null;
        }
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
    _preparation = future;
    return future;
  }

  Future<void> resetForSource({
    required Duration initialPosition,
    required double initialSpeed,
    Duration? duration,
    int? sourceGeneration,
  }) async {
    if (_state == Media3SessionState.disposed) {
      return;
    }
    final sessionId = _activeSessionId;
    final sessionClosedCompleter = _closedCompleter;
    _generation++;
    final resetGen = _generation;
    _sourceGeneration = sourceGeneration;
    _replacing = false;
    _preparation = null;
    _openingCommand = null;
    _clearPendingIntents();
    _clearInFlightIntents();
    if (sessionId != null) {
      _setState(Media3SessionState.closing);
      if (_markCloseRequested(sessionId)) {
        try {
          await _transport.close(sessionId);
        } catch (_) {}
      }
    }
    _completeClosed(sessionClosedCompleter);
    if (_state == Media3SessionState.disposed || _generation != resetGen) {
      return;
    }
    _activeSessionId = null;
    if (sessionId != null) {
      _cleanupCloseTracking(sessionId);
    }
    _snapshot = PlaybackSnapshot(
      position: initialPosition,
      duration: duration,
      speed: initialSpeed,
      effectiveSpeed: initialSpeed,
    );
    _setState(Media3SessionState.idle);
  }

  Future<void> closeForReplacement() async {
    if (_state == Media3SessionState.disposed) {
      return;
    }
    _generation++;
    final replacementGen = _generation;
    _replacing = true;
    _preparation = null;
    _openingCommand = null;
    _clearPendingIntents();
    _clearInFlightIntents();

    final outgoingSessionId = _activeSessionId;
    final outgoingClosedCompleter = _closedCompleter;
    final outgoingClosed = outgoingClosedCompleter?.future;

    try {
      if (outgoingSessionId != null) {
        _setState(Media3SessionState.closing);
        if (_markCloseRequested(outgoingSessionId)) {
          try {
            final result = await _transport.close(outgoingSessionId);
            if (!result.isExecuted) {
              _completeClosed(outgoingClosedCompleter);
            }
          } catch (_) {
            _completeClosed(outgoingClosedCompleter);
          }
        }
        if (outgoingClosed != null) {
          await outgoingClosed;
        }
      } else {
        _completeClosed(outgoingClosedCompleter);
      }
    } finally {
      if (_state != Media3SessionState.disposed &&
          _generation == replacementGen) {
        _replacing = false;
        if (_activeSessionId == outgoingSessionId) {
          _activeSessionId = null;
        }
        if (outgoingSessionId != null) {
          _cleanupCloseTracking(outgoingSessionId);
        }
        _snapshot = _snapshot.copyWith(playing: false, buffering: false);
        _setState(Media3SessionState.idle);
      }
    }
  }

  Future<PlaybackCommandResult> play() async {
    if (_state == Media3SessionState.disposed || _replacing) {
      return const PlaybackCommandResult.staleSession();
    }
    if (_state == Media3SessionState.closing) {
      final startGeneration = _generation;
      final closingFuture = _closedCompleter?.future;
      if (closingFuture != null) {
        await closingFuture;
      }
      if (_state == Media3SessionState.disposed ||
          _replacing ||
          startGeneration != _generation ||
          _state == Media3SessionState.closing) {
        return const PlaybackCommandResult.staleSession();
      }
    }
    if (_state == Media3SessionState.opening) {
      _pendingPlaying = true;
      _snapshot = _snapshot.copyWith(playing: true, completed: false);
      return const PlaybackCommandResult.executed();
    }
    if (_state == Media3SessionState.ready && _activeSessionId != null) {
      _inFlightPlayingToken++;
      _inFlightPlaying = null;
      final sessionId = _activeSessionId!;
      final generation = _generation;
      final sourceGeneration = _sourceGeneration;
      try {
        final result = await _transport.play(sessionId);
        if (_state == Media3SessionState.disposed ||
            generation != _generation ||
            _activeSessionId != sessionId) {
          return const PlaybackCommandResult.staleSession();
        }
        if (result.isExecuted) {
          _snapshot = _snapshot.copyWith(playing: true, completed: false);
        } else if (result.isRejectedForeground) {
          _snapshot = _snapshot.copyWith(playing: false, buffering: false);
        }
        return PlaybackCommandResult.fromMedia3(result);
      } catch (error, stackTrace) {
        if (_state != Media3SessionState.disposed && generation == _generation) {
          _emitEvent(
            PlaybackErrorEvent(
              error: error,
              stackTrace: stackTrace,
              fatal: false,
              sourceGeneration: sourceGeneration,
            ),
          );
        }
        return PlaybackCommandResult.failed(error.toString());
      }
    }

    // Deduplicate concurrent open calls if an open command is already in flight.
    if (_openingCommand != null) {
      _pendingPlaying = true;
      _snapshot = _snapshot.copyWith(playing: true, completed: false);
      return const PlaybackCommandResult.executed();
    }

    final generation = _generation;
    final eventSourceGeneration = _sourceGeneration;
    _clearPendingIntents();
    _clearInFlightIntents();
    _completeClosed();
    final sessionClosedCompleter = Completer<void>();
    _closedCompleter = sessionClosedCompleter;
    _snapshot = _snapshot.copyWith(
      playing: true,
      buffering: true,
      completed: false,
    );
    _setState(Media3SessionState.opening);

    try {
      final prepared = await prepare();
      if (_state == Media3SessionState.disposed ||
          generation != _generation ||
          _state != Media3SessionState.opening) {
        return const PlaybackCommandResult.staleSession();
      }
      if (!prepared) {
        _clearPendingIntents();
        _clearInFlightIntents();
        _snapshot = _snapshot.copyWith(playing: false, buffering: false);
        _setState(Media3SessionState.idle);
        _emitSnapshot(sourceGeneration: eventSourceGeneration);
        _completeClosed(sessionClosedCompleter);
        return const PlaybackCommandResult.staleSession(
          'Media3 source preparation cancelled',
        );
      }

      final openPosition =
          _pendingSeek ?? _snapshot.position ?? Duration.zero;
      final openSpeed = _pendingSpeed ?? _snapshot.speed ?? 1.0;
      _pendingSeek = null;
      _pendingSpeed = null;

      final sessionId = _transport.allocateSessionId();
      _activeSessionId = sessionId;
      _inFlightOpenSessionIds.add(sessionId);

      final request = _buildOpenRequest(openPosition, openSpeed);
      final openFuture = _transport.open(
        request,
        sessionId: sessionId,
        onEvent: (event) => _handleEvent(
          generation,
          event,
          sourceGeneration: eventSourceGeneration,
          closedCompleter: sessionClosedCompleter,
        ),
      );
      final openingCommand = openFuture.then(
        (session) => session.openResult,
        onError: (_, _) => const Media3CommandResult.staleSession(),
      );
      _openingCommand = openingCommand;

      late final Media3OpenSession openSession;
      try {
        openSession = await openFuture;
      } finally {
        _inFlightOpenSessionIds.remove(sessionId);
      }
      if (identical(_openingCommand, openingCommand)) {
        _openingCommand = null;
      }

      if (_state == Media3SessionState.disposed || generation != _generation) {
        if (openSession.openResult.isExecuted &&
            _markCloseRequested(openSession.sessionId)) {
          unawaited(_safeCloseTransport(openSession.sessionId));
        }
        _cleanupCloseTracking(openSession.sessionId);
        if (openSession.sessionId != sessionId) {
          _cleanupCloseTracking(sessionId);
        }
        return const PlaybackCommandResult.staleSession();
      }

      // A closed event or close() may have occurred while open() was pending.
      if (_state != Media3SessionState.opening &&
          _state != Media3SessionState.ready) {
        if (openSession.openResult.isExecuted &&
            _markCloseRequested(openSession.sessionId)) {
          unawaited(_safeCloseTransport(openSession.sessionId));
        }
        _cleanupCloseTracking(openSession.sessionId);
        if (openSession.sessionId != sessionId) {
          _cleanupCloseTracking(sessionId);
        }
        return _state == Media3SessionState.closing ||
                openSession.openResult.isExecuted
            ? const PlaybackCommandResult.staleSession()
            : PlaybackCommandResult.fromMedia3(openSession.openResult);
      }

      if (!openSession.openResult.isExecuted) {
        _clearPendingIntents();
        _clearInFlightIntents();
        _activeSessionId = null;
        _cleanupCloseTracking(sessionId);
        if (openSession.sessionId != sessionId) {
          _cleanupCloseTracking(sessionId);
        }
        _snapshot = _snapshot.copyWith(playing: false, buffering: false);
        _setState(Media3SessionState.idle);
        _emitSnapshot(sourceGeneration: eventSourceGeneration);
        _completeClosed(sessionClosedCompleter);
        return PlaybackCommandResult.fromMedia3(openSession.openResult);
      }

      _activeSessionId = openSession.sessionId;
      unawaited(
        openSession.closed.then(
          (closedEvent) => _handleEvent(
            generation,
            closedEvent,
            sourceGeneration: eventSourceGeneration,
            closedCompleter: sessionClosedCompleter,
          ),
          onError: (_, _) {},
        ),
      );
      return const PlaybackCommandResult.executed();
    } catch (error, stackTrace) {
      if (generation == _generation) {
        _openingCommand = null;
      }
      final failedSessionId = _activeSessionId;
      if (_state != Media3SessionState.disposed && generation == _generation) {
        _clearPendingIntents();
        _clearInFlightIntents();
        _activeSessionId = null;
        if (failedSessionId != null) {
          _cleanupCloseTracking(failedSessionId);
        }
        _snapshot = _snapshot.copyWith(playing: false, buffering: false);
        _setState(Media3SessionState.failed);
        _emitEvent(
          PlaybackErrorEvent(
            error: error,
            stackTrace: stackTrace,
            fatal: true,
            sourceGeneration: eventSourceGeneration,
          ),
        );
        _completeClosed(sessionClosedCompleter);
      }
      return PlaybackCommandResult.failed(error.toString());
    }
  }

  Future<PlaybackCommandResult> pause() async {
    if (_state == Media3SessionState.disposed ||
        _state == Media3SessionState.closing) {
      return const PlaybackCommandResult.staleSession();
    }
    if (_state == Media3SessionState.opening) {
      _pendingPlaying = false;
      _snapshot = _snapshot.copyWith(playing: false);
      return const PlaybackCommandResult.executed();
    }
    if (_state == Media3SessionState.ready && _activeSessionId != null) {
      _inFlightPlayingToken++;
      _inFlightPlaying = null;
      final sessionId = _activeSessionId!;
      final generation = _generation;
      final sourceGeneration = _sourceGeneration;
      try {
        final result = await _transport.pause(sessionId);
        if (_state == Media3SessionState.disposed ||
            generation != _generation ||
            _activeSessionId != sessionId) {
          return const PlaybackCommandResult.staleSession();
        }
        if (result.isExecuted) {
          _snapshot = _snapshot.copyWith(playing: false);
        }
        return PlaybackCommandResult.fromMedia3(result);
      } catch (error, stackTrace) {
        if (_state != Media3SessionState.disposed && generation == _generation) {
          _emitEvent(
            PlaybackErrorEvent(
              error: error,
              stackTrace: stackTrace,
              fatal: false,
              sourceGeneration: sourceGeneration,
            ),
          );
        }
        return PlaybackCommandResult.failed(error.toString());
      }
    }
    _snapshot = _snapshot.copyWith(playing: false);
    return const PlaybackCommandResult.executed();
  }

  Future<PlaybackCommandResult> seek(Duration position) async {
    if (_state == Media3SessionState.disposed) {
      return const PlaybackCommandResult.staleSession();
    }
    validatePosition(position);
    if (_state == Media3SessionState.closing) {
      return const PlaybackCommandResult.staleSession();
    }
    if (_state == Media3SessionState.opening) {
      _pendingSeek = position;
      _snapshot = _snapshot.copyWith(position: position, completed: false);
      return const PlaybackCommandResult.executed();
    }
    if (_state == Media3SessionState.ready && _activeSessionId != null) {
      _inFlightSeekToken++;
      _inFlightSeek = null;
      final sessionId = _activeSessionId!;
      final generation = _generation;
      final sourceGeneration = _sourceGeneration;
      try {
        final result = await _transport.seek(sessionId, position);
        if (_state == Media3SessionState.disposed ||
            generation != _generation ||
            _activeSessionId != sessionId) {
          return const PlaybackCommandResult.staleSession();
        }
        if (result.isExecuted) {
          _snapshot = _snapshot.copyWith(position: position, completed: false);
        }
        return PlaybackCommandResult.fromMedia3(result);
      } catch (error, stackTrace) {
        if (_state != Media3SessionState.disposed && generation == _generation) {
          _emitEvent(
            PlaybackErrorEvent(
              error: error,
              stackTrace: stackTrace,
              fatal: false,
              sourceGeneration: sourceGeneration,
            ),
          );
        }
        return PlaybackCommandResult.failed(error.toString());
      }
    }
    _snapshot = _snapshot.copyWith(position: position, completed: false);
    return const PlaybackCommandResult.executed();
  }

  Future<PlaybackCommandResult> setSpeed(double speed) async {
    if (_state == Media3SessionState.disposed) {
      return const PlaybackCommandResult.staleSession();
    }
    validateSpeed(speed);
    if (_state == Media3SessionState.closing) {
      return const PlaybackCommandResult.staleSession();
    }
    if (_state == Media3SessionState.opening) {
      _pendingSpeed = speed;
      _snapshot = _snapshot.copyWith(
        speed: speed,
        effectiveSpeed: speed,
        temporarySpeedBoost: false,
      );
      return const PlaybackCommandResult.executed();
    }
    if (_state == Media3SessionState.ready && _activeSessionId != null) {
      _inFlightSpeedToken++;
      _inFlightSpeed = null;
      final sessionId = _activeSessionId!;
      final generation = _generation;
      final sourceGeneration = _sourceGeneration;
      try {
        final result = await _transport.setSpeed(sessionId, speed);
        if (_state == Media3SessionState.disposed ||
            generation != _generation ||
            _activeSessionId != sessionId) {
          return const PlaybackCommandResult.staleSession();
        }
        if (result.isExecuted) {
          _snapshot = _snapshot.copyWith(
            speed: speed,
            effectiveSpeed: speed,
            temporarySpeedBoost: false,
          );
        }
        return PlaybackCommandResult.fromMedia3(result);
      } catch (error, stackTrace) {
        if (_state != Media3SessionState.disposed && generation == _generation) {
          _emitEvent(
            PlaybackErrorEvent(
              error: error,
              stackTrace: stackTrace,
              fatal: false,
              sourceGeneration: sourceGeneration,
            ),
          );
        }
        return PlaybackCommandResult.failed(error.toString());
      }
    }
    _snapshot = _snapshot.copyWith(
      speed: speed,
      effectiveSpeed: speed,
      temporarySpeedBoost: false,
    );
    return const PlaybackCommandResult.executed();
  }

  Future<PlaybackCommandResult> setLocked(bool locked) async {
    if (_state == Media3SessionState.disposed || _replacing) {
      return const PlaybackCommandResult.staleSession();
    }
    if (_state == Media3SessionState.opening) {
      if (!locked && _pendingLock == true) {
        _pendingLock = null;
        return const PlaybackCommandResult.executed();
      }
      _pendingLock = locked;
      return const PlaybackCommandResult.executed();
    }
    if (_state == Media3SessionState.closing) {
      final startGeneration = _generation;
      final closingFuture = _closedCompleter?.future;
      if (closingFuture != null) {
        await closingFuture;
      }
      if (_state == Media3SessionState.disposed ||
          _replacing ||
          startGeneration != _generation) {
        return const PlaybackCommandResult.staleSession();
      }
      return !locked
          ? const PlaybackCommandResult.executed()
          : const PlaybackCommandResult.staleSession();
    }
    if (_state == Media3SessionState.ready && _activeSessionId != null) {
      return _enqueueLockCommand(
        _generation,
        _activeSessionId!,
        locked,
        sourceGeneration: _sourceGeneration,
      );
    }
    return const PlaybackCommandResult.unsupported(
      'No active Media3 session',
    );
  }

  Future<PlaybackCommandResult> _enqueueLockCommand(
    int generation,
    int sessionId,
    bool locked, {
    int? sourceGeneration,
  }) {
    final previous = _lockChain;
    final token = ++_inFlightLockToken;
    _inFlightLock = locked;

    Future<PlaybackCommandResult> run() async {
      try {
        if (previous != null) {
          try {
            await previous;
          } catch (_) {}
        }
        if (_state == Media3SessionState.disposed ||
            generation != _generation ||
            _activeSessionId != sessionId ||
            _state != Media3SessionState.ready) {
          return const PlaybackCommandResult.staleSession();
        }
        final result = await _transport.setLocked(sessionId, locked);
        if (_state == Media3SessionState.disposed ||
            generation != _generation ||
            _activeSessionId != sessionId) {
          return const PlaybackCommandResult.staleSession();
        }
        return PlaybackCommandResult.fromMedia3(result);
      } catch (error, stackTrace) {
        if (_state != Media3SessionState.disposed &&
            generation == _generation &&
            _activeSessionId == sessionId) {
          _emitEvent(
            PlaybackErrorEvent(
              error: error,
              stackTrace: stackTrace,
              fatal: false,
              sourceGeneration: sourceGeneration,
            ),
          );
        }
        return PlaybackCommandResult.failed(error.toString());
      } finally {
        if (_inFlightLockToken == token) {
          _inFlightLock = null;
        }
      }
    }

    final future = run();
    _lockChain = future.then<void>((_) {}, onError: (_, _) {});
    return future;
  }

  Future<PlaybackCommandResult> close() async {
    if (_state == Media3SessionState.disposed || _replacing) {
      return const PlaybackCommandResult.staleSession();
    }
    final sessionId = _activeSessionId;
    if (sessionId == null && _state != Media3SessionState.opening) {
      return const PlaybackCommandResult.staleSession();
    }
    final generation = _generation;
    final sourceGeneration = _sourceGeneration;
    final sessionClosedCompleter = _closedCompleter;
    _clearPendingIntents();
    _clearInFlightIntents();
    _setState(Media3SessionState.closing);

    if (sessionId == null) {
      _snapshot = _snapshot.copyWith(playing: false, buffering: false);
      _setState(Media3SessionState.idle);
      _completeClosed(sessionClosedCompleter);
      return const PlaybackCommandResult.executed();
    }
    if (!_markCloseRequested(sessionId)) {
      return const PlaybackCommandResult.executed();
    }
    try {
      final result = await _transport.close(sessionId);
      if (!result.isExecuted) {
        _completeClosed(sessionClosedCompleter);
      }
      if (_state != Media3SessionState.disposed &&
          generation == _generation &&
          _activeSessionId == sessionId &&
          !result.isExecuted) {
        _activeSessionId = null;
        _cleanupCloseTracking(sessionId);
        _snapshot = _snapshot.copyWith(playing: false, buffering: false);
        _setState(Media3SessionState.idle);
      }
      return PlaybackCommandResult.fromMedia3(result);
    } catch (error, stackTrace) {
      _completeClosed(sessionClosedCompleter);
      if (_state != Media3SessionState.disposed &&
          generation == _generation &&
          _activeSessionId == sessionId) {
        _activeSessionId = null;
        _cleanupCloseTracking(sessionId);
        _snapshot = _snapshot.copyWith(playing: false, buffering: false);
        _setState(Media3SessionState.failed);
        _emitEvent(
          PlaybackErrorEvent(
            error: error,
            stackTrace: stackTrace,
            fatal: false,
            sourceGeneration: sourceGeneration,
          ),
        );
      }
      return PlaybackCommandResult.failed(error.toString());
    }
  }

  Future<void> _safeCloseTransport(int sessionId) async {
    try {
      await _transport.close(sessionId);
    } catch (_) {}
  }

  void _handleEvent(
    int generation,
    Media3Event event, {
    int? sourceGeneration,
    Completer<void>? closedCompleter,
  }) {
    if (event is Media3ClosedEvent) {
      if (_state == Media3SessionState.disposed ||
          generation != _generation ||
          _activeSessionId != event.sessionId) {
        _cleanupCloseTracking(event.sessionId);
        _completeClosed(closedCompleter);
        return;
      }
      _clearPendingIntents();
      _clearInFlightIntents();
      _activeSessionId = null;
      _cleanupCloseTracking(event.sessionId);
      _snapshot = PlaybackSnapshot(
        position: event.position,
        duration: event.duration ?? _snapshot.duration,
        buffered: _snapshot.buffered,
        speed: event.speed,
        effectiveSpeed: event.speed,
        temporarySpeedBoost: false,
        playing: false,
        buffering: false,
        completed: event.completed,
      );
      _setState(
        event.reason == Media3CloseReason.failed
            ? Media3SessionState.failed
            : Media3SessionState.idle,
      );
      _emitEvent(
        PlaybackClosedEvent(
          reason: switch (event.reason) {
            Media3CloseReason.completed => PlaybackCloseReason.completed,
            Media3CloseReason.closed => PlaybackCloseReason.closed,
            Media3CloseReason.failed => PlaybackCloseReason.failed,
          },
          snapshot: _snapshot,
          error: event.error,
          sourceGeneration: sourceGeneration,
        ),
      );
      _completeClosed(closedCompleter);
      return;
    }

    if (_state == Media3SessionState.disposed || generation != _generation) {
      return;
    }
    final activeSessionId = _activeSessionId;
    if (activeSessionId == null || event.sessionId != activeSessionId) {
      return;
    }

    switch (event) {
      case Media3ReadyEvent():
        if (_state == Media3SessionState.opening) {
          _setState(Media3SessionState.ready);
          _emitEvent(PlaybackReadyEvent(sourceGeneration: sourceGeneration));
          _flushPendingIntents(
            generation,
            event.sessionId,
            sourceGeneration: sourceGeneration,
          );
        }
      case Media3SnapshotEvent():
        final wasOpening = _state == Media3SessionState.opening;
        if (wasOpening) {
          _setState(Media3SessionState.ready);
          _emitEvent(PlaybackReadyEvent(sourceGeneration: sourceGeneration));
        }
        final guardedPosition = _pendingSeek ?? _inFlightSeek;
        final guardedSpeed = _pendingSpeed ?? _inFlightSpeed;
        final guardedPlaying = _pendingPlaying ?? _inFlightPlaying;
        if (wasOpening) {
          _flushPendingIntents(
            generation,
            event.sessionId,
            sourceGeneration: sourceGeneration,
          );
        }
        _snapshot = PlaybackSnapshot(
          position: guardedPosition ?? event.position,
          duration: event.duration ?? _snapshot.duration,
          buffered: _snapshot.buffered,
          speed: guardedSpeed ?? event.speed,
          effectiveSpeed: guardedSpeed ?? event.effectiveSpeed,
          temporarySpeedBoost:
              guardedSpeed != null ? false : event.temporarySpeedBoost,
          playing: guardedPlaying ?? event.playing,
          buffering: event.buffering,
          completed: false,
        );
        _emitSnapshot(sourceGeneration: sourceGeneration);
      case Media3SeekEvent():
        _inFlightSeekToken++;
        _inFlightSeek = null;
        _snapshot = _snapshot.copyWith(position: event.position);
        _emitEvent(
          PlaybackSeekEvent(
            position: event.position,
            reason: switch (event.reason) {
              Media3SeekReason.seek => PlaybackSeekReason.seek,
              Media3SeekReason.seekAdjustment =>
                PlaybackSeekReason.seekAdjustment,
            },
            sourceGeneration: sourceGeneration,
          ),
        );
      case Media3LockEvent():
        _emitEvent(
          PlaybackLockEvent(
            locked: event.locked,
            sourceGeneration: sourceGeneration,
          ),
        );
      case Media3FullscreenEvent():
        _emitEvent(
          PlaybackFullscreenRequestEvent(sourceGeneration: sourceGeneration),
        );
      case Media3BackEvent():
        _emitEvent(
          PlaybackBackRequestEvent(sourceGeneration: sourceGeneration),
        );
      case Media3ClosedEvent():
        break;
    }
  }

  void _flushPendingIntents(
    int generation,
    int sessionId, {
    int? sourceGeneration,
  }) {
    final seek = _pendingSeek;
    final speed = _pendingSpeed;
    final lock = _pendingLock;
    final playing = _pendingPlaying;
    _clearPendingIntents();
    if (seek == null && speed == null && lock == null && playing == null) {
      return;
    }

    int? seekToken;
    int? speedToken;
    int? playingToken;
    if (seek != null) {
      seekToken = ++_inFlightSeekToken;
      _inFlightSeek = seek;
    }
    if (speed != null) {
      speedToken = ++_inFlightSpeedToken;
      _inFlightSpeed = speed;
    }
    if (playing != null) {
      playingToken = ++_inFlightPlayingToken;
      _inFlightPlaying = playing;
    }

    if (seek != null) {
      final token = seekToken!;
      unawaited(() async {
        try {
          await _transport.seek(sessionId, seek);
        } catch (error, stackTrace) {
          if (_state != Media3SessionState.disposed &&
              generation == _generation &&
              _activeSessionId == sessionId) {
            _emitEvent(
              PlaybackErrorEvent(
                error: error,
                stackTrace: stackTrace,
                fatal: false,
                sourceGeneration: sourceGeneration,
              ),
            );
          }
        } finally {
          if (_inFlightSeekToken == token) {
            _inFlightSeek = null;
          }
        }
      }());
    }

    if (speed != null) {
      final token = speedToken!;
      unawaited(() async {
        try {
          await _transport.setSpeed(sessionId, speed);
        } catch (error, stackTrace) {
          if (_state != Media3SessionState.disposed &&
              generation == _generation &&
              _activeSessionId == sessionId) {
            _emitEvent(
              PlaybackErrorEvent(
                error: error,
                stackTrace: stackTrace,
                fatal: false,
                sourceGeneration: sourceGeneration,
              ),
            );
          }
        } finally {
          if (_inFlightSpeedToken == token) {
            _inFlightSpeed = null;
          }
        }
      }());
    }

    if (lock != null) {
      unawaited(
        _enqueueLockCommand(
          generation,
          sessionId,
          lock,
          sourceGeneration: sourceGeneration,
        ),
      );
    }

    if (playing != null) {
      final token = playingToken!;
      unawaited(() async {
        try {
          final result = playing
              ? await _transport.play(sessionId)
              : await _transport.pause(sessionId);
          if (_state != Media3SessionState.disposed &&
              generation == _generation &&
              _activeSessionId == sessionId &&
              playing &&
              result.isRejectedForeground &&
              _inFlightPlayingToken == token) {
            _snapshot = _snapshot.copyWith(playing: false, buffering: false);
            _emitSnapshot(sourceGeneration: sourceGeneration);
          }
        } catch (error, stackTrace) {
          if (_state != Media3SessionState.disposed &&
              generation == _generation &&
              _activeSessionId == sessionId) {
            _emitEvent(
              PlaybackErrorEvent(
                error: error,
                stackTrace: stackTrace,
                fatal: false,
                sourceGeneration: sourceGeneration,
              ),
            );
          }
        } finally {
          if (_inFlightPlayingToken == token) {
            _inFlightPlaying = null;
          }
        }
      }());
    }
  }

  Future<void> dispose() async {
    if (_state == Media3SessionState.disposed) {
      return;
    }
    final sessionId = _activeSessionId;
    final sessionClosedCompleter = _closedCompleter;
    _generation++;
    _replacing = false;
    _preparation = null;
    _openingCommand = null;
    _clearPendingIntents();
    _clearInFlightIntents();
    _activeSessionId = null;
    _setState(Media3SessionState.disposed);
    if (sessionId != null && _markCloseRequested(sessionId)) {
      await _safeCloseTransport(sessionId);
    }
    _completeClosed(sessionClosedCompleter);
    await _events.close();
  }
}
