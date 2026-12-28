import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fuzzywuzzy/fuzzywuzzy.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:universal_platform/universal_platform.dart';

import '../model/download.dart';
import '../model/recording_info.dart';
import '../model/tag.dart';
import '../settings/settings_provider.dart';
import '../utils/logger_provider.dart';
import 'api_riverpod.dart';
import 'directories_riverpod.dart';
import 'exceptions.dart';
import 'local_json.dart';
import 'media_sync_api.dart';
import 'media_sync_store.dart';
import 'progress_journal_riverpod.dart';
import 'recording_riverpod.dart';
import 'tags_riverpod.dart';

part 'media_list_riverpod.g.dart';

/// Test seam to exercise both native and Web code paths in VM unit tests.
@visibleForTesting
bool Function() isMediaListWebPlatform = () => UniversalPlatform.isWeb;

/// Optional test hook invoked whenever [RawMediaListNotifier] reads recordings
/// from disk, used to verify zero disk reads on filter/search updates and
/// after incremental server pulls.
@visibleForTesting
void Function()? onMediaListDiskRead;

/// Optional test hook invoked whenever [RawMediaListNotifier] writes a
/// recording JSON file to disk, used to verify exact delta disk write counts.
@visibleForTesting
void Function(String recordingId)? onMediaListDiskWrite;

const Object _filterSentinel = Object();

/// Ephemeral session filter state for [MediaListView]. Resets on app restart.
class MediaListFilter {
  final Set<String> selectedTagIds;
  final bool untaggedOnly;
  final String? extractor;
  final String? mediaKind;
  final String searchPhrase;

  const MediaListFilter({
    this.selectedTagIds = const {},
    this.untaggedOnly = false,
    this.extractor,
    this.mediaKind,
    this.searchPhrase = '',
  });

  bool get hasActiveSessionFilters =>
      selectedTagIds.isNotEmpty ||
      untaggedOnly ||
      extractor != null ||
      mediaKind != null ||
      searchPhrase.trim().isNotEmpty;

  int get activeFilterCount {
    var count = selectedTagIds.length;
    if (untaggedOnly) count++;
    if (extractor != null) count++;
    if (mediaKind != null) count++;
    if (searchPhrase.trim().isNotEmpty) count++;
    return count;
  }

  MediaListFilter copyWith({
    Set<String>? selectedTagIds,
    bool? untaggedOnly,
    Object? extractor = _filterSentinel,
    Object? mediaKind = _filterSentinel,
    String? searchPhrase,
  }) =>
      MediaListFilter(
        selectedTagIds: selectedTagIds ?? this.selectedTagIds,
        untaggedOnly: untaggedOnly ?? this.untaggedOnly,
        extractor: identical(extractor, _filterSentinel) ? this.extractor : extractor as String?,
        mediaKind: identical(mediaKind, _filterSentinel) ? this.mediaKind : mediaKind as String?,
        searchPhrase: searchPhrase ?? this.searchPhrase,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MediaListFilter &&
          setEquals(other.selectedTagIds, selectedTagIds) &&
          other.untaggedOnly == untaggedOnly &&
          other.extractor == extractor &&
          other.mediaKind == mediaKind &&
          other.searchPhrase == searchPhrase);

  @override
  int get hashCode => Object.hash(
        Object.hashAllUnordered(selectedTagIds),
        untaggedOnly,
        extractor,
        mediaKind,
        searchPhrase,
      );
}

/// Pure multi-facet filtering, sorting, and fuzzy search over cached recordings.
///
/// Structured facets combine with logical AND; multiple selected user tags
/// combine with logical OR. `withServerFile` applies on both native and Web;
/// `withLocalFile` applies only on native.
List<RecordingInfo> filterAndSortRecordings({
  required List<RecordingInfo> recordings,
  required bool showSeen,
  required bool showHidden,
  required bool withServerFile,
  required bool withLocalFile,
  required String sortBy,
  required MediaListFilter filter,
  bool isWeb = false,
}) {
  final extractorLower = filter.extractor?.toLowerCase();
  final filtered = recordings.where((r) {
    if (!showSeen && r.seenAt != null) return false;
    if (!showHidden && r.hiddenAt != null) return false;
    if (withServerFile && !r.hasFile) return false;
    if (!isWeb && withLocalFile && !r.hasLocalFile) return false;
    if (filter.mediaKind != null && r.mediaKind != filter.mediaKind) return false;
    if (extractorLower != null && r.extractor.toLowerCase() != extractorLower) return false;
    if (filter.untaggedOnly && r.tags.isNotEmpty) return false;
    if (filter.selectedTagIds.isNotEmpty && !r.tags.any((t) => filter.selectedTagIds.contains(t.id))) {
      return false;
    }
    return true;
  }).toList();

  final epoch = DateTime.fromMillisecondsSinceEpoch(0);
  filtered.sort((a, b) {
    if (sortBy == 'updated_at') {
      return (b.updatedAt ?? epoch).compareTo(a.updatedAt ?? epoch);
    }
    return (b.createdAt ?? epoch).compareTo(a.createdAt ?? epoch);
  });

  final phrase = filter.searchPhrase.trim();
  if (phrase.isEmpty) {
    return filtered;
  }

  return extractAllSorted<RecordingInfo>(
    query: phrase,
    choices: filtered,
    getter: (r) =>
        '${r.title} ${r.uploader} ${r.extractor} ${r.webpageUrl} ${r.tags.map((t) => t.name).join(' ')}',
    cutoff: 50,
  ).map((e) => e.choice).toList();
}

@Riverpod(keepAlive: true)
class MediaListFilterNotifier extends _$MediaListFilterNotifier {
  @override
  MediaListFilter build() => const MediaListFilter();

  void toggleTag(String tagId) {
    final next = {...state.selectedTagIds};
    if (!next.remove(tagId)) {
      next.add(tagId);
    }
    state = state.copyWith(
      selectedTagIds: next,
      untaggedOnly: next.isNotEmpty ? false : state.untaggedOnly,
    );
  }

  void toggleUntagged() {
    final nextUntagged = !state.untaggedOnly;
    state = state.copyWith(
      untaggedOnly: nextUntagged,
      selectedTagIds: nextUntagged ? const {} : state.selectedTagIds,
    );
  }

  void setExtractor(String? extractor) {
    final normalized = (extractor != null && extractor.trim().isNotEmpty) ? extractor.trim() : null;
    state = state.copyWith(extractor: normalized);
  }

  void toggleMediaKind(String kind) {
    final next = state.mediaKind == kind ? null : kind;
    state = state.copyWith(mediaKind: next);
  }

  void setMediaKind(String? kind) {
    state = state.copyWith(mediaKind: kind);
  }

  void setSearchPhrase(String phrase) {
    if (state.searchPhrase == phrase) return;
    state = state.copyWith(searchPhrase: phrase);
  }

