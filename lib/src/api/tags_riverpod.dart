import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:universal_platform/universal_platform.dart';

import '../model/progress_change.dart';
import '../model/recording_info.dart';
import '../model/tag.dart';
import '../settings/settings_provider.dart';
import '../utils/logger_provider.dart';
import 'directories_riverpod.dart';
import 'exceptions.dart';
import 'local_json.dart';
import 'media_list_riverpod.dart';
import 'progress_journal_riverpod.dart';
import 'recording_riverpod.dart';
import 'tags_api.dart';

part 'tags_riverpod.g.dart';

/// Test seam to exercise Web tag paths in VM unit tests.
@visibleForTesting
bool Function() isTagsWebPlatform = () => UniversalPlatform.isWeb;

/// State of the tenant tag catalog.
class TagsState {
  final List<Tag> tags;
  final bool supported;
  final bool isOffline;

  const TagsState({
    this.tags = const [],
    this.supported = true,
    this.isOffline = false,
  });

  TagsState copyWith({
    List<Tag>? tags,
    bool? supported,
    bool? isOffline,
  }) =>
      TagsState(
        tags: tags ?? this.tags,
        supported: supported ?? this.supported,
        isOffline: isOffline ?? this.isOffline,
      );
}

@riverpod
TagsApiClient tagsApiClient(Ref ref) {
  final serverUrl = ref.watch(settingsProvider.select((s) => s.value?.serverUrl ?? ''));
  final token = ref.watch(settingsProvider.select((s) => s.value?.token ?? ''));
  return TagsApiClient(serverUrl: serverUrl, token: token);
}

List<Tag> _sortedTags(Iterable<Tag> tags) {
  final list = tags.toList();
  list.sort((a, b) => TagNameValidator.compareNames(a.name, b.name));
  return list;
}

List<TagRef> _sortedTagRefs(Iterable<TagRef> tags) {
  final list = tags.toList();
  list.sort((a, b) => TagNameValidator.compareNames(a.name, b.name));
  return list;
}

@Riverpod(keepAlive: true)
class TagsNotifier extends _$TagsNotifier {
  int _catalogEpoch = 0;
  int _inFlightMutations = 0;
  final Set<String> _deletedIds = <String>{};

  /// Monotonic counter incremented on every completed tag mutation so concurrent
  /// catalog or recording-list refreshes can discard stale pre-mutation snapshots.
  int currentMutationEpoch() => _catalogEpoch;

  /// Whether any tag mutation HTTP request is currently in flight.
  bool hasInFlightMutation() => _inFlightMutations > 0;

  @override
  Future<TagsState> build() async {
    _deletedIds.clear();
    // Watch server URL and token so switching server/tenant resets supported
    // state and reloads the catalog.
    final auth = await ref.watch(
      settingsProvider.selectAsync((s) => (serverUrl: s.serverUrl, token: s.token)),
    );
    if (!ref.mounted) return const TagsState();

    if (isTagsWebPlatform()) {
      if (auth.token.isEmpty) {
        return const TagsState();
      }
      final fetched = await _fetchFromServer(
        TagsApiClient(serverUrl: auth.serverUrl, token: auth.token),
        fallback: const TagsState(),
        shouldCommit: () => ref.mounted && _matchesCurrentAuth(ref.container, auth),
      );
      return fetched ?? const TagsState();
    }

    final sp = await ref.watch(storePlacesProvider.future);
    if (!ref.mounted) return const TagsState();
    final journal = ref.read(progressJournalProvider.notifier);
    await journal.ensureLoaded();
    if (!ref.mounted) return const TagsState();
    final cached = _readTagsFromDisk(sp);
    final merged = journal.mergeTagCatalog(cached);
    return TagsState(tags: merged, supported: true, isOffline: false);
  }

  ({String serverUrl, String token}) _readCurrentAuth(ProviderContainer container) {
    final s = container.read(settingsProvider).value;
    return (serverUrl: s?.serverUrl ?? '', token: s?.token ?? '');
  }

  bool _matchesCurrentAuth(
    ProviderContainer container,
    ({String serverUrl, String token}) expected,
  ) {
    final current = container.read(settingsProvider).value;
    if (current == null) return true;
    return current.serverUrl == expected.serverUrl && current.token == expected.token;
  }

