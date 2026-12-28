import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../model/recording_info.dart';
import '../utils/logger_provider.dart';
import 'api_riverpod.dart';
import 'directories_riverpod.dart';
import 'media_list_riverpod.dart';
import 'local_json.dart';
import 'progress_journal_riverpod.dart';

part 'recording_riverpod.g.dart';

@riverpod
class RecordingNotifier extends _$RecordingNotifier {
  ({String? baseTag, bool alreadySeen})? _lastMutationMeta;

  /// Consumes pre-mutation `(baseTag, alreadySeen)` captured by the most recent
  /// [putPosition] or [applyLocalFlags] call on this notifier.
  ({String? baseTag, bool alreadySeen})? consumeLastMutationMeta() {
    final meta = _lastMutationMeta;
    _lastMutationMeta = null;
    return meta;
  }

  @override
  Future<RecordingInfo> build(String recordingId) async {
    if (isProgressJournalWebPlatform()) {
      return _fromWeb();
    }
    return _fromDisk();
  }

  Future<RecordingInfo> _fromDisk() async {
    final stopwatch = Stopwatch()..start();
    try {
      final sp = await ref.watch(storePlacesProvider.future);
      final journal = ref.read(progressJournalProvider.notifier);
      await journal.ensureLoaded();

      final recordingFile = File(p.join(sp.recordings().path, recordingId));

      final recording = RecordingInfo.fromJson(jsonDecode(recordingFile.readAsStringSync()));
      for (final df in recording.files) {
        if (File(p.join(sp.media().path, df)).existsSync()) {
          recording.hasLocalFile = true;
          break;
        }
      }
      return journal.merge(recording);
    } catch (e, s) {
      AppLoggers.media.e('Failed to load recording from disk', error: e, stackTrace: s);
      rethrow;
    } finally {
      AppLoggers.media.d('Load recording $recordingId from disk: elapsed=${stopwatch.elapsed}');
    }
  }

  Future<RecordingInfo> _fromWeb() async {
    final stopwatch = Stopwatch()..start();
    try {
      return await ref.refresh(getRecordingProvider(recordingId).future);
    } catch (e, s) {
      AppLoggers.media.e('Failed to load recording from server', error: e, stackTrace: s);
      rethrow;
    } finally {
      AppLoggers.media.d('Load recording $recordingId from server: elapsed=${stopwatch.elapsed}');
    }
  }

  Future<RecordingInfo?> _pullFromServer({bool Function()? shouldCommit}) async {
    final stopwatch = Stopwatch()..start();
    try {
      final container = ref.container;
      final placesFuture = container.read(storePlacesProvider.future);
      final sp = await placesFuture;
      final recording = await container.refresh(getRecordingProvider(recordingId).future);
      if (recording.id != recordingId) throw const FormatException('Server returned a different recording ID');

      final journal = container.read(progressJournalProvider.notifier);
      await journal.ensureLoaded();
      journal.notifyServerReachable();

      // Guard against stale periodic polls overwriting an in-flight or just-finished
      // mutation on disk, in provider state, or in rawMediaListProvider.
      if (shouldCommit != null && !shouldCommit()) return null;

      final merged = journal.merge(recording);
      for (final df in merged.files) {
        if (File(p.join(sp.media().path, df)).existsSync()) {
          merged.hasLocalFile = true;
          break;
        }
      }

      final recordingFile = File(p.join(sp.recordings().path, recordingId));
      await writeLocalJson(recordingFile, merged.toJson());

      return merged;
    } catch (e, s) {
      AppLoggers.media.e('Failed to pull recording from server', error: e, stackTrace: s);
      rethrow;
    } finally {
      AppLoggers.media.d('Pull recording $recordingId from server: elapsed=${stopwatch.elapsed}');
    }
  }

  /// Refreshes this recording from the server.
  ///
  /// When [shouldCommit] is provided (periodic 3 s poll ticks), it is evaluated
  /// after the HTTP response arrives and before writing `<dataDir>/recordings/<id>`,
  /// updating [state], or upserting into [rawMediaListProvider]. Returning `false`
  /// discards the stale response completely.
  Future<void> refreshFromServer({bool Function()? shouldCommit}) async {
    final container = ref.container;
    RecordingInfo? updated;
    if (!isProgressJournalWebPlatform()) {
      try {
        final newRecording = await _pullFromServer(shouldCommit: shouldCommit);
        if (shouldCommit != null && !shouldCommit()) return;
        if (newRecording == null) return;
        updated = newRecording;
        if (ref.mounted) state = AsyncValue.data(newRecording);
      } catch (_) {
        // The pull already logged the error. The local recording stays usable.
        if (shouldCommit != null && !shouldCommit()) return;
      }
    } else {
      try {
        final newRecording = await container.refresh(getRecordingProvider(recordingId).future);
        if (shouldCommit != null && !shouldCommit()) return;
        updated = newRecording;
        if (ref.mounted) state = AsyncValue.data(newRecording);
      } catch (_) {
        if (shouldCommit != null && !shouldCommit()) return;
      }
    }
    // Synchronize the unfiltered library cache in O(1) without invalidating
    // RawMediaListNotifier or re-reading all recordings from disk.
    if (updated != null && container.exists(rawMediaListProvider)) {
      await container.read(rawMediaListProvider.notifier).upsertLocalRecording(
            updated,
            persistToDisk: false,
          );
    }
  }

