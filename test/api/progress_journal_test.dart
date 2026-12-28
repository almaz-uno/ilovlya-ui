import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ilovlya/src/api/api_riverpod.dart';
import 'package:ilovlya/src/api/directories_riverpod.dart';
import 'package:ilovlya/src/api/housekeeper_riverpod.dart';
import 'package:ilovlya/src/api/media_list_riverpod.dart';
import 'package:ilovlya/src/api/media_sync_store.dart';
import 'package:ilovlya/src/api/progress_journal_riverpod.dart';
import 'package:ilovlya/src/api/recording_riverpod.dart';
import 'package:ilovlya/src/api/server_access_riverpod.dart';
import 'package:ilovlya/src/api/tags_riverpod.dart';
import 'package:ilovlya/src/model/progress_change.dart';
import 'package:ilovlya/src/model/recording_info.dart';
import 'package:ilovlya/src/model/settings.dart';
import 'package:ilovlya/src/model/tag.dart';
import 'package:ilovlya/src/settings/settings_provider.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/provider_container.dart';

class _MutableSettings extends SettingsNotifier {
  _MutableSettings(this._settings);
  Settings _settings;

  @override
  Future<Settings> build() async => _settings;

  void updateAuth({String? serverUrl, String? token}) {
    _settings = Settings(
      serverUrl: serverUrl ?? _settings.serverUrl,
      token: token ?? _settings.token,
      dataStorageDirectory: _settings.dataStorageDirectory,
      mediaStorageDirectory: _settings.mediaStorageDirectory,
      autoViewed: _settings.autoViewed,
    );
    state = AsyncData(_settings);
  }
}

