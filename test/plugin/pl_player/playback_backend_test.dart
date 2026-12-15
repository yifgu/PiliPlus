import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/media3_playback_backend.dart';
import 'package:PiliPlus/plugin/pl_player/media3_player.dart';
import 'package:PiliPlus/plugin/pl_player/media3_protocol.dart';
import 'package:PiliPlus/plugin/pl_player/media3_session_manager.dart';
import 'package:PiliPlus/plugin/pl_player/mpv_playback_backend.dart';
import 'package:PiliPlus/plugin/pl_player/playback_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

class _FakePlayer extends Fake implements Player {
  _FakePlayer({PlayerState? initialState})
    : _state = initialState ?? PlayerState();

  final PlayerState _state;
  final List<String> commands = [];
  Duration? lastSeekPosition;
  double? lastSetRate;
  bool disposed = false;

  final playingController = StreamController<bool>.broadcast();
  final completedController = StreamController<bool>.broadcast();
  final positionController = StreamController<Duration>.broadcast();
  final durationController = StreamController<Duration>.broadcast();
  final bufferingController = StreamController<bool>.broadcast();
  final bufferController = StreamController<Duration>.broadcast();
  final errorController = StreamController<String>.broadcast();

  @override
  PlayerState get state => _state;

  @override
  late final PlayerStream stream = PlayerStream(
    const Stream<Playlist>.empty(),
    playingController.stream,
    completedController.stream,
    positionController.stream,
    durationController.stream,
    bufferingController.stream,
    bufferController.stream,
    const Stream<AudioParams>.empty(),
    const Stream<VideoParams>.empty(),
    const Stream<Track>.empty(),
    const Stream<Tracks>.empty(),
    const Stream<(int, int)>.empty(),
    const Stream<Subtitle>.empty(),
    const Stream<PlayerLog>.empty(),
    errorController.stream,
  );

  @override
  Future<void> play({bool synchronized = true}) async {
    commands.add('play');
    _state
      ..playing = true
      ..completed = false;
  }

  @override
  Future<void> pause({bool synchronized = true}) async {
    commands.add('pause');
    _state.playing = false;
  }

  @override
  Future<void> seek(Duration duration, {bool synchronized = true}) async {
    commands.add('seek');
    lastSeekPosition = duration;
    _state
      ..position = duration
      ..completed = false;
  }

  @override
  Future<void> setRate(double rate, {bool synchronized = true}) async {
    commands.add('speed');
    lastSetRate = rate;
    _state.rate = rate;
  }

  @override
  Future<void> stop({bool open = false, bool synchronized = true}) async {
    commands.add('close');
    _state
      ..playing = false
      ..buffering = false;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await disposeStreams();
  }

  Future<void> disposeStreams() {
    return Future.wait([
      playingController.close(),
      completedController.close(),
      positionController.close(),
      durationController.close(),
      bufferingController.close(),
      bufferController.close(),
      errorController.close(),
    ]);
  }

  void emitPlaying(bool value) {
    _state.playing = value;
    playingController.add(value);
  }

  void emitCompleted(bool value) {
    _state.completed = value;
    completedController.add(value);
  }

  void emitPosition(Duration value) {
    _state.position = value;
    positionController.add(value);
  }

  void emitDuration(Duration value) {
    _state.duration = value;
    durationController.add(value);
  }

  void emitBuffering(bool value) {
    _state.buffering = value;
    bufferingController.add(value);
  }

  void emitBuffer(Duration value) {
    _state.buffer = value;
    bufferController.add(value);
  }

  void emitError(String value) {
    errorController.add(value);
  }
}

class _FakeMedia3Transport implements Media3Transport {
  int _nextSessionId = 0;
  final List<String> commands = [];
  final List<(String method, int sessionId, Object? arg)> commandLog = [];
  final List<(int sessionId, Media3OpenRequest request)> openRequests = [];
  final Map<int, void Function(Media3Event event)> _handlers = {};
  final Map<int, Completer<Media3ClosedEvent>> _closedCompleters = {};

  Future<Media3OpenSession> Function(
    int sessionId,
    Media3OpenRequest request,
    void Function(Media3Event event)? onEvent,
  )?
  openOverride;
  Future<Media3CommandResult> Function(int sessionId, Duration position)?
  seekOverride;
  Future<Media3CommandResult> Function(int sessionId, double speed)?
  speedOverride;

  Media3CommandResult nextOpenResult = const Media3CommandResult.executed();
  Media3CommandResult nextPlayResult = const Media3CommandResult.executed();
  Media3CommandResult nextPauseResult = const Media3CommandResult.executed();
  Media3CommandResult nextSeekResult = const Media3CommandResult.executed();
  Media3CommandResult nextSpeedResult = const Media3CommandResult.executed();
  Media3CommandResult nextLockResult = const Media3CommandResult.executed();
  Media3CommandResult nextCloseResult = const Media3CommandResult.executed();
  bool autoEmitClosedOnClose = false;

  @override
  int allocateSessionId() => ++_nextSessionId;

  @override
  Future<Media3OpenSession> open(
    Media3OpenRequest request, {
    int? sessionId,
    void Function(Media3Event event)? onEvent,
  }) {
    final resolvedId = sessionId ?? allocateSessionId();
    commands.add('open');
    commandLog.add(('open', resolvedId, request));
    openRequests.add((resolvedId, request));
    if (onEvent != null) {
      _handlers[resolvedId] = onEvent;
    }
    final completer = Completer<Media3ClosedEvent>();
    _closedCompleters[resolvedId] = completer;

    final override = openOverride;
    if (override != null) {
      return override(resolvedId, request, onEvent);
    }

    if (!nextOpenResult.isExecuted && !completer.isCompleted) {
      completer.complete(
        Media3ClosedEvent(
          sessionId: resolvedId,
          reason: Media3CloseReason.closed,
          position: request.position,
          duration: null,
          speed: request.speed,
        ),
      );
    }

    return Future<Media3OpenSession>.value(
      Media3OpenSession(
        sessionId: resolvedId,
        openResult: nextOpenResult,
        closed: completer.future,
      ),
    );
  }

