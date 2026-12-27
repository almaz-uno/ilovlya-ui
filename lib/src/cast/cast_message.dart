import 'dart:convert';
import 'dart:typed_data';

/// Maximum allowed Cast v2 frame payload size (1 MiB) to guard against corrupt length prefixes.
const int maxCastFrameBytes = 1024 * 1024;

/// Cast v2 `CastMessage.ProtocolVersion` enum value (`CASTV2_1_0 = 0`).
const int castProtocolVersionV2 = 0;

/// Cast v2 `CastMessage.PayloadType` values.
enum CastPayloadType {
  string(0),
  binary(1);

  const CastPayloadType(this.wireValue);
  final int wireValue;

  static CastPayloadType fromWire(int value) => value == 1 ? CastPayloadType.binary : CastPayloadType.string;
}

/// Wire representation of `extensions.api.cast_channel.CastMessage`.
///
/// Encoded directly with a self-contained Protobuf wire codec to avoid pulling
/// in `package:protobuf` or `protoc` code generation for a 7-field message.
class CastMessage {
  const CastMessage({
    this.protocolVersion = castProtocolVersionV2,
    required this.sourceId,
    required this.destinationId,
    required this.namespace,
    this.payloadType = CastPayloadType.string,
    this.payloadUtf8,
    this.payloadBinary,
  });

  factory CastMessage.json({
    required String sourceId,
    required String destinationId,
    required String namespace,
    required Map<String, dynamic> payload,
  }) {
    return CastMessage(
      sourceId: sourceId,
      destinationId: destinationId,
      namespace: namespace,
      payloadType: CastPayloadType.string,
      payloadUtf8: jsonEncode(payload),
    );
  }

  final int protocolVersion;
  final String sourceId;
  final String destinationId;
  final String namespace;
  final CastPayloadType payloadType;
  final String? payloadUtf8;
  final Uint8List? payloadBinary;

  /// Parses [payloadUtf8] as a JSON object when present, or returns `null`.
  Map<String, dynamic>? decodeJsonPayload() {
    final text = payloadUtf8;
    if (text == null || text.isEmpty) {
      return null;
    }
    final decoded = jsonDecode(text);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    return null;
  }

  @override
  String toString() =>
      'CastMessage(src=$sourceId, dst=$destinationId, ns=$namespace, type=$payloadType, utf8=${payloadUtf8 != null ? '${payloadUtf8!.length} chars' : 'null'})';
}

/// Encodes [message] into raw Protobuf bytes (without the 4-byte Cast frame header).
Uint8List encodeCastMessage(CastMessage message) {
  final out = BytesBuilder(copy: false);

  // Field 1: required ProtocolVersion protocol_version = 1 (varint)
  _writeVarintField(out, 1, message.protocolVersion);
  // Field 2: required string source_id = 2
  _writeBytesField(out, 2, utf8.encode(message.sourceId));
  // Field 3: required string destination_id = 3
  _writeBytesField(out, 3, utf8.encode(message.destinationId));
  // Field 4: required string namespace = 4
  _writeBytesField(out, 4, utf8.encode(message.namespace));
  // Field 5: required PayloadType payload_type = 5 (varint)
  _writeVarintField(out, 5, message.payloadType.wireValue);
  // Field 6: optional string payload_utf8 = 6
  if (message.payloadUtf8 != null) {
    _writeBytesField(out, 6, utf8.encode(message.payloadUtf8!));
  }
  // Field 7: optional bytes payload_binary = 7
  if (message.payloadBinary != null) {
    _writeBytesField(out, 7, message.payloadBinary!);
  }

  return out.takeBytes();
}

/// Encodes [message] with the 4-byte big-endian length prefix used on TCP port 8009.
Uint8List encodeCastFrame(CastMessage message) {
  final body = encodeCastMessage(message);
  if (body.length > maxCastFrameBytes) {
    throw FormatException('CastMessage frame exceeds $maxCastFrameBytes bytes: ${body.length}');
  }
  final frame = Uint8List(4 + body.length);
  final header = ByteData.sublistView(frame, 0, 4);
  header.setUint32(0, body.length, Endian.big);
  frame.setRange(4, frame.length, body);
  return frame;
}

