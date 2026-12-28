import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:universal_platform/universal_platform.dart';

import '../model/progress_change.dart';
import '../model/recording_info.dart';
import '../model/tag.dart';
import '../settings/settings_provider.dart';
import '../utils/logger_provider.dart';
import 'api_riverpod.dart';
import 'directories_riverpod.dart';
import 'exceptions.dart';
import 'local_json.dart';
import 'media_list_riverpod.dart';
import 'media_sync_store.dart';
import 'recording_riverpod.dart';
import 'server_access_riverpod.dart';
import 'tags_api.dart';
import 'tags_riverpod.dart';

part 'progress_journal_riverpod.g.dart';

/// Platform check shared across progress-journal callers so tests can exercise
/// both native and Web paths deterministically.
bool Function() isProgressJournalWebPlatform = () => UniversalPlatform.isWeb;

/// Test seam for wall-clock time used for `wall_at`, restart `age_seconds`, and backoff.
@visibleForTesting
DateTime Function() progressJournalWallClock = DateTime.now;

/// Optional test seam overriding monotonic milliseconds inside the current process.
@visibleForTesting
int Function()? progressJournalMonoMsOverride;

/// Optional test seam overriding the generated process session ID.
@visibleForTesting
String Function()? progressJournalSessionIdOverride;

/// Optional test seam overriding the debounce interval for continuous playback disk writes.
@visibleForTesting
Duration progressJournalPersistDebounce = const Duration(seconds: 5);

/// Optional test seam overriding the coalesce delay for continuous playback flushes.
@visibleForTesting
Duration progressJournalPlaybackCoalesce = const Duration(seconds: 1);

/// Optional test seam overriding the periodic flush interval while pending entries exist.
@visibleForTesting
Duration progressJournalPeriodicInterval = const Duration(seconds: 30);

/// Optional test seam disabling automatic background flushes triggered on load/record.
/// Tests that want to inspect queued entries before explicitly calling `flush()` can set this.
@visibleForTesting
bool progressJournalAutoFlush = true;

/// Immutable UI-observable snapshot of [ProgressJournalNotifier].
class ProgressJournalState {
  final int pendingCount;
  final Map<String, RefusedPositionNotice> refusedPositions;
  final bool loaded;
  final bool flushing;

  const ProgressJournalState({
    this.pendingCount = 0,
    this.refusedPositions = const <String, RefusedPositionNotice>{},
    this.loaded = false,
    this.flushing = false,
  });

  ProgressJournalState copyWith({
    int? pendingCount,
    Map<String, RefusedPositionNotice>? refusedPositions,
    bool? loaded,
    bool? flushing,
  }) =>
      ProgressJournalState(
        pendingCount: pendingCount ?? this.pendingCount,
        refusedPositions: refusedPositions ?? this.refusedPositions,
        loaded: loaded ?? this.loaded,
        flushing: flushing ?? this.flushing,
      );
}

class _SentItem {
  final String id;
  final ProgressJournalEntry snapshot;
  final int ageSeconds;
  final Set<String> sentAddLowerNames;

  const _SentItem({
    required this.id,
    required this.snapshot,
    required this.ageSeconds,
    required this.sentAddLowerNames,
  });
}

@Riverpod(keepAlive: true)
class ProgressJournalNotifier extends _$ProgressJournalNotifier {
  static const int _journalVersion = 1;
  static const int _maxBatchSize = 200;
  static const int _maxBackoffSeconds = 300;

  final Map<String, Map<String, ProgressJournalEntry>> _byTenant = <String, Map<String, ProgressJournalEntry>>{};
  final Set<String> _legacyFallbackTenants = <String>{};
  final Set<String> _legacyTagsUnsupportedTenants = <String>{};
  final Map<String, Map<String, Set<String>>> _inFlightAddNamesByKey = <String, Map<String, Set<String>>>{};
  final Map<String, String> _knownTagNamesById = <String, String>{};
  final Map<String, RefusedPositionNotice> _refusedPositions = <String, RefusedPositionNotice>{};

  late final String _sessionId;
  final Stopwatch _stopwatch = Stopwatch()..start();

  String? _activeAccountKey;
  String? _loadedDataDir;
  bool _loaded = false;
  Future<void>? _loadFuture;
  bool _dirty = false;

  Timer? _persistTimer;
  Timer? _periodicFlushTimer;
  Timer? _backoffTimer;
  Timer? _coalesceTimer;
  AppLifecycleListener? _lifecycle;

  Future<void>? _inFlightPersist;
  Future<void>? _inFlightFlush;
  bool _pendingForcedFlush = false;
  int _backoffSeconds = 0;
  DateTime? _nextRetryAt;
  int _noticeSeq = 0;

  @override
  ProgressJournalState build() {
    _sessionId = progressJournalSessionIdOverride?.call() ?? _generateSessionId();

    final initialSettings = ref.read(settingsProvider).value;
    if (initialSettings != null) {
      _activeAccountKey = computeMediaSyncScopeKey(initialSettings.serverUrl, initialSettings.token);
    }

    ref.listen(settingsProvider, (previous, next) {
      final s = next.value;
      if (s == null) return;
      final nextKey = computeMediaSyncScopeKey(s.serverUrl, s.token);
      final changed = _activeAccountKey != nextKey;
      _activeAccountKey = nextKey;
      if (changed) {
        _refusedPositions.clear();
        _resetBackoff();
        _emitState();
        _syncPeriodicTimer();
      }
      if (!isProgressJournalWebPlatform()) {
        if (!_loaded || _loadedDataDir != s.dataStorageDirectory) {
          unawaited(ensureLoaded().then((_) {
            if (ref.mounted && progressJournalAutoFlush && pendingCountForActiveTenant() > 0) {
              unawaited(flush());
            }
          }));
        } else if (changed && progressJournalAutoFlush && pendingCountForActiveTenant() > 0) {
          unawaited(flush());
        }
      }
    });

    ref.listen(serverAccessProvider, (previous, next) {
      if (next.canPoll && !(previous?.canPoll ?? false)) {
        _resetBackoff();
        _syncPeriodicTimer();
        if (!isProgressJournalWebPlatform() && progressJournalAutoFlush && pendingCountForActiveTenant() > 0) {
          unawaited(flush());
        }
      } else if (!next.canPoll) {
        _periodicFlushTimer?.cancel();
        _periodicFlushTimer = null;
        _backoffTimer?.cancel();
        _backoffTimer = null;
      }
    });

    try {
      _lifecycle = AppLifecycleListener(
        onPause: () {
          if (!isProgressJournalWebPlatform()) {
            unawaited(persistNow());
          }
        },
        onHide: () {
          if (!isProgressJournalWebPlatform()) {
            unawaited(persistNow());
          }
        },
        onResume: () {
          if (!isProgressJournalWebPlatform()) {
            notifyServerReachable();
          }
        },
      );
    } catch (_) {
      // Pure VM unit tests without WidgetsBinding do not have a lifecycle channel.
    }

    ref.onDispose(() {
      _persistTimer?.cancel();
      _persistTimer = null;
      _periodicFlushTimer?.cancel();
      _periodicFlushTimer = null;
      _backoffTimer?.cancel();
      _backoffTimer = null;
      _coalesceTimer?.cancel();
      _coalesceTimer = null;
      _lifecycle?.dispose();
      _lifecycle = null;
    });

    if (!isProgressJournalWebPlatform()) {
      unawaited(ensureLoaded().then((_) {
        if (ref.mounted && progressJournalAutoFlush && pendingCountForActiveTenant() > 0) {
          unawaited(flush());
        }
      }));
    }

    return const ProgressJournalState();
  }

