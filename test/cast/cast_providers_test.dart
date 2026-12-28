import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ilovlya/src/api/api_riverpod.dart';
import 'package:ilovlya/src/api/recording_riverpod.dart';
import 'package:ilovlya/src/cast/cast_client.dart';
import 'package:ilovlya/src/cast/cast_discovery.dart';
import 'package:ilovlya/src/cast/cast_models.dart';
import 'package:ilovlya/src/cast/cast_providers.dart';
import 'package:ilovlya/src/cast/cast_transport.dart';
import 'package:ilovlya/src/model/download.dart';
import 'package:ilovlya/src/model/recording_info.dart';
import 'package:ilovlya/src/model/settings.dart';
import 'package:ilovlya/src/settings/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/provider_container.dart';
import 'cast_client_test.dart';

class _TestSettings extends SettingsNotifier {
  _TestSettings(this._settings);
  final Settings _settings;
  @override
  Future<Settings> build() async => _settings;
}

class _StubRecording extends RecordingNotifier {
  _StubRecording(this._recording);
  final RecordingInfo _recording;
  @override
  Future<RecordingInfo> build(String recordingId) async => _recording;
  @override
  Future<void> putPosition(Duration? position, bool finished) async {}
}

class _CountingDiscoverySource implements CastDiscoverySource {
  int startCount = 0;
  final StreamController<CastDiscoverySnapshot> controller = StreamController<CastDiscoverySnapshot>.broadcast();

  @override
  Stream<CastDiscoverySnapshot> discover() {
    startCount++;
    return controller.stream;
  }
}

