import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:ilovlya/src/api/media_list_riverpod.dart';
import 'package:ilovlya/src/api/progress_journal_riverpod.dart';
import 'package:ilovlya/src/api/recording_riverpod.dart';
import 'package:ilovlya/src/utils/logger_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../model/download.dart';
import '../model/progress_change.dart';
import '../model/recording_info.dart';
import '../model/tenant.dart';
import '../model/url_info.dart';
import '../settings/settings_provider.dart';
import 'api.dart';
import 'exceptions.dart';
import 'server_access_riverpod.dart';

part 'api_riverpod.g.dart';

typedef HttpMethod = Future<http.Response> Function(Uri, {Map<String, String>? headers});

/// What reports to [serverAccessProvider] how the server took the token of a request about to be sent, both as the
/// settings have them now. Only the requests the list polls report it: their answer decides whether the polling goes on
/// (#211). Taken before the request: a provider nobody listens to, refreshed for one answer, may be disposed by the time
/// it comes.
void Function(int statusCode) serverAccess(Ref ref) {
  final settings = ref.read(settingsProvider).requireValue;
  final access = ref.read(serverAccessProvider.notifier);
  return (statusCode) => access.answered(settings.serverUrl, settings.token, statusCode);
}

Map<String, String> getAuthHeader(Ref ref) {
  return <String, String>{"Authorization": ref.watch(settingsProvider.select((value) => value.requireValue.token))};
}

@riverpod
Future<URLInfo> getUrlInfo(Ref ref, String url) async {
  AppLoggers.api.d('Getting URL info: $url');

  final serverURL = ref.watch(settingsProvider.select((value) => value.requireValue.serverUrl));
  const path = '/api/url-info';
  final encodedURL = Uri.encodeComponent(url);
  final u = Uri.parse("$serverURL$path?url=$encodedURL");

  try {
    final res = await http.get(u, headers: getAuthHeader(ref)).timeout(requestTimeoutLong);

    AppLoggers.api.i('URL info response: statusCode=${res.statusCode}, bodyLength=${res.body.length}');

    if (res.statusCode >= 400) {
      throw HttpStatusError.by("Unable to get propositions for $url", res);
    }

    final urlInfo = URLInfo.fromJson(jsonDecode(utf8.decode(res.bodyBytes)));
    AppLoggers.api.d('URL info parsed successfully');
    return urlInfo;
  } catch (e, st) {
    AppLoggers.api.e('Failed to get URL info', error: e, stackTrace: st);
    rethrow;
  }
}

@riverpod
Future<RecordingInfo> addRecording(Ref ref, String url) async {
  AppLoggers.api.d('Adding recording: $url');

  final serverURL = ref.watch(settingsProvider.select((value) => value.requireValue.serverUrl));
  const path = '/api/recordings';

  try {
    final res = await http
        .post(
          Uri.parse("$serverURL$path"),
          headers: getAuthHeader(ref)
            ..addAll({
              'Content-Type': 'application/json; charset=UTF-8',
            }),
          body: jsonEncode(<String, String>{
            'url': url,
          }),
        )
        .timeout(requestTimeout);

    AppLoggers.api.i('Add recording response: statusCode=${res.statusCode}');

    if (res.statusCode >= 400) {
      throw HttpStatusError.by("Unable to post recording for $url", res);
    }

    final recordingInfo = RecordingInfo.fromJson(jsonDecode(utf8.decode(res.bodyBytes)));
    AppLoggers.api.i('Recording added successfully: id=${recordingInfo.id}');
    return recordingInfo;
  } catch (e, st) {
    AppLoggers.api.e('Failed to add recording', error: e, stackTrace: st);
    rethrow;
  }
}

@riverpod
Future<List<RecordingInfo>> listRecordings(Ref ref, int offset, int limit, {String sortBy = "created_at"}) async {
  AppLoggers.api.d('Listing recordings: offset=$offset, limit=$limit, sortBy=$sortBy');

  final serverURL = ref.watch(settingsProvider.select((value) => value.requireValue.serverUrl));
  const path = '/api/recordings';

  try {
    final headers = getAuthHeader(ref);
    final access = serverAccess(ref);
    final res = await http.get(Uri.parse("$serverURL$path?offset=$offset&limit=$limit&sort_by=$sortBy"), headers: headers).timeout(requestTimeout);
    access(res.statusCode);

    AppLoggers.api.i('List recordings response: statusCode=${res.statusCode}');

    if (res.statusCode >= 400) {
      throw HttpStatusError.by("Unable to get list of recordings", res);
    }

    final recordings = RecordingInfo.fromJsonList(jsonDecode(utf8.decode(res.bodyBytes)));
    for (final r in recordings) {
      r.thumbnailUrl = serverURL + r.thumbnailUrl;
    }

    AppLoggers.api.i('Recordings loaded successfully: count=${recordings.length}');
    return recordings;
  } catch (e, st) {
    AppLoggers.api.e('Failed to list recordings', error: e, stackTrace: st);
    rethrow;
  }
}