  Completer<Media3ClosedEvent>? closedCompleterFor(int sessionId) =>
      _closedCompleters[sessionId];

  void emitEvent(int sessionId, Media3Event event) {
    _handlers[sessionId]?.call(event);
    if (event is Media3ClosedEvent) {
      final completer = _closedCompleters[sessionId];
      if (completer != null && !completer.isCompleted) {
        completer.complete(event);
      }
    }
  }

  @override
  Future<Media3CommandResult> play(int sessionId) async {
    commands.add('play');
    commandLog.add(('play', sessionId, null));
    return nextPlayResult;
  }

  @override
  Future<Media3CommandResult> pause(int sessionId) async {
    commands.add('pause');
    commandLog.add(('pause', sessionId, null));
    return nextPauseResult;
  }

  @override
  Future<Media3CommandResult> seek(int sessionId, Duration position) async {
    commands.add('seek');
    commandLog.add(('seek', sessionId, position));
    if (seekOverride != null) {
      return seekOverride!(sessionId, position);
    }
    return nextSeekResult;
  }

  @override
  Future<Media3CommandResult> setSpeed(int sessionId, double speed) async {
    commands.add('speed');
    commandLog.add(('speed', sessionId, speed));
    if (speedOverride != null) {
      return speedOverride!(sessionId, speed);
    }
    return nextSpeedResult;
  }

  @override
  Future<Media3CommandResult> setLocked(int sessionId, bool locked) async {
    commands.add('lock');
    commandLog.add(('lock', sessionId, locked));
    return nextLockResult;
  }

  @override
  Future<Media3CommandResult> close(int sessionId) async {
    commands.add('close');
    commandLog.add(('close', sessionId, null));
    if (autoEmitClosedOnClose && nextCloseResult.isExecuted) {
      emitEvent(
        sessionId,
        Media3ClosedEvent(
          sessionId: sessionId,
          reason: Media3CloseReason.closed,
          position: Duration.zero,
          duration: null,
          speed: 1.0,
        ),
      );
    }
    return nextCloseResult;
  }
}

class _BackendHarness {
  _BackendHarness({
    required this.backend,
    required this.expectedType,
    required this.ensureReady,
    required this.emitSnapshot,
    required this.recordedCommands,
    required this.dispose,
  });

  final PlaybackBackend backend;
  final PlaybackBackendType expectedType;
  final Future<void> Function() ensureReady;
  final void Function({
    required Duration position,
    required Duration duration,
    required bool playing,
    required bool buffering,
  })
  emitSnapshot;
  final List<String> Function() recordedCommands;
  final Future<void> Function() dispose;
}

Media3OpenRequest _defaultOpenRequest(Duration position, double speed) =>
    Media3OpenRequest(
      video: 'https://video.example/video.m4s',
      audio: 'https://audio.example/audio.m4s',
      position: position,
      speed: speed,
      headers: const {'User-Agent': 'PiliPlus'},
    );

