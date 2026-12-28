import 'package:flutter/foundation.dart';
import 'package:json_annotation/json_annotation.dart';

import 'tag.dart';

part 'progress_change.g.dart';

/// Prefix for synthetic tag IDs created locally while offline before server reconciliation.
const String localTagIdPrefix = 'local:';

/// Returns `true` if [id] is a synthetic offline tag ID (`local:<lower_name>`).
bool isLocalTagId(String id) => id.startsWith(localTagIdPrefix);

/// Builds the deterministic synthetic tag ID for a normalized offline tag name.
String localTagIdForName(String normalizedName) => '$localTagIdPrefix${normalizedName.toLowerCase()}';

/// Extracts the lowercase name key from a synthetic `local:<lower_name>` tag ID.
String localTagNameKey(String localTagId) =>
    localTagId.startsWith(localTagIdPrefix) ? localTagId.substring(localTagIdPrefix.length) : localTagId.toLowerCase();

const Object _entrySentinel = Object();

/// Unconfirmed local progress and tag delta state for a single recording within one tenant.
@JsonSerializable(fieldRename: FieldRename.snake, explicitToJson: true, includeIfNull: false)
class ProgressJournalEntry {
  int? position;
  bool? seen;
  bool? hidden;
  String? baseTag;
  DateTime? wallAt;
  int? monoMs;
  String? sessionId;

  @JsonKey(defaultValue: <String>[])
  List<String> tagAddIds;

  @JsonKey(defaultValue: <String>[])
  List<String> tagAddNames;

  @JsonKey(defaultValue: <String>[])
  List<String> tagRemoveIds;

  @JsonKey(includeFromJson: false, includeToJson: false)
  int progressRev;

  @JsonKey(includeFromJson: false, includeToJson: false)
  int tagsRev;

  /// Lowercase names of offline-created tags detached while a flush carrying them
  /// in `tag_add_names` is already in flight. Once the flush resolves a server ID,
  /// each matching name is converted into a `tag_remove_ids` entry and re-flushed.
  @JsonKey(includeFromJson: false, includeToJson: false)
  Set<String> pendingDetachNames;

  ProgressJournalEntry({
    this.position,
    this.seen,
    this.hidden,
    this.baseTag,
    this.wallAt,
    this.monoMs,
    this.sessionId,
    List<String>? tagAddIds,
    List<String>? tagAddNames,
    List<String>? tagRemoveIds,
    this.progressRev = 0,
    this.tagsRev = 0,
    Set<String>? pendingDetachNames,
  })  : tagAddIds = List<String>.from(tagAddIds ?? const <String>[]),
        tagAddNames = List<String>.from(tagAddNames ?? const <String>[]),
        tagRemoveIds = List<String>.from(tagRemoveIds ?? const <String>[]),
        pendingDetachNames = Set<String>.from(pendingDetachNames ?? const <String>{});

  bool get hasScalarChanges => position != null || seen != null || hidden != null;

  bool get hasTagChanges => tagAddIds.isNotEmpty || tagAddNames.isNotEmpty || tagRemoveIds.isNotEmpty;

  bool get hasWireChanges => hasScalarChanges || hasTagChanges;

  bool get isEmpty => !hasScalarChanges && !hasTagChanges && pendingDetachNames.isEmpty;

  ProgressJournalEntry copyWith({
    Object? position = _entrySentinel,
    Object? seen = _entrySentinel,
    Object? hidden = _entrySentinel,
    Object? baseTag = _entrySentinel,
    Object? wallAt = _entrySentinel,
    Object? monoMs = _entrySentinel,
    Object? sessionId = _entrySentinel,
    List<String>? tagAddIds,
    List<String>? tagAddNames,
    List<String>? tagRemoveIds,
    int? progressRev,
    int? tagsRev,
    Set<String>? pendingDetachNames,
  }) =>
      ProgressJournalEntry(
        position: identical(position, _entrySentinel) ? this.position : position as int?,
        seen: identical(seen, _entrySentinel) ? this.seen : seen as bool?,
        hidden: identical(hidden, _entrySentinel) ? this.hidden : hidden as bool?,
        baseTag: identical(baseTag, _entrySentinel) ? this.baseTag : baseTag as String?,
        wallAt: identical(wallAt, _entrySentinel) ? this.wallAt : wallAt as DateTime?,
        monoMs: identical(monoMs, _entrySentinel) ? this.monoMs : monoMs as int?,
        sessionId: identical(sessionId, _entrySentinel) ? this.sessionId : sessionId as String?,
        tagAddIds: tagAddIds ?? this.tagAddIds,
        tagAddNames: tagAddNames ?? this.tagAddNames,
        tagRemoveIds: tagRemoveIds ?? this.tagRemoveIds,
        progressRev: progressRev ?? this.progressRev,
        tagsRev: tagsRev ?? this.tagsRev,
        pendingDetachNames: pendingDetachNames ?? this.pendingDetachNames,
      );

