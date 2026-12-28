import 'package:ilovlya/src/model/format.dart';
import 'package:ilovlya/src/model/tag.dart';
import 'package:json_annotation/json_annotation.dart';

part 'recording_info.g.dart';

final zero = DateTime.fromMillisecondsSinceEpoch(0);

const Object _sentinel = Object();

@JsonSerializable(fieldRename: FieldRename.snake, explicitToJson: true)
class RecordingInfo {
  String id;
  DateTime? createdAt;
  DateTime? updatedAt;
  String webpageUrl;
  String title;
  String uploader;
  int position;
  int duration;
  String extractor;
  @JsonKey(defaultValue: '')
  String mediaKind;
  String thumbnailUrl;
  String? thumbnailDataUrl;
  DateTime? seenAt;
  DateTime? hiddenAt;
  List<Format>? formats;
  bool hasFile;
  List<String> files;
  @JsonKey(includeFromJson: false, includeToJson: false)
  bool hasLocalFile;
  List<String> downloads;
  @JsonKey(defaultValue: <TagRef>[])
  List<TagRef> tags;
  @JsonKey(name: 'progress_tag')
  String? progressTag;

  RecordingInfo({
    this.id = "",
    this.createdAt,
    this.updatedAt,
    this.webpageUrl = "",
    this.title = "",
    this.uploader = "",
    this.position = 0,
    this.duration = 0,
    this.extractor = "",
    this.mediaKind = "",
    this.thumbnailUrl = "",
    this.thumbnailDataUrl,
    this.seenAt,
    this.hiddenAt,
    this.formats,
    this.hasFile = false,
    this.files = const [],
    this.hasLocalFile = false,
    this.downloads = const [],
    this.tags = const [],
    this.progressTag,
  });

  RecordingInfo copyWith({
    String? id,
    Object? createdAt = _sentinel,
    Object? updatedAt = _sentinel,
    String? webpageUrl,
    String? title,
    String? uploader,
    int? position,
    int? duration,
    String? extractor,
    String? mediaKind,
    String? thumbnailUrl,
    Object? thumbnailDataUrl = _sentinel,
    Object? seenAt = _sentinel,
    Object? hiddenAt = _sentinel,
    Object? formats = _sentinel,
    bool? hasFile,
    List<String>? files,
    bool? hasLocalFile,
    List<String>? downloads,
    List<TagRef>? tags,
    Object? progressTag = _sentinel,
  }) =>
      RecordingInfo(
        id: id ?? this.id,
        createdAt: identical(createdAt, _sentinel) ? this.createdAt : createdAt as DateTime?,
        updatedAt: identical(updatedAt, _sentinel) ? this.updatedAt : updatedAt as DateTime?,
        webpageUrl: webpageUrl ?? this.webpageUrl,
        title: title ?? this.title,
        uploader: uploader ?? this.uploader,
        position: position ?? this.position,
        duration: duration ?? this.duration,
        extractor: extractor ?? this.extractor,
        mediaKind: mediaKind ?? this.mediaKind,
        thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
        thumbnailDataUrl: identical(thumbnailDataUrl, _sentinel) ? this.thumbnailDataUrl : thumbnailDataUrl as String?,
        seenAt: identical(seenAt, _sentinel) ? this.seenAt : seenAt as DateTime?,
        hiddenAt: identical(hiddenAt, _sentinel) ? this.hiddenAt : hiddenAt as DateTime?,
        formats: identical(formats, _sentinel) ? this.formats : formats as List<Format>?,
        hasFile: hasFile ?? this.hasFile,
        files: files ?? this.files,
        hasLocalFile: hasLocalFile ?? this.hasLocalFile,
        downloads: downloads ?? this.downloads,
        tags: tags ?? this.tags,
        progressTag: identical(progressTag, _sentinel) ? this.progressTag : progressTag as String?,
      );

  factory RecordingInfo.fromJson(Map<String, dynamic> json) => _$RecordingInfoFromJson(json);
  Map<String, dynamic> toJson() => _$RecordingInfoToJson(this);

  static List<RecordingInfo> fromJsonList(List<dynamic> json) {
    var infos = <RecordingInfo>[];
    for (var v in json) {
      infos.add(RecordingInfo.fromJson(v));
    }
    return infos;
  }
}
