import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/media3_player.dart';
import 'package:PiliPlus/plugin/pl_player/media3_protocol.dart';
import 'package:PiliPlus/plugin/pl_player/models/dolby_vision_profile5_mode.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> send(
    String method, {
    Object? arguments,
    bool hasHandler = true,
  }) async {
    final response = Completer<void>();
    await messenger.handlePlatformMessage(
      Media3Player.channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(method, arguments),
      ),
      (data) {
        if (hasHandler) {
          expect(data, isNotNull);
          expect(const StandardMethodCodec().decodeEnvelope(data!), isNull);
        } else {
          expect(data, isNull);
        }
        response.complete();
      },
    );
    await response.future;
  }

  Media3OpenRequest sampleRequest({
    String video = 'https://video.example/video.m4s',
    String? audio = 'https://audio.example/audio.m4s',
    Duration position = Duration.zero,
    double speed = 1.0,
    Map<String, String> headers = const {},
  }) => Media3OpenRequest(
    video: video,
    audio: audio,
    position: position,
    speed: speed,
    headers: headers,
  );

  tearDown(() {
    Media3Player.resetForTesting();
    messenger.setMockMethodCallHandler(Media3Player.channel, null);
  });

  test('Profile 5 offers only software and native playback', () {
    expect(DolbyVisionProfile5Mode.values, [
      DolbyVisionProfile5Mode.software,
      DolbyVisionProfile5Mode.media3,
    ]);
    for (final mode in DolbyVisionProfile5Mode.values) {
      expect(DolbyVisionProfile5Mode.fromPreference(mode.name), mode);
    }
    for (final retired in ['mediacodec', 'mediacodecCopy']) {
      expect(
        DolbyVisionProfile5Mode.fromPreference(retired),
        DolbyVisionProfile5Mode.software,
      );
    }
    expect(
      () => DolbyVisionProfile5Mode.fromPreference('unknown'),
      throwsArgumentError,
    );
  });

  test('only explicit DV Profile 5 codecs select the native backend', () {
    for (final codec in ['dvhe.05.06', 'dvh1.05.09', 'DVHE.5.06']) {
      expect(DolbyVisionProfile5Mode.isProfile5Codec(codec), isTrue);
    }
    for (final codec in [
      null,
      '',
      'hevc',
      'hvc1.2.4',
      'avc1.640028',
      'av01.0.08M.08',
      'dvhe.08.04',
      'dvh1.07.06',
      'dvhe.50.06',
      'dvhe.05',
    ]) {
      expect(DolbyVisionProfile5Mode.isProfile5Codec(codec), isFalse);
    }
    expect(() => DolbyVisionProfile5Mode.media3.hwdec, throwsStateError);
    expect(DolbyVisionProfile5Mode.software.hwdec, 'no');
  });

  group('Media3OpenRequest', () {
    test('serializes separate streams, headers, sessionId and preferences', () {
      const request = Media3OpenRequest(
        video: 'https://video.example/video.m4s?token=a%26b',
        audio: 'https://audio.example/audio.m4s',
        headers: {
          'User-Agent': 'PiliPlus',
          'Referer': 'https://www.bilibili.com',
        },
        position: Duration(milliseconds: 12345),
        speed: 1.5,
        title: '测试标题 / Episode 2',
        speeds: [0.75, 1, 2.5],
        seekStep: Duration(seconds: 15),
        controlsTimeout: Duration(seconds: 30),
        quickDoubleTap: false,
        longPressSpeed: 0,
        accentColor: 0xFFABCDEF,
      );
      expect(request.toChannelArguments(7), {
        'sessionId': 7,
        'video': 'https://video.example/video.m4s?token=a%26b',
        'audio': 'https://audio.example/audio.m4s',
        'headers': {
          'User-Agent': 'PiliPlus',
          'Referer': 'https://www.bilibili.com',
        },
        'positionMs': 12345,
        'speed': 1.5,
        'title': '测试标题 / Episode 2',
        'speeds': [0.75, 1.0, 2.5],
        'seekStepMs': 15000,
        'controlsTimeoutMs': 30000,
        'quickDoubleTap': false,
        'longPressSpeed': 0.0,
        'accentColor': 0xFFABCDEF,
      });
    });

    test('local muxed files omit empty or null audio and use defaults', () {
      for (final audio in [null, '']) {
        final args = Media3OpenRequest(
          video: '/downloads/测试/video.mp4',
          audio: audio,
          position: Duration.zero,
          speed: 1,
          headers: const {},
        ).toChannelArguments(1);
        expect(args['sessionId'], 1);
        expect(args['video'], '/downloads/测试/video.mp4');
        expect(args.containsKey('audio'), isFalse);
        expect(args['title'], '');
        expect(args['speeds'], [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 3]);
        expect(args['seekStepMs'], 10000);
        expect(args['controlsTimeoutMs'], 3000);
        expect(args['quickDoubleTap'], isTrue);
        expect(args['longPressSpeed'], 3);
        expect(args['accentColor'], 0xFFFFFFFF);
      }
    });

    test('rejects invalid sessionId, position, speeds and timeouts', () {
      for (final sessionId in [0, -1, -99]) {
        expect(
          () => sampleRequest().toChannelArguments(sessionId),
          throwsArgumentError,
        );
      }
      expect(
        () => sampleRequest(
          position: const Duration(milliseconds: -1),
        ).toChannelArguments(1),
        throwsArgumentError,
      );
      for (final speed in [
        0.0,
        -1.0,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(
          () => sampleRequest(speed: speed).toChannelArguments(1),
          throwsArgumentError,
        );
      }
      for (final seekStep in [Duration.zero, const Duration(seconds: -1)]) {
        expect(
          () => Media3OpenRequest(
            video: '/video.mp4',
            position: Duration.zero,
            speed: 1.0,
            headers: const {},
            seekStep: seekStep,
          ).toChannelArguments(1),
          throwsArgumentError,
        );
      }
      for (final timeout in [Duration.zero, const Duration(seconds: -1)]) {
        expect(
          () => Media3OpenRequest(
            video: '/video.mp4',
            position: Duration.zero,
            speed: 1.0,
            headers: const {},
            controlsTimeout: timeout,
          ).toChannelArguments(1),
          throwsArgumentError,
        );
      }
      for (final longPressSpeed in [
        -0.5,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(
          () => Media3OpenRequest(
            video: '/video.mp4',
            position: Duration.zero,
            speed: 1.0,
            headers: const {},
            longPressSpeed: longPressSpeed,
          ).toChannelArguments(1),
          throwsArgumentError,
        );
      }
      for (final speeds in [
        [1.0, 0.0],
        [1.0, -0.5],
        [double.nan],
        [double.infinity],
      ]) {
        expect(
          () => Media3OpenRequest(
            video: '/video.mp4',
            position: Duration.zero,
            speed: 1.0,
            headers: const {},
            speeds: speeds,
          ).toChannelArguments(1),
          throwsArgumentError,
        );
      }
    });
  });

  group('Media3CommandResult.fromMap', () {
    test('parses all command statuses with optional message', () {
      final executed = Media3CommandResult.fromMap({'status': 'executed'});
      expect(executed.status, Media3CommandStatus.executed);
      expect(executed.isExecuted, isTrue);
      expect(executed.isRejectedForeground, isFalse);
      expect(executed.isUnsupported, isFalse);
      expect(executed.isStaleSession, isFalse);
      expect(executed.message, isNull);
      expect(executed.toMap(), {'status': 'executed'});

      final rejected = Media3CommandResult.fromMap({
        'status': 'rejectedForeground',
        'message': 'Activity is backgrounded',
      });
      expect(rejected.status, Media3CommandStatus.rejectedForeground);
      expect(rejected.isRejectedForeground, isTrue);
      expect(rejected.message, 'Activity is backgrounded');
      expect(rejected.toMap(), {
        'status': 'rejectedForeground',
        'message': 'Activity is backgrounded',
      });

      final unsupported = Media3CommandResult.fromMap({
        'status': 'unsupported',
        'message': 'No tracks',
      });
      expect(unsupported.status, Media3CommandStatus.unsupported);
      expect(unsupported.isUnsupported, isTrue);
      expect(unsupported.message, 'No tracks');

      final stale = Media3CommandResult.fromMap({
        'status': 'staleSession',
      });
      expect(stale.status, Media3CommandStatus.staleSession);
      expect(stale.isStaleSession, isTrue);
    });

    test('rejects null, non-Map, missing/unknown status and bad message', () {
      for (final invalid in <Object?>[
        null,
        'executed',
        true,
        42,
        <Object?>[],
        <Object?, Object?>{},
        <Object?, Object?>{'message': 'missing status'},
        <Object?, Object?>{'status': null},
        <Object?, Object?>{'status': 1},
        <Object?, Object?>{'status': 'accepted'},
        <Object?, Object?>{'status': 'unknown'},
        <Object?, Object?>{'status': 'executed', 'message': 123},
        <Object?, Object?>{'status': 'rejectedForeground', 'message': true},
      ]) {
        expect(
          () => Media3CommandResult.fromMap(invalid),
          throwsFormatException,
        );
      }
    });
  });

  group('Media3Player.open', () {
    test(
      'returns Media3OpenSession immediately while closed awaits closed event',
      () async {
        late MethodCall captured;
        messenger.setMockMethodCallHandler(Media3Player.channel, (call) async {
          captured = call;
          return {'status': 'executed'};
        });

        final events = <Media3Event>[];
        final session = await Media3Player.open(
          sampleRequest(
            position: const Duration(seconds: 12),
            speed: 1.25,
            headers: const {'User-Agent': 'PiliPlus'},
          ),
          onEvent: events.add,
        );

        expect(captured.method, Media3Protocol.open);
        expect(session.sessionId, greaterThan(0));
        expect(captured.arguments['sessionId'], session.sessionId);
        expect(session.openResult.isExecuted, isTrue);

        var closedCompleted = false;
        unawaited(session.closed.then((_) => closedCompleted = true));
        await Future<void>.delayed(Duration.zero);
        expect(closedCompleted, isFalse);

        await send(
          Media3Protocol.readyEvent,
          arguments: {'sessionId': session.sessionId},
        );
        expect(events.single, isA<Media3ReadyEvent>());

        await send(
          Media3Protocol.closedEvent,
          arguments: {
            'sessionId': session.sessionId,
            'reason': 'completed',
            'positionMs': 60000,
            'durationMs': 60000,
            'speed': 1.25,
          },
        );

        final closed = await session.closed;
        expect(closedCompleted, isTrue);
        expect(closed.reason, Media3CloseReason.completed);
        expect(closed.completed, isTrue);
        expect(closed.position, const Duration(milliseconds: 60000));
        expect(closed.duration, const Duration(milliseconds: 60000));
        expect(closed.speed, 1.25);
        await send(
          Media3Protocol.lockEvent,
          arguments: {'sessionId': session.sessionId, 'locked': true},
          hasHandler: false,
        );
      },
    );

    test(
      'rejectedForeground open cleans up session immediately without throwing',
      () async {
        var openCount = 0;
        messenger.setMockMethodCallHandler(Media3Player.channel, (call) async {
          openCount++;
          if (openCount == 1) {
            return {
              'status': 'rejectedForeground',
              'message': 'Backgrounded',
            };
          }
          return {'status': 'executed'};
        });

        final events = <Media3Event>[];
        final first = await Media3Player.open(
          sampleRequest(
            position: const Duration(seconds: 5),
            speed: 1.5,
          ),
          onEvent: events.add,
        );

        expect(first.openResult.isRejectedForeground, isTrue);
        expect(first.openResult.message, 'Backgrounded');
        final firstClosed = await first.closed;
        expect(firstClosed.reason, Media3CloseReason.closed);
        expect(firstClosed.position, const Duration(seconds: 5));
        expect(firstClosed.duration, isNull);
        expect(firstClosed.speed, 1.5);
        expect(events, isEmpty);

        await send(
          Media3Protocol.readyEvent,
          arguments: {'sessionId': first.sessionId},
          hasHandler: false,
        );

        final second = await Media3Player.open(sampleRequest());
        expect(second.openResult.isExecuted, isTrue);
        expect(second.sessionId, greaterThan(first.sessionId));
      },
    );

    test('null or malformed open reply throws FormatException and cleans up', () async {
      for (final reply in <Object?>[
        null,
        <Object?, Object?>{},
        <Object?, Object?>{'status': 'bogus'},
      ]) {
        messenger.setMockMethodCallHandler(
          Media3Player.channel,
          (_) async => reply,
        );
        await expectLater(
          Media3Player.open(sampleRequest(), sessionId: 1),
          throwsFormatException,
        );
        await send(
          Media3Protocol.readyEvent,
          arguments: {'sessionId': 1},
          hasHandler: false,
        );
      }

      messenger.setMockMethodCallHandler(
        Media3Player.channel,
        (_) async => {'status': 'executed'},
      );
      final recovered = await Media3Player.open(sampleRequest());
      expect(recovered.openResult.isExecuted, isTrue);
    });

    test(
      'overlapping open throws busy without disrupting active session events',
      () async {
        var openCalls = 0;
        messenger.setMockMethodCallHandler(Media3Player.channel, (call) async {
          expect(call.method, Media3Protocol.open);
          openCalls++;
          return {'status': 'executed'};
        });

        final events = <Media3Event>[];
        final active = await Media3Player.open(
          sampleRequest(),
          onEvent: events.add,
        );

        await expectLater(
          Media3Player.open(
            sampleRequest(video: '/other.mp4'),
            onEvent: (_) => fail('Rejected session received event'),
          ),
          throwsA(
            isA<PlatformException>().having(
              (error) => error.code,
              'code',
              Media3Protocol.busy,
            ),
          ),
        );
        expect(openCalls, 1);

        await send(
          Media3Protocol.readyEvent,
          arguments: {'sessionId': active.sessionId},
        );
        await send(
          Media3Protocol.snapshotEvent,
          arguments: {
            'sessionId': active.sessionId,
            'positionMs': 12345,
            'durationMs': 60000,
            'speed': 1.25,
            'effectiveSpeed': 1.25,
            'temporarySpeedBoost': false,
            'playing': true,
            'buffering': false,
          },
        );
        await send(
          Media3Protocol.seekEvent,
          arguments: {
            'sessionId': active.sessionId,
            'positionMs': 20000,
            'reason': 'seek',
          },
        );
        await send(
          Media3Protocol.lockEvent,
          arguments: {'sessionId': active.sessionId, 'locked': true},
        );
        await send(
          Media3Protocol.fullscreenEvent,
          arguments: {'sessionId': active.sessionId},
        );
        await send(
          Media3Protocol.backEvent,
          arguments: {'sessionId': active.sessionId},
        );
        await send(
          Media3Protocol.closedEvent,
          arguments: {
            'sessionId': active.sessionId,
            'reason': 'closed',
            'positionMs': 20000,
            'durationMs': 60000,
            'speed': 1.25,
          },
        );

        expect(events.map((event) => event.runtimeType), [
          Media3ReadyEvent,
          Media3SnapshotEvent,
          Media3SeekEvent,
          Media3LockEvent,
          Media3FullscreenEvent,
          Media3BackEvent,
          Media3ClosedEvent,
        ]);
        final closed = await active.closed;
        expect(closed.position, const Duration(milliseconds: 20000));
        await send(
          Media3Protocol.lockEvent,
          arguments: {'sessionId': active.sessionId, 'locked': false},
          hasHandler: false,
        );
      },
    );
  });

  group('typed commands', () {
    test('serialize sessionId and typed arguments and parse all statuses', () async {
      final calls = <MethodCall>[];
      var nextReply = <String, Object?>{'status': 'executed'};
      messenger.setMockMethodCallHandler(Media3Player.channel, (call) async {
        calls.add(call);
        return nextReply;
      });

      expect((await Media3Player.play(5)).isExecuted, isTrue);

      nextReply = {'status': 'rejectedForeground', 'message': 'Background'};
      final rejected = await Media3Player.play(5);
      expect(rejected.isRejectedForeground, isTrue);
      expect(rejected.message, 'Background');

      nextReply = {'status': 'unsupported', 'message': 'No seek'};
      expect((await Media3Player.pause(5)).isUnsupported, isTrue);

      nextReply = {'status': 'staleSession'};
      expect(
        (await Media3Player.seek(5, const Duration(seconds: 42)))
            .isStaleSession,
        isTrue,
      );

      nextReply = {'status': 'executed'};
      expect((await Media3Player.setSpeed(5, 1.5)).isExecuted, isTrue);
      expect((await Media3Player.setLocked(5, true)).isExecuted, isTrue);
      expect((await Media3Player.setLocked(5, false)).isExecuted, isTrue);
      expect((await Media3Player.close(5)).isExecuted, isTrue);

      expect(calls.map((call) => call.method), [
        Media3Protocol.play,
        Media3Protocol.play,
        Media3Protocol.pause,
        Media3Protocol.seek,
        Media3Protocol.speed,
        Media3Protocol.lock,
        Media3Protocol.lock,
        Media3Protocol.close,
      ]);
      expect(calls[0].arguments, {'sessionId': 5});
      expect(calls[2].arguments, {'sessionId': 5});
      expect(calls[3].arguments, {'sessionId': 5, 'positionMs': 42000});
      expect(calls[4].arguments, {'sessionId': 5, 'speed': 1.5});
      expect(calls[5].arguments, {'sessionId': 5, 'locked': true});
      expect(calls[6].arguments, {'sessionId': 5, 'locked': false});
      expect(calls[7].arguments, {'sessionId': 5});
    });

    test('validate invalid arguments before invoking platform channel', () async {
      var channelCalls = 0;
      messenger.setMockMethodCallHandler(Media3Player.channel, (_) async {
        channelCalls++;
        return {'status': 'executed'};
      });

      for (final invalidId in [0, -1]) {
        expect(() => Media3Player.play(invalidId), throwsArgumentError);
        expect(() => Media3Player.pause(invalidId), throwsArgumentError);
        expect(
          () => Media3Player.seek(invalidId, Duration.zero),
          throwsArgumentError,
        );
        expect(() => Media3Player.setSpeed(invalidId, 1.0), throwsArgumentError);
        expect(
          () => Media3Player.setLocked(invalidId, true),
          throwsArgumentError,
        );
        expect(() => Media3Player.close(invalidId), throwsArgumentError);
      }

      expect(
        () => Media3Player.seek(1, const Duration(milliseconds: -1)),
        throwsArgumentError,
      );
      for (final badSpeed in [
        0.0,
        -2.0,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(
          () => Media3Player.setSpeed(1, badSpeed),
          throwsArgumentError,
        );
      }

      expect(channelCalls, 0);
    });

    test('throw FormatException on null or malformed command replies', () async {
      Object? reply;
      messenger.setMockMethodCallHandler(
        Media3Player.channel,
        (_) async => reply,
      );

      for (final bad in <Object?>[
        null,
        true,
        false,
        'executed',
        <Object?, Object?>{},
        <Object?, Object?>{'status': 'invalid'},
      ]) {
        reply = bad;
        await expectLater(Media3Player.play(1), throwsFormatException);
        await expectLater(Media3Player.pause(1), throwsFormatException);
        await expectLater(
          Media3Player.seek(1, Duration.zero),
          throwsFormatException,
        );
        await expectLater(Media3Player.setSpeed(1, 1.0), throwsFormatException);
        await expectLater(
          Media3Player.setLocked(1, true),
          throwsFormatException,
        );
        await expectLater(Media3Player.close(1), throwsFormatException);
      }
    });
  });

  group('typed events', () {
    test('parses every Media3Event variant accurately', () {
      final ready = Media3Event.parse(
        Media3Protocol.readyEvent,
        {'sessionId': 3},
      );
      expect(ready, isA<Media3ReadyEvent>());
      expect(ready.sessionId, 3);

      final unknownDurationSnapshot =
          Media3Event.parse(Media3Protocol.snapshotEvent, {
            'sessionId': 3,
            'positionMs': 4500,
            'durationMs': null,
            'speed': 1.25,
            'effectiveSpeed': 3.0,
            'temporarySpeedBoost': true,
            'playing': true,
            'buffering': false,
          }) as Media3SnapshotEvent;
      expect(
        unknownDurationSnapshot.position,
        const Duration(milliseconds: 4500),
      );
      expect(unknownDurationSnapshot.duration, isNull);
      expect(unknownDurationSnapshot.speed, 1.25);
      expect(unknownDurationSnapshot.effectiveSpeed, 3.0);
      expect(unknownDurationSnapshot.temporarySpeedBoost, isTrue);
      expect(unknownDurationSnapshot.playing, isTrue);
      expect(unknownDurationSnapshot.buffering, isFalse);

      final knownDurationSnapshot =
          Media3Event.parse(Media3Protocol.snapshotEvent, {
            'sessionId': 3,
            'positionMs': 5000,
            'durationMs': 90000,
            'speed': 1,
            'effectiveSpeed': 1,
            'temporarySpeedBoost': false,
            'playing': false,
            'buffering': true,
          }) as Media3SnapshotEvent;
      expect(
        knownDurationSnapshot.duration,
        const Duration(milliseconds: 90000),
      );
      expect(knownDurationSnapshot.temporarySpeedBoost, isFalse);
      expect(knownDurationSnapshot.playing, isFalse);
      expect(knownDurationSnapshot.buffering, isTrue);

      final userSeek =
          Media3Event.parse(Media3Protocol.seekEvent, {
            'sessionId': 3,
            'positionMs': 15000,
            'reason': 'seek',
          }) as Media3SeekEvent;
      expect(userSeek.position, const Duration(milliseconds: 15000));
      expect(userSeek.reason, Media3SeekReason.seek);

      final adjustSeek =
          Media3Event.parse(Media3Protocol.seekEvent, {
            'sessionId': 3,
            'positionMs': 15500,
            'reason': 'seekAdjustment',
          }) as Media3SeekEvent;
      expect(adjustSeek.reason, Media3SeekReason.seekAdjustment);

      final lock =
          Media3Event.parse(Media3Protocol.lockEvent, {
            'sessionId': 3,
            'locked': true,
          }) as Media3LockEvent;
      expect(lock.locked, isTrue);

      expect(
        Media3Event.parse(Media3Protocol.fullscreenEvent, {'sessionId': 3}),
        isA<Media3FullscreenEvent>(),
      );
      expect(
        Media3Event.parse(Media3Protocol.backEvent, {'sessionId': 3}),
        isA<Media3BackEvent>(),
      );

      final completed =
          Media3Event.parse(Media3Protocol.closedEvent, {
            'sessionId': 3,
            'reason': 'completed',
            'positionMs': 90000,
            'durationMs': 90000,
            'speed': 1.25,
          }) as Media3ClosedEvent;
      expect(completed.reason, Media3CloseReason.completed);
      expect(completed.completed, isTrue);
      expect(completed.error, isNull);

      final failed =
          Media3Event.parse(Media3Protocol.closedEvent, {
            'sessionId': 3,
            'reason': 'failed',
            'positionMs': 1234,
            'durationMs': null,
            'speed': 1.0,
            'error': 'Decoder unavailable',
          }) as Media3ClosedEvent;
      expect(failed.reason, Media3CloseReason.failed);
      expect(failed.completed, isFalse);
      expect(failed.duration, isNull);
      expect(failed.error, 'Decoder unavailable');
    });

    test('rejects malformed events and unknown event methods', () {
      expect(
        () => Media3Event.parse('state', {'sessionId': 1}),
        throwsA(isA<MissingPluginException>()),
      );
      expect(
        () => Media3Event.parse('unknown', {'sessionId': 1}),
        throwsA(isA<MissingPluginException>()),
      );

      for (final badArgs in <Object?>[
        null,
        'not a map',
        <Object?, Object?>{},
        <Object?, Object?>{'sessionId': 0},
        <Object?, Object?>{'sessionId': -1},
        <Object?, Object?>{'sessionId': '1'},
      ]) {
        expect(
          () => Media3Event.parse(Media3Protocol.readyEvent, badArgs),
          throwsFormatException,
        );
      }

      final validSnapshot = <Object?, Object?>{
        'sessionId': 1,
        'positionMs': 0,
        'durationMs': 1000,
        'speed': 1.0,
        'effectiveSpeed': 1.0,
        'temporarySpeedBoost': false,
        'playing': true,
        'buffering': false,
      };
      for (final mutation in <Map<Object?, Object?>>[
        {...validSnapshot, 'positionMs': -1},
        {...validSnapshot, 'positionMs': null},
        {...validSnapshot, 'durationMs': -5},
        {...validSnapshot, 'durationMs': '1000'},
        {...validSnapshot, 'speed': double.nan},
        {...validSnapshot, 'speed': 0},
        {...validSnapshot, 'effectiveSpeed': -1},
        {...validSnapshot, 'temporarySpeedBoost': 'true'},
        {...validSnapshot, 'playing': 1},
        {...validSnapshot, 'buffering': null},
      ]) {
        expect(
          () => Media3Event.parse(Media3Protocol.snapshotEvent, mutation),
          throwsFormatException,
        );
      }

      for (final badSeek in <Map<Object?, Object?>>[
        {'sessionId': 1, 'positionMs': -1, 'reason': 'seek'},
        {'sessionId': 1, 'positionMs': 100, 'reason': 'other'},
        {'sessionId': 1, 'positionMs': 100, 'reason': null},
      ]) {
        expect(
          () => Media3Event.parse(Media3Protocol.seekEvent, badSeek),
          throwsFormatException,
        );
      }

      expect(
        () => Media3Event.parse(Media3Protocol.lockEvent, {
          'sessionId': 1,
          'locked': 'true',
        }),
        throwsFormatException,
      );

      for (final badClosed in <Map<Object?, Object?>>[
        {
          'sessionId': 1,
          'reason': 'done',
          'positionMs': 0,
          'speed': 1.0,
        },
        {
          'sessionId': 1,
          'reason': 'closed',
          'positionMs': -1,
          'speed': 1.0,
        },
        {
          'sessionId': 1,
          'reason': 'closed',
          'positionMs': 0,
          'durationMs': -1,
          'speed': 1.0,
        },
        {
          'sessionId': 1,
          'reason': 'closed',
          'positionMs': 0,
          'speed': double.nan,
        },
        {
          'sessionId': 1,
          'reason': 'failed',
          'positionMs': 0,
          'speed': 1.0,
          'error': 42,
        },
      ]) {
        expect(
          () => Media3Event.parse(Media3Protocol.closedEvent, badClosed),
          throwsFormatException,
        );
      }
    });

    test('ignores events with stale or mismatched sessionId', () async {
      messenger.setMockMethodCallHandler(
        Media3Player.channel,
        (_) async => {'status': 'executed'},
      );

      final events = <Media3Event>[];
      final session = await Media3Player.open(
        sampleRequest(),
        sessionId: 10,
        onEvent: events.add,
      );
      var closedCompleted = false;
      unawaited(session.closed.then((_) => closedCompleted = true));

      for (final wrongId in [9, 11]) {
        await send(Media3Protocol.readyEvent, arguments: {'sessionId': wrongId});
        await send(
          Media3Protocol.snapshotEvent,
          arguments: {
            'sessionId': wrongId,
            'positionMs': 1000,
            'durationMs': 5000,
            'speed': 2.0,
            'effectiveSpeed': 2.0,
            'temporarySpeedBoost': false,
            'playing': true,
            'buffering': false,
          },
        );
        await send(
          Media3Protocol.seekEvent,
          arguments: {
            'sessionId': wrongId,
            'positionMs': 2000,
            'reason': 'seek',
          },
        );
        await send(
          Media3Protocol.lockEvent,
          arguments: {'sessionId': wrongId, 'locked': true},
        );
        await send(
          Media3Protocol.fullscreenEvent,
          arguments: {'sessionId': wrongId},
        );
        await send(
          Media3Protocol.backEvent,
          arguments: {'sessionId': wrongId},
        );
        await send(
          Media3Protocol.closedEvent,
          arguments: {
            'sessionId': wrongId,
            'reason': 'completed',
            'positionMs': 5000,
            'durationMs': 5000,
            'speed': 1.0,
          },
        );
      }

      expect(events, isEmpty);
      expect(closedCompleted, isFalse);

      await send(
        Media3Protocol.closedEvent,
        arguments: {
          'sessionId': 10,
          'reason': 'closed',
          'positionMs': 0,
          'durationMs': 5000,
          'speed': 1.0,
        },
      );
      expect((await session.closed).sessionId, 10);
    });

    test(
      'closed event clears session before invoking onEvent for immediate reopen',
      () async {
        final openedIds = <int>[];
        messenger.setMockMethodCallHandler(Media3Player.channel, (call) async {
          expect(call.method, Media3Protocol.open);
          openedIds.add(call.arguments['sessionId'] as int);
          return {'status': 'executed'};
        });

        Media3OpenSession? reopened;
        final reopenedEvents = <Media3Event>[];
        final first = await Media3Player.open(
          sampleRequest(),
          onEvent: (event) {
            if (event is Media3ClosedEvent) {
              unawaited(
                Media3Player.open(
                  sampleRequest(position: Duration.zero),
                  onEvent: reopenedEvents.add,
                ).then((session) => reopened = session),
              );
            }
          },
        );

        await send(
          Media3Protocol.closedEvent,
          arguments: {
            'sessionId': first.sessionId,
            'reason': 'completed',
            'positionMs': 60000,
            'durationMs': 60000,
            'speed': 1.0,
          },
        );
        await first.closed;
        await Future<void>.delayed(Duration.zero);

        expect(reopened, isNotNull);
        expect(reopened!.openResult.isExecuted, isTrue);
        expect(openedIds, [first.sessionId, reopened!.sessionId]);
        expect(reopened!.sessionId, greaterThan(first.sessionId));

        await send(
          Media3Protocol.readyEvent,
          arguments: {'sessionId': reopened!.sessionId},
        );
        expect(reopenedEvents.single, isA<Media3ReadyEvent>());
      },
    );

    test(
      'close returning staleSession clears active session, completes closed once, and allows reopen',
      () async {
        final methods = <String>[];
        messenger.setMockMethodCallHandler(Media3Player.channel, (call) async {
          methods.add(call.method);
          if (call.method == Media3Protocol.close) {
            return {'status': 'staleSession'};
          }
          return {'status': 'executed'};
        });

        final first = await Media3Player.open(
          sampleRequest(
            position: const Duration(seconds: 7),
            speed: 1.5,
          ),
        );
        var closedCount = 0;
        unawaited(first.closed.then((_) => closedCount++));

        final closeResult = await Media3Player.close(first.sessionId);
        expect(closeResult.isStaleSession, isTrue);

        final closed = await first.closed;
        await Future<void>.delayed(Duration.zero);
        expect(closedCount, 1);
        expect(closed.sessionId, first.sessionId);
        expect(closed.reason, Media3CloseReason.closed);
        expect(closed.position, const Duration(seconds: 7));
        expect(closed.duration, isNull);
        expect(closed.speed, 1.5);

        await send(
          Media3Protocol.readyEvent,
          arguments: {'sessionId': first.sessionId},
          hasHandler: false,
        );

        final second = await Media3Player.open(sampleRequest());
        expect(second.openResult.isExecuted, isTrue);
        expect(second.sessionId, greaterThan(first.sessionId));
        expect(methods, [
          Media3Protocol.open,
          Media3Protocol.close,
          Media3Protocol.open,
        ]);

        await send(
          Media3Protocol.closedEvent,
          arguments: {
            'sessionId': second.sessionId,
            'reason': 'closed',
            'positionMs': 0,
            'durationMs': 60000,
            'speed': 1.0,
          },
        );
        await second.closed;
      },
    );
  });
}
