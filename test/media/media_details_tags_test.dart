import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ilovlya/src/api/api_riverpod.dart';
import 'package:ilovlya/src/api/directories_riverpod.dart';
import 'package:ilovlya/src/api/downloads_riverpod.dart';
import 'package:ilovlya/src/api/local_download_task_riverpod.dart';
import 'package:ilovlya/src/api/media_list_riverpod.dart';
import 'package:ilovlya/src/api/progress_journal_riverpod.dart';
import 'package:ilovlya/src/api/recording_mutation_riverpod.dart';
import 'package:ilovlya/src/api/recording_riverpod.dart';
import 'package:ilovlya/src/api/tags_riverpod.dart';
import 'package:ilovlya/src/api/thumbnail_riverpod.dart';
import 'package:ilovlya/src/localization/app_localizations.dart';
import 'package:ilovlya/src/media/media_details.dart';
import 'package:ilovlya/src/model/download.dart';
import 'package:ilovlya/src/model/local_download.dart';
import 'package:ilovlya/src/model/recording_info.dart';
import 'package:ilovlya/src/model/settings.dart';
import 'package:ilovlya/src/model/tag.dart';
import 'package:ilovlya/src/settings/settings_provider.dart';
import 'package:ilovlya/src/utils/provider_retry.dart';
import 'package:path/path.dart' as p;

import '../helpers/provider_container.dart';

const _png = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
  0x0b, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x60, 0x00, 0x02, 0x00,
  0x00, 0x05, 0x00, 0x01, 0xa5, 0xf6, 0x45, 0x40, 0x00, 0x00, 0x00, 0x00,
  0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];

class _Settings extends SettingsNotifier {
  _Settings([this._settings]);
  final Settings? _settings;
  @override
  Future<Settings> build() async => _settings ?? Settings();
}

class _LocalDT extends LocalDTNotifier {
  @override
  Map<String, LocalDownloadTask> build() => {};
}

class _Thumb extends ThumbnailDataNotifier {
  @override
  Future<Uint8List> build(String thumbnailUrl) async => Uint8List.fromList(_png);
}

class _TestDownloads extends DownloadsNotifier {
  @override
  Future<List<Download>> build(String recordingId) async => const [];

  @override
  Future<void> refreshFromServer() async {}
}

class _RecordingSpy extends RecordingNotifier {
  _RecordingSpy(this._initial, {this.onRefresh});
  final RecordingInfo _initial;
  final Future<void> Function(bool Function()? shouldCommit)? onRefresh;

  @override
  Future<RecordingInfo> build(String recordingId) async => _initial;

  @override
  Future<void> refreshFromServer({bool Function()? shouldCommit}) async {
    await onRefresh?.call(shouldCommit);
  }
}

class _TagsSpy extends TagsNotifier {
  _TagsSpy(
    this._state, {
    this.onAttachTag,
    this.onAttachTagByName,
    this.onDetachTag,
    this.onRefreshFromServer,
  });

  final TagsState _state;
  final Future<void> Function(String recordingId, Tag tag)? onAttachTag;
  final Future<Tag> Function(String recordingId, String name)? onAttachTagByName;
  final Future<void> Function(String recordingId, String tagId)? onDetachTag;
  final Future<void> Function()? onRefreshFromServer;

  @override
  Future<TagsState> build() async => _state;

  @override
  Future<void> refreshFromServer() async {
    await onRefreshFromServer?.call();
  }

  @override
  Future<void> attachTag(String recordingId, Tag tag) async {
    await onAttachTag?.call(recordingId, tag);
  }

  @override
  Future<Tag> attachTagByName(String recordingId, String rawName) async {
    if (onAttachTagByName != null) {
      return onAttachTagByName!(recordingId, rawName);
    }
    return Tag(id: 'new', name: rawName, recordingCount: 1);
  }

  @override
  Future<void> detachTag(String recordingId, String tagId) async {
    await onDetachTag?.call(recordingId, tagId);
  }
}

