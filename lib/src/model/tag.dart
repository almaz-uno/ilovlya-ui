import 'package:json_annotation/json_annotation.dart';

part 'tag.g.dart';

/// Lightweight tag reference embedded inside [RecordingInfo.tags].
@JsonSerializable(fieldRename: FieldRename.snake)
class TagRef {
  final String id;
  final String name;

  const TagRef({
    this.id = '',
    this.name = '',
  });

  factory TagRef.fromJson(Map<String, dynamic> json) => _$TagRefFromJson(json);

  Map<String, dynamic> toJson() => _$TagRefToJson(this);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TagRef && other.id == id && other.name == name);

  @override
  int get hashCode => Object.hash(id, name);

  @override
  String toString() => 'TagRef(id: $id, name: $name)';
}

/// Tenant-owned media tag returned by `/api/tags*` endpoints.
@JsonSerializable(fieldRename: FieldRename.snake)
class Tag {
  final String id;
  final String name;
  @JsonKey(defaultValue: 0)
  final int recordingCount;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const Tag({
    this.id = '',
    this.name = '',
    this.recordingCount = 0,
    this.createdAt,
    this.updatedAt,
  });

  factory Tag.fromJson(Map<String, dynamic> json) => _$TagFromJson(json);

  Map<String, dynamic> toJson() => _$TagToJson(this);

  TagRef toRef() => TagRef(id: id, name: name);

  Tag copyWith({
    String? id,
    String? name,
    int? recordingCount,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) =>
      Tag(
        id: id ?? this.id,
        name: name ?? this.name,
        recordingCount: recordingCount ?? this.recordingCount,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  static List<Tag> fromJsonList(List<dynamic> json) => [
        for (final v in json) Tag.fromJson(v as Map<String, dynamic>),
      ];

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Tag &&
          other.id == id &&
          other.name == name &&
          other.recordingCount == recordingCount &&
          other.createdAt == createdAt &&
          other.updatedAt == updatedAt);

  @override
  int get hashCode =>
      Object.hash(id, name, recordingCount, createdAt, updatedAt);

  @override
  String toString() =>
      'Tag(id: $id, name: $name, recordingCount: $recordingCount)';
}

enum TagNameValidationError {
  empty,
  tooLong,
  invalidCharacters,
}

/// Client-side tag name normalization and validation mirroring the server rules:
/// trim Unicode whitespace, collapse internal whitespace runs to a single ASCII
/// space, require 1..50 Unicode runes composed of `\p{L}`, `\p{N}`, `' '`, `'-'`,
/// or `'_'` (rejecting standalone combining marks `\p{M}`, emoji, and punctuation).
abstract final class TagNameValidator {
  static const int maxRunes = 50;

  static final RegExp _whitespaceRun = RegExp(
    r'[\s\u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]+',
    unicode: true,
  );

  static final RegExp _allowedChars = RegExp(
    r'^[\p{L}\p{N} _-]+$',
    unicode: true,
  );

  static String normalize(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.replaceAll(_whitespaceRun, ' ');
  }

  static TagNameValidationError? validate(String raw) {
    final normalized = normalize(raw);
    if (normalized.isEmpty) return TagNameValidationError.empty;
    if (normalized.runes.length > maxRunes) {
      return TagNameValidationError.tooLong;
    }
    if (!_allowedChars.hasMatch(normalized)) {
      return TagNameValidationError.invalidCharacters;
    }
    return null;
  }

  static bool isValid(String raw) => validate(raw) == null;

  static int compareNames(String a, String b) =>
      a.toLowerCase().compareTo(b.toLowerCase());
}
