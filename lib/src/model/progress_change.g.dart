// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'progress_change.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ProgressJournalEntry _$ProgressJournalEntryFromJson(
  Map<String, dynamic> json,
) => ProgressJournalEntry(
  position: (json['position'] as num?)?.toInt(),
  seen: json['seen'] as bool?,
  hidden: json['hidden'] as bool?,
  baseTag: json['base_tag'] as String?,
  wallAt: json['wall_at'] == null
      ? null
      : DateTime.parse(json['wall_at'] as String),
  monoMs: (json['mono_ms'] as num?)?.toInt(),
  sessionId: json['session_id'] as String?,
  tagAddIds:
      (json['tag_add_ids'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      [],
  tagAddNames:
      (json['tag_add_names'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      [],
  tagRemoveIds:
      (json['tag_remove_ids'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      [],
);

Map<String, dynamic> _$ProgressJournalEntryToJson(
  ProgressJournalEntry instance,
) => <String, dynamic>{
  'position': ?instance.position,
  'seen': ?instance.seen,
  'hidden': ?instance.hidden,
  'base_tag': ?instance.baseTag,
  'wall_at': ?instance.wallAt?.toIso8601String(),
  'mono_ms': ?instance.monoMs,
  'session_id': ?instance.sessionId,
  'tag_add_ids': instance.tagAddIds,
  'tag_add_names': instance.tagAddNames,
  'tag_remove_ids': instance.tagRemoveIds,
};

ProgressBatchItemResult _$ProgressBatchItemResultFromJson(
  Map<String, dynamic> json,
) => ProgressBatchItemResult(
  id: json['id'] as String? ?? '',
  found: json['found'] as bool? ?? false,
  applied: json['applied'] as bool? ?? false,
  tagsApplied: json['tags_applied'] as bool? ?? false,
  progressTag: json['progress_tag'] as String?,
  position: (json['position'] as num?)?.toInt(),
  seenAt: json['seen_at'] == null
      ? null
      : DateTime.parse(json['seen_at'] as String),
  hiddenAt: json['hidden_at'] == null
      ? null
      : DateTime.parse(json['hidden_at'] as String),
  tags: (json['tags'] as List<dynamic>?)
      ?.map((e) => TagRef.fromJson(e as Map<String, dynamic>))
      .toList(),
);

Map<String, dynamic> _$ProgressBatchItemResultToJson(
  ProgressBatchItemResult instance,
) => <String, dynamic>{
  'id': instance.id,
  'found': instance.found,
  'applied': instance.applied,
  'tags_applied': instance.tagsApplied,
  'progress_tag': instance.progressTag,
  'position': instance.position,
  'seen_at': instance.seenAt?.toIso8601String(),
  'hidden_at': instance.hiddenAt?.toIso8601String(),
  'tags': instance.tags?.map((e) => e.toJson()).toList(),
};

ProgressBatchResponse _$ProgressBatchResponseFromJson(
  Map<String, dynamic> json,
) => ProgressBatchResponse(
  results:
      (json['results'] as List<dynamic>?)
          ?.map(
            (e) => ProgressBatchItemResult.fromJson(e as Map<String, dynamic>),
          )
          .toList() ??
      [],
  tags:
      (json['tags'] as List<dynamic>?)
          ?.map((e) => Tag.fromJson(e as Map<String, dynamic>))
          .toList() ??
      [],
);

Map<String, dynamic> _$ProgressBatchResponseToJson(
  ProgressBatchResponse instance,
) => <String, dynamic>{
  'results': instance.results.map((e) => e.toJson()).toList(),
  'tags': instance.tags.map((e) => e.toJson()).toList(),
};
