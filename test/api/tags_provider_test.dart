import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ilovlya/src/api/api_riverpod.dart';
import 'package:ilovlya/src/api/directories_riverpod.dart';
import 'package:ilovlya/src/api/exceptions.dart';
import 'package:ilovlya/src/api/media_list_riverpod.dart';
import 'package:ilovlya/src/api/recording_riverpod.dart';
import 'package:ilovlya/src/api/tags_riverpod.dart';
import 'package:ilovlya/src/model/recording_info.dart';
import 'package:ilovlya/src/model/settings.dart';
import 'package:ilovlya/src/model/tag.dart';
import 'package:ilovlya/src/settings/settings_provider.dart';
import 'package:path/path.dart' as p;

import '../helpers/provider_container.dart';

class _TestSettings extends SettingsNotifier {
  _TestSettings(this._settings);
  final Settings _settings;

  @override
  Future<Settings> build() async => _settings;
}

void main() {
  late Directory root;
  late StorePlaces places;

  setUp(() {
    root = Directory.systemTemp.createTempSync('tags_provider_test');
    places = StorePlaces(
      dataDir: p.join(root.path, 'data'),
      mediaDir: p.join(root.path, 'media'),
    );
    places.media().createSync(recursive: true);
    isTagsWebPlatform = () => false;
    isMediaListWebPlatform = () => false;
  });

  tearDown(() {
    isTagsWebPlatform = () => false;
    isMediaListWebPlatform = () => false;
    root.deleteSync(recursive: true);
  });

  ProviderContainer makeContainer({String token = 'tok'}) => createTestProviderContainer(
        overrides: [
          storePlacesProvider.overrideWith((ref) async => places),
          settingsProvider.overrideWith(
            () => _TestSettings(
              Settings(
                serverUrl: 'https://server.test',
                token: token,
                dataStorageDirectory: places.dataDir,
                mediaStorageDirectory: places.mediaDir,
              ),
            ),
          ),
        ],
      );

  void writeRecording(RecordingInfo rec) {
    File(p.join(places.recordings().path, rec.id)).writeAsStringSync(jsonEncode(rec.toJson()));
  }

  test('loads tags offline from <dataDir>/tags.json wrapper without network access', () async {
    places.tagsFile().writeAsStringSync(jsonEncode({
      'tags': [
        {'id': 't2', 'name': 'News', 'recording_count': 3},
        {'id': 't1', 'name': 'Audiobooks', 'recording_count': 0},
      ],
    }));

    var requests = 0;
    final client = MockClient((req) async {
      requests++;
      throw http.ClientException('offline');
    });

    await http.runWithClient(() async {
      final c = makeContainer();
      addTearDown(c.dispose);
      final state = await c.read(tagsProvider.future);
      expect(requests, 0);
      expect(state.supported, isTrue);
      expect(state.isOffline, isFalse);
      expect(state.tags.map((t) => t.name), ['Audiobooks', 'News']);
      expect(state.tags.first.recordingCount, 0);

      // Refresh while offline sets isOffline=true and preserves cached tags.
      await c.read(tagsProvider.notifier).refreshFromServer();
      final afterRefresh = c.read(tagsProvider).requireValue;
      expect(requests, 1);
      expect(afterRefresh.isOffline, isTrue);
      expect(afterRefresh.supported, isTrue);
      expect(afterRefresh.tags.map((t) => t.name), ['Audiobooks', 'News']);
    }, () => client);
  });

  test('refreshFromServer writes {"tags":[...]} atomically and degrades on 404', () async {
    var status = 200;
    final client = MockClient((req) async {
      if (req.url.path == '/api/tags') {
        if (status == 404) return http.Response('{"message":"not found"}', 404);
        return http.Response(
          jsonEncode([
            {'id': 't1', 'name': 'Кино', 'recording_count': 1},
            {'id': 't2', 'name': 'News', 'recording_count': 0},
          ]),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('', 404);
    });

    await http.runWithClient(() async {
      final c = makeContainer();
      addTearDown(c.dispose);
      await c.read(tagsProvider.future);
      await c.read(tagsProvider.notifier).refreshFromServer();

      final saved = jsonDecode(places.tagsFile().readAsStringSync()) as Map<String, dynamic>;
      expect(saved.containsKey('tags'), isTrue);
      expect((saved['tags'] as List).length, 2);
      expect(c.read(tagsProvider).requireValue.supported, isTrue);

      status = 404;
      await c.read(tagsProvider.notifier).refreshFromServer();
      final degraded = c.read(tagsProvider).requireValue;
      expect(degraded.supported, isFalse);
      expect(degraded.isOffline, isFalse);
    }, () => client);
  });

  test('renameTag, deleteTag, and deleteTagsBatch sync tags.json, rawMediaListProvider, recordingProvider, and disk files', () async {
    writeRecording(RecordingInfo(
      id: 'r1',
      title: 'Clip 1',
      tags: const [
        TagRef(id: 't1', name: 'News'),
        TagRef(id: 't2', name: 'Films'),
      ],
    ));
    writeRecording(RecordingInfo(
      id: 'r2',
      title: 'Clip 2',
      tags: const [
        TagRef(id: 't2', name: 'Films'),
        TagRef(id: 't3', name: 'Music'),
      ],
    ));
    places.tagsFile().writeAsStringSync(jsonEncode({
      'tags': [
        {'id': 't1', 'name': 'News', 'recording_count': 1},
        {'id': 't2', 'name': 'Films', 'recording_count': 2},
        {'id': 't3', 'name': 'Music', 'recording_count': 1},
      ],
    }));

    final client = MockClient((req) async {
      return switch ((req.method, req.url.path)) {
        ('PUT', '/api/tags/t1') => http.Response(
            jsonEncode({'id': 't1', 'name': 'Breaking', 'recording_count': 1}),
            200,
          ),
        ('DELETE', '/api/tags/t1') => http.Response('', 200),
        ('POST', '/api/tags/batch-delete') => http.Response(
            jsonEncode({'deleted_ids': ['t2', 't3']}),
            200,
          ),
        ('DELETE', '/api/recordings/r1/tags/t2') => http.Response('', 200),
        _ => http.Response('', 404),
      };
    });

    await http.runWithClient(() async {
      final c = makeContainer();
      addTearDown(c.dispose);
      c.listen(rawMediaListProvider, (_, _) {});
      c.listen(recordingProvider('r1'), (_, _) {});
      await c.read(tagsProvider.future);
      await c.read(rawMediaListProvider.future);
      await c.read(recordingProvider('r1').future);

      // Select t1 in session filter to verify deletion cleans selectedTagIds.
      c.read(mediaListFilterProvider.notifier).toggleTag('t1');
      expect(c.read(mediaListFilterProvider).selectedTagIds, {'t1'});

      // Rename t1 -> Breaking.
      await c.read(tagsProvider.notifier).renameTag('t1', 'Breaking');
      expect(c.read(tagsProvider).requireValue.tags.firstWhere((t) => t.id == 't1').name, 'Breaking');
      expect(c.read(recordingProvider('r1')).requireValue.tags.map((t) => t.name), ['Breaking', 'Films']);
      expect(
        c.read(rawMediaListProvider).requireValue.firstWhere((r) => r.id == 'r1').tags.map((t) => t.name),
        ['Breaking', 'Films'],
      );
      final diskR1 = RecordingInfo.fromJson(
        jsonDecode(File(p.join(places.recordings().path, 'r1')).readAsStringSync()) as Map<String, dynamic>,
      );
      expect(diskR1.tags.map((t) => t.name), ['Breaking', 'Films']);

      // Detach t2 from r1 keeps t2 in catalog with decremented count.
      await c.read(tagsProvider.notifier).detachTag('r1', 't2');
      expect(c.read(recordingProvider('r1')).requireValue.tags.map((t) => t.id), ['t1']);
      expect(c.read(tagsProvider).requireValue.tags.firstWhere((t) => t.id == 't2').recordingCount, 1);

      // Delete t1 clears it from filter, catalog, raw list, recordingProvider, and disk.
      await c.read(tagsProvider.notifier).deleteTag('t1');
      expect(c.read(mediaListFilterProvider).selectedTagIds, isEmpty);
      expect(c.read(tagsProvider).requireValue.tags.any((t) => t.id == 't1'), isFalse);
      expect(c.read(recordingProvider('r1')).requireValue.tags, isEmpty);
      final diskR1AfterDelete = RecordingInfo.fromJson(
        jsonDecode(File(p.join(places.recordings().path, 'r1')).readAsStringSync()) as Map<String, dynamic>,
      );
      expect(diskR1AfterDelete.tags, isEmpty);

      // Batch delete t2 and t3 removes them from r2 on disk and in memory.
      final deleted = await c.read(tagsProvider.notifier).deleteTagsBatch(['t2', 't3']);
      expect(deleted, ['t2', 't3']);
      expect(c.read(tagsProvider).requireValue.tags, isEmpty);
      expect(c.read(rawMediaListProvider).requireValue.firstWhere((r) => r.id == 'r2').tags, isEmpty);
      final diskR2 = RecordingInfo.fromJson(
        jsonDecode(File(p.join(places.recordings().path, 'r2')).readAsStringSync()) as Map<String, dynamic>,
      );
      expect(diskR2.tags, isEmpty);
    }, () => client);
  });

  test('refreshFromServer called before build completes preserves disk-cached tags when offline', () async {
    places.tagsFile().writeAsStringSync(jsonEncode({
      'tags': [
        {'id': 't1', 'name': 'CachedTag', 'recording_count': 2},
      ],
    }));

    final client = MockClient((req) async => throw http.ClientException('offline'));
    await http.runWithClient(() async {
      final c = makeContainer();
      addTearDown(c.dispose);
      c.listen(tagsProvider, (_, _) {});

      // Invoke refreshFromServer immediately without awaiting tagsProvider.future first.
      await c.read(tagsProvider.notifier).refreshFromServer();

      final state = c.read(tagsProvider).requireValue;
      expect(state.isOffline, isTrue);
      expect(state.supported, isTrue);
      expect(state.tags.map((t) => t.name), ['CachedTag']);
    }, () => client);
  });

  test('native offline rawMediaListProvider.refreshFromServer marks tagsProvider offline while preserving cached tags', () async {
    places.tagsFile().writeAsStringSync(jsonEncode({
      'tags': [
        {'id': 't1', 'name': 'News', 'recording_count': 1},
      ],
    }));
    writeRecording(RecordingInfo(id: 'r1', title: 'Clip 1', tags: const [TagRef(id: 't1', name: 'News')]));

    final c = createTestProviderContainer(overrides: [
      storePlacesProvider.overrideWith((ref) async => places),
      settingsProvider.overrideWith(
        () => _TestSettings(
          Settings(
            serverUrl: 'https://server.test',
            token: 'tok',
            dataStorageDirectory: places.dataDir,
            mediaStorageDirectory: places.mediaDir,
          ),
        ),
      ),
      listRecordingsProvider(0, MediaListNotifier.limit).overrideWith(
        (ref) async => throw http.ClientException('network unreachable'),
      ),
    ]);
    addTearDown(c.dispose);
    c.listen(tagsProvider, (_, _) {});
    c.listen(rawMediaListProvider, (_, _) {});
    await c.read(tagsProvider.future);
    await c.read(rawMediaListProvider.future);
    expect(c.read(tagsProvider).requireValue.isOffline, isFalse);

    await c.read(rawMediaListProvider.notifier).refreshFromServer();

    final tagsState = c.read(tagsProvider).requireValue;
    expect(tagsState.isOffline, isTrue);
    expect(tagsState.supported, isTrue);
    expect(tagsState.tags.map((t) => t.name), ['News']);
  });

  test('mutation network error marks offline; 404 marks unsupported only on collection endpoints', () async {
    places.tagsFile().writeAsStringSync(jsonEncode({
      'tags': [
        {'id': 't1', 'name': 'News', 'recording_count': 0},
      ],
    }));

    var mode = 'delete_404';
    final client = MockClient((req) async {
      if (mode == 'delete_404' && req.method == 'DELETE' && req.url.path == '/api/tags/t1') {
        return http.Response('{"message":"not found"}', 404);
      }
      if (mode == 'offline') {
        throw http.ClientException('connection reset');
      }
      if (mode == 'create_404' && req.method == 'POST' && req.url.path == '/api/tags') {
        return http.Response('{"message":"not found"}', 404);
      }
      return http.Response('', 500);
    });

    await http.runWithClient(() async {
      final c = makeContainer();
      addTearDown(c.dispose);
      c.listen(tagsProvider, (_, _) {});
      await c.read(tagsProvider.future);

      // 404 on /api/tags/{id} means missing entity, NOT unsupported server.
      await expectLater(
        c.read(tagsProvider.notifier).deleteTag('t1'),
        throwsA(isA<HttpStatusError>().having((e) => e.isNotFound, 'isNotFound', isTrue)),
      );
      expect(c.read(tagsProvider).requireValue.supported, isTrue);
      expect(c.read(tagsProvider).requireValue.isOffline, isFalse);

      // Network error during mutation marks offline before rethrowing.
      mode = 'offline';
      await expectLater(
        c.read(tagsProvider.notifier).createTag('Music'),
        throwsA(isA<http.ClientException>()),
      );
      expect(c.read(tagsProvider).requireValue.isOffline, isTrue);
      expect(c.read(tagsProvider).requireValue.supported, isTrue);

      // 404 on collection POST /api/tags marks supported=false.
      mode = 'create_404';
      await expectLater(
        c.read(tagsProvider.notifier).createTag('Music'),
        throwsA(isA<HttpStatusError>().having((e) => e.isNotFound, 'isNotFound', isTrue)),
      );
      expect(c.read(tagsProvider).requireValue.supported, isFalse);
      expect(c.read(tagsProvider).requireValue.isOffline, isFalse);
    }, () => client);
  });

  test('stale catalog refresh started before deleteTag does not resurrect deleted tag', () async {
    places.tagsFile().writeAsStringSync(jsonEncode({
      'tags': [
        {'id': 't1', 'name': 'News', 'recording_count': 0},
      ],
    }));

    final getStarted = Completer<void>();
    final releaseGet = Completer<http.Response>();
    final client = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/api/recordings/sync') {
        return http.Response('', 404);
      }
      if (req.method == 'GET' && req.url.path == '/api/tags') {
        if (!getStarted.isCompleted) getStarted.complete();
        return releaseGet.future;
      }
      if (req.method == 'DELETE' && req.url.path == '/api/tags/t1') {
        return http.Response('', 200);
      }
      return http.Response('', 500);
    });

    await http.runWithClient(() async {
      final c = makeContainer();
      addTearDown(c.dispose);
      c.listen(tagsProvider, (_, _) {});
      await c.read(tagsProvider.future);

      final refreshFuture = c.read(tagsProvider.notifier).refreshFromServer();
      await getStarted.future;

      await c.read(tagsProvider.notifier).deleteTag('t1');
      expect(c.read(tagsProvider).requireValue.tags, isEmpty);

      // Stale GET response containing deleted tag t1 arrives afterward.
      releaseGet.complete(http.Response(
        jsonEncode([
          {'id': 't1', 'name': 'News', 'recording_count': 0},
        ]),
        200,
      ));
      await refreshFuture;

      expect(c.read(tagsProvider).requireValue.tags, isEmpty);
      final disk = jsonDecode(places.tagsFile().readAsStringSync()) as Map<String, dynamic>;
      expect(disk['tags'], isEmpty);
    }, () => client);
  });

  test('renameTag response arriving after deleteTag does not resurrect deleted tag', () async {
    places.tagsFile().writeAsStringSync(jsonEncode({
      'tags': [
        {'id': 't1', 'name': 'News', 'recording_count': 0},
      ],
    }));

    final renameStarted = Completer<void>();
    final releaseRename = Completer<http.Response>();
    final client = MockClient((req) async {
      if (req.method == 'PUT' && req.url.path == '/api/tags/t1') {
        if (!renameStarted.isCompleted) renameStarted.complete();
        return releaseRename.future;
      }
      if (req.method == 'DELETE' && req.url.path == '/api/tags/t1') {
        return http.Response('', 200);
      }
      return http.Response('', 500);
    });

    await http.runWithClient(() async {
      final c = makeContainer();
      addTearDown(c.dispose);
      c.listen(tagsProvider, (_, _) {});
      await c.read(tagsProvider.future);

      final renameFuture = c.read(tagsProvider.notifier).renameTag('t1', 'Renamed');
      await renameStarted.future;

      await c.read(tagsProvider.notifier).deleteTag('t1');
      expect(c.read(tagsProvider).requireValue.tags, isEmpty);

      releaseRename.complete(http.Response(
        jsonEncode({'id': 't1', 'name': 'Renamed', 'recording_count': 0}),
        200,
      ));
      await renameFuture;

      expect(c.read(tagsProvider).requireValue.tags, isEmpty);
    }, () => client);
  });

  test('stale rawMediaListProvider.refreshFromServer does not overwrite completed attachTag', () async {
    places.tagsFile().writeAsStringSync(jsonEncode({
      'tags': [
        {'id': 't1', 'name': 'News', 'recording_count': 0},
      ],
    }));
    writeRecording(RecordingInfo(id: 'r1', title: 'Clip 1', tags: const []));

    final listStarted = Completer<void>();
    final releaseList = Completer<List<RecordingInfo>>();
    final client = MockClient((req) async {
      if (req.method == 'PUT' && req.url.path == '/api/recordings/r1/tags/t1') {
        return http.Response('', 200);
      }
      if (req.method == 'GET' && req.url.path == '/api/recordings/sync') {
        return http.Response('', 404);
      }
      if (req.method == 'GET' && req.url.path == '/api/tags') {
        return http.Response(
          jsonEncode([
            {'id': 't1', 'name': 'News', 'recording_count': 1},
          ]),
          200,
        );
      }
      return http.Response('', 500);
    });

    await http.runWithClient(() async {
      final c = createTestProviderContainer(overrides: [
        storePlacesProvider.overrideWith((ref) async => places),
        settingsProvider.overrideWith(
          () => _TestSettings(
            Settings(
              serverUrl: 'https://server.test',
              token: 'tok',
              dataStorageDirectory: places.dataDir,
              mediaStorageDirectory: places.mediaDir,
            ),
          ),
        ),
        listRecordingsProvider(0, MediaListNotifier.limit).overrideWith((ref) {
          if (!listStarted.isCompleted) listStarted.complete();
          return releaseList.future;
        }),
      ]);
      addTearDown(c.dispose);
      c.listen(tagsProvider, (_, _) {});
      c.listen(rawMediaListProvider, (_, _) {});
      await c.read(tagsProvider.future);
      await c.read(rawMediaListProvider.future);

      final listRefresh = c.read(rawMediaListProvider.notifier).refreshFromServer();
      await listStarted.future;

      await c.read(tagsProvider.notifier).attachTag('r1', const Tag(id: 't1', name: 'News', recordingCount: 0));
      expect(c.read(rawMediaListProvider).requireValue.single.tags.map((t) => t.id), ['t1']);

      // Stale list response without t1 arrives after attachTag completed.
      releaseList.complete([RecordingInfo(id: 'r1', title: 'Clip 1', tags: const [])]);
      await listRefresh;

      expect(c.read(rawMediaListProvider).requireValue.single.tags.map((t) => t.id), ['t1']);
      final diskR1 = RecordingInfo.fromJson(
        jsonDecode(File(p.join(places.recordings().path, 'r1')).readAsStringSync()) as Map<String, dynamic>,
      );
      expect(diskR1.tags.map((t) => t.id), ['t1']);
    }, () => client);
  });

  test('disk cache write failure after HTTP 200 keeps catalog online and completes in-memory delete reconciliation', () async {
    // Make tags.json path an unwritable directory so writeLocalJson throws FileSystemException.
    Directory(places.tagsFile().path).createSync(recursive: true);
    writeRecording(RecordingInfo(id: 'r1', title: 'Clip 1', tags: const [TagRef(id: 't1', name: 'News')]));

    final client = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/api/recordings/sync') {
        return http.Response('', 404);
      }
      if (req.method == 'GET' && req.url.path == '/api/tags') {
        return http.Response(
          jsonEncode([
            {'id': 't1', 'name': 'News', 'recording_count': 1},
          ]),
          200,
        );
      }
      if (req.method == 'DELETE' && req.url.path == '/api/tags/t1') {
        return http.Response('', 200);
      }
      return http.Response('', 500);
    });

    await http.runWithClient(() async {
      final c = makeContainer();
      addTearDown(c.dispose);
      c.listen(tagsProvider, (_, _) {});
      c.listen(rawMediaListProvider, (_, _) {});
      await c.read(tagsProvider.future);
      await c.read(rawMediaListProvider.future);

      await c.read(tagsProvider.notifier).refreshFromServer();
      final afterRefresh = c.read(tagsProvider).requireValue;
      expect(afterRefresh.isOffline, isFalse);
      expect(afterRefresh.tags.map((t) => t.id), ['t1']);

      await c.read(tagsProvider.notifier).deleteTag('t1');
      expect(c.read(tagsProvider).requireValue.tags, isEmpty);
      expect(c.read(rawMediaListProvider).requireValue.single.tags, isEmpty);
    }, () => client);
  });
}