/// Decodes raw Protobuf bytes (without the 4-byte length prefix) into a [CastMessage].
CastMessage decodeCastMessage(Uint8List bytes) {
  var protocolVersion = castProtocolVersionV2;
  String? sourceId;
  String? destinationId;
  String? namespace;
  var payloadType = CastPayloadType.string;
  String? payloadUtf8;
  Uint8List? payloadBinary;

  var offset = 0;
  while (offset < bytes.length) {
    final (tag, nextOffset) = _readVarint(bytes, offset);
    offset = nextOffset;

    final fieldNumber = tag >> 3;
    final wireType = tag & 0x07;

    switch (wireType) {
      case 0: // Varint
        final (value, afterVarint) = _readVarint(bytes, offset);
        offset = afterVarint;
        if (fieldNumber == 1) {
          protocolVersion = value;
        } else if (fieldNumber == 5) {
          payloadType = CastPayloadType.fromWire(value);
        }
      case 1: // 64-bit fixed
        if (offset + 8 > bytes.length) {
          throw const FormatException('Truncated 64-bit field in CastMessage');
        }
        offset += 8;
      case 2: // Length-delimited
        final (length, afterLength) = _readVarint(bytes, offset);
        if (length < 0 || afterLength + length > bytes.length) {
          throw FormatException('Truncated length-delimited field $fieldNumber in CastMessage');
        }
        final slice = Uint8List.sublistView(bytes, afterLength, afterLength + length);
        offset = afterLength + length;
        switch (fieldNumber) {
          case 2:
            sourceId = utf8.decode(slice);
          case 3:
            destinationId = utf8.decode(slice);
          case 4:
            namespace = utf8.decode(slice);
          case 6:
            payloadUtf8 = utf8.decode(slice);
          case 7:
            payloadBinary = Uint8List.fromList(slice);
          default:
            break;
        }
      case 5: // 32-bit fixed
        if (offset + 4 > bytes.length) {
          throw const FormatException('Truncated 32-bit field in CastMessage');
        }
        offset += 4;
      default:
        throw FormatException('Unsupported Protobuf wire type $wireType for field $fieldNumber');
    }
  }

  if (sourceId == null || destinationId == null || namespace == null) {
    throw const FormatException('CastMessage missing required routing fields');
  }

  return CastMessage(
    protocolVersion: protocolVersion,
    sourceId: sourceId,
    destinationId: destinationId,
    namespace: namespace,
    payloadType: payloadType,
    payloadUtf8: payloadUtf8,
    payloadBinary: payloadBinary,
  );
}

/// Stateful stream accumulator that turns arbitrary TCP byte chunks into framed [CastMessage]s.
class CastFrameDecoder {
  CastFrameDecoder({this.maxFrameSize = maxCastFrameBytes});

  final int maxFrameSize;
  Uint8List _buffer = Uint8List(0);

  /// Feeds [chunk] into the buffer and returns all complete decoded [CastMessage]s.
  List<CastMessage> addChunk(Uint8List chunk) {
    if (chunk.isEmpty) {
      return const [];
    }

    if (_buffer.isEmpty) {
      _buffer = chunk;
    } else {
      final merged = Uint8List(_buffer.length + chunk.length);
      merged.setRange(0, _buffer.length, _buffer);
      merged.setRange(_buffer.length, merged.length, chunk);
      _buffer = merged;
    }

    final messages = <CastMessage>[];
    var offset = 0;

    while (_buffer.length - offset >= 4) {
      final length = ByteData.sublistView(_buffer, offset, offset + 4).getUint32(0, Endian.big);
      if (length == 0 || length > maxFrameSize) {
        _buffer = Uint8List(0);
        throw FormatException('Invalid Cast frame length: $length');
      }
      if (_buffer.length - offset < 4 + length) {
        break;
      }
      final body = Uint8List.sublistView(_buffer, offset + 4, offset + 4 + length);
      messages.add(decodeCastMessage(body));
      offset += 4 + length;
    }

    if (offset > 0) {
      _buffer = offset == _buffer.length ? Uint8List(0) : Uint8List.fromList(_buffer.sublist(offset));
    }

    return messages;
  }

  void reset() {
    _buffer = Uint8List(0);
  }
}

void _writeVarintField(BytesBuilder out, int fieldNumber, int value) {
  _writeVarint(out, (fieldNumber << 3) | 0);
  _writeVarint(out, value);
}

void _writeBytesField(BytesBuilder out, int fieldNumber, List<int> bytes) {
  _writeVarint(out, (fieldNumber << 3) | 2);
  _writeVarint(out, bytes.length);
  out.add(bytes);
}

void _writeVarint(BytesBuilder out, int value) {
  var v = value;
  if (v < 0) {
    throw FormatException('Negative varint value not supported: $value');
  }
  while (v >= 0x80) {
    out.addByte((v & 0x7f) | 0x80);
    v >>= 7;
  }
  out.addByte(v);
}

(int, int) _readVarint(Uint8List bytes, int startOffset) {
  var result = 0;
  var shift = 0;
  var offset = startOffset;

  while (offset < bytes.length) {
    final byte = bytes[offset++];
    result |= (byte & 0x7f) << shift;
    if ((byte & 0x80) == 0) {
      return (result, offset);
    }
    shift += 7;
    if (shift > 63) {
      throw const FormatException('Varint overflow in CastMessage');
    }
  }
  throw const FormatException('Truncated varint in CastMessage');
}
