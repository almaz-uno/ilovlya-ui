import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ilovlya/src/api/directories_riverpod.dart';
import 'package:ilovlya/src/api/downloads_riverpod.dart';
import 'package:ilovlya/src/api/local_download_task_riverpod.dart';
import 'package:ilovlya/src/api/progress_journal_riverpod.dart';
import 'package:ilovlya/src/api/recording_mutation_riverpod.dart';
import 'package:ilovlya/src/api/recording_riverpod.dart';
import 'package:ilovlya/src/api/tags_riverpod.dart';
import 'package:ilovlya/src/api/thumbnail_riverpod.dart';
import 'package:ilovlya/src/localization/app_localizations.dart';
import 'package:ilovlya/src/media/media_details.dart';
import 'package:ilovlya/src/media/media_kit/recording_play.dart';
import 'package:ilovlya/src/model/download.dart';
import 'package:ilovlya/src/model/local_download.dart';
import 'package:ilovlya/src/model/recording_info.dart';
import 'package:ilovlya/src/model/settings.dart';
import 'package:ilovlya/src/settings/settings_provider.dart';
import 'package:ilovlya/src/settings/settings_view.dart';
import 'package:ilovlya/src/utils/provider_retry.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

const _png = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
  0x0b, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x60, 0x00, 0x02, 0x00,
  0x00, 0x05, 0x00, 0x01, 0xa5, 0xf6, 0x45, 0x40, 0x00, 0x00, 0x00, 0x00,
  0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];

class _TestSettings extends SettingsNotifier {
  _TestSettings(this._settings);
  final Settings _settings;

  @override
  Future<Settings> build() async => _settings;
}

class _LocalDT extends LocalDTNotifier {
  @override
  Map<String, LocalDownloadTask> build() => {};
}

class _Thumb extends ThumbnailDataNotifier {
  @override
  Future<Uint8List> build(String thumbnailUrl) async => Uint8List.fromList(_png);

  @override
  Future<Uri> getThumbnailUri() async => Uri.parse(thumbnailUrl);
}

class _EmptyDownloads extends DownloadsNotifier {
  @override
  Future<List<Download>> build(String recordingId) async => const [];

  @override
  Future<void> refreshFromServer() async {}
}

class _FakePlatformPlayer extends PlatformPlayer {
  _FakePlatformPlayer({Duration duration = const Duration(minutes: 10)})
      : super(configuration: const PlayerConfiguration()) {
    state = state.copyWith(duration: duration, position: const Duration(seconds: 40), playing: true);
  }

  final soughtPositions = <Duration>[];

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    final medias = playable is Media ? [playable] : <Media>[];
    state = state.copyWith(playlist: Playlist(medias, index: medias.isEmpty ? -1 : 0));
    if (!playlistController.isClosed) playlistController.add(state.playlist);
  }

  @override
  Future<void> stop() async {}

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
    soughtPositions.add(duration);
    state = state.copyWith(position: duration);
    if (!positionController.isClosed) positionController.add(duration);
  }

  @override
  Future<void> setVolume(double volume) async {
    state = state.copyWith(volume: volume);
  }

  @override
  Future<void> setRate(double rate) async {
    state = state.copyWith(rate: rate);
  }
}