void runBackendContractTests(
  String name,
  _BackendHarness Function() createHarness,
) {
  group('$name shared contract', () {
    late _BackendHarness harness;

    setUp(() {
      harness = createHarness();
    });

    tearDown(() async {
      await harness.dispose();
    });

    test('play resolves immediately without waiting for close', () async {
      var closedCompleted = false;
      final playFuture = harness.backend.play();
      final closedFuture = harness.backend.closed;
      unawaited(closedFuture.then((_) => closedCompleted = true));

      final result = await playFuture;
      await Future<void>.delayed(Duration.zero);

      expect(result.isExecuted, isTrue);
      expect(closedCompleted, isFalse);
    });

    test('executes play, pause, seek, setSpeed, setLocked and close', () async {
      await harness.ensureReady();
      final events = <PlaybackEvent>[];
      final sub = harness.backend.events.listen(events.add);
      addTearDown(sub.cancel);

      expect((await harness.backend.play()).isExecuted, isTrue);
      expect(harness.backend.snapshot.playing, isTrue);

      expect((await harness.backend.pause()).isExecuted, isTrue);
      expect(harness.backend.snapshot.playing, isFalse);

      const target = Duration(seconds: 42);
      expect((await harness.backend.seek(target)).isExecuted, isTrue);
      expect(harness.backend.snapshot.position, target);

      expect((await harness.backend.setSpeed(1.5)).isExecuted, isTrue);
      expect(harness.backend.snapshot.speed, 1.5);

      expect((await harness.backend.setLocked(true)).isExecuted, isTrue);
      expect((await harness.backend.setLocked(false)).isExecuted, isTrue);

      expect((await harness.backend.close()).isExecuted, isTrue);
      await harness.backend.closed;
      await Future<void>.delayed(Duration.zero);

      expect(
        harness.recordedCommands(),
        containsAll(['play', 'pause', 'seek', 'speed', 'close']),
      );
      expect(
        events.whereType<PlaybackClosedEvent>().single.reason,
        PlaybackCloseReason.closed,
      );
    });

    test('updates snapshot for position, duration, playing, buffering and speed', () async {
      await harness.ensureReady();
      final snapshots = <PlaybackSnapshot>[];
      final sub = harness.backend.events.listen((event) {
        if (event is PlaybackSnapshotEvent) {
          snapshots.add(event.snapshot);
        }
      });
      addTearDown(sub.cancel);

      await harness.backend.setSpeed(1.25);
      harness.emitSnapshot(
        position: const Duration(seconds: 25),
        duration: const Duration(minutes: 2),
        playing: true,
        buffering: true,
      );
      await Future<void>.delayed(Duration.zero);

      expect(harness.backend.snapshot.position, const Duration(seconds: 25));
      expect(harness.backend.snapshot.duration, const Duration(minutes: 2));
      expect(harness.backend.snapshot.playing, isTrue);
      expect(harness.backend.snapshot.buffering, isTrue);
      expect(harness.backend.snapshot.speed, 1.25);
      expect(snapshots, isNotEmpty);

      harness.emitSnapshot(
        position: const Duration(seconds: 26),
        duration: const Duration(minutes: 2),
        playing: false,
        buffering: false,
      );
      await Future<void>.delayed(Duration.zero);

      expect(harness.backend.snapshot.playing, isFalse);
      expect(harness.backend.snapshot.buffering, isFalse);
      expect(harness.backend.snapshot.position, const Duration(seconds: 26));
    });

    test('reports capabilities matrix for VOD, live, audio-only and desktop', () {
      final isMpv = harness.expectedType == PlaybackBackendType.mpv;
      expect(harness.backend.type, harness.expectedType);

      void expectMpvOnly(PlaybackCapabilities caps, bool expected) {
        expect(caps.supportsScreenshot, expected ? isTrue : isFalse);
        expect(caps.supportsSubtitles, expected ? isTrue : isFalse);
        expect(caps.supportsDanmaku, expected ? isTrue : isFalse);
        expect(caps.supportsShaders, expected ? isTrue : isFalse);
        expect(caps.supportsPip, expected ? isTrue : isFalse);
        expect(caps.supportsDesktopPip, expected ? isTrue : isFalse);
        expect(caps.supportsBackgroundPlay, expected ? isTrue : isFalse);
        expect(caps.supportsAudioOnlySwitch, expected ? isTrue : isFalse);
        expect(caps.supportsPlayerVolume, expected ? isTrue : isFalse);
        expect(caps.supportsMute, expected ? isTrue : isFalse);
        expect(caps.supportsRotate, expected ? isTrue : isFalse);
        expect(caps.supportsPlaybackInfo, expected ? isTrue : isFalse);
        expect(caps.supportsSponsorBlock, expected ? isTrue : isFalse);
      }

      final vod = harness.backend.capabilities(
        isLive: false,
        onlyPlayAudio: false,
        isDesktop: false,
      );
      expect(vod.canPlayPause, isTrue);
      expect(vod.canSeek, isTrue);
      expect(vod.canChangeSpeed, isTrue);
      expect(vod.canLockControls, isTrue);
      expect(vod.supportsScreenshot, isMpv);
      expect(vod.supportsSubtitles, isMpv);
      expect(vod.supportsDanmaku, isMpv);
      expect(vod.supportsShaders, isMpv);
      expect(vod.supportsPip, isMpv);
      expect(vod.supportsDesktopPip, isFalse);
      expect(vod.supportsBackgroundPlay, isMpv);
      expect(vod.supportsAudioOnlySwitch, isMpv);
      expect(vod.supportsPlayerVolume, isMpv);
      expect(vod.supportsMute, isMpv);
      expect(vod.supportsRotate, isFalse);
      expect(vod.supportsPlaybackInfo, isMpv);
      expect(vod.supportsSponsorBlock, isMpv);

      final live = harness.backend.capabilities(
        isLive: true,
        onlyPlayAudio: false,
        isDesktop: false,
      );
      expect(live.canPlayPause, isTrue);
      expect(live.canSeek, isFalse);
      expect(live.canChangeSpeed, isFalse);
      expect(live.supportsSubtitles, isFalse);
      expect(live.supportsAudioOnlySwitch, isFalse);
      expect(live.supportsSponsorBlock, isFalse);
      expect(live.supportsDanmaku, isMpv);

      final audioOnly = harness.backend.capabilities(
        isLive: false,
        onlyPlayAudio: true,
        isDesktop: false,
      );
      expect(audioOnly.supportsScreenshot, isFalse);
      expect(audioOnly.supportsPip, isFalse);
      expect(audioOnly.supportsShaders, isFalse);
      expect(audioOnly.supportsDesktopPip, isFalse);

      final desktop = harness.backend.capabilities(
        isLive: false,
        onlyPlayAudio: false,
        isDesktop: true,
      );
      expect(desktop.supportsPip, isFalse);
      expect(desktop.supportsDesktopPip, isMpv);
      expect(desktop.supportsRotate, isMpv);
      expect(desktop.supportsScreenshot, isMpv);
      expect(desktop.supportsSubtitles, isMpv);
      expect(desktop.supportsDanmaku, isMpv);
      expect(desktop.supportsShaders, isMpv);
      expect(desktop.supportsBackgroundPlay, isMpv);
      expect(desktop.supportsPlayerVolume, isMpv);
      expect(desktop.supportsMute, isMpv);
      expect(desktop.supportsPlaybackInfo, isMpv);

      if (!isMpv) {
        expectMpvOnly(vod, false);
        expectMpvOnly(live, false);
        expectMpvOnly(audioOnly, false);
        expectMpvOnly(desktop, false);
      }
    });
  });
}

