import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ilovlya/src/cast/cast_message.dart';

void main() {
  group('CastMessage wire codec (AC-1)', () {
    test('round-trips UTF-8 JSON CastMessage with Cyrillic text', () {
      final original = CastMessage.json(
        sourceId: 'sender-abc',
        destinationId: 'receiver-0',
        namespace: 'urn:x-cast:com.google.cast.media',
        payload: {
          'type': 'LOAD',
          'requestId': 7,
          'media': {
            'metadata': {'title': 'Гостиная — Барышня-крестьянка'},
          },
        },
      );

      final encoded = encodeCastMessage(original);
      final decoded = decodeCastMessage(encoded);

      expect(decoded.protocolVersion, castProtocolVersionV2);
      expect(decoded.sourceId, 'sender-abc');
      expect(decoded.destinationId, 'receiver-0');
      expect(decoded.namespace, 'urn:x-cast:com.google.cast.media');
      expect(decoded.payloadType, CastPayloadType.string);
      expect(decoded.decodeJsonPayload()?['requestId'], 7);
      expect(
        (decoded.decodeJsonPayload()?['media'] as Map)['metadata']['title'],
        'Гостиная — Барышня-крестьянка',
      );
    });

    test('round-trips binary payload and skips unknown protobuf fields', () {
      final binary = Uint8List.fromList([0xde, 0xad, 0xbe, 0xef]);
      final original = CastMessage(
        sourceId: 's',
        destinationId: 'd',
        namespace: 'urn:x-cast:com.google.cast.tp.deviceauth',
        payloadType: CastPayloadType.binary,
        payloadBinary: binary,
      );

      final baseBytes = encodeCastMessage(original);
      // Append unknown field 99 (varint=42), field 100 (fixed32), field 101 (fixed64).
      final extra = BytesBuilder()
        ..add(baseBytes)
        ..add([0x98, 0x06, 42]) // (99 << 3) | 0 = 792 -> 0x98 0x06
        ..add([0xa5, 0x06, 1, 2, 3, 4]) // (100 << 3) | 5 = 805 -> 0xa5 0x06
        ..add([0xa9, 0x06, 1, 2, 3, 4, 5, 6, 7, 8]); // (101 << 3) | 1 = 809 -> 0xa9 0x06

      final decoded = decodeCastMessage(extra.toBytes());
      expect(decoded.payloadType, CastPayloadType.binary);
      expect(decoded.payloadBinary, binary);
      expect(decoded.payloadUtf8, isNull);
    });

    test('CastFrameDecoder reassembles 1-byte chunks and multiple frames per chunk', () {
      final m1 = CastMessage.json(
        sourceId: 'sender-1',
        destinationId: 'receiver-0',
        namespace: 'urn:x-cast:com.google.cast.tp.heartbeat',
        payload: {'type': 'PING'},
      );
      final m2 = CastMessage.json(
        sourceId: 'receiver-0',
        destinationId: 'sender-1',
        namespace: 'urn:x-cast:com.google.cast.tp.heartbeat',
        payload: {'type': 'PONG'},
      );

      final f1 = encodeCastFrame(m1);
      final f2 = encodeCastFrame(m2);
      final combined = Uint8List.fromList([...f1, ...f2]);

      // 1-byte fragmentation
      final decoder1 = CastFrameDecoder();
      final out1 = <CastMessage>[];
      for (var i = 0; i < combined.length; i++) {
        out1.addAll(decoder1.addChunk(Uint8List.fromList([combined[i]])));
      }
      expect(out1.length, 2);
      expect(out1[0].decodeJsonPayload()?['type'], 'PING');
      expect(out1[1].decodeJsonPayload()?['type'], 'PONG');

      // Single combined chunk
      final decoder2 = CastFrameDecoder();
      final out2 = decoder2.addChunk(combined);
      expect(out2.length, 2);
      expect(out2[0].sourceId, 'sender-1');
      expect(out2[1].sourceId, 'receiver-0');
    });

    test('CastFrameDecoder rejects zero-length and oversized frame headers', () {
      final decoder = CastFrameDecoder(maxFrameSize: 128);
      expect(
        () => decoder.addChunk(Uint8List.fromList([0, 0, 0, 0])),
        throwsFormatException,
      );
      expect(
        () => decoder.addChunk(Uint8List.fromList([0, 0, 1, 0])), // 256 > 128
        throwsFormatException,
      );
    });
  });
}
