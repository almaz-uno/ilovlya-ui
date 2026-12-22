import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ilovlya/src/api/exceptions.dart';
import 'package:ilovlya/src/api/tags_api.dart';
import 'package:ilovlya/src/model/recording_info.dart';
import 'package:ilovlya/src/model/tag.dart';

void main() {
  group('Tag and TagRef JSON serialization', () {
    test('round-trips Tag including zero recording_count and timestamps', () {
      final createdAt = DateTime.utc(2026, 12, 18, 12, 0, 0);
      final updatedAt = DateTime.utc(2026, 12, 18, 13, 30, 0);
      final json = <String, dynamic>{
        'id': 'tag-1',
        'name': 'News',
        'recording_count': 0,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };

      final tag = Tag.fromJson(json);
      expect(tag.id, 'tag-1');
      expect(tag.name, 'News');
      expect(tag.recordingCount, 0);
      expect(tag.createdAt, createdAt);
      expect(tag.updatedAt, updatedAt);
      expect(tag.toRef(), const TagRef(id: 'tag-1', name: 'News'));

      final encoded = tag.toJson();
      expect(encoded['recording_count'], 0);
      expect(Tag.fromJson(encoded), tag);
    });

    test('Tag.fromJson defaults missing recording_count to 0', () {
      final tag = Tag.fromJson(const {'id': 'tag-2', 'name': 'Кино'});
      expect(tag.recordingCount, 0);
      expect(tag.name, 'Кино');
    });

    test('RecordingInfo parses tags and media_kind and stays backward compatible when absent', () {
      final legacy = RecordingInfo.fromJson(const {
        'id': 'r-legacy',
        'title': 'Legacy recording',
      });
      expect(legacy.tags, isEmpty);
      expect(legacy.mediaKind, '');

      final modern = RecordingInfo.fromJson(const {
        'id': 'r-modern',
        'title': 'Modern recording',
        'media_kind': 'video',
        'tags': [
          {'id': 't1', 'name': 'News'},
          {'id': 't2', 'name': 'Кино'},
        ],
      });
      expect(modern.mediaKind, 'video');
      expect(modern.tags, const [
        TagRef(id: 't1', name: 'News'),
        TagRef(id: 't2', name: 'Кино'),
      ]);

      // Direct toJson() -> fromJson() round-trip requires explicitToJson: true.
      final roundTripped = RecordingInfo.fromJson(modern.toJson());
      expect(roundTripped.mediaKind, 'video');
      expect(roundTripped.tags, modern.tags);

      final copied = modern.copyWith(tags: const [TagRef(id: 't1', name: 'Updated')]);
      expect(copied.tags, const [TagRef(id: 't1', name: 'Updated')]);
      expect(modern.tags.first.name, 'News');
    });
  });

  group('TagNameValidator', () {
    test('normalizes leading/trailing and internal Unicode whitespace', () {
      expect(TagNameValidator.normalize('  Кино   и\u00A0\tТВ  '), 'Кино и ТВ');
      expect(TagNameValidator.normalize('   '), '');
    });

    test('accepts 1-rune and 50-rune Latin and Cyrillic names with spaces, hyphens, underscores', () {
      expect(TagNameValidator.validate('a'), isNull);
      expect(TagNameValidator.validate('Я'), isNull);
      expect(TagNameValidator.validate('sci-fi_2026'), isNull);
      expect(TagNameValidator.validate('Кино и ТВ'), isNull);
      expect(TagNameValidator.validate('а' * 50), isNull);
      expect(TagNameValidator.validate('a' * 50), isNull);
    });

    test('rejects empty, >50 runes, and disallowed characters including combining marks', () {
      expect(TagNameValidator.validate(''), TagNameValidationError.empty);
      expect(TagNameValidator.validate('   \t\n '), TagNameValidationError.empty);
      expect(TagNameValidator.validate('а' * 51), TagNameValidationError.tooLong);
      expect(TagNameValidator.validate('a' * 51), TagNameValidationError.tooLong);
      expect(TagNameValidator.validate('#news'), TagNameValidationError.invalidCharacters);
      expect(TagNameValidator.validate('a/b'), TagNameValidationError.invalidCharacters);
      expect(TagNameValidator.validate('news!'), TagNameValidationError.invalidCharacters);
      expect(TagNameValidator.validate('music 🎵'), TagNameValidationError.invalidCharacters);
      // NFD decomposed Cyrillic 'й' (U+0438 + U+0306 combining breve) must be rejected.
      expect(TagNameValidator.validate('\u0438\u0306'), TagNameValidationError.invalidCharacters);
    });
  });

  group('TagsApiClient HTTP contract', () {
    test('calls all 9 authenticated endpoints with expected methods, paths, headers, and payloads', () async {
      final calls = <(String, String, String?, String?)>[];
      final client = MockClient((req) async {
        calls.add((req.method, req.url.path, req.headers['Authorization'], req.body.isEmpty ? null : req.body));
        return switch ((req.method, req.url.path)) {
          ('GET', '/api/tags') => http.Response(
              jsonEncode([
                {'id': 't1', 'name': 'News', 'recording_count': 2},
              ]),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ('POST', '/api/tags') => http.Response(
              jsonEncode({'id': 't2', 'name': 'Кино', 'recording_count': 0}),
              201,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ('POST', '/api/tags/batch') => http.Response(
              jsonEncode([
                {'id': 't1', 'name': 'News', 'recording_count': 2},
                {'id': 't3', 'name': 'Music', 'recording_count': 0},
              ]),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ('PUT', '/api/tags/t1') => http.Response(
              jsonEncode({'id': 't1', 'name': 'Breaking', 'recording_count': 2}),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ('DELETE', '/api/tags/t2') => http.Response('', 200),
          ('POST', '/api/tags/batch-delete') => http.Response(
              jsonEncode({'deleted_ids': ['t1', 't3']}),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ('PUT', '/api/recordings/r1/tags/t1') => http.Response('', 200),
          ('POST', '/api/recordings/r1/tags') => http.Response(
              jsonEncode({'id': 't4', 'name': 'Podcast', 'recording_count': 1}),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ('DELETE', '/api/recordings/r1/tags/t1') => http.Response('', 200),
          _ => http.Response('{"message":"not found"}', 404),
        };
      });

      const api = TagsApiClient(serverUrl: 'https://example.test', token: 'secret-token');
      await http.runWithClient(() async {
        final list = await api.listTags();
        expect(list.single.name, 'News');

        final created = await api.createTag('Кино');
        expect(created.id, 't2');
        expect(created.name, 'Кино');

        final batch = await api.createTagsBatch(['News', 'Music']);
        expect(batch.map((t) => t.name), ['News', 'Music']);

        final renamed = await api.renameTag('t1', 'Breaking');
        expect(renamed.name, 'Breaking');

        await api.deleteTag('t2');

        final deleted = await api.deleteTagsBatch(['t1', 't3']);
        expect(deleted, ['t1', 't3']);

        await api.attachTag('r1', 't1');

        final attached = await api.attachTagByName('r1', 'Podcast');
        expect(attached.id, 't4');

        await api.detachTag('r1', 't1');
      }, () => client);

      expect(calls, hasLength(9));
      for (final call in calls) {
        expect(call.$3, 'secret-token');
      }
      expect(jsonDecode(calls[1].$4!), {'name': 'Кино'});
      expect(jsonDecode(calls[2].$4!), {'names': ['News', 'Music']});
      expect(jsonDecode(calls[3].$4!), {'name': 'Breaking'});
      expect(jsonDecode(calls[5].$4!), {'ids': ['t1', 't3']});
      expect(jsonDecode(calls[7].$4!), {'name': 'Podcast'});
    });

    test('distinguishes 409 Conflict and 404 Not Found via HttpStatusError', () async {
      final client = MockClient((req) async {
        if (req.url.path == '/api/tags') {
          return http.Response('{"message":"entity already exists"}', 409);
        }
        return http.Response('{"message":"not found"}', 404);
      });

      const api = TagsApiClient(serverUrl: 'https://example.test', token: 'tok');
      await http.runWithClient(() async {
        await expectLater(
          api.createTag('News'),
          throwsA(isA<HttpStatusError>().having((e) => e.isConflict, 'isConflict', isTrue)),
        );
        await expectLater(
          api.deleteTag('missing'),
          throwsA(isA<HttpStatusError>().having((e) => e.isNotFound, 'isNotFound', isTrue)),
        );
      }, () => client);
    });
  });
}