@riverpod
Future<RecordingInfo> getRecording(Ref ref, String id) async {
  final serverURL = ref.watch(settingsProvider.select((value) => value.requireValue.serverUrl));
  final path = '/api/recordings/$id';

  final res = await http.get(Uri.parse("$serverURL$path"), headers: getAuthHeader(ref)).timeout(requestTimeout);

  if (res.statusCode >= 400) {
    throw HttpStatusError.by("Unable to get recording with id=$id", res);
  }
  final recording = RecordingInfo.fromJson(jsonDecode(utf8.decode(res.bodyBytes)));
  recording.thumbnailUrl = serverURL + recording.thumbnailUrl;
  return recording;
}

@riverpod
Future<Download> getDownload(Ref ref, String id) async {
  final serverURL = ref.watch(settingsProvider.select((value) => value.requireValue.serverUrl));
  final path = '/api/recordings/downloads/$id';

  final res = await http.get(Uri.parse("$serverURL$path"), headers: getAuthHeader(ref)).timeout(requestTimeout);

  if (res.statusCode >= 400) {
    throw HttpStatusError.by("Unable to get download with id=$id", res);
  }
  final download = Download.fromJson(jsonDecode(utf8.decode(res.bodyBytes)));
  download.url = serverURL + download.url;
  return download;
}

@riverpod
Future<List<Download>> listDownloads(Ref ref, String recordingId) async {
  final serverURL = ref.watch(settingsProvider.select((value) => value.requireValue.serverUrl));

  final path = '/api/recordings/$recordingId/downloads';

  final res = await http.get(Uri.parse("$serverURL$path"), headers: getAuthHeader(ref)).timeout(requestTimeout);

  if (res.statusCode >= 400) {
    throw HttpStatusError.by("Unable to get list of downloads for $recordingId", res);
  }

  final downloads = Download.fromJsonList(jsonDecode(utf8.decode(res.bodyBytes)));
  for (final d in downloads) {
    d.url = serverURL + d.url;
  }
  return downloads;
}

@riverpod
Future<Download> newDownload(Ref ref, String recordingId, String format) async {
  final serverURL = ref.watch(settingsProvider.select((value) => value.requireValue.serverUrl));
  final path = '/api/recordings/$recordingId/downloads';

  final res = await http
      .post(
        Uri.parse("$serverURL$path"),
        body: <String, String>{
          "format": format,
        },
        headers: getAuthHeader(ref),
      )
      .timeout(requestTimeout);

  if (res.statusCode >= 400) {
    throw HttpStatusError.by("Unable to start downloading format $format for $recordingId", res);
  }
  return Download.fromJson(jsonDecode(utf8.decode(res.bodyBytes)));
}

RecordingInfo? _findExistingRecording(ProviderContainer container, String recordingId) {
  final recProvider = recordingProvider(recordingId);
  if (container.exists(recProvider)) {
    final value = container.read(recProvider).value;
    if (value != null) return value;
  }
  if (container.exists(rawMediaListProvider)) {
    final list = container.read(rawMediaListProvider).value;
    if (list != null) {
      for (final r in list) {
        if (r.id == recordingId) return r;
      }
    }
  }
  return null;
}

/// Sends a batch of progress and tag deltas to `PUT /api/recordings/progress`.
Future<ProgressBatchResponse> putProgressBatch({
  required String serverUrl,
  required String token,
  required List<Map<String, dynamic>> items,
  void Function(int statusCode)? reportAccess,
}) async {
  const path = '/api/recordings/progress';
  final res = await http
      .put(
        Uri.parse('$serverUrl$path'),
        headers: <String, String>{
          'Authorization': token,
          'Content-Type': 'application/json; charset=UTF-8',
        },
        body: jsonEncode(<String, dynamic>{'items': items}),
      )
      .timeout(requestTimeout);
  reportAccess?.call(res.statusCode);

  if (res.statusCode >= 400) {
    throw HttpStatusError.by('Unable to put progress batch (${items.length} items)', res);
  }

  final decoded = jsonDecode(utf8.decode(res.bodyBytes));
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Progress batch response must be a JSON object');
  }
  return ProgressBatchResponse.fromJson(decoded);
}