  List<Tag> _readTagsFromDisk(StorePlaces sp) {
    if (sp.dataDir.isEmpty) return const [];
    final file = sp.tagsFile();
    if (!file.existsSync()) return const [];
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, dynamic>) {
        final rawList = decoded['tags'];
        if (rawList is List<dynamic>) {
          return _sortedTags(Tag.fromJsonList(rawList));
        }
      }
      throw const FormatException('Invalid tags.json structure');
    } catch (e, s) {
      AppLoggers.media.w('Skipping unreadable tags cache ${file.path}', error: e, stackTrace: s);
      return const [];
    }
  }

  Future<void> _writeTagsToDisk(StorePlaces sp, List<Tag> tags) async {
    if (isTagsWebPlatform() || sp.dataDir.isEmpty) return;
    try {
      await writeLocalJson(
        sp.tagsFile(),
        <String, dynamic>{
          'tags': [for (final t in tags) t.toJson()],
        },
        flush: false,
      );
    } catch (e, s) {
      AppLoggers.media.w(
        'Failed to persist tags cache ${sp.tagsFile().path}',
        error: e,
        stackTrace: s,
      );
    }
  }

  Future<TagsState?> _fetchFromServer(
    TagsApiClient api, {
    required TagsState fallback,
    StorePlaces? places,
    bool Function()? shouldCommit,
  }) async {
    List<Tag> tags;
    try {
      tags = _sortedTags(await api.listTags());
    } on HttpStatusError catch (e, s) {
      if (shouldCommit != null && !shouldCommit()) return null;
      if (e.isNotFound) {
        AppLoggers.api.i('Server returned 404 for /api/tags; disabling tags support');
        return fallback.copyWith(supported: false, isOffline: false);
      }
      AppLoggers.api.w('Failed to refresh tags catalog', error: e, stackTrace: s);
      return fallback.copyWith(isOffline: false);
    } catch (e, s) {
      if (shouldCommit != null && !shouldCommit()) return null;
      AppLoggers.api.w('Tags catalog refresh offline/failed', error: e, stackTrace: s);
      return fallback.copyWith(isOffline: true);
    }

    if (shouldCommit != null && !shouldCommit()) return null;
    if (places != null) {
      await _writeTagsToDisk(places, tags);
      if (shouldCommit != null && !shouldCommit()) return null;
    }
    if (!isTagsWebPlatform() && !isProgressJournalWebPlatform()) {
      final journal = ref.container.read(progressJournalProvider.notifier);
      await journal.ensureLoaded();
      journal.notifyServerReachable();
      if (shouldCommit != null && !shouldCommit()) return null;
      return TagsState(tags: journal.mergeTagCatalog(tags), supported: true, isOffline: false);
    }
    return TagsState(tags: tags, supported: true, isOffline: false);
  }

  Future<void> refreshFromServer() async {
    final container = ref.container;
    final settings = await container.read(settingsProvider.future);
    if (settings.token.isEmpty) return;
    final auth = (serverUrl: settings.serverUrl, token: settings.token);
    final api = container.read(tagsApiClientProvider);
    final current = state.value ?? await future.catchError((_) => const TagsState());
    final startEpoch = _catalogEpoch;
    StorePlaces? sp;
    if (!isTagsWebPlatform()) {
      sp = await container.read(storePlacesProvider.future);
    }
    bool isFresh() =>
        ref.mounted &&
        _catalogEpoch == startEpoch &&
        _inFlightMutations == 0 &&
        _matchesCurrentAuth(container, auth);

    if (!isFresh()) return;
    final next = await _fetchFromServer(
      api,
      fallback: current,
      places: sp,
      shouldCommit: isFresh,
    );
    if (next != null && isFresh()) {
      state = AsyncValue.data(next);
    }
  }

  /// Marks the tag catalog offline while preserving cached [TagsState.tags] and
  /// [TagsState.supported].
  Future<void> markOffline() async {
    final current = state.value ?? await future.catchError((_) => const TagsState());
    if (!ref.mounted) return;
    if (!current.isOffline) {
      state = AsyncValue.data(current.copyWith(isOffline: true));
    }
  }

  Future<T> _runMutation<T>(
    Future<T> Function() action, {
    bool markUnsupportedOn404 = false,
  }) async {
    _inFlightMutations++;
    try {
      return await action();
    } on HttpStatusError catch (e) {
      if (markUnsupportedOn404 && e.isNotFound) {
        final current = state.value ?? await future.catchError((_) => const TagsState());
        if (ref.mounted) {
          state = AsyncValue.data(current.copyWith(supported: false, isOffline: false));
        }
      }
      rethrow;
    } catch (_) {
      await markOffline();
      rethrow;
    } finally {
      _inFlightMutations--;
    }
  }

  TagsState _currentOrEmpty() => state.value ?? const TagsState();

  Future<void> _commitTags(
    List<Tag> updated, {
    ({String serverUrl, String token})? expectedAuth,
  }) async {
    final container = ref.container;
    if (expectedAuth != null && !_matchesCurrentAuth(container, expectedAuth)) return;
    _catalogEpoch++;
    final sorted = _sortedTags(updated);
    final next = _currentOrEmpty().copyWith(
      tags: sorted,
      supported: true,
      isOffline: false,
    );
    if (ref.mounted) {
      state = AsyncValue.data(next);
    }
    if (!isTagsWebPlatform()) {
      try {
        final sp = await container.read(storePlacesProvider.future);
        if (expectedAuth != null && !_matchesCurrentAuth(container, expectedAuth)) return;
        await _writeTagsToDisk(sp, sorted);
      } catch (e, s) {
        AppLoggers.media.w('Failed to resolve store places for tags cache', error: e, stackTrace: s);
      }
    }
  }

  Future<Tag> createTag(String rawName) async {
    final name = TagNameValidator.normalize(rawName);
    final container = ref.container;
    final auth = _readCurrentAuth(container);
    final api = container.read(tagsApiClientProvider);
    final created = await _runMutation(
      () => api.createTag(name),
      markUnsupportedOn404: true,
    );
    if (!_matchesCurrentAuth(container, auth)) return created;
    _deletedIds.remove(created.id);
    final current = _currentOrEmpty().tags;
    final next = [
      for (final t in current)
        if (t.id != created.id) t,
      created,
    ];
    await _commitTags(next, expectedAuth: auth);
    return created;
  }

  Future<List<Tag>> createTagsBatch(List<String> rawNames) async {
    final names = [for (final n in rawNames) TagNameValidator.normalize(n)];
    final container = ref.container;
    final auth = _readCurrentAuth(container);
    final api = container.read(tagsApiClientProvider);
    final resolved = await _runMutation(
      () => api.createTagsBatch(names),
      markUnsupportedOn404: true,
    );
    if (!_matchesCurrentAuth(container, auth)) return _sortedTags(resolved);
    for (final t in resolved) {
      _deletedIds.remove(t.id);
    }
    final byId = <String, Tag>{
      for (final t in _currentOrEmpty().tags) t.id: t,
      for (final t in resolved) t.id: t,
    };
    await _commitTags(byId.values.toList(), expectedAuth: auth);
    return _sortedTags(resolved);
  }

  Future<Tag> renameTag(String id, String rawName) async {
    final name = TagNameValidator.normalize(rawName);
    final container = ref.container;
    final auth = _readCurrentAuth(container);
    final existedBefore = _currentOrEmpty().tags.any((t) => t.id == id);
    final api = container.read(tagsApiClientProvider);
    final updated = await _runMutation(() => api.renameTag(id, name));
    if (!_matchesCurrentAuth(container, auth)) return updated;
    final current = _currentOrEmpty().tags;
    final stillPresent = current.any((t) => t.id == id);
    if (_deletedIds.contains(id) || (existedBefore && !stillPresent)) {
      _catalogEpoch++;
      return updated;
    }
    final next = [
      for (final t in current) t.id == id ? updated : t,
      if (!stillPresent) updated,
    ];
    await _commitTags(next, expectedAuth: auth);
    await container.read(rawMediaListProvider.notifier).applyTagRename(id, updated.name);
    return updated;
  }

  Future<void> deleteTag(String id) async {
    final container = ref.container;
    final auth = _readCurrentAuth(container);
    final api = container.read(tagsApiClientProvider);
    await _runMutation(() => api.deleteTag(id));
    if (!_matchesCurrentAuth(container, auth)) return;
    _deletedIds.add(id);
    final next = _currentOrEmpty().tags.where((t) => t.id != id).toList();
    await _commitTags(next, expectedAuth: auth);
    container.read(mediaListFilterProvider.notifier).removeTagIds({id});
    await container.read(rawMediaListProvider.notifier).applyTagsDeleted({id});
  }

  Future<List<String>> deleteTagsBatch(List<String> ids) async {
    final container = ref.container;
    final auth = _readCurrentAuth(container);
    final api = container.read(tagsApiClientProvider);
    final deletedIds = await _runMutation(
      () => api.deleteTagsBatch(ids),
      markUnsupportedOn404: true,
    );
    if (!_matchesCurrentAuth(container, auth)) return deletedIds;
    final deletedSet = deletedIds.toSet();
    _deletedIds.addAll(deletedSet);
    final next = _currentOrEmpty().tags.where((t) => !deletedSet.contains(t.id)).toList();
    await _commitTags(next, expectedAuth: auth);
    if (deletedSet.isNotEmpty) {
      container.read(mediaListFilterProvider.notifier).removeTagIds(deletedSet);
      await container.read(rawMediaListProvider.notifier).applyTagsDeleted(deletedSet);
    }
    return deletedIds;
  }

  Future<void> attachTag(String recordingId, Tag tag) async {
    final container = ref.container;
    final auth = _readCurrentAuth(container);

    if (isTagsWebPlatform() || isProgressJournalWebPlatform()) {
      final api = container.read(tagsApiClientProvider);
      await _runMutation(() => api.attachTag(recordingId, tag.id));
      if (!_matchesCurrentAuth(container, auth)) return;

      _catalogEpoch++;
      final added = await _updateRecordingTagsLocally(
        recordingId,
        (existing) {
          if (existing.any((t) => t.id == tag.id)) return existing;
          return _sortedTagRefs([...existing, tag.toRef()]);
        },
      );

      if (added) {
        final current = _currentOrEmpty().tags;
        final hasTag = current.any((t) => t.id == tag.id);
        final next = [
          for (final t in current)
            t.id == tag.id ? t.copyWith(recordingCount: t.recordingCount + 1) : t,
          if (!hasTag) tag.copyWith(recordingCount: tag.recordingCount + 1),
        ];
        await _commitTags(next, expectedAuth: auth);
      }
      return;
    }

    // Native offline-first path: update locally immediately, record in journal,
    // and trigger non-blocking flush without bumping _catalogEpoch (preserving
    // any in-progress 008 multi-page cold-start backfill).
    final journal = container.read(progressJournalProvider.notifier);
    await journal.ensureLoaded();
    if (!_matchesCurrentAuth(container, auth)) return;

    final currentTags = _currentOrEmpty().tags;
    final TagRef targetRef;
    if (isLocalTagId(tag.id)) {
      targetRef = journal.recordTagAttachByName(recordingId, tag.name, catalog: currentTags);
    } else {
      targetRef = tag.toRef();
      journal.recordTagAttach(recordingId, targetRef, catalog: currentTags);
    }

    final added = await _updateRecordingTagsLocally(
      recordingId,
      (existing) {
        if (existing.any((t) => t.id == targetRef.id || t.name.toLowerCase() == targetRef.name.toLowerCase())) {
          return existing;
        }
        return _sortedTagRefs([...existing, targetRef]);
      },
    );

    if (added && ref.mounted) {
      final current = _currentOrEmpty();
      final hasTag = current.tags.any((t) => t.id == targetRef.id);
      final next = _sortedTags([
        for (final t in current.tags)
          t.id == targetRef.id ? t.copyWith(recordingCount: t.recordingCount + 1) : t,
        if (!hasTag) Tag(id: targetRef.id, name: targetRef.name, recordingCount: 1),
      ]);
      state = AsyncValue.data(current.copyWith(tags: next));
    }

    journal.scheduleFlushForEdit();
  }

  Future<Tag> attachTagByName(String recordingId, String rawName) async {
    final name = TagNameValidator.normalize(rawName);
    final container = ref.container;
    final auth = _readCurrentAuth(container);

    if (isTagsWebPlatform() || isProgressJournalWebPlatform()) {
      final api = container.read(tagsApiClientProvider);
      final tag = await _runMutation(() => api.attachTagByName(recordingId, name));
      if (!_matchesCurrentAuth(container, auth)) return tag;

      _deletedIds.remove(tag.id);
      final current = _currentOrEmpty().tags;
      final next = [
        for (final t in current)
          if (t.id != tag.id) t,
        tag,
      ];
      await _commitTags(next, expectedAuth: auth);

      await _updateRecordingTagsLocally(
        recordingId,
        (existing) {
          final without = existing.where((t) => t.id != tag.id);
          return _sortedTagRefs([...without, tag.toRef()]);
        },
      );

      return tag;
    }

    final journal = container.read(progressJournalProvider.notifier);
    await journal.ensureLoaded();
    if (!_matchesCurrentAuth(container, auth)) {
      return Tag(id: localTagIdForName(name), name: name, recordingCount: 1);
    }

    final currentTags = _currentOrEmpty().tags;
    final tagRef = journal.recordTagAttachByName(recordingId, name, catalog: currentTags);

    final added = await _updateRecordingTagsLocally(
      recordingId,
      (existing) {
        final lower = tagRef.name.toLowerCase();
        if (existing.any((t) => t.id == tagRef.id || t.name.toLowerCase() == lower)) {
          return existing;
        }
        return _sortedTagRefs([...existing, tagRef]);
      },
    );

    Tag resolvedTag = Tag(id: tagRef.id, name: tagRef.name, recordingCount: 1);
    final current = _currentOrEmpty();
    final existingIdx = current.tags.indexWhere((t) => t.id == tagRef.id);
    if (existingIdx >= 0) {
      final existingTag = current.tags[existingIdx];
      resolvedTag = added ? existingTag.copyWith(recordingCount: existingTag.recordingCount + 1) : existingTag;
    }
    if (ref.mounted) {
      final next = _sortedTags([
        for (final t in current.tags)
          if (t.id != tagRef.id) t,
        resolvedTag,
      ]);
      state = AsyncValue.data(current.copyWith(tags: next));
    }

    journal.scheduleFlushForEdit();
    return resolvedTag;
  }

  Future<void> detachTag(String recordingId, String tagId) async {
    final container = ref.container;
    final auth = _readCurrentAuth(container);

    if (isTagsWebPlatform() || isProgressJournalWebPlatform()) {
      final api = container.read(tagsApiClientProvider);
      await _runMutation(() => api.detachTag(recordingId, tagId));
      if (!_matchesCurrentAuth(container, auth)) return;

      _catalogEpoch++;
      final removed = await _updateRecordingTagsLocally(
        recordingId,
        (existing) => existing.where((t) => t.id != tagId).toList(),
      );

      if (removed) {
        final next = [
          for (final t in _currentOrEmpty().tags)
            t.id == tagId
                ? t.copyWith(recordingCount: t.recordingCount > 0 ? t.recordingCount - 1 : 0)
                : t,
        ];
        await _commitTags(next, expectedAuth: auth);
      }
      return;
    }

    final journal = container.read(progressJournalProvider.notifier);
    await journal.ensureLoaded();
    if (!_matchesCurrentAuth(container, auth)) return;

    journal.recordTagDetach(recordingId, tagId);

    final removed = await _updateRecordingTagsLocally(
      recordingId,
      (existing) => existing.where((t) => t.id != tagId).toList(),
    );

    if (removed && ref.mounted) {
      final current = _currentOrEmpty();
      final dropLocal = isLocalTagId(tagId) && !journal.hasPendingLocalTagName(localTagNameKey(tagId));
      final next = <Tag>[];
      for (final t in current.tags) {
        if (t.id == tagId) {
          if (dropLocal) continue;
          next.add(t.copyWith(recordingCount: t.recordingCount > 0 ? t.recordingCount - 1 : 0));
        } else {
          next.add(t);
        }
      }
      state = AsyncValue.data(current.copyWith(tags: _sortedTags(next)));
    }

    journal.scheduleFlushForEdit();
  }

  /// Reconciles offline-created `local:<lower_name>` tags with server-resolved
  /// [Tag] entries across `tagsProvider`, `mediaListFilterProvider`, disk JSON,
  /// `rawMediaListProvider`, and open `recordingProvider(id)` instances.
  Future<void> reconcileOfflineTags(List<Tag> serverTags) async {
    if (serverTags.isEmpty) return;
    final container = ref.container;
    final byLocalId = <String, Tag>{
      for (final t in serverTags) localTagIdForName(t.name): t,
    };
    final byServerId = <String, Tag>{
      for (final t in serverTags) t.id: t,
    };
    final resolvedLowerNames = <String>{
      for (final t in serverTags) t.name.toLowerCase(),
    };

    for (final t in serverTags) {
      _deletedIds.remove(t.id);
    }

    // 1. Update tagsProvider catalog (preserving any other still-pending local tags).
    final current = _currentOrEmpty();
    final baseTags = <Tag>[
      for (final t in current.tags)
        if (!byLocalId.containsKey(t.id) &&
            !byServerId.containsKey(t.id) &&
            !(isLocalTagId(t.id) && resolvedLowerNames.contains(t.name.toLowerCase())))
          t,
      ...serverTags,
    ];
    final journal = container.read(progressJournalProvider.notifier);
    final mergedCatalog = journal.mergeTagCatalog(baseTags);
    if (ref.mounted) {
      state = AsyncValue.data(current.copyWith(tags: mergedCatalog, supported: true));
    }

    if (!isTagsWebPlatform() && !isProgressJournalWebPlatform()) {
      try {
        final sp = await container.read(storePlacesProvider.future);
        final realOnly = _sortedTags(mergedCatalog.where((t) => !isLocalTagId(t.id)));
        await _writeTagsToDisk(sp, realOnly);
      } catch (e, s) {
        AppLoggers.media.w('Failed to persist reconciled tags cache', error: e, stackTrace: s);
      }
    }

    // 2. Replace local IDs in active session filter selection.
    final filterNotifier = container.read(mediaListFilterProvider.notifier);
    for (final entry in byLocalId.entries) {
      filterNotifier.replaceTagId(entry.key, entry.value.id);
    }

    // 3. Replace local IDs across cached recordings on disk, rawMediaListProvider,
    // and open recordingProvider instances.
    await container.read(rawMediaListProvider.notifier).reconcileOfflineTagsInRecordings(byLocalId);
  }

  /// Updates a recording's `tags` on disk (native), in [recordingProvider], and
  /// in [rawMediaListProvider]. Returns `true` if the tag list actually changed.
  Future<bool> _updateRecordingTagsLocally(
    String recordingId,
    List<TagRef> Function(List<TagRef> existing) transform,
  ) async {
    final container = ref.container;
    var changed = false;
    List<TagRef>? resolvedTags;

    if (container.exists(recordingProvider(recordingId))) {
      final current = container.read(recordingProvider(recordingId)).value;
      if (current != null) {
        final nextTags = transform(current.tags);
        changed = !listEquals(current.tags, nextTags);
        resolvedTags = nextTags;
        final updated = current.copyWith(tags: nextTags);
        container.read(recordingProvider(recordingId).notifier).applyLocalRecording(updated);
      }
    }

    if (!isTagsWebPlatform()) {
      try {
        final sp = await container.read(storePlacesProvider.future);
        if (sp.dataDir.isNotEmpty) {
          final file = File(p.join(sp.recordings().path, recordingId));
          if (file.existsSync()) {
            await updateLocalJson(file, (json) {
              final rec = RecordingInfo.fromJson(json);
              final nextTags = resolvedTags ?? transform(rec.tags);
              if (!listEquals(rec.tags, nextTags)) changed = true;
              resolvedTags = nextTags;
              rec.tags = nextTags;
              return rec.toJson();
            });
          }
        }
      } catch (e, s) {
        AppLoggers.media.w(
          'Failed to persist recording tags cache for $recordingId',
          error: e,
          stackTrace: s,
        );
      }
    }

    if (resolvedTags != null) {
      container.read(rawMediaListProvider.notifier).updateRecordingTagsInMemory(recordingId, resolvedTags!);
    } else {
      final updatedInMemory = container.read(rawMediaListProvider.notifier).transformRecordingTagsInMemory(recordingId, transform);
      if (updatedInMemory) changed = true;
    }

    return changed;
  }
}