  static String _generateSessionId() {
    final rng = Random.secure();
    return List.generate(4, (_) => rng.nextInt(1 << 32).toRadixString(16).padLeft(8, '0')).join();
  }

  int _nowMonoMs() => progressJournalMonoMsOverride?.call() ?? _stopwatch.elapsedMilliseconds;

  String? _resolveActiveAccountKey() {
    final s = ref.read(settingsProvider).value;
    if (s != null) {
      _activeAccountKey = computeMediaSyncScopeKey(s.serverUrl, s.token);
    }
    return _activeAccountKey;
  }

  Future<String?> _resolveActiveAccountKeyAsync() async {
    final current = _resolveActiveAccountKey();
    if (current != null) return current;
    try {
      final s = await ref.read(settingsProvider.future);
      if (!ref.mounted) return null;
      _activeAccountKey = computeMediaSyncScopeKey(s.serverUrl, s.token);
      return _activeAccountKey;
    } catch (_) {
      return null;
    }
  }

  /// Ensures `progress_journal.json` has been loaded from disk before merging or flushing.
  Future<void> ensureLoaded() {
    if (isProgressJournalWebPlatform()) {
      _loaded = true;
      return Future<void>.value();
    }
    final currentDataDir = ref.read(settingsProvider).value?.dataStorageDirectory;
    if (_loaded && (currentDataDir == null || currentDataDir == _loadedDataDir)) {
      return Future<void>.value();
    }
    if (_loadFuture != null) {
      return _loadFuture!;
    }
    final future = _loadFromDisk();
    _loadFuture = future;
    return future.whenComplete(() {
      if (identical(_loadFuture, future)) {
        _loadFuture = null;
      }
    });
  }

  Future<void> _loadFromDisk() async {
    final container = ref.container;
    try {
      await _resolveActiveAccountKeyAsync();
      final sp = await container.read(storePlacesProvider.future);
      if (!ref.mounted) return;
      _loadedDataDir = sp.dataDir;
      if (sp.dataDir.isEmpty) {
        _loaded = true;
        _emitState();
        return;
      }
      final file = sp.progressJournalFile();
      if (file.existsSync()) {
        try {
          final decoded = jsonDecode(file.readAsStringSync());
          if (decoded is Map<String, dynamic>) {
            final tenants = decoded['tenants'];
            if (tenants is Map<String, dynamic>) {
              for (final tenantEntry in tenants.entries) {
                final accountKey = tenantEntry.key;
                final rawMap = tenantEntry.value;
                if (rawMap is! Map<String, dynamic>) continue;
                final tenantBucket = _byTenant.putIfAbsent(accountKey, () => <String, ProgressJournalEntry>{});
                for (final recEntry in rawMap.entries) {
                  final recId = recEntry.key;
                  final rawItem = recEntry.value;
                  if (rawItem is! Map<String, dynamic>) continue;
                  // Never overwrite a newer in-memory entry recorded before disk load finished.
                  if (tenantBucket.containsKey(recId)) continue;
                  try {
                    final parsed = ProgressJournalEntry.fromJson(rawItem);
                    if (!parsed.isEmpty) {
                      tenantBucket[recId] = parsed;
                    }
                  } catch (e, s) {
                    AppLoggers.media.w('Skipping malformed journal entry $recId', error: e, stackTrace: s);
                  }
                }
                if (tenantBucket.isEmpty) {
                  _byTenant.remove(accountKey);
                }
              }
            }
          }
        } catch (e, s) {
          AppLoggers.media.w('Skipping unreadable progress journal ${file.path}', error: e, stackTrace: s);
        }
      }
      _loaded = true;
      _emitState();
      _syncPeriodicTimer();
    } catch (e, s) {
      AppLoggers.media.w('Failed to initialize progress journal', error: e, stackTrace: s);
      _loaded = true;
      if (ref.mounted) _emitState();
    }
  }

  /// Current session ID (exposed via method for tests).
  @visibleForTesting
  String currentSessionId() => _sessionId;

  /// Current backoff delay in seconds (0 when healthy; exposed for tests).
  @visibleForTesting
  int currentBackoffSeconds() => _backoffSeconds;

  /// Whether [accountKey] has switched to legacy fallback endpoints after a `404`.
  @visibleForTesting
  bool isLegacyFallbackForAccount(String accountKey) => _legacyFallbackTenants.contains(accountKey);

  /// Snapshot of a recording's pending entry for the active tenant (for tests).
  @visibleForTesting
  ProgressJournalEntry? debugEntryFor(String recordingId, {String? accountKey}) {
    final key = accountKey ?? _resolveActiveAccountKey();
    if (key == null) return null;
    return _byTenant[key]?[recordingId]?.copyWith();
  }

  /// Number of recordings with unconfirmed changes for the currently active tenant.
  int pendingCountForActiveTenant() {
    final key = _resolveActiveAccountKey();
    if (key == null) return 0;
    final map = _byTenant[key];
    if (map == null || map.isEmpty) return 0;
    var count = 0;
    for (final entry in map.values) {
      if (!entry.isEmpty) count++;
    }
    return count;
  }

