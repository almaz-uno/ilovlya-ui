import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ilovlya/src/api/downloads_riverpod.dart';
import 'package:ilovlya/src/api/local_download_task_riverpod.dart';
import 'package:ilovlya/src/api/recording_riverpod.dart';
import 'package:ilovlya/src/api/thumbnail_riverpod.dart';
import 'package:ilovlya/src/localization/app_localizations.dart';
import 'package:ilovlya/src/media/downloads_table.dart';
import 'package:ilovlya/src/media/media_details.dart';
import 'package:ilovlya/src/media/media_kit/audio_handler.dart';
import 'package:ilovlya/src/model/download.dart';
import 'package:ilovlya/src/model/local_download.dart';
import 'package:ilovlya/src/model/recording_info.dart';
import 'package:ilovlya/src/model/settings.dart';
import 'package:ilovlya/src/settings/settings_provider.dart';
import 'package:ilovlya/src/utils/provider_retry.dart';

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
}

class _TestRecordingNotifier extends RecordingNotifier {
  _TestRecordingNotifier(this.recording);
  final RecordingInfo recording;

  @override
  Future<RecordingInfo> build(String recordingId) async => recording;

  @override
  Future<void> refreshFromServer({bool Function()? shouldCommit}) async {}
}

class _TestDownloadsNotifier extends DownloadsNotifier {
  _TestDownloadsNotifier(this.downloads);
  final List<Download> downloads;

  @override
  Future<List<Download>> build(String recordingId) async => downloads;

  @override
  Future<void> refreshFromServer() async {}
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

void main() {
  group('findAppropriateDownloads gating', () {
    test('keeps ready strictly status == ready while exposing playable in_progress separately', () {
      final t1 = DateTime.utc(2026, 12, 16, 10, 0, 0);
      final t2 = DateTime.utc(2026, 12, 16, 10, 1, 0);
      final t3 = DateTime.utc(2026, 12, 16, 10, 2, 0);

      final inProgressNotPlayable = Download(id: 'np', status: 'in_progress', playable: false, updatedAt: t3);
      final inProgressPlayableOld = Download(id: 'p-old', status: 'in_progress', playable: true, updatedAt: t1);
      final inProgressPlayableNew = Download(id: 'p-new', status: 'in_progress', playable: true, updatedAt: t2);
      final stale = Download(id: 'st', status: 'stale', updatedAt: t1);

      final (local, ready, playable, foundStale) = findAppropriateDownloads([
        inProgressNotPlayable,
        inProgressPlayableOld,
        inProgressPlayableNew,
        stale,
      ]);

      expect(local, isNull);
      expect(ready, isNull, reason: 'in_progress downloads must never appear in the ready slot used by TV Cast / background_downloader');
      expect(playable?.id, 'p-new');
      expect(foundStale?.id, 'st');
    });

    test('separates local, ready, playable, and stale cleanly', () {
      final t1 = DateTime.utc(2026, 12, 16, 10, 0, 0);
      final localDl = Download(id: 'loc', status: 'ready', size: 5000, updatedAt: t1)..fullPathMedia = '/tmp/loc.mp4';
      final readyDl = Download(id: 'rdy', status: 'ready', size: 1000, updatedAt: t1.add(const Duration(seconds: 10)));
      final playableDl = Download(id: 'ply', status: 'in_progress', playable: true, updatedAt: t1.add(const Duration(seconds: 20)));
      final staleDl = Download(id: 'stl', status: 'stale', updatedAt: t1);

      final (local, ready, playable, stale) = findAppropriateDownloads([localDl, readyDl, playableDl, staleDl]);
      expect(local?.id, 'loc');
      expect(ready?.id, 'rdy');
      expect(playable?.id, 'ply');
      expect(stale?.id, 'stl');
    });
  });

  group('DownloadsTable row tap gating', () {
    testWidgets('taps invoke recordView for ready and playable in_progress, but not non-playable in_progress', (tester) async {
      final recording = RecordingInfo(id: 'rec-1', title: 'Test');
      final played = <String>[];
      final prepared = <String>[];

      final downloads = [
        Download(id: 'd-play', formatId: '18', filename: 'a.mp4', status: 'in_progress', playable: true),
        Download(id: 'd-wait', formatId: '22', filename: 'b.mp4', status: 'in_progress', playable: false),
        Download(id: 'd-ready', formatId: '140', filename: 'c.m4a', status: 'ready'),
        Download(id: 'd-stale', formatId: '251', filename: 'd.webm', status: 'stale'),
      ];

      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: DownloadsTable(
              recording: recording,
              downloads: downloads,
              recordView: (_, _, d) => played.add(d.id),
              startPreparation: (_, formatId) => prepared.add(formatId),
              buildActions: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
      ));

      await tester.tap(find.text('18'));
      await tester.tap(find.text('22'));
      await tester.tap(find.text('140'));
      await tester.tap(find.text('251'));
      await tester.pump();

      expect(played, ['d-play', 'd-ready']);
      expect(prepared, ['251']);
    });
  });

