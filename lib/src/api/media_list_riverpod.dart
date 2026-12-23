import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fuzzywuzzy/fuzzywuzzy.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:universal_platform/universal_platform.dart';

import '../model/recording_info.dart';
import '../model/tag.dart';
import '../settings/settings_provider.dart';
import '../utils/logger_provider.dart';
import 'api_riverpod.dart';
import 'directories_riverpod.dart';
import 'exceptions.dart';
import 'local_json.dart';
import 'recording_riverpod.dart';
import 'tags_riverpod.dart';

part 'media_list_riverpod.g.dart';

/// Test seam to exercise both native and Web code paths in VM unit tests.
@visibleForTesting
bool Function() isMediaListWebPlatform = () => UniversalPlatform.isWeb;

/// Optional test hook invoked whenever [RawMediaListNotifier] reads recordings
/// from disk, used to verify zero disk reads on filter/search updates.
@visibleForTesting
void Function()? onMediaListDiskRead;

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

  void resetSessionFilters() {
    state = const MediaListFilter();
  }
}

/// Cached unfiltered source of recordings. Decouples disk/Web I/O from
/// reactive in-memory filtering in [MediaListNotifier].
@riverpod
class RawMediaListNotifier extends _$RawMediaListNotifier {
  static const limit = MediaListNotifier.limit;

  @override
  Future<List<RecordingInfo>> build() async {
    if (isMediaListWebPlatform()) {
      return _fromWeb();
    }
    return _fromDisk();
  }