  /// Updates the in-memory recording snapshot immediately after a local mutation
  /// (e.g., tag attach/detach/rename/delete) without waiting for a server poll.
  void applyLocalRecording(RecordingInfo updated) {
    if (!ref.mounted) return;
    state = AsyncValue.data(updated);
  }

  Future<void> putPosition(Duration? position, bool finished) async {
    if (isProgressJournalWebPlatform()) return;

    final stopwatch = Stopwatch()..start();

    try {
      final container = ref.container;
      final sp = await container.read(storePlacesProvider.future);
      final recordingFile = File(p.join(sp.recordings().path, recordingId));

      RecordingInfo? updated;
      if (recordingFile.existsSync()) {
        await updateLocalJson(recordingFile, (json) {
          final recording = RecordingInfo.fromJson(json);
          _lastMutationMeta = (baseTag: recording.progressTag, alreadySeen: recording.seenAt != null);
          if (position != null) recording.position = position.inSeconds;
          // Never clear seenAt when finished == false; re-watching an already-seen
          // recording preserves its seen_at timestamp until explicit unsetSeen.
          if (finished && recording.seenAt == null) {
            recording.seenAt = DateTime.now().toUtc();
          }
          recording.updatedAt = DateTime.now().toUtc();
          updated = recording;
          return recording.toJson();
        });
      } else if (ref.mounted && state.value != null) {
        final current = state.value!;
        _lastMutationMeta = (baseTag: current.progressTag, alreadySeen: current.seenAt != null);
        updated = current.copyWith(
          position: position?.inSeconds ?? current.position,
          seenAt: (finished && current.seenAt == null) ? DateTime.now().toUtc() : current.seenAt,
          updatedAt: DateTime.now().toUtc(),
        );
      }

      if (updated != null) {
        final hasLocal = (ref.mounted ? state.value?.hasLocalFile : null) ?? updated!.hasLocalFile;
        final withLocalFlag = updated!.copyWith(hasLocalFile: hasLocal);
        if (ref.mounted) {
          state = AsyncValue.data(withLocalFlag);
        }
        if (container.exists(rawMediaListProvider)) {
          await container.read(rawMediaListProvider.notifier).upsertLocalRecording(
                withLocalFlag,
                persistToDisk: false,
              );
        }
      }
    } catch (e, s) {
      AppLoggers.media.e('Failed to put position for recording', error: e, stackTrace: s);
    } finally {
      AppLoggers.media.d('Put position for recording $recordingId: elapsed=${stopwatch.elapsed}');
    }
  }

  /// Applies explicit local `seen` and/or `hidden` flag toggles across disk JSON,
  /// [RecordingNotifier.state], and [rawMediaListProvider].
  Future<void> applyLocalFlags({bool? seen, bool? hidden, DateTime? at}) async {
    if (isProgressJournalWebPlatform()) return;
    if (seen == null && hidden == null) return;

    final stopwatch = Stopwatch()..start();
    final now = (at ?? DateTime.now()).toUtc();

    try {
      final container = ref.container;
      final sp = await container.read(storePlacesProvider.future);
      final recordingFile = File(p.join(sp.recordings().path, recordingId));

      RecordingInfo? updated;
      if (recordingFile.existsSync()) {
        await updateLocalJson(recordingFile, (json) {
          final recording = RecordingInfo.fromJson(json);
          _lastMutationMeta = (baseTag: recording.progressTag, alreadySeen: recording.seenAt != null);
          if (seen != null) {
            recording.seenAt = seen ? (recording.seenAt ?? now) : null;
          }
          if (hidden != null) {
            recording.hiddenAt = hidden ? (recording.hiddenAt ?? now) : null;
          }
          recording.updatedAt = now;
          updated = recording;
          return recording.toJson();
        });
      } else if (ref.mounted && state.value != null) {
        final current = state.value!;
        _lastMutationMeta = (baseTag: current.progressTag, alreadySeen: current.seenAt != null);
        updated = current.copyWith(
          seenAt: seen == null ? current.seenAt : (seen ? (current.seenAt ?? now) : null),
          hiddenAt: hidden == null ? current.hiddenAt : (hidden ? (current.hiddenAt ?? now) : null),
          updatedAt: now,
        );
      }

      if (updated != null) {
        final hasLocal = (ref.mounted ? state.value?.hasLocalFile : null) ?? updated!.hasLocalFile;
        final withLocalFlag = updated!.copyWith(hasLocalFile: hasLocal);
        if (ref.mounted) {
          state = AsyncValue.data(withLocalFlag);
        }
        if (container.exists(rawMediaListProvider)) {
          await container.read(rawMediaListProvider.notifier).upsertLocalRecording(
                withLocalFlag,
                persistToDisk: false,
              );
        }
      }
    } catch (e, s) {
      AppLoggers.media.e('Failed to apply local flags for recording', error: e, stackTrace: s);
    } finally {
      AppLoggers.media.d('Apply local flags for recording $recordingId: elapsed=${stopwatch.elapsed}');
    }
  }
}