  group('MediaDetailsView in_progress actions gating', () {
    Future<void> pumpDetails(WidgetTester tester, RecordingInfo recording, List<Download> downloads) => tester.pumpWidget(ProviderScope(
          retry: disableProviderRetry,
          overrides: [
            settingsProvider.overrideWith(_TestSettingsNotifier.new),
            localDTProvider.overrideWith(_TestLocalDTNotifier.new),
            recordingProvider(recording.id).overrideWith(() => _TestRecordingNotifier(recording)),
            downloadsProvider(recording.id).overrideWith(() => _TestDownloadsNotifier(downloads)),
            thumbnailDataProvider(recording.thumbnailUrl).overrideWith(_TestThumbnailNotifier.new),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MediaDetailsView(id: recording.id),
          ),
        ));

    testWidgets('playable in_progress shows inline Play without onLongPress and keeps ready-only actions gated', (tester) async {
      final recording = RecordingInfo(id: 'rec-gating', title: 'Gating test', thumbnailUrl: 'thumb:gating');
      final playableInProgress = Download(
        id: 'dl-ip-playable',
        recordingId: 'rec-gating',
        formatId: '18',
        filename: 'test.mp4',
        url: 'https://example.invalid/api/recordings/downloads/dl-ip-playable/content/test.mp4',
        status: 'in_progress',
        playable: true,
        progress: '[download]  20.0% of 100.00MiB',
        updatedAt: DateTime.utc(2026, 12, 16),
      );

      await pumpDetails(tester, recording, [playableInProgress]);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // Progress indicator and inline Play button are both present inside DownloadsTable.
      final tableFinder = find.byType(DownloadsTable);
      expect(tableFinder, findsOneWidget);
      expect(find.descendant(of: tableFinder, matching: find.byType(CircularProgressIndicator)), findsOneWidget);

      final playButtonFinder = find.descendant(of: tableFinder, matching: find.byIcon(Icons.play_arrow));
      expect(playButtonFinder, findsOneWidget);
      final iconButton = tester.widget<IconButton>(find.ancestor(of: playButtonFinder, matching: find.byType(IconButton)));
      expect(iconButton.onLongPress, isNull, reason: 'external Linux mpv must stay gated on status == ready');

      // Explicit download button (background_downloader) must NOT appear while in_progress.
      expect(find.descendant(of: tableFinder, matching: find.byIcon(Icons.download)), findsNothing);

      // PopupMenuButton items gated on status == ready must all be empty.
      final popup = tester.widget<PopupMenuButton<String>>(find.descendant(of: tableFinder, matching: find.byType(PopupMenuButton<String>)));
      final items = popup.itemBuilder(tester.element(tableFinder));
      expect(items, isEmpty, reason: 'Copy link/curl, mpv, Open in default app, Delete on server, Download stay gated on ready');
    });

    testWidgets('non-playable in_progress shows progress indicator and no inline Play button', (tester) async {
      final recording = RecordingInfo(id: 'rec-np', title: 'Not playable', thumbnailUrl: 'thumb:np');
      final nonPlayable = Download(
        id: 'dl-ip-np',
        recordingId: 'rec-np',
        formatId: '22',
        filename: 'np.mp4',
        status: 'in_progress',
        playable: false,
        progress: '[download]  10.0% of 100.00MiB',
        updatedAt: DateTime.utc(2026, 12, 16),
      );

      await pumpDetails(tester, recording, [nonPlayable]);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final tableFinder = find.byType(DownloadsTable);
      expect(find.descendant(of: tableFinder, matching: find.byType(CircularProgressIndicator)), findsOneWidget);
      expect(find.descendant(of: tableFinder, matching: find.byIcon(Icons.play_arrow)), findsNothing);
    });
  });

  group('MKPlayerHandler.networkTimeoutFor (AC-13)', () {
    test('uses 15 s for remote in_progress URLs, 60 s for 127.0.0.1 loopback, and 5 s otherwise', () {
      expect(
        MKPlayerHandler.networkTimeoutFor('https://ilovlya.space/api/recordings/downloads/d1/content/f.mp4', inProgress: true),
        const Duration(seconds: 15),
      );
      expect(
        MKPlayerHandler.networkTimeoutFor('http://localhost:8080/api/recordings/downloads/d1/content/f.mp4', inProgress: true),
        const Duration(seconds: 15),
      );
      expect(
        MKPlayerHandler.networkTimeoutFor('https://ilovlya.space/api/recordings/downloads/d1/content/f.mp4', inProgress: false),
        const Duration(seconds: 5),
      );
      expect(
        MKPlayerHandler.networkTimeoutFor('http://127.0.0.1:41234/token/d1/f.mp4', inProgress: true),
        const Duration(seconds: 60),
      );
      expect(
        MKPlayerHandler.networkTimeoutFor('http://127.0.0.1:41234/token/d1/f.mp4', inProgress: false),
        const Duration(seconds: 60),
      );
      expect(
        MKPlayerHandler.networkTimeoutFor('file:///home/user/media/f.mp4', inProgress: true),
        const Duration(seconds: 5),
      );
      expect(
        MKPlayerHandler.networkTimeoutFor('/home/user/media/f.mp4', inProgress: true),
        const Duration(seconds: 5),
      );
    });
  });
}
