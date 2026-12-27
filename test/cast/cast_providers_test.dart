import 'dart:async';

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
  });
}