  /// Computes `age_seconds` for [entry] using monotonic elapsed time inside the
  /// same process session and wall-clock difference across restarts.
  int computeAgeSeconds(ProgressJournalEntry entry) {
    if (!entry.hasScalarChanges) return 0;
    if (entry.sessionId != null && entry.sessionId == _sessionId && entry.monoMs != null) {
      final elapsedMs = _nowMonoMs() - entry.monoMs!;
      return elapsedMs <= 0 ? 0 : elapsedMs ~/ 1000;
    }
    if (entry.wallAt != null) {
      final diff = progressJournalWallClock().toUtc().difference(entry.wallAt!.toUtc()).inSeconds;
      return diff < 0 ? 0 : diff;
    }
    return 0;
  }

  ProgressJournalEntry? _getOrCreateEntry(String recordingId) {
    final key = _resolveActiveAccountKey();
    if (key == null || recordingId.isEmpty) return null;
    final map = _byTenant.putIfAbsent(key, () => <String, ProgressJournalEntry>{});
    return map.putIfAbsent(recordingId, ProgressJournalEntry.new);
  }

  void _touchScalarMetadata(ProgressJournalEntry entry, String? baseTag) {
    if (!entry.hasScalarChanges) {
      entry.baseTag = (baseTag != null && baseTag.isNotEmpty) ? baseTag : null;
    }
    entry.wallAt = progressJournalWallClock().toUtc();
    entry.monoMs = _nowMonoMs();
    entry.sessionId = _sessionId;
    entry.progressRev++;
  }

  /// Records a playback position update. Never clears `seen` when [finished] is `false`.
  void recordPosition(
    String id,
    Duration position, {
    bool finished = false,
    String? baseTag,
    bool alreadySeen = false,
  }) {
    if (isProgressJournalWebPlatform() || id.isEmpty) return;
    final entry = _getOrCreateEntry(id);
    if (entry == null) return;

    _touchScalarMetadata(entry, baseTag);
    final sec = position.inSeconds < 0 ? 0 : position.inSeconds;
    entry.position = sec;
    if (finished && !alreadySeen) {
      entry.seen = true;
    }
    _dirty = true;
    _emitState();
    _syncPeriodicTimer();
    if (finished) {
      unawaited(persistNow());
    } else {
      _scheduleDebouncedPersist();
    }
  }

  /// Records an explicit seen (`true`) or unseen (`false`) toggle.
  void recordSeen(String id, bool seen, {String? baseTag}) {
    if (isProgressJournalWebPlatform() || id.isEmpty) return;
    final entry = _getOrCreateEntry(id);
    if (entry == null) return;

    _touchScalarMetadata(entry, baseTag);
    entry.seen = seen;
    _dirty = true;
    _emitState();
    _syncPeriodicTimer();
    unawaited(persistNow());
  }

  /// Records an explicit hidden (`true`) or unhidden (`false`) toggle.
  void recordHidden(String id, bool hidden, {String? baseTag}) {
    if (isProgressJournalWebPlatform() || id.isEmpty) return;
    final entry = _getOrCreateEntry(id);
    if (entry == null) return;

    _touchScalarMetadata(entry, baseTag);
    entry.hidden = hidden;
    _dirty = true;
    _emitState();
    _syncPeriodicTimer();
    unawaited(persistNow());
  }

  /// Records attaching a tag to recording [id]. Synthetic `local:` IDs are routed
  /// through [recordTagAttachByName] and never placed into `tag_add_ids`.
  void recordTagAttach(String id, TagRef tag, {List<Tag>? catalog}) {
    if (isProgressJournalWebPlatform() || id.isEmpty) return;
    if (isLocalTagId(tag.id)) {
      recordTagAttachByName(id, tag.name, catalog: catalog);
      return;
    }
    final entry = _getOrCreateEntry(id);
    if (entry == null) return;

    _knownTagNamesById[tag.id] = tag.name;
    final lower = tag.name.toLowerCase();
    entry.tagRemoveIds.remove(tag.id);
    if (!entry.tagAddIds.contains(tag.id)) {
      entry.tagAddIds.add(tag.id);
    }
    entry.tagAddNames.removeWhere((n) => n.toLowerCase() == lower);
    entry.pendingDetachNames.remove(lower);
    entry.tagsRev++;
    _dirty = true;
    _emitState();
    _syncPeriodicTimer();
    unawaited(persistNow());
  }

  /// Records creating/attaching a tag by [rawName]. If a real server tag matching
  /// `lower(name)` exists in [catalog] (or `tagsProvider`), delegates to
  /// [recordTagAttach] and returns that real [TagRef]. Otherwise queues
  /// `tag_add_names` and returns a temporary `local:<lower_name>` [TagRef].
  TagRef recordTagAttachByName(String id, String rawName, {List<Tag>? catalog}) {
    final normalized = TagNameValidator.normalize(rawName);
    final lower = normalized.toLowerCase();
    final effectiveCatalog = catalog ?? _readCurrentCatalogTags();
    for (final t in effectiveCatalog) {
      if (!isLocalTagId(t.id) && t.name.toLowerCase() == lower) {
        final realRef = t.toRef();
        recordTagAttach(id, realRef, catalog: effectiveCatalog);
        return realRef;
      }
    }

    final localRef = TagRef(id: localTagIdForName(normalized), name: normalized);
    if (isProgressJournalWebPlatform() || id.isEmpty) {
      return localRef;
    }

    final entry = _getOrCreateEntry(id);
    if (entry == null) return localRef;

    if (!entry.tagAddNames.any((n) => n.toLowerCase() == lower)) {
      entry.tagAddNames.add(normalized);
    }
    entry.pendingDetachNames.remove(lower);
    entry.tagsRev++;
    _dirty = true;
    _emitState();
    _syncPeriodicTimer();
    unawaited(persistNow());
    return localRef;
  }

