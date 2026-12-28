import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ilovlya/src/api/directories_riverpod.dart';
import 'package:ilovlya/src/api/downloads_riverpod.dart';
import 'package:ilovlya/src/api/exceptions.dart';
import 'package:ilovlya/src/api/housekeeper_riverpod.dart';
import 'package:ilovlya/src/api/local_download_task_riverpod.dart';
import 'package:ilovlya/src/api/media_list_riverpod.dart';
import 'package:ilovlya/src/api/media_sync_api.dart';
import 'package:ilovlya/src/api/media_sync_store.dart';
import 'package:ilovlya/src/api/recording_riverpod.dart';
import 'package:ilovlya/src/api/server_access_riverpod.dart';
import 'package:ilovlya/src/api/tags_riverpod.dart';
import 'package:ilovlya/src/model/download.dart';
import 'package:ilovlya/src/model/format.dart';
import 'package:ilovlya/src/model/local_download.dart';
import 'package:ilovlya/src/model/recording_info.dart';
import 'package:ilovlya/src/model/settings.dart';
import 'package:ilovlya/src/model/tag.dart';
import 'package:ilovlya/src/playback_download/playback_downloads.dart';
import 'package:ilovlya/src/settings/settings_provider.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/provider_container.dart';

class _TestSettings extends SettingsNotifier {
  _TestSettings(this._initial);
  final Settings _initial;

  @override
  Future<Settings> build() async => _initial;

  @override
  Future<void> save() async {}
}

class _TestLocalDT extends LocalDTNotifier {
  @override
  Map<String, LocalDownloadTask> build() => {};
}

class _NoopPlaybackDownloads extends PlaybackDownloads {
  @override
  Future<void> discard(String downloadId) async {}

  @override
  Future<void> discardFile(String filename) async {}

  @override
  Future<void> stopAll() async {}
}

RecordingInfo _rec(
  String id, {
  String title = '',
  bool hasFile = false,
  List<String> files = const [],
  List<String> downloads = const [],
  List<Format>? formats,
  List<TagRef> tags = const [],
  DateTime? createdAt,
  DateTime? updatedAt,
  DateTime? seenAt,
  String thumbnailUrl = '',
}) =>
    RecordingInfo(
      id: id,
      title: title.isEmpty ? 'Title $id' : title,
      hasFile: hasFile,
      files: files,
      downloads: downloads,
      formats: formats,
      tags: tags,
      createdAt: createdAt ?? DateTime.utc(2026, 12, 1),
      updatedAt: updatedAt ?? DateTime.utc(2026, 12, 1),
      seenAt: seenAt,
      thumbnailUrl: thumbnailUrl.isEmpty ? '/api/recordings/$id/thumbnail' : thumbnailUrl,
    );

Download _dl(
  String id,
  String recordingId, {
  String status = 'ready',
  String filename = '',
  String url = '',
  String ext = 'mp4',
  bool playable = false,
  int size = 1024,
}) =>
    Download(
      id: id,
      recordingId: recordingId,
      title: 'Title $recordingId',
      formatId: '18',
      filename: filename.isEmpty ? '$recordingId-$id.$ext' : filename,
      url: url.isEmpty ? '/api/recordings/downloads/$id/content/$recordingId-$id.$ext' : url,
      ext: ext,
      resolution: '1280x720',
      fps: 30,
      hasVideo: true,
      hasAudio: true,
      size: size,
      status: status,
      playable: playable,
      updatedAt: DateTime.utc(2026, 12, 1),
    );

Map<String, dynamic> _syncBody({
  String cursor = '2026-12-28T07:00:00Z',
  String fsEtag = 'fs-1',
  int totalCount = 0,
  bool hasMore = false,
  String nextAfterCreatedAt = '',
  String nextAfterUpdatedAt = '',
  String nextAfterId = '',
  List<RecordingInfo> recordings = const [],
  bool includeServerFileIds = false,
  List<String> serverFileIds = const [],
  List<Download>? downloads,
}) =>
    <String, dynamic>{
      'cursor': cursor,
      'fs_etag': fsEtag,
      'total_count': totalCount,
      'has_more': hasMore,
      'next_after_created_at': nextAfterCreatedAt,
      'next_after_updated_at': nextAfterUpdatedAt,
      'next_after_id': nextAfterId,
      'recordings': [for (final r in recordings) r.toJson()],
      if (includeServerFileIds) 'server_file_ids': serverFileIds,
      if (downloads != null) 'downloads': [for (final d in downloads) d.toJson()],
    };