  Future<List<RecordingInfo>> _fromDisk() async {
    final stopwatch = Stopwatch()..start();
    try {
      final sp = await ref.watch(storePlacesProvider.future);
      if (!ref.mounted) return const [];
      return _readAllFromDisk(sp);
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
    final mediaDir = sp.media();
    final recordings = <RecordingInfo>[];
    final list = recordingsDir.existsSync() ? recordingsDir.listSync() : <FileSystemEntity>[];
    final mediaNames = mediaDir.existsSync()
        ? mediaDir.listSync().whereType<File>().map((file) => p.basename(file.path)).toSet()
        : <String>{};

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

  Future<List<RecordingInfo>> _fromWeb() async {
    final stopwatch = Stopwatch()..start();
    try {
      // Watch only serverUrl and token so filter/sort toggles never re-fetch.
      await ref.watch(
        settingsProvider.selectAsync((s) => (serverUrl: s.serverUrl, token: s.token)),
      );
      if (!ref.mounted) return const [];
      return await ref.read(listRecordingsProvider(0, limit).future);
    } catch (e, s) {
      AppLoggers.media.e('Failed to load recordings from server', error: e, stackTrace: s);
      rethrow;
    } finally {
      AppLoggers.media.d('Load raw recordings from server: elapsed=${stopwatch.elapsed}');
    }
  }

  Future<List<RecordingInfo>?> _pullFromServerNative({
    bool Function()? shouldCommit,
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
      final container = ref.container;
      final sp = await container.read(storePlacesProvider.future);
      final recordings = await container.refresh(listRecordingsProvider(0, limit).future);
      if (recordings.any((r) => r.id.isEmpty)) {
        throw const FormatException('Server recording has no ID');
      }

      if (shouldCommit != null && !shouldCommit()) return null;

      if (sp.dataDir.isNotEmpty) {
        final recordingsDir = sp.recordings();
        for (final recording in recordings) {
          if (shouldCommit != null && !shouldCommit()) return null;
          await writeLocalJson(
            File(p.join(recordingsDir.path, recording.id)),
            recording.toJson(),
            flush: false,
          );
        }
      }

      if (shouldCommit != null && !shouldCommit()) return null;
      return _readAllFromDisk(sp);
    } catch (e, s) {
      AppLoggers.media.e('Failed to pull recordings from server', error: e, stackTrace: s);
      rethrow;
    } finally {
      AppLoggers.media.d('Pull recordings from server: elapsed=${stopwatch.elapsed}');
    }
  }

  Future<List<RecordingInfo>?> _pullFromServerWeb({
    bool Function()? shouldCommit,
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
      final container = ref.container;
      final recordings = await container.refresh(listRecordingsProvider(0, limit).future);
      if (recordings.any((r) => r.id.isEmpty)) {
        throw const FormatException('Server recording has no ID');
      }
      if (shouldCommit != null && !shouldCommit()) return null;
      return recordings;
    } catch (e, s) {
      AppLoggers.media.e('Failed to pull recordings from server (web)', error: e, stackTrace: s);
      rethrow;
    } finally {
      AppLoggers.media.d('Pull recordings from server (web): elapsed=${stopwatch.elapsed}');
    }
  }

  Future<void> refreshFromServer() async {
    final container = ref.container;
    final tagsNotifier = container.read(tagsProvider.notifier);
    final startTagEpoch = tagsNotifier.currentMutationEpoch();
    bool isTagsEpochFresh() =>
        tagsNotifier.currentMutationEpoch() == startTagEpoch &&
        !tagsNotifier.hasInFlightMutation();

    try {
      final List<RecordingInfo>? newList;
      if (isMediaListWebPlatform()) {
        newList = await _pullFromServerWeb(shouldCommit: isTagsEpochFresh);
      } else {
        newList = await _pullFromServerNative(shouldCommit: isTagsEpochFresh);
      }
      if (newList != null && ref.mounted && isTagsEpochFresh()) {
        state = AsyncValue.data(newList);
      }
      // Refresh tag catalog after recordings succeed (so a 401/offline on
      // /api/recordings never fires an extra request).
      try {
        await container.read(tagsProvider.notifier).refreshFromServer();
      } catch (e, s) {
        AppLoggers.media.w('Tag catalog refresh after list refresh failed', error: e, stackTrace: s);
      }
    } on HttpStatusError {
      // HTTP error (e.g., 401/500) already logged by _pullFromServer*. Keep
      // cached data without falsely marking tags offline.
    } catch (_) {
      // Network/timeout/parse failure: keep cached data and mark tag catalog
      // offline so mutation controls reflect lost connectivity on native.
      try {
        await container.read(tagsProvider.notifier).markOffline();
      } catch (_) {
        // Ignore if container was disposed mid-refresh.
      }
    }
  }

  Future<void> upsertLocalRecording(RecordingInfo updated) async {
    final container = ref.container;
    if (!isMediaListWebPlatform()) {
      final sp = await container.read(storePlacesProvider.future);
      if (sp.dataDir.isNotEmpty) {
        await writeLocalJson(
          File(p.join(sp.recordings().path, updated.id)),
          updated.toJson(),
          flush: false,
        );
      }
    }
    if (!ref.mounted || !state.hasValue) return;
    final current = state.requireValue;
    var found = false;
    final next = [
      for (final r in current)
        if (r.id == updated.id)
          () {
            found = true;
            return updated.copyWith(hasLocalFile: updated.hasLocalFile || r.hasLocalFile);
          }()
        else
          r,
      if (!found) updated,
    ];
    state = AsyncValue.data(next);
  }

  void updateRecordingTagsInMemory(String recordingId, List<TagRef> tags) {
    if (!ref.mounted || !state.hasValue) return;
    final current = state.requireValue;
    var anyChanged = false;
    final next = [
      for (final r in current)
        if (r.id == recordingId)
          () {
            anyChanged = true;
            return r.copyWith(tags: tags);
          }()
        else
          r,
    ];
    if (anyChanged) {
      state = AsyncValue.data(next);
    }
  }

  bool transformRecordingTagsInMemory(
    String recordingId,
    List<TagRef> Function(List<TagRef> existing) transform,
  ) {
    if (!ref.mounted || !state.hasValue) return false;
    final current = state.requireValue;
    var anyChanged = false;
    final next = [
      for (final r in current)
        if (r.id == recordingId)
          () {
            final updatedTags = transform(r.tags);
            if (!listEquals(r.tags, updatedTags)) {
              anyChanged = true;
              return r.copyWith(tags: updatedTags);
            }
            return r;
          }()
        else
          r,
    ];
    if (anyChanged) {
      state = AsyncValue.data(next);
    }
    return anyChanged;
  }

  Future<void> applyTagRename(String tagId, String newName) async {
    final container = ref.container;
    final affectedIds = <String>{};

    void applyInMemory() {
      if (!ref.mounted || !state.hasValue) return;
      final current = state.requireValue;
      var anyChanged = false;
      final next = [
        for (final r in current)
          if (r.tags.any((t) => t.id == tagId && t.name != newName))
            () {
              anyChanged = true;
              affectedIds.add(r.id);
              final updatedTags = [
                for (final t in r.tags) t.id == tagId ? TagRef(id: tagId, name: newName) : t,
              ]..sort((a, b) => TagNameValidator.compareNames(a.name, b.name));
              return r.copyWith(tags: updatedTags);
            }()
          else
            r,
      ];
      if (anyChanged) {
        state = AsyncValue.data(next);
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

    // Re-reconcile in-memory raw list in case an invalidation reloaded pre-rename
    // disk files while the loop above was running.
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
      final current = state.requireValue;
      var anyChanged = false;
      final next = [
        for (final r in current)
          if (r.tags.any((t) => tagIds.contains(t.id)))
            () {
              anyChanged = true;
              affectedIds.add(r.id);
              return r.copyWith(tags: r.tags.where((t) => !tagIds.contains(t.id)).toList());
            }()
          else
            r,
      ];
      if (anyChanged) {
        state = AsyncValue.data(next);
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

    // Re-reconcile in-memory raw list in case an invalidation reloaded pre-delete
    // disk files while the loop above was running.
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

    final raw = rawAsync.hasValue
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

  Future<void> refreshFromServer() async {
    await ref.read(rawMediaListProvider.notifier).refreshFromServer();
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
