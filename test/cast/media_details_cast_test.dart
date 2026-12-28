import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ilovlya/src/api/api_riverpod.dart';
import 'package:ilovlya/src/api/downloads_riverpod.dart';
import 'package:ilovlya/src/api/local_download_task_riverpod.dart';
import 'package:ilovlya/src/api/recording_riverpod.dart';
import 'package:ilovlya/src/api/tags_riverpod.dart';
import 'package:ilovlya/src/api/thumbnail_riverpod.dart';
import 'package:ilovlya/src/cast/cast_client.dart';
import 'package:ilovlya/src/cast/cast_discovery.dart';
import 'package:ilovlya/src/cast/cast_models.dart';
import 'package:ilovlya/src/cast/cast_providers.dart';
import 'package:ilovlya/src/cast/cast_transport.dart';
import 'package:ilovlya/src/localization/app_localizations.dart';
import 'package:ilovlya/src/media/media_details.dart';
import 'package:ilovlya/src/model/download.dart';
import 'package:ilovlya/src/model/local_download.dart';
import 'package:ilovlya/src/model/recording_info.dart';
import 'package:ilovlya/src/model/settings.dart';
import 'package:ilovlya/src/settings/settings_provider.dart';
import 'package:ilovlya/src/tv/tv_api.dart';
import 'package:ilovlya/src/tv/tv_models.dart';
import 'package:ilovlya/src/utils/provider_retry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cast_client_test.dart';

const _png = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
  0x0b, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x60, 0x00, 0x02, 0x00,
  0x00, 0x05, 0x00, 0x01, 0xa5, 0xf6, 0x45, 0x40, 0x00, 0x00, 0x00, 0x00,
  0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];

class _Settings extends SettingsNotifier {
  @override
  Future<Settings> build() async => Settings();
}

class _LocalDT extends LocalDTNotifier {
  @override
  Map<String, LocalDownloadTask> build() => {};
}

class _Thumb extends ThumbnailDataNotifier {
  @override
  Future<Uint8List> build(String thumbnailUrl) async => Uint8List.fromList(_png);
}

class _Downloads extends DownloadsNotifier {
  _Downloads(this._list);
  final List<Download> _list;
  @override
  Future<List<Download>> build(String recordingId) async => _list;
  @override
  Future<void> refreshFromServer() async {}
}

class _Recording extends RecordingNotifier {
  _Recording(this._rec);
  final RecordingInfo _rec;
  @override
  Future<RecordingInfo> build(String recordingId) async => _rec;
  @override
  Future<void> refreshFromServer({bool Function()? shouldCommit}) async {}
}

class _Tags extends TagsNotifier {
  @override
  Future<TagsState> build() async => const TagsState(supported: false);
  @override
  Future<void> refreshFromServer() async {}
}

