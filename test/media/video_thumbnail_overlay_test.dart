import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:ilovlya/src/api/local_download_task_riverpod.dart';
import 'package:ilovlya/src/api/thumbnail_riverpod.dart';
import 'package:ilovlya/src/localization/app_localizations.dart';
import 'package:ilovlya/src/media/media_kit/recording_play.dart';
import 'package:ilovlya/src/model/download.dart';
import 'package:ilovlya/src/model/local_download.dart';
import 'package:ilovlya/src/model/recording_info.dart';
import 'package:ilovlya/src/model/settings.dart';
import 'package:ilovlya/src/settings/settings_provider.dart';
import 'package:ilovlya/src/utils/provider_retry.dart';
import 'package:media_kit/media_kit.dart';

class _TestSettingsNotifier extends SettingsNotifier {
  @override
  Future<Settings> build() async => Settings();
}

class _TestLocalDTNotifier extends LocalDTNotifier {
  @override
  Map<String, LocalDownloadTask> build() => {};
}

class _TestThumbnailNotifier extends ThumbnailDataNotifier {
  @override
  Future<Uint8List> build(String thumbnailUrl) async => Uint8List.fromList(_png);

  @override
  Future<Uri> getThumbnailUri() async => Uri.parse(thumbnailUrl);
}

const _png = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
  0x89, 0x00, 0x00, 0x00, 0x0b, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9c, 0x63, 0x60, 0x00, 0x02, 0x00,
  0x00, 0x05, 0x00, 0x01, 0xa5, 0xf6, 0x45, 0x40,
  0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44,
  0xae, 0x42, 0x60, 0x82,
];

/// In-memory [PlatformPlayer] mirroring `NativePlayer`/`WebPlayer` state & reset semantics on a shared [Player].
class _FakePlatformPlayer extends PlatformPlayer {
  _FakePlatformPlayer() : super(configuration: const PlayerConfiguration());

  Completer<void>? pendingOpenGate;
  void Function()? onBeforeOpenComplete;

  void emitVideoDimensions(int width, int height, {bool includeVideoParams = true}) {
    final params = includeVideoParams ? VideoParams(w: width, h: height, dw: width, dh: height, rotate: 0) : state.videoParams;
    state = state.copyWith(width: width, height: height, videoParams: params);
    if (includeVideoParams && !videoParamsController.isClosed) {
      videoParamsController.add(params);
    }
    if (!widthController.isClosed) widthController.add(width);
    if (!heightController.isClosed) heightController.add(height);
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    final medias = playable is Media ? [playable] : (playable is Playlist ? playable.medias : <Media>[]);
    // Mirror NativePlayer.open(): playlist is updated before stop(open: true) resets stale video dimensions.
    state = state.copyWith(playlist: Playlist(medias, index: medias.isEmpty ? -1 : 0));
    if (!playlistController.isClosed) playlistController.add(state.playlist);

    if (pendingOpenGate != null) {
      await pendingOpenGate!.future;
    }

    await stop();
    state = state.copyWith(playlist: Playlist(medias, index: medias.isEmpty ? -1 : 0));
    if (!playlistController.isClosed) playlistController.add(state.playlist);

    onBeforeOpenComplete?.call();
  }

  @override
  Future<void> stop() async {
    state = PlayerState(
      volume: state.volume,
      rate: state.rate,
      pitch: state.pitch,
      playlistMode: state.playlistMode,
      audioDevice: state.audioDevice,
      audioDevices: state.audioDevices,
    );
    if (!playingController.isClosed) playingController.add(false);
    if (!completedController.isClosed) completedController.add(false);
    if (!positionController.isClosed) positionController.add(Duration.zero);
    if (!durationController.isClosed) durationController.add(Duration.zero);
    if (!bufferingController.isClosed) bufferingController.add(false);
    if (!bufferController.isClosed) bufferController.add(Duration.zero);
    if (!videoParamsController.isClosed) videoParamsController.add(const VideoParams());
    if (!widthController.isClosed) widthController.add(null);
    if (!heightController.isClosed) heightController.add(null);
  }

  @override
  Future<void> play() async {
    state = state.copyWith(playing: true);
    if (!playingController.isClosed) playingController.add(true);
  }

