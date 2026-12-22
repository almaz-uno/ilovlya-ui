import 'dart:convert';

import 'package:http/http.dart' as http;

import '../model/tag.dart';
import '../utils/logger_provider.dart';
import 'api.dart';
import 'exceptions.dart';

/// HTTP client covering all 9 authenticated `/api/tags*` and
/// `/api/recordings/{id}/tags*` endpoints.
class TagsApiClient {
  final String serverUrl;
  final String token;

  const TagsApiClient({
    required this.serverUrl,
    required this.token,
  });

  Map<String, String> get _authHeaders => <String, String>{
        'Authorization': token,
      };

  Map<String, String> get _jsonHeaders => <String, String>{
        'Authorization': token,
        'Content-Type': 'application/json; charset=UTF-8',
      };

  Future<List<Tag>> listTags() async {
    final res = await http
        .get(Uri.parse('$serverUrl/api/tags'), headers: _authHeaders)
        .timeout(requestTimeout);
    if (res.statusCode >= 400) {
      throw HttpStatusError.by('Unable to list tags', res);
    }
    final decoded = jsonDecode(utf8.decode(res.bodyBytes)) as List<dynamic>;
    return Tag.fromJsonList(decoded);
  }

  Future<Tag> createTag(String name) async {
    AppLoggers.api.d('Creating tag: $name');
    final res = await http
        .post(
          Uri.parse('$serverUrl/api/tags'),
          headers: _jsonHeaders,
          body: jsonEncode(<String, String>{'name': name}),
        )
        .timeout(requestTimeout);
    if (res.statusCode >= 400) {
      throw HttpStatusError.by('Unable to create tag "$name"', res);
    }
    return Tag.fromJson(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
    );
  }

  Future<List<Tag>> createTagsBatch(List<String> names) async {
    AppLoggers.api.d('Creating tags batch: count=${names.length}');
    final res = await http
        .post(
          Uri.parse('$serverUrl/api/tags/batch'),
          headers: _jsonHeaders,
          body: jsonEncode(<String, dynamic>{'names': names}),
        )
        .timeout(requestTimeout);
    if (res.statusCode >= 400) {
      throw HttpStatusError.by('Unable to create tags batch', res);
    }
    final decoded = jsonDecode(utf8.decode(res.bodyBytes)) as List<dynamic>;
    return Tag.fromJsonList(decoded);
  }

  Future<Tag> renameTag(String id, String name) async {
    AppLoggers.api.d('Renaming tag $id to "$name"');
    final encodedId = Uri.encodeComponent(id);
    final res = await http
        .put(
          Uri.parse('$serverUrl/api/tags/$encodedId'),
          headers: _jsonHeaders,
          body: jsonEncode(<String, String>{'name': name}),
        )
        .timeout(requestTimeout);
    if (res.statusCode >= 400) {
      throw HttpStatusError.by('Unable to rename tag $id', res);
    }
    return Tag.fromJson(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
    );
  }

  Future<void> deleteTag(String id) async {
    AppLoggers.api.d('Deleting tag $id');
    final encodedId = Uri.encodeComponent(id);
    final res = await http
        .delete(
          Uri.parse('$serverUrl/api/tags/$encodedId'),
          headers: _authHeaders,
        )
        .timeout(requestTimeout);
    if (res.statusCode >= 400) {
      throw HttpStatusError.by('Unable to delete tag $id', res);
    }
  }

  Future<List<String>> deleteTagsBatch(List<String> ids) async {
    AppLoggers.api.d('Deleting tags batch: count=${ids.length}');
    final res = await http
        .post(
          Uri.parse('$serverUrl/api/tags/batch-delete'),
          headers: _jsonHeaders,
          body: jsonEncode(<String, dynamic>{'ids': ids}),
        )
        .timeout(requestTimeout);
    if (res.statusCode >= 400) {
      throw HttpStatusError.by('Unable to delete tags batch', res);
    }
    final decoded =
        jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final deleted = decoded['deleted_ids'] as List<dynamic>? ?? const [];
    return deleted.map((e) => e as String).toList();
  }

  Future<void> attachTag(String recordingId, String tagId) async {
    AppLoggers.api.d('Attaching tag $tagId to recording $recordingId');
    final encodedRec = Uri.encodeComponent(recordingId);
    final encodedTag = Uri.encodeComponent(tagId);
    final res = await http
        .put(
          Uri.parse('$serverUrl/api/recordings/$encodedRec/tags/$encodedTag'),
          headers: _authHeaders,
        )
        .timeout(requestTimeout);
    if (res.statusCode >= 400) {
      throw HttpStatusError.by(
        'Unable to attach tag $tagId to recording $recordingId',
        res,
      );
    }
  }

  Future<Tag> attachTagByName(String recordingId, String name) async {
    AppLoggers.api.d('Attaching tag "$name" to recording $recordingId');
    final encodedRec = Uri.encodeComponent(recordingId);
    final res = await http
        .post(
          Uri.parse('$serverUrl/api/recordings/$encodedRec/tags'),
          headers: _jsonHeaders,
          body: jsonEncode(<String, String>{'name': name}),
        )
        .timeout(requestTimeout);
    if (res.statusCode >= 400) {
      throw HttpStatusError.by(
        'Unable to attach tag "$name" to recording $recordingId',
        res,
      );
    }
    return Tag.fromJson(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
    );
  }

  Future<void> detachTag(String recordingId, String tagId) async {
    AppLoggers.api.d('Detaching tag $tagId from recording $recordingId');
    final encodedRec = Uri.encodeComponent(recordingId);
    final encodedTag = Uri.encodeComponent(tagId);
    final res = await http
        .delete(
          Uri.parse('$serverUrl/api/recordings/$encodedRec/tags/$encodedTag'),
          headers: _authHeaders,
        )
        .timeout(requestTimeout);
    if (res.statusCode >= 400) {
      throw HttpStatusError.by(
        'Unable to detach tag $tagId from recording $recordingId',
        res,
      );
    }
  }
}