void main() {
  runBackendContractTests('MpvPlaybackBackend', () {
    final player = _FakePlayer();
    final backend = MpvPlaybackBackend(player: player, ownsPlayer: true);
    return _BackendHarness(
      backend: backend,
      expectedType: PlaybackBackendType.mpv,
      ensureReady: () async {},
      emitSnapshot: ({
        required Duration position,
        required Duration duration,
        required bool playing,
        required bool buffering,
      }) {
        player
          ..emitPosition(position)
          ..emitDuration(duration)
          ..emitPlaying(playing)
          ..emitBuffering(buffering);
      },
      recordedCommands: () => player.commands,
      dispose: backend.dispose,
    );
  });

  runBackendContractTests('Media3PlaybackBackend', () {
    final transport = _FakeMedia3Transport()..autoEmitClosedOnClose = true;
    final manager = Media3SessionManager(
      prepareSource: (_) async => true,
      buildOpenRequest: _defaultOpenRequest,
      transport: transport,
    );
    final backend = Media3PlaybackBackend(manager);
    return _BackendHarness(
      backend: backend,
      expectedType: PlaybackBackendType.media3,
      ensureReady: () async {
        await backend.play();
        final sessionId = manager.activeSessionId!;
        transport.emitEvent(sessionId, Media3ReadyEvent(sessionId: sessionId));
        await Future<void>.delayed(Duration.zero);
      },
      emitSnapshot: ({
        required Duration position,
        required Duration duration,
        required bool playing,
        required bool buffering,
      }) {
        final sessionId = manager.activeSessionId!;
        final speed = manager.snapshot.speed ?? 1.0;
        transport.emitEvent(
          sessionId,
          Media3SnapshotEvent(
            sessionId: sessionId,
            position: position,
            duration: duration,
            speed: speed,
            effectiveSpeed: speed,
            temporarySpeedBoost: false,
            playing: playing,
            buffering: buffering,
          ),
        );
      },
      recordedCommands: () => transport.commands,
      dispose: backend.dispose,
    );
  });

  group('Media3SessionManager state machine', () {
    late _FakeMedia3Transport transport;
    late List<Media3SessionState> states;
    late Media3SessionManager manager;
    late Media3PlaybackBackend backend;

    setUp(() {
      transport = _FakeMedia3Transport();
      states = [];
      manager = Media3SessionManager(
        prepareSource: (_) async => true,
        buildOpenRequest: _defaultOpenRequest,
        onStateChanged: states.add,
        transport: transport,
      );
      backend = Media3PlaybackBackend(manager);
    });

    tearDown(() async {
      await backend.dispose();
    });

    test('transitions idle -> opening -> ready -> closing -> idle -> disposed', () async {
      expect(manager.state, Media3SessionState.idle);
      expect(backend.isActive, isFalse);
      expect(backend.isReady, isFalse);

      final playResult = await backend.play();
      expect(playResult.isExecuted, isTrue);
      expect(manager.state, Media3SessionState.opening);
      expect(manager.isOpening, isTrue);
      expect(backend.isReady, isFalse);

      final sessionId = manager.activeSessionId!;
      transport.emitEvent(sessionId, Media3ReadyEvent(sessionId: sessionId));
      expect(manager.state, Media3SessionState.ready);
      expect(backend.isActive, isTrue);
      expect(backend.isReady, isTrue);

      final closeResult = await backend.close();
      expect(closeResult.isExecuted, isTrue);
      expect(manager.state, Media3SessionState.closing);

      transport.emitEvent(
        sessionId,
        Media3ClosedEvent(
          sessionId: sessionId,
          reason: Media3CloseReason.closed,
          position: const Duration(seconds: 5),
          duration: const Duration(seconds: 60),
          speed: 1.0,
        ),
      );
      await backend.closed;
      expect(manager.state, Media3SessionState.idle);
      expect(backend.isActive, isFalse);

      await backend.dispose();
      expect(manager.state, Media3SessionState.disposed);
      expect(states, [
        Media3SessionState.opening,
        Media3SessionState.ready,
        Media3SessionState.closing,
        Media3SessionState.idle,
        Media3SessionState.disposed,
      ]);

      expect((await backend.play()).isStaleSession, isTrue);
      expect((await backend.pause()).isStaleSession, isTrue);
      expect((await backend.seek(Duration.zero)).isStaleSession, isTrue);
      expect((await backend.setSpeed(1.0)).isStaleSession, isTrue);
      expect((await backend.setLocked(true)).isStaleSession, isTrue);
      expect((await backend.close()).isStaleSession, isTrue);
    });

    test('transitions opening -> idle on rejectedForeground and opening -> failed on open throw', () async {
      transport.nextOpenResult = const Media3CommandResult.rejectedForeground(
        'Backgrounded',
      );
      final rejected = await backend.play();
      expect(rejected.isRejectedForeground, isTrue);
      expect(manager.state, Media3SessionState.idle);
      expect(manager.snapshot.playing, isFalse);
      expect(manager.snapshot.buffering, isFalse);
      await backend.closed;

      final events = <PlaybackEvent>[];
      final sub = backend.events.listen(events.add);
      addTearDown(sub.cancel);

      transport.openOverride = (_, _, _) async => throw StateError('Native crash');
      final failed = await backend.play();
      expect(failed.isFailed, isTrue);
      expect(manager.state, Media3SessionState.failed);
      expect(manager.snapshot.playing, isFalse);
      await backend.closed;
      await Future<void>.delayed(Duration.zero);

      final errorEvent = events.whereType<PlaybackErrorEvent>().single;
      expect(errorEvent.fatal, isTrue);
      expect(errorEvent.error, isA<StateError>());
    });

    test('coalesces startup commands during opening and flushes seek -> speed -> lock -> playing', () async {
      await backend.play();
      expect(manager.state, Media3SessionState.opening);
      final sessionId = manager.activeSessionId!;

      await backend.seek(const Duration(seconds: 10));
      await backend.seek(const Duration(seconds: 25));
      await backend.setSpeed(1.25);
      await backend.setSpeed(2.0);
      await backend.setLocked(true);
      await backend.setLocked(false);
      await backend.pause();
      await backend.play();

      expect(
        transport.commandLog.where((entry) => entry.$1 != 'open'),
        isEmpty,
      );

      transport.emitEvent(sessionId, Media3ReadyEvent(sessionId: sessionId));
      await Future<void>.delayed(Duration.zero);

      final flushed = transport.commandLog
          .where((entry) => entry.$1 != 'open')
          .toList();
      expect(flushed, [
        ('seek', sessionId, const Duration(seconds: 25)),
        ('speed', sessionId, 2.0),
        ('lock', sessionId, false),
        ('play', sessionId, null),
      ]);
    });

    test('coalesces seek and speed during prepare into open request and flushes pause on ready', () async {
      final prepareCompleter = Completer<bool>();
      final localTransport = _FakeMedia3Transport();
      final localManager = Media3SessionManager(
        prepareSource: (_) => prepareCompleter.future,
        buildOpenRequest: _defaultOpenRequest,
        transport: localTransport,
      );
      addTearDown(localManager.dispose);

      final playFuture = localManager.play();
      await localManager.seek(const Duration(seconds: 15));
      await localManager.seek(const Duration(seconds: 30));
      await localManager.setSpeed(1.5);
      await localManager.setSpeed(1.75);
      await localManager.setLocked(true);
      await localManager.pause();

      prepareCompleter.complete(true);
      expect((await playFuture).isExecuted, isTrue);

      final (sessionId, openRequest) = localTransport.openRequests.single;
      expect(openRequest.position, const Duration(seconds: 30));
      expect(openRequest.speed, 1.75);
      expect(
        localTransport.commandLog.where((entry) => entry.$1 != 'open'),
        isEmpty,
      );

      localTransport.emitEvent(
        sessionId,
        Media3ReadyEvent(sessionId: sessionId),
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        localTransport.commandLog
            .where((entry) => entry.$1 != 'open')
            .toList(),
        [
          ('lock', sessionId, true),
          ('pause', sessionId, null),
        ],
      );
    });

    test('background open and background play stay paused without error or auto-replay', () async {
      final events = <PlaybackEvent>[];
      final sub = backend.events.listen(events.add);
      addTearDown(sub.cancel);

      transport.nextOpenResult = const Media3CommandResult.rejectedForeground(
        'Activity backgrounded',
      );
      final openRejected = await backend.play();
      expect(openRejected.isRejectedForeground, isTrue);
      expect(manager.state, Media3SessionState.idle);
      expect(manager.snapshot.playing, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(events.whereType<PlaybackErrorEvent>(), isEmpty);
      expect(transport.openRequests, hasLength(1));

      transport.nextOpenResult = const Media3CommandResult.executed();
      expect((await backend.play()).isExecuted, isTrue);
      final sessionId = manager.activeSessionId!;
      transport.emitEvent(sessionId, Media3ReadyEvent(sessionId: sessionId));
      await backend.pause();

      transport.nextPlayResult = const Media3CommandResult.rejectedForeground(
        'Activity backgrounded',
      );
      final playRejected = await backend.play();
      expect(playRejected.isRejectedForeground, isTrue);
      expect(manager.state, Media3SessionState.ready);
      expect(manager.snapshot.playing, isFalse);
      expect(manager.snapshot.buffering, isFalse);

      // Periodic snapshots or subsequent events never auto-replay a rejected play.
      final playCallsBeforeSnapshot = transport.commands
          .where((cmd) => cmd == 'play')
          .length;
      transport.emitEvent(
        sessionId,
        Media3SnapshotEvent(
          sessionId: sessionId,
          position: const Duration(seconds: 3),
          duration: const Duration(seconds: 60),
          speed: 1.0,
          effectiveSpeed: 1.0,
          temporarySpeedBoost: false,
          playing: false,
          buffering: false,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        transport.commands.where((cmd) => cmd == 'play'),
        hasLength(playCallsBeforeSnapshot),
      );
      expect(events.whereType<PlaybackErrorEvent>(), isEmpty);
    });

    test('startup play rejectedForeground clears playing without auto-replay', () async {
      final events = <PlaybackEvent>[];
      final sub = backend.events.listen(events.add);
      addTearDown(sub.cancel);

      transport.nextPlayResult = const Media3CommandResult.rejectedForeground();
      await backend.play();
      final sessionId = manager.activeSessionId!;
      await backend.play();

      transport.emitEvent(sessionId, Media3ReadyEvent(sessionId: sessionId));
      await Future<void>.delayed(Duration.zero);

      expect(manager.snapshot.playing, isFalse);
      expect(manager.snapshot.buffering, isFalse);
      expect(events.whereType<PlaybackErrorEvent>(), isEmpty);
    });

    test('stale sessionId and post-resetForSource events cannot mutate or resurrect', () async {
      await backend.play();
      final firstSessionId = manager.activeSessionId!;
      transport.emitEvent(
        firstSessionId,
        Media3ReadyEvent(sessionId: firstSessionId),
      );

      await manager.resetForSource(
        initialPosition: const Duration(seconds: 5),
        initialSpeed: 1.25,
        duration: const Duration(minutes: 3),
      );
      expect(manager.state, Media3SessionState.idle);

      // Late close from the old session while idle must not emit or alter state.
      final idleEvents = <PlaybackEvent>[];
      final sub = backend.events.listen(idleEvents.add);
      addTearDown(sub.cancel);

      transport.emitEvent(
        firstSessionId,
        Media3ClosedEvent(
          sessionId: firstSessionId,
          reason: Media3CloseReason.completed,
          position: const Duration(minutes: 3),
          duration: const Duration(minutes: 3),
          speed: 2.0,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(idleEvents, isEmpty);
      expect(manager.state, Media3SessionState.idle);
      expect(manager.snapshot.position, const Duration(seconds: 5));

      await backend.play();
      final secondSessionId = manager.activeSessionId!;
      expect(secondSessionId, isNot(firstSessionId));
      transport.emitEvent(
        secondSessionId,
        Media3ReadyEvent(sessionId: secondSessionId),
      );
      await Future<void>.delayed(Duration.zero);
      idleEvents.clear();

      for (final staleEvent in <Media3Event>[
        Media3SnapshotEvent(
          sessionId: firstSessionId,
          position: const Duration(seconds: 99),
          duration: const Duration(seconds: 100),
          speed: 3.0,
          effectiveSpeed: 3.0,
          temporarySpeedBoost: false,
          playing: false,
          buffering: true,
        ),
        Media3SeekEvent(
          sessionId: firstSessionId,
          position: const Duration(seconds: 77),
          reason: Media3SeekReason.seek,
        ),
        Media3LockEvent(sessionId: firstSessionId, locked: true),
        Media3FullscreenEvent(sessionId: firstSessionId),
        Media3BackEvent(sessionId: firstSessionId),
        Media3ClosedEvent(
          sessionId: firstSessionId,
          reason: Media3CloseReason.failed,
          position: const Duration(seconds: 88),
          duration: const Duration(seconds: 100),
          speed: 3.0,
          error: 'Stale error',
        ),
      ]) {
        transport.emitEvent(firstSessionId, staleEvent);
      }
      await Future<void>.delayed(Duration.zero);

      expect(idleEvents, isEmpty);
      expect(manager.state, Media3SessionState.ready);
      expect(manager.snapshot.position, const Duration(seconds: 5));
      expect(manager.snapshot.speed, 1.25);
      expect(manager.snapshot.playing, isTrue);
    });

    test('temporary long-press speed boost preserves persistent speed', () async {
      await backend.play();
      final sessionId = manager.activeSessionId!;
      transport.emitEvent(sessionId, Media3ReadyEvent(sessionId: sessionId));

      transport.emitEvent(
        sessionId,
        Media3SnapshotEvent(
          sessionId: sessionId,
          position: const Duration(seconds: 10),
          duration: const Duration(seconds: 60),
          speed: 1.25,
          effectiveSpeed: 3.0,
          temporarySpeedBoost: true,
          playing: true,
          buffering: false,
        ),
      );

      expect(manager.snapshot.speed, 1.25);
      expect(manager.snapshot.effectiveSpeed, 3.0);
      expect(manager.snapshot.temporarySpeedBoost, isTrue);

      transport.emitEvent(
        sessionId,
        Media3SnapshotEvent(
          sessionId: sessionId,
          position: const Duration(seconds: 13),
          duration: const Duration(seconds: 60),
          speed: 1.25,
          effectiveSpeed: 1.25,
          temporarySpeedBoost: false,
          playing: true,
          buffering: false,
        ),
      );

      expect(manager.snapshot.speed, 1.25);
      expect(manager.snapshot.effectiveSpeed, 1.25);
      expect(manager.snapshot.temporarySpeedBoost, isFalse);
    });

    test('discrete Media3SeekEvent emits PlaybackSeekEvent separately from snapshot', () async {
      await backend.play();
      final sessionId = manager.activeSessionId!;
      transport.emitEvent(sessionId, Media3ReadyEvent(sessionId: sessionId));

      final events = <PlaybackEvent>[];
      final sub = backend.events.listen(events.add);
      addTearDown(sub.cancel);

      transport
        ..emitEvent(
          sessionId,
          Media3SeekEvent(
            sessionId: sessionId,
            position: const Duration(seconds: 33),
            reason: Media3SeekReason.seek,
          ),
        )
        ..emitEvent(
          sessionId,
          Media3SeekEvent(
            sessionId: sessionId,
            position: const Duration(seconds: 34),
            reason: Media3SeekReason.seekAdjustment,
          ),
        );
      await Future<void>.delayed(Duration.zero);

      expect(events.whereType<PlaybackSnapshotEvent>(), isEmpty);
      final seekEvents = events.whereType<PlaybackSeekEvent>().toList();
      expect(seekEvents, hasLength(2));
      expect(seekEvents[0].position, const Duration(seconds: 33));
      expect(seekEvents[0].reason, PlaybackSeekReason.seek);
      expect(seekEvents[1].position, const Duration(seconds: 34));
      expect(seekEvents[1].reason, PlaybackSeekReason.seekAdjustment);
      expect(manager.snapshot.position, const Duration(seconds: 34));

      events.clear();
      transport.emitEvent(
        sessionId,
        Media3SnapshotEvent(
          sessionId: sessionId,
          position: const Duration(seconds: 35),
          duration: const Duration(seconds: 60),
          speed: 1.0,
          effectiveSpeed: 1.0,
          temporarySpeedBoost: false,
          playing: true,
          buffering: false,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(events.whereType<PlaybackSeekEvent>(), isEmpty);
      expect(events.whereType<PlaybackSnapshotEvent>(), hasLength(1));
    });

    test('Media3ClosedEvent differentiates completed, closed, failed and deduplicates cleanup', () async {
      final events = <PlaybackEvent>[];
      final sub = backend.events.listen(events.add);
      addTearDown(sub.cancel);

      // 1. Completed (with duplicate closed event delivery)
      await backend.play();
      var sessionId = manager.activeSessionId!;
      transport.emitEvent(sessionId, Media3ReadyEvent(sessionId: sessionId));
      final completedEvent = Media3ClosedEvent(
        sessionId: sessionId,
        reason: Media3CloseReason.completed,
        position: const Duration(seconds: 60),
        duration: const Duration(seconds: 60),
        speed: 1.5,
      );
      transport
        ..emitEvent(sessionId, completedEvent)
        ..emitEvent(sessionId, completedEvent);
      await backend.closed;
      await Future<void>.delayed(Duration.zero);

      final closedOnComplete = events.whereType<PlaybackClosedEvent>().toList();
      expect(closedOnComplete, hasLength(1));
      expect(closedOnComplete.single.reason, PlaybackCloseReason.completed);
      expect(closedOnComplete.single.snapshot.completed, isTrue);
      expect(manager.state, Media3SessionState.idle);

      // 2. Closed (user back/close)
      events.clear();
      await backend.play();
      sessionId = manager.activeSessionId!;
      transport.emitEvent(
        sessionId,
        Media3ClosedEvent(
          sessionId: sessionId,
          reason: Media3CloseReason.closed,
          position: const Duration(seconds: 20),
          duration: const Duration(seconds: 60),
          speed: 1.0,
        ),
      );
      await backend.closed;
      await Future<void>.delayed(Duration.zero);

      final closedByUser = events.whereType<PlaybackClosedEvent>().single;
      expect(closedByUser.reason, PlaybackCloseReason.closed);
      expect(closedByUser.snapshot.completed, isFalse);
      expect(manager.state, Media3SessionState.idle);

      // 3. Failed
      events.clear();
      await backend.play();
      sessionId = manager.activeSessionId!;
      transport.emitEvent(
        sessionId,
        Media3ClosedEvent(
          sessionId: sessionId,
          reason: Media3CloseReason.failed,
          position: const Duration(seconds: 12),
          duration: null,
          speed: 1.0,
          error: 'Codec error',
        ),
      );
      await backend.closed;
      await Future<void>.delayed(Duration.zero);

      final closedByFailure = events.whereType<PlaybackClosedEvent>().single;
      expect(closedByFailure.reason, PlaybackCloseReason.failed);
      expect(closedByFailure.snapshot.completed, isFalse);
      expect(closedByFailure.error, 'Codec error');
      expect(manager.state, Media3SessionState.failed);
    });

    test('allows immediate reopen on completion without deadlock', () async {
      var reopens = 0;
      final sub = backend.events.listen((event) {
        if (event is PlaybackClosedEvent &&
            event.reason == PlaybackCloseReason.completed &&
            reopens == 0) {
          reopens++;
          unawaited(backend.play());
        }
      });
      addTearDown(sub.cancel);

      await backend.play();
      final firstId = manager.activeSessionId!;
      transport
        ..emitEvent(firstId, Media3ReadyEvent(sessionId: firstId))
        ..emitEvent(
          firstId,
          Media3ClosedEvent(
            sessionId: firstId,
            reason: Media3CloseReason.completed,
            position: const Duration(seconds: 60),
            duration: const Duration(seconds: 60),
            speed: 1.0,
          ),
        );

      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(reopens, 1);
      expect(transport.openRequests, hasLength(2));
      final secondId = transport.openRequests.last.$1;
      expect(secondId, greaterThan(firstId));

      transport.emitEvent(secondId, Media3ReadyEvent(sessionId: secondId));
      expect(manager.state, Media3SessionState.ready);
      expect(manager.activeSessionId, secondId);
    });

    test('disposing during prepare prevents stale open', () async {
      final prepareCompleter = Completer<bool>();
      final localTransport = _FakeMedia3Transport();
      final localManager = Media3SessionManager(
        prepareSource: (_) => prepareCompleter.future,
        buildOpenRequest: _defaultOpenRequest,
        transport: localTransport,
      );

      final playFuture = localManager.play();
      expect(localManager.state, Media3SessionState.opening);

      await localManager.dispose();
      prepareCompleter.complete(true);

      expect((await playFuture).isStaleSession, isTrue);
      expect(localManager.state, Media3SessionState.disposed);
      expect(localTransport.openRequests, isEmpty);
    });

    test('disposing during open closes orphaned session and prevents startup flushes', () async {
      final openCompleter = Completer<Media3OpenSession>();
      final localTransport = _FakeMedia3Transport()
        ..openOverride = (_, _, _) => openCompleter.future;
      final localManager = Media3SessionManager(
        prepareSource: (_) async => true,
        buildOpenRequest: _defaultOpenRequest,
        transport: localTransport,
      );

      final playFuture = localManager.play();
      await Future<void>.delayed(Duration.zero);
      expect(localTransport.openRequests, hasLength(1));
      final allocatedId = localTransport.openRequests.single.$1;

      await localManager.seek(const Duration(seconds: 20));
      await localManager.setSpeed(1.5);
      await localManager.setLocked(true);

      await localManager.dispose();
      expect(localManager.state, Media3SessionState.disposed);

      openCompleter.complete(
        Media3OpenSession(
          sessionId: allocatedId,
          openResult: const Media3CommandResult.executed(),
          closed: localTransport.closedCompleterFor(allocatedId)!.future,
        ),
      );
      expect((await playFuture).isStaleSession, isTrue);

      localTransport.emitEvent(
        allocatedId,
        Media3ReadyEvent(sessionId: allocatedId),
      );
      await Future<void>.delayed(Duration.zero);

      final nonOpenCommands = localTransport.commandLog
          .where((entry) => entry.$1 != 'open')
          .toList();
      expect(nonOpenCommands, isNotEmpty);
      expect(
        nonOpenCommands,
        everyElement(('close', allocatedId, null)),
      );
    });

    test('closeForReplacement invalidates generation, rejects concurrent play, and completes on closed', () async {
      await backend.play();
      final firstId = manager.activeSessionId!;
      final initialGeneration = manager.generation;
      transport.emitEvent(firstId, Media3ReadyEvent(sessionId: firstId));

      final replacementFuture = manager.closeForReplacement();
      expect(manager.generation, greaterThan(initialGeneration));
      expect(manager.state, Media3SessionState.closing);

      final concurrentPlay = await manager.play();
      expect(concurrentPlay.isStaleSession, isTrue);
      expect(transport.openRequests, hasLength(1));

      transport.emitEvent(
        firstId,
        Media3ClosedEvent(
          sessionId: firstId,
          reason: Media3CloseReason.closed,
          position: const Duration(seconds: 5),
          duration: const Duration(seconds: 60),
          speed: 1.0,
        ),
      );
      await replacementFuture;

      expect(manager.state, Media3SessionState.idle);
      expect(manager.activeSessionId, isNull);
      expect(manager.snapshot.playing, isFalse);
      expect(manager.snapshot.buffering, isFalse);
      expect(transport.openRequests, hasLength(1));
    });

    test('pre-seek startup snapshot after ready while seek is in flight does not overwrite seek position', () async {
      final seekCompleter = Completer<Media3CommandResult>();
      transport.seekOverride = (_, _) => seekCompleter.future;

      await backend.play();
      final sessionId = manager.activeSessionId!;
      await backend.seek(const Duration(seconds: 42));
      expect(manager.snapshot.position, const Duration(seconds: 42));

      transport.emitEvent(sessionId, Media3ReadyEvent(sessionId: sessionId));
      expect(manager.state, Media3SessionState.ready);

      transport.emitEvent(
        sessionId,
        Media3SnapshotEvent(
          sessionId: sessionId,
          position: const Duration(seconds: 2),
          duration: const Duration(seconds: 60),
          speed: 1.0,
          effectiveSpeed: 1.0,
          temporarySpeedBoost: false,
          playing: true,
          buffering: false,
        ),
      );
      expect(manager.snapshot.position, const Duration(seconds: 42));

      seekCompleter.complete(const Media3CommandResult.executed());
      await Future<void>.delayed(Duration.zero);

      transport.emitEvent(
        sessionId,
        Media3SnapshotEvent(
          sessionId: sessionId,
          position: const Duration(seconds: 43),
          duration: const Duration(seconds: 60),
          speed: 1.0,
          effectiveSpeed: 1.0,
          temporarySpeedBoost: false,
          playing: true,
          buffering: false,
        ),
      );
      expect(manager.snapshot.position, const Duration(seconds: 43));
    });

    test('disposing during outstanding open sends close only once after late open resolves executed', () async {
      final openCompleter = Completer<Media3OpenSession>();
      final localTransport = _FakeMedia3Transport()
        ..openOverride = (_, _, _) => openCompleter.future;
      final localManager = Media3SessionManager(
        prepareSource: (_) async => true,
        buildOpenRequest: _defaultOpenRequest,
        transport: localTransport,
      );

      final playFuture = localManager.play();
      await Future<void>.delayed(Duration.zero);
      expect(localTransport.openRequests, hasLength(1));
      final allocatedId = localTransport.openRequests.single.$1;

      await localManager.dispose();
      expect(localManager.state, Media3SessionState.disposed);
      expect(
        localTransport.commandLog.where((entry) => entry.$1 == 'close'),
        [('close', allocatedId, null)],
      );

      openCompleter.complete(
        Media3OpenSession(
          sessionId: allocatedId,
          openResult: const Media3CommandResult.executed(),
          closed: localTransport.closedCompleterFor(allocatedId)!.future,
        ),
      );
      expect((await playFuture).isStaleSession, isTrue);
      await Future<void>.delayed(Duration.zero);

      expect(
        localTransport.commandLog.where((entry) => entry.$1 == 'close'),
        [('close', allocatedId, null)],
      );
    });

    test('failed seek and setSpeed during ready do not mutate snapshot', () async {
      await backend.play();
      final sessionId = manager.activeSessionId!;
      transport.emitEvent(sessionId, Media3ReadyEvent(sessionId: sessionId));
      transport.emitEvent(
        sessionId,
        Media3SnapshotEvent(
          sessionId: sessionId,
          position: const Duration(seconds: 15),
          duration: const Duration(seconds: 60),
          speed: 1.25,
          effectiveSpeed: 1.25,
          temporarySpeedBoost: false,
          playing: true,
          buffering: false,
        ),
      );

      final errors = <PlaybackErrorEvent>[];
      final sub = backend.events.listen((event) {
        if (event is PlaybackErrorEvent) {
          errors.add(event);
        }
      });
      addTearDown(sub.cancel);

      transport.nextSeekResult = const Media3CommandResult.unsupported('No seek');
      transport.nextSpeedResult =
          const Media3CommandResult.rejectedForeground('Background');

      expect(
        (await backend.seek(const Duration(seconds: 40))).isUnsupported,
        isTrue,
      );
      expect(manager.snapshot.position, const Duration(seconds: 15));

      expect((await backend.setSpeed(2.0)).isRejectedForeground, isTrue);
      expect(manager.snapshot.speed, 1.25);
      expect(manager.snapshot.effectiveSpeed, 1.25);

      transport.seekOverride = (_, _) async => throw StateError('Seek failed');
      transport.speedOverride = (_, _) async => throw StateError('Speed failed');

      expect((await backend.seek(const Duration(seconds: 50))).isFailed, isTrue);
      expect(manager.snapshot.position, const Duration(seconds: 15));

      expect((await backend.setSpeed(3.0)).isFailed, isTrue);
      expect(manager.snapshot.speed, 1.25);
      expect(manager.snapshot.effectiveSpeed, 1.25);

      await Future<void>.delayed(Duration.zero);
      expect(errors, hasLength(2));
      expect(
        errors,
        everyElement(
          isA<PlaybackErrorEvent>().having((e) => e.fatal, 'fatal', isFalse),
        ),
      );
    });
  });
}