void main() {
  final device = const ChromecastDevice(
    id: 'cc-1',
    name: 'Гостиная',
    model: 'Chromecast',
    host: '192.168.50.127',
    port: 8009,
    isDiscovered: true,
  );
  final recording = RecordingInfo(
    id: 'rec-1',
    title: 'Sample Video',
    uploader: 'Channel',
    extractor: 'youtube',
    webpageUrl: 'https://example.test/v/1',
    thumbnailUrl: 'https://ilovlya.space/api/recordings/rec-1/thumbnail',
    duration: 600,
    position: 90,
  );
  final download = Download(
    id: 'dl-1',
    recordingId: 'rec-1',
    url: 'https://ilovlya.space/api/recordings/downloads/dl-1/content',
    ext: 'mp4',
    hasVideo: true,
    hasAudio: true,
    status: 'ready',
  );

  FakeCastTransport makeResponsiveTransport() {
    final transport = FakeCastTransport();
    transport.onSend = (msg) {
      final json = msg.decodeJsonPayload()!;
      final type = json['type'];
      final reqId = json['requestId'];
      if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
        transport.receiveJson(
          sourceId: castReceiverDestinationId,
          destinationId: msg.sourceId,
          namespace: castNamespaceReceiver,
          payload: {
            'type': 'RECEIVER_STATUS',
            'requestId': reqId,
            'status': {
              'applications': [
                {'appId': defaultMediaReceiverAppId, 'sessionId': 's1', 'transportId': 't1'},
              ],
              'volume': {'controlType': 'attenuation', 'level': 0.8, 'muted': false, 'stepInterval': 0.05},
            },
          },
        );
      } else if (msg.namespace == castNamespaceMedia && type == 'LOAD') {
        // First emit BUFFERING at 0s — must NOT overwrite saved 90s position!
        transport.receiveJson(
          sourceId: 't1',
          destinationId: msg.sourceId,
          namespace: castNamespaceMedia,
          payload: {
            'type': 'MEDIA_STATUS',
            'requestId': reqId,
            'status': [
              {
                'mediaSessionId': 11,
                'playerState': 'BUFFERING',
                'currentTime': 0.0,
                'media': {'contentId': download.url, 'duration': 600.0},
              },
            ],
          },
        );
      }
    };
    return transport;
  }

  group('ChromecastSession & discovery providers (AC-3, AC-6, AC-7)', () {
    test('does not clobber saved position during BUFFERING, writes on PLAYING/PAUSED/FINISHED respecting autoViewed, and stopCasting clears recordingId while staying connected', () async {
      final transport = makeResponsiveTransport();
      final writes = <(String, Duration, bool)>[];
      var now = DateTime(2026, 12, 27, 20, 0, 0);

      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings(autoViewed: false))),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castClockProvider.overrideWithValue(() => now),
          castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async => transport),
          putPositionProvider.overrideWith((ref, args) async {
            final (id, pos, finished) = args;
            writes.add((id, pos, finished));
          }),
        ],
      );
      addTearDown(container.dispose);

      // Keep settings resolved before FINISHED event.
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: const Duration(seconds: 90),
      );
      await Future<void>.delayed(Duration.zero);

      // BUFFERING at 0s must NOT have written position 0 to server!
      expect(writes, isEmpty);
      expect(container.read(chromecastSessionProvider).phase, CastPlaybackPhase.buffering);

      // Receiver enters PLAYING at 95s -> writes 95s (finished: false).
      transport.receiveJson(
        sourceId: 't1',
        destinationId: 'sender',
        namespace: castNamespaceMedia,
        payload: {
          'type': 'MEDIA_STATUS',
          'status': [
            {'mediaSessionId': 11, 'playerState': 'PLAYING', 'currentTime': 95.0},
          ],
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(writes, [('rec-1', const Duration(seconds: 95), false)]);

      // Receiver reaches FINISHED while autoViewed == false -> finished must be false!
      transport.receiveJson(
        sourceId: 't1',
        destinationId: 'sender',
        namespace: castNamespaceMedia,
        payload: {
          'type': 'MEDIA_STATUS',
          'status': [
            {'mediaSessionId': 11, 'playerState': 'IDLE', 'idleReason': 'FINISHED', 'currentTime': 600.0},
          ],
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(writes.last, ('rec-1', const Duration(seconds: 600), false));
      // On FINISHED, recordingId stays bound with phase == idle so user can replay.
      expect(container.read(chromecastSessionProvider).controlsRecording('rec-1'), isTrue);
      expect(container.read(chromecastSessionProvider).phase, CastPlaybackPhase.idle);

      // stopCasting clears recordingId while keeping device connected & idle (AC-6).
      await notifier.stopCasting();
      final afterStop = container.read(chromecastSessionProvider);
      expect(afterStop.isConnected, isTrue);
      expect(afterStop.recordingId, isNull);
      expect(afterStop.controlsRecording('rec-1'), isFalse);
      expect(afterStop.phase, CastPlaybackPhase.idle);

      await notifier.disconnect();
      expect(container.read(chromecastSessionProvider).isConnected, isFalse);
    });

    test('FINISHED writes finished: true when settings.autoViewed is true (AC-7)', () async {
      final transport = makeResponsiveTransport();
      final writes = <(String, Duration, bool)>[];

      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings(autoViewed: true))),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async => transport),
          putPositionProvider.overrideWith((ref, args) async {
            final (id, pos, finished) = args;
            writes.add((id, pos, finished));
          }),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: const Duration(seconds: 590),
      );
      transport.receiveJson(
        sourceId: 't1',
        destinationId: 'sender',
        namespace: castNamespaceMedia,
        payload: {
          'type': 'MEDIA_STATUS',
          'status': [
            {'mediaSessionId': 11, 'playerState': 'PLAYING', 'currentTime': 595.0},
          ],
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      transport.receiveJson(
        sourceId: 't1',
        destinationId: 'sender',
        namespace: castNamespaceMedia,
        payload: {
          'type': 'MEDIA_STATUS',
          'status': [
            {'mediaSessionId': 11, 'playerState': 'IDLE', 'idleReason': 'FINISHED', 'currentTime': 600.0},
          ],
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(writes.last, ('rec-1', const Duration(seconds: 600), true));

      await notifier.disconnect();
    });

    test('adding/removing manual devices deduplicates with mDNS without restarting discovery (AC-3)', () async {
      SharedPreferences.setMockInitialValues({});
      final discoverySource = _CountingDiscoverySource();

      final container = createTestProviderContainer(
        overrides: [
          castDiscoverySourceProvider.overrideWithValue(discoverySource),
        ],
      );
      addTearDown(() async {
        await discoverySource.controller.close();
        container.dispose();
      });

      final sub = container.listen(chromecastDevicesProvider, (_, _) {});
      addTearDown(sub.close);

      discoverySource.controller.add(
        CastDiscoverySnapshot(
          devices: [device],
          isScanning: true,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(discoverySource.startCount, 1);

      // Add manual device matching same host:port -> merges onto discovered entry, no duplicate, no discovery restart.
      await container.read(manualChromecastDevicesProvider.notifier).addEndpoint(
            host: '192.168.50.127',
            port: 8009,
            name: 'Manual duplicate',
          );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final merged = container.read(chromecastDevicesProvider);
      expect(merged.devices.length, 1);
      expect(merged.devices.single.name, 'Гостиная');
      expect(merged.devices.single.isDiscovered, isTrue);
      expect(merged.devices.single.isManual, isTrue);
      expect(discoverySource.startCount, 1);

      // Remove manual entry -> still 1 startCount.
      await container.read(manualChromecastDevicesProvider.notifier).removeEndpoint('192.168.50.127', 8009);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(chromecastDevicesProvider).devices.single.isManual, isFalse);
      expect(discoverySource.startCount, 1);
    });

    test('ChromecastSessionState propagates errorDetails in copyWith, clearError, ==, and hashCode', () {
      const s1 = ChromecastSessionState(
        phase: CastPlaybackPhase.error,
        error: CastErrorKind.playbackFailed,
        errorDetails: 'LOAD_FAILED: 102 MEDIA_DECODE',
        isConnected: true,
      );
      const s2 = ChromecastSessionState(
        phase: CastPlaybackPhase.error,
        error: CastErrorKind.playbackFailed,
        errorDetails: 'LOAD_FAILED: 102 MEDIA_DECODE',
        isConnected: true,
      );
      final s3 = s1.copyWith(errorDetails: 'LOAD_FAILED: 103 MEDIA_NETWORK');
      final cleared = s1.copyWith(clearError: true);

      expect(s1, s2);
      expect(s1.hashCode, s2.hashCode);
      expect(s1, isNot(s3));
      expect(cleared.error, isNull);
      expect(cleared.errorDetails, isNull);
    });

    test('stores classified error and errorDetails on LOAD_FAILED (102 vs 104) and clears on subsequent PLAYING', () async {
      final transport = FakeCastTransport();
      var codeToSend = 102;
      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        final type = json['type'];
        final reqId = json['requestId'];
        if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: msg.sourceId,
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
        } else if (msg.namespace == castNamespaceMedia && type == 'LOAD') {
          transport.receiveJson(
            sourceId: 't1',
            destinationId: msg.sourceId,
            namespace: castNamespaceMedia,
            payload: {'type': 'LOAD_FAILED', 'requestId': reqId, 'detailedErrorCode': codeToSend},
          );
        }
      };

      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings())),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async => transport),
          putPositionProvider.overrideWith((ref, args) async {}),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: Duration.zero,
      );
      await Future<void>.delayed(Duration.zero);

      final state102 = container.read(chromecastSessionProvider);
      expect(state102.phase, CastPlaybackPhase.error);
      expect(state102.error, CastErrorKind.playbackFailed);
      expect(state102.errorDetails, 'LOAD_FAILED: 102 MEDIA_DECODE');

      codeToSend = 104;
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: Duration.zero,
      );
      await Future<void>.delayed(Duration.zero);

      final state104 = container.read(chromecastSessionProvider);
      expect(state104.phase, CastPlaybackPhase.error);
      expect(state104.error, CastErrorKind.unsupportedMedia);
      expect(state104.errorDetails, 'LOAD_FAILED: 104 MEDIA_SRC_NOT_SUPPORTED');

      await notifier.disconnect();
    });

    test('castRecording catch fallback sets playbackFailed (not unsupportedMedia) and trims Bad state prefix', () async {
      final transport = FakeCastTransport();
      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        final type = json['type'];
        final reqId = json['requestId'];
        if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: msg.sourceId,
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
        } else if (msg.namespace == castNamespaceMedia && type == 'LOAD') {
          throw StateError('Simulated transport write failure');
        }
      };

      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings())),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async => transport),
          putPositionProvider.overrideWith((ref, args) async {}),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: Duration.zero,
      );

      final st = container.read(chromecastSessionProvider);
      expect(st.phase, CastPlaybackPhase.error);
      expect(st.error, CastErrorKind.playbackFailed);
      expect(st.errorDetails, 'Simulated transport write failure');

      await notifier.disconnect();
    });

    test('polls GET_STATUS during BUFFERING until PLAYING arrives and allows togglePlayPause while buffering', () async {
      final transport = FakeCastTransport();
      var mediaGetStatusCount = 0;
      var receiverIsPlaying = false;

      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        final type = json['type'];
        final reqId = json['requestId'];
        if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: msg.sourceId,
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
        } else if (msg.namespace == castNamespaceMedia && type == 'LOAD') {
          transport.receiveJson(
            sourceId: 't1',
            destinationId: msg.sourceId,
            namespace: castNamespaceMedia,
            payload: {
              'type': 'MEDIA_STATUS',
              'requestId': reqId,
              'status': [
                {
                  'mediaSessionId': 11,
                  'playerState': 'BUFFERING',
                  'currentTime': 90.0,
                  'media': {'contentId': download.url, 'duration': 600.0},
                },
              ],
            },
          );
        } else if (msg.namespace == castNamespaceMedia && type == 'GET_STATUS') {
          mediaGetStatusCount++;
          if (receiverIsPlaying) {
            transport.receiveJson(
              sourceId: 't1',
              destinationId: msg.sourceId,
              namespace: castNamespaceMedia,
              payload: {
                'type': 'MEDIA_STATUS',
                'requestId': reqId,
                'status': [
                  {'mediaSessionId': 11, 'playerState': 'PLAYING', 'currentTime': 93.0},
                ],
              },
            );
          } else {
            transport.receiveJson(
              sourceId: 't1',
              destinationId: msg.sourceId,
              namespace: castNamespaceMedia,
              payload: {
                'type': 'MEDIA_STATUS',
                'requestId': reqId,
                'status': [
                  {'mediaSessionId': 11, 'playerState': 'BUFFERING', 'currentTime': 90.0},
                ],
              },
            );
          }
        }
      };

      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings())),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castPollIntervalProvider.overrideWithValue(const Duration(milliseconds: 25)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async => transport),
          putPositionProvider.overrideWith((ref, args) async {}),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: const Duration(seconds: 90),
      );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(chromecastSessionProvider).phase, CastPlaybackPhase.buffering);

      // Tapping play/pause while stuck in buffering sends PAUSE + GET_STATUS.
      await notifier.togglePlayPause();
      expect(transport.sent.any((m) => m.decodeJsonPayload()?['type'] == 'PAUSE'), isTrue);

      // Once receiver starts playing without pushing an unsolicited event, polling picks it up.
      receiverIsPlaying = true;
      await Future<void>.delayed(const Duration(milliseconds: 70));

      final afterPoll = container.read(chromecastSessionProvider);
      expect(mediaGetStatusCount, greaterThanOrEqualTo(2));
      expect(afterPoll.phase, CastPlaybackPhase.playing);
      expect(afterPoll.isPlaying, isTrue);
      expect(afterPoll.position, const Duration(seconds: 93));

      await notifier.disconnect();
    });

    test('sleep/wake reconnects and rejoins running CC1AD845 without LAUNCH or connectionLost notice', () async {
      final transports = <FakeCastTransport>[];

      FakeCastTransport createTransport({required double mediaTime}) {
        final t = FakeCastTransport();
        t.onSend = (msg) {
          final json = msg.decodeJsonPayload()!;
          final type = json['type'];
          final reqId = json['requestId'];
          if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
            t.receiveJson(
              sourceId: castReceiverDestinationId,
              destinationId: msg.sourceId,
              namespace: castNamespaceReceiver,
              payload: {
                'type': 'RECEIVER_STATUS',
                'requestId': reqId,
                'status': {
                  'applications': [
                    {'appId': defaultMediaReceiverAppId, 'sessionId': 's1', 'transportId': 't1'},
                  ],
                  'volume': {'controlType': 'attenuation', 'level': 0.7, 'muted': false, 'stepInterval': 0.05},
                },
              },
            );
          } else if (msg.namespace == castNamespaceMedia && type == 'LOAD') {
            t.receiveJson(
              sourceId: 't1',
              destinationId: msg.sourceId,
              namespace: castNamespaceMedia,
              payload: {
                'type': 'MEDIA_STATUS',
                'requestId': reqId,
                'status': [
                  {
                    'mediaSessionId': 11,
                    'playerState': 'PLAYING',
                    'currentTime': mediaTime,
                    'media': {'contentId': download.url, 'duration': 600.0},
                  },
                ],
              },
            );
          } else if (msg.namespace == castNamespaceMedia && type == 'GET_STATUS') {
            t.receiveJson(
              sourceId: 't1',
              destinationId: msg.sourceId,
              namespace: castNamespaceMedia,
              payload: {
                'type': 'MEDIA_STATUS',
                'requestId': reqId,
                'status': [
                  {
                    'mediaSessionId': 11,
                    'playerState': 'PLAYING',
                    'currentTime': mediaTime,
                    'media': {'contentId': download.url, 'duration': 600.0},
                  },
                ],
              },
            );
          }
        };
        transports.add(t);
        return t;
      }

      var connectCount = 0;
      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings())),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async {
            connectCount++;
            return createTransport(mediaTime: connectCount == 1 ? 100.0 : 310.0);
          }),
          putPositionProvider.overrideWith((ref, args) async {}),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: const Duration(seconds: 100),
      );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(chromecastSessionProvider).isPlaying, isTrue);

      // Phone locks / goes to sleep; OS closes the TLS socket while TV keeps playing.
      await notifier.handleAppLifecycleState(AppLifecycleState.paused);
      await transports.first.close();
      await Future<void>.delayed(Duration.zero);

      final whileAsleep = container.read(chromecastSessionProvider);
      expect(whileAsleep.isConnected, isTrue);
      expect(whileAsleep.controlsRecording('rec-1'), isTrue);
      expect(whileAsleep.terminalNotice, isNull);

      // Phone wakes up -> reconnects, joins running CC1AD845 without LAUNCH, syncs live position 310s.
      await notifier.handleAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);

      final afterWake = container.read(chromecastSessionProvider);
      expect(connectCount, 2);
      expect(afterWake.isConnected, isTrue);
      expect(afterWake.isPlaying, isTrue);
      expect(afterWake.position, const Duration(seconds: 310));
      expect(afterWake.terminalNotice, isNull);
      expect(transports[1].sent.any((m) => m.decodeJsonPayload()?['type'] == 'LAUNCH'), isFalse);

      await notifier.disconnect();
    });

    test('resume probes live socket and reconnects transparently if probe fails', () async {
      var connectCount = 0;
      var failFirstProbe = false;
      final transports = <FakeCastTransport>[];

      FakeCastTransport createTransport({required bool isFirst}) {
        final t = FakeCastTransport();
        t.onSend = (msg) {
          final json = msg.decodeJsonPayload()!;
          final type = json['type'];
          final reqId = json['requestId'];
          if (isFirst && failFirstProbe && msg.namespace == castNamespaceMedia && type == 'GET_STATUS') {
            throw StateError('Broken pipe after sleep');
          }
          if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
            t.receiveJson(
              sourceId: castReceiverDestinationId,
              destinationId: msg.sourceId,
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
          } else if (msg.namespace == castNamespaceMedia && (type == 'LOAD' || type == 'GET_STATUS')) {
            t.receiveJson(
              sourceId: 't1',
              destinationId: msg.sourceId,
              namespace: castNamespaceMedia,
              payload: {
                'type': 'MEDIA_STATUS',
                'requestId': reqId,
                'status': [
                  {
                    'mediaSessionId': 11,
                    'playerState': 'PLAYING',
                    'currentTime': isFirst ? 50.0 : 180.0,
                    'media': {'contentId': download.url, 'duration': 600.0},
                  },
                ],
              },
            );
          }
        };
        transports.add(t);
        return t;
      }

      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings())),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async {
            connectCount++;
            return createTransport(isFirst: connectCount == 1);
          }),
          putPositionProvider.overrideWith((ref, args) async {}),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: const Duration(seconds: 50),
      );
      await Future<void>.delayed(Duration.zero);

      await notifier.handleAppLifecycleState(AppLifecycleState.paused);
      // Socket did not emit EOF yet, but the next write fails on resume.
      failFirstProbe = true;
      await notifier.handleAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);

      final st = container.read(chromecastSessionProvider);
      expect(connectCount, 2);
      expect(st.isConnected, isTrue);
      expect(st.isPlaying, isTrue);
      expect(st.position, const Duration(seconds: 180));
      expect(st.terminalNotice, isNull);
      expect(transports[1].sent.any((m) => m.decodeJsonPayload()?['type'] == 'LAUNCH'), isFalse);

      await notifier.disconnect();
    });

    test('resume disconnects with takenOver when CC1AD845 is no longer running on TV', () async {
      var connectCount = 0;
      final transports = <FakeCastTransport>[];

      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings())),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async {
            connectCount++;
            final t = FakeCastTransport();
            final isFirst = connectCount == 1;
            t.onSend = (msg) {
              final json = msg.decodeJsonPayload()!;
              final type = json['type'];
              final reqId = json['requestId'];
              if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
                t.receiveJson(
                  sourceId: castReceiverDestinationId,
                  destinationId: msg.sourceId,
                  namespace: castNamespaceReceiver,
                  payload: {
                    'type': 'RECEIVER_STATUS',
                    'requestId': reqId,
                    'status': {
                      'applications': isFirst
                          ? [
                              {'appId': defaultMediaReceiverAppId, 'sessionId': 's1', 'transportId': 't1'},
                            ]
                          : [
                              {'appId': '233637DE', 'displayName': 'YouTube', 'sessionId': 'yt-1', 'transportId': 'yt-t'},
                            ],
                    },
                  },
                );
              } else if (msg.namespace == castNamespaceMedia && type == 'LOAD') {
                t.receiveJson(
                  sourceId: 't1',
                  destinationId: msg.sourceId,
                  namespace: castNamespaceMedia,
                  payload: {
                    'type': 'MEDIA_STATUS',
                    'requestId': reqId,
                    'status': [
                      {
                        'mediaSessionId': 11,
                        'playerState': 'PLAYING',
                        'currentTime': 60.0,
                        'media': {'contentId': download.url, 'duration': 600.0},
                      },
                    ],
                  },
                );
              }
            };
            transports.add(t);
            return t;
          }),
          putPositionProvider.overrideWith((ref, args) async {}),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: const Duration(seconds: 60),
      );
      await Future<void>.delayed(Duration.zero);

      await notifier.handleAppLifecycleState(AppLifecycleState.paused);
      await transports.first.close();
      await Future<void>.delayed(Duration.zero);

      await notifier.handleAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);

      final st = container.read(chromecastSessionProvider);
      expect(st.isConnected, isFalse);
      expect(st.terminalNotice, CastErrorKind.takenOver);
      expect(transports[1].sent.any((m) => m.decodeJsonPayload()?['type'] == 'LAUNCH'), isFalse);
    });

    test('resume disconnects with connectionLost when TV is unreachable on reconnect', () async {
      var connectCount = 0;
      late FakeCastTransport firstTransport;

      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings())),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async {
            connectCount++;
            if (connectCount > 1) {
              throw StateError('Host unreachable');
            }
            firstTransport = makeResponsiveTransport();
            return firstTransport;
          }),
          putPositionProvider.overrideWith((ref, args) async {}),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: Duration.zero,
      );
      await Future<void>.delayed(Duration.zero);

      await notifier.handleAppLifecycleState(AppLifecycleState.paused);
      await firstTransport.close();
      await Future<void>.delayed(Duration.zero);

      await notifier.handleAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);

      final st = container.read(chromecastSessionProvider);
      expect(st.isConnected, isFalse);
      expect(st.terminalNotice, CastErrorKind.connectionLost);
    });

    test('foreground transient drop auto-reconnects once and falls back to connectionLost on immediate repeat drop', () async {
      var now = DateTime(2026, 12, 28, 15, 0, 0);
      var connectCount = 0;
      final transports = <FakeCastTransport>[];

      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings())),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castClockProvider.overrideWithValue(() => now),
          castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async {
            connectCount++;
            final t = FakeCastTransport();
            t.onSend = (msg) {
              final json = msg.decodeJsonPayload()!;
              final type = json['type'];
              final reqId = json['requestId'];
              if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
                t.receiveJson(
                  sourceId: castReceiverDestinationId,
                  destinationId: msg.sourceId,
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
              } else if (msg.namespace == castNamespaceMedia && (type == 'LOAD' || type == 'GET_STATUS')) {
                t.receiveJson(
                  sourceId: 't1',
                  destinationId: msg.sourceId,
                  namespace: castNamespaceMedia,
                  payload: {
                    'type': 'MEDIA_STATUS',
                    'requestId': reqId,
                    'status': [
                      {
                        'mediaSessionId': 11,
                        'playerState': 'PLAYING',
                        'currentTime': 120.0,
                        'media': {'contentId': download.url, 'duration': 600.0},
                      },
                    ],
                  },
                );
              }
            };
            transports.add(t);
            return t;
          }),
          putPositionProvider.overrideWith((ref, args) async {}),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: const Duration(seconds: 120),
      );
      await Future<void>.delayed(Duration.zero);

      // First foreground drop recovers transparently.
      await transports[0].close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(connectCount, 2);
      expect(container.read(chromecastSessionProvider).isConnected, isTrue);
      expect(container.read(chromecastSessionProvider).isPlaying, isTrue);
      expect(container.read(chromecastSessionProvider).terminalNotice, isNull);

      // Immediate second drop within cooldown reports connectionLost instead of looping.
      now = now.add(const Duration(seconds: 1));
      await transports[1].close();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(connectCount, 2);
      expect(container.read(chromecastSessionProvider).isConnected, isFalse);
      expect(container.read(chromecastSessionProvider).terminalNotice, CastErrorKind.connectionLost);
    });

    test('allows seek during BUFFERING and recovers a stalled SEEK via LOAD(currentTime) without LAUNCH', () async {
      final transport = FakeCastTransport();
      final loadMessages = <Map<String, dynamic>>[];
      final seekTargets = <double>[];

      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        final type = json['type'];
        final reqId = json['requestId'];
        if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: msg.sourceId,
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
        } else if (msg.namespace == castNamespaceMedia && type == 'LOAD') {
          loadMessages.add(json);
          final startTime = (json['currentTime'] as num).toDouble();
          transport.receiveJson(
            sourceId: 't1',
            destinationId: msg.sourceId,
            namespace: castNamespaceMedia,
            payload: {
              'type': 'MEDIA_STATUS',
              'requestId': reqId,
              'status': [
                {
                  'mediaSessionId': loadMessages.length == 1 ? 11 : 12,
                  'playerState': 'PLAYING',
                  'currentTime': startTime,
                  'media': {'contentId': download.url, 'duration': 600.0},
                },
              ],
            },
          );
        } else if (msg.namespace == castNamespaceMedia && type == 'SEEK') {
          final target = (json['currentTime'] as num).toDouble();
          seekTargets.add(target);
          // Simulate CrKey/1.56 fMP4 backward-seek deadlock: receiver stays stuck in BUFFERING.
          transport.receiveJson(
            sourceId: 't1',
            destinationId: msg.sourceId,
            namespace: castNamespaceMedia,
            payload: {
              'type': 'MEDIA_STATUS',
              'requestId': reqId,
              'status': [
                {'mediaSessionId': 11, 'playerState': 'BUFFERING', 'currentTime': target},
              ],
            },
          );
        }
      };

      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings())),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
          castSeekStallTimeoutProvider.overrideWithValue(const Duration(milliseconds: 50)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async => transport),
          putPositionProvider.overrideWith((ref, args) async {}),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: const Duration(seconds: 200),
      );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(chromecastSessionProvider).isPlaying, isTrue);

      // First backward seek puts receiver into BUFFERING.
      await notifier.seek(const Duration(seconds: 140));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(chromecastSessionProvider).phase, CastPlaybackPhase.buffering);

      // Second consecutive seek while already in BUFFERING must NOT be ignored!
      await notifier.seek(const Duration(seconds: 113));
      await Future<void>.delayed(Duration.zero);
      expect(seekTargets, [140.0, 113.0]);

      // Wait for seek-stall watchdog -> transparently reloads via LOAD(currentTime: 113, autoplay: true).
      await Future<void>.delayed(const Duration(milliseconds: 90));

      final recovered = container.read(chromecastSessionProvider);
      expect(loadMessages.length, 2);
      expect(loadMessages[1]['currentTime'], 113.0);
      expect(loadMessages[1]['autoplay'], isTrue);
      expect(transport.sent.any((m) => m.decodeJsonPayload()?['type'] == 'LAUNCH'), isFalse);
      expect(recovered.phase, CastPlaybackPhase.playing);
      expect(recovered.isPlaying, isTrue);
      expect(recovered.position, const Duration(seconds: 113));

      await notifier.disconnect();
    });

    test('normal SEEK that reaches PLAYING cancels seek-stall watchdog without extra LOAD', () async {
      final transport = FakeCastTransport();
      var loadCount = 0;

      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        final type = json['type'];
        final reqId = json['requestId'];
        if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: msg.sourceId,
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
        } else if (msg.namespace == castNamespaceMedia && type == 'LOAD') {
          loadCount++;
          transport.receiveJson(
            sourceId: 't1',
            destinationId: msg.sourceId,
            namespace: castNamespaceMedia,
            payload: {
              'type': 'MEDIA_STATUS',
              'requestId': reqId,
              'status': [
                {
                  'mediaSessionId': 11,
                  'playerState': 'PLAYING',
                  'currentTime': 200.0,
                  'media': {'contentId': download.url, 'duration': 600.0},
                },
              ],
            },
          );
        } else if (msg.namespace == castNamespaceMedia && type == 'SEEK') {
          final target = (json['currentTime'] as num).toDouble();
          transport.receiveJson(
            sourceId: 't1',
            destinationId: msg.sourceId,
            namespace: castNamespaceMedia,
            payload: {
              'type': 'MEDIA_STATUS',
              'requestId': reqId,
              'status': [
                {'mediaSessionId': 11, 'playerState': 'BUFFERING', 'currentTime': target},
              ],
            },
          );
          // Receiver recovers normally into PLAYING before timeout.
          Future<void>.delayed(const Duration(milliseconds: 15), () {
            transport.receiveJson(
              sourceId: 't1',
              destinationId: msg.sourceId,
              namespace: castNamespaceMedia,
              payload: {
                'type': 'MEDIA_STATUS',
                'requestId': 0,
                'status': [
                  {'mediaSessionId': 11, 'playerState': 'PLAYING', 'currentTime': target},
                ],
              },
            );
          });
        }
      };

      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings())),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
          castSeekStallTimeoutProvider.overrideWithValue(const Duration(milliseconds: 60)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async => transport),
          putPositionProvider.overrideWith((ref, args) async {}),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: const Duration(seconds: 200),
      );
      await Future<void>.delayed(Duration.zero);

      await notifier.seek(const Duration(seconds: 120));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(loadCount, 1);
      expect(container.read(chromecastSessionProvider).isPlaying, isTrue);
      expect(container.read(chromecastSessionProvider).position, const Duration(seconds: 120));

      await notifier.disconnect();
    });

    test('stalled SEEK initiated while PAUSED reloads with autoplay: false', () async {
      final transport = FakeCastTransport();
      final loadMessages = <Map<String, dynamic>>[];

      transport.onSend = (msg) {
        final json = msg.decodeJsonPayload()!;
        final type = json['type'];
        final reqId = json['requestId'];
        if (msg.namespace == castNamespaceReceiver && type == 'GET_STATUS') {
          transport.receiveJson(
            sourceId: castReceiverDestinationId,
            destinationId: msg.sourceId,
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
        } else if (msg.namespace == castNamespaceMedia && type == 'LOAD') {
          loadMessages.add(json);
          final autoplay = json['autoplay'] as bool;
          transport.receiveJson(
            sourceId: 't1',
            destinationId: msg.sourceId,
            namespace: castNamespaceMedia,
            payload: {
              'type': 'MEDIA_STATUS',
              'requestId': reqId,
              'status': [
                {
                  'mediaSessionId': loadMessages.length + 10,
                  'playerState': autoplay ? 'PLAYING' : 'PAUSED',
                  'currentTime': (json['currentTime'] as num).toDouble(),
                  'media': {'contentId': download.url, 'duration': 600.0},
                },
              ],
            },
          );
        } else if (msg.namespace == castNamespaceMedia && type == 'SEEK') {
          transport.receiveJson(
            sourceId: 't1',
            destinationId: msg.sourceId,
            namespace: castNamespaceMedia,
            payload: {
              'type': 'MEDIA_STATUS',
              'requestId': reqId,
              'status': [
                {'mediaSessionId': 11, 'playerState': 'BUFFERING', 'currentTime': (json['currentTime'] as num).toDouble()},
              ],
            },
          );
        }
      };

      final container = createTestProviderContainer(
        overrides: [
          settingsProvider.overrideWith(() => _TestSettings(Settings())),
          recordingProvider('rec-1').overrideWith(() => _StubRecording(recording)),
          castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
          castSeekStallTimeoutProvider.overrideWithValue(const Duration(milliseconds: 40)),
          castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async => transport),
          putPositionProvider.overrideWith((ref, args) async {}),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);

      final notifier = container.read(chromecastSessionProvider.notifier);
      await notifier.castRecording(
        device: device,
        recording: recording,
        download: download,
        startPosition: const Duration(seconds: 200),
      );
      await Future<void>.delayed(Duration.zero);

      // Pause receiver first.
      transport.receiveJson(
        sourceId: 't1',
        destinationId: 'sender',
        namespace: castNamespaceMedia,
        payload: {
          'type': 'MEDIA_STATUS',
          'status': [
            {'mediaSessionId': 11, 'playerState': 'PAUSED', 'currentTime': 200.0},
          ],
        },
      );
      await Future<void>.delayed(Duration.zero);
      expect(container.read(chromecastSessionProvider).isPaused, isTrue);

      await notifier.seek(const Duration(seconds: 80));
      await Future<void>.delayed(const Duration(milliseconds: 90));

      expect(loadMessages.length, 2);
      expect(loadMessages[1]['currentTime'], 80.0);
      expect(loadMessages[1]['autoplay'], isFalse);
      expect(container.read(chromecastSessionProvider).isPaused, isTrue);

      await notifier.disconnect();
    });
  });
}