  void removeTagIds(Set<String> tagIds) {
    if (tagIds.isEmpty || state.selectedTagIds.isEmpty) return;
    final next = state.selectedTagIds.difference(tagIds);
    if (next.length == state.selectedTagIds.length) return;
    state = state.copyWith(selectedTagIds: next);
  }

  /// Replaces a reconciled temporary `local:` tag ID with its real server ID in
  /// [MediaListFilter.selectedTagIds] so an active tag filter stays intact.
  void replaceTagId(String oldTagId, String newTagId) {
    if (oldTagId == newTagId || !state.selectedTagIds.contains(oldTagId)) return;
    final next = {...state.selectedTagIds}
      ..remove(oldTagId)
      ..add(newTagId);
    state = state.copyWith(selectedTagIds: next);
  }

  void resetSessionFilters() {
    state = const MediaListFilter();
  }
}

/// Cached unfiltered source of recordings. Decouples disk/Web I/O from
/// reactive in-memory filtering in [MediaListNotifier].
@Riverpod(keepAlive: true)
class RawMediaListNotifier extends _$RawMediaListNotifier {
  static const limit = MediaListNotifier.limit;
  static const _coldStartFirstPageLimit = 50;
  static const _nativeSyncPageLimit = 100;
  static const _webSyncPageLimit = 500;

  bool get _useIncludeDetails => !isMediaListWebPlatform();
  int get _syncPageLimit => isMediaListWebPlatform() ? _webSyncPageLimit : _nativeSyncPageLimit;

  Future<void>? _inFlightSync;
  bool _pendingForcedRefresh = false;
  bool _syncSupported = true;
  bool _webInitialSyncDone = false;
  String? _activeScopeKey;
  Map<String, RecordingInfo> _recordingsById = <String, RecordingInfo>{};
  int _resetGeneration = 0;

  @override
  Future<List<RecordingInfo>> build() async {
    // Invalidate synchronously whenever serverUrl or token changes (never on
    // filter/sort/theme toggles, and never on initial AsyncLoading -> AsyncData).
    ref.listen(settingsProvider, (previous, next) {
      final prevVal = previous?.value;
      final nextVal = next.value;
      if (prevVal == null || nextVal == null) return;
      if (prevVal.serverUrl != nextVal.serverUrl || prevVal.token != nextVal.token) {
        ref.invalidateSelf();
      }
    });

    final loadedSettings = await ref.read(settingsProvider.future);
    if (!ref.mounted) return const [];
    final auth = (serverUrl: loadedSettings.serverUrl, token: loadedSettings.token);
    if (!ref.mounted) return const [];

    final scopeKey = computeMediaSyncScopeKey(auth.serverUrl, auth.token);
    final store = ref.read(mediaSyncStoreProvider);
    final storedState = await store.loadAny();
    if (!ref.mounted) return const [];

    final scopeChanged = (_activeScopeKey != null && _activeScopeKey != scopeKey) ||
        (storedState != null && storedState.scopeKey != scopeKey);

    if (scopeChanged) {
      _resetGeneration++;
      _syncSupported = true;
      _webInitialSyncDone = false;
      _recordingsById = <String, RecordingInfo>{};
      await store.clear();
      if (!isMediaListWebPlatform()) {
        final sp = await ref.read(storePlacesProvider.future);
        if (!ref.mounted) return const [];
        _wipeMetadataCacheDirs(sp);
      }
    }
    _activeScopeKey = scopeKey;

    if (isMediaListWebPlatform()) {
      return _fromWeb(scopeKey);
    }
    return _fromDisk();
  }

  bool _sameRecordingJson(RecordingInfo a, RecordingInfo b) =>
      jsonEncode(a.toJson()) == jsonEncode(b.toJson());

  Set<String> _listMediaFileNames(StorePlaces? sp) {
    if (sp == null || sp.mediaDir.isEmpty) return const <String>{};
    final mediaDir = sp.media();
    if (!mediaDir.existsSync()) return const <String>{};
    return mediaDir.listSync().whereType<File>().map((file) => p.basename(file.path)).toSet();
  }

  bool _hasAnyRecordingFilesOnDisk(StorePlaces sp) {
    if (sp.dataDir.isEmpty) return false;
    final recordingsDir = sp.recordings();
    if (!recordingsDir.existsSync()) return false;
    for (final entity in recordingsDir.listSync()) {
      if (entity is File) return true;
    }
    return false;
  }

  void _wipeDirContents(Directory dir, String label) {
    if (!dir.existsSync()) return;
    for (final entity in dir.listSync()) {
      try {
        entity.deleteSync(recursive: true);
      } catch (e, s) {
        AppLoggers.media.w('Failed to delete stale $label cache ${entity.path}', error: e, stackTrace: s);
      }
    }
  }

  void _wipeMetadataCacheDirs(StorePlaces sp) {
    if (sp.dataDir.isEmpty) return;
    _wipeDirContents(sp.recordings(), 'recording');
    _wipeDirContents(sp.downloads(), 'download');
  }

  RecordingInfo _mergePreservedFormats(RecordingInfo incoming, RecordingInfo? existing) {
    final incomingHasFormats = incoming.formats != null && incoming.formats!.isNotEmpty;
    final existingHasFormats = existing?.formats != null && existing!.formats!.isNotEmpty;
    if (!incomingHasFormats && existingHasFormats) {
      return incoming.copyWith(formats: existing.formats);
    }
    return incoming;
  }

  Future<void> _persistDownloadsToDisk(
    StorePlaces? sp,
    Iterable<Download>? downloads,
    bool Function() isTagsEpochFresh,
  ) async {
    if (sp == null || sp.dataDir.isEmpty || downloads == null) return;
    final downloadsDirPath = sp.downloads().path;
    for (final d in downloads) {
      if (!isTagsEpochFresh()) return;
      if (d.id.isEmpty) continue;
      await writeLocalJson(
        File(p.join(downloadsDirPath, d.id)),
        d.toJson(),
        flush: false,
      );
    }
  }

  Future<void> _markCachedDownloadsStale(StorePlaces sp, RecordingInfo rec) async {
    if (sp.dataDir.isEmpty || rec.downloads.isEmpty) return;
    final downloadsDirPath = sp.downloads().path;
    for (final did in rec.downloads) {
      if (did.isEmpty) continue;
      final f = File(p.join(downloadsDirPath, did));
      if (!f.existsSync()) continue;
      try {
        final raw = jsonDecode(f.readAsStringSync());
        if (raw is! Map<String, dynamic>) continue;
        final download = Download.fromJson(raw);
        if (download.status != 'ready') continue;
        await updateLocalJson(f, (json) {
          final latest = Download.fromJson(json);
          if (latest.status == 'ready') {
            latest.status = 'stale';
            latest.playable = false;
          }
          return latest.toJson();
        }, flush: false);
      } catch (e, s) {
        AppLoggers.media.w('Failed to mark cached download stale ${f.path}', error: e, stackTrace: s);
      }
    }
  }

