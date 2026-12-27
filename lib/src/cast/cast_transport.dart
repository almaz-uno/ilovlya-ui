import 'cast_message.dart';
import 'cast_transport_stub.dart' if (dart.library.io) 'cast_transport_io.dart' as impl;

/// Default connection timeout for a LAN Cast v2 TLS handshake.
const Duration defaultCastConnectTimeout = Duration(seconds: 5);

/// Bidirectional framed Cast v2 message transport.
abstract class CastTransport {
  /// Stream of decoded inbound [CastMessage] frames.
  Stream<CastMessage> get messages;

  /// Sends a single [CastMessage] frame, serialized to avoid interleaved writes.
  Future<void> send(CastMessage message);

  /// Closes the underlying transport cleanly.
  Future<void> close();
}

/// Factory signature for opening a [CastTransport] to a receiver endpoint.
typedef CastTransportConnector = Future<CastTransport> Function(
  String host,
  int port, {
  Duration timeout,
});

/// Whether direct Cast v2 TLS sockets are supported on the current runtime platform.
bool get isChromecastSupported => impl.isChromecastSupported;

/// Opens a platform [CastTransport] to `host:port`.
Future<CastTransport> connectCastTransport(
  String host,
  int port, {
  Duration timeout = defaultCastConnectTimeout,
}) {
  return impl.connectCastTransport(host, port, timeout: timeout);
}
