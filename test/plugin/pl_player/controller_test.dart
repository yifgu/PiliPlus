import 'dart:async';
import 'dart:typed_data';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/pages/video/widgets/player_focus.dart';
import 'package:PiliPlus/plugin/pl_player/controller.dart';
import 'package:PiliPlus/plugin/pl_player/media3_player.dart';
import 'package:PiliPlus/plugin/pl_player/media3_protocol.dart';
import 'package:PiliPlus/plugin/pl_player/media3_session_manager.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/dolby_vision_profile5_mode.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/plugin/pl_player/playback_backend.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/theme_utils.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart' as material show MaterialApp;
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

class _MemoryBox implements Box<dynamic> {
  final data = <dynamic, dynamic>{};

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => data[key] ?? defaultValue;

  @override
  Future<void> put(dynamic key, dynamic value) async {
    data[key] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HeartbeatRecorder {
  _HeartbeatRecorder() {
    Request();
    _interceptor = InterceptorsWrapper(
      onRequest: (options, handler) {
        expect(options.path, Api.heartBeat);
        final progress = (options.data as Map)['played_time'] as int;
        heartbeats.add(progress);
        _notifyWaiters();
        handler.resolve(Response(requestOptions: options, statusCode: 200));
      },
    );
    Request.dio.interceptors.insert(0, _interceptor);
  }

  final List<int> heartbeats = <int>[];
  late final InterceptorsWrapper _interceptor;
  final List<(int count, Completer<void> completer)> _waiters = [];

  void _notifyWaiters() {
    _waiters.removeWhere((waiter) {
      if (heartbeats.length >= waiter.$1) {
        if (!waiter.$2.isCompleted) {
          waiter.$2.complete();
        }
        return true;
      }
      return false;
    });
  }

  Future<void> waitForCount(int count) {
    if (heartbeats.length >= count) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _waiters.add((count, completer));
    return completer.future;
  }

  Future<void> expectHeartbeats(List<int> expected) async {
    await waitForCount(expected.length);
    await Future<void>.delayed(Duration.zero);
    expect(heartbeats, expected);
  }

  Future<void> expectNoNewHeartbeats(List<int> expected) async {
    await Future<void>.delayed(Duration.zero);
    expect(heartbeats, expected);
  }

  void dispose() {
    for (final (_, completer) in _waiters) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('Heartbeat recorder disposed'));
      }
    }
    _waiters.clear();
    Request.dio.interceptors.remove(_interceptor);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const wakeLockChannel =
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';

  late PlPlayerController controller;
  late StreamController<MethodCall> opens;
  late List<Completer<Map<Object?, Object?>>> pendingOpens;
  late List<MethodCall> openCalls;
  late List<MethodCall> calls;
  late int wakeLockChanges;
  late bool delayOpen;
  late Map<Object?, Object?> openReply;
  late Map<Object?, Object?> playReply;
  late Map<Object?, Object?> lockReply;
  late Object? lockError;
  late Future<void>? lockAcknowledgement;
  late Future<void>? seekAcknowledgement;