  /// Records detaching [tagId] from recording [id]. If [tagId] is a synthetic
  /// `local:` tag that is currently in flight in an active flush for [id], tracks
  /// its lowercase name in `pendingDetachNames` so the resolved server tag ID will
  /// be detached in a follow-up flush.
  void recordTagDetach(String id, String tagId) {
    if (isProgressJournalWebPlatform() || id.isEmpty) return;
    final key = _resolveActiveAccountKey();
    if (key == null) return;

    if (isLocalTagId(tagId)) {
      final lower = localTagNameKey(tagId);
      final map = _byTenant[key];
      final entry = map?[id];
      final inFlightNames = _inFlightAddNamesByKey[key]?[id];
      final isInFlight = inFlightNames != null && inFlightNames.contains(lower);

      if (entry != null) {
        entry.tagAddNames.removeWhere((n) => n.toLowerCase() == lower);
        if (isInFlight) {
          entry.pendingDetachNames.add(lower);
        }
        entry.tagsRev++;
        if (entry.isEmpty) {
          map!.remove(id);
          if (map.isEmpty) _byTenant.remove(key);
        }
      } else if (isInFlight) {
        final created = _getOrCreateEntry(id);
        if (created != null) {
          created.pendingDetachNames.add(lower);
          created.tagsRev++;
        }
      }
      _dirty = true;
      _emitState();
      _syncPeriodicTimer();
      unawaited(persistNow());
      return;
    }

    final entry = _getOrCreateEntry(id);
    if (entry == null) return;
    entry.tagAddIds.remove(tagId);
    if (!entry.tagRemoveIds.contains(tagId)) {
      entry.tagRemoveIds.add(tagId);
    }
    entry.tagsRev++;
    _dirty = true;
    _emitState();
    _syncPeriodicTimer();
    unawaited(persistNow());
  }

  /// Returns `true` if any pending journal entry for the active tenant references
  /// an offline-created tag with lowercase name [lowerName].
  bool hasPendingLocalTagName(String lowerName) {
    final key = _resolveActiveAccountKey();
    if (key == null) return false;
    final map = _byTenant[key];
    if (map == null) return false;
    for (final entry in map.values) {
      if (entry.tagAddNames.any((n) => n.toLowerCase() == lowerName)) {
        return true;
      }
    }
    return false;
  }

  List<Tag> _readCurrentCatalogTags() {
    if (!ref.container.exists(tagsProvider)) return const <Tag>[];
    return ref.container.read(tagsProvider).value?.tags ?? const <Tag>[];
  }

  /// Merges unconfirmed local scalars and tag deltas onto [fromServer].
  RecordingInfo merge(RecordingInfo fromServer, {List<Tag>? catalog}) {
    if (isProgressJournalWebPlatform()) return fromServer;
    final key = _resolveActiveAccountKey();
    if (key == null) return fromServer;
    final entry = _byTenant[key]?[fromServer.id];
    if (entry == null || entry.isEmpty) return fromServer;

    final mergedPosition = entry.position ?? fromServer.position;
    final DateTime? mergedSeenAt;
    if (entry.seen == true) {
      mergedSeenAt = fromServer.seenAt ?? entry.wallAt ?? progressJournalWallClock().toUtc();
    } else if (entry.seen == false) {
      mergedSeenAt = null;
    } else {
      mergedSeenAt = fromServer.seenAt;
    }

    final DateTime? mergedHiddenAt;
    if (entry.hidden == true) {
      mergedHiddenAt = fromServer.hiddenAt ?? entry.wallAt ?? progressJournalWallClock().toUtc();
    } else if (entry.hidden == false) {
      mergedHiddenAt = null;
    } else {
      mergedHiddenAt = fromServer.hiddenAt;
    }

    List<TagRef> mergedTags = fromServer.tags;
    if (entry.hasTagChanges || entry.pendingDetachNames.isNotEmpty) {
      final effectiveCatalog = catalog ?? _readCurrentCatalogTags();
      final catalogById = <String, Tag>{for (final t in effectiveCatalog) t.id: t};
      final result = <TagRef>[];
      final presentIds = <String>{};
      final presentLowerNames = <String>{};

      for (final tag in fromServer.tags) {
        if (entry.tagRemoveIds.contains(tag.id)) continue;
        if (entry.pendingDetachNames.contains(tag.name.toLowerCase())) continue;
        if (presentIds.add(tag.id)) {
          presentLowerNames.add(tag.name.toLowerCase());
          result.add(tag);
        }
      }

      for (final addId in entry.tagAddIds) {
        if (presentIds.contains(addId)) continue;
        final catTag = catalogById[addId];
        final name = catTag?.name ?? _knownTagNamesById[addId];
        if (name == null || name.isEmpty) continue;
        presentIds.add(addId);
        presentLowerNames.add(name.toLowerCase());
        result.add(TagRef(id: addId, name: name));
      }

      for (final addName in entry.tagAddNames) {
        final lower = addName.toLowerCase();
        if (presentLowerNames.contains(lower)) continue;
        final localId = localTagIdForName(addName);
        if (presentIds.add(localId)) {
          presentLowerNames.add(lower);
          result.add(TagRef(id: localId, name: addName));
        }
      }

      result.sort((a, b) => TagNameValidator.compareNames(a.name, b.name));
      mergedTags = result;
    }

    return fromServer.copyWith(
      position: mergedPosition,
      seenAt: mergedSeenAt,
      hiddenAt: mergedHiddenAt,
      tags: mergedTags,
    );
  }

  /// Preserves still-pending offline-created `local:` tags in the catalog unless a
  /// real server tag with the same `lower(name)` is already present.
  List<Tag> mergeTagCatalog(List<Tag> serverTags) {
    if (isProgressJournalWebPlatform()) return serverTags;
    final key = _resolveActiveAccountKey();

    final realTags = <Tag>[
      for (final t in serverTags)
        if (!isLocalTagId(t.id)) t,
    ];
    for (final t in realTags) {
      _knownTagNamesById[t.id] = t.name;
    }

    if (key == null) {
      realTags.sort((a, b) => TagNameValidator.compareNames(a.name, b.name));
      return realTags;
    }

    final presentLowerNames = <String>{for (final t in realTags) t.name.toLowerCase()};
    final pendingCounts = <String, int>{};
    final pendingDisplayNames = <String, String>{};

    final map = _byTenant[key];
    if (map != null) {
      for (final entry in map.values) {
        for (final name in entry.tagAddNames) {
          final lower = name.toLowerCase();
          if (presentLowerNames.contains(lower)) continue;
          pendingDisplayNames.putIfAbsent(lower, () => name);
          pendingCounts[lower] = (pendingCounts[lower] ?? 0) + 1;
        }
      }
    }

    final merged = <Tag>[
      ...realTags,
      for (final e in pendingDisplayNames.entries)
        Tag(
          id: localTagIdForName(e.value),
          name: e.value,
          recordingCount: pendingCounts[e.key] ?? 1,
        ),
    ];
    merged.sort((a, b) => TagNameValidator.compareNames(a.name, b.name));
    return merged;
  }