  void _pruneStaleRecordingFiles(StorePlaces sp, Set<String> seenIds) {
    if (sp.dataDir.isEmpty) return;
    final recordingsDir = sp.recordings();
    if (!recordingsDir.existsSync()) return;
    for (final entity in recordingsDir.listSync()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!seenIds.contains(name)) {
        try {
          entity.deleteSync();
        } catch (e, s) {
          AppLoggers.media.w('Failed to prune removed recording ${entity.path}', error: e, stackTrace: s);
        }
      }
    }
  }

  Future<void> _writeRecordingToDisk(StorePlaces sp, RecordingInfo recording) async {
    if (sp.dataDir.isEmpty) return;
    onMediaListDiskWrite?.call(recording.id);
    await writeLocalJson(
      File(p.join(sp.recordings().path, recording.id)),
      recording.toJson(),
      flush: false,
    );
  }

  Future<List<RecordingInfo>> _fromDisk() async {
    final stopwatch = Stopwatch()..start();
    try {
      final sp = await ref.watch(storePlacesProvider.future);
      if (!ref.mounted) return const [];
      final journal = ref.read(progressJournalProvider.notifier);
      await journal.ensureLoaded();
      if (!ref.mounted) return const [];
      final recordings = _readAllFromDisk(sp);
      _recordingsById = {for (final r in recordings) r.id: journal.merge(r)};
      return _recordingsById.values.toList();
    } catch (e, s) {
      AppLoggers.media.e('Failed to load recordings from disk', error: e, stackTrace: s);
      rethrow;
    } finally {
      AppLoggers.media.d('Load raw recordings from disk: elapsed=${stopwatch.elapsed}');
    }
  }

  List<RecordingInfo> _readAllFromDisk(StorePlaces sp) {
    if (sp.dataDir.isEmpty) return const [];
    onMediaListDiskRead?.call();
    final recordingsDir = sp.recordings();
    final recordings = <RecordingInfo>[];
    final list = recordingsDir.existsSync() ? recordingsDir.listSync() : <FileSystemEntity>[];
    final mediaNames = _listMediaFileNames(sp);

    for (final entity in list) {
      if (entity is! File) continue;
      try {
        final recording = RecordingInfo.fromJson(jsonDecode(entity.readAsStringSync()));
        if (recording.id.isEmpty) throw const FormatException('Recording has no ID');
        recording.hasLocalFile = recording.hasLocalFile || recording.files.any(mediaNames.contains);
        recordings.add(recording);
      } catch (e, s) {
        AppLoggers.media.w('Skipping unreadable recording ${entity.path}', error: e, stackTrace: s);
      }
    }
    return recordings;
  }

  /// Web startup uses the same progressive cold-start sync as native: page 1
  /// (`limit=50`) resolves [build] immediately so the newest recordings render
  /// right away, while remaining pages (`limit=500`) backfill in the background
  /// under the single-flight guard [_inFlightSync].
  Future<List<RecordingInfo>> _fromWeb(String scopeKey) async {
    final stopwatch = Stopwatch()..start();
    final container = ref.container;
    final store = container.read(mediaSyncStoreProvider);
    final tagsNotifier = container.read(tagsProvider.notifier);
    final startTagEpoch = tagsNotifier.currentMutationEpoch();
    final startGeneration = _resetGeneration;

    bool isTagsEpochFresh() =>
        tagsNotifier.currentMutationEpoch() == startTagEpoch &&
        !tagsNotifier.hasInFlightMutation() &&
        _resetGeneration == startGeneration &&
        _activeScopeKey == scopeKey;

    final syncCompleter = Completer<void>();
    _inFlightSync = syncCompleter.future;
    var handedOffToBackfill = false;

    try {
      if (!_syncSupported) {
        final list = await container.read(listRecordingsProvider(0, limit).future);
        if (list.any((r) => r.id.isEmpty)) {
          throw const FormatException('Server recording has no ID');
        }
        _recordingsById = {for (final r in list) r.id: r};
        _webInitialSyncDone = true;
        return _recordingsById.values.toList();
      }

      RecordingsSyncPage page1;
      try {
        page1 = await fetchRecordingsSync(ref, limit: _coldStartFirstPageLimit);
      } on SyncEndpointUnsupportedError {
        _syncSupported = false;
        final list = await container.read(listRecordingsProvider(0, limit).future);
        if (list.any((r) => r.id.isEmpty)) {
          throw const FormatException('Server recording has no ID');
        }
        _recordingsById = {for (final r in list) r.id: r};
        _webInitialSyncDone = true;
        return _recordingsById.values.toList();
      }

      final initialCursor = page1.cursor;
      final seenIds = <String>{};
      final nextMap = <String, RecordingInfo>{};
      for (final r in page1.recordings) {
        seenIds.add(r.id);
        nextMap[r.id] = r;
      }
      _recordingsById = nextMap;
      final page1Snapshot = _recordingsById.values.toList();

      if (!page1.hasMore) {
        _webInitialSyncDone = true;
        await store.save(MediaSyncState(
          scopeKey: scopeKey,
          cursor: initialCursor.isEmpty ? null : initialCursor,
          etag: null,
          fsEtag: page1.fsEtag.isEmpty ? null : page1.fsEtag,
          initialSyncComplete: true,
        ));
        return page1Snapshot;
      }

      handedOffToBackfill = true;
      unawaited(Future<void>.microtask(
        () => _finishWebBackfill(
          scopeKey: scopeKey,
          store: store,
          initialCursor: initialCursor,
          page1: page1,
          seenIds: seenIds,
          isTagsEpochFresh: isTagsEpochFresh,
          syncCompleter: syncCompleter,
        ),
      ));
      return page1Snapshot;
    } catch (e, s) {
      AppLoggers.media.e('Failed to load recordings from server', error: e, stackTrace: s);
      rethrow;
    } finally {
      AppLoggers.media.d('Load raw recordings from server: elapsed=${stopwatch.elapsed}');
      if (!handedOffToBackfill) {
        if (identical(_inFlightSync, syncCompleter.future)) {
          _inFlightSync = null;
        }
        if (!syncCompleter.isCompleted) {
          syncCompleter.complete();
        }
      }
    }
  }

  Future<void> _finishWebBackfill({
    required String scopeKey,
    required MediaSyncStore store,
    required String initialCursor,
    required RecordingsSyncPage page1,
    required Set<String> seenIds,
    required bool Function() isTagsEpochFresh,
    required Completer<void> syncCompleter,
  }) async {
    final container = ref.container;
    try {
      var currentPage = page1;
      var lastFsEtag = page1.fsEtag;

      while (currentPage.hasMore) {
        if (currentPage.nextAfterCreatedAt.isEmpty || currentPage.nextAfterId.isEmpty) {
          break;
        }
        currentPage = await fetchRecordingsSync(
          ref,
          afterCreatedAt: currentPage.nextAfterCreatedAt,
          afterId: currentPage.nextAfterId,
          limit: _webSyncPageLimit,
        );
        if (!ref.mounted || !isTagsEpochFresh()) return;

        if (currentPage.fsEtag.isNotEmpty) {
          lastFsEtag = currentPage.fsEtag;
        }
        for (final r in currentPage.recordings) {
          seenIds.add(r.id);
          _recordingsById[r.id] = r;
        }

        // Wait for build() to install page 1 before emitting page 2+.
        if (!state.hasValue) {
          try {
            await future;
          } catch (_) {
            return;
          }
          if (!ref.mounted || !isTagsEpochFresh()) return;
        }
        state = AsyncValue.data(_recordingsById.values.toList());
      }

      if (!ref.mounted || !isTagsEpochFresh()) return;

      final removedIds = _recordingsById.keys.where((id) => !seenIds.contains(id)).toList();
      for (final id in removedIds) {
        _recordingsById.remove(id);
      }
      _webInitialSyncDone = true;
      await store.save(MediaSyncState(
        scopeKey: scopeKey,
        cursor: initialCursor.isEmpty ? null : initialCursor,
        etag: null,
        fsEtag: lastFsEtag.isEmpty ? null : lastFsEtag,
        initialSyncComplete: true,
      ));
      if (removedIds.isNotEmpty && ref.mounted && isTagsEpochFresh()) {
        state = AsyncValue.data(_recordingsById.values.toList());
      }

      try {
        await container.read(tagsProvider.notifier).refreshFromServer();
      } catch (e, s) {
        AppLoggers.media.w('Tag catalog refresh after web backfill failed', error: e, stackTrace: s);
      }
    } on HttpStatusError {
      // Already logged by fetchRecordingsSync; keep page 1 visible.
    } catch (e, s) {
      AppLoggers.media.e('Web progressive backfill failed', error: e, stackTrace: s);
      try {
        await container.read(tagsProvider.notifier).markOffline();
      } catch (_) {
        // Ignore if container was disposed mid-backfill.
      }
    } finally {
      try {
        while (_pendingForcedRefresh && ref.mounted) {
          _pendingForcedRefresh = false;
          await _runSyncPass(force: true);
        }
      } finally {
        if (identical(_inFlightSync, syncCompleter.future)) {
          _inFlightSync = null;
        }
        if (!syncCompleter.isCompleted) {
          syncCompleter.complete();
        }
      }
    }
  }

  /// Clears in-memory recording cache and sync flags ahead of a clean metadata
  /// reload (`LocalDataNotifier.cleanMetadata()`).
  void resetForCleanMetadata() {
    _resetGeneration++;
    _recordingsById = <String, RecordingInfo>{};
    _syncSupported = true;
    _webInitialSyncDone = false;
    if (ref.mounted) {
      state = const AsyncValue.data(<RecordingInfo>[]);
    }
  }

  Future<void> refreshFromServer({bool force = false}) async {
    if (_inFlightSync != null) {
      final currentSettings = ref.read(settingsProvider).value;
      final currentScopeKey = currentSettings != null
          ? computeMediaSyncScopeKey(currentSettings.serverUrl, currentSettings.token)
          : null;
      final scopeSwitched = currentScopeKey != null &&
          _activeScopeKey != null &&
          currentScopeKey != _activeScopeKey;
      if (!scopeSwitched) {
        if (!force) {
          return;
        }
        _pendingForcedRefresh = true;
        while (_inFlightSync != null) {
          await _inFlightSync;
        }
        return;
      }
      // Scope switched while a request to the previous server/token is still
      // in flight: detach the stale single-flight future and start immediately.
      _resetGeneration++;
      _inFlightSync = null;
      _pendingForcedRefresh = false;
    }

    final completer = Completer<void>();
    _inFlightSync = completer.future;
    try {
      await _runSyncPass(force: force);
      while (_pendingForcedRefresh && ref.mounted) {
        _pendingForcedRefresh = false;
        await _runSyncPass(force: true);
      }
    } finally {
      if (identical(_inFlightSync, completer.future)) {
        _inFlightSync = null;
      }
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  Future<void> _runSyncPass({required bool force}) async {
    final container = ref.container;
    final tagsNotifier = container.read(tagsProvider.notifier);
    final startTagEpoch = tagsNotifier.currentMutationEpoch();
    final startGeneration = _resetGeneration;

    bool isTagsEpochFresh() =>
        tagsNotifier.currentMutationEpoch() == startTagEpoch &&
        !tagsNotifier.hasInFlightMutation() &&
        _resetGeneration == startGeneration;

    // Ensure initial disk load has populated _recordingsById before deciding
    // between cold start and steady-state delta sync.
    if (!isMediaListWebPlatform() && !state.hasValue) {
      try {
        await future;
      } catch (_) {
        // Proceed with server sync even if initial disk load errored.
      }
    }

    try {
      final settings = await container.read(settingsProvider.future);
      final scopeKey = computeMediaSyncScopeKey(settings.serverUrl, settings.token);
      final store = container.read(mediaSyncStoreProvider);
      final sp = isMediaListWebPlatform() ? null : await container.read(storePlacesProvider.future);
      if (!isMediaListWebPlatform()) {
        await container.read(progressJournalProvider.notifier).ensureLoaded();
      }

      final storedAny = await store.loadAny();
      final scopeChanged = (_activeScopeKey != null && _activeScopeKey != scopeKey) ||
          (storedAny != null && storedAny.scopeKey != scopeKey);
      if (scopeChanged) {
        _syncSupported = true;
        _webInitialSyncDone = false;
        _recordingsById = <String, RecordingInfo>{};
        await store.clear();
        if (sp != null) {
          _wipeMetadataCacheDirs(sp);
        }
        _activeScopeKey = scopeKey;
        if (ref.mounted && isTagsEpochFresh()) {
          state = const AsyncValue.data(<RecordingInfo>[]);
        }
      } else {
        _activeScopeKey ??= scopeKey;
      }

      if (!_syncSupported) {
        await _runFallbackListSync(sp: sp, isTagsEpochFresh: isTagsEpochFresh);
      } else {
        final syncState = await store.load(scopeKey);
        final localCacheEmpty = isMediaListWebPlatform()
            ? !_webInitialSyncDone
            : (sp != null && sp.dataDir.isNotEmpty && !_hasAnyRecordingFilesOnDisk(sp));
        final needsColdStart = !syncState.initialSyncComplete ||
            syncState.cursor == null ||
            syncState.cursor!.isEmpty ||
            localCacheEmpty;

        if (needsColdStart) {
          await _runColdStartSync(
            scopeKey: scopeKey,
            store: store,
            sp: sp,
            isTagsEpochFresh: isTagsEpochFresh,
          );
        } else {
          await _runSteadyStateSync(
            scopeKey: scopeKey,
            syncState: syncState,
            store: store,
            sp: sp,
            force: force,
            isTagsEpochFresh: isTagsEpochFresh,
          );
        }
      }

      // Notify progress journal that the server answered successfully so any
      // backoff resets and queued offline edits flush immediately.
      if (!isMediaListWebPlatform()) {
        container.read(progressJournalProvider.notifier).notifyServerReachable();
      }

      // Refresh tag catalog after recordings succeed (so a 401/offline on
      // /api/recordings/sync never fires an extra request).
      try {
        await container.read(tagsProvider.notifier).refreshFromServer();
      } catch (e, s) {
        AppLoggers.media.w('Tag catalog refresh after list refresh failed', error: e, stackTrace: s);
      }
    } on HttpStatusError {
      // HTTP error (e.g., 401/500) already logged by sync/list API. Keep
      // cached data without falsely marking tags offline.
    } catch (e, s) {
      AppLoggers.media.e('Failed to pull recordings from server', error: e, stackTrace: s);
      // Network/timeout/parse failure: keep cached data and mark tag catalog
      // offline so mutation controls reflect lost connectivity on native.
      try {
        await container.read(tagsProvider.notifier).markOffline();
      } catch (_) {
        // Ignore if container was disposed mid-refresh.
      }
    }
  }

  Future<void> _runColdStartSync({
    required String scopeKey,
    required MediaSyncStore store,
    required StorePlaces? sp,
    required bool Function() isTagsEpochFresh,
  }) async {
    RecordingsSyncPage page1;
    try {
      page1 = await fetchRecordingsSync(
        ref,
        limit: _coldStartFirstPageLimit,
        includeDetails: _useIncludeDetails,
      );
    } on SyncEndpointUnsupportedError {
      _syncSupported = false;
      await _runFallbackListSync(sp: sp, isTagsEpochFresh: isTagsEpochFresh);
      return;
    }

    if (!isTagsEpochFresh()) return;

    final initialCursor = page1.cursor;
    var lastFsEtag = page1.fsEtag;
    final seenIds = <String>{};

    await _applyColdStartPage(
      page1.recordings,
      downloads: page1.downloads,
      seenIds: seenIds,
      sp: sp,
      isTagsEpochFresh: isTagsEpochFresh,
    );
    if (!isTagsEpochFresh()) return;

    if (ref.mounted) {
      state = AsyncValue.data(_recordingsById.values.toList());
    }

    var currentPage = page1;
    while (currentPage.hasMore) {
      if (currentPage.nextAfterCreatedAt.isEmpty || currentPage.nextAfterId.isEmpty) {
        break;
      }
      currentPage = await fetchRecordingsSync(
        ref,
        afterCreatedAt: currentPage.nextAfterCreatedAt,
        afterId: currentPage.nextAfterId,
        limit: _syncPageLimit,
        includeDetails: _useIncludeDetails,
      );
      if (!isTagsEpochFresh()) return;

      if (currentPage.fsEtag.isNotEmpty) {
        lastFsEtag = currentPage.fsEtag;
      }
      await _applyColdStartPage(
        currentPage.recordings,
        downloads: currentPage.downloads,
        seenIds: seenIds,
        sp: sp,
        isTagsEpochFresh: isTagsEpochFresh,
      );
      if (!isTagsEpochFresh()) return;

      if (ref.mounted) {
        state = AsyncValue.data(_recordingsById.values.toList());
      }
    }

    if (!isTagsEpochFresh()) return;

    final removedIds = _recordingsById.keys.where((id) => !seenIds.contains(id)).toList();
    for (final id in removedIds) {
      _recordingsById.remove(id);
    }
    if (sp != null && sp.dataDir.isNotEmpty) {
      _pruneStaleRecordingFiles(sp, seenIds);
    }
    if (removedIds.isNotEmpty && ref.mounted && isTagsEpochFresh()) {
      state = AsyncValue.data(_recordingsById.values.toList());
    }

    if (isMediaListWebPlatform()) {
      _webInitialSyncDone = true;
    }

    await store.save(MediaSyncState(
      scopeKey: scopeKey,
      cursor: initialCursor.isEmpty ? null : initialCursor,
      etag: null,
      fsEtag: lastFsEtag.isEmpty ? null : lastFsEtag,
      initialSyncComplete: true,
    ));
  }

  Future<void> _applyColdStartPage(
    List<RecordingInfo> recordings, {
    required List<Download>? downloads,
    required Set<String> seenIds,
    required StorePlaces? sp,
    required bool Function() isTagsEpochFresh,
  }) async {
    final mediaNames = (sp != null && recordings.isNotEmpty) ? _listMediaFileNames(sp) : const <String>{};
    final journal = !isMediaListWebPlatform() ? ref.container.read(progressJournalProvider.notifier) : null;
    for (final rec in recordings) {
      if (!isTagsEpochFresh()) return;
      seenIds.add(rec.id);
      final existing = _recordingsById[rec.id];
      final withFormats = _mergePreservedFormats(rec, existing);
      final merged = journal != null ? journal.merge(withFormats) : withFormats;
      if (sp != null) {
        merged.hasLocalFile = merged.files.any(mediaNames.contains);
      }
      final needsDiskWrite = sp != null &&
          sp.dataDir.isNotEmpty &&
          (existing == null ||
              !_sameRecordingJson(existing, merged) ||
              !File(p.join(sp.recordings().path, merged.id)).existsSync());
      _recordingsById[merged.id] = merged;
      if (needsDiskWrite) {
        await _writeRecordingToDisk(sp, merged);
      }
    }
    await _persistDownloadsToDisk(sp, downloads, isTagsEpochFresh);
  }

  Future<void> _runSteadyStateSync({
    required String scopeKey,
    required MediaSyncState syncState,
    required MediaSyncStore store,
    required StorePlaces? sp,
    required bool force,
    required bool Function() isTagsEpochFresh,
  }) async {
    RecordingsSyncPage page1;
    try {
      page1 = await fetchRecordingsSync(
        ref,
        since: syncState.cursor,
        fsEtag: syncState.fsEtag,
        limit: _syncPageLimit,
        ifNoneMatch: syncState.etag,
        includeDetails: _useIncludeDetails,
      );
    } on SyncEndpointUnsupportedError {
      _syncSupported = false;
      await _runFallbackListSync(sp: sp, isTagsEpochFresh: isTagsEpochFresh);
      return;
    }

    if (page1.notModified) {
      if (page1.etag != null && page1.etag != syncState.etag) {
        await store.save(syncState.copyWith(etag: page1.etag));
      }
      if (force) {
        await refreshLocalFileFlags();
      }
      return;
    }

    final page1Cursor = page1.cursor;
    final isSinglePage = !page1.hasMore;
    var lastFsEtag = page1.fsEtag;
    var lastTotalCount = page1.totalCount;
    Set<String>? latestServerFileIds = page1.serverFileIds;

    final deltaRecordings = <RecordingInfo>[...page1.recordings];
    final deltaDownloadsById = <String, Download>{
      if (page1.downloads != null)
        for (final d in page1.downloads!)
          if (d.id.isNotEmpty) d.id: d,
    };
    var currentPage = page1;

    while (currentPage.hasMore) {
      if (currentPage.nextAfterUpdatedAt.isEmpty || currentPage.nextAfterId.isEmpty) {
        break;
      }
      currentPage = await fetchRecordingsSync(
        ref,
        since: syncState.cursor,
        afterUpdatedAt: currentPage.nextAfterUpdatedAt,
        afterId: currentPage.nextAfterId,
        limit: _syncPageLimit,
        fsEtag: syncState.fsEtag,
        includeDetails: _useIncludeDetails,
      );
      deltaRecordings.addAll(currentPage.recordings);
      if (currentPage.downloads != null) {
        for (final d in currentPage.downloads!) {
          if (d.id.isNotEmpty) {
            deltaDownloadsById[d.id] = d;
          }
        }
      }
      if (currentPage.fsEtag.isNotEmpty) {
        lastFsEtag = currentPage.fsEtag;
      }
      lastTotalCount = currentPage.totalCount;
      if (currentPage.serverFileIds != null) {
        latestServerFileIds = currentPage.serverFileIds;
      }
    }

    if (!isTagsEpochFresh()) return;

    final deltaById = <String, RecordingInfo>{};
    for (final rec in deltaRecordings) {
      deltaById[rec.id] = rec;
    }

    final mediaNames = (sp != null && deltaById.isNotEmpty) ? _listMediaFileNames(sp) : const <String>{};
    final journal = !isMediaListWebPlatform() ? ref.container.read(progressJournalProvider.notifier) : null;
    var anyStateChanged = false;

    for (final rec in deltaById.values) {
      if (!isTagsEpochFresh()) return;
      final existing = _recordingsById[rec.id];
      final withFormats = _mergePreservedFormats(rec, existing);
      final merged = journal != null ? journal.merge(withFormats) : withFormats;
      if (sp != null) {
        merged.hasLocalFile = merged.files.any(mediaNames.contains);
      }
      final jsonChanged = existing == null || !_sameRecordingJson(existing, merged);
      final localFlagChanged = existing != null && existing.hasLocalFile != merged.hasLocalFile;
      if (jsonChanged || localFlagChanged) {
        _recordingsById[merged.id] = merged;
        anyStateChanged = true;
      }
      if (sp != null && sp.dataDir.isNotEmpty && jsonChanged) {
        await _writeRecordingToDisk(sp, merged);
      }
    }

    if (deltaDownloadsById.isNotEmpty) {
      await _persistDownloadsToDisk(sp, deltaDownloadsById.values, isTagsEpochFresh);
    }

    if (latestServerFileIds != null) {
      for (final entry in _recordingsById.entries.toList()) {
        if (!isTagsEpochFresh()) return;
        final rec = entry.value;
        final shouldHaveFile = latestServerFileIds.contains(rec.id);
        if (rec.hasFile != shouldHaveFile) {
          final flippedFromTrueToFalse = rec.hasFile && !shouldHaveFile;
          final flipped = rec.copyWith(hasFile: shouldHaveFile);
          _recordingsById[rec.id] = flipped;
          anyStateChanged = true;
          if (sp != null && sp.dataDir.isNotEmpty) {
            await _writeRecordingToDisk(sp, flipped);
            if (flippedFromTrueToFalse) {
              await _markCachedDownloadsStale(sp, flipped);
            }
          }
        }
      }
    }

    if (anyStateChanged && ref.mounted && isTagsEpochFresh()) {
      state = AsyncValue.data(_recordingsById.values.toList());
    }

    await store.save(MediaSyncState(
      scopeKey: scopeKey,
      cursor: page1Cursor.isNotEmpty ? page1Cursor : syncState.cursor,
      etag: isSinglePage ? page1.etag : null,
      fsEtag: lastFsEtag.isNotEmpty ? lastFsEtag : syncState.fsEtag,
      initialSyncComplete: true,
    ));

    if (lastTotalCount != _recordingsById.length) {
      AppLoggers.media.i(
        'Sync total_count mismatch (server=$lastTotalCount, local=${_recordingsById.length}); '
        'running full reconciliation',
      );
      await store.save(MediaSyncState.empty(scopeKey));
      if (!isTagsEpochFresh()) return;
      await _runColdStartSync(
        scopeKey: scopeKey,
        store: store,
        sp: sp,
        isTagsEpochFresh: isTagsEpochFresh,
      );
      return;
    }

    if (force) {
      await refreshLocalFileFlags();
    }
  }

  /// Fallback for older servers returning `404` on `GET /api/recordings/sync`.
  ///
  /// Uses canonical JSON comparison to write ONLY new or modified files to
  /// disk and merges in memory without calling [_readAllFromDisk].
  Future<void> _runFallbackListSync({
    required StorePlaces? sp,
    required bool Function() isTagsEpochFresh,
  }) async {
    final container = ref.container;
    final recordings = await container.refresh(listRecordingsProvider(0, limit).future);
    if (recordings.any((r) => r.id.isEmpty)) {
      throw const FormatException('Server recording has no ID');
    }
    if (!isTagsEpochFresh()) return;

    if (isMediaListWebPlatform()) {
      _recordingsById = {for (final r in recordings) r.id: r};
      _webInitialSyncDone = true;
      if (ref.mounted && isTagsEpochFresh()) {
        state = AsyncValue.data(_recordingsById.values.toList());
      }
      return;
    }

    final mediaNames = (sp != null && recordings.isNotEmpty) ? _listMediaFileNames(sp) : const <String>{};
    final journal = !isMediaListWebPlatform() ? container.read(progressJournalProvider.notifier) : null;
    var anyChanged = false;

    for (final rec in recordings) {
      if (!isTagsEpochFresh()) return;
      final existing = _recordingsById[rec.id];
      final withFormats = _mergePreservedFormats(rec, existing);
      final merged = journal != null ? journal.merge(withFormats) : withFormats;
      if (sp != null) {
        merged.hasLocalFile = merged.files.any(mediaNames.contains);
      }
      final jsonChanged = existing == null || !_sameRecordingJson(existing, merged);
      final localFlagChanged = existing != null && existing.hasLocalFile != merged.hasLocalFile;
      if (jsonChanged || localFlagChanged) {
        _recordingsById[merged.id] = merged;
        anyChanged = true;
      }
      if (sp != null && sp.dataDir.isNotEmpty && jsonChanged) {
        await _writeRecordingToDisk(sp, merged);
      }
    }

    if ((anyChanged || !state.hasValue) && ref.mounted && isTagsEpochFresh()) {
      state = AsyncValue.data(_recordingsById.values.toList());
    }
  }

  Future<void> upsertLocalRecording(
    RecordingInfo updated, {
    bool persistToDisk = true,
  }) async {
    final container = ref.container;
    StorePlaces? sp;
    if (!isMediaListWebPlatform()) {
      final resolvedSp = await container.read(storePlacesProvider.future);
      sp = resolvedSp;
      if (persistToDisk && resolvedSp.dataDir.isNotEmpty) {
        await _writeRecordingToDisk(resolvedSp, updated);
      }
    }
    if (!ref.mounted) return;
    if (!state.hasValue) {
      try {
        await future;
      } catch (_) {
        return;
      }
      if (!ref.mounted || !state.hasValue) return;
    }
    final existing = _recordingsById[updated.id];
    var hasLocal = updated.hasLocalFile || (existing?.hasLocalFile ?? false);
    if (!hasLocal && sp != null && sp.mediaDir.isNotEmpty && updated.files.isNotEmpty) {
      final mediaDirPath = sp.media().path;
      hasLocal = updated.files.any((f) => File(p.join(mediaDirPath, f)).existsSync());
    }
    final merged = updated.copyWith(hasLocalFile: hasLocal);
    _recordingsById[merged.id] = merged;
    state = AsyncValue.data(_recordingsById.values.toList());
  }

  /// Re-evaluates `hasLocalFile` across cached recordings by listing `sp.media()`
  /// once and emitting a new state only if at least one flag changed.
  Future<void> refreshLocalFileFlags() async {
    if (isMediaListWebPlatform()) return;
    final container = ref.container;
    final sp = await container.read(storePlacesProvider.future);
    if (!ref.mounted) return;
    if (!state.hasValue) {
      try {
        await future;
      } catch (_) {
        return;
      }
      if (!ref.mounted || !state.hasValue) return;
    }
    final mediaNames = _listMediaFileNames(sp);
    var anyChanged = false;
    for (final entry in _recordingsById.entries.toList()) {
      final rec = entry.value;
      final hasLocal = rec.files.any(mediaNames.contains);
      if (rec.hasLocalFile != hasLocal) {
        _recordingsById[entry.key] = rec.copyWith(hasLocalFile: hasLocal);
        anyChanged = true;
      }
    }
    if (anyChanged && ref.mounted) {
      state = AsyncValue.data(_recordingsById.values.toList());
    }
  }

  void updateRecordingTagsInMemory(String recordingId, List<TagRef> tags) {
    if (!ref.mounted || !state.hasValue) return;
    final existing = _recordingsById[recordingId];
    if (existing == null) return;
    _recordingsById[recordingId] = existing.copyWith(tags: tags);
    state = AsyncValue.data(_recordingsById.values.toList());
  }

  bool transformRecordingTagsInMemory(
    String recordingId,
    List<TagRef> Function(List<TagRef> existing) transform,
  ) {
    if (!ref.mounted || !state.hasValue) return false;
    final existing = _recordingsById[recordingId];
    if (existing == null) return false;
    final updatedTags = transform(existing.tags);
    if (listEquals(existing.tags, updatedTags)) return false;
    _recordingsById[recordingId] = existing.copyWith(tags: updatedTags);
    state = AsyncValue.data(_recordingsById.values.toList());
    return true;
  }

  Future<void> applyTagRename(String tagId, String newName) async {
    final container = ref.container;
    final affectedIds = <String>{};

    void applyInMemory() {
      if (!ref.mounted || !state.hasValue) return;
      var anyChanged = false;
      for (final entry in _recordingsById.entries.toList()) {
        final r = entry.value;
        if (r.tags.any((t) => t.id == tagId && t.name != newName)) {
          anyChanged = true;
          affectedIds.add(r.id);
          final updatedTags = [
            for (final t in r.tags) t.id == tagId ? TagRef(id: tagId, name: newName) : t,
          ]..sort((a, b) => TagNameValidator.compareNames(a.name, b.name));
          _recordingsById[r.id] = r.copyWith(tags: updatedTags);
        }
      }
      if (anyChanged) {
        state = AsyncValue.data(_recordingsById.values.toList());
      }
    }

    applyInMemory();

    if (!isMediaListWebPlatform()) {
      final sp = await container.read(storePlacesProvider.future);
      if (sp.dataDir.isNotEmpty) {
        final recordingsDir = sp.recordings();
        if (recordingsDir.existsSync()) {
          for (final entity in recordingsDir.listSync()) {
            if (entity is! File) continue;
            try {
              final raw = jsonDecode(entity.readAsStringSync()) as Map<String, dynamic>;
              final rec = RecordingInfo.fromJson(raw);
              if (!rec.tags.any((t) => t.id == tagId)) continue;
              affectedIds.add(rec.id);
              await updateLocalJson(entity, (json) {
                final latest = RecordingInfo.fromJson(json);
                latest.tags = [
                  for (final t in latest.tags) t.id == tagId ? TagRef(id: tagId, name: newName) : t,
                ]..sort((a, b) => TagNameValidator.compareNames(a.name, b.name));
                return latest.toJson();
              }, flush: false);
            } catch (_) {
              // Skip unreadable cache entries.
            }
          }
        }
      }
    }

    // Re-reconcile in-memory raw list in case an update landed while disk files
    // were being rewritten.
    applyInMemory();

    for (final recId in affectedIds) {
      if (container.exists(recordingProvider(recId))) {
        final current = container.read(recordingProvider(recId)).value;
        if (current != null && current.tags.any((t) => t.id == tagId)) {
          final updatedTags = [
            for (final t in current.tags) t.id == tagId ? TagRef(id: tagId, name: newName) : t,
          ]..sort((a, b) => TagNameValidator.compareNames(a.name, b.name));
          container.read(recordingProvider(recId).notifier).applyLocalRecording(current.copyWith(tags: updatedTags));
        }
      }
    }
  }

  Future<void> applyTagsDeleted(Set<String> tagIds) async {
    if (tagIds.isEmpty) return;
    final container = ref.container;
    final affectedIds = <String>{};

    void applyInMemory() {
      if (!ref.mounted || !state.hasValue) return;
      var anyChanged = false;
      for (final entry in _recordingsById.entries.toList()) {
        final r = entry.value;
        if (r.tags.any((t) => tagIds.contains(t.id))) {
          anyChanged = true;
          affectedIds.add(r.id);
          _recordingsById[r.id] = r.copyWith(tags: r.tags.where((t) => !tagIds.contains(t.id)).toList());
        }
      }
      if (anyChanged) {
        state = AsyncValue.data(_recordingsById.values.toList());
      }
    }

    applyInMemory();

    if (!isMediaListWebPlatform()) {
      final sp = await container.read(storePlacesProvider.future);
      if (sp.dataDir.isNotEmpty) {
        final recordingsDir = sp.recordings();
        if (recordingsDir.existsSync()) {
          for (final entity in recordingsDir.listSync()) {
            if (entity is! File) continue;
            try {
              final raw = jsonDecode(entity.readAsStringSync()) as Map<String, dynamic>;
              final rec = RecordingInfo.fromJson(raw);
              if (!rec.tags.any((t) => tagIds.contains(t.id))) continue;
              affectedIds.add(rec.id);
              await updateLocalJson(entity, (json) {
                final latest = RecordingInfo.fromJson(json);
                latest.tags = latest.tags.where((t) => !tagIds.contains(t.id)).toList();
                return latest.toJson();
              }, flush: false);
            } catch (_) {
              // Skip unreadable cache entries.
            }
          }
        }
      }
    }

    // Re-reconcile in-memory raw list in case an update landed while disk files
    // were being rewritten.
    applyInMemory();

    for (final recId in affectedIds) {
      if (container.exists(recordingProvider(recId))) {
        final current = container.read(recordingProvider(recId)).value;
        if (current != null && current.tags.any((t) => tagIds.contains(t.id))) {
          container
              .read(recordingProvider(recId).notifier)
              .applyLocalRecording(current.copyWith(tags: current.tags.where((t) => !tagIds.contains(t.id)).toList()));
        }
      }
    }
  }

  /// Replaces synthetic `local:<lower_name>` tag refs with their reconciled server
  /// [TagRef]s across in-memory [_recordingsById], disk recording JSON files, and
  /// open [recordingProvider] instances, deduplicating by ID and lowercase name.
  Future<void> reconcileOfflineTagsInRecordings(Map<String, Tag> resolvedByLocalId) async {
    if (resolvedByLocalId.isEmpty) return;
    final container = ref.container;
    final affectedIds = <String>{};

    List<TagRef>? replaceTags(List<TagRef> currentTags) {
      var changed = false;
      final byLower = <String, TagRef>{};
      for (final t in currentTags) {
        final replacement = resolvedByLocalId[t.id];
        final effective = replacement != null ? replacement.toRef() : t;
        if (replacement != null) changed = true;
        final lower = effective.name.toLowerCase();
        final existing = byLower[lower];
        if (existing == null || (existing.id.startsWith('local:') && !effective.id.startsWith('local:'))) {
          if (existing != null) changed = true;
          byLower[lower] = effective;
        }
      }
      if (!changed) return null;
      final sorted = byLower.values.toList()..sort((a, b) => TagNameValidator.compareNames(a.name, b.name));
      return sorted;
    }

    void applyInMemory() {
      if (!ref.mounted || !state.hasValue) return;
      var anyChanged = false;
      for (final entry in _recordingsById.entries.toList()) {
        final r = entry.value;
        final nextTags = replaceTags(r.tags);
        if (nextTags != null) {
          anyChanged = true;
          affectedIds.add(r.id);
          _recordingsById[r.id] = r.copyWith(tags: nextTags);
        }
      }
      if (anyChanged) {
        state = AsyncValue.data(_recordingsById.values.toList());
      }
    }

    applyInMemory();

    if (!isMediaListWebPlatform()) {
      final sp = await container.read(storePlacesProvider.future);
      if (sp.dataDir.isNotEmpty) {
        final recordingsDir = sp.recordings();
        if (recordingsDir.existsSync()) {
          for (final entity in recordingsDir.listSync()) {
            if (entity is! File) continue;
            try {
              final raw = jsonDecode(entity.readAsStringSync()) as Map<String, dynamic>;
              final rec = RecordingInfo.fromJson(raw);
              if (replaceTags(rec.tags) == null) continue;
              affectedIds.add(rec.id);
              await updateLocalJson(entity, (json) {
                final latest = RecordingInfo.fromJson(json);
                final nextTags = replaceTags(latest.tags);
                if (nextTags != null) {
                  latest.tags = nextTags;
                }
                return latest.toJson();
              }, flush: false);
            } catch (_) {
              // Skip unreadable cache entries.
            }
          }
        }
      }
    }

    applyInMemory();

    for (final recId in affectedIds) {
      if (container.exists(recordingProvider(recId))) {
        final current = container.read(recordingProvider(recId)).value;
        if (current != null) {
          final nextTags = replaceTags(current.tags);
          if (nextTags != null) {
            container.read(recordingProvider(recId).notifier).applyLocalRecording(current.copyWith(tags: nextTags));
          }
        }
      }
    }
  }
}

/// Distinct non-empty extractors present in [rawMediaListProvider], sorted
/// case-insensitively.
@riverpod
List<String> availableExtractors(Ref ref) {
  final raw = ref.watch(rawMediaListProvider).value ?? const <RecordingInfo>[];
  final byLower = <String, String>{};
  for (final r in raw) {
    final trimmed = r.extractor.trim();
    if (trimmed.isEmpty) continue;
    byLower.putIfAbsent(trimmed.toLowerCase(), () => trimmed);
  }
  final result = byLower.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return result;
}

/// Pure in-memory filtered and sorted projection of [rawMediaListProvider].
@riverpod
class MediaListNotifier extends _$MediaListNotifier {
  static const limit = 100000;

  @override
  Future<List<RecordingInfo>> build() async {
    final rawAsync = ref.watch(rawMediaListProvider);
    final selectedAsync = ref.watch(
      settingsProvider.select(
        (s) => s.whenData(
          (v) => (
            sortBy: v.sortBy,
            showHidden: v.showHidden,
            showSeen: v.showSeen,
            withServerFile: v.withServerFile,
            withLocalFile: v.withLocalFile,
          ),
        ),
      ),
    );
    final filter = ref.watch(mediaListFilterProvider);

    final raw = (rawAsync.hasValue && !rawAsync.isLoading)
        ? rawAsync.requireValue
        : await ref.watch(rawMediaListProvider.future);
    final selected = selectedAsync.hasValue
        ? selectedAsync.requireValue
        : await ref.watch(
            settingsProvider.selectAsync(
              (v) => (
                sortBy: v.sortBy,
                showHidden: v.showHidden,
                showSeen: v.showSeen,
                withServerFile: v.withServerFile,
                withLocalFile: v.withLocalFile,
              ),
            ),
          );
    if (!ref.mounted) return const [];

    return filterAndSortRecordings(
      recordings: raw,
      showSeen: selected.showSeen,
      showHidden: selected.showHidden,
      withServerFile: selected.withServerFile,
      withLocalFile: selected.withLocalFile,
      sortBy: selected.sortBy,
      filter: filter,
      isWeb: isMediaListWebPlatform(),
    );
  }

  Future<List<RecordingInfo>> allFromDisk() => ref.read(rawMediaListProvider.future);

  Future<void> refreshFromServer({bool force = false}) async {
    await ref.read(rawMediaListProvider.notifier).refreshFromServer(force: force);
    if (ref.mounted) {
      await future;
    }
  }
}

@riverpod
class SearchPhraseNotifier extends _$SearchPhraseNotifier {
  @override
  String build() {
    return ref.watch(mediaListFilterProvider.select((f) => f.searchPhrase));
  }

  void setPhrase(String value) {
    ref.read(mediaListFilterProvider.notifier).setSearchPhrase(value);
  }
}