/// Direct HTTP `PUT /api/recordings/{id}/position` (used on Web and 404 legacy fallback).
Future<void> putPositionHttp({
  required String serverUrl,
  required String token,
  required String recordingId,
  required Duration position,
  required bool finished,
  void Function(int statusCode)? reportAccess,
}) async {
  final path = '/api/recordings/$recordingId/position';
  final res = await http
      .put(
        Uri.parse('$serverUrl$path'),
        headers: <String, String>{
          'Authorization': token,
          'Content-Type': 'application/json; charset=UTF-8',
        },
        body: jsonEncode(<String, dynamic>{
          'position': position.inSeconds,
          'finished': finished,
        }),
      )
      .timeout(const Duration(seconds: 5));
  reportAccess?.call(res.statusCode);

  if (res.statusCode >= 400) {
    throw HttpStatusError.by('Unable to post position $position for $recordingId', res);
  }
}

/// Direct HTTP `PUT`/`DELETE /api/recordings/{id}/seen` (used on Web and 404 legacy fallback).
Future<void> setSeenHttp({
  required String serverUrl,
  required String token,
  required String recordingId,
  required bool seen,
  void Function(int statusCode)? reportAccess,
}) async {
  final path = '/api/recordings/$recordingId/seen';
  final HttpMethod method = seen ? http.put : http.delete;
  final res = await method(
    Uri.parse('$serverUrl$path'),
    headers: <String, String>{'Authorization': token},
  ).timeout(requestTimeout);
  reportAccess?.call(res.statusCode);

  if (res.statusCode >= 400) {
    throw HttpStatusError.by('Unable to set or unset seen for $recordingId', res);
  }
}

/// Direct HTTP `PUT`/`DELETE /api/recordings/{id}/hidden` (used on Web and 404 legacy fallback).
Future<void> setHiddenHttp({
  required String serverUrl,
  required String token,
  required String recordingId,
  required bool hidden,
  void Function(int statusCode)? reportAccess,
}) async {
  final path = '/api/recordings/$recordingId/hidden';
  final HttpMethod method = hidden ? http.put : http.delete;
  final res = await method(
    Uri.parse('$serverUrl$path'),
    headers: <String, String>{'Authorization': token},
  ).timeout(requestTimeout);
  reportAccess?.call(res.statusCode);

  if (res.statusCode >= 400) {
    throw HttpStatusError.by('Unable to set or unset hidden for $recordingId', res);
  }
}

@riverpod
Future<void> setHidden(Ref ref, String recordingId) async {
  final link = ref.keepAlive();
  try {
    if (isProgressJournalWebPlatform()) {
      final settings = await ref.read(settingsProvider.future);
      await setHiddenHttp(
        serverUrl: settings.serverUrl,
        token: settings.token,
        recordingId: recordingId,
        hidden: true,
      );
      return;
    }

    final container = ref.container;
    final journal = container.read(progressJournalProvider.notifier);
    await journal.ensureLoaded();
    final existing = _findExistingRecording(container, recordingId);
    final recProvider = recordingProvider(recordingId);
    final recSub = container.listen(recProvider, (_, _) {});
    try {
      await container.read(recProvider.notifier).applyLocalFlags(hidden: true);
      final meta = container.read(recProvider.notifier).consumeLastMutationMeta();
      journal.recordHidden(recordingId, true, baseTag: existing?.progressTag ?? meta?.baseTag);
      journal.scheduleFlushForEdit();
    } finally {
      recSub.close();
    }
  } finally {
    link.close();
  }
}

@riverpod
Future<void> unsetHidden(Ref ref, String recordingId) async {
  final link = ref.keepAlive();
  try {
    if (isProgressJournalWebPlatform()) {
      final settings = await ref.read(settingsProvider.future);
      await setHiddenHttp(
        serverUrl: settings.serverUrl,
        token: settings.token,
        recordingId: recordingId,
        hidden: false,
      );
      return;
    }

    final container = ref.container;
    final journal = container.read(progressJournalProvider.notifier);
    await journal.ensureLoaded();
    final existing = _findExistingRecording(container, recordingId);
    final recProvider = recordingProvider(recordingId);
    final recSub = container.listen(recProvider, (_, _) {});
    try {
      await container.read(recProvider.notifier).applyLocalFlags(hidden: false);
      final meta = container.read(recProvider.notifier).consumeLastMutationMeta();
      journal.recordHidden(recordingId, false, baseTag: existing?.progressTag ?? meta?.baseTag);
      journal.scheduleFlushForEdit();
    } finally {
      recSub.close();
    }
  } finally {
    link.close();
  }
}

@riverpod
Future<void> setSeen(Ref ref, String recordingId) async {
  final link = ref.keepAlive();
  try {
    if (isProgressJournalWebPlatform()) {
      final settings = await ref.read(settingsProvider.future);
      await setSeenHttp(
        serverUrl: settings.serverUrl,
        token: settings.token,
        recordingId: recordingId,
        seen: true,
      );
      return;
    }

    final container = ref.container;
    final journal = container.read(progressJournalProvider.notifier);
    await journal.ensureLoaded();
    final existing = _findExistingRecording(container, recordingId);
    final recProvider = recordingProvider(recordingId);
    final recSub = container.listen(recProvider, (_, _) {});
    try {
      await container.read(recProvider.notifier).applyLocalFlags(seen: true);
      final meta = container.read(recProvider.notifier).consumeLastMutationMeta();
      journal.recordSeen(recordingId, true, baseTag: existing?.progressTag ?? meta?.baseTag);
      journal.scheduleFlushForEdit();
    } finally {
      recSub.close();
    }
  } finally {
    link.close();
  }
}