  /// Dismisses the refused-position notice for [recordingId] (for example after the
  /// user taps "Re-read position" or closes the banner).
  void dismissRefusedPosition(String recordingId) {
    if (_refusedPositions.remove(recordingId) != null) {
      _emitState();
    }
  }

  /// Test helper or internal hook to record a refused-position notice directly.
  @visibleForTesting
  void publishRefusedPositionForTest(String recordingId, Duration serverPosition) {
    _refusedPositions[recordingId] = RefusedPositionNotice(
      recordingId: recordingId,
      serverPosition: serverPosition,
      noticedAt: progressJournalWallClock(),
      seq: ++_noticeSeq,
    );
    _emitState();
  }

  /// Triggers an immediate non-blocking flush for explicit user edits (flags,
  /// tags, pause, exit) when automatic flushing is enabled and `canPoll` is true.
  void scheduleFlushForEdit() {
    if (isProgressJournalWebPlatform() || !progressJournalAutoFlush || !ref.mounted) return;
    if (!ref.read(serverAccessProvider).canPoll) return;
    unawaited(flush());
  }

  /// Schedules a coalesced (~1 s) or immediate flush for playback updates when the
  /// last flush succeeded and `serverAccessProvider.canPoll` is `true`.
  void scheduleFlushForPlayback({bool immediate = false}) {
    if (isProgressJournalWebPlatform() || !progressJournalAutoFlush || !ref.mounted) return;
    if (!ref.read(serverAccessProvider).canPoll) return;
    if (_backoffSeconds > 0) return;

    if (immediate) {
      _coalesceTimer?.cancel();
      _coalesceTimer = null;
      unawaited(flush());
      return;
    }

    if (_coalesceTimer != null) return;
    _coalesceTimer = Timer(progressJournalPlaybackCoalesce, () {
      _coalesceTimer = null;
      if (ref.mounted && pendingCountForActiveTenant() > 0) {
        unawaited(flush());
      }
    });
  }

  /// Called on any successful API response elsewhere in the app or on
  /// `AppLifecycleState.resumed`: resets backoff and flushes if pending.
  void notifyServerReachable() {
    if (isProgressJournalWebPlatform() || !ref.mounted) return;
    _resetBackoff();
    if (progressJournalAutoFlush && pendingCountForActiveTenant() > 0 && ref.read(serverAccessProvider).canPoll) {
      unawaited(flush());
    }
  }

  void _scheduleDebouncedPersist() {
    if (!ref.mounted) return;
    if (_persistTimer != null) return;
    _persistTimer = Timer(progressJournalPersistDebounce, () {
      _persistTimer = null;
      if (ref.mounted) {
        unawaited(persistNow());
      }
    });
  }

