import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../model/download.dart';
import '../model/recording_info.dart';
import '../settings/settings_provider.dart';
import '../utils/logger_provider.dart';
import 'api.dart';
import 'api_riverpod.dart';
import 'exceptions.dart';

/// Thrown when the server answers `404 Not Found` to `GET /api/recordings/sync`,
/// indicating an older server that only implements `GET /api/recordings`.
class SyncEndpointUnsupportedError implements Exception {
  final String url;

  const SyncEndpointUnsupportedError({this.url = ''});

  int get statusCode => 404;

  @override
  String toString() => 'SyncEndpointUnsupportedError: 404 Not Found for $url';
}

/// Typed response envelope for `GET /api/recordings/sync`.
class RecordingsSyncPage {
  final bool notModified;
  final String? etag;
  final String cursor;
  final String fsEtag;
  final int totalCount;
  final bool hasMore;
  final String nextAfterCreatedAt;
  final String nextAfterUpdatedAt;
  final String nextAfterId;
  final List<RecordingInfo> recordings;

  /// `null` when `server_file_ids` is omitted from the JSON payload (fs_etag
  /// matched); non-null (possibly empty `{}`) when present so callers can
  /// reconcile `hasFile` flags, including clearing all flags on `[]`.
  final Set<String>? serverFileIds;

  /// `null` when `downloads` is omitted from the JSON payload (`include_details=false`);
  /// non-null (possibly empty `[]`) when `include_details=true`.
  final List<Download>? downloads;

  const RecordingsSyncPage({
    this.notModified = false,
    this.etag,
    this.cursor = '',
    this.fsEtag = '',
    this.totalCount = 0,
    this.hasMore = false,
    this.nextAfterCreatedAt = '',
    this.nextAfterUpdatedAt = '',
    this.nextAfterId = '',
    this.recordings = const [],
    this.serverFileIds,
    this.downloads,
  });

  const RecordingsSyncPage.notModified({this.etag})
      : notModified = true,
        cursor = '',
        fsEtag = '',
        totalCount = 0,
        hasMore = false,
        nextAfterCreatedAt = '',
        nextAfterUpdatedAt = '',
        nextAfterId = '',
        recordings = const [],
        serverFileIds = null,
        downloads = null;

  factory RecordingsSyncPage.fromJson(
    Map<String, dynamic> json, {
    required String serverUrl,
    String? etag,
  }) {
    final rawRecordings = json['recordings'] as List<dynamic>? ?? const [];
    final recordings = RecordingInfo.fromJsonList(rawRecordings);
    if (recordings.any((r) => r.id.isEmpty)) {
      throw const FormatException('Server recording has no ID');
    }
    for (final r in recordings) {
      r.thumbnailUrl = serverUrl + r.thumbnailUrl;
    }

    Set<String>? serverFileIds;
    if (json.containsKey('server_file_ids') && json['server_file_ids'] != null) {
      final rawIds = json['server_file_ids'] as List<dynamic>;
      serverFileIds = rawIds.map((e) => e as String).toSet();
    }

    List<Download>? downloads;
    if (json.containsKey('downloads') && json['downloads'] != null) {
      final rawDownloads = json['downloads'] as List<dynamic>;
      downloads = Download.fromJsonList(rawDownloads);
      for (final d in downloads) {
        d.url = serverUrl + d.url;
      }
    }

    return RecordingsSyncPage(
      notModified: false,
      etag: etag,
      cursor: json['cursor'] as String? ?? '',
      fsEtag: json['fs_etag'] as String? ?? '',
      totalCount: (json['total_count'] as num?)?.toInt() ?? 0,
      hasMore: json['has_more'] as bool? ?? false,
      nextAfterCreatedAt: json['next_after_created_at'] as String? ?? '',
      nextAfterUpdatedAt: json['next_after_updated_at'] as String? ?? '',
      nextAfterId: json['next_after_id'] as String? ?? '',
      recordings: recordings,
      serverFileIds: serverFileIds,
      downloads: downloads,
    );
  }
}

/// Calls `GET $serverUrl/api/recordings/sync` with optional incremental sync
/// cursors and conditional `If-None-Match` header.
///
/// Reports every HTTP response status (`200`, `304`, `401`, `404`, `>= 400`)
/// through [serverAccess] identically to [listRecordings] so `#211` auth-refusal
/// stop/resume remains intact.
Future<RecordingsSyncPage> fetchRecordingsSync(
  Ref ref, {
  String? since,
  String? afterCreatedAt,
  String? afterUpdatedAt,
  String? afterId,
  int limit = 500,
  String? fsEtag,
  String? ifNoneMatch,
  bool includeDetails = false,
}) async {
  AppLoggers.api.d(
    'Syncing recordings: since=$since, afterCreatedAt=$afterCreatedAt, '
    'afterUpdatedAt=$afterUpdatedAt, afterId=$afterId, limit=$limit, '
    'fsEtag=$fsEtag, includeDetails=$includeDetails, '
    'hasIfNoneMatch=${ifNoneMatch != null && ifNoneMatch.isNotEmpty}',
  );

  final settings = await ref.read(settingsProvider.future);
  final serverUrl = settings.serverUrl;
  final token = settings.token;
  final access = serverAccess(ref);

  final queryParameters = <String, String>{
    'limit': '$limit',
    if (since != null && since.isNotEmpty) 'since': since,
    if (afterCreatedAt != null && afterCreatedAt.isNotEmpty) 'after_created_at': afterCreatedAt,
    if (afterUpdatedAt != null && afterUpdatedAt.isNotEmpty) 'after_updated_at': afterUpdatedAt,
    if (afterId != null && afterId.isNotEmpty) 'after_id': afterId,
    if (fsEtag != null && fsEtag.isNotEmpty) 'fs_etag': fsEtag,
    if (includeDetails) 'include_details': 'true',
  };
  final uri = Uri.parse('$serverUrl/api/recordings/sync').replace(
    queryParameters: queryParameters,
  );
  final headers = <String, String>{
    'Authorization': token,
    if (ifNoneMatch != null && ifNoneMatch.isNotEmpty) 'If-None-Match': ifNoneMatch,
  };

  try {
    final res = await http.get(uri, headers: headers).timeout(requestTimeout);
    access(res.statusCode);

    AppLoggers.api.i('Sync recordings response: statusCode=${res.statusCode}');

    if (res.statusCode == 304) {
      return RecordingsSyncPage.notModified(etag: res.headers['etag']);
    }
    if (res.statusCode == 404) {
      throw SyncEndpointUnsupportedError(url: uri.toString());
    }
    if (res.statusCode >= 400) {
      throw HttpStatusError.by('Unable to sync recordings', res);
    }

    final decoded = jsonDecode(utf8.decode(res.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Sync response must be a JSON object');
    }

    final page = RecordingsSyncPage.fromJson(
      decoded,
      serverUrl: serverUrl,
      etag: res.headers['etag'],
    );
    AppLoggers.api.i(
      'Recordings sync page loaded: count=${page.recordings.length}, '
      'downloads=${page.downloads?.length ?? 0}, '
      'totalCount=${page.totalCount}, hasMore=${page.hasMore}',
    );
    return page;
  } catch (e, st) {
    if (e is SyncEndpointUnsupportedError) {
      AppLoggers.api.i('Sync endpoint returned 404; server does not support /api/recordings/sync');
    } else {
      AppLoggers.api.e('Failed to sync recordings', error: e, stackTrace: st);
    }
    rethrow;
  }
}