void main() {
  late Directory root;
  late StorePlaces places;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    isMediaListWebPlatform = () => false;
    isTagsWebPlatform = () => false;
    onMediaListDiskRead = null;
    onMediaListDiskWrite = null;

    root = Directory.systemTemp.createTempSync('media_sync_test');
    places = StorePlaces(
      dataDir: p.join(root.path, 'data'),
      mediaDir: p.join(root.path, 'media'),
    );
    places.media().createSync(recursive: true);
  });

  tearDown(() {
    isMediaListWebPlatform = () => false;
    isTagsWebPlatform = () => false;
    onMediaListDiskRead = null;
    onMediaListDiskWrite = null;
    if (root.existsSync()) {
      root.deleteSync(recursive: true);
    }
  });

  ProviderContainer makeContainer({
    String serverUrl = 'https://server.test',
    String token = 'secret-token-a',
  }) {
    return createTestProviderContainer(overrides: [
      storePlacesProvider.overrideWith((ref) async => places),
      settingsProvider.overrideWith(
        () => _TestSettings(
          Settings(
            serverUrl: serverUrl,
            token: token,
            dataStorageDirectory: places.dataDir,
            mediaStorageDirectory: places.mediaDir,
          ),
        ),
      ),
      localDTProvider.overrideWith(_TestLocalDT.new),
      playbackDownloadsProvider.overrideWith(_NoopPlaybackDownloads.new),
    ]);
  }

  void writeDiskRecording(RecordingInfo r) {
    File(p.join(places.recordings().path, r.id)).writeAsStringSync(jsonEncode(r.toJson()));
  }

  group('MediaSyncStore scoping & persistence (AC-8)', () {
    test('persists state under media_sync_state_v2 scoped by SHA-256 without storing raw token', () async {
      expect(mediaSyncStatePrefsKey, 'media_sync_state_v2');
      final store = MediaSyncStore();
      const rawToken = 'super-secret-bearer-token-123';
      final scopeA = computeMediaSyncScopeKey('https://server.test', rawToken);
      final scopeB = computeMediaSyncScopeKey('https://server.test', 'other-token');

      expect(scopeA, isNot(contains(rawToken)));
      expect(scopeA, hasLength(64));
      expect(scopeA, isNot(scopeB));

      final saved = MediaSyncState(
        scopeKey: scopeA,
        cursor: '2026-12-28T07:10:00Z',
        etag: 'W/"sync:2:100:200:fs1"',
        fsEtag: 'fs1',
        initialSyncComplete: true,
      );
      await store.save(saved);

      // Raw SharedPreferences value must never contain the raw token.
      final prefs = await SharedPreferences.getInstance();
      final rawJson = prefs.getString(mediaSyncStatePrefsKey)!;
      expect(rawJson, isNot(contains(rawToken)));
      expect(rawJson, contains(scopeA));

      // Fresh store reads exact state back for the same scope.
      final freshStore = MediaSyncStore();
      expect(await freshStore.load(scopeA), saved);

      // Different scopeKey resets and clears stored state.
      final mismatched = await freshStore.load(scopeB);
      expect(mismatched, MediaSyncState.empty(scopeB));
      expect(mismatched.initialSyncComplete, isFalse);
      expect(prefs.getString(mediaSyncStatePrefsKey), isNull);
    });

    test('handles corrupt JSON safely and clear() removes persisted key', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(mediaSyncStatePrefsKey, '{corrupt');
      final store = MediaSyncStore();
      expect(await store.loadAny(), isNull);
      expect(await store.load('scope-1'), const MediaSyncState.empty('scope-1'));

      await store.save(const MediaSyncState(scopeKey: 'scope-1', cursor: 'c', initialSyncComplete: true));
      await store.clear();
      expect(await store.loadAny(), isNull);
    });
  });

  group('fetchRecordingsSync HTTP client & serverAccess (AC-10, AC-11)', () {
    test('parses 200 (thumbnail rewrite, server_file_ids absent vs [] vs non-empty), 304, 401, 404, and reports serverAccess', () async {
      final requests = <http.Request>[];
      var mode = '200_absent';

      final client = MockClient((req) async {
        requests.add(req);
        switch (mode) {
          case '200_absent':
            return http.Response(
              jsonEncode(_syncBody(
                cursor: '2026-12-28T07:10:00Z',
                fsEtag: 'fs-a',
                totalCount: 1,
                recordings: [_rec('r1', thumbnailUrl: '/api/recordings/r1/thumbnail')],
              )),
              200,
              headers: {'etag': 'W/"sync:1:10:10:fs-a"'},
            );
          case '200_empty_files':
            return http.Response(
              jsonEncode(_syncBody(
                cursor: '2026-12-28T07:11:00Z',
                fsEtag: '0',
                totalCount: 1,
                includeServerFileIds: true,
                serverFileIds: const [],
              )),
              200,
              headers: {'etag': 'W/"sync:1:10:10:0"'},
            );
          case '304':
            return http.Response('', 304, headers: {'etag': 'W/"sync:1:10:10:0"'});
          case '401':
            return http.Response('{"message":"unauthorized"}', 401);
          case '404':
            return http.Response('{"message":"not found"}', 404);
          default:
            return http.Response('{"message":"boom"}', 500);
        }
      });

      final probeProvider = Provider<Ref>((ref) => ref);

      await http.runWithClient(() async {
        final c = makeContainer(serverUrl: 'https://api.example', token: 'tok-1');
        addTearDown(c.dispose);
        await c.read(settingsProvider.future);
        c.listen(serverAccessProvider, (_, _) {});
        final probeRef = c.read(probeProvider);

        // 200 with omitted server_file_ids
        final p1 = await fetchRecordingsSync(
          probeRef,
          since: '2026-12-28T07:00:00Z',
          fsEtag: 'fs-a',
          limit: 500,
          ifNoneMatch: 'W/"old"',
        );
        expect(p1.notModified, isFalse);
        expect(p1.etag, 'W/"sync:1:10:10:fs-a"');
        expect(p1.serverFileIds, isNull);
        expect(p1.recordings.single.thumbnailUrl, 'https://api.example/api/recordings/r1/thumbnail');
        expect(requests.last.headers['Authorization'], 'tok-1');
        expect(requests.last.headers['If-None-Match'], 'W/"old"');
        expect(requests.last.url.queryParameters['since'], '2026-12-28T07:00:00Z');
        expect(requests.last.url.queryParameters['fs_etag'], 'fs-a');
        expect(requests.last.url.queryParameters['limit'], '500');

        // 200 with explicit empty server_file_ids: []
        mode = '200_empty_files';
        final p2 = await fetchRecordingsSync(probeRef, since: '2026-12-28T07:10:00Z');
        expect(p2.serverFileIds, isNotNull);
        expect(p2.serverFileIds, isEmpty);

        // 401 rejects token in serverAccessProvider (#211)
        mode = '401';
        await expectLater(
          fetchRecordingsSync(probeRef),
          throwsA(isA<HttpStatusError>().having((e) => e.statusCode, 'statusCode', 401)),
        );
        expect(c.read(serverAccessProvider).rejected, isTrue);
        expect(c.read(serverAccessProvider).canPoll, isFalse);

        // 304 reports < 400 to serverAccessProvider, clearing rejection (#211)
        mode = '304';
        final p3 = await fetchRecordingsSync(probeRef, ifNoneMatch: 'W/"sync:1:10:10:0"');
        expect(p3.notModified, isTrue);
        expect(p3.etag, 'W/"sync:1:10:10:0"');
        expect(c.read(serverAccessProvider).rejected, isFalse);
        expect(c.read(serverAccessProvider).canPoll, isTrue);

        // 404 throws SyncEndpointUnsupportedError without rejecting token
        mode = '404';
        await expectLater(
          fetchRecordingsSync(probeRef),
          throwsA(isA<SyncEndpointUnsupportedError>()),
        );
        expect(c.read(serverAccessProvider).rejected, isFalse);
      }, () => client);
    });

    test('includeDetails: true sends include_details=true, parses downloads[] and rewrites download URLs', () async {
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        final withDetails = req.url.queryParameters['include_details'] == 'true';
        return http.Response(
          jsonEncode(_syncBody(
            cursor: '2026-12-28T07:10:00Z',
            fsEtag: 'fs-d',
            totalCount: 1,
            recordings: [
              _rec(
                'r1',
                downloads: ['d1'],
                formats: withDetails
                    ? [Format(id: '18', ext: 'mp4', resolution: '640x360', fps: 30, hasVideo: true, hasAudio: true)]
                    : null,
              ),
            ],
            downloads: withDetails ? [_dl('d1', 'r1', status: 'ready')] : null,
          )),
          200,
        );
      });

      final probeProvider = Provider<Ref>((ref) => ref);
      await http.runWithClient(() async {
        final c = makeContainer(serverUrl: 'https://api.example', token: 'tok-1');
        addTearDown(c.dispose);
        await c.read(settingsProvider.future);
        final probeRef = c.read(probeProvider);

        final pNoDetails = await fetchRecordingsSync(probeRef, limit: 100);
        expect(requests.last.url.queryParameters.containsKey('include_details'), isFalse);
        expect(pNoDetails.downloads, isNull);

        final pWithDetails = await fetchRecordingsSync(probeRef, limit: 100, includeDetails: true);
        expect(requests.last.url.queryParameters['include_details'], 'true');
        expect(pWithDetails.downloads, isNotNull);
        expect(pWithDetails.downloads!.single.id, 'd1');
        expect(
          pWithDetails.downloads!.single.url,
          'https://api.example/api/recordings/downloads/d1/content/r1-d1.mp4',
        );
        expect(pWithDetails.recordings.single.formats?.single.id, '18');
      }, () => client);
    });
  });

  group('Progressive cold start, cross-tenant isolation & cleanMetadata (AC-8)', () {
    test('native cold start renders page 1 (limit=50, include_details=true) before backfill (limit=100) completes, persists formats & downloads, and saves initialCursor', () async {
      final page2Started = Completer<void>();
      final releasePage2 = Completer<void>();
      final writtenIds = <String>[];
      onMediaListDiskWrite = writtenIds.add;

      final syncQueries = <Map<String, String>>[];
      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          syncQueries.add(req.url.queryParameters);
          if (!req.url.queryParameters.containsKey('after_id')) {
            return http.Response(
              jsonEncode(_syncBody(
                cursor: '2026-12-28T07:00:00Z',
                fsEtag: 'fs-page1',
                totalCount: 3,
                hasMore: true,
                nextAfterCreatedAt: '2026-12-28T06:00:00Z',
                nextAfterId: 'r2',
                recordings: [
                  _rec(
                    'r1',
                    hasFile: true,
                    downloads: ['d1'],
                    formats: [Format(id: '18', ext: 'mp4', resolution: '640x360', fps: 30, hasVideo: true, hasAudio: true)],
                  ),
                  _rec('r2'),
                ],
                downloads: [_dl('d1', 'r1', status: 'ready')],
              )),
              200,
              headers: {'etag': 'W/"sync-init:3:1:1:fs-page1"'},
            );
          }
          page2Started.complete();
          await releasePage2.future;
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:05:00Z',
              fsEtag: 'fs-page2',
              totalCount: 3,
              hasMore: false,
              recordings: [
                _rec(
                  'r3',
                  downloads: ['d3'],
                  formats: [Format(id: '22', ext: 'mp4', resolution: '1280x720', fps: 30, hasVideo: true, hasAudio: true)],
                ),
              ],
              downloads: [_dl('d3', 'r3', status: 'stale')],
            )),
            200,
            headers: {'etag': 'W/"sync-init:3:1:1:fs-page2"'},
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        final c = makeContainer();
        addTearDown(c.dispose);
        await c.read(rawMediaListProvider.future);

        final refresh = c.read(rawMediaListProvider.notifier).refreshFromServer();
        await page2Started.future;

        // Page 1 must already be emitted and persisted (both recordings & downloads) before page 2 finishes.
        expect(c.read(rawMediaListProvider).requireValue.map((r) => r.id), unorderedEquals(['r1', 'r2']));
        expect(writtenIds, unorderedEquals(['r1', 'r2']));
        expect(syncQueries.first['limit'], '50');
        expect(syncQueries.first['include_details'], 'true');
        expect(syncQueries[1]['limit'], '100');
        expect(syncQueries[1]['include_details'], 'true');
        expect(syncQueries[1]['after_created_at'], '2026-12-28T06:00:00Z');
        expect(syncQueries[1]['after_id'], 'r2');

        final diskR1 = RecordingInfo.fromJson(
          jsonDecode(File(p.join(places.recordings().path, 'r1')).readAsStringSync()) as Map<String, dynamic>,
        );
        expect(diskR1.formats?.single.id, '18');
        final diskD1 = Download.fromJson(
          jsonDecode(File(p.join(places.downloads().path, 'd1')).readAsStringSync()) as Map<String, dynamic>,
        );
        expect(diskD1.url, 'https://server.test/api/recordings/downloads/d1/content/r1-d1.mp4');
        expect(diskD1.status, 'ready');

        releasePage2.complete();
        await refresh;

        expect(c.read(rawMediaListProvider).requireValue.map((r) => r.id), unorderedEquals(['r1', 'r2', 'r3']));
        expect(writtenIds, unorderedEquals(['r1', 'r2', 'r3']));
        final diskD3 = Download.fromJson(
          jsonDecode(File(p.join(places.downloads().path, 'd3')).readAsStringSync()) as Map<String, dynamic>,
        );
        expect(diskD3.status, 'stale');

        // Persisted state keeps page 1's initialCursor, etag = null, latest fsEtag.
        final scopeKey = computeMediaSyncScopeKey('https://server.test', 'secret-token-a');
        final persisted = await c.read(mediaSyncStoreProvider).load(scopeKey);
        expect(persisted.initialSyncComplete, isTrue);
        expect(persisted.cursor, '2026-12-28T07:00:00Z');
        expect(persisted.etag, isNull);
        expect(persisted.fsEtag, 'fs-page2');
      }, () => client);
    });

    test('Web cold start (_fromWeb) renders page 1 immediately, coalesces overlapping polls, then backfills and switches to steady-state delta', () async {
      isMediaListWebPlatform = () => true;
      isTagsWebPlatform = () => true;

      final page2Started = Completer<void>();
      final releasePage2 = Completer<void>();
      final syncQueries = <Map<String, String>>[];

      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          syncQueries.add(req.url.queryParameters);
          if (req.url.queryParameters.containsKey('since')) {
            return http.Response(
              jsonEncode(_syncBody(
                cursor: '2026-12-28T07:10:00Z',
                fsEtag: 'fs-web-2',
                totalCount: 3,
                hasMore: false,
                recordings: const [],
              )),
              200,
              headers: {'etag': 'W/"sync:3:1:1:fs-web-2"'},
            );
          }
          if (!req.url.queryParameters.containsKey('after_id')) {
            return http.Response(
              jsonEncode(_syncBody(
                cursor: '2026-12-28T07:00:00Z',
                fsEtag: 'fs-web-1',
                totalCount: 3,
                hasMore: true,
                nextAfterCreatedAt: '2026-12-28T06:00:00Z',
                nextAfterId: 'w2',
                recordings: [_rec('w1'), _rec('w2')],
              )),
              200,
            );
          }
          if (!page2Started.isCompleted) page2Started.complete();
          await releasePage2.future;
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:01:00Z',
              fsEtag: 'fs-web-2',
              totalCount: 3,
              hasMore: false,
              recordings: [_rec('w3')],
            )),
            200,
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        final c = makeContainer();
        addTearDown(c.dispose);
        c.listen(rawMediaListProvider, (_, _) {});

        // build() returns page 1 immediately while page 2 is still blocked.
        final page1 = await c.read(rawMediaListProvider.future);
        expect(page1.map((r) => r.id), unorderedEquals(['w1', 'w2']));

        await page2Started.future;
        // Overlapping periodic poll during Web backfill is skipped (single-flight).
        await c.read(rawMediaListProvider.notifier).refreshFromServer(force: false);
        expect(syncQueries, hasLength(2));

        releasePage2.complete();
        // Wait for background Web backfill microtasks to finish.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(c.read(rawMediaListProvider).requireValue.map((r) => r.id), unorderedEquals(['w1', 'w2', 'w3']));

        // Next refresh uses steady-state delta sync (since = initialCursor) and keeps include_details omitted on Web.
        await c.read(rawMediaListProvider.notifier).refreshFromServer();
        expect(syncQueries, hasLength(3));
        expect(syncQueries[0].containsKey('include_details'), isFalse);
        expect(syncQueries[1]['limit'], '500');
        expect(syncQueries[1].containsKey('include_details'), isFalse);
        expect(syncQueries.last['limit'], '500');
        expect(syncQueries.last.containsKey('include_details'), isFalse);
        expect(syncQueries.last['since'], '2026-12-28T07:00:00Z');
        expect(syncQueries.last['fs_etag'], 'fs-web-2');
      }, () => client);
    });

    test('cross-tenant scope change wipes stale recording and download files from disk both at runtime and across restart', () async {
      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          final tok = req.headers['Authorization'];
          final recs = tok == 'token-a'
              ? [_rec('tenant-a-1', downloads: ['dl-a-1'])]
              : [_rec('tenant-b-1', downloads: ['dl-b-1'])];
          final dls = tok == 'token-a'
              ? [_dl('dl-a-1', 'tenant-a-1')]
              : [_dl('dl-b-1', 'tenant-b-1')];
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:00:00Z',
              fsEtag: 'fs-$tok',
              totalCount: recs.length,
              recordings: recs,
              downloads: dls,
            )),
            200,
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        // Session 1: Tenant A syncs tenant-a-1 and dl-a-1 to disk.
        final c1 = makeContainer(token: 'token-a');
        addTearDown(c1.dispose);
        await c1.read(rawMediaListProvider.future);
        await c1.read(rawMediaListProvider.notifier).refreshFromServer();
        expect(File(p.join(places.recordings().path, 'tenant-a-1')).existsSync(), isTrue);
        expect(File(p.join(places.downloads().path, 'dl-a-1')).existsSync(), isTrue);

        // Runtime switch to Tenant B wipes tenant-a-1 and dl-a-1 from disk immediately.
        c1.read(settingsProvider.notifier).updateToken('token-b');
        final afterSwitch = await c1.read(rawMediaListProvider.future);
        expect(afterSwitch, isEmpty);
        expect(File(p.join(places.recordings().path, 'tenant-a-1')).existsSync(), isFalse);
        expect(File(p.join(places.downloads().path, 'dl-a-1')).existsSync(), isFalse);

        await c1.read(rawMediaListProvider.notifier).refreshFromServer();
        expect(c1.read(rawMediaListProvider).requireValue.map((r) => r.id), ['tenant-b-1']);
        expect(File(p.join(places.recordings().path, 'tenant-b-1')).existsSync(), isTrue);
        expect(File(p.join(places.downloads().path, 'dl-b-1')).existsSync(), isTrue);

        // Fresh container simulating restart with Tenant C wipes tenant-b-1 and dl-b-1 on startup.
        final c2 = makeContainer(token: 'token-c');
        addTearDown(c2.dispose);
        final startupList = await c2.read(rawMediaListProvider.future);
        expect(startupList, isEmpty);
        expect(File(p.join(places.recordings().path, 'tenant-b-1')).existsSync(), isFalse);
        expect(File(p.join(places.downloads().path, 'dl-b-1')).existsSync(), isFalse);
      }, () => client);
    });

    test('LocalDataNotifier.cleanMetadata() clears MediaSyncStore and in-memory map before cold-starting', () async {
      final syncRequests = <http.Request>[];
      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          syncRequests.add(req);
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:00:00Z',
              fsEtag: 'fs-clean',
              totalCount: 1,
              recordings: [_rec('r-fresh')],
            )),
            200,
            headers: {'etag': 'W/"sync:1:1:1:fs-clean"'},
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        final c = makeContainer();
        addTearDown(c.dispose);
        writeDiskRecording(_rec('r-old'));
        final scopeKey = computeMediaSyncScopeKey('https://server.test', 'secret-token-a');
        await c.read(mediaSyncStoreProvider).save(MediaSyncState(
              scopeKey: scopeKey,
              cursor: '2026-12-28T06:00:00Z',
              etag: 'W/"old-etag"',
              fsEtag: 'old-fs',
              initialSyncComplete: true,
            ));

        await c.read(rawMediaListProvider.future);
        await c.read(localDataProvider.future);

        final deletedCount = await c.read(localDataProvider.notifier).cleanMetadata();
        expect(deletedCount, 1);

        // Wait for the unawaited refreshFromServer(force: true) triggered by cleanMetadata().
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(syncRequests, hasLength(1));
        expect(syncRequests.single.url.queryParameters.containsKey('since'), isFalse);
        expect(syncRequests.single.headers.containsKey('If-None-Match'), isFalse);
        expect(syncRequests.single.url.queryParameters['limit'], '50');
        expect(c.read(rawMediaListProvider).requireValue.map((r) => r.id), ['r-fresh']);
      }, () => client);
    });
  });

  group('Steady-state incremental sync, disk write counts, server_file_ids, multi-page & prune (AC-9)', () {
    test('304 Not Modified performs 0 disk reads, 0 disk writes, and 0 state emissions; force:true updates local file flag only if changed', () async {
      writeDiskRecording(_rec('r1', files: ['r1.mp4'], hasFile: true));
      writeDiskRecording(_rec('r2', files: ['r2.mp4'], hasFile: true));

      final scopeKey = computeMediaSyncScopeKey('https://server.test', 'secret-token-a');
      await MediaSyncStore().save(MediaSyncState(
        scopeKey: scopeKey,
        cursor: '2026-12-28T07:00:00Z',
        etag: 'W/"sync:2:10:20:fs1"',
        fsEtag: 'fs1',
        initialSyncComplete: true,
      ));

      var syncCalls = 0;
      String? lastIfNoneMatch;
      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          syncCalls++;
          lastIfNoneMatch = req.headers['If-None-Match'];
          return http.Response('', 304, headers: {'etag': 'W/"sync:2:10:20:fs1"'});
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        var diskReads = 0;
        final diskWrites = <String>[];
        onMediaListDiskRead = () => diskReads++;
        onMediaListDiskWrite = diskWrites.add;

        final c = makeContainer();
        addTearDown(c.dispose);

        var emissions = 0;
        c.listen(rawMediaListProvider, (_, next) {
          if (next.hasValue) emissions++;
        });
        await c.read(rawMediaListProvider.future);
        expect(diskReads, 1);
        final baselineEmissions = emissions;

        // Periodic 304: 0 disk reads, 0 disk writes, 0 emissions.
        await c.read(rawMediaListProvider.notifier).refreshFromServer(force: false);
        expect(syncCalls, 1);
        expect(lastIfNoneMatch, 'W/"sync:2:10:20:fs1"');
        expect(diskReads, 1);
        expect(diskWrites, isEmpty);
        expect(emissions, baselineEmissions);

        // Forced 304 with no local file change: still 0 emissions, 0 writes.
        await c.read(rawMediaListProvider.notifier).refreshFromServer(force: true);
        expect(diskReads, 1);
        expect(diskWrites, isEmpty);
        expect(emissions, baselineEmissions);

        // Add local file on disk, then forced 304 emits updated hasLocalFile without reading recording JSONs.
        File(p.join(places.mediaDir, 'r1.mp4')).writeAsBytesSync([1, 2, 3]);
        await c.read(rawMediaListProvider.notifier).refreshFromServer(force: true);
        expect(diskReads, 1);
        expect(diskWrites, isEmpty);
        expect(emissions, baselineEmissions + 1);
        expect(c.read(rawMediaListProvider).requireValue.firstWhere((r) => r.id == 'r1').hasLocalFile, isTrue);
      }, () => client);
    });

    test('delta 200 writes exact Delta files to disk (0 _readAllFromDisk calls) and reconciles server_file_ids including []', () async {
      for (var i = 1; i <= 5; i++) {
        writeDiskRecording(_rec('r$i', hasFile: i <= 2, files: ['r$i.mp4']));
      }
      File(p.join(places.mediaDir, 'r2.mp4')).writeAsBytesSync([7, 8]);

      final scopeKey = computeMediaSyncScopeKey('https://server.test', 'secret-token-a');
      await MediaSyncStore().save(MediaSyncState(
        scopeKey: scopeKey,
        cursor: '2026-12-28T07:00:00Z',
        etag: 'W/"sync:5:1:5:fs1"',
        fsEtag: 'fs1',
        initialSyncComplete: true,
      ));

      var step = 1;
      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          if (step == 1) {
            // Delta updates r2 and adds r6 (Delta = 2).
            return http.Response(
              jsonEncode(_syncBody(
                cursor: '2026-12-28T07:01:00Z',
                fsEtag: 'fs1',
                totalCount: 6,
                recordings: [
                  _rec('r2', title: 'Updated r2', hasFile: true, files: ['r2.mp4']),
                  _rec('r6', title: 'Added r6', hasFile: false),
                ],
              )),
              200,
              headers: {'etag': 'W/"sync:6:2:10:fs1"'},
            );
          }
          if (step == 2) {
            // External deletion removes server file of r2 only -> server_file_ids = ['r1'].
            return http.Response(
              jsonEncode(_syncBody(
                cursor: '2026-12-28T07:02:00Z',
                fsEtag: 'fs2',
                totalCount: 6,
                includeServerFileIds: true,
                serverFileIds: const ['r1'],
              )),
              200,
              headers: {'etag': 'W/"sync:6:2:10:fs2"'},
            );
          }
          // Last server file (r1) removed -> explicit empty server_file_ids: [].
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:03:00Z',
              fsEtag: '0',
              totalCount: 6,
              includeServerFileIds: true,
              serverFileIds: const [],
            )),
            200,
            headers: {'etag': 'W/"sync:6:2:10:0"'},
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        var diskReads = 0;
        final diskWrites = <String>[];
        onMediaListDiskRead = () => diskReads++;
        onMediaListDiskWrite = diskWrites.add;

        final c = makeContainer();
        addTearDown(c.dispose);
        await c.read(rawMediaListProvider.future);
        expect(diskReads, 1);

        // Step 1: Delta of 2 recordings -> exactly 2 disk writes, 0 extra disk reads.
        await c.read(rawMediaListProvider.notifier).refreshFromServer();
        expect(diskReads, 1);
        expect(diskWrites, unorderedEquals(['r2', 'r6']));
        final list1 = c.read(rawMediaListProvider).requireValue;
        expect(list1, hasLength(6));
        expect(list1.firstWhere((r) => r.id == 'r2').hasLocalFile, isTrue);
        expect(list1.firstWhere((r) => r.id == 'r2').title, 'Updated r2');

        // Step 2: server_file_ids = ['r1'] flips ONLY r2 -> exactly 1 disk write.
        diskWrites.clear();
        step = 2;
        await c.read(rawMediaListProvider.notifier).refreshFromServer();
        expect(diskReads, 1);
        expect(diskWrites, ['r2']);
        expect(c.read(rawMediaListProvider).requireValue.firstWhere((r) => r.id == 'r2').hasFile, isFalse);
        expect(c.read(rawMediaListProvider).requireValue.firstWhere((r) => r.id == 'r1').hasFile, isTrue);

        // Step 3: server_file_ids = [] clears last hasFile (r1) -> exactly 1 disk write.
        diskWrites.clear();
        step = 3;
        await c.read(rawMediaListProvider.notifier).refreshFromServer();
        expect(diskReads, 1);
        expect(diskWrites, ['r1']);
        expect(c.read(rawMediaListProvider).requireValue.every((r) => !r.hasFile), isTrue);
        final persistedR1 = RecordingInfo.fromJson(
          jsonDecode(File(p.join(places.recordings().path, 'r1')).readAsStringSync()) as Map<String, dynamic>,
        );
        expect(persistedR1.hasFile, isFalse);
      }, () => client);
    });

    test('multi-page delta persists page1.cursor and etag = null', () async {
      writeDiskRecording(_rec('r1'));
      final scopeKey = computeMediaSyncScopeKey('https://server.test', 'secret-token-a');
      await MediaSyncStore().save(MediaSyncState(
        scopeKey: scopeKey,
        cursor: '2026-12-28T07:00:00Z',
        etag: 'W/"old"',
        fsEtag: 'fs1',
        initialSyncComplete: true,
      ));

      final requests = <http.Request>[];
      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          requests.add(req);
          if (!req.url.queryParameters.containsKey('after_id')) {
            return http.Response(
              jsonEncode(_syncBody(
                cursor: '2026-12-28T07:05:00Z',
                fsEtag: 'fs2',
                totalCount: 3,
                hasMore: true,
                nextAfterUpdatedAt: '2026-12-28T07:02:00Z',
                nextAfterId: 'r2',
                recordings: [_rec('r2')],
              )),
              200,
              headers: {'etag': 'W/"page1-etag"'},
            );
          }
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:06:00Z',
              fsEtag: 'fs3',
              totalCount: 3,
              hasMore: false,
              recordings: [_rec('r3')],
            )),
            200,
            headers: {'etag': 'W/"page2-etag"'},
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        final c = makeContainer();
        addTearDown(c.dispose);
        await c.read(rawMediaListProvider.future);
        await c.read(rawMediaListProvider.notifier).refreshFromServer();

        expect(requests, hasLength(2));
        expect(requests[0].headers['If-None-Match'], 'W/"old"');
        expect(requests[1].headers.containsKey('If-None-Match'), isFalse);
        expect(requests[1].url.queryParameters['since'], '2026-12-28T07:00:00Z');
        expect(requests[1].url.queryParameters['after_updated_at'], '2026-12-28T07:02:00Z');
        expect(requests[1].url.queryParameters['after_id'], 'r2');

        final saved = await c.read(mediaSyncStoreProvider).load(scopeKey);
        expect(saved.cursor, '2026-12-28T07:05:00Z', reason: 'must persist page1.cursor');
        expect(saved.etag, isNull, reason: 'multi-page delta must clear etag to null');
        expect(saved.fsEtag, 'fs3');
        expect(c.read(rawMediaListProvider).requireValue.map((r) => r.id), unorderedEquals(['r1', 'r2', 'r3']));
      }, () => client);
    });

    test('total_count mismatch triggers full reconciliation pruning hard-deleted IDs from memory and disk', () async {
      writeDiskRecording(_rec('r1'));
      writeDiskRecording(_rec('r2'));
      writeDiskRecording(_rec('r3-deleted'));

      final scopeKey = computeMediaSyncScopeKey('https://server.test', 'secret-token-a');
      await MediaSyncStore().save(MediaSyncState(
        scopeKey: scopeKey,
        cursor: '2026-12-28T07:00:00Z',
        etag: 'W/"old"',
        fsEtag: 'fs1',
        initialSyncComplete: true,
      ));

      final syncQueries = <Map<String, String>>[];
      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          syncQueries.add(req.url.queryParameters);
          if (req.url.queryParameters.containsKey('since')) {
            return http.Response(
              jsonEncode(_syncBody(
                cursor: '2026-12-28T07:05:00Z',
                fsEtag: 'fs1',
                totalCount: 2,
                recordings: const [],
              )),
              200,
              headers: {'etag': 'W/"sync:2:1:2:fs1"'},
            );
          }
          // Full reconciliation pass returns only surviving recordings.
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:05:01Z',
              fsEtag: 'fs1',
              totalCount: 2,
              recordings: [_rec('r1'), _rec('r2')],
            )),
            200,
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        final c = makeContainer();
        addTearDown(c.dispose);
        await c.read(rawMediaListProvider.future);
        expect(c.read(rawMediaListProvider).requireValue, hasLength(3));

        await c.read(rawMediaListProvider.notifier).refreshFromServer();

        expect(syncQueries, hasLength(2));
        expect(syncQueries[0].containsKey('since'), isTrue);
        expect(syncQueries[1].containsKey('since'), isFalse);
        expect(syncQueries[1]['limit'], '50');

        expect(c.read(rawMediaListProvider).requireValue.map((r) => r.id), unorderedEquals(['r1', 'r2']));
        expect(File(p.join(places.recordings().path, 'r3-deleted')).existsSync(), isFalse);
      }, () => client);
    });
  });

  group('Single-flight guard, tags epoch guard, local mutations & 404 fallback (AC-9, AC-10, AC-11)', () {
    test('single-flight skips overlapping periodic polls and schedules one follow-up pass on force: true', () async {
      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();
      var syncCalls = 0;

      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          syncCalls++;
          if (syncCalls == 1) {
            firstStarted.complete();
            await releaseFirst.future;
          }
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:0$syncCalls:00Z',
              fsEtag: 'fs1',
              totalCount: 1,
              recordings: [_rec('r1', title: 'Pass $syncCalls')],
            )),
            200,
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        final c = makeContainer();
        addTearDown(c.dispose);
        await c.read(rawMediaListProvider.future);

        final first = c.read(rawMediaListProvider.notifier).refreshFromServer(force: false);
        await firstStarted.future;

        // Overlapping periodic polls return immediately without launching HTTP requests.
        await c.read(rawMediaListProvider.notifier).refreshFromServer(force: false);
        await c.read(rawMediaListProvider.notifier).refreshFromServer(force: false);
        expect(syncCalls, 1);

        // Two manual force: true calls mid-flight coalesce into ONE follow-up pass.
        var forcedDone = false;
        final forced1 = c.read(rawMediaListProvider.notifier).refreshFromServer(force: true).then((_) => forcedDone = true);
        final forced2 = c.read(rawMediaListProvider.notifier).refreshFromServer(force: true);
        await Future<void>.delayed(Duration.zero);
        expect(forcedDone, isFalse);

        releaseFirst.complete();
        await Future.wait([first, forced1, forced2]);

        expect(syncCalls, 2);
        expect(forcedDone, isTrue);
        expect(c.read(rawMediaListProvider).requireValue.single.title, 'Pass 2');
      }, () => client);
    });

    test('isTagsEpochFresh protects concurrent tag attachment from stale /api/recordings/sync 200 response', () async {
      places.tagsFile().writeAsStringSync(jsonEncode({
        'tags': [
          {'id': 't1', 'name': 'News', 'recording_count': 0},
        ],
      }));
      writeDiskRecording(_rec('r1', tags: const []));

      final syncStarted = Completer<void>();
      final releaseSync = Completer<void>();

      final client = MockClient((req) async {
        if (req.method == 'PUT' && req.url.path == '/api/recordings/r1/tags/t1') {
          return http.Response('', 200);
        }
        if (req.method == 'GET' && req.url.path == '/api/tags') {
          return http.Response(
            jsonEncode([
              {'id': 't1', 'name': 'News', 'recording_count': 1},
            ]),
            200,
          );
        }
        if (req.method == 'GET' && req.url.path == '/api/recordings/sync') {
          if (!syncStarted.isCompleted) syncStarted.complete();
          await releaseSync.future;
          // Stale server snapshot without tag t1.
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:00:00Z',
              fsEtag: '0',
              totalCount: 1,
              recordings: [_rec('r1', tags: const [])],
            )),
            200,
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        final c = makeContainer();
        addTearDown(c.dispose);
        c.listen(tagsProvider, (_, _) {});
        c.listen(rawMediaListProvider, (_, _) {});
        await c.read(tagsProvider.future);
        await c.read(rawMediaListProvider.future);

        final syncFuture = c.read(rawMediaListProvider.notifier).refreshFromServer();
        await syncStarted.future;

        await c.read(tagsProvider.notifier).attachTag('r1', const Tag(id: 't1', name: 'News', recordingCount: 0));
        expect(c.read(rawMediaListProvider).requireValue.single.tags.map((t) => t.id), ['t1']);

        releaseSync.complete();
        await syncFuture;

        // Tag t1 must survive both in memory and on disk.
        expect(c.read(rawMediaListProvider).requireValue.single.tags.map((t) => t.id), ['t1']);
        final diskR1 = RecordingInfo.fromJson(
          jsonDecode(File(p.join(places.recordings().path, 'r1')).readAsStringSync()) as Map<String, dynamic>,
        );
        expect(diskR1.tags.map((t) => t.id), ['t1']);
      }, () => client);
    });

    test('RecordingNotifier, putPosition, housekeeper, and downloads update rawMediaListProvider without invalidation', () async {
      writeDiskRecording(_rec(
        'r1',
        title: 'Initial',
        files: ['r1-video.mp4'],
        downloads: ['d1'],
      ));
      File(p.join(places.downloads().path, 'd1')).writeAsStringSync(jsonEncode(
        Download(
          id: 'd1',
          recordingId: 'r1',
          title: 'DL 1',
          filename: 'r1-video.mp4',
          url: 'https://server.test/content',
          status: 'ready',
        ).toJson(),
      ));
      File(p.join(places.mediaDir, 'r1-video.mp4')).writeAsBytesSync([1, 2, 3]);

      final client = MockClient((req) async {
        if (req.url.path == '/api/recordings/r1') {
          return http.Response(
            jsonEncode(_rec('r1', title: 'Refreshed Title', files: ['r1-video.mp4'], downloads: ['d1']).toJson()),
            200,
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        var diskReads = 0;
        onMediaListDiskRead = () => diskReads++;

        final c = makeContainer();
        addTearDown(c.dispose);
        await c.read(rawMediaListProvider.future);
        expect(diskReads, 1);
        expect(c.read(rawMediaListProvider).requireValue.single.hasLocalFile, isTrue);

        // RecordingNotifier.refreshFromServer() upserts in O(1) without invalidating rawMediaListProvider.
        c.listen(recordingProvider('r1'), (_, _) {});
        await c.read(recordingProvider('r1').future);
        await c.read(recordingProvider('r1').notifier).refreshFromServer();
        expect(diskReads, 1);
        expect(c.read(rawMediaListProvider).requireValue.single.title, 'Refreshed Title');

        // RecordingNotifier.putPosition() patches position & seenAt in rawMediaListProvider in O(1).
        await c.read(recordingProvider('r1').notifier).putPosition(const Duration(seconds: 77), true);
        expect(diskReads, 1);
        final afterPos = c.read(rawMediaListProvider).requireValue.single;
        expect(afterPos.position, 77);
        expect(afterPos.seenAt, isNotNull);

        // DownloadsNotifier.clean() deletes media file and updates hasLocalFile without invalidation.
        c.listen(downloadsProvider('r1'), (_, _) {});
        await c.read(downloadsProvider('r1').future);
        await c.read(downloadsProvider('r1').notifier).clean('d1');
        expect(diskReads, 1);
        expect(c.read(rawMediaListProvider).requireValue.single.hasLocalFile, isFalse);

        // Restore media file and verify LocalMediaHousekeeper.cleanStale() updates hasLocalFile without invalidation.
        File(p.join(places.mediaDir, 'r1-video.mp4')).writeAsBytesSync([1, 2, 3]);
        await c.read(rawMediaListProvider.notifier).refreshLocalFileFlags();
        expect(c.read(rawMediaListProvider).requireValue.single.hasLocalFile, isTrue);

        c.listen(localMediaHousekeeperProvider, (_, _) {});
        await c.read(localMediaHousekeeperProvider.future);
        await c.read(localMediaHousekeeperProvider.notifier).cleanStale();
        expect(diskReads, 1);
        expect(c.read(rawMediaListProvider).requireValue.single.hasLocalFile, isFalse);

        // Restore media file and verify LocalMediaHousekeeper.cleanAll() updates hasLocalFile without invalidation.
        File(p.join(places.mediaDir, 'r1-video.mp4')).writeAsBytesSync([1, 2, 3]);
        await c.read(rawMediaListProvider.notifier).refreshLocalFileFlags();
        expect(c.read(rawMediaListProvider).requireValue.single.hasLocalFile, isTrue);
        await c.read(localMediaHousekeeperProvider.notifier).cleanAll();
        expect(diskReads, 1);
        expect(c.read(rawMediaListProvider).requireValue.single.hasLocalFile, isFalse);
      }, () => client);
    });

    test('404 fallback disables sync for active scope, writes only canonical JSON diffs, and re-enables on server change (AC-11)', () async {
      for (var i = 1; i <= 5; i++) {
        writeDiskRecording(_rec(
          'r$i',
          title: 'Same $i',
          thumbnailUrl: 'https://old.server/api/recordings/r$i/thumbnail',
        ));
      }

      var syncHits = 0;
      var listHits = 0;
      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          syncHits++;
          if (req.url.host == 'old.server') {
            return http.Response('{"message":"not found"}', 404);
          }
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:00:00Z',
              fsEtag: '0',
              totalCount: 1,
              recordings: [_rec('new-1')],
            )),
            200,
          );
        }
        if (req.url.path == '/api/recordings') {
          listHits++;
          // Only r3 changed compared to disk cache.
          final items = [
            for (var i = 1; i <= 5; i++)
              _rec('r$i', title: i == 3 ? 'Modified 3' : 'Same $i').toJson(),
          ];
          return http.Response(jsonEncode(items), 200);
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        var diskReads = 0;
        final diskWrites = <String>[];
        onMediaListDiskRead = () => diskReads++;
        onMediaListDiskWrite = diskWrites.add;

        final c = makeContainer(serverUrl: 'https://old.server', token: 'tok');
        addTearDown(c.dispose);
        await c.read(rawMediaListProvider.future);
        expect(diskReads, 1);

        // First poll gets 404 on /sync -> falls back to /api/recordings, writes ONLY r3.
        await c.read(rawMediaListProvider.notifier).refreshFromServer();
        expect(syncHits, 1);
        expect(listHits, 1);
        expect(diskReads, 1, reason: 'fallback must not call _readAllFromDisk');
        expect(diskWrites, ['r3']);
        expect(c.read(rawMediaListProvider).requireValue.firstWhere((r) => r.id == 'r3').title, 'Modified 3');

        // Second poll skips /sync entirely and writes 0 files since nothing changed.
        diskWrites.clear();
        await c.read(rawMediaListProvider.notifier).refreshFromServer();
        expect(syncHits, 1);
        expect(listHits, 2);
        expect(diskWrites, isEmpty);

        // Switching server URL resets _syncSupported so /sync is tried on the new server.
        c.read(settingsProvider.notifier).updateServerUrl('https://new.server');
        await c.read(rawMediaListProvider.future);
        await c.read(rawMediaListProvider.notifier).refreshFromServer();
        expect(syncHits, 2);
        expect(c.read(rawMediaListProvider).requireValue.map((r) => r.id), ['new-1']);
      }, () => client);
    });
  });

  group('Offline chunked include_details=true sync (formats & downloads)', () {
    test('steady-state delta updates downloads/<did>, preserves existing formats when incoming formats are empty, and replaces when non-empty', () async {
      final initialFormats = [
        Format(id: '18', ext: 'mp4', resolution: '640x360', fps: 30, hasVideo: true, hasAudio: true),
      ];
      final updatedFormats = [
        Format(id: '18', ext: 'mp4', resolution: '640x360', fps: 30, hasVideo: true, hasAudio: true),
        Format(id: '22', ext: 'mp4', resolution: '1280x720', fps: 30, hasVideo: true, hasAudio: true),
      ];
      writeDiskRecording(_rec('r1', title: 'Initial r1', hasFile: true, downloads: ['d1'], formats: initialFormats));
      File(p.join(places.downloads().path, 'd1')).writeAsStringSync(
        jsonEncode(_dl('d1', 'r1', status: 'in_progress', url: 'https://server.test/api/recordings/downloads/d1/content/r1-d1.mp4').toJson()),
      );

      final scopeKey = computeMediaSyncScopeKey('https://server.test', 'secret-token-a');
      await MediaSyncStore().save(MediaSyncState(
        scopeKey: scopeKey,
        cursor: '2026-12-28T07:00:00Z',
        etag: 'W/"sync:1:1:1:fs1"',
        fsEtag: 'fs1',
        initialSyncComplete: true,
      ));

      var pass = 1;
      final syncQueries = <Map<String, String>>[];
      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          syncQueries.add(req.url.queryParameters);
          if (pass == 1) {
            // Delta arrives with null/empty formats (e.g. older server) but updated title & download d1 -> ready.
            return http.Response(
              jsonEncode(_syncBody(
                cursor: '2026-12-28T07:01:00Z',
                fsEtag: 'fs1',
                totalCount: 1,
                recordings: [_rec('r1', title: 'Updated r1', hasFile: true, downloads: ['d1'], formats: const [])],
                downloads: [_dl('d1', 'r1', status: 'ready', size: 9999)],
              )),
              200,
              headers: {'etag': 'W/"sync:1:2:2:fs1"'},
            );
          }
          // Pass 2 arrives with non-empty formats -> replaces existing formats.
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:02:00Z',
              fsEtag: 'fs1',
              totalCount: 1,
              recordings: [_rec('r1', title: 'Updated r1', hasFile: true, downloads: ['d1'], formats: updatedFormats)],
              downloads: [_dl('d1', 'r1', status: 'ready', size: 12345)],
            )),
            200,
            headers: {'etag': 'W/"sync:1:3:3:fs1"'},
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        final c = makeContainer();
        addTearDown(c.dispose);
        await c.read(rawMediaListProvider.future);

        // Pass 1: native steady-state uses limit=100 & include_details=true, preserves existing formats, updates downloads/d1.
        await c.read(rawMediaListProvider.notifier).refreshFromServer();
        expect(syncQueries.single['limit'], '100');
        expect(syncQueries.single['include_details'], 'true');

        final mem1 = c.read(rawMediaListProvider).requireValue.single;
        expect(mem1.title, 'Updated r1');
        expect(mem1.formats?.map((f) => f.id), ['18']);

        final diskR1Pass1 = RecordingInfo.fromJson(
          jsonDecode(File(p.join(places.recordings().path, 'r1')).readAsStringSync()) as Map<String, dynamic>,
        );
        expect(diskR1Pass1.formats?.map((f) => f.id), ['18']);

        final diskD1Pass1 = Download.fromJson(
          jsonDecode(File(p.join(places.downloads().path, 'd1')).readAsStringSync()) as Map<String, dynamic>,
        );
        expect(diskD1Pass1.status, 'ready');
        expect(diskD1Pass1.size, 9999);
        expect(diskD1Pass1.url, 'https://server.test/api/recordings/downloads/d1/content/r1-d1.mp4');

        // Pass 2: non-empty incoming formats replace existing formats.
        pass = 2;
        await c.read(rawMediaListProvider.notifier).refreshFromServer();
        final mem2 = c.read(rawMediaListProvider).requireValue.single;
        expect(mem2.formats?.map((f) => f.id), ['18', '22']);
        final diskD1Pass2 = Download.fromJson(
          jsonDecode(File(p.join(places.downloads().path, 'd1')).readAsStringSync()) as Map<String, dynamic>,
        );
        expect(diskD1Pass2.size, 12345);
      }, () => client);
    });

    test('server_file_ids flipping hasFile true -> false marks cached ready downloads stale while preserving local media files', () async {
      writeDiskRecording(_rec(
        'r1',
        hasFile: true,
        files: ['r1-d1.mp4'],
        downloads: ['d1', 'd2'],
      ));
      File(p.join(places.downloads().path, 'd1')).writeAsStringSync(
        jsonEncode(_dl('d1', 'r1', status: 'ready', filename: 'r1-d1.mp4', playable: true).toJson()),
      );
      File(p.join(places.downloads().path, 'd2')).writeAsStringSync(
        jsonEncode(_dl('d2', 'r1', status: 'error', filename: 'r1-d2.mp4').toJson()),
      );
      final localMedia = File(p.join(places.mediaDir, 'r1-d1.mp4'))..writeAsBytesSync([1, 2, 3, 4]);

      final scopeKey = computeMediaSyncScopeKey('https://server.test', 'secret-token-a');
      await MediaSyncStore().save(MediaSyncState(
        scopeKey: scopeKey,
        cursor: '2026-12-28T07:00:00Z',
        etag: 'W/"sync:1:1:1:fs1"',
        fsEtag: 'fs1',
        initialSyncComplete: true,
      ));

      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:01:00Z',
              fsEtag: '0',
              totalCount: 1,
              includeServerFileIds: true,
              serverFileIds: const [],
            )),
            200,
            headers: {'etag': 'W/"sync:1:1:1:0"'},
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        final c = makeContainer();
        addTearDown(c.dispose);
        await c.read(rawMediaListProvider.future);
        expect(c.read(rawMediaListProvider).requireValue.single.hasFile, isTrue);

        await c.read(rawMediaListProvider.notifier).refreshFromServer();

        expect(c.read(rawMediaListProvider).requireValue.single.hasFile, isFalse);
        expect(c.read(rawMediaListProvider).requireValue.single.hasLocalFile, isTrue);
        expect(localMedia.existsSync(), isTrue);

        final d1 = Download.fromJson(
          jsonDecode(File(p.join(places.downloads().path, 'd1')).readAsStringSync()) as Map<String, dynamic>,
        );
        expect(d1.status, 'stale');
        expect(d1.playable, isFalse);

        final d2 = Download.fromJson(
          jsonDecode(File(p.join(places.downloads().path, 'd2')).readAsStringSync()) as Map<String, dynamic>,
        );
        expect(d2.status, 'error');
      }, () => client);
    });

    test('upgrade from media_sync_state_v1 triggers one clean chunked include_details=true backfill', () async {
      final scopeKey = computeMediaSyncScopeKey('https://server.test', 'secret-token-a');
      SharedPreferences.setMockInitialValues({
        'media_sync_state_v1': jsonEncode({
          'scope_key': scopeKey,
          'cursor': '2026-12-28T06:00:00Z',
          'etag': 'W/"old-v1"',
          'fs_etag': 'fs-v1',
          'initial_sync_complete': true,
        }),
      });
      writeDiskRecording(_rec('r1', downloads: ['d1']));

      final syncQueries = <Map<String, String>>[];
      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') return http.Response('[]', 200);
        if (req.url.path == '/api/recordings/sync') {
          syncQueries.add(req.url.queryParameters);
          return http.Response(
            jsonEncode(_syncBody(
              cursor: '2026-12-28T07:00:00Z',
              fsEtag: 'fs-v2',
              totalCount: 1,
              recordings: [
                _rec(
                  'r1',
                  downloads: ['d1'],
                  formats: [Format(id: '18', ext: 'mp4', resolution: '640x360', fps: 30, hasVideo: true, hasAudio: true)],
                ),
              ],
              downloads: [_dl('d1', 'r1', status: 'ready')],
            )),
            200,
          );
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        final c = makeContainer();
        addTearDown(c.dispose);
        // Existing disk cache stays immediately visible before backfill completes.
        final initial = await c.read(rawMediaListProvider.future);
        expect(initial.map((r) => r.id), ['r1']);

        await c.read(rawMediaListProvider.notifier).refreshFromServer();

        expect(syncQueries, hasLength(1));
        expect(syncQueries.single.containsKey('since'), isFalse);
        expect(syncQueries.single['limit'], '50');
        expect(syncQueries.single['include_details'], 'true');
        expect(File(p.join(places.downloads().path, 'd1')).existsSync(), isTrue);
        final persisted = await c.read(mediaSyncStoreProvider).load(scopeKey);
        expect(persisted.initialSyncComplete, isTrue);
      }, () => client);
    });
  });
}