  /// Persists the entire multi-tenant journal atomically to `<dataDir>/progress_journal.json`.
  ///
  /// Always awaits any in-flight persistence pass and re-writes if new edits arrived
  /// while the previous write was running (breaking immediately on error or disposal).
  Future<void> persistNow() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    if (isProgressJournalWebPlatform() || !ref.mounted) return;
    while (ref.mounted) {
      final inFlight = _inFlightPersist;
      if (inFlight != null) {
        await inFlight;
        continue;
      }
      if (!_dirty) return;
      final pass = _doPersist();
      _inFlightPersist = pass;
      final bool succeeded;
      try {
        succeeded = await pass;
      } finally {
        if (identical(_inFlightPersist, pass)) {
          _inFlightPersist = null;
        }
      }
      if (!succeeded || !_dirty) return;
    }
  }

  Future<bool> _doPersist() async {
    if (!ref.mounted) return false;
    final container = ref.container;
    final payload = _encodeJournalEnvelope();
    _dirty = false;
    try {
      final sp = await container.read(storePlacesProvider.future);
      if (sp.dataDir.isEmpty) return true;
      await writeLocalJson(sp.progressJournalFile(), payload, flush: true);
      return true;
    } catch (e, s) {
      _dirty = true;
      AppLoggers.media.w('Failed to persist progress journal', error: e, stackTrace: s);
      return false;
    }
  }

  Map<String, dynamic> _encodeJournalEnvelope() {
    final tenantsJson = <String, dynamic>{};
    for (final tenantEntry in _byTenant.entries) {
      final itemsJson = <String, dynamic>{};
      for (final recEntry in tenantEntry.value.entries) {
        if (!recEntry.value.hasWireChanges) continue;
        itemsJson[recEntry.key] = recEntry.value.toJson();
      }
      if (itemsJson.isNotEmpty) {
        tenantsJson[tenantEntry.key] = itemsJson;
      }
    }
    return <String, dynamic>{
      'version': _journalVersion,
      'tenants': tenantsJson,
    };
  }

  void _resetBackoff() {
    _backoffSeconds = 0;
    _nextRetryAt = null;
    _backoffTimer?.cancel();
    _backoffTimer = null;
  }

  void _scheduleBackoff() {
    if (!ref.mounted) return;
    _backoffSeconds = _backoffSeconds == 0 ? 1 : min(_backoffSeconds * 2, _maxBackoffSeconds);
    _nextRetryAt = progressJournalWallClock().add(Duration(seconds: _backoffSeconds));
    _backoffTimer?.cancel();
    _backoffTimer = Timer(Duration(seconds: _backoffSeconds), () {
      _backoffTimer = null;
      if (!ref.mounted) return;
      if (pendingCountForActiveTenant() > 0 && ref.read(serverAccessProvider).canPoll) {
        unawaited(flush());
      }
    });
  }

  void _syncPeriodicTimer() {
    if (!ref.mounted) return;
    final hasPending = pendingCountForActiveTenant() > 0;
    final canPoll = ref.read(serverAccessProvider).canPoll;
    if (hasPending && canPoll && !isProgressJournalWebPlatform()) {
      _periodicFlushTimer ??= Timer.periodic(progressJournalPeriodicInterval, (_) {
        if (!ref.mounted) {
          _periodicFlushTimer?.cancel();
          _periodicFlushTimer = null;
          return;
        }
        if (pendingCountForActiveTenant() == 0 || !ref.read(serverAccessProvider).canPoll) {
          _periodicFlushTimer?.cancel();
          _periodicFlushTimer = null;
          return;
        }
        unawaited(flush());
      });
    } else {
      _periodicFlushTimer?.cancel();
      _periodicFlushTimer = null;
    }
  }

  void _emitState() {
    if (!ref.mounted) return;
    state = ProgressJournalState(
      pendingCount: pendingCountForActiveTenant(),
      refusedPositions: Map<String, RefusedPositionNotice>.unmodifiable(_refusedPositions),
      loaded: _loaded,
      flushing: _inFlightFlush != null,
    );
  }

  /// Flushes pending entries for the currently active tenant to the server.
  Future<void> flush({bool force = false}) async {
    if (isProgressJournalWebPlatform()) return;
    if (_inFlightFlush != null) {
      if (force) {
        _pendingForcedFlush = true;
        await _inFlightFlush;
      } else {
        await _inFlightFlush;
      }
      return;
    }

    final completer = Completer<void>();
    _inFlightFlush = completer.future;
    _emitState();

    try {
      await _runFlushLoop(force: force);
      while (_pendingForcedFlush && ref.mounted) {
        _pendingForcedFlush = false;
        await _runFlushLoop(force: true);
      }
    } finally {
      if (identical(_inFlightFlush, completer.future)) {
        _inFlightFlush = null;
      }
      if (!completer.isCompleted) {
        completer.complete();
      }
      _emitState();
      _syncPeriodicTimer();
    }
  }

  Future<void> _runFlushLoop({required bool force}) async {
    await ensureLoaded();
    if (!ref.mounted) return;

    final settings = await ref.read(settingsProvider.future);
    if (!ref.mounted) return;
    if (settings.serverUrl.isEmpty || settings.token.isEmpty) return;

    final accessState = ref.read(serverAccessProvider);
    if (!accessState.canPoll) return;

    if (!force && _nextRetryAt != null && progressJournalWallClock().isBefore(_nextRetryAt!)) {
      return;
    }

    final accountKey = computeMediaSyncScopeKey(settings.serverUrl, settings.token);
    final accessNotifier = ref.read(serverAccessProvider.notifier);
    void reportAccess(int statusCode) {
      accessNotifier.answered(settings.serverUrl, settings.token, statusCode);
    }

    // Drain chunks of <= 200 items until empty or an error stops the pass.
    var safetyIterations = 0;
    while (ref.mounted && safetyIterations < 100) {
      safetyIterations++;
      final tenantMap = _byTenant[accountKey];
      if (tenantMap == null || tenantMap.isEmpty) break;

      final batch = <_SentItem>[];
      for (final mapEntry in tenantMap.entries) {
        if (!mapEntry.value.hasWireChanges) continue;
        final snap = mapEntry.value.copyWith();
        batch.add(_SentItem(
          id: mapEntry.key,
          snapshot: snap,
          ageSeconds: computeAgeSeconds(snap),
          sentAddLowerNames: {for (final n in snap.tagAddNames) n.toLowerCase()},
        ));
        if (batch.length >= _maxBatchSize) break;
      }
      if (batch.isEmpty) break;

      if (_legacyFallbackTenants.contains(accountKey)) {
        final keepGoing = await _flushLegacyBatch(
          accountKey: accountKey,
          serverUrl: settings.serverUrl,
          token: settings.token,
          reportAccess: reportAccess,
          batch: batch,
        );
        if (!keepGoing) break;
        continue;
      }

      _registerInFlightAddNames(accountKey, batch);
      try {
        final wireItems = <Map<String, dynamic>>[
          for (final item in batch) item.snapshot.toWireJson(id: item.id, ageSeconds: item.ageSeconds),
        ];

        final response = await putProgressBatch(
          serverUrl: settings.serverUrl,
          token: settings.token,
          items: wireItems,
          reportAccess: reportAccess,
        );

        _resetBackoff();
        await _applyBatchResponse(
          accountKey: accountKey,
          batch: batch,
          response: response,
        );
        _dirty = true;
        await persistNow();
      } on HttpStatusError catch (e, s) {
        if (e.statusCode == 401 || e.statusCode == 403) {
          AppLoggers.api.w('Progress flush rejected with HTTP ${e.statusCode}; pausing until access restored');
          break;
        }
        if (e.statusCode == 404) {
          AppLoggers.api.i('PUT /api/recordings/progress returned 404 for tenant; using legacy fallback');
          _legacyFallbackTenants.add(accountKey);
          _clearInFlightAddNames(accountKey, batch);
          final keepGoing = await _flushLegacyBatch(
            accountKey: accountKey,
            serverUrl: settings.serverUrl,
            token: settings.token,
            reportAccess: reportAccess,
            batch: batch,
          );
          if (!keepGoing) break;
          continue;
        }
        if (e.statusCode == 400 || e.statusCode == 422) {
          AppLoggers.api.e(
            'Progress batch validation error HTTP ${e.statusCode}: ${e.body}',
            error: e,
            stackTrace: s,
          );
          _scheduleBackoff();
          break;
        }
        AppLoggers.api.w('Progress batch failed with HTTP ${e.statusCode}; backing off', error: e, stackTrace: s);
        _scheduleBackoff();
        break;
      } catch (e, s) {
        AppLoggers.api.w('Progress batch flush offline/failed; backing off', error: e, stackTrace: s);
        _scheduleBackoff();
        break;
      } finally {
        _clearInFlightAddNames(accountKey, batch);
      }
    }
  }

  void _registerInFlightAddNames(String accountKey, List<_SentItem> batch) {
    final map = _inFlightAddNamesByKey.putIfAbsent(accountKey, () => <String, Set<String>>{});
    for (final item in batch) {
      if (item.sentAddLowerNames.isNotEmpty) {
        map[item.id] = Set<String>.from(item.sentAddLowerNames);
      }
    }
  }

  void _clearInFlightAddNames(String accountKey, List<_SentItem> batch) {
    final map = _inFlightAddNamesByKey[accountKey];
    if (map == null) return;
    for (final item in batch) {
      map.remove(item.id);
    }
    if (map.isEmpty) {
      _inFlightAddNamesByKey.remove(accountKey);
    }
  }

  Future<void> _applyBatchResponse({
    required String accountKey,
    required List<_SentItem> batch,
    required ProgressBatchResponse response,
  }) async {
    final isActiveTenant = accountKey == _resolveActiveAccountKey();

    // 1. Reconcile any newly resolved server tags across remaining journal entries and app state.
    if (response.tags.isNotEmpty) {
      _reconcileJournalEntriesForResolvedTags(accountKey, response.tags);
      if (isActiveTenant && ref.mounted) {
        await ref.container.read(tagsProvider.notifier).reconcileOfflineTags(response.tags);
      }
    }

    // 2. Pair results with sent snapshots in request order.
    final resultsByIndex = response.results;
    for (var i = 0; i < batch.length; i++) {
      final sent = batch[i];
      ProgressBatchItemResult? result;
      if (i < resultsByIndex.length && resultsByIndex[i].id == sent.id) {
        result = resultsByIndex[i];
      } else {
        for (final candidate in resultsByIndex) {
          if (candidate.id == sent.id) {
            result = candidate;
            break;
          }
        }
      }
      if (result == null) continue;

      final tenantMap = _byTenant[accountKey];
      final current = tenantMap?[sent.id];

      if (!result.found) {
        tenantMap?.remove(sent.id);
        if (tenantMap != null && tenantMap.isEmpty) {
          _byTenant.remove(accountKey);
        }
        continue;
      }

      // Resolve any remaining pendingDetachNames against result.tags as a safety net.
      if (current != null && current.pendingDetachNames.isNotEmpty && result.tags != null) {
        for (final tr in result.tags!) {
          final lower = tr.name.toLowerCase();
          if (current.pendingDetachNames.remove(lower)) {
            current.tagAddIds.remove(tr.id);
            if (!current.tagRemoveIds.contains(tr.id)) {
              current.tagRemoveIds.add(tr.id);
            }
            current.tagsRev++;
          }
        }
      }

      final scalarUnchanged = current == null || current.progressRev == sent.snapshot.progressRev;
      if (scalarUnchanged) {
        if (current != null) {
          current.position = null;
          current.seen = null;
          current.hidden = null;
          current.baseTag = null;
          current.wallAt = null;
          current.monoMs = null;
          current.sessionId = null;
        }
        if (sent.snapshot.hasScalarChanges && !result.applied) {
          AppLoggers.media.i(
            'Server refused scalar progress for ${sent.id}: '
            'local(pos=${sent.snapshot.position}, seen=${sent.snapshot.seen}, hidden=${sent.snapshot.hidden}) '
            'vs server(pos=${result.position}, seenAt=${result.seenAt}, hiddenAt=${result.hiddenAt})',
          );
          if (isActiveTenant &&
              sent.snapshot.position != null &&
              result.position != null &&
              result.position != sent.snapshot.position) {
            _refusedPositions[sent.id] = RefusedPositionNotice(
              recordingId: sent.id,
              serverPosition: Duration(seconds: result.position!),
              noticedAt: progressJournalWallClock(),
              seq: ++_noticeSeq,
            );
          }
        }
      } else {
        // Newer scalar edits arrived while request was in flight:
        // preserve newer local scalar edits and advance baseTag ONLY when applied == true.
        if (result.applied && result.progressTag != null && result.progressTag!.isNotEmpty) {
          current.baseTag = result.progressTag;
        }
      }

      final tagsUnchanged = current == null || current.tagsRev == sent.snapshot.tagsRev;
      if (tagsUnchanged) {
        if (current != null) {
          current.tagAddIds.clear();
          current.tagAddNames.clear();
          current.tagRemoveIds.clear();
        }
      }

      if (current != null && current.isEmpty) {
        tenantMap?.remove(sent.id);
        if (tenantMap != null && tenantMap.isEmpty) {
          _byTenant.remove(accountKey);
        }
      }

      if (isActiveTenant && ref.mounted) {
        await _persistConfirmedResultToCache(
          result: result,
          applyScalars: scalarUnchanged,
          applyTagsDirectly: tagsUnchanged,
        );
      }
    }

    _emitState();
  }

  void _reconcileJournalEntriesForResolvedTags(String accountKey, List<Tag> resolvedTags) {
    final byLower = <String, Tag>{for (final t in resolvedTags) t.name.toLowerCase(): t};
    for (final t in resolvedTags) {
      _knownTagNamesById[t.id] = t.name;
    }

    final tenantMap = _byTenant[accountKey];
    if (tenantMap == null) return;

    for (final entry in tenantMap.values) {
      if (entry.pendingDetachNames.isNotEmpty) {
        final matchedDetaches = <String>[];
        for (final lower in entry.pendingDetachNames) {
          final serverTag = byLower[lower];
          if (serverTag != null) {
            matchedDetaches.add(lower);
            entry.tagAddIds.remove(serverTag.id);
            if (!entry.tagRemoveIds.contains(serverTag.id)) {
              entry.tagRemoveIds.add(serverTag.id);
            }
            entry.tagsRev++;
          }
        }
        entry.pendingDetachNames.removeAll(matchedDetaches);
      }

      if (entry.tagAddNames.isNotEmpty) {
        final remaining = <String>[];
        for (final name in entry.tagAddNames) {
          final serverTag = byLower[name.toLowerCase()];
          if (serverTag != null) {
            if (!entry.tagRemoveIds.contains(serverTag.id) && !entry.tagAddIds.contains(serverTag.id)) {
              entry.tagAddIds.add(serverTag.id);
            }
          } else {
            remaining.add(name);
          }
        }
        entry.tagAddNames = remaining;
      }
    }
  }

  Future<void> _persistConfirmedResultToCache({
    required ProgressBatchItemResult result,
    required bool applyScalars,
    required bool applyTagsDirectly,
  }) async {
    final container = ref.container;
    final recId = result.id;

    RecordingInfo transformRecording(RecordingInfo current) {
      var updated = current;
      if (applyScalars) {
        updated = updated.copyWith(
          position: result.position ?? updated.position,
          seenAt: result.seenAt,
          hiddenAt: result.hiddenAt,
          progressTag: result.progressTag ?? updated.progressTag,
        );
      }
      if (result.tags != null) {
        if (applyTagsDirectly) {
          final sorted = List<TagRef>.from(result.tags!)
            ..sort((a, b) => TagNameValidator.compareNames(a.name, b.name));
          updated = updated.copyWith(tags: sorted);
        } else {
          // Pass server tags through journal.merge so in-flight tag deltas remain intact.
          final merged = merge(updated.copyWith(tags: result.tags!));
          updated = updated.copyWith(tags: merged.tags);
        }
      }
      return updated;
    }

    RecordingInfo? persisted;
    try {
      final sp = await container.read(storePlacesProvider.future);
      if (sp.dataDir.isNotEmpty) {
        final file = File(p.join(sp.recordings().path, recId));
        if (file.existsSync()) {
          await updateLocalJson(file, (json) {
            final current = RecordingInfo.fromJson(json);
            final next = transformRecording(current);
            persisted = next;
            return next.toJson();
          }, flush: false);
        }
      }
    } catch (e, s) {
      AppLoggers.media.w('Failed to persist confirmed progress for $recId', error: e, stackTrace: s);
    }

    if (container.exists(recordingProvider(recId))) {
      final openRec = container.read(recordingProvider(recId)).value;
      if (openRec != null) {
        final nextOpen = transformRecording(openRec).copyWith(hasLocalFile: openRec.hasLocalFile);
        container.read(recordingProvider(recId).notifier).applyLocalRecording(nextOpen);
        persisted ??= nextOpen;
      }
    }

    if (persisted != null && container.exists(rawMediaListProvider)) {
      await container.read(rawMediaListProvider.notifier).upsertLocalRecording(
            persisted!,
            persistToDisk: false,
          );
    }
  }

  /// Legacy per-recording fallback when an older server returns `404` on
  /// `PUT /api/recordings/progress`.
  Future<bool> _flushLegacyBatch({
    required String accountKey,
    required String serverUrl,
    required String token,
    required void Function(int statusCode) reportAccess,
    required List<_SentItem> batch,
  }) async {
    final isActiveTenant = accountKey == _resolveActiveAccountKey();
    final tagsApi = TagsApiClient(serverUrl: serverUrl, token: token);
    final resolvedTags = <Tag>[];

    _registerInFlightAddNames(accountKey, batch);
    try {
      for (final sent in batch) {
        final snap = sent.snapshot;
        final recId = sent.id;
        var recordingDeleted = false;

        try {
          // 1. Scalar fields via legacy endpoints (`finished: false` preserves exact position).
          if (snap.position != null) {
            await putPositionHttp(
              serverUrl: serverUrl,
              token: token,
              recordingId: recId,
              position: Duration(seconds: snap.position!),
              finished: false,
              reportAccess: reportAccess,
            );
          }
          if (snap.seen != null) {
            await setSeenHttp(
              serverUrl: serverUrl,
              token: token,
              recordingId: recId,
              seen: snap.seen!,
              reportAccess: reportAccess,
            );
          }
          if (snap.hidden != null) {
            await setHiddenHttp(
              serverUrl: serverUrl,
              token: token,
              recordingId: recId,
              hidden: snap.hidden!,
              reportAccess: reportAccess,
            );
          }
        } on HttpStatusError catch (e) {
          if (e.statusCode == 401 || e.statusCode == 403) {
            return false;
          }
          if (e.statusCode == 404) {
            recordingDeleted = true;
          } else {
            _scheduleBackoff();
            return false;
          }
        } catch (e, s) {
          AppLoggers.api.w('Legacy progress fallback failed for $recId', error: e, stackTrace: s);
          _scheduleBackoff();
          return false;
        }

        if (recordingDeleted) {
          final tenantMap = _byTenant[accountKey];
          tenantMap?.remove(recId);
          if (tenantMap != null && tenantMap.isEmpty) _byTenant.remove(accountKey);
          _dirty = true;
          await persistNow();
          continue;
        }

        // 2. Tag deltas via legacy `/api/recordings/{id}/tags*` endpoints.
        if (snap.hasTagChanges && !_legacyTagsUnsupportedTenants.contains(accountKey)) {
          try {
            for (final tagId in snap.tagRemoveIds) {
              await tagsApi.detachTag(recId, tagId);
            }
            for (final tagId in snap.tagAddIds) {
              await tagsApi.attachTag(recId, tagId);
            }
            for (final name in snap.tagAddNames) {
              final tag = await tagsApi.attachTagByName(recId, name);
              resolvedTags.add(tag);
            }
          } on HttpStatusError catch (e) {
            if (e.statusCode == 401 || e.statusCode == 403) {
              reportAccess(e.statusCode);
              return false;
            }
            if (e.statusCode == 404) {
              // Pre-006 server does not support tags: clear tag deltas for this tenant.
              AppLoggers.api.i('Legacy tag endpoint returned 404; clearing tag deltas for tenant');
              _legacyTagsUnsupportedTenants.add(accountKey);
              _clearAllTagDeltasForTenant(accountKey);
            } else {
              _scheduleBackoff();
              return false;
            }
          } catch (e, s) {
            AppLoggers.api.w('Legacy tag fallback failed for $recId', error: e, stackTrace: s);
            _scheduleBackoff();
            return false;
          }
        } else if (snap.hasTagChanges && _legacyTagsUnsupportedTenants.contains(accountKey)) {
          _clearAllTagDeltasForTenant(accountKey);
        }

        // Clear confirmed fields respecting in-flight revisions.
        final tenantMap = _byTenant[accountKey];
        final current = tenantMap?[recId];
        if (current != null) {
          if (current.progressRev == snap.progressRev) {
            current.position = null;
            current.seen = null;
            current.hidden = null;
            current.baseTag = null;
            current.wallAt = null;
            current.monoMs = null;
            current.sessionId = null;
          }
          if (current.tagsRev == snap.tagsRev) {
            current.tagAddIds.clear();
            current.tagAddNames.clear();
            current.tagRemoveIds.clear();
          }
          if (current.isEmpty) {
            tenantMap!.remove(recId);
            if (tenantMap.isEmpty) _byTenant.remove(accountKey);
          }
        }
        _dirty = true;
      }

      if (resolvedTags.isNotEmpty) {
        _reconcileJournalEntriesForResolvedTags(accountKey, resolvedTags);
        if (isActiveTenant && ref.mounted) {
          await ref.container.read(tagsProvider.notifier).reconcileOfflineTags(resolvedTags);
        }
      }

      _resetBackoff();
      _dirty = true;
      await persistNow();
      _emitState();
      return true;
    } finally {
      _clearInFlightAddNames(accountKey, batch);
      if (_dirty) {
        await persistNow();
      }
      _emitState();
    }
  }

  void _clearAllTagDeltasForTenant(String accountKey) {
    final tenantMap = _byTenant[accountKey];
    if (tenantMap == null) return;
    final emptyIds = <String>[];
    for (final entry in tenantMap.entries) {
      entry.value.tagAddIds.clear();
      entry.value.tagAddNames.clear();
      entry.value.tagRemoveIds.clear();
      entry.value.pendingDetachNames.clear();
      if (entry.value.isEmpty) {
        emptyIds.add(entry.key);
      }
    }
    for (final id in emptyIds) {
      tenantMap.remove(id);
    }
    if (tenantMap.isEmpty) {
      _byTenant.remove(accountKey);
    }
  }
}