@riverpod
Future<void> unsetSeen(Ref ref, String recordingId) async {
  final link = ref.keepAlive();
  try {
    if (isProgressJournalWebPlatform()) {
      final settings = await ref.read(settingsProvider.future);
      await setSeenHttp(
        serverUrl: settings.serverUrl,
        token: settings.token,
        recordingId: recordingId,
        seen: false,
      );
      return;
    }

    final container = ref.container;
    final journal = container.read(progressJournalProvider.notifier);
    await journal.ensureLoaded();
    final existing = _findExistingRecording(container, recordingId);
    final recProvider = recordingProvider(recordingId);
    final recSub = container.listen(recProvider, (_, _) {});
    try {
      await container.read(recProvider.notifier).applyLocalFlags(seen: false);
      final meta = container.read(recProvider.notifier).consumeLastMutationMeta();
      journal.recordSeen(recordingId, false, baseTag: existing?.progressTag ?? meta?.baseTag);
      journal.scheduleFlushForEdit();
    } finally {
      recSub.close();
    }
  } finally {
    link.close();
  }
}

//g.PUT("/recordings/:id/position", cont.putPosition)
@riverpod
Future<void> putPosition(Ref ref, String recordingId, Duration position, bool finished) async {
  final link = ref.keepAlive();
  try {
    if (isProgressJournalWebPlatform()) {
      final settings = await ref.read(settingsProvider.future);
      await putPositionHttp(
        serverUrl: settings.serverUrl,
        token: settings.token,
        recordingId: recordingId,
        position: position,
        finished: finished,
      );
      return;
    }

    final container = ref.container;
    final journal = container.read(progressJournalProvider.notifier);
    await journal.ensureLoaded();
    final existing = _findExistingRecording(container, recordingId);
    final recProvider = recordingProvider(recordingId);
    final recSub = container.listen(recProvider, (_, _) {});
    try {
      await container.read(recProvider.notifier).putPosition(position, finished);
      final meta = container.read(recProvider.notifier).consumeLastMutationMeta();
      final baseTag = existing?.progressTag ?? meta?.baseTag;
      final alreadySeen = existing != null ? existing.seenAt != null : (meta?.alreadySeen ?? false);
      journal.recordPosition(
        recordingId,
        position,
        finished: finished,
        baseTag: baseTag,
        alreadySeen: alreadySeen,
      );
      journal.scheduleFlushForPlayback(immediate: finished);
    } finally {
      recSub.close();
    }
  } finally {
    link.close();
  }
}

@riverpod
Future<Tenant> getTenant(Ref ref) async {
  final container = ref.container;
  final serverURL = ref.watch(settingsProvider.select((value) => value.requireValue.serverUrl));
  const path = '/api/tenant';

  final headers = getAuthHeader(ref);
  final access = serverAccess(ref);
  final res = await http.get(Uri.parse("$serverURL$path"), headers: headers).timeout(requestTimeout);
  access(res.statusCode);

  if (res.statusCode >= 400) {
    throw HttpStatusError.by("Unable to get tenant info", res);
  }
  if (!isProgressJournalWebPlatform() && container.exists(progressJournalProvider)) {
    container.read(progressJournalProvider.notifier).notifyServerReachable();
  }
  return Tenant.fromJson(jsonDecode(utf8.decode(res.bodyBytes)));
}

@riverpod
Future<void> deleteDownloadContent(Ref ref, String downloadId) async {
  final serverURL = ref.watch(settingsProvider.select((value) => value.requireValue.serverUrl));
  final path = '/api/recordings/downloads/$downloadId/content';
  final res = await http.delete(Uri.parse("$serverURL$path"), headers: getAuthHeader(ref)).timeout(requestTimeout);
  if (res.statusCode >= 400) {
    throw HttpStatusError.by("Unable to delete content for download $downloadId", res);
  }
}

@riverpod
Future<void> deleteRecordingDownloadsContent(Ref ref, String recordingId) async {
  final serverURL = ref.watch(settingsProvider.select((value) => value.requireValue.serverUrl));
  final path = '/api/recordings/$recordingId/content';
  final res = await http.delete(Uri.parse("$serverURL$path"), headers: getAuthHeader(ref)).timeout(requestTimeout);
  if (res.statusCode >= 400) {
    throw HttpStatusError.by("Unable to delete content all downloads for recording $recordingId", res);
  }
}