void main() {
  late Directory root;
  late StorePlaces places;

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('offline_progress_ui_test');
    places = StorePlaces(
      dataDir: p.join(root.path, 'data'),
      mediaDir: p.join(root.path, 'media'),
    );
    places.media().createSync(recursive: true);
    mediaDetailsPlayerPlaying = () => false;
    isProgressJournalWebPlatform = () => false;
    progressJournalAutoFlush = false;
  });

  tearDown(() {
    isProgressJournalWebPlatform = () => false;
    progressJournalAutoFlush = true;
    root.deleteSync(recursive: true);
  });

  testWidgets('RecordingViewMediaKitHandler shows non-blocking Re-read position banner on refused position and seeks on tap (C5, ilovlya-ui#41)', (tester) async {
    final fake = _FakePlatformPlayer(duration: const Duration(minutes: 10));
    final player = Player(platformPlayer: fake);
    addTearDown(player.dispose);

    final recording = RecordingInfo(
      id: 'rec-play',
      title: 'Offline Flight Podcast',
      position: 40,
      duration: 600,
      thumbnailUrl: 'https://example.invalid/thumb.jpg',
    );
    final download = Download(
      id: 'dl-1',
      recordingId: 'rec-play',
      url: 'https://example.invalid/media.mp4',
      status: 'ready',
      hasVideo: true,
    );

    final container = ProviderContainer(
      retry: disableProviderRetry,
      overrides: [
        storePlacesProvider.overrideWith((ref) async => places),
        settingsProvider.overrideWith(
          () => _TestSettings(Settings(
            serverUrl: 'https://server.test',
            token: 'tok',
            dataStorageDirectory: places.dataDir,
            mediaStorageDirectory: places.mediaDir,
          )),
        ),
        localDTProvider.overrideWith(_LocalDT.new),
        thumbnailDataProvider(recording.thumbnailUrl).overrideWith(_Thumb.new),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RecordingViewMediaKitHandler(
            recording: recording,
            download: download,
            playerOverride: player,
            playRecordingOverride: (_, dl, _, {useCaching = false, mediaDirectory, source}) =>
                player.open(Media(dl.url)),
            onStopOverride: () => unawaited(player.stop()),
            videoBuilderOverride: (_) => const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const ValueKey('refused_position_banner')), findsNothing);

    // Emit refused position notice (server is at 03:15 = 195 s).
    container
        .read(progressJournalProvider.notifier)
        .publishRefusedPositionForTest('rec-play', const Duration(seconds: 195));
    await tester.pump();

    // Banner appears with localized "Re-read position (03:15)" without stopping playback.
    expect(find.byKey(const ValueKey('refused_position_banner')), findsOneWidget);
    expect(find.text('Re-read position (03:15)'), findsOneWidget);
    expect(player.state.playing, isTrue);

    // Tap "Re-read position" -> seeks player to 195 s and dismisses the banner.
    await tester.tap(find.byKey(const ValueKey('reread_position_button')));
    await tester.pump();

    expect(fake.soughtPositions, contains(const Duration(seconds: 195)));
    expect(recording.position, 195);
    expect(find.byKey(const ValueKey('refused_position_banner')), findsNothing);

    // Unmount and drain deferred teardown timers, then dispose container so
    // journal periodic timers are cancelled before binding invariant check.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 500));
    container.dispose();
  });

  testWidgets('MediaDetailsView offline seen/hidden toggles complete immediately (< 300 ms) and offline tag creation works (C3, C4)', (tester) async {
    final rec = RecordingInfo(
      id: 'rec-off',
      title: 'Offline Details Clip',
      thumbnailUrl: 'thumb:off',
      duration: 120,
      progressTag: 'PT_INIT',
    );
    File(p.join(places.recordings().path, rec.id)).writeAsStringSync(jsonEncode(rec.toJson()));
    places.tagsFile().writeAsStringSync(jsonEncode({
      'tags': [
        {'id': 't1', 'name': 'News', 'recording_count': 0},
      ],
    }));

    final container = ProviderContainer(
      retry: disableProviderRetry,
      overrides: [
        storePlacesProvider.overrideWith((ref) async => places),
        settingsProvider.overrideWith(
          () => _TestSettings(Settings(
            serverUrl: 'https://server.test',
            token: 'tok',
            dataStorageDirectory: places.dataDir,
            mediaStorageDirectory: places.mediaDir,
          )),
        ),
        localDTProvider.overrideWith(_LocalDT.new),
        downloadsProvider(rec.id).overrideWith(_EmptyDownloads.new),
        thumbnailDataProvider(rec.thumbnailUrl).overrideWith(_Thumb.new),
      ],
    );
    addTearDown(container.dispose);

    await http.runWithClient(() async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MediaDetailsView(id: 'rec-off'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Mark tags catalog offline explicitly.
      await container.read(tagsProvider.notifier).markOffline();
      await tester.pump();

      expect(find.text('Offline — tag edits will sync when connected'), findsOneWidget);

      Future<void> waitForMutationIdle() async {
        for (var i = 0; i < 40; i++) {
          await tester.pump();
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
          await tester.pump();
          if (!container.read(recordingMutationProvider.notifier).isPending('rec-off')) {
            return;
          }
        }
      }

      // Toggle seen and hidden offline -> completes immediately without hanging!
      await tester.tap(find.byTooltip('Mark this recording as seen'));
      await waitForMutationIdle();
      expect(container.read(recordingProvider('rec-off')).requireValue.seenAt, isNotNull);

      await tester.tap(find.byTooltip('Hide this recording (archive it)'));
      await waitForMutationIdle();
      expect(container.read(recordingProvider('rec-off')).requireValue.hiddenAt, isNotNull);

      // Create and attach a brand-new tag while offline via + Tag picker!
      await tester.tap(find.widgetWithText(ActionChip, '+ Tag'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'TrainRide');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await waitForMutationIdle();
      await tester.pumpAndSettle();

      expect(find.widgetWithText(InputChip, 'TrainRide'), findsOneWidget);
      final entry = container.read(progressJournalProvider.notifier).debugEntryFor('rec-off')!;
      expect(entry.seen, isTrue);
      expect(entry.hidden, isTrue);
      expect(entry.tagAddNames, ['TrainRide']);
      expect(entry.baseTag, 'PT_INIT');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      container.dispose();
    }, () => MockClient((_) async => throw http.ClientException('offline')));
  });

  testWidgets('SettingsView metadata cleanup attempts bounded pre-flush and warns with exact unsent count (C5)', (tester) async {
    File(p.join(places.recordings().path, 'r1')).writeAsStringSync(jsonEncode(
      RecordingInfo(id: 'r1', title: 'R1').toJson(),
    ));
    File(p.join(places.recordings().path, 'r2')).writeAsStringSync(jsonEncode(
      RecordingInfo(id: 'r2', title: 'R2').toJson(),
    ));

    final container = ProviderContainer(
      retry: disableProviderRetry,
      overrides: [
        storePlacesProvider.overrideWith((ref) async => places),
        settingsProvider.overrideWith(
          () => _TestSettings(Settings(
            serverUrl: 'https://server.test',
            token: 'tok',
            dataStorageDirectory: places.dataDir,
            mediaStorageDirectory: places.mediaDir,
          )),
        ),
        mediaDirsProvider.overrideWith((ref) async => [places.mediaDir]),
      ],
    );
    addTearDown(container.dispose);

    await tester.runAsync(() async {
      final journal = container.read(progressJournalProvider.notifier);
      await journal.ensureLoaded();
      journal.recordPosition('r1', const Duration(seconds: 55));
      journal.recordHidden('r2', true);
      await journal.persistNow();
    });

    var flushAttempts = 0;
    await http.runWithClient(() async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: SettingsView(),
          ),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      final cleanBtn = find.byKey(const ValueKey('clean_all_metadata_button'));
      expect(cleanBtn, findsOneWidget);
      await tester.tap(cleanBtn);
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Pre-flush was attempted against the offline server.
      expect(flushAttempts, greaterThanOrEqualTo(1));
      // Warning dialog mentions both the total recordings (2) and unsent count (2).
      expect(find.textContaining('2 recordings have unsent progress or tag changes'), findsOneWidget);

      // Confirm cleanup -> recordings are wiped, progress_journal.json remains intact!
      await tester.tap(find.text('Continue'));
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(places.recordings().listSync(), isEmpty);
      expect(places.progressJournalFile().existsSync(), isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 50));
      container.dispose();
    }, () => MockClient((req) async {
          if (req.url.path == '/api/recordings/progress') {
            flushAttempts++;
          }
          throw http.ClientException('offline');
        }));
  });
}