void main() {
  setUp(() {
    mediaDetailsPlayerPlaying = () => false;
    isProgressJournalWebPlatform = () => false;
  });

  tearDown(() {
    isProgressJournalWebPlatform = () => false;
  });

  testWidgets('_buildTags sits between _buildHeader and _buildPreview outside header InkWell, validates client-side, and disables controls while mutating (AC-10)', (tester) async {
    final detachCompleter = Completer<void>();
    var attachCalls = 0;
    var attachByNameCalls = 0;
    var detachCalls = 0;
    var periodicRefreshCount = 0;
    var forceRefreshCount = 0;

    final recording = RecordingInfo(
      id: 'rec-1',
      title: 'Demo Recording',
      uploader: 'Author',
      extractor: 'youtube',
      webpageUrl: 'https://example.test/watch?v=1',
      thumbnailUrl: 'thumb:rec1',
      duration: 60,
      tags: const [TagRef(id: 't1', name: 'News')],
    );

    await tester.pumpWidget(ProviderScope(
      retry: disableProviderRetry,
      overrides: [
        settingsProvider.overrideWith(() => _Settings()),
        localDTProvider.overrideWith(_LocalDT.new),
        downloadsProvider('rec-1').overrideWith(_TestDownloads.new),
        thumbnailDataProvider('thumb:rec1').overrideWith(_Thumb.new),
        setSeenProvider('rec-1').overrideWith((ref) async {}),
        recordingProvider('rec-1').overrideWith(
          () => _RecordingSpy(
            recording,
            onRefresh: (shouldCommit) async {
              if (shouldCommit == null) {
                forceRefreshCount++;
              } else {
                periodicRefreshCount++;
              }
            },
          ),
        ),
        tagsProvider.overrideWith(
          () => _TagsSpy(
            const TagsState(
              supported: true,
              tags: [
                Tag(id: 't1', name: 'News', recordingCount: 1),
                Tag(id: 't2', name: 'Films', recordingCount: 0),
              ],
            ),
            onAttachTag: (_, _) async => attachCalls++,
            onAttachTagByName: (_, name) async {
              attachByNameCalls++;
              return Tag(id: 't3', name: name, recordingCount: 1);
            },
            onDetachTag: (_, _) {
              detachCalls++;
              return detachCompleter.future;
            },
          ),
        ),
      ],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaDetailsView(id: 'rec-1'),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Slot placement: header Y < tags Y < preview (thumbnail Image) Y.
    final headerRect = tester.getRect(find.text('rec-1: Demo Recording'));
    final tagsFinder = find.byKey(const ValueKey('media_details_tags_section'));
    final tagsRect = tester.getRect(tagsFinder);
    final previewRect = tester.getRect(find.byType(Image));
    expect(tagsRect.top, greaterThanOrEqualTo(headerRect.bottom));
    expect(tagsRect.bottom, lessThanOrEqualTo(previewRect.top));

    // Tags section is NOT inside the header's InkWell.
    final headerInkWell = find.ancestor(
      of: find.text('rec-1: Demo Recording'),
      matching: find.byType(InkWell),
    );
    expect(find.descendant(of: headerInkWell, matching: tagsFinder), findsNothing);

    // InputChip and + Tag ActionChip are rendered.
    expect(find.widgetWithText(InputChip, 'News'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, '+ Tag'), findsOneWidget);

    // Client-side validation blocks invalid tag names before any network call.
    await tester.tap(find.widgetWithText(ActionChip, '+ Tag'));
    await tester.pumpAndSettle();

    final field = find.byType(TextField);
    await tester.enterText(field, '   ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('Tag name cannot be empty'), findsOneWidget);

    await tester.enterText(field, 'a' * 51);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('Tag name must be 50 characters or fewer'), findsOneWidget);

    await tester.enterText(field, '#invalid/tag');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('Use only letters, numbers, spaces, hyphens, and underscores'), findsOneWidget);
    expect(attachCalls, 0);
    expect(attachByNameCalls, 0);

    // Typing an already-attached tag name ('News') must NOT offer 'Create "News"'.
    await tester.enterText(field, 'News');
    await tester.pump();
    expect(find.text('Create "News"'), findsNothing);

    // Close picker via Cancel.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Start detaching 'News' -> while RecordingMutation.tags is pending:
    // (a) chips & + Tag are disabled; (b) 3 s periodic ticks skip starting!
    final initialPeriodic = periodicRefreshCount;
    await tester.tap(find.byTooltip('Remove tag'));
    await tester.pump();
    expect(detachCalls, 1);

    final newsChip = tester.widget<InputChip>(find.widgetWithText(InputChip, 'News'));
    final addChip = tester.widget<ActionChip>(find.widgetWithText(ActionChip, '+ Tag'));
    expect(newsChip.onDeleted, isNull);
    expect(addChip.onPressed, isNull);

    // Advance 6 seconds (> two 3 s periodic ticks) while mutation is pending.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    expect(periodicRefreshCount, initialPeriodic, reason: 'periodic 3 s poll must skip while mutation is pending');

    // Finish tag mutation.
    detachCompleter.complete();
    await tester.pump();

    // On native builds, _toggleSeen updates locally + queues in journal without
    // awaiting a blocking force refresh (so offline toggles complete in < 300 ms).
    await tester.tap(find.byTooltip('Mark this recording as seen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(forceRefreshCount, 0);

    // Explicit Refresh button still runs force: true (shouldCommit == null).
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(forceRefreshCount, 1);
  });

  testWidgets('offline MediaDetailsView keeps tag editing enabled on native with sync hint, disables on Web, and Refresh recovers tagsProvider', (tester) async {
    final rec = RecordingInfo(
      id: 'rec-offline',
      title: 'Offline Recovery Clip',
      tags: const [TagRef(id: 't1', name: 'News')],
    );
    var tagCatalogRefreshes = 0;

    await tester.pumpWidget(
      ProviderScope(
        retry: disableProviderRetry,
        overrides: [
          settingsProvider.overrideWith(() => _Settings()),
          localDTProvider.overrideWith(_LocalDT.new),
          thumbnailDataProvider(rec.thumbnailUrl).overrideWith(_Thumb.new),
          recordingProvider(rec.id).overrideWith(() => _RecordingSpy(rec)),
          downloadsProvider(rec.id).overrideWith(_TestDownloads.new),
          tagsProvider.overrideWith(
            () => _TagsSpy(
              const TagsState(
                supported: true,
                isOffline: true,
                tags: [Tag(id: 't1', name: 'News', recordingCount: 1)],
              ),
              onRefreshFromServer: () async {
                tagCatalogRefreshes++;
              },
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaDetailsView(id: rec.id),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // On native builds, offline keeps tag controls enabled and shows the sync hint.
    expect(tester.widget<ActionChip>(find.widgetWithText(ActionChip, '+ Tag')).onPressed, isNotNull);
    expect(find.text('Offline — tag edits will sync when connected'), findsOneWidget);
    expect(tagCatalogRefreshes, 0);

    // Explicit Refresh button triggers tagsProvider.refreshFromServer().
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tagCatalogRefreshes, 1);

    // On Web builds, offline keeps tag controls disabled with tagsOfflineNotice.
    isProgressJournalWebPlatform = () => true;
    await tester.pumpWidget(
      ProviderScope(
        retry: disableProviderRetry,
        overrides: [
          settingsProvider.overrideWith(() => _Settings()),
          localDTProvider.overrideWith(_LocalDT.new),
          thumbnailDataProvider(rec.thumbnailUrl).overrideWith(_Thumb.new),
          recordingProvider(rec.id).overrideWith(() => _RecordingSpy(rec)),
          downloadsProvider(rec.id).overrideWith(_TestDownloads.new),
          tagsProvider.overrideWith(
            () => _TagsSpy(
              const TagsState(
                supported: true,
                isOffline: true,
                tags: [Tag(id: 't1', name: 'News', recordingCount: 1)],
              ),
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaDetailsView(id: rec.id),
        ),
      ),
    );
    await tester.pump();
    expect(tester.widget<ActionChip>(find.widgetWithText(ActionChip, '+ Tag')).onPressed, isNull);
    expect(find.text('Offline — tag editing requires server connection'), findsOneWidget);
  });

  test('RecordingNotifier.refreshFromServer discards stale periodic response when shouldCommit returns false (AC-10)', () async {
    final root = Directory.systemTemp.createTempSync('poll_guard_test');
    addTearDown(() => root.deleteSync(recursive: true));
    final places = StorePlaces(
      dataDir: p.join(root.path, 'data'),
      mediaDir: p.join(root.path, 'media'),
    );
    places.media().createSync(recursive: true);

    final localWithNewTag = RecordingInfo(
      id: 'r1',
      title: 'Local Updated',
      tags: const [TagRef(id: 't1', name: 'NewTag')],
    );
    final recFile = File(p.join(places.recordings().path, 'r1'))
      ..writeAsStringSync(jsonEncode(localWithNewTag.toJson()));

    final staleServerCompleter = Completer<RecordingInfo>();
    var rawListBuilds = 0;

    final c = createTestProviderContainer(overrides: [
      storePlacesProvider.overrideWith((ref) async => places),
      settingsProvider.overrideWith(
        () => _Settings(
          Settings(
            serverUrl: 'https://server.test',
            token: 'tok',
            dataStorageDirectory: places.dataDir,
            mediaStorageDirectory: places.mediaDir,
          ),
        ),
      ),
      rawMediaListProvider.overrideWith(() => _CountingRawMediaList(() => rawListBuilds++, [localWithNewTag])),
      getRecordingProvider('r1').overrideWith((ref) => staleServerCompleter.future),
    ]);
    addTearDown(c.dispose);
    c.listen(recordingProvider('r1'), (_, _) {});
    c.listen(rawMediaListProvider, (_, _) {});

    await c.read(recordingProvider('r1').future);
    await c.read(rawMediaListProvider.future);
    expect(rawListBuilds, 1);

    // Periodic poll captures epoch before HTTP request starts.
    final mutationNotifier = c.read(recordingMutationProvider.notifier);
    final capturedEpoch = mutationNotifier.mutationEpoch('r1');
    bool shouldCommit() =>
        mutationNotifier.mutationEpoch('r1') == capturedEpoch &&
        !mutationNotifier.isPending('r1');

    final pollFuture = c
        .read(recordingProvider('r1').notifier)
        .refreshFromServer(shouldCommit: shouldCommit);

    // While the periodic HTTP request is in flight, a tag mutation begins (and even finishes).
    expect(mutationNotifier.begin('r1', RecordingMutation.tags), isTrue);
    mutationNotifier.finish('r1');

    // Now the stale server response (without 'NewTag') arrives.
    staleServerCompleter.complete(RecordingInfo(
      id: 'r1',
      title: 'Stale Server Snapshot',
      tags: const [],
    ));
    await pollFuture;
    await Future<void>.delayed(Duration.zero);

    // Disk JSON, recordingProvider('r1'), and rawMediaListProvider are all untouched!
    final diskRec = RecordingInfo.fromJson(
      jsonDecode(recFile.readAsStringSync()) as Map<String, dynamic>,
    );
    expect(diskRec.tags.map((t) => t.name), ['NewTag']);
    expect(c.read(recordingProvider('r1')).requireValue.tags.map((t) => t.name), ['NewTag']);
    expect(rawListBuilds, 1, reason: 'stale periodic poll must not invalidate rawMediaListProvider');
  });
}

class _CountingRawMediaList extends RawMediaListNotifier {
  _CountingRawMediaList(this._onBuild, this._items);
  final void Function() _onBuild;
  final List<RecordingInfo> _items;

  @override
  Future<List<RecordingInfo>> build() async {
    _onBuild();
    return _items;
  }
}
