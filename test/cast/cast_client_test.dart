import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ilovlya/src/cast/cast_client.dart';
import 'package:ilovlya/src/cast/cast_message.dart';
import 'package:ilovlya/src/cast/cast_models.dart';
import 'package:ilovlya/src/cast/cast_transport.dart';

class FakeCastTransport implements CastTransport {
  final StreamController<CastMessage> inbound = StreamController<CastMessage>.broadcast();
  final List<CastMessage> sent = [];
  bool closed = false;
  void Function(CastMessage message)? onSend;

  @override
  Stream<CastMessage> get messages => inbound.stream;

  @override
  Future<void> send(CastMessage message) async {
    if (closed) {
      throw StateError('Transport is closed');
    }
    sent.add(message);
    onSend?.call(message);
  }

  void receiveJson({
    required String sourceId,
    required String destinationId,
    required String namespace,
    required Map<String, dynamic> payload,
  }) {
    if (!inbound.isClosed) {
      inbound.add(
        CastMessage.json(
          sourceId: sourceId,
          destinationId: destinationId,
          namespace: namespace,
          payload: payload,
        ),
      );
    }
  }

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    await inbound.close();
  }
}

void main() {
  group('CastClient protocol lifecycle (AC-2, AC-8)', () {
    test('connects, launches CC1AD845, loads media with metadata/thumbnail guard, controls playback & volume, and disconnects cleanly', () async {
      final transport = FakeCastTransport();
      final client = CastClient(
        transport: transport,
        senderId: 'sender-test',
        heartbeatInterval: const Duration(minutes: 5),
        heartbeatTimeout: const Duration(minutes: 10),
      );
      final events = <CastClientEvent>[];
      final sub = client.events.listen(events.add);

      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        final type = json['type'] as String?;
        final reqId = json['requestId'];
        if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: client.senderId,
            namespace: castNamespaceReceiver,
            payload: {
              'type': 'RECEIVER_STATUS',
              'requestId': reqId,
              'status': {
                'applications': [
                  {'appId': 'E8C28D3C', 'displayName': 'Backdrop', 'isIdleScreen': true},
                ],
                'volume': {'controlType': 'attenuation', 'level': 0.5, 'muted': true, 'stepInterval': 0.05},
              },
            },
          );
        } else if (msg.namespace == castNamespaceReceiver && type == 'LAUNCH') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: client.senderId,
            namespace: castNamespaceReceiver,
            payload: {
              'type': 'RECEIVER_STATUS',
              'requestId': reqId,
              'status': {
                'applications': [
                  {
                    'appId': defaultMediaReceiverAppId,
                    'sessionId': 'sess-1',
                    'transportId': 'trans-1',
                  },
                ],
                'volume': {'controlType': 'attenuation', 'level': 0.5, 'muted': true, 'stepInterval': 0.05},
              },
            },
          );
        } else if (msg.namespace == castNamespaceMedia && type == 'LOAD') {
          // Simulate stale unsolicited MEDIA_STATUS from an older mediaSessionId before our LOAD reply!
          transport.receiveJson(
            sourceId: 'trans-1',
            destinationId: client.senderId,
            namespace: castNamespaceMedia,
            payload: {
              'type': 'MEDIA_STATUS',
              'requestId': 0,
              'status': [
                {
                  'mediaSessionId': 999,
                  'playerState': 'IDLE',
                  'idleReason': 'INTERRUPTED',
                  'currentTime': 0,
                },
              ],
            },
          );
          // Correlated LOAD response with media.duration.
          transport.receiveJson(
            sourceId: 'trans-1',
            destinationId: client.senderId,
            namespace: castNamespaceMedia,
            payload: {
              'type': 'MEDIA_STATUS',
              'requestId': reqId,
              'status': [
                {
                  'mediaSessionId': 42,
                  'playerState': 'BUFFERING',
                  'currentTime': 120.0,
                  'media': {
                    'contentId': 'https://ilovlya.space/api/recordings/downloads/d1/content',
                    'duration': 3600.0,
                  },
                },
              ],
            },
          );
        }
      };

      await client.connect();
      expect(client.volume?.level, 0.5);
      expect(client.volume?.muted, isTrue);

      await client.ensureDefaultReceiver();
      expect(client.appSessionId, 'sess-1');
      expect(client.transportId, 'trans-1');

      await client.load(
        contentUrl: 'https://ilovlya.space/api/recordings/downloads/d1/content',
        contentType: 'video/mp4',
        title: 'Test Movie',
        subtitle: 'Uploader',
        // Bare origin must NOT be sent as an image URL.
        thumbnailUrl: 'https://ilovlya.space',
        currentTime: 120,
      );

      expect(client.mediaSessionId, 42);

      // Verify LOAD payload structure & absence of bearer tokens (AC-8).
      final loadMsg = transport.sent.firstWhere((m) => m.decodeJsonPayload()?['type'] == 'LOAD');
      final loadJson = loadMsg.decodeJsonPayload()!;
      expect(loadJson['currentTime'], 120.0);
      final meta = (loadJson['media'] as Map)['metadata'] as Map;
      expect(meta['title'], 'Test Movie');
      expect(meta['subtitle'], 'Uploader');
      expect(meta.containsKey('images'), isFalse);

      // Subsequent MEDIA_STATUS omits `media` object; sticky duration (3600) must remain intact.
      transport.receiveJson(
        sourceId: 'trans-1',
        destinationId: client.senderId,
        namespace: castNamespaceMedia,
        payload: {
          'type': 'MEDIA_STATUS',
          'requestId': 0,
          'status': [
            {'mediaSessionId': 42, 'playerState': 'PLAYING', 'currentTime': 125.0},
          ],
        },
      );
      await Future<void>.delayed(Duration.zero);
      final playingEvent = events.whereType<CastMediaStatusEvent>().last;
      expect(playingEvent.playerState, 'PLAYING');
      expect(playingEvent.duration, 3600.0);
      expect(playingEvent.currentTime, 125.0);

      // Transport commands
      await client.pause();
      await client.play();
      await client.seek(200);
      expect(transport.sent.map((m) => m.decodeJsonPayload()?['type']), containsAll(['PAUSE', 'PLAY', 'SEEK']));

      // Dragging volume to > 0 while muted must send level and separate unmute command.
      await client.setVolume(level: 0.75);
      final volMsgs = transport.sent.where((m) => m.decodeJsonPayload()?['type'] == 'SET_VOLUME').toList();
      expect(volMsgs.length, 2);
      expect((volMsgs[0].decodeJsonPayload()!['volume'] as Map), {'level': 0.75});
      expect((volMsgs[1].decodeJsonPayload()!['volume'] as Map), {'muted': false});

      // Empty MEDIA_STATUS status: [] transitions to IDLE and clears mediaSessionId.
      transport.receiveJson(
        sourceId: 'trans-1',
        destinationId: client.senderId,
        namespace: castNamespaceMedia,
        payload: {'type': 'MEDIA_STATUS', 'requestId': 0, 'status': []},
      );
      await Future<void>.delayed(Duration.zero);
      expect(client.mediaSessionId, isNull);
      expect(events.whereType<CastMediaStatusEvent>().last.playerState, 'IDLE');

      // Clean disconnect sends receiver STOP + CLOSE frames.
      await client.disconnect(stopApp: true);
      expect(client.isClosed, isTrue);
      expect(
        transport.sent.any((m) => m.namespace == castNamespaceReceiver && m.decodeJsonPayload()?['type'] == 'STOP'),
        isTrue,
      );
      expect(
        transport.sent.where((m) => m.namespace == castNamespaceConnection && m.decodeJsonPayload()?['type'] == 'CLOSE').length,
        2,
      );

      // AC-8: no bearer token or Authorization header in any outbound message.
      for (final m in transport.sent) {
        expect(m.payloadUtf8 ?? '', isNot(contains('Bearer')));
        expect(m.payloadUtf8 ?? '', isNot(contains('Authorization')));
      }

      await sub.cancel();
    });

    test('joins already-running CC1AD845 without sending LAUNCH and attaches valid thumbnail URL', () async {
      final transport = FakeCastTransport();
      final client = CastClient(
        transport: transport,
        senderId: 'sender-join',
        heartbeatInterval: const Duration(minutes: 5),
        heartbeatTimeout: const Duration(minutes: 10),
      );

      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        final type = json['type'];
        final reqId = json['requestId'];
        if (type == 'GET_STATUS' && msg.namespace == castNamespaceReceiver) {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: client.senderId,
            namespace: castNamespaceReceiver,
            payload: {
              'type': 'RECEIVER_STATUS',
              'requestId': reqId,
              'status': {
                'applications': [
                  {'appId': defaultMediaReceiverAppId, 'sessionId': 'existing-s', 'transportId': 'existing-t'},
                ],
              },
            },
          );
        } else if (type == 'LOAD') {
          transport.receiveJson(
            sourceId: 'existing-t',
            destinationId: client.senderId,
            namespace: castNamespaceMedia,
            payload: {
              'type': 'MEDIA_STATUS',
              'requestId': reqId,
              'status': [
                {'mediaSessionId': 7, 'playerState': 'PLAYING', 'currentTime': 0},
              ],
            },
          );
        }
      };

      await client.connect();
      await client.ensureDefaultReceiver();
      expect(transport.sent.any((m) => m.decodeJsonPayload()?['type'] == 'LAUNCH'), isFalse);

      await client.load(
        contentUrl: 'https://ilovlya.space/api/recordings/downloads/d2/content',
        contentType: 'audio/mp4',
        title: 'Podcast',
        thumbnailUrl: 'https://ilovlya.space/api/recordings/r2/thumbnail',
      );
      final loadMsg = transport.sent.firstWhere((m) => m.decodeJsonPayload()?['type'] == 'LOAD');
      final images = ((loadMsg.decodeJsonPayload()!['media'] as Map)['metadata'] as Map)['images'] as List;
      expect((images.first as Map)['url'], 'https://ilovlya.space/api/recordings/r2/thumbnail');

      await client.disconnect(stopApp: false);
    });

    test('heartbeat sends PING, replies PONG to inbound PING, and disconnects on timeout', () async {
      final transport = FakeCastTransport();
      var now = DateTime(2026, 12, 27, 12, 0, 0);
      final client = CastClient(
        transport: transport,
        senderId: 'sender-hb',
        heartbeatInterval: const Duration(milliseconds: 25),
        heartbeatTimeout: const Duration(milliseconds: 80),
        clock: () => now,
      );
      final disconnected = Completer<CastDisconnectedEvent>();
      client.events.where((e) => e is CastDisconnectedEvent).cast<CastDisconnectedEvent>().listen((e) {
        if (!disconnected.isCompleted) disconnected.complete(e);
      });

      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        if (json['type'] == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: client.senderId,
            namespace: castNamespaceReceiver,
            payload: {'type': 'RECEIVER_STATUS', 'requestId': json['requestId'], 'status': {}},
          );
        }
      };

      await client.connect();

      // Inbound PING gets PONG reply.
      transport.receiveJson(
        sourceId: castReceiverDestinationId,
        destinationId: client.senderId,
        namespace: castNamespaceHeartbeat,
        payload: {'type': 'PING'},
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(transport.sent.any((m) => m.decodeJsonPayload()?['type'] == 'PING'), isTrue);
      expect(transport.sent.any((m) => m.decodeJsonPayload()?['type'] == 'PONG'), isTrue);

      // Advance clock past heartbeatTimeout without PONG -> disconnect with connectionLost.
      now = now.add(const Duration(seconds: 20));
      final ev = await disconnected.future.timeout(const Duration(seconds: 1));
      expect(ev.error, CastErrorKind.connectionLost);
      expect(client.isClosed, isTrue);
    });

    test('classifyCastMediaError classifies unsupported vs playback failures and formats concise diagnostic details', () {
      expect(
        classifyCastMediaError(messageType: 'LOAD_FAILED', detailedErrorCode: 104),
        (CastErrorKind.unsupportedMedia, 'LOAD_FAILED: 104 MEDIA_SRC_NOT_SUPPORTED'),
      );
      expect(
        classifyCastMediaError(messageType: 'LOAD_FAILED', detailedErrorCode: 906),
        (CastErrorKind.unsupportedMedia, 'LOAD_FAILED: 906 NOT_SUPPORTED'),
      );
      expect(
        classifyCastMediaError(messageType: 'INVALID_REQUEST', reason: 'NOT_SUPPORTED'),
        (CastErrorKind.unsupportedMedia, 'INVALID_REQUEST: NOT_SUPPORTED'),
      );
      expect(
        classifyCastMediaError(messageType: 'LOAD_FAILED', detailedErrorCode: 102),
        (CastErrorKind.playbackFailed, 'LOAD_FAILED: 102 MEDIA_DECODE'),
      );
      expect(
        classifyCastMediaError(messageType: 'LOAD_FAILED', detailedErrorCode: 103),
        (CastErrorKind.playbackFailed, 'LOAD_FAILED: 103 MEDIA_NETWORK'),
      );
      expect(
        classifyCastMediaError(messageType: 'LOAD_FAILED', detailedErrorCode: 101),
        (CastErrorKind.playbackFailed, 'LOAD_FAILED: 101 MEDIA_ABORTED'),
      );
      expect(
        classifyCastMediaError(messageType: 'LOAD_FAILED', detailedErrorCode: 900),
        (CastErrorKind.playbackFailed, 'LOAD_FAILED: 900 LOAD_FAILED'),
      );
      expect(
        classifyCastMediaError(messageType: 'LOAD_FAILED', detailedErrorCode: 305),
        (CastErrorKind.playbackFailed, 'LOAD_FAILED: code 305'),
      );
      expect(
        classifyCastMediaError(messageType: 'LOAD_FAILED', reason: 'INVALID_PARAMS'),
        (CastErrorKind.playbackFailed, 'LOAD_FAILED: INVALID_PARAMS'),
      );
      expect(
        classifyCastMediaError(messageType: 'LOAD_FAILED'),
        (CastErrorKind.playbackFailed, 'LOAD_FAILED'),
      );
    });

    test('classifies LOAD_FAILED error codes and MEDIA_STATUS idleReason ERROR with extendedStatus', () async {
      final transport = FakeCastTransport();
      final client = CastClient(
        transport: transport,
        senderId: 'sender-err',
        heartbeatInterval: const Duration(minutes: 5),
        heartbeatTimeout: const Duration(minutes: 10),
      );
      final errors = <CastMediaErrorEvent>[];
      client.events.where((e) => e is CastMediaErrorEvent).cast<CastMediaErrorEvent>().listen(errors.add);

      Map<String, dynamic> loadErrorPayload = {'type': 'LOAD_FAILED', 'detailedErrorCode': 104};

      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        final type = json['type'];
        final reqId = json['requestId'];
        if (type == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: client.senderId,
            namespace: castNamespaceReceiver,
            payload: {
              'type': 'RECEIVER_STATUS',
              'requestId': reqId,
              'status': {
                'applications': [
                  {'appId': defaultMediaReceiverAppId, 'sessionId': 's1', 'transportId': 't1'},
                ],
              },
            },
          );
        } else if (type == 'LOAD') {
          transport.receiveJson(
            sourceId: 't1',
            destinationId: client.senderId,
            namespace: castNamespaceMedia,
            payload: {...loadErrorPayload, 'requestId': reqId},
          );
        }
      };

      await client.connect();
      await client.ensureDefaultReceiver();

      // 104 -> unsupportedMedia with diagnostic label
      await expectLater(
        client.load(contentUrl: 'https://ilovlya.space/bad.mkv', contentType: 'video/x-matroska', title: 'Bad'),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      expect(errors.last.kind, CastErrorKind.unsupportedMedia);
      expect(errors.last.reason, 'LOAD_FAILED: 104 MEDIA_SRC_NOT_SUPPORTED');

      // 102 -> playbackFailed with MEDIA_DECODE
      loadErrorPayload = {'type': 'LOAD_FAILED', 'detailedErrorCode': 102};
      await expectLater(
        client.load(contentUrl: 'https://ilovlya.space/bad-decode.mp4', contentType: 'video/mp4', title: 'Decode'),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      expect(errors.last.kind, CastErrorKind.playbackFailed);
      expect(errors.last.reason, 'LOAD_FAILED: 102 MEDIA_DECODE');

      // 103 -> playbackFailed with MEDIA_NETWORK
      loadErrorPayload = {'type': 'LOAD_FAILED', 'detailedErrorCode': 103};
      await expectLater(
        client.load(contentUrl: 'https://ilovlya.space/net.mp4', contentType: 'video/mp4', title: 'Network'),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      expect(errors.last.kind, CastErrorKind.playbackFailed);
      expect(errors.last.reason, 'LOAD_FAILED: 103 MEDIA_NETWORK');

      // Generic LOAD_FAILED without detailedErrorCode -> playbackFailed
      loadErrorPayload = {'type': 'LOAD_FAILED'};
      await expectLater(
        client.load(contentUrl: 'https://ilovlya.space/generic.mp4', contentType: 'video/mp4', title: 'Generic'),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      expect(errors.last.kind, CastErrorKind.playbackFailed);
      expect(errors.last.reason, 'LOAD_FAILED');

      // MEDIA_STATUS idleReason ERROR with extendedStatus.detailedErrorCode
      transport.receiveJson(
        sourceId: 't1',
        destinationId: client.senderId,
        namespace: castNamespaceMedia,
        payload: {
          'type': 'MEDIA_STATUS',
          'requestId': 0,
          'status': [
            {
              'mediaSessionId': 1,
              'playerState': 'IDLE',
              'idleReason': 'ERROR',
              'currentTime': 5,
              'extendedStatus': {'detailedErrorCode': 102},
            },
          ],
        },
      );
      await Future<void>.delayed(Duration.zero);
      expect(errors.last.kind, CastErrorKind.playbackFailed);
      expect(errors.last.reason, 'ERROR: 102 MEDIA_DECODE');

      // MEDIA_STATUS idleReason ERROR without extendedStatus
      transport.receiveJson(
        sourceId: 't1',
        destinationId: client.senderId,
        namespace: castNamespaceMedia,
        payload: {
          'type': 'MEDIA_STATUS',
          'requestId': 0,
          'status': [
            {'mediaSessionId': 1, 'playerState': 'IDLE', 'idleReason': 'ERROR', 'currentTime': 5},
          ],
        },
      );
      await Future<void>.delayed(Duration.zero);
      expect(errors.last.kind, CastErrorKind.playbackFailed);
      expect(errors.last.reason, 'ERROR');

      await client.disconnect(stopApp: false);
    });

    test('detects external takeover via missing app, changed sessionId, inbound CLOSE, or INTERRUPTED', () async {
      Future<CastErrorKind?> runTakeoverScenario(void Function(FakeCastTransport t, CastClient c) trigger) async {
        final transport = FakeCastTransport();
        final client = CastClient(
          transport: transport,
          senderId: 'sender-to',
          heartbeatInterval: const Duration(minutes: 5),
          heartbeatTimeout: const Duration(minutes: 10),
        );
        final disc = Completer<CastDisconnectedEvent>();
        client.events.where((e) => e is CastDisconnectedEvent).cast<CastDisconnectedEvent>().listen((e) {
          if (!disc.isCompleted) disc.complete(e);
        });

        transport.onSend = (msg) {
          final json = msg.decodeJsonPayload()!;
          final reqId = json['requestId'];
          if (json['type'] == 'GET_STATUS') {
            transport.receiveJson(
              sourceId: castReceiverDestinationId,
              destinationId: client.senderId,
              namespace: castNamespaceReceiver,
              payload: {
                'type': 'RECEIVER_STATUS',
                'requestId': reqId,
                'status': {
                  'applications': [
                    {'appId': defaultMediaReceiverAppId, 'sessionId': 's1', 'transportId': 't1'},
                  ],
                },
              },
            );
          } else if (json['type'] == 'LOAD') {
            transport.receiveJson(
              sourceId: 't1',
              destinationId: client.senderId,
              namespace: castNamespaceMedia,
              payload: {
                'type': 'MEDIA_STATUS',
                'requestId': reqId,
                'status': [
                  {
                    'mediaSessionId': 5,
                    'playerState': 'PLAYING',
                    'currentTime': 10,
                    'media': {'contentId': 'https://ilovlya.space/a.mp4', 'duration': 100},
                  },
                ],
              },
            );
          }
        };

        await client.connect();
        await client.ensureDefaultReceiver();
        await client.load(contentUrl: 'https://ilovlya.space/a.mp4', contentType: 'video/mp4', title: 'A');
        trigger(transport, client);
        final ev = await disc.future.timeout(const Duration(seconds: 1));
        return ev.error;
      }

      // 1. CC1AD845 replaced by YouTube
      expect(
        await runTakeoverScenario((t, c) {
          t.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: c.senderId,
            namespace: castNamespaceReceiver,
            payload: {
              'type': 'RECEIVER_STATUS',
              'status': {
                'applications': [
                  {'appId': '233637DE', 'sessionId': 'yt-1', 'transportId': 'yt-t'},
                ],
              },
            },
          );
        }),
        CastErrorKind.takenOver,
      );

      // 2. CC1AD845 restarted with different sessionId
      expect(
        await runTakeoverScenario((t, c) {
          t.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: c.senderId,
            namespace: castNamespaceReceiver,
            payload: {
              'type': 'RECEIVER_STATUS',
              'status': {
                'applications': [
                  {'appId': defaultMediaReceiverAppId, 'sessionId': 's2-other', 'transportId': 't2'},
                ],
              },
            },
          );
        }),
        CastErrorKind.takenOver,
      );

      // 3. Inbound CLOSE from app transportId
      expect(
        await runTakeoverScenario((t, c) {
          t.receiveJson(
            sourceId: 't1',
            destinationId: c.senderId,
            namespace: castNamespaceConnection,
            payload: {'type': 'CLOSE'},
          );
        }),
        CastErrorKind.takenOver,
      );

      // 4. Same CC1AD845 interrupted by another sender loading a foreign contentId
      expect(
        await runTakeoverScenario((t, c) {
          t.receiveJson(
            sourceId: 't1',
            destinationId: c.senderId,
            namespace: castNamespaceMedia,
            payload: {
              'type': 'MEDIA_STATUS',
              'status': [
                {'mediaSessionId': 5, 'playerState': 'IDLE', 'idleReason': 'INTERRUPTED', 'currentTime': 12},
              ],
            },
          );
        }),
        CastErrorKind.takenOver,
      );
    });

    test('joinDefaultReceiverIfRunning rejoins running CC1AD845 without LAUNCH and handles percent-encoded contentId', () async {
      final transport = FakeCastTransport();
      final client = CastClient(
        transport: transport,
        senderId: 'sender-rejoin',
        heartbeatInterval: const Duration(minutes: 5),
        heartbeatTimeout: const Duration(minutes: 10),
      );
      final events = <CastClientEvent>[];
      final sub = client.events.listen(events.add);

      const originalUrl = 'https://ilovlya.space/files/movie%20%281-5%29.mp4';
      const receiverReportedUrl = 'https://ilovlya.space/files/movie (1-5).mp4';

      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        final type = json['type'];
        final reqId = json['requestId'];
        if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: client.senderId,
            namespace: castNamespaceReceiver,
            payload: {
              'type': 'RECEIVER_STATUS',
              'requestId': reqId,
              'status': {
                'applications': [
                  {'appId': defaultMediaReceiverAppId, 'sessionId': 's-live', 'transportId': 't-live'},
                ],
              },
            },
          );
        } else if (msg.namespace == castNamespaceMedia && type == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: 't-live',
            destinationId: client.senderId,
            namespace: castNamespaceMedia,
            payload: {
              'type': 'MEDIA_STATUS',
              'requestId': reqId,
              'status': [
                {
                  'mediaSessionId': 77,
                  'playerState': 'PLAYING',
                  'currentTime': 345.0,
                  'media': {'contentId': receiverReportedUrl, 'duration': 3600.0},
                },
              ],
            },
          );
        }
      };

      await client.connect();
      expect(client.hasRunningDefaultReceiver, isTrue);

      final joined = await client.joinDefaultReceiverIfRunning(expectedContentUrl: originalUrl);
      await Future<void>.delayed(Duration.zero);

      expect(joined, isTrue);
      expect(client.isClosed, isFalse);
      expect(client.mediaSessionId, 77);
      expect(transport.sent.any((m) => m.decodeJsonPayload()?['type'] == 'LAUNCH'), isFalse);
      expect(
        transport.sent.any((m) => m.destinationId == 't-live' && m.decodeJsonPayload()?['type'] == 'CONNECT'),
        isTrue,
      );
      final mediaEvent = events.whereType<CastMediaStatusEvent>().single;
      expect(mediaEvent.playerState, 'PLAYING');
      expect(mediaEvent.currentTime, 345.0);
      expect(events.whereType<CastDisconnectedEvent>(), isEmpty);

      await client.disconnect(stopApp: false);
      await sub.cancel();
    });

    test('joinDefaultReceiverIfRunning returns false when CC1AD845 is not running', () async {
      final transport = FakeCastTransport();
      final client = CastClient(
        transport: transport,
        senderId: 'sender-no-app',
        heartbeatInterval: const Duration(minutes: 5),
        heartbeatTimeout: const Duration(minutes: 10),
      );

      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        if (msg.namespace == castNamespaceReceiver && json['type'] == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: client.senderId,
            namespace: castNamespaceReceiver,
            payload: {
              'type': 'RECEIVER_STATUS',
              'requestId': json['requestId'],
              'status': {
                'applications': [
                  {'appId': 'E8C28D3C', 'displayName': 'Backdrop', 'isIdleScreen': true},
                ],
              },
            },
          );
        }
      };

      await client.connect();
      expect(client.hasRunningDefaultReceiver, isFalse);
      expect(await client.joinDefaultReceiverIfRunning(expectedContentUrl: 'https://ilovlya.space/a.mp4'), isFalse);
      expect(transport.sent.any((m) => m.decodeJsonPayload()?['type'] == 'LAUNCH'), isFalse);

      await client.disconnect(stopApp: false);
    });

    test('pauseHeartbeat suppresses watchdog across sleep and resumeHeartbeat restores liveness monitoring', () async {
      final transport = FakeCastTransport();
      var now = DateTime(2026, 12, 28, 12, 0, 0);
      final client = CastClient(
        transport: transport,
        senderId: 'sender-sleep-hb',
        heartbeatInterval: const Duration(milliseconds: 25),
        heartbeatTimeout: const Duration(milliseconds: 70),
        clock: () => now,
      );
      final disconnected = Completer<CastDisconnectedEvent>();
      client.events.where((e) => e is CastDisconnectedEvent).cast<CastDisconnectedEvent>().listen((e) {
        if (!disconnected.isCompleted) disconnected.complete(e);
      });

      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        if (json['type'] == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: client.senderId,
            namespace: castNamespaceReceiver,
            payload: {'type': 'RECEIVER_STATUS', 'requestId': json['requestId'], 'status': {}},
          );
        }
      };

      await client.connect();
      client.pauseHeartbeat();

      // Advance clock far past heartbeatTimeout while paused — must NOT disconnect.
      now = now.add(const Duration(minutes: 10));
      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(client.isClosed, isFalse);
      expect(disconnected.isCompleted, isFalse);

      // Resuming resets _lastInboundAt to current clock and re-enables watchdog.
      client.resumeHeartbeat();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(client.isClosed, isFalse);

      // Now advancing past timeout triggers disconnect as expected.
      now = now.add(const Duration(seconds: 30));
      final ev = await disconnected.future.timeout(const Duration(seconds: 1));
      expect(ev.error, CastErrorKind.connectionLost);
      expect(client.isClosed, isTrue);
    });
  });
}
