import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/logger_provider.dart';

part 'media_sync_store.g.dart';

/// `SharedPreferences` key storing incremental media sync metadata.
///
/// Bumped to `v2` so clients upgrading from pre-details sync run one clean
/// progressive chunked `include_details=true` backfill to populate `formats`
/// and `downloads/` on disk.
const String mediaSyncStatePrefsKey = 'media_sync_state_v2';

const Object _syncStateSentinel = Object();

/// Computes a deterministic SHA-256 scope fingerprint for `(serverUrl, token)`
/// so raw access tokens are never persisted in `SharedPreferences`.
String computeMediaSyncScopeKey(String serverUrl, String token) {
  return sha256.convert(utf8.encode('$serverUrl|$token')).toString();
}

/// Immutable per-tenant incremental media sync checkpoint.
class MediaSyncState {
  final String scopeKey;
  final String? cursor;
  final String? etag;
  final String? fsEtag;
  final bool initialSyncComplete;

  const MediaSyncState({
    required this.scopeKey,
    this.cursor,
    this.etag,
    this.fsEtag,
    this.initialSyncComplete = false,
  });

  const MediaSyncState.empty(this.scopeKey)
      : cursor = null,
        etag = null,
        fsEtag = null,
        initialSyncComplete = false;

  MediaSyncState copyWith({
    String? scopeKey,
    Object? cursor = _syncStateSentinel,
    Object? etag = _syncStateSentinel,
    Object? fsEtag = _syncStateSentinel,
    bool? initialSyncComplete,
  }) =>
      MediaSyncState(
        scopeKey: scopeKey ?? this.scopeKey,
        cursor: identical(cursor, _syncStateSentinel) ? this.cursor : cursor as String?,
        etag: identical(etag, _syncStateSentinel) ? this.etag : etag as String?,
        fsEtag: identical(fsEtag, _syncStateSentinel) ? this.fsEtag : fsEtag as String?,
        initialSyncComplete: initialSyncComplete ?? this.initialSyncComplete,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'scope_key': scopeKey,
        if (cursor != null) 'cursor': cursor,
        if (etag != null) 'etag': etag,
        if (fsEtag != null) 'fs_etag': fsEtag,
        'initial_sync_complete': initialSyncComplete,
      };

  static MediaSyncState? tryFromJson(Map<String, dynamic> json) {
    final scopeKey = json['scope_key'];
    if (scopeKey is! String || scopeKey.isEmpty) {
      return null;
    }
    final cursor = json['cursor'];
    final etag = json['etag'];
    final fsEtag = json['fs_etag'];
    final initialSyncComplete = json['initial_sync_complete'];
    return MediaSyncState(
      scopeKey: scopeKey,
      cursor: cursor is String && cursor.isNotEmpty ? cursor : null,
      etag: etag is String && etag.isNotEmpty ? etag : null,
      fsEtag: fsEtag is String && fsEtag.isNotEmpty ? fsEtag : null,
      initialSyncComplete: initialSyncComplete is bool ? initialSyncComplete : false,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MediaSyncState &&
          other.scopeKey == scopeKey &&
          other.cursor == cursor &&
          other.etag == etag &&
          other.fsEtag == fsEtag &&
          other.initialSyncComplete == initialSyncComplete);

  @override
  int get hashCode => Object.hash(scopeKey, cursor, etag, fsEtag, initialSyncComplete);

  @override
  String toString() =>
      'MediaSyncState(scopeKey: $scopeKey, cursor: $cursor, etag: $etag, fsEtag: $fsEtag, initialSyncComplete: $initialSyncComplete)';
}

/// Persists [MediaSyncState] in `SharedPreferences` under [mediaSyncStatePrefsKey].
///
/// Falls back to an instance-local in-memory buffer only when `SharedPreferences`
/// is unavailable (for example in headless VM unit tests that do not initialize
/// the Flutter binding).
class MediaSyncStore {
  String? _memoryFallback;

  MediaSyncStore();

  Future<SharedPreferences?> _prefsOrNull() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (e) {
      AppLoggers.media.d('SharedPreferences unavailable for MediaSyncStore; using in-memory fallback: $e');
      return null;
    }
  }

  /// Reads the stored [MediaSyncState] regardless of `scopeKey`, or `null` if
  /// absent or malformed.
  Future<MediaSyncState?> loadAny() async {
    final prefs = await _prefsOrNull();
    final raw = prefs != null ? prefs.getString(mediaSyncStatePrefsKey) : _memoryFallback;
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      return MediaSyncState.tryFromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// Loads the stored [MediaSyncState] for [scopeKey].
  ///
  /// When no state is stored or the stored `scopeKey` differs from [scopeKey],
  /// clears the mismatched entry and returns [MediaSyncState.empty].
  Future<MediaSyncState> load(String scopeKey) async {
    final stored = await loadAny();
    if (stored == null) {
      return MediaSyncState.empty(scopeKey);
    }
    if (stored.scopeKey != scopeKey) {
      await clear();
      return MediaSyncState.empty(scopeKey);
    }
    return stored;
  }

  Future<void> save(MediaSyncState state) async {
    final encoded = jsonEncode(state.toJson());
    final prefs = await _prefsOrNull();
    if (prefs != null) {
      await prefs.setString(mediaSyncStatePrefsKey, encoded);
    } else {
      _memoryFallback = encoded;
    }
  }

  Future<void> clear() async {
    final prefs = await _prefsOrNull();
    if (prefs != null) {
      await prefs.remove(mediaSyncStatePrefsKey);
    }
    _memoryFallback = null;
  }
}

@Riverpod(keepAlive: true)
MediaSyncStore mediaSyncStore(Ref ref) => MediaSyncStore();