  Future<void> sendEvent(
    String method,
    Map<Object?, Object?> arguments,
  ) async {
    expect(arguments['sessionId'], isA<int>());
    expect(arguments['sessionId'] as int, greaterThan(0));
    final response = Completer<void>();
    await messenger.handlePlatformMessage(
      Media3Player.channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(method, arguments),
      ),
      (data) {
        expect(data, isNotNull);
        expect(const StandardMethodCodec().decodeEnvelope(data!), isNull);
        response.complete();
      },
    );
    await response.future;
  }

  Future<void> sendReady(int sessionId) => sendEvent(
    Media3Protocol.readyEvent,
    {'sessionId': sessionId},
  );

  Future<void> sendSnapshot({
    required int sessionId,
    int position = 1234,
    int? duration = 60000,
    double speed = 1,
    double? effectiveSpeed,
    bool temporarySpeedBoost = false,
    bool playing = true,
    bool buffering = false,
  }) => sendEvent(Media3Protocol.snapshotEvent, {
    'sessionId': sessionId,
    'positionMs': position,
    'durationMs': duration,
    'speed': speed,
    'effectiveSpeed': effectiveSpeed ?? speed,
    'temporarySpeedBoost': temporarySpeedBoost,
    'playing': playing,
    'buffering': buffering,
  });

  Future<void> sendSeek({
    required int sessionId,
    required int position,
    String reason = 'seek',
  }) => sendEvent(Media3Protocol.seekEvent, {
    'sessionId': sessionId,
    'positionMs': position,
    'reason': reason,
  });

  Future<void> sendLock({
    required int sessionId,
    required bool locked,
  }) => sendEvent(Media3Protocol.lockEvent, {
    'sessionId': sessionId,
    'locked': locked,
  });

  Future<void> sendClosed({
    required int sessionId,
    String reason = 'closed',
    int position = 1234,
    int? duration = 60000,
    double speed = 1,
    String? error,
  }) => sendEvent(Media3Protocol.closedEvent, {
    'sessionId': sessionId,
    'reason': reason,
    'positionMs': position,
    'durationMs': duration,
    'speed': speed,
    'error': ?error,
  });

  setUpAll(() {
    final setting = _MemoryBox()..data[SettingBoxKey.horizontalScreen] = false;
    GStorage.setting = setting;
    GStorage.video = _MemoryBox();
    GStorage.localCache = _MemoryBox();
    ThemeUtils.themeMode = ThemeMode.light;
    ThemeUtils.lightTheme = ThemeData();
  });

  setUp(() {
    calls = [];
    openCalls = [];
    pendingOpens = [];
    wakeLockChanges = 0;
    delayOpen = false;
    openReply = const {'status': 'executed'};
    playReply = const {'status': 'executed'};
    lockReply = const {'status': 'executed'};
    lockError = null;
    lockAcknowledgement = null;
    seekAcknowledgement = null;
    opens = StreamController<MethodCall>.broadcast(sync: true);
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    messenger.setMockMessageHandler(wakeLockChannel, (ByteData? message) async {
      wakeLockChanges++;
      return const StandardMessageCodec().encodeMessage(<Object?>[null]);
    });
    messenger.setMockMethodCallHandler(Media3Player.channel, (call) async {
      expect(call.arguments, isA<Map<Object?, Object?>>());
      final args = call.arguments as Map<Object?, Object?>;
      expect(args['sessionId'], isA<int>());
      expect(args['sessionId'] as int, greaterThan(0));
      calls.add(call);
      if (call.method == Media3Protocol.open) {
        openCalls.add(call);
        opens.add(call);
        if (delayOpen) {
          final completer = Completer<Map<Object?, Object?>>();
          pendingOpens.add(completer);
          return completer.future;
        }
        return openReply;
      }
      if (call.method == Media3Protocol.play) {
        return playReply;
      }
      if (call.method == Media3Protocol.seek) {
        await seekAcknowledgement;
        return const {'status': 'executed'};
      }
      if (call.method == Media3Protocol.lock) {
        await lockAcknowledgement;
        if (lockError != null) {
          throw lockError!;
        }
        return lockReply;
      }
      return const {'status': 'executed'};
    });
    // Native-first selection intentionally has no mpv controller.
    controller = PlPlayerController.getInstance();
    controller.useMedia3.value = true;
    controller.dataSource = NetworkSource(
      videoSource: '/video.mp4',
      audioSource: null,
    );
  });

  tearDown(() async {
    controller.dispose();
    await Future<void>.delayed(Duration.zero);
    await opens.close();
    PlPlayerController.isAndroidOverride = null;
    (GStorage.setting as _MemoryBox).data
      ..clear()
      ..[SettingBoxKey.horizontalScreen] = false;
    Media3Player.resetForTesting();
    messenger.setMockMethodCallHandler(Media3Player.channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMessageHandler(wakeLockChannel, null);
  });

  test(
    'native-first center toggle opens, pauses and resumes without mpv',
    () async {
      expect(controller.videoPlayerController, isNull);
      final opened = opens.stream.first;
      await controller.onDoubleTapCenter();
      final openCall = await opened;
      final sessionId = openCall.arguments['sessionId'] as int;
      await sendReady(sessionId);
      await sendSnapshot(sessionId: sessionId);
      calls.clear();

      await controller.onDoubleTapCenter();
      expect(controller.playerStatus, PlayerStatus.paused);
      await controller.onDoubleTapCenter();
      expect(controller.playerStatus, PlayerStatus.playing);
      expect(calls.map((call) => call.method), ['pause', 'play']);
      expect(calls[0].arguments, {'sessionId': sessionId});
      expect(calls[1].arguments, {'sessionId': sessionId});

      await sendSnapshot(sessionId: sessionId, position: 60000);
      calls.clear();
      await controller.onDoubleTapCenter();
      expect(calls.map((call) => call.method), ['seek', 'play']);
      expect(calls.first.arguments, {
        'sessionId': sessionId,
        'positionMs': 0,
      });
      expect(calls.last.arguments, {'sessionId': sessionId});

      await sendClosed(sessionId: sessionId, position: 60000);
    },
  );

  test(
    'non-blocking play resolves on open acknowledgement while session stays active until closed',
    () async {
      var closedCompleted = false;
      final opened = opens.stream.first;
      await controller.play();
      final sessionId = (await opened).arguments['sessionId'] as int;
      unawaited(
        controller.activeBackend.closed.then((_) => closedCompleted = true),
      );
      await Future<void>.delayed(Duration.zero);

      expect(closedCompleted, isFalse);
      expect(controller.media3Opening.value, isTrue);
      expect(controller.media3Active.value, isFalse);

      await sendReady(sessionId);
      expect(controller.media3Opening.value, isFalse);
      expect(controller.media3Active.value, isTrue);
      expect(closedCompleted, isFalse);

      await sendClosed(sessionId: sessionId);
      expect(closedCompleted, isTrue);
      expect(controller.media3Active.value, isFalse);
      expect(controller.media3SessionState, Media3SessionState.idle);
    },
  );

  test(
    'native-first completed center replay seeks and opens at zero',
    () async {
      await controller.seekTo(const Duration(seconds: 60));
      controller.updateDuration(const Duration(seconds: 60));
      controller.playerStatus = PlayerStatus.completed;
      final positions = <Duration>[];
      controller.addPositionListener(positions.add);
      final opened = opens.stream.first;

      await controller.onDoubleTapCenter();
      final request = await opened;
      final sessionId = request.arguments['sessionId'] as int;
      expect(sessionId, greaterThan(0));
      expect(request.arguments['positionMs'], 0);
      expect(controller.currentPosition, Duration.zero);
      expect(positions, [Duration.zero]);
      expect(controller.videoPlayerController, isNull);

      await sendClosed(sessionId: sessionId, position: 0);
    },
  );

  test(
    'background open returning rejectedForeground stays paused without error or auto-resume',
    () async {
      openReply = const {
        'status': 'rejectedForeground',
        'message': 'Activity is backgrounded',
      };
      await controller.play();

      expect(controller.playerStatus, PlayerStatus.paused);
      expect(controller.dataStatus.value, DataStatus.loaded);
      expect(controller.isBuffering.value, isFalse);
      expect(controller.media3Opening.value, isFalse);
      expect(controller.media3Active.value, isFalse);
      expect(controller.media3SessionState, Media3SessionState.idle);
      expect(calls.map((call) => call.method), ['open']);
      final rejectedSessionId = openCalls.single.arguments['sessionId'] as int;

      // Returning to foreground without an explicit play must not auto-resume.
      openReply = const {'status': 'executed'};
      await Future<void>.delayed(Duration.zero);
      expect(openCalls, hasLength(1));
      expect(controller.playerStatus, PlayerStatus.paused);

      final nextOpen = opens.stream.first;
      await controller.play();
      final nextCall = await nextOpen;
      final nextSessionId = nextCall.arguments['sessionId'] as int;
      expect(nextSessionId, greaterThan(rejectedSessionId));
      await sendReady(nextSessionId);
      await sendSnapshot(sessionId: nextSessionId);
      expect(controller.playerStatus, PlayerStatus.playing);

      await sendClosed(sessionId: nextSessionId);
    },
  );

  test(
    'background play returning rejectedForeground stays paused without error or replay',
    () async {
      await controller.play();
      final sessionId = openCalls.single.arguments['sessionId'] as int;
      await sendReady(sessionId);
      await sendSnapshot(sessionId: sessionId, playing: false);
      expect(controller.playerStatus, PlayerStatus.paused);

      playReply = const {
        'status': 'rejectedForeground',
        'message': 'Activity is backgrounded',
      };
      await controller.play();
      expect(controller.playerStatus, PlayerStatus.paused);
      expect(controller.dataStatus.value, DataStatus.loaded);
      expect(controller.isBuffering.value, isFalse);
      expect(calls.map((call) => call.method), ['open', 'play']);

      // Foreground snapshot alone never replays a previously rejected play.
      playReply = const {'status': 'executed'};
      await sendSnapshot(
        sessionId: sessionId,
        position: 2500,
        playing: false,
      );
      expect(calls.map((call) => call.method), ['open', 'play']);
      expect(controller.playerStatus, PlayerStatus.paused);

      await controller.play();
      expect(controller.playerStatus, PlayerStatus.playing);
      expect(calls.map((call) => call.method), ['open', 'play', 'play']);
      await sendClosed(sessionId: sessionId);

      // Startup play rejectedForeground on readiness also leaves paused cleanly.
      calls.clear();
      playReply = const {
        'status': 'rejectedForeground',
        'message': 'Activity is backgrounded',
      };
      await controller.play();
      final secondSessionId = openCalls.last.arguments['sessionId'] as int;
      await controller.play();
      await sendReady(secondSessionId);
      await Future<void>.delayed(Duration.zero);
      expect(controller.playerStatus, PlayerStatus.paused);
      expect(controller.isBuffering.value, isFalse);
      expect(controller.dataStatus.value, DataStatus.loaded);
      await sendClosed(sessionId: secondSessionId);
    },
  );

  test(
    'startup commands wait for native readiness and retain latest intent',
    () async {
      delayOpen = true;
      final opened = opens.stream.first;
      final playback = controller.play();
      expect(controller.media3Opening.value, isTrue);
      expect(controller.media3Active.value, isFalse);
      final openCall = await opened;
      final sessionId = openCall.arguments['sessionId'] as int;

      pendingOpens.single.complete(const {'status': 'executed'});
      await playback;
      expect(controller.media3Opening.value, isTrue);
      expect(controller.media3Active.value, isFalse);

      await controller.seekTo(const Duration(seconds: 20));
      await controller.seekTo(const Duration(seconds: 42));
      await controller.setPlaybackSpeed(1.5);
      await controller.setPlaybackSpeed(2);
      await PlPlayerController.pauseIfExists();
      expect(calls.map((call) => call.method), ['open']);
      expect(controller.playerStatus, PlayerStatus.paused);

      await sendReady(sessionId);
      await Future<void>.delayed(Duration.zero);
      expect(controller.media3Opening.value, isFalse);
      expect(controller.media3Active.value, isTrue);
      expect(controller.currentPosition, const Duration(seconds: 42));
      expect(controller.playbackSpeed, 2);
      expect(controller.playerStatus, PlayerStatus.paused);
      expect(calls.map((call) => call.method), [
        'open',
        'seek',
        'speed',
        'pause',
      ]);
      expect(calls[1].arguments, {'sessionId': sessionId, 'positionMs': 42000});
      expect(calls[2].arguments, {'sessionId': sessionId, 'speed': 2.0});
      expect(calls[3].arguments, {'sessionId': sessionId});

      await sendClosed(sessionId: sessionId, position: 42000, speed: 2);
    },
  );

  test(
    'a second center toggle during opening pauses instead of reopening',
    () async {
      await controller.onDoubleTapCenter();
      final sessionId = openCalls.single.arguments['sessionId'] as int;
      await controller.onDoubleTapCenter();
      await sendReady(sessionId);
      await Future<void>.delayed(Duration.zero);

      expect(calls.where((call) => call.method == 'open'), hasLength(1));
      expect(calls.map((call) => call.method), ['open', 'pause']);
      expect(calls.last.arguments, {'sessionId': sessionId});

      await sendClosed(sessionId: sessionId);
    },
  );

  test(
    'native snapshots notify progress, preserve duration, deduplicate status, and preserve persistent speed during temporary boost',
    () async {
      final positions = <Duration>[];
      final statuses = <PlayerStatus>[];
      controller.addPositionListener(positions.add);
      controller.addStatusLister(statuses.add);
      await controller.play();
      final sessionId = openCalls.single.arguments['sessionId'] as int;
      await sendReady(sessionId);

      await sendSnapshot(
        sessionId: sessionId,
        position: 1234,
        duration: 60000,
        speed: 1.5,
      );
      await sendSnapshot(
        sessionId: sessionId,
        position: 1567,
        duration: null,
        speed: 1.5,
        effectiveSpeed: 3.0,
        temporarySpeedBoost: true,
      );
      expect(controller.playbackSpeed, 1.5);
      expect(controller.activeBackend.snapshot.effectiveSpeed, 3.0);
      expect(controller.activeBackend.snapshot.temporarySpeedBoost, isTrue);

      await sendSnapshot(
        sessionId: sessionId,
        position: 2000,
        duration: 0,
        speed: 1.5,
        playing: false,
        buffering: true,
      );
      expect(positions, [
        const Duration(milliseconds: 1234),
        const Duration(milliseconds: 1567),
        const Duration(seconds: 2),
      ]);
      expect(statuses, [PlayerStatus.playing, PlayerStatus.paused]);
      expect(controller.durationInMilliseconds, 60000);
      expect(controller.currentPosition, const Duration(seconds: 2));
      expect(controller.playbackSpeed, 1.5);
      expect(controller.isBuffering.value, isTrue);

      await sendClosed(sessionId: sessionId, position: 2000, speed: 1.5);
      expect(controller.isBuffering.value, isFalse);
    },
  );

  test(
    'discrete native seek updates position and restarts heartbeat baseline without bypassing snapshot throttling',
    () async {
      final recorder = _HeartbeatRecorder();
      addTearDown(recorder.dispose);
      controller
        ..enableHeart = true
        ..cid = 123;
      await controller.play();
      final sessionId = openCalls.single.arguments['sessionId'] as int;
      await sendReady(sessionId);

      Future<void> snapshotAt(int seconds) => sendSnapshot(
        sessionId: sessionId,
        position: seconds * 1000,
        duration: 400000,
      );

      for (final second in [300, 301, 304, 305]) {
        await snapshotAt(second);
      }
      await recorder.expectHeartbeats([300, 305]);

      await sendSeek(sessionId: sessionId, position: 60000, reason: 'seek');
      expect(controller.currentPosition, const Duration(seconds: 60));
      expect(controller.position.value, 60);
      await recorder.expectNoNewHeartbeats([300, 305]);

      for (final second in [61, 64, 65, 66, 69, 70]) {
        await snapshotAt(second);
      }
      await recorder.expectHeartbeats([300, 305, 65, 70]);

      // Normal snapshots jumping backward never reset the heartbeat baseline.
      await snapshotAt(20);
      expect(controller.currentPosition, const Duration(seconds: 20));
      await snapshotAt(25);
      await recorder.expectNoNewHeartbeats([300, 305, 65, 70]);

      await sendSeek(
        sessionId: sessionId,
        position: 20000,
        reason: 'seekAdjustment',
      );
      await recorder.expectNoNewHeartbeats([300, 305, 65, 70]);
      await snapshotAt(24);
      await recorder.expectNoNewHeartbeats([300, 305, 65, 70]);
      await snapshotAt(25);
      await recorder.expectHeartbeats([300, 305, 65, 70, 25]);
      await snapshotAt(310);

      await recorder.expectHeartbeats([300, 305, 65, 70, 25, 310]);
      await sendClosed(
        sessionId: sessionId,
        position: 310000,
        duration: 400000,
      );
    },
  );

  test(
    'session closure completed and closed reasons update status, heartbeats, and single-repeat',
    () async {
      final recorder = _HeartbeatRecorder();
      addTearDown(recorder.dispose);
      controller
        ..enableHeart = true
        ..cid = 123;

      final statuses = <PlayerStatus>[];
      Future<void>? repeatedPlayback;
      controller.addStatusLister((status) {
        statuses.add(status);
        if (status.isCompleted && repeatedPlayback == null) {
          repeatedPlayback = controller.play(repeat: true);
        }
      });

      await controller.play();
      final firstSessionId = openCalls.single.arguments['sessionId'] as int;
      await sendReady(firstSessionId);
      await sendSnapshot(
        sessionId: firstSessionId,
        position: 59500,
        duration: 60000,
      );
      await recorder.waitForCount(1);

      final secondOpen = opens.stream.first;
      await sendClosed(
        sessionId: firstSessionId,
        reason: 'completed',
        position: 60000,
        duration: 60000,
      );
      expect(controller.playerStatus, PlayerStatus.completed);
      await recorder.waitForCount(2);
      expect(recorder.heartbeats.last, -1);

      final repeat = await secondOpen;
      final secondSessionId = repeat.arguments['sessionId'] as int;
      expect(secondSessionId, greaterThan(firstSessionId));
      expect(repeat.arguments['positionMs'], 0);
      expect(wakeLockChanges, 1);
      expect(controller.media3Opening.value, isTrue);
      expect(controller.media3Active.value, isFalse);
      await repeatedPlayback;

      // Normal closure emits paused status and a status heartbeat.
      await sendReady(secondSessionId);
      await sendSnapshot(
        sessionId: secondSessionId,
        position: 10000,
        duration: 60000,
      );
      await recorder.waitForCount(3);
      await sendClosed(
        sessionId: secondSessionId,
        reason: 'closed',
        position: 13000,
        duration: 60000,
      );
      await recorder.waitForCount(4);
      await Future<void>.delayed(Duration.zero);
      expect(controller.playerStatus, PlayerStatus.paused);
      expect(statuses.last, PlayerStatus.paused);
      expect(recorder.heartbeats, contains(13));
    },
  );

  testWidgets(
    'failed session closure pauses, reports error, and cleans up lock and buffering',
    (tester) async {
      await tester.pumpWidget(
        material.MaterialApp(
          builder: FlutterSmartDialog.init(),
          home: const SizedBox.shrink(),
        ),
      );
      await tester.pump();

      final statuses = <PlayerStatus>[];
      controller.addStatusLister(statuses.add);
      await controller.play();
      final sessionId = openCalls.single.arguments['sessionId'] as int;
      await sendReady(sessionId);
      await sendLock(sessionId: sessionId, locked: true);
      await sendSnapshot(
        sessionId: sessionId,
        position: 5000,
        duration: 60000,
        playing: true,
        buffering: true,
      );

      await sendClosed(
        sessionId: sessionId,
        reason: 'failed',
        position: 5000,
        duration: 60000,
        error: 'Decoder unavailable',
      );
      await tester.pump();
      await tester.pump(Duration.zero);

      expect(controller.playerStatus, PlayerStatus.paused);
      expect(controller.dataStatus.value, DataStatus.error);
      expect(controller.isBuffering.value, isFalse);
      expect(controller.controlsLock.value, isFalse);
      expect(controller.media3Active.value, isFalse);
      expect(controller.media3Opening.value, isFalse);
      expect(controller.media3SessionState, Media3SessionState.failed);
      expect(statuses.last, PlayerStatus.paused);

      final dismissed = SmartDialog.dismiss(status: SmartStatus.allToast);
      await tester.pumpAndSettle();
      await dismissed;
    },
  );

  test(
    'stale sessionId events are ignored and cannot corrupt active session state',
    () async {
      await controller.play();
      final firstSessionId = openCalls.single.arguments['sessionId'] as int;
      await sendReady(firstSessionId);
      await sendSnapshot(
        sessionId: firstSessionId,
        position: 10000,
        duration: 60000,
        speed: 1.25,
      );
      await sendClosed(
        sessionId: firstSessionId,
        reason: 'closed',
        position: 10000,
        duration: 60000,
        speed: 1.25,
      );

      await controller.play();
      final secondSessionId = openCalls.last.arguments['sessionId'] as int;
      expect(secondSessionId, greaterThan(firstSessionId));
      await sendReady(secondSessionId);
      await sendSnapshot(
        sessionId: secondSessionId,
        position: 2000,
        duration: 90000,
        speed: 1.0,
      );

      await sendSnapshot(
        sessionId: firstSessionId,
        position: 55000,
        duration: 60000,
        speed: 3.0,
        playing: false,
        buffering: true,
      );
      await sendSeek(
        sessionId: firstSessionId,
        position: 45000,
        reason: 'seek',
      );
      await sendLock(sessionId: firstSessionId, locked: true);
      await sendClosed(
        sessionId: firstSessionId,
        reason: 'completed',
        position: 60000,
        duration: 60000,
        speed: 3.0,
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.currentPosition, const Duration(seconds: 2));
      expect(controller.durationInMilliseconds, 90000);
      expect(controller.playbackSpeed, 1.0);
      expect(controller.controlsLock.value, isFalse);
      expect(controller.isBuffering.value, isFalse);
      expect(controller.playerStatus, PlayerStatus.playing);
      expect(controller.dataStatus.value, DataStatus.loaded);
      expect(controller.media3Active.value, isTrue);

      await sendClosed(sessionId: secondSessionId);
    },
  );

  test(
    'disposing an opening session prevents stale startup commands',
    () async {
      delayOpen = true;
      final opened = opens.stream.first;
      final playback = controller.play();
      final openCall = await opened;
      final sessionId = openCall.arguments['sessionId'] as int;

      await controller.seekTo(const Duration(seconds: 42));
      await controller.pause();
      controller.dispose();
      pendingOpens.single.complete(const {'status': 'executed'});
      await playback;
      await Future<void>.delayed(Duration.zero);

      expect(calls.map((call) => call.method), ['open', 'close']);
      expect(calls.last.arguments, {'sessionId': sessionId});
      expect(controller.media3Opening.value, isFalse);
      expect(controller.media3Active.value, isFalse);
    },
  );

  test(
    'disposing before a prepared repeat cannot open a stale session',
    () async {
      await controller.play();
      final sessionId = openCalls.single.arguments['sessionId'] as int;
      await sendClosed(sessionId: sessionId);
      calls.clear();

      final repeat = controller.play(repeat: true);
      controller.dispose();
      await repeat;
      expect(calls.where((call) => call.method == 'open'), isEmpty);
    },
  );

  test(
    'switching data source closes previous session before opening the next',
    () async {
      PlPlayerController.isAndroidOverride = true;
      (GStorage.setting as _MemoryBox)
              .data[SettingBoxKey.dolbyVisionProfile5Mode] =
          DolbyVisionProfile5Mode.media3.name;

      await controller.play();
      final firstSessionId = openCalls.single.arguments['sessionId'] as int;
      await sendReady(firstSessionId);
      await sendSnapshot(sessionId: firstSessionId, position: 15000);
      calls.clear();

      final switchSource = controller.setDataSource(
        NetworkSource(videoSource: '/next.mp4', audioSource: null),
        autoplay: false,
        videoCodecs: 'dvhe.05.06',
      );
      await Future<void>.delayed(Duration.zero);
      expect(calls.map((call) => call.method), ['close']);
      expect(calls.single.arguments, {'sessionId': firstSessionId});
      expect(openCalls, hasLength(1));

      await sendClosed(sessionId: firstSessionId, position: 15000);
      await switchSource;

      expect(controller.useMedia3.value, isTrue);
      expect(controller.videoPlayerController, isNull);
      expect(controller.dataStatus.value, DataStatus.loaded);
      await controller.play();
      expect(openCalls, hasLength(2));
      final secondSessionId = openCalls.last.arguments['sessionId'] as int;
      expect(secondSessionId, greaterThan(firstSessionId));
      expect(openCalls.last.arguments['video'], '/next.mp4');

      await sendClosed(sessionId: secondSessionId);
    },
  );

  test(
    'Media3 isolation and capabilities disable mpv-only features',
    () async {
      expect(controller.videoPlayerController, isNull);
      expect(controller.backendType, PlaybackBackendType.media3);
      final caps = controller.capabilities;
      expect(caps.canPlayPause, isTrue);
      expect(caps.canSeek, isTrue);
      expect(caps.canChangeSpeed, isTrue);
      expect(caps.canLockControls, isTrue);
      expect(caps.supportsScreenshot, isFalse);
      expect(caps.supportsSubtitles, isFalse);
      expect(caps.supportsDanmaku, isFalse);
      expect(caps.supportsShaders, isFalse);
      expect(caps.supportsPip, isFalse);
      expect(caps.supportsDesktopPip, isFalse);
      expect(caps.supportsBackgroundPlay, isFalse);
      expect(caps.supportsAudioOnlySwitch, isFalse);
      expect(caps.supportsPlayerVolume, isFalse);
      expect(caps.supportsMute, isFalse);
      expect(caps.supportsRotate, isFalse);
      expect(caps.supportsPlaybackInfo, isFalse);
      expect(caps.supportsSponsorBlock, isFalse);

      final focus = PlayerFocus(
        plPlayerController: controller,
        onSendDanmaku: () {},
        canPlay: () => true,
        child: const SizedBox.shrink(),
      );
      expect(focus.hasPlayer, isTrue);
      expect(focus.hasMpvPlayer, isFalse);
      await controller.takeScreenshot();
      controller.enterPip();
      controller.enterDesktopPip();
      expect(calls, isEmpty);
      expect(controller.isDesktopPip, isFalse);
    },
  );

  testWidgets(
    'F and triggerFullScreen wait for native unlock before leaving fullscreen',
    (tester) async {
      await controller.play();
      final sessionId = openCalls.single.arguments['sessionId'] as int;
      await sendReady(sessionId);
      await sendSnapshot(sessionId: sessionId);
      controller.isFullScreen.value = true;
      await sendLock(sessionId: sessionId, locked: true);

      final keyUnlock = Completer<void>();
      lockAcknowledgement = keyUnlock.future;
      calls.clear();

      await tester.pumpWidget(
        material.MaterialApp(
          home: PlayerFocus(
            plPlayerController: controller,
            onSendDanmaku: () {},
            canPlay: () => true,
            child: const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      expect(calls.map((call) => call.method), ['lock']);
      expect(calls.single.arguments, {
        'sessionId': sessionId,
        'locked': false,
      });
      expect(controller.controlsLock.value, isTrue);
      expect(controller.isFullScreen.value, isTrue);

      await sendLock(sessionId: sessionId, locked: false);
      await tester.pump();
      expect(controller.controlsLock.value, isFalse);
      expect(controller.isFullScreen.value, isTrue);

      keyUnlock.complete();
      await tester.pump();
      expect(controller.isFullScreen.value, isFalse);

      // Direct triggerFullScreen(status: false) obeys the same unlock ordering.
      controller.isFullScreen.value = true;
      await sendLock(sessionId: sessionId, locked: true);
      final directUnlock = Completer<void>();
      lockAcknowledgement = directUnlock.future;
      calls.clear();

      final exitFullscreen = controller.triggerFullScreen(status: false);
      await tester.pump();
      expect(calls.map((call) => call.method), ['lock']);
      expect(controller.isFullScreen.value, isTrue);

      await sendLock(sessionId: sessionId, locked: false);
      directUnlock.complete();
      await exitFullscreen;
      expect(controller.isFullScreen.value, isFalse);

      await sendClosed(sessionId: sessionId);
      await tester.pump();
    },
  );

  testWidgets(
    'fullscreen remains locked and active when native unlock fails or source changes mid-unlock',
    (tester) async {
      PlPlayerController.isAndroidOverride = true;
      (GStorage.setting as _MemoryBox)
              .data[SettingBoxKey.dolbyVisionProfile5Mode] =
          DolbyVisionProfile5Mode.media3.name;

      await tester.pumpWidget(
        material.MaterialApp(
          builder: FlutterSmartDialog.init(),
          home: PlayerFocus(
            plPlayerController: controller,
            onSendDanmaku: () {},
            canPlay: () => true,
            child: const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();

      await controller.play();
      final sessionId = openCalls.single.arguments['sessionId'] as int;
      await sendReady(sessionId);
      await sendSnapshot(sessionId: sessionId);
      controller.isFullScreen.value = true;
      await sendLock(sessionId: sessionId, locked: true);

      // Native rejects unlock with unsupported status.
      lockReply = const {
        'status': 'unsupported',
        'message': 'Unlock denied',
      };
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      expect(controller.controlsLock.value, isTrue);
      expect(controller.isFullScreen.value, isTrue);

      // Native throws PlatformException on unlock.
      lockError = PlatformException(code: 'detached', message: 'Detached');
      await controller.triggerFullScreen(status: false);
      await tester.pump();
      expect(controller.controlsLock.value, isTrue);
      expect(controller.isFullScreen.value, isTrue);

      // Source changes mid-unlock while lock(false) acknowledgement is pending.
      lockError = null;
      lockReply = const {'status': 'executed'};
      final unlock = Completer<void>();
      lockAcknowledgement = unlock.future;
      final exitFullscreen = controller.triggerFullScreen(status: false);
      await tester.pump();

      final switchSource = controller.setDataSource(
        NetworkSource(videoSource: '/next.mp4', audioSource: null),
        autoplay: false,
        videoCodecs: 'dvhe.05.06',
      );
      await tester.pump();

      unlock.complete();
      await exitFullscreen;
      expect(controller.isFullScreen.value, isTrue);

      await sendClosed(sessionId: sessionId);
      await switchSource;
      expect(controller.useMedia3.value, isTrue);
      expect(controller.videoPlayerController, isNull);
      expect(controller.dataStatus.value, DataStatus.loaded);
      final dismissed = SmartDialog.dismiss(status: SmartStatus.allToast);
      await tester.pumpAndSettle();
      await dismissed;
    },
  );

  testWidgets(
    'PlayerFocus respects capabilities and routes supported Media3 keys',
    (tester) async {
      await controller.play();
      final sessionId = openCalls.single.arguments['sessionId'] as int;
      await sendReady(sessionId);
      await sendSnapshot(
        sessionId: sessionId,
        position: 30000,
        duration: 60000,
      );

      var danmakuSent = 0;
      await tester.pumpWidget(
        material.MaterialApp(
          home: PlayerFocus(
            plPlayerController: controller,
            onSendDanmaku: () => danmakuSent++,
            canPlay: () => true,
            child: const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();
      calls.clear();

      // Unsupported mpv-only shortcuts are no-ops.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(controller.isMuted, isFalse);
      expect(danmakuSent, 0);
      expect(calls, isEmpty);

      // Supported Space and ArrowLeft/ArrowRight route through Media3.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(controller.playerStatus, PlayerStatus.paused);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(controller.playerStatus, PlayerStatus.playing);
      expect(calls.map((call) => call.method), ['pause', 'play']);
      expect(calls[0].arguments, {'sessionId': sessionId});
      expect(calls[1].arguments, {'sessionId': sessionId});

      calls.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(calls.map((call) => call.method), ['seek', 'play']);
      expect(calls.first.arguments, {
        'sessionId': sessionId,
        'positionMs': 20000,
      });

      await sendSnapshot(
        sessionId: sessionId,
        position: 20000,
        duration: 60000,
      );
      calls.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(calls.map((call) => call.method), ['seek', 'play']);
      expect(calls.first.arguments, {
        'sessionId': sessionId,
        'positionMs': 30000,
      });

      await sendClosed(sessionId: sessionId);
      await tester.pump();
    },
  );

  testWidgets(
    'pressing L while opening then exiting fullscreen cancels pending lock before ready',
    (tester) async {
      await tester.pumpWidget(
        material.MaterialApp(
          home: PlayerFocus(
            plPlayerController: controller,
            onSendDanmaku: () {},
            canPlay: () => true,
            child: const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();

      await controller.play();
      final sessionId = openCalls.single.arguments['sessionId'] as int;
      expect(controller.media3Opening.value, isTrue);
      controller.isFullScreen.value = true;

      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(controller.media3SessionState, Media3SessionState.opening);

      await controller.triggerFullScreen(status: false);
      await tester.pump();
      expect(controller.isFullScreen.value, isFalse);
      expect(controller.controlsLock.value, isFalse);

      await sendReady(sessionId);
      await tester.pump();
      expect(controller.media3Active.value, isTrue);
      expect(controller.controlsLock.value, isFalse);
      expect(
        calls.where((call) => call.method == Media3Protocol.lock),
        isEmpty,
      );

      await sendClosed(sessionId: sessionId);
      await tester.pump();
    },
  );

  test(
    'replacing source before pending onForwardBackward seek completes does not play replacement source',
    () async {
      PlPlayerController.isAndroidOverride = true;
      (GStorage.setting as _MemoryBox)
              .data[SettingBoxKey.dolbyVisionProfile5Mode] =
          DolbyVisionProfile5Mode.media3.name;

      await controller.play();
      final firstSessionId = openCalls.single.arguments['sessionId'] as int;
      await sendReady(firstSessionId);
      await sendSnapshot(
        sessionId: firstSessionId,
        position: 10000,
        duration: 60000,
      );

      final pendingSeek = Completer<void>();
      seekAcknowledgement = pendingSeek.future;
      calls.clear();

      controller.onForwardBackward(const Duration(seconds: 30));
      await Future<void>.delayed(Duration.zero);
      expect(
        calls.where((call) => call.method == Media3Protocol.seek),
        hasLength(1),
      );

      final switchSource = controller.setDataSource(
        NetworkSource(videoSource: '/replacement.mp4', audioSource: null),
        autoplay: false,
        videoCodecs: 'dvhe.05.06',
      );
      await Future<void>.delayed(Duration.zero);
      await sendClosed(sessionId: firstSessionId, position: 10000);
      await switchSource;

      pendingSeek.complete();
      await Future<void>.delayed(Duration.zero);

      expect(controller.useMedia3.value, isTrue);
      expect(controller.dataStatus.value, DataStatus.loaded);
      expect(controller.playerStatus, PlayerStatus.paused);
      expect(openCalls, hasLength(1));
      expect(
        calls.where((call) => call.method == Media3Protocol.play),
        isEmpty,
      );
    },
  );

  testWidgets(
    'keyboard temporary speed boost preserves persistent playbackSpeed and restores on lock or pause',
    (tester) async {
      await tester.pumpWidget(
        material.MaterialApp(
          home: PlayerFocus(
            plPlayerController: controller,
            onSendDanmaku: () {},
            canPlay: () => true,
            child: const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();

      await controller.play();
      final sessionId = openCalls.single.arguments['sessionId'] as int;
      await sendReady(sessionId);
      await sendSnapshot(
        sessionId: sessionId,
        position: 10000,
        duration: 60000,
        speed: 1.5,
      );
      await controller.setPlaybackSpeed(1.5);
      expect(controller.playbackSpeed, 1.5);
      calls.clear();

      // Holding ArrowRight boosts speed without overwriting playbackSpeed,
      // and key-up still restores original speed if controlsLock became true.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(controller.longPressStatus.value, isTrue);
      expect(controller.playbackSpeed, 1.5);
      expect(calls.map((call) => call.method), [Media3Protocol.speed]);
      expect(calls.single.arguments, {
        'sessionId': sessionId,
        'speed': 3.0,
      });

      calls.clear();
      controller.controlsLock.value = true;
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(controller.longPressStatus.value, isFalse);
      expect(controller.playbackSpeed, 1.5);
      expect(calls.map((call) => call.method), [Media3Protocol.speed]);
      expect(calls.single.arguments, {
        'sessionId': sessionId,
        'speed': 1.5,
      });

      // Native lock event during boost also restores original speed.
      controller.controlsLock.value = false;
      await controller.setLongPressStatus(true);
      expect(controller.longPressStatus.value, isTrue);
      calls.clear();
      await sendLock(sessionId: sessionId, locked: true);
      await tester.pump();
      expect(controller.controlsLock.value, isTrue);
      expect(controller.longPressStatus.value, isFalse);
      expect(controller.playbackSpeed, 1.5);
      expect(calls.map((call) => call.method), [Media3Protocol.speed]);
      expect(calls.single.arguments, {
        'sessionId': sessionId,
        'speed': 1.5,
      });

      // Pausing during boost restores original speed before pause.
      await sendLock(sessionId: sessionId, locked: false);
      await controller.setLongPressStatus(true);
      expect(controller.longPressStatus.value, isTrue);
      calls.clear();
      await controller.pause();
      expect(controller.longPressStatus.value, isFalse);
      expect(controller.playbackSpeed, 1.5);
      expect(calls.map((call) => call.method), [
        Media3Protocol.speed,
        Media3Protocol.pause,
      ]);
      expect(calls.first.arguments, {
        'sessionId': sessionId,
        'speed': 1.5,
      });

      await sendClosed(sessionId: sessionId, speed: 1.5);
      await tester.pump();
    },
  );
}