  @override
  Future<void> pause() async {
    state = state.copyWith(playing: false);
    if (!playingController.isClosed) playingController.add(false);
  }

  @override
  Future<void> seek(Duration duration) async {
    state = state.copyWith(position: duration);
    if (!positionController.isClosed) positionController.add(duration);
  }

  @override
  Future<void> setVolume(double volume) async {
    state = state.copyWith(volume: volume);
    if (!volumeController.isClosed) volumeController.add(volume);
  }

  @override
  Future<void> setRate(double rate) async {
    state = state.copyWith(rate: rate);
    if (!rateController.isClosed) rateController.add(rate);
  }

  bool get hasAnyScreenListeners =>
      durationController.hasListener ||
      volumeController.hasListener ||
      completedController.hasListener ||
      widthController.hasListener ||
      heightController.hasListener ||
      videoParamsController.hasListener ||
      playingController.hasListener ||
      positionController.hasListener ||
      bufferController.hasListener ||
      bufferingController.hasListener ||
      errorController.hasListener;
}

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('thumbnail overlay decision helpers', () {
    test('hasActiveVideoDimensions requires both width and height strictly positive', () {
      expect(hasActiveVideoDimensions(1280, 720), isTrue);
      expect(hasActiveVideoDimensions(null, 720), isFalse);
      expect(hasActiveVideoDimensions(1280, null), isFalse);
      expect(hasActiveVideoDimensions(null, null), isFalse);
      expect(hasActiveVideoDimensions(0, 0), isFalse);
      expect(hasActiveVideoDimensions(1280, 0), isFalse);
      expect(hasActiveVideoDimensions(-1, 720), isFalse);
    });

    test('shouldShowThumbnailOverlay hides when downloadHasVideo or current media has active video dimensions', () {
      expect(shouldShowThumbnailOverlay(downloadHasVideo: true, hasCurrentMediaVideoDimensions: false), isFalse);
      expect(shouldShowThumbnailOverlay(downloadHasVideo: true, hasCurrentMediaVideoDimensions: true), isFalse);
      expect(shouldShowThumbnailOverlay(downloadHasVideo: false, hasCurrentMediaVideoDimensions: true), isFalse);
      expect(shouldShowThumbnailOverlay(downloadHasVideo: false, hasCurrentMediaVideoDimensions: false), isTrue);
    });
  });

  group('RecordingViewMediaKitHandler thumbnail overlay', () {
    Future<void> pumpPlayerScreen(
      WidgetTester tester, {
      required Player player,
      required RecordingInfo recording,
      required Download download,
      Key? widgetKey,
      List<String>? overriddenThumbnailUrls,
    }) async {
      final urls = overriddenThumbnailUrls ?? [recording.thumbnailUrl];
      await tester.pumpWidget(
        ProviderScope(
          retry: disableProviderRetry,
          overrides: [
            settingsProvider.overrideWith(_TestSettingsNotifier.new),
            localDTProvider.overrideWith(_TestLocalDTNotifier.new),
            for (final url in urls) thumbnailDataProvider(url).overrideWith(_TestThumbnailNotifier.new),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: RecordingViewMediaKitHandler(
              key: widgetKey,
              recording: recording,
              download: download,
              playerOverride: player,
              playRecordingOverride: (_, dl, _, {useCaching = false, mediaDirectory, source}) =>
                  player.open(Media(source?.toString() ?? dl.fullPathMedia ?? dl.url)),
              onStopOverride: () => unawaited(player.stop()),
              videoBuilderOverride: (_) => const ColoredBox(key: ValueKey('fake-video'), color: Colors.black),
            ),
          ),
        ),
      );
    }

    Future<void> unmountAndDrainDeferredTimers(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('hides thumbnail overlay when download.hasVideo is true', (tester) async {
      final fake = _FakePlatformPlayer();
      final player = Player(platformPlayer: fake);
      addTearDown(player.dispose);

      final recording = RecordingInfo(id: 'rec-video', title: 'Ready video', thumbnailUrl: 'https://example.invalid/t/rec-video/thumb.jpg');
      final download = Download(
        id: 'dl-video',
        recordingId: 'rec-video',
        url: 'https://example.invalid/api/recordings/downloads/dl-video/content/v.mp4',
        status: 'ready',
        hasVideo: true,
      );

      await pumpPlayerScreen(tester, player: player, recording: recording, download: download);
      expect(find.byKey(recordingThumbnailOverlayKey), findsNothing);

      await tester.pump();
      await tester.pump();
      expect(find.byKey(recordingThumbnailOverlayKey), findsNothing);

      await unmountAndDrainDeferredTimers(tester);
    });

    testWidgets('hides thumbnail overlay when hasVideo is false once player reports active video dimensions (in_progress video)', (tester) async {
      final fake = _FakePlatformPlayer();
      final player = Player(platformPlayer: fake);
      addTearDown(player.dispose);

      final recording = RecordingInfo(id: 'rec-ip', title: 'In-progress MP4', thumbnailUrl: 'https://example.invalid/t/rec-ip/thumb.jpg');
      final download = Download(
        id: 'dl-ip',
        recordingId: 'rec-ip',
        url: 'https://example.invalid/api/recordings/downloads/dl-ip/content/v.mp4',
        status: 'in_progress',
        playable: true,
        hasVideo: false,
      );

      await pumpPlayerScreen(tester, player: player, recording: recording, download: download);
      // Before frames arrive, the thumbnail is shown rather than an empty black frame.
      expect(find.byKey(recordingThumbnailOverlayKey), findsOneWidget);

      await tester.pump();
      await tester.pump();
      expect(find.byKey(recordingThumbnailOverlayKey), findsOneWidget);

      // Native-style video frame signal: videoParams + width + height become 1280x720.
      fake.emitVideoDimensions(1280, 720, includeVideoParams: true);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(recordingThumbnailOverlayKey), findsNothing);

      await unmountAndDrainDeferredTimers(tester);
    });

    testWidgets('hides thumbnail overlay when width/height emit without videoParams (web resize after open)', (tester) async {
      final fake = _FakePlatformPlayer();
      final player = Player(platformPlayer: fake);
      addTearDown(player.dispose);

      final recording = RecordingInfo(id: 'rec-web-resize', title: 'Web MP4', thumbnailUrl: 'https://example.invalid/t/rec-web-resize/thumb.jpg');
      final download = Download(
        id: 'dl-web-resize',
        recordingId: 'rec-web-resize',
        url: 'https://example.invalid/api/recordings/downloads/dl-web-resize/content/direct.mp4',
        status: 'ready',
        hasVideo: false,
      );

      await pumpPlayerScreen(tester, player: player, recording: recording, download: download);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(recordingThumbnailOverlayKey), findsOneWidget);

      // WebPlayer emits width/height from HTMLVideoElement.onResize without emitting videoParams.
      fake.emitVideoDimensions(1280, 720, includeVideoParams: false);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(recordingThumbnailOverlayKey), findsNothing);

      await unmountAndDrainDeferredTimers(tester);
    });

    testWidgets('hides thumbnail overlay when dimensions arrive before open completes (fast local open)', (tester) async {
      final fake = _FakePlatformPlayer();
      final player = Player(platformPlayer: fake);
      addTearDown(player.dispose);

      // Simulate fast local open where dimensions are already set on player.state before open() resolves.
      fake.onBeforeOpenComplete = () => fake.emitVideoDimensions(640, 360, includeVideoParams: false);

      final recording = RecordingInfo(id: 'rec-web', title: 'Direct MP4', thumbnailUrl: 'https://example.invalid/t/rec-web/thumb.jpg');
      final download = Download(
        id: 'dl-web',
        recordingId: 'rec-web',
        url: 'https://example.invalid/api/recordings/downloads/dl-web/content/direct.mp4',
        status: 'ready',
        hasVideo: false,
      );

      await pumpPlayerScreen(tester, player: player, recording: recording, download: download);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(recordingThumbnailOverlayKey), findsNothing);

      await unmountAndDrainDeferredTimers(tester);
    });

    testWidgets('shows thumbnail overlay for audio-only recording even with stale video dimensions on the shared player', (tester) async {
      final fake = _FakePlatformPlayer();
      final player = Player(platformPlayer: fake);
      addTearDown(player.dispose);

      // 1. Play a 1280x720 video on the shared app-lifetime player.
      final videoRec = RecordingInfo(id: 'rec-v1', title: 'Previous video', thumbnailUrl: 'https://example.invalid/t/rec-v1/thumb.jpg');
      final audioRec = RecordingInfo(id: 'rec-a1', title: 'Audio podcast', thumbnailUrl: 'https://example.invalid/t/rec-a1/thumb.jpg');
      final thumbUrls = [videoRec.thumbnailUrl, audioRec.thumbnailUrl];
      final videoDl = Download(
        id: 'dl-v1',
        recordingId: 'rec-v1',
        url: 'https://example.invalid/api/recordings/downloads/dl-v1/content/v1.mp4',
        status: 'in_progress',
        playable: true,
        hasVideo: false,
      );
      await pumpPlayerScreen(
        tester,
        player: player,
        recording: videoRec,
        download: videoDl,
        widgetKey: const ValueKey('screen-v1'),
        overriddenThumbnailUrls: thumbUrls,
      );
      await tester.pump();
      await tester.pump();
      fake.emitVideoDimensions(1280, 720);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(recordingThumbnailOverlayKey), findsNothing);
      expect(player.state.width, 1280);
      expect(player.state.height, 720);

      // 2. Immediately replace with an audio-only screen BEFORE the previous screen's 400 ms deferred stop() runs,
      //    and hold open() in flight so stale 1280x720 dimensions remain on the shared player.
      final openGate = Completer<void>();
      fake.pendingOpenGate = openGate;

      final audioDl = Download(
        id: 'dl-a1',
        recordingId: 'rec-a1',
        url: 'https://example.invalid/api/recordings/downloads/dl-a1/content/a1.m4a',
        status: 'ready',
        hasVideo: false,
      );
      await pumpPlayerScreen(
        tester,
        player: player,
        recording: audioRec,
        download: audioDl,
        widgetKey: const ValueKey('screen-a1'),
        overriddenThumbnailUrls: thumbUrls,
      );

      // On the very first frame, stale 1280x720 is still on player.state, yet the thumbnail MUST remain visible!
      expect(player.state.width, 1280);
      expect(player.state.height, 720);
      expect(find.byKey(recordingThumbnailOverlayKey), findsOneWidget);

      // Still visible while open() is in flight before stop(open: true) resets player state.
      await tester.pump();
      expect(find.byKey(recordingThumbnailOverlayKey), findsOneWidget);

      // Complete open() -> resets width/height to null; audio-only emits no positive video dimensions.
      openGate.complete();
      await tester.pump();
      await tester.pump();
      expect(player.state.width, isNull);
      expect(player.state.height, isNull);
      expect(find.byKey(recordingThumbnailOverlayKey), findsOneWidget);

      // Even if a web backend reports 0x0 for an audio-only track, thumbnail stays shown.
      fake.emitVideoDimensions(0, 0, includeVideoParams: false);
      await tester.pump();
      expect(find.byKey(recordingThumbnailOverlayKey), findsOneWidget);

      await unmountAndDrainDeferredTimers(tester);
    });

    testWidgets('cancels all screen-level player stream subscriptions on close', (tester) async {
      final fake = _FakePlatformPlayer();
      final player = Player(platformPlayer: fake);
      addTearDown(player.dispose);

      final recording = RecordingInfo(id: 'rec-clean', title: 'Cleanup test', thumbnailUrl: 'https://example.invalid/t/rec-clean/thumb.jpg');
      final download = Download(
        id: 'dl-clean',
        recordingId: 'rec-clean',
        url: 'https://example.invalid/api/recordings/downloads/dl-clean/content/c.mp4',
        status: 'ready',
        hasVideo: false,
      );

      await pumpPlayerScreen(tester, player: player, recording: recording, download: download);
      await tester.pump();
      await tester.pump();
      expect(fake.hasAnyScreenListeners, isTrue);

      await unmountAndDrainDeferredTimers(tester);
      expect(fake.hasAnyScreenListeners, isFalse, reason: 'every screen-level StreamSubscription must be cancelled on deactivate/dispose');
    });
  });
}