  /// Serializes this entry into the wire format expected by `PUT /api/recordings/progress`.
  Map<String, dynamic> toWireJson({
    required String id,
    required int ageSeconds,
  }) =>
      <String, dynamic>{
        'id': id,
        if (position != null) 'position': position,
        if (seen != null) 'seen': seen,
        if (hidden != null) 'hidden': hidden,
        if (hasScalarChanges && baseTag != null && baseTag!.isNotEmpty) 'base_tag': baseTag,
        if (hasScalarChanges) 'age_seconds': ageSeconds,
        if (tagAddIds.isNotEmpty) 'tag_add_ids': List<String>.from(tagAddIds),
        if (tagAddNames.isNotEmpty) 'tag_add_names': List<String>.from(tagAddNames),
        if (tagRemoveIds.isNotEmpty) 'tag_remove_ids': List<String>.from(tagRemoveIds),
      };

  factory ProgressJournalEntry.fromJson(Map<String, dynamic> json) => _$ProgressJournalEntryFromJson(json);

  Map<String, dynamic> toJson() {
    final map = _$ProgressJournalEntryToJson(this);
    if (tagAddIds.isEmpty) map.remove('tag_add_ids');
    if (tagAddNames.isEmpty) map.remove('tag_add_names');
    if (tagRemoveIds.isEmpty) map.remove('tag_remove_ids');
    return map;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ProgressJournalEntry &&
          other.position == position &&
          other.seen == seen &&
          other.hidden == hidden &&
          other.baseTag == baseTag &&
          other.wallAt == wallAt &&
          other.monoMs == monoMs &&
          other.sessionId == sessionId &&
          listEquals(other.tagAddIds, tagAddIds) &&
          listEquals(other.tagAddNames, tagAddNames) &&
          listEquals(other.tagRemoveIds, tagRemoveIds));

  @override
  int get hashCode => Object.hash(
        position,
        seen,
        hidden,
        baseTag,
        wallAt,
        monoMs,
        sessionId,
        Object.hashAll(tagAddIds),
        Object.hashAll(tagAddNames),
        Object.hashAll(tagRemoveIds),
      );
}

/// Per-recording confirmation item returned in `PUT /api/recordings/progress`.
@JsonSerializable(fieldRename: FieldRename.snake, explicitToJson: true)
class ProgressBatchItemResult {
  final String id;

  @JsonKey(defaultValue: false)
  final bool found;

  @JsonKey(defaultValue: false)
  final bool applied;

  @JsonKey(defaultValue: false)
  final bool tagsApplied;

  final String? progressTag;
  final int? position;
  final DateTime? seenAt;
  final DateTime? hiddenAt;
  final List<TagRef>? tags;

  const ProgressBatchItemResult({
    this.id = '',
    this.found = false,
    this.applied = false,
    this.tagsApplied = false,
    this.progressTag,
    this.position,
    this.seenAt,
    this.hiddenAt,
    this.tags,
  });

  factory ProgressBatchItemResult.fromJson(Map<String, dynamic> json) => _$ProgressBatchItemResultFromJson(json);

  Map<String, dynamic> toJson() => _$ProgressBatchItemResultToJson(this);
}

/// Top-level response body of `PUT /api/recordings/progress`.
@JsonSerializable(fieldRename: FieldRename.snake, explicitToJson: true)
class ProgressBatchResponse {
  @JsonKey(defaultValue: <ProgressBatchItemResult>[])
  final List<ProgressBatchItemResult> results;

  @JsonKey(defaultValue: <Tag>[])
  final List<Tag> tags;

  const ProgressBatchResponse({
    this.results = const <ProgressBatchItemResult>[],
    this.tags = const <Tag>[],
  });

  factory ProgressBatchResponse.fromJson(Map<String, dynamic> json) => _$ProgressBatchResponseFromJson(json);

  Map<String, dynamic> toJson() => _$ProgressBatchResponseToJson(this);
}

/// Emitted when a flush receives `applied: false` with a different server position
/// so the player can offer a non-blocking "Re-read position" affordance (`ilovlya-ui#41`).
class RefusedPositionNotice {
  final String recordingId;
  final Duration serverPosition;
  final DateTime noticedAt;
  final int seq;

  const RefusedPositionNotice({
    required this.recordingId,
    required this.serverPosition,
    required this.noticedAt,
    this.seq = 0,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RefusedPositionNotice &&
          other.recordingId == recordingId &&
          other.serverPosition == serverPosition &&
          other.noticedAt == noticedAt &&
          other.seq == seq);

  @override
  int get hashCode => Object.hash(recordingId, serverPosition, noticedAt, seq);
}
