import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:universal_platform/universal_platform.dart';

import '../model/recording_info.dart';
import '../utils/logger_provider.dart';
import 'api_riverpod.dart';
import 'directories_riverpod.dart';
import 'media_list_riverpod.dart';
import 'local_json.dart';

part 'recording_riverpod.g.dart';

@riverpod
class RecordingNotifier extends _$RecordingNotifier {
  @override
  Future<RecordingInfo> build(String recordingId) async {
    if (UniversalPlatform.isWeb) {
      return _fromWeb();
    }
    return _fromDisk();
  }

  Future<RecordingInfo> _fromDisk() async {
    final stopwatch = Stopwatch()..start();
    try {
      final sp = await ref.watch(storePlacesProvider.future);

      final recordingFile = File(p.join(sp.recordings().path, recordingId));

      final recording = RecordingInfo.fromJson(jsonDecode(recordingFile.readAsStringSync()));
      for (final df in recording.files) {
        if (File(p.join(sp.media().path, df)).existsSync()) {
          recording.hasLocalFile = true;
          break;
        }
      }
      return recording;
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

      // Guard against stale periodic polls overwriting an in-flight or just-finished
      // mutation on disk, in provider state, or in rawMediaListProvider.
      if (shouldCommit != null && !shouldCommit()) return null;

      final recordingFile = File(p.join(sp.recordings().path, recordingId));
      await writeLocalJson(recordingFile, recording.toJson());

      return recording;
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
  /// updating [state], or invalidating [rawMediaListProvider]. Returning `false`
  /// discards the stale response completely.
  Future<void> refreshFromServer({bool Function()? shouldCommit}) async {
    final container = ref.container;
    if (!UniversalPlatform.isWeb) {
      try {
        final newRecording = await _pullFromServer(shouldCommit: shouldCommit);
        if (shouldCommit != null && !shouldCommit()) return;
        if (newRecording == null) return;
        if (ref.mounted) state = AsyncValue.data(newRecording);
      } catch (_) {
        // The pull already logged the error. The local recording stays usable.
        if (shouldCommit != null && !shouldCommit()) return;
      }
    } else {
      try {
        final newRecording = await container.refresh(getRecordingProvider(recordingId).future);
        if (shouldCommit != null && !shouldCommit()) return;
        if (ref.mounted) state = AsyncValue.data(newRecording);
      } catch (_) {
        if (shouldCommit != null && !shouldCommit()) return;
      }
    }
    // Synchronize the unfiltered library cache.
    container.invalidate(rawMediaListProvider);
  }

  /// Updates the in-memory recording snapshot immediately after a local mutation
  /// (e.g., tag attach/detach/rename/delete) without waiting for a server poll.
  void applyLocalRecording(RecordingInfo updated) {
    if (!ref.mounted) return;
    state = AsyncValue.data(updated);
  }

  Future<void> putPosition(Duration? position, bool finished) async {
    if (UniversalPlatform.isWeb) return;

    final stopwatch = Stopwatch()..start();

    try {
      final sp = await ref.watch(storePlacesProvider.future);

      final recordingFile = File(p.join(sp.recordings().path, recordingId));

      await updateLocalJson(recordingFile, (json) {
        final recording = RecordingInfo.fromJson(json);
        if (position != null) recording.position = position.inSeconds;
        recording.seenAt = finished ? (recording.seenAt ?? DateTime.now()) : null;
        recording.updatedAt = DateTime.now();
        return recording.toJson();
      });
    } catch (e, s) {
      AppLoggers.media.e('Failed to put position for recording', error: e, stackTrace: s);
    } finally {
      AppLoggers.media.d('Put position for recording $recordingId: elapsed=${stopwatch.elapsed}');
    }
  }
}