void main() {
  late Directory root;
  late StorePlaces places;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('progress_journal_test');
    places = StorePlaces(
      dataDir: p.join(root.path, 'data'),
      mediaDir: p.join(root.path, 'media'),
    );
    places.media().createSync(recursive: true);

    isProgressJournalWebPlatform = () => false;
    isMediaListWebPlatform = () => false;
    isTagsWebPlatform = () => false;
    progressJournalWallClock = DateTime.now;
    progressJournalMonoMsOverride = null;
    progressJournalSessionIdOverride = null;
    progressJournalPersistDebounce = const Duration(seconds: 5);
    progressJournalPlaybackCoalesce = const Duration(seconds: 1);
    progressJournalPeriodicInterval = const Duration(seconds: 30);
    progressJournalAutoFlush = false;
  });

  tearDown(() {
    isProgressJournalWebPlatform = () => false;
    isMediaListWebPlatform = () => false;
    isTagsWebPlatform = () => false;
    progressJournalWallClock = DateTime.now;
    progressJournalMonoMsOverride = null;
    progressJournalSessionIdOverride = null;
    progressJournalPersistDebounce = const Duration(seconds: 5);
    progressJournalPlaybackCoalesce = const Duration(seconds: 1);
    progressJournalPeriodicInterval = const Duration(seconds: 30);
    progressJournalAutoFlush = true;
    root.deleteSync(recursive: true);
  });

  void writeRecording(RecordingInfo rec) {
    File(p.join(places.recordings().path, rec.id)).writeAsStringSync(jsonEncode(rec.toJson()));
  }

  RecordingInfo readRecording(String id) {
    return RecordingInfo.fromJson(
      jsonDecode(File(p.join(places.recordings().path, id)).readAsStringSync()) as Map<String, dynamic>,
    );
  }

  void writeTagsCatalog(List<Tag> tags) {
    places.tagsFile().writeAsStringSync(jsonEncode({
      'tags': [for (final t in tags) t.toJson()],
    }));
  }

  (_MutableSettings, ProviderContainer) makeContainer({
    String serverUrl = 'https://server.test',
    String token = 'tok-a',
  }) {
    final settingsNotifier = _MutableSettings(Settings(
      serverUrl: serverUrl,
      token: token,
      dataStorageDirectory: places.dataDir,
      mediaStorageDirectory: places.mediaDir,
    ));
    final c = createTestProviderContainer(overrides: [
      storePlacesProvider.overrideWith((ref) async => places),
      settingsProvider.overrideWith(() => settingsNotifier),
    ]);
    return (settingsNotifier, c);
  }

  group('C1 models & journal algebra', () {
    test('RecordingInfo preserves progress_tag in JSON round-trip and copyWith', () {
      final raw = <String, dynamic>{
        'id': 'r1',
        'title': 'Clip',
        'position': 42,
        'progress_tag': 'AbCdEf0123456789',
      };
      final parsed = RecordingInfo.fromJson(raw);
      expect(parsed.progressTag, 'AbCdEf0123456789');
      expect(parsed.toJson()['progress_tag'], 'AbCdEf0123456789');

      final copied = parsed.copyWith(position: 99);
      expect(copied.progressTag, 'AbCdEf0123456789');
      final cleared = parsed.copyWith(progressTag: null);
      expect(cleared.progressTag, isNull);
    });

    test('ProgressJournalEntry toWireJson omits absent scalar/tag fields and omits age_seconds on tag-only items', () {
      final tagOnly = ProgressJournalEntry(tagAddIds: ['t1']);
      final wireTagOnly = tagOnly.toWireJson(id: 'r1', ageSeconds: 120);
      expect(wireTagOnly, {'id': 'r1', 'tag_add_ids': ['t1']});
      expect(wireTagOnly.containsKey('age_seconds'), isFalse);
      expect(wireTagOnly.containsKey('base_tag'), isFalse);

      final scalar = ProgressJournalEntry(
        position: 125,
        hidden: true,
        baseTag: 'TAG1',
        tagAddNames: ['Flight'],
      );
      final wireScalar = scalar.toWireJson(id: 'r1', ageSeconds: 37);
      expect(wireScalar, {
        'id': 'r1',
        'position': 125,
        'hidden': true,
        'base_tag': 'TAG1',
        'age_seconds': 37,
        'tag_add_names': ['Flight'],
      });
    });

    test('merge preserves unconfirmed scalars and merges tags with case-insensitive deduplication', () async {
      final (_, c) = makeContainer();
      addTearDown(c.dispose);
      final journal = c.read(progressJournalProvider.notifier);
      await journal.ensureLoaded();

      final catalog = const [
        Tag(id: 't1', name: 'News', recordingCount: 1),
        Tag(id: 't2', name: 'Films', recordingCount: 1),
      ];

      journal.recordPosition('r1', const Duration(seconds: 300), baseTag: 'OLD_TAG');
      journal.recordSeen('r1', true, baseTag: 'SHOULD_NOT_OVERWRITE');
      journal.recordTagDetach('r1', 't1');
      journal.recordTagAttach('r1', const TagRef(id: 't2', name: 'Films'), catalog: catalog);
      journal.recordTagAttachByName('r1', 'В самолёте', catalog: catalog);
      journal.recordTagAttachByName('r1', 'Podcast', catalog: catalog);

      // base_tag must stay the first captured tag.
      expect(journal.debugEntryFor('r1')?.baseTag, 'OLD_TAG');

      // Server already has 'News' (removed locally) and 'podcast' (same lower(name) as offline 'Podcast').
      final serverRec = RecordingInfo(
        id: 'r1',
        title: 'Server Title',
        position: 50,
        seenAt: null,
        hiddenAt: DateTime.utc(2026, 12, 1),
        progressTag: 'SRV_TAG',
        tags: const [
          TagRef(id: 't1', name: 'News'),
          TagRef(id: 't99', name: 'podcast'),
        ],
      );

      final merged = journal.merge(serverRec, catalog: catalog);
      expect(merged.position, 300);
      expect(merged.seenAt, isNotNull);
      expect(merged.hiddenAt, DateTime.utc(2026, 12, 1), reason: 'untouched hidden comes from server');
      expect(merged.progressTag, 'SRV_TAG');
      // 't1' removed, 't2' added, 't99' ('podcast') kept without duplicate local:podcast, 'local:в самолёте' added!
      expect(merged.tags.map((t) => t.id).toList(), ['t2', 't99', 'local:в самолёте']);
      expect(merged.tags.where((t) => t.name.toLowerCase() == 'podcast'), hasLength(1));

      // mergeTagCatalog keeps pending 'В самолёте' but suppresses 'Podcast' because server has 't99'.
      final mergedCatalog = journal.mergeTagCatalog([
        ...catalog,
        const Tag(id: 't99', name: 'podcast', recordingCount: 1),
      ]);
      expect(mergedCatalog.any((t) => t.id == 'local:в самолёте'), isTrue);
      expect(mergedCatalog.any((t) => t.id == 'local:podcast'), isFalse);
    });

    test('tag delta algebra keeps A and R disjoint, routes local: IDs by name, and tracks same-session vs restarted age_seconds', () async {
      var now = DateTime.utc(2026, 12, 28, 12, 0, 0);
      var monoMs = 10000;
      progressJournalWallClock = () => now;
      progressJournalMonoMsOverride = () => monoMs;
      progressJournalSessionIdOverride = () => 'session-1';

      final (_, c1) = makeContainer();
      final j1 = c1.read(progressJournalProvider.notifier);
      await j1.ensureLoaded();

      // detach -> attach -> detach converges to R={t1}, A={}
      j1.recordTagDetach('r1', 't1');
      j1.recordTagAttach('r1', const TagRef(id: 't1', name: 'News'));
      j1.recordTagDetach('r1', 't1');
      var entry = j1.debugEntryFor('r1')!;
      expect(entry.tagAddIds, isEmpty);
      expect(entry.tagRemoveIds, ['t1']);

      // Passing synthetic local: ID to recordTagAttach delegates to tag_add_names (never tag_add_ids).
      j1.recordTagAttach('r1', const TagRef(id: 'local:trip', name: 'Trip'));
      entry = j1.debugEntryFor('r1')!;
      expect(entry.tagAddIds, isEmpty);
      expect(entry.tagAddNames, ['Trip']);

      // Same-session age_seconds uses monotonic clock, immune to +3h wall clock jump!
      j1.recordPosition('r1', const Duration(seconds: 77), baseTag: 'B1');
      monoMs += 45000; // +45 seconds monotonic
      now = now.add(const Duration(hours: 3)); // +3 hours wall clock skew!
      expect(j1.computeAgeSeconds(j1.debugEntryFor('r1')!), 45);

      await j1.persistNow();
      c1.dispose();

      // Restart in a new process session: session_id differs, so wall_at is used.
      progressJournalSessionIdOverride = () => 'session-2';
      now = DateTime.utc(2026, 12, 28, 12, 2, 0); // +120s from original wall_at (12:00:00)
      final (_, c2) = makeContainer();
      addTearDown(c2.dispose);
      final j2 = c2.read(progressJournalProvider.notifier);
      await j2.ensureLoaded();

      final restored = j2.debugEntryFor('r1');
      expect(restored, isNotNull);
      expect(restored!.position, 77);
      expect(restored.tagRemoveIds, ['t1']);
      expect(restored.tagAddNames, ['Trip']);
      expect(j2.computeAgeSeconds(restored), 120);
    });

    test('multi-tenant isolation keeps entries partitioned by computeMediaSyncScopeKey', () async {
      final (settings, c) = makeContainer(serverUrl: 'https://srv.test', token: 'token-A');
      addTearDown(c.dispose);
      final journal = c.read(progressJournalProvider.notifier);
      await journal.ensureLoaded();

      journal.recordSeen('rA', true);
      await journal.persistNow();
      expect(journal.pendingCountForActiveTenant(), 1);

      // Switch to tenant B: pending count is 0 and tenant A's entries stay untouched.
      settings.updateAuth(token: 'token-B');
      await Future<void>.delayed(Duration.zero);
      expect(journal.pendingCountForActiveTenant(), 0);

      journal.recordHidden('rB', true);
      await journal.persistNow();
      expect(journal.pendingCountForActiveTenant(), 1);

      final keyA = computeMediaSyncScopeKey('https://srv.test', 'token-A');
      final keyB = computeMediaSyncScopeKey('https://srv.test', 'token-B');
      expect(journal.debugEntryFor('rA', accountKey: keyA)?.seen, isTrue);
      expect(journal.debugEntryFor('rB', accountKey: keyA), isNull);
      expect(journal.debugEntryFor('rB', accountKey: keyB)?.hidden, isTrue);
      expect(journal.debugEntryFor('rA', accountKey: keyB), isNull);
    });

    test('in-flight edit preservation handles applied:true, applied:false, and local-tag detach during flush', () async {
      writeRecording(RecordingInfo(id: 'r1', title: 'R1', position: 10, progressTag: 'T0'));
      writeRecording(RecordingInfo(id: 'r2', title: 'R2', position: 20, progressTag: 'T0'));
      writeRecording(RecordingInfo(id: 'r3', title: 'R3', position: 30, progressTag: 'T0'));

      final flushStarted = Completer<void>();
      final releaseFlush1 = Completer<http.Response>();
      final sentBatches = <List<Map<String, dynamic>>>[];

      final client = MockClient((req) async {
        expect(req.method, 'PUT');
        expect(req.url.path, '/api/recordings/progress');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final items = (body['items'] as List).cast<Map<String, dynamic>>();
        sentBatches.add(items);

        if (sentBatches.length == 1) {
          flushStarted.complete();
          return releaseFlush1.future;
        }
        // Second flush receives follow-up items (r2's newer position + r3's pending detach of srv-flight).
        return http.Response(
          jsonEncode({
            'results': [
              for (final it in items)
                {
                  'id': it['id'],
                  'found': true,
                  'applied': it.containsKey('position') || it.containsKey('seen') || it.containsKey('hidden'),
                  'tags_applied': it.containsKey('tag_remove_ids') || it.containsKey('tag_add_ids'),
                  'progress_tag': 'T2',
                  'position': it['position'] ?? 30,
                  'tags': const <Map<String, dynamic>>[],
                },
            ],
            'tags': const <Map<String, dynamic>>[],
          }),
          200,
        );
      });

      await http.runWithClient(() async {
        final (_, c) = makeContainer();
        addTearDown(c.dispose);
        c.listen(recordingProvider('r1'), (_, _) {});
        c.listen(recordingProvider('r2'), (_, _) {});
        c.listen(recordingProvider('r3'), (_, _) {});
        await c.read(recordingProvider('r1').future);
        await c.read(recordingProvider('r2').future);
        await c.read(recordingProvider('r3').future);

        final journal = c.read(progressJournalProvider.notifier);
        await journal.ensureLoaded();

        // r1: refused scalar position -> adopts server position & emits RefusedPositionNotice.
        journal.recordPosition('r1', const Duration(seconds: 100), baseTag: 'T0');
        // r2: refused while a NEWER edit arrives in flight -> must NOT overwrite cache and must NOT advance base_tag!
        journal.recordPosition('r2', const Duration(seconds: 200), baseTag: 'T0');
        // r3: offline-created tag 'Flight' detached while flush is in flight -> follow-up flush detaches 'srv-flight'!
        journal.recordTagAttachByName('r3', 'Flight');

        final flushFuture = journal.flush(force: true);
        await flushStarted.future;

        // Mutate r2 and detach local:flight on r3 while HTTP request 1 is in flight!
        journal.recordPosition('r2', const Duration(seconds: 250), baseTag: 'IGNORED');
        journal.recordTagDetach('r3', 'local:flight');

        releaseFlush1.complete(http.Response(
          jsonEncode({
            'results': [
              {
                'id': 'r1',
                'found': true,
                'applied': false,
                'tags_applied': false,
                'progress_tag': 'T_SRV_1',
                'position': 500,
                'tags': const <Map<String, dynamic>>[],
              },
              {
                'id': 'r2',
                'found': true,
                'applied': false,
                'tags_applied': false,
                'progress_tag': 'T_SRV_2',
                'position': 999,
                'tags': const <Map<String, dynamic>>[],
              },
              {
                'id': 'r3',
                'found': true,
                'applied': false,
                'tags_applied': true,
                'progress_tag': 'T0',
                'position': 30,
                'tags': [
                  {'id': 'srv-flight', 'name': 'Flight'},
                ],
              },
            ],
            'tags': [
              {'id': 'srv-flight', 'name': 'Flight', 'recording_count': 1},
            ],
          }),
          200,
        ));

        await flushFuture;

        // Batch 1 sent initial 3 items; batch 2 immediately drained r2 (still with base_tag T0!) and r3 (tag_remove_ids: [srv-flight])!
        expect(sentBatches, hasLength(2));
        final batch2ById = {for (final it in sentBatches[1]) it['id'] as String: it};
        expect(batch2ById['r2']?['position'], 250);
        expect(batch2ById['r2']?['base_tag'], 'T0', reason: 'base_tag must NOT advance when first flush returned applied:false');
        expect(batch2ById['r3']?['tag_remove_ids'], ['srv-flight']);

        // r1 adopted server position 500 and emitted RefusedPositionNotice!
        expect(readRecording('r1').position, 500);
        expect(readRecording('r1').progressTag, 'T_SRV_1');
        final notice = c.read(progressJournalProvider).refusedPositions['r1'];
        expect(notice, isNotNull);
        expect(notice!.serverPosition, const Duration(seconds: 500));

        // Journal is now clean.
        expect(journal.pendingCountForActiveTenant(), 0);
      }, () => client);
    });
  });

  group('C2 batch chunking, backoff, serverAccess, and 404 legacy fallback', () {
    test('chunks > 200 items into <= 200 batches and handles found:false by dropping missing recordings', () async {
      final batchSizes = <int>[];
      final client = MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final items = (body['items'] as List).cast<Map<String, dynamic>>();
        batchSizes.add(items.length);
        return http.Response(
          jsonEncode({
            'results': [
              for (final it in items)
                {
                  'id': it['id'],
                  'found': it['id'] != 'rec-0',
                  'applied': it['id'] != 'rec-0',
                  'tags_applied': false,
                  if (it['id'] != 'rec-0') 'progress_tag': 'T1',
                  if (it['id'] != 'rec-0') 'position': it['position'],
                  if (it['id'] != 'rec-0') 'tags': const <Map<String, dynamic>>[],
                },
            ],
            'tags': const <Map<String, dynamic>>[],
          }),
          200,
        );
      });

      await http.runWithClient(() async {
        final (_, c) = makeContainer();
        addTearDown(c.dispose);
        final journal = c.read(progressJournalProvider.notifier);
        await journal.ensureLoaded();

        for (var i = 0; i < 205; i++) {
          journal.recordPosition('rec-$i', Duration(seconds: i + 1));
        }
        expect(journal.pendingCountForActiveTenant(), 205);

        await journal.flush(force: true);
        expect(batchSizes, [200, 5]);
        expect(journal.pendingCountForActiveTenant(), 0);
      }, () => client);
    });

    test('exponential backoff caps at 300s, resets on notifyServerReachable, and pauses on 401/403 via serverAccess', () async {
      var mode = '503';
      var requests = 0;
      final client = MockClient((req) async {
        requests++;
        if (mode == '503') return http.Response('unavailable', 503);
        if (mode == '403') return http.Response('forbidden', 403);
        if (mode == '422') return http.Response('invalid', 422);
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final items = (body['items'] as List).cast<Map<String, dynamic>>();
        return http.Response(
          jsonEncode({
            'results': [
              for (final it in items)
                {
                  'id': it['id'],
                  'found': true,
                  'applied': true,
                  'tags_applied': false,
                  'progress_tag': 'OK',
                  'position': it['position'] ?? 0,
                  'tags': const <Map<String, dynamic>>[],
                },
            ],
            'tags': const <Map<String, dynamic>>[],
          }),
          200,
        );
      });

      await http.runWithClient(() async {
        final (settings, c) = makeContainer(token: 'tok-1');
        addTearDown(c.dispose);
        final journal = c.read(progressJournalProvider.notifier);
        await journal.ensureLoaded();
        journal.recordPosition('r1', const Duration(seconds: 10));

        // Repeated 503 doubles backoff: 1, 2, 4, 8, 16, 32, 64, 128, 256, 300, 300.
        final observed = <int>[];
        for (var i = 0; i < 11; i++) {
          await journal.flush(force: true);
          observed.add(journal.currentBackoffSeconds());
        }
        expect(observed, [1, 2, 4, 8, 16, 32, 64, 128, 256, 300, 300]);
        expect(journal.pendingCountForActiveTenant(), 1);

        // notifyServerReachable resets backoff immediately.
        journal.notifyServerReachable();
        expect(journal.currentBackoffSeconds(), 0);

        // 422 logs + backs off without tight-looping.
        mode = '422';
        await journal.flush(force: true);
        expect(journal.currentBackoffSeconds(), 1);
        journal.notifyServerReachable();

        // 403 triggers serverAccess rejected -> canPoll == false -> subsequent flush is skipped!
        mode = '403';
        await journal.flush(force: true);
        expect(c.read(serverAccessProvider).rejected, isTrue);
        expect(c.read(serverAccessProvider).canPoll, isFalse);

        final countBeforePausedFlush = requests;
        await journal.flush(force: true);
        expect(requests, countBeforePausedFlush, reason: 'flush must remain paused while !canPoll');
        expect(journal.pendingCountForActiveTenant(), 1);

        // Restoring access (e.g., server accepts token again) unblocks flushing.
        mode = '200';
        c.read(serverAccessProvider.notifier).answered('https://server.test', 'tok-1', 200);
        expect(c.read(serverAccessProvider).canPoll, isTrue);
        await journal.flush(force: true);
        expect(journal.pendingCountForActiveTenant(), 0);
        // Changing token also resets serverAccess cleanly.
        settings.updateAuth(token: 'tok-2');
        await Future<void>.delayed(Duration.zero);
        expect(c.read(serverAccessProvider).canPoll, isTrue);
      }, () => client);
    });

    test('404 triggers per-account_key legacy fallback draining scalars (finished:false) and tags, while another tenant uses batch', () async {
      writeRecording(RecordingInfo(id: 'r1', title: 'R1'));
      final calls = <(String, String, String?)>[];

      final client = MockClient((req) async {
        final token = req.headers['Authorization'];
        calls.add((req.method, req.url.path, req.body.isEmpty ? null : req.body));

        if (token == 'old-server-tok') {
          if (req.method == 'PUT' && req.url.path == '/api/recordings/progress') {
            return http.Response('not found', 404);
          }
          if (req.method == 'PUT' && req.url.path == '/api/recordings/r1/position') {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            expect(body['finished'], isFalse, reason: 'legacy fallback must pass finished:false');
            return http.Response('', 200);
          }
          if (req.method == 'PUT' && req.url.path == '/api/recordings/r1/seen') {
            return http.Response('', 200);
          }
          if (req.method == 'PUT' && req.url.path == '/api/recordings/r1/hidden') {
            return http.Response('', 200);
          }
          if (req.method == 'DELETE' && req.url.path == '/api/recordings/r1/tags/t-old') {
            return http.Response('', 200);
          }
          if (req.method == 'PUT' && req.url.path == '/api/recordings/r1/tags/t-add') {
            return http.Response('', 200);
          }
          if (req.method == 'POST' && req.url.path == '/api/recordings/r1/tags') {
            return http.Response(
              jsonEncode({'id': 'srv-new', 'name': 'OfflineTag', 'recording_count': 1}),
              200,
            );
          }
        }

        if (token == 'new-server-tok' && req.method == 'PUT' && req.url.path == '/api/recordings/progress') {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'id': 'r2',
                  'found': true,
                  'applied': true,
                  'tags_applied': false,
                  'progress_tag': 'NEW_TAG',
                  'position': 88,
                  'tags': const <Map<String, dynamic>>[],
                },
              ],
              'tags': const <Map<String, dynamic>>[],
            }),
            200,
          );
        }

        return http.Response('', 500);
      });

      await http.runWithClient(() async {
        final (settings, c) = makeContainer(token: 'old-server-tok');
        addTearDown(c.dispose);
        final journal = c.read(progressJournalProvider.notifier);
        await journal.ensureLoaded();

        journal.recordPosition('r1', const Duration(seconds: 44));
        journal.recordSeen('r1', true);
        journal.recordHidden('r1', true);
        journal.recordTagDetach('r1', 't-old');
        journal.recordTagAttach('r1', const TagRef(id: 't-add', name: 'Existing'));
        journal.recordTagAttachByName('r1', 'OfflineTag');

        await journal.flush(force: true);
        expect(journal.pendingCountForActiveTenant(), 0);
        expect(
          journal.isLegacyFallbackForAccount(computeMediaSyncScopeKey('https://server.test', 'old-server-tok')),
          isTrue,
        );
        expect(calls.map((c) => '${c.$1} ${c.$2}'), containsAll([
          'PUT /api/recordings/progress',
          'PUT /api/recordings/r1/position',
          'PUT /api/recordings/r1/seen',
          'PUT /api/recordings/r1/hidden',
          'DELETE /api/recordings/r1/tags/t-old',
          'PUT /api/recordings/r1/tags/t-add',
          'POST /api/recordings/r1/tags',
        ]));

        // Switch to another tenant on an upgraded server -> MUST still use batch endpoint!
        settings.updateAuth(token: 'new-server-tok');
        await Future<void>.delayed(Duration.zero);
        expect(
          journal.isLegacyFallbackForAccount(computeMediaSyncScopeKey('https://server.test', 'new-server-tok')),
          isFalse,
        );
        calls.clear();
        journal.recordPosition('r2', const Duration(seconds: 88));
        await journal.flush(force: true);
        expect(calls.map((c) => '${c.$1} ${c.$2}'), ['PUT /api/recordings/progress']);
        expect(journal.pendingCountForActiveTenant(), 0);
      }, () => client);
    });
  });

  group('C3 scalar progress, seenAt preservation, sync merge, and Web direct HTTP', () {
    test('putPosition(finished:false) never clears seenAt; unsetSeen clears seenAt (AC-7)', () async {
      final originalSeen = DateTime.utc(2026, 12, 1, 10, 0, 0);
      writeRecording(RecordingInfo(
        id: 'r1',
        title: 'Seen Clip',
        position: 10,
        seenAt: originalSeen,
        progressTag: 'PT1',
      ));

      final (_, c) = makeContainer();
      addTearDown(c.dispose);
      c.listen(recordingProvider('r1'), (_, _) {});
      c.listen(rawMediaListProvider, (_, _) {});
      await c.read(recordingProvider('r1').future);
      await c.read(rawMediaListProvider.future);

      // Ordinary playback tick (finished: false) keeps seenAt intact and does NOT queue seen:false.
      await c.read(putPositionProvider('r1', const Duration(seconds: 120), false).future);
      expect(readRecording('r1').position, 120);
      expect(readRecording('r1').seenAt, originalSeen);
      expect(c.read(recordingProvider('r1')).requireValue.seenAt, originalSeen);
      expect(c.read(rawMediaListProvider).requireValue.single.seenAt, originalSeen);
      final entryAfterPlay = c.read(progressJournalProvider.notifier).debugEntryFor('r1')!;
      expect(entryAfterPlay.position, 120);
      expect(entryAfterPlay.seen, isNull);
      expect(entryAfterPlay.baseTag, 'PT1');

      // Re-watching to the end (finished: true) when already seen does NOT overwrite seenAt or queue seen:true.
      await c.read(putPositionProvider('r1', const Duration(seconds: 600), true).future);
      expect(readRecording('r1').seenAt, originalSeen);
      expect(c.read(progressJournalProvider.notifier).debugEntryFor('r1')!.seen, isNull);

      // Explicit unsetSeen clears seenAt across disk, recordingProvider, rawMediaListProvider, and queues seen:false.
      await c.read(unsetSeenProvider('r1').future);
      expect(readRecording('r1').seenAt, isNull);
      expect(c.read(recordingProvider('r1')).requireValue.seenAt, isNull);
      expect(c.read(rawMediaListProvider).requireValue.single.seenAt, isNull);
      expect(c.read(progressJournalProvider.notifier).debugEntryFor('r1')!.seen, isFalse);
    });

    test('unsent offline progress and flags survive RecordingNotifier._pullFromServer and RawMediaListNotifier sync (AC-6)', () async {
      writeRecording(RecordingInfo(id: 'r1', title: 'Clip 1', position: 10, progressTag: 'PT1'));

      final client = MockClient((req) async {
        if (req.url.path == '/api/recordings/sync') {
          return http.Response(
            jsonEncode({
              'cursor': '2026-12-28T10:00:00Z',
              'fs_etag': 'fs1',
              'total_count': 1,
              'has_more': false,
              'recordings': [
                {
                  'id': 'r1',
                  'title': 'Updated Title From Server',
                  'position': 10,
                  'progress_tag': 'PT1',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.path == '/api/recordings/r1') {
          return http.Response(
            jsonEncode({
              'id': 'r1',
              'title': 'Updated Title From Server',
              'position': 10,
              'progress_tag': 'PT1',
            }),
            200,
          );
        }
        if (req.url.path == '/api/tags') {
          return http.Response('[]', 200);
        }
        return http.Response('', 404);
      });

      await http.runWithClient(() async {
        final (_, c) = makeContainer();
        addTearDown(c.dispose);
        c.listen(recordingProvider('r1'), (_, _) {});
        c.listen(rawMediaListProvider, (_, _) {});
        await c.read(recordingProvider('r1').future);
        await c.read(rawMediaListProvider.future);

        await c.read(putPositionProvider('r1', const Duration(seconds: 245), false).future);
        await c.read(setHiddenProvider('r1').future);

        // Server poll returns stale position 10 & hidden_at null, but new title.
        await c.read(recordingProvider('r1').notifier).refreshFromServer();
        final afterRecPull = c.read(recordingProvider('r1')).requireValue;
        expect(afterRecPull.title, 'Updated Title From Server');
        expect(afterRecPull.position, 245);
        expect(afterRecPull.hiddenAt, isNotNull);

        // RawMediaListNotifier cold-start / steady-state sync also preserves unsent local state.
        await c.read(rawMediaListProvider.notifier).refreshFromServer(force: true);
        final afterListSync = c.read(rawMediaListProvider).requireValue.single;
        expect(afterListSync.title, 'Updated Title From Server');
        expect(afterListSync.position, 245);
        expect(afterListSync.hiddenAt, isNotNull);
        expect(readRecording('r1').position, 245);
        expect(readRecording('r1').hiddenAt, isNotNull);
      }, () => client);
    });

    test('Web platform retains direct HTTP calls for putPosition, setSeen, unsetSeen, setHidden, unsetHidden', () async {
      isProgressJournalWebPlatform = () => true;
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        return http.Response('', 200);
      });

      await http.runWithClient(() async {
        final (_, c) = makeContainer();
        addTearDown(c.dispose);

        await c.read(putPositionProvider('r1', const Duration(seconds: 30), false).future);
        await c.read(setSeenProvider('r1').future);
        await c.read(unsetSeenProvider('r1').future);
        await c.read(setHiddenProvider('r1').future);
        await c.read(unsetHiddenProvider('r1').future);

        expect(calls, [
          'PUT /api/recordings/r1/position',
          'PUT /api/recordings/r1/seen',
          'DELETE /api/recordings/r1/seen',
          'PUT /api/recordings/r1/hidden',
          'DELETE /api/recordings/r1/hidden',
        ]);
      }, () => client);
    });
  });

  group('C4 offline tag editing & catalog reconciliation', () {
    test('offline tag creation/reuse/filter reconciles local: IDs to server IDs without bumping _catalogEpoch (AC-3)', () async {
      writeTagsCatalog(const [Tag(id: 't1', name: 'News', recordingCount: 1)]);
      writeRecording(RecordingInfo(id: 'r1', title: 'Clip 1', tags: const [TagRef(id: 't1', name: 'News')]));
      writeRecording(RecordingInfo(id: 'r2', title: 'Clip 2', tags: const []));

      final client = MockClient((req) async {
        if (req.method == 'PUT' && req.url.path == '/api/recordings/progress') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final items = (body['items'] as List).cast<Map<String, dynamic>>();
          return http.Response(
            jsonEncode({
              'results': [
                for (final it in items)
                  {
                    'id': it['id'],
                    'found': true,
                    'applied': false,
                    'tags_applied': true,
                    'progress_tag': 'PT',
                    'position': 0,
                    'tags': it['id'] == 'r1'
                        ? [
                            {'id': 'srv-flight', 'name': 'Flight'},
                            {'id': 't1', 'name': 'News'},
                          ]
                        : [
                            {'id': 'srv-flight', 'name': 'Flight'},
                          ],
                  },
              ],
              'tags': [
                {'id': 'srv-flight', 'name': 'Flight', 'recording_count': 2},
              ],
            }),
            200,
          );
        }
        throw http.ClientException('offline');
      });

      await http.runWithClient(() async {
        final (_, c) = makeContainer();
        addTearDown(c.dispose);
        c.listen(tagsProvider, (_, _) {});
        c.listen(rawMediaListProvider, (_, _) {});
        c.listen(recordingProvider('r1'), (_, _) {});
        c.listen(recordingProvider('r2'), (_, _) {});
        await c.read(tagsProvider.future);
        await c.read(rawMediaListProvider.future);
        await c.read(recordingProvider('r1').future);
        await c.read(recordingProvider('r2').future);

        final epochBefore = c.read(tagsProvider.notifier).currentMutationEpoch();

        // Create and attach 'Flight' offline on r1.
        final created = await c.read(tagsProvider.notifier).attachTagByName('r1', '  Flight  ');
        expect(created.id, 'local:flight');
        expect(created.name, 'Flight');
        expect(c.read(tagsProvider.notifier).currentMutationEpoch(), epochBefore,
            reason: 'offline recording tag edits must NOT bump _catalogEpoch');

        // Reuse the newly created local:flight tag on r2 via attachTag.
        await c.read(tagsProvider.notifier).attachTag('r2', created);
        expect(c.read(recordingProvider('r2')).requireValue.tags.map((t) => t.id), ['local:flight']);
        expect(c.read(tagsProvider).requireValue.tags.firstWhere((t) => t.id == 'local:flight').recordingCount, 2);

        // Filter library by the offline-created tag.
        c.read(mediaListFilterProvider.notifier).toggleTag('local:flight');
        expect(c.read(mediaListFilterProvider).selectedTagIds, {'local:flight'});
        expect((await c.read(mediaListProvider.future)).map((r) => r.id), unorderedEquals(['r1', 'r2']));

        // Flush reconciles local:flight -> srv-flight across catalog, filter, recordings, and disk!
        await c.read(progressJournalProvider.notifier).flush(force: true);

        expect(c.read(mediaListFilterProvider).selectedTagIds, {'srv-flight'});
        expect(c.read(tagsProvider).requireValue.tags.any((t) => t.id == 'local:flight'), isFalse);
        expect(c.read(tagsProvider).requireValue.tags.any((t) => t.id == 'srv-flight'), isTrue);
        expect(c.read(recordingProvider('r1')).requireValue.tags.map((t) => t.id), ['srv-flight', 't1']);
        expect(c.read(recordingProvider('r2')).requireValue.tags.map((t) => t.id), ['srv-flight']);
        expect(readRecording('r1').tags.map((t) => t.id), ['srv-flight', 't1']);
        expect(readRecording('r2').tags.map((t) => t.id), ['srv-flight']);
        // Active filtered view still shows both recordings seamlessly!
        expect((await c.read(mediaListProvider.future)).map((r) => r.id), unorderedEquals(['r1', 'r2']));
      }, () => client);
    });
  });

  group('C5 metadata cleanup preservation', () {
    test('LocalDataNotifier.cleanMetadata deletes cache dirs & tags.json while preserving progress_journal.json untouched', () async {
      writeRecording(RecordingInfo(id: 'r1', title: 'Clip 1'));
      writeTagsCatalog(const [Tag(id: 't1', name: 'News', recordingCount: 1)]);
      File(p.join(places.thumbnails().path, 'thumb1')).writeAsBytesSync([1, 2, 3]);
      File(p.join(places.downloads().path, 'dl1')).writeAsStringSync('{}');

      final (_, c) = makeContainer();
      addTearDown(c.dispose);
      c.listen(localDataProvider, (_, _) {});
      await c.read(localDataProvider.future);

      final journal = c.read(progressJournalProvider.notifier);
      await journal.ensureLoaded();
      journal.recordPosition('r1', const Duration(seconds: 321));
      journal.recordSeen('r1', true);
      await journal.persistNow();

      expect(places.progressJournalFile().existsSync(), isTrue);
      final beforeJournalBytes = places.progressJournalFile().readAsStringSync();

      // Clean metadata while offline (server refresh fails harmlessly in background).
      await http.runWithClient(() async {
        final cleaned = await c.read(localDataProvider.notifier).cleanMetadata();
        expect(cleaned, 1);
      }, () => MockClient((_) async => throw http.ClientException('offline')));

      // Cache files are wiped, cache dirs exist, and progress_journal.json is 100% intact!
      expect(places.recordings().listSync(), isEmpty);
      expect(places.thumbnails().listSync(), isEmpty);
      expect(places.downloads().listSync(), isEmpty);
      expect(places.tagsFile().existsSync(), isFalse);
      expect(places.progressJournalFile().existsSync(), isTrue);
      expect(places.progressJournalFile().readAsStringSync(), beforeJournalBytes);
    });
  });
}
