import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ilovlya/src/api/api_riverpod.dart';
import 'package:ilovlya/src/api/directories_riverpod.dart';
import 'package:ilovlya/src/api/media_list_riverpod.dart';
import 'package:ilovlya/src/api/tags_riverpod.dart';
import 'package:ilovlya/src/model/recording_info.dart';
import 'package:ilovlya/src/model/settings.dart';
import 'package:ilovlya/src/model/tag.dart';
import 'package:ilovlya/src/settings/settings_provider.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/provider_container.dart';

class _MutableSettings extends SettingsNotifier {
  _MutableSettings(this._initial);
  final Settings _initial;

  @override
  Future<Settings> build() async => _initial;

  @override
  Future<void> save() async {}
}

void main() {
  tearDown(() {
    isMediaListWebPlatform = () => false;
    isTagsWebPlatform = () => false;
    onMediaListDiskRead = null;
  });

  group('filterAndSortRecordings (AC-8)', () {
    final tNews = const TagRef(id: 't-news', name: 'News');
    final tFilms = const TagRef(id: 't-films', name: 'Кино');
    final tMusic = const TagRef(id: 't-music', name: 'Music');

    final recordings = [
      RecordingInfo(
        id: 'r1',
        title: 'Morning Bulletin',
        uploader: 'Channel One',
        extractor: 'youtube',
        mediaKind: 'video',
        hasFile: true,
        hasLocalFile: true,
        createdAt: DateTime.utc(2026, 1, 10),
        updatedAt: DateTime.utc(2026, 1, 15),
        tags: [tNews],
      ),
      RecordingInfo(
        id: 'r2',
        title: 'Classic Cinema Review',
        uploader: 'Critic',
        extractor: 'Telegram',
        mediaKind: 'audio',
        hasFile: true,
        hasLocalFile: false,
        createdAt: DateTime.utc(2026, 1, 12),
        updatedAt: DateTime.utc(2026, 1, 12),
        tags: [tFilms],
      ),
      RecordingInfo(
        id: 'r3',
        title: 'Acoustic Session',
        uploader: 'Band',
        extractor: 'youtube',
        mediaKind: 'audio',
        hasFile: false,
        hasLocalFile: false,
        seenAt: DateTime.utc(2026, 1, 13),
        createdAt: DateTime.utc(2026, 1, 11),
        updatedAt: DateTime.utc(2026, 1, 20),
        tags: [tMusic],
      ),
      RecordingInfo(
        id: 'r4',
        title: 'Untagged Clip',
        uploader: 'User',
        extractor: 'vimeo',
        mediaKind: 'video',
        hasFile: true,
        hasLocalFile: true,
        hiddenAt: DateTime.utc(2026, 1, 14),
        createdAt: DateTime.utc(2026, 1, 14),
        updatedAt: DateTime.utc(2026, 1, 14),
        tags: const [],
      ),
      RecordingInfo(
        id: 'r5',
        title: 'Untagged Visible Audio',
        uploader: 'Podcast Host',
        extractor: 'telegram',
        mediaKind: 'audio',
        hasFile: false,
        hasLocalFile: true,
        createdAt: DateTime.utc(2026, 1, 9),
        updatedAt: DateTime.utc(2026, 1, 9),
        tags: const [],
      ),
    ];

    test('combines selected user tags with OR and distinct facets with AND', () {
      final result = filterAndSortRecordings(
        recordings: recordings,
        showSeen: true,
        showHidden: false,
        withServerFile: true,
        withLocalFile: false,
        sortBy: 'created_at',
        filter: const MediaListFilter(
          selectedTagIds: {'t-news', 't-films'},
        ),
      );
      expect(result.map((r) => r.id), ['r2', 'r1']);

      // Narrow with mediaKind == audio (AND across facets).
      final audioTagged = filterAndSortRecordings(
        recordings: recordings,
        showSeen: true,
        showHidden: false,
        withServerFile: true,
        withLocalFile: false,
        sortBy: 'created_at',
        filter: const MediaListFilter(
          selectedTagIds: {'t-news', 't-films'},
          mediaKind: 'audio',
        ),
      );
      expect(audioTagged.map((r) => r.id), ['r2']);

      // Case-insensitive extractor filter.
      final telegramAudio = filterAndSortRecordings(
        recordings: recordings,
        showSeen: true,
        showHidden: true,
        withServerFile: false,
        withLocalFile: false,
        sortBy: 'created_at',
        filter: const MediaListFilter(extractor: 'TELEGRAM', mediaKind: 'audio'),
      );
      expect(telegramAudio.map((r) => r.id), ['r2', 'r5']);
    });

    test('enforces withServerFile on both native and Web', () {
      for (final web in [false, true]) {
        final result = filterAndSortRecordings(
          recordings: recordings,
          showSeen: true,
          showHidden: true,
          withServerFile: true,
          withLocalFile: false,
          sortBy: 'created_at',
          filter: const MediaListFilter(),
          isWeb: web,
        );
        expect(result.every((r) => r.hasFile), isTrue, reason: 'isWeb=$web');
        expect(result.map((r) => r.id), ['r4', 'r2', 'r1']);
      }
    });

    test('untaggedOnly matches iff recording.tags.isEmpty and is mutually exclusive with selectedTagIds', () {
      final container = createTestProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(mediaListFilterProvider.notifier);

      notifier.toggleTag('t-news');
      expect(container.read(mediaListFilterProvider).selectedTagIds, {'t-news'});
      expect(container.read(mediaListFilterProvider).untaggedOnly, isFalse);

      notifier.toggleUntagged();
      expect(container.read(mediaListFilterProvider).untaggedOnly, isTrue);
      expect(container.read(mediaListFilterProvider).selectedTagIds, isEmpty);

      notifier.toggleTag('t-films');
      expect(container.read(mediaListFilterProvider).selectedTagIds, {'t-films'});
      expect(container.read(mediaListFilterProvider).untaggedOnly, isFalse);

      final untagged = filterAndSortRecordings(
        recordings: recordings,
        showSeen: true,
        showHidden: true,
        withServerFile: false,
        withLocalFile: false,
        sortBy: 'created_at',
        filter: const MediaListFilter(untaggedOnly: true),
      );
      expect(untagged.map((r) => r.id), ['r4', 'r5']);
    });

    test('fuzzy search matches Cyrillic and Latin tag names as well as metadata', () {
      final cyrillicMatch = filterAndSortRecordings(
        recordings: recordings,
        showSeen: true,
        showHidden: true,
        withServerFile: false,
        withLocalFile: false,
        sortBy: 'created_at',
        filter: const MediaListFilter(searchPhrase: 'Кино'),
      );
      expect(cyrillicMatch.map((r) => r.id), contains('r2'));

      final latinMatch = filterAndSortRecordings(
        recordings: recordings,
        showSeen: true,
        showHidden: true,
        withServerFile: false,
        withLocalFile: false,
        sortBy: 'created_at',
        filter: const MediaListFilter(searchPhrase: 'Music'),
      );
      expect(latinMatch.map((r) => r.id), contains('r3'));
    });

    test('sorts by created_at or updated_at descending', () {
      final byUpdated = filterAndSortRecordings(
        recordings: recordings,
        showSeen: true,
        showHidden: true,
        withServerFile: false,
        withLocalFile: false,
        sortBy: 'updated_at',
        filter: const MediaListFilter(),
      );
      expect(byUpdated.first.id, 'r3');
      expect(byUpdated[1].id, 'r1');
    });
  });

  group('Persistence split (AC-8)', () {
    test('showSeen, showHidden, sortBy persist in SharedPreferences while session filters reset', () async {
      SharedPreferences.setMockInitialValues({});
      final root = Directory.systemTemp.createTempSync('persistence_split');
      addTearDown(() => root.deleteSync(recursive: true));
      final dataDir = p.join(root.path, 'data');
      final mediaDir = p.join(root.path, 'media');
      Directory(dataDir).createSync(recursive: true);
      Directory(mediaDir).createSync(recursive: true);

      // Simulate persisted settings + active session filters in first app session.
      final c1 = createTestProviderContainer(overrides: [
        settingsProvider.overrideWith(() => _PersistedTestSettings(dataDir, mediaDir)),
      ]);
      await c1.read(settingsProvider.future);
      c1.read(settingsProvider.notifier).toggleShowSeen();
      c1.read(settingsProvider.notifier).toggleShowHidden();
      c1.read(settingsProvider.notifier).updateSortBy('updated_at');
      await c1.read(settingsProvider.notifier).save();

      c1.read(mediaListFilterProvider.notifier)
        ..toggleTag('t-1')
        ..setExtractor('youtube')
        ..setMediaKind('video')
        ..setSearchPhrase('hello');
      expect(c1.read(mediaListFilterProvider).hasActiveSessionFilters, isTrue);
      c1.dispose();

      // Fresh ProviderContainer simulates app restart.
      final c2 = createTestProviderContainer(overrides: [
        settingsProvider.overrideWith(() => _PersistedTestSettings(dataDir, mediaDir)),
      ]);
      addTearDown(c2.dispose);
      final reloaded = await c2.read(settingsProvider.future);
      expect(reloaded.showSeen, isTrue);
      expect(reloaded.showHidden, isTrue);
      expect(reloaded.sortBy, 'updated_at');

      final reloadedFilter = c2.read(mediaListFilterProvider);
      expect(reloadedFilter.selectedTagIds, isEmpty);
      expect(reloadedFilter.untaggedOnly, isFalse);
      expect(reloadedFilter.extractor, isNull);
      expect(reloadedFilter.mediaKind, isNull);
      expect(reloadedFilter.searchPhrase, '');
    });
  });

  group('Decoupled RawMediaListNotifier cache performance and invalidation (AC-9)', () {
    test('native: 200 recordings -> 0 additional disk reads across filter toggles and 10 search updates', () async {
      final root = Directory.systemTemp.createTempSync('cache_perf_native');
      addTearDown(() => root.deleteSync(recursive: true));
      final places = StorePlaces(
        dataDir: p.join(root.path, 'data'),
        mediaDir: p.join(root.path, 'media'),
      );
      places.media().createSync(recursive: true);

      for (var i = 0; i < 200; i++) {
        final rec = RecordingInfo(
          id: 'rec-$i',
          title: 'Recording $i ${i % 2 == 0 ? "News" : "Podcast"}',
          extractor: i % 2 == 0 ? 'youtube' : 'telegram',
          mediaKind: i % 3 == 0 ? 'audio' : 'video',
          hasFile: i % 4 == 0,
          createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
          tags: i % 5 == 0 ? const [] : [TagRef(id: 'tag-${i % 3}', name: 'Tag${i % 3}')],
        );
        File(p.join(places.recordings().path, rec.id)).writeAsStringSync(jsonEncode(rec.toJson()));
      }

      var diskReads = 0;
      onMediaListDiskRead = () => diskReads++;
      isMediaListWebPlatform = () => false;

      final c = createTestProviderContainer(overrides: [
        storePlacesProvider.overrideWith((ref) async => places),
        settingsProvider.overrideWith(
          () => _MutableSettings(
            Settings(dataStorageDirectory: places.dataDir, mediaStorageDirectory: places.mediaDir),
          ),
        ),
      ]);
      addTearDown(c.dispose);
      c.listen(mediaListProvider, (_, _) {});

      final initial = await c.read(mediaListProvider.future);
      expect(initial, hasLength(200));
      expect(diskReads, 1);

      // Toggle every filter facet and type 10 search updates.
      c.read(mediaListFilterProvider.notifier).toggleTag('tag-1');
      await c.read(mediaListProvider.future);
      c.read(mediaListFilterProvider.notifier).toggleUntagged();
      await c.read(mediaListProvider.future);
      c.read(mediaListFilterProvider.notifier).toggleUntagged();
      c.read(mediaListFilterProvider.notifier).setMediaKind('audio');
      await c.read(mediaListProvider.future);
      c.read(mediaListFilterProvider.notifier).setExtractor('youtube');
      await c.read(mediaListProvider.future);
      c.read(settingsProvider.notifier).toggleShowSeen();
      await c.read(mediaListProvider.future);
      c.read(settingsProvider.notifier).toggleWithServerFile();
      await c.read(mediaListProvider.future);

      for (var i = 0; i < 10; i++) {
        c.read(mediaListFilterProvider.notifier).setSearchPhrase('Recording $i');
        await c.read(mediaListProvider.future);
      }

      expect(diskReads, 1, reason: '0 additional disk reads on filter toggles and 10 search updates');

      // Invalidate rawMediaListProvider after a local download finishes and a new recording arrives.
      File(p.join(places.mediaDir, 'rec-0.mp4')).writeAsBytesSync([1, 2, 3]);
      final rec0 = RecordingInfo(
        id: 'rec-0',
        title: 'Recording 0 News',
        extractor: 'youtube',
        mediaKind: 'audio',
        hasFile: true,
        files: ['rec-0.mp4'],
      );
      File(p.join(places.recordings().path, 'rec-0')).writeAsStringSync(jsonEncode(rec0.toJson()));
      final added = RecordingInfo(
        id: 'rec-new',
        title: 'Newly Added',
        extractor: 'youtube',
        mediaKind: 'video',
        hasFile: true,
      );
      File(p.join(places.recordings().path, 'rec-new')).writeAsStringSync(jsonEncode(added.toJson()));

      c.read(mediaListFilterProvider.notifier).resetSessionFilters();
      c.read(settingsProvider.notifier).toggleWithServerFile(); // back to false
      c.invalidate(rawMediaListProvider);
      final afterInvalidate = await c.read(mediaListProvider.future);
      expect(diskReads, 2);
      expect(afterInvalidate.firstWhere((r) => r.id == 'rec-0').hasLocalFile, isTrue);
      expect(afterInvalidate.any((r) => r.id == 'rec-new'), isTrue);
    });

    test('web: 200 recordings -> 0 extra HTTP requests on filter/search, and refreshFromServer() re-fetches', () async {
      isMediaListWebPlatform = () => true;
      isTagsWebPlatform = () => true;

      var serverRecordings = [
        for (var i = 0; i < 200; i++)
          RecordingInfo(
            id: 'web-$i',
            title: 'Web Recording $i',
            extractor: i % 2 == 0 ? 'youtube' : 'telegram',
            mediaKind: i % 2 == 0 ? 'video' : 'audio',
            hasFile: i < 50,
            tags: i % 4 == 0 ? [const TagRef(id: 't1', name: 'News')] : const [],
          ),
      ];

      var listCalls = 0;
      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        final c = createTestProviderContainer(overrides: [
          settingsProvider.overrideWith(
            () => _MutableSettings(Settings(serverUrl: 'https://server.test', token: 'tok')),
          ),
          listRecordingsProvider(0, MediaListNotifier.limit).overrideWith((ref) async {
            listCalls++;
            return serverRecordings;
          }),
        ]);
        addTearDown(c.dispose);
        c.listen(mediaListProvider, (_, _) {});

        final initial = await c.read(mediaListProvider.future);
        expect(initial, hasLength(200));
        expect(listCalls, 1);

        // Toggle withServerFile (enforced on Web!) and other facets + 10 searches.
        c.read(settingsProvider.notifier).toggleWithServerFile();
        final onlyWithFile = await c.read(mediaListProvider.future);
        expect(onlyWithFile, hasLength(50));

        c.read(mediaListFilterProvider.notifier).toggleTag('t1');
        await c.read(mediaListProvider.future);
        c.read(mediaListFilterProvider.notifier).setMediaKind('video');
        await c.read(mediaListProvider.future);
        c.read(mediaListFilterProvider.notifier).setExtractor('youtube');
        await c.read(mediaListProvider.future);
        for (var i = 0; i < 10; i++) {
          c.read(mediaListFilterProvider.notifier).setSearchPhrase('Web Recording $i');
          await c.read(mediaListProvider.future);
        }
        expect(listCalls, 1, reason: '0 additional GET /api/recordings requests on Web filter/search');

        // Explicit Web refreshFromServer() must fetch from server and update cache.
        c.read(mediaListFilterProvider.notifier).resetSessionFilters();
        c.read(settingsProvider.notifier).toggleWithServerFile(); // false
        serverRecordings = [
          ...serverRecordings,
          RecordingInfo(id: 'web-200', title: 'Fresh Web Recording'),
        ];
        await c.read(mediaListProvider.notifier).refreshFromServer();
        final refreshed = await c.read(mediaListProvider.future);
        expect(listCalls, 2);
        expect(refreshed, hasLength(201));
        expect(refreshed.any((r) => r.id == 'web-200'), isTrue);
      }, () => client);
    });
  });
}

/// Uses real SharedPreferences persistence without calling path_provider.
class _PersistedTestSettings extends SettingsNotifier {
  _PersistedTestSettings(this._dataDir, this._mediaDir);
  final String _dataDir;
  final String _mediaDir;

  @override
  Future<Settings> build() async {
    final prefs = await SharedPreferences.getInstance();
    return Settings(
      sortBy: prefs.getString('sort_by') ?? 'created_at',
      showHidden: prefs.getBool('show_hidden') ?? false,
      showSeen: prefs.getBool('show_seen') ?? false,
      withServerFile: prefs.getBool('with_server_file') ?? false,
      withLocalFile: prefs.getBool('with_local_file') ?? false,
      dataStorageDirectory: _dataDir,
      mediaStorageDirectory: _mediaDir,
    );
  }
}
