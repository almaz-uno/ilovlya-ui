// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'tag.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

TagRef _$TagRefFromJson(Map<String, dynamic> json) => TagRef(
  id: json['id'] as String? ?? '',
  name: json['name'] as String? ?? '',
);

Map<String, dynamic> _$TagRefToJson(TagRef instance) => <String, dynamic>{
  'id': instance.id,
  'name': instance.name,
};

Tag _$TagFromJson(Map<String, dynamic> json) => Tag(
  id: json['id'] as String? ?? '',
  name: json['name'] as String? ?? '',
  recordingCount: (json['recording_count'] as num?)?.toInt() ?? 0,
  createdAt: json['created_at'] == null
      ? null
      : DateTime.parse(json['created_at'] as String),
  updatedAt: json['updated_at'] == null
      ? null
      : DateTime.parse(json['updated_at'] as String),
);

Map<String, dynamic> _$TagToJson(Tag instance) => <String, dynamic>{
  'id': instance.id,
  'name': instance.name,
  'recording_count': instance.recordingCount,
  'created_at': instance.createdAt?.toIso8601String(),
  'updated_at': instance.updatedAt?.toIso8601String(),
};