class _StaticDiscovery implements CastDiscoverySource {
  _StaticDiscovery(this.devices);
  final List<ChromecastDevice> devices;
  @override
  Stream<CastDiscoverySnapshot> discover() => Stream<CastDiscoverySnapshot>.value(
        CastDiscoverySnapshot(devices: devices, isScanning: false),
      );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mediaDetailsPlayerPlaying = () => false;
    mediaDetailsPauseLocalPlayer = () async {};
  });

  final recording = RecordingInfo(
    id: 'rec-cast',
    title: 'Cast Test Video',
    uploader: 'Author',
    extractor: 'youtube',
    webpageUrl: 'https://example.test/v/1',
    thumbnailUrl: 'https://ilovlya.space/api/recordings/rec-cast/thumbnail',
    duration: 300,
    position: 45,
  );

  final readyDownload = Download(
    id: 'dl-ready',
    recordingId: 'rec-cast',
    url: 'https://ilovlya.space/api/recordings/downloads/dl-ready/content',
    ext: 'mp4',
    hasVideo: true,
    hasAudio: true,
    status: 'ready',
    updatedAt: DateTime(2026, 12, 27),
  );

  const livingRoom = ChromecastDevice(
    id: 'cc-living',
    name: 'Гостиная',
    model: 'Chromecast',
    host: '192.168.50.127',
    port: 8009,
    isDiscovered: true,
  );

  FakeCastTransport buildFakeCastTransport({String controlType = 'attenuation'}) {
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
              'volume': {'controlType': controlType, 'level': 0.7, 'muted': false, 'stepInterval': 0.05},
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
                'mediaSessionId': 1,
                'playerState': 'PAUSED',
                'currentTime': (json['currentTime'] as num?)?.toDouble() ?? 0.0,
                'media': {'contentId': readyDownload.url, 'duration': 600.0},
              },
            ],
          },
        );
      }
    };
    return transport;
  }

  group('MediaDetailsView Chromecast integration (AC-4, AC-5, AC-6, AC-10)', () {
    testWidgets('shows tvNoReadyDownload when no ready download exists and does not open picker (AC-4)', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          retry: disableProviderRetry,
          overrides: [
            settingsProvider.overrideWith(_Settings.new),
            localDTProvider.overrideWith(_LocalDT.new),
            downloadsProvider('rec-cast').overrideWith(() => _Downloads(const [])),
            recordingProvider('rec-cast').overrideWith(() => _Recording(recording)),
            thumbnailDataProvider(recording.thumbnailUrl).overrideWith(_Thumb.new),
            tagsProvider.overrideWith(_Tags.new),
            castSupportedProvider.overrideWithValue(true),
            castDiscoverySourceProvider.overrideWithValue(_StaticDiscovery(const [livingRoom])),
            tvSessionsProvider.overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('en'),
            home: MediaDetailsView(id: 'rec-cast'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byKey(const ValueKey('cast_action_button')));
      await tester.pump();

      expect(find.text('No file is ready on the server yet'), findsOneWidget);
      expect(find.text('Cast to receiver'), findsNothing);
    });

    testWidgets('casts to Chromecast via picker, pauses local playback, renders volume bar, and surfaces takeover SnackBar (AC-5, AC-6)', (tester) async {
      final transport = buildFakeCastTransport();
      var localPaused = 0;
      mediaDetailsPlayerPlaying = () => true;
      mediaDetailsPauseLocalPlayer = () async {
        localPaused++;
      };

      await tester.pumpWidget(
        ProviderScope(
          retry: disableProviderRetry,
          overrides: [
            settingsProvider.overrideWith(_Settings.new),
            localDTProvider.overrideWith(_LocalDT.new),
            downloadsProvider('rec-cast').overrideWith(() => _Downloads([readyDownload])),
            recordingProvider('rec-cast').overrideWith(() => _Recording(recording)),
            thumbnailDataProvider(recording.thumbnailUrl).overrideWith(_Thumb.new),
            tagsProvider.overrideWith(_Tags.new),
            putPositionProvider.overrideWith((ref, args) async {}),
            castSupportedProvider.overrideWithValue(true),
            castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
            castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async => transport),
            castDiscoverySourceProvider.overrideWithValue(_StaticDiscovery(const [livingRoom])),
            tvSessionsProvider.overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('en'),
            home: MediaDetailsView(id: 'rec-cast'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Open unified picker and choose "Гостиная".
      await tester.tap(find.byKey(const ValueKey('cast_action_button')));
      await tester.pumpAndSettle();
      expect(find.text('Cast to receiver'), findsOneWidget);

      await tester.tap(find.text('Гостиная'));
      await tester.pumpAndSettle();

      // Local playback was paused via testable hook.
      expect(localPaused, 1);

      // Connected status line & volume controls are rendered.
      expect(find.byKey(const ValueKey('chromecast_status_line')), findsOneWidget);
      expect(find.text('Paused on Гостиная'), findsOneWidget);
      expect(find.byKey(const ValueKey('chromecast_volume_bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('chromecast_connected_menu')), findsOneWidget);

      // Mute toggle sends SET_VOLUME muted: true.
      await tester.tap(find.byKey(const ValueKey('chromecast_mute_button')));
      await tester.pump();
      expect(
        transport.sent.any((m) => m.decodeJsonPayload()?['type'] == 'SET_VOLUME' && (m.decodeJsonPayload()!['volume'] as Map)['muted'] == true),
        isTrue,
      );

      // Manual seek dialog displays receiver-reported effective duration (10:00 instead of 5:00).
      final posDetector = tester.widget<GestureDetector>(
        find.ancestor(of: find.text('0:45'), matching: find.byType(GestureDetector)).first,
      );
      posDetector.onTap!();
      await tester.pumpAndSettle();
      expect(find.textContaining('10:00'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Simulate external takeover -> SnackBar surfaces notice even as status line disappears.
      transport.receiveJson(
        sourceId: 't1',
        destinationId: 'sender',
        namespace: castNamespaceConnection,
        payload: {'type': 'CLOSE'},
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Chromecast playback was stopped by another app or device'), findsOneWidget);
      expect(find.byKey(const ValueKey('chromecast_status_line')), findsNothing);
    });

    testWidgets('hides volume bar when receiver volume controlType is fixed (AC-5)', (tester) async {
      final transport = buildFakeCastTransport(controlType: 'fixed');

      await tester.pumpWidget(
        ProviderScope(
          retry: disableProviderRetry,
          overrides: [
            settingsProvider.overrideWith(_Settings.new),
            localDTProvider.overrideWith(_LocalDT.new),
            downloadsProvider('rec-cast').overrideWith(() => _Downloads([readyDownload])),
            recordingProvider('rec-cast').overrideWith(() => _Recording(recording)),
            thumbnailDataProvider(recording.thumbnailUrl).overrideWith(_Thumb.new),
            tagsProvider.overrideWith(_Tags.new),
            putPositionProvider.overrideWith((ref, args) async {}),
            castSupportedProvider.overrideWithValue(true),
            castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
            castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async => transport),
            castDiscoverySourceProvider.overrideWithValue(_StaticDiscovery(const [livingRoom])),
            tvSessionsProvider.overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('en'),
            home: MediaDetailsView(id: 'rec-cast'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byKey(const ValueKey('cast_action_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Гостиная'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('chromecast_status_line')), findsOneWidget);
      expect(find.byKey(const ValueKey('chromecast_volume_bar')), findsNothing);
    });

    testWidgets('when castSupportedProvider is false (Web), skips CastPickerView and opens Browser TV pairing directly (AC-10)', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          retry: disableProviderRetry,
          overrides: [
            settingsProvider.overrideWith(_Settings.new),
            localDTProvider.overrideWith(_LocalDT.new),
            downloadsProvider('rec-cast').overrideWith(() => _Downloads([readyDownload])),
            recordingProvider('rec-cast').overrideWith(() => _Recording(recording)),
            thumbnailDataProvider(recording.thumbnailUrl).overrideWith(_Thumb.new),
            tagsProvider.overrideWith(_Tags.new),
            castSupportedProvider.overrideWithValue(false),
            tvSessionsProvider.overrideWith((ref) async => const <TvSession>[]),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('en'),
            home: MediaDetailsView(id: 'rec-cast'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byKey(const ValueKey('cast_action_button')));
      await tester.pumpAndSettle();

      // Direct Browser TV pairing dialog opens instead of CastPickerView.
      expect(find.text('Connect to a television'), findsOneWidget);
      expect(find.text('Cast to receiver'), findsNothing);
    });

    testWidgets('renders Chromecast diagnostic errorDetails in status line on LOAD_FAILED 102', (tester) async {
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
                'volume': {'controlType': 'attenuation', 'level': 0.7, 'muted': false, 'stepInterval': 0.05},
              },
            },
          );
        } else if (msg.namespace == castNamespaceMedia && type == 'LOAD') {
          transport.receiveJson(
            sourceId: 't1',
            destinationId: msg.sourceId,
            namespace: castNamespaceMedia,
            payload: {'type': 'LOAD_FAILED', 'requestId': reqId, 'detailedErrorCode': 102},
          );
        }
      };

      await tester.pumpWidget(
        ProviderScope(
          retry: disableProviderRetry,
          overrides: [
            settingsProvider.overrideWith(_Settings.new),
            localDTProvider.overrideWith(_LocalDT.new),
            downloadsProvider('rec-cast').overrideWith(() => _Downloads([readyDownload])),
            recordingProvider('rec-cast').overrideWith(() => _Recording(recording)),
            thumbnailDataProvider(recording.thumbnailUrl).overrideWith(_Thumb.new),
            tagsProvider.overrideWith(_Tags.new),
            putPositionProvider.overrideWith((ref, args) async {}),
            castSupportedProvider.overrideWithValue(true),
            castPollIntervalProvider.overrideWithValue(const Duration(minutes: 5)),
            castTransportConnectorProvider.overrideWithValue((host, port, {timeout = defaultCastConnectTimeout}) async => transport),
            castDiscoverySourceProvider.overrideWithValue(_StaticDiscovery(const [livingRoom])),
            tvSessionsProvider.overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('en'),
            home: MediaDetailsView(id: 'rec-cast'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byKey(const ValueKey('cast_action_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Гостиная'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('chromecast_status_line')), findsOneWidget);
      expect(find.text('Playback failed on Chromecast (LOAD_FAILED: 102 MEDIA_DECODE)'), findsOneWidget);
    });
  });
}
