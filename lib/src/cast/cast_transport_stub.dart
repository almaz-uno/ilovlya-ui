import 'cast_transport.dart';

/// Browsers cannot open raw TLS TCP sockets to Cast port 8009.
bool get isChromecastSupported => false;

Future<CastTransport> connectCastTransport(
  String host,
  int port, {
  Duration timeout = defaultCastConnectTimeout,
}) {
  throw UnsupportedError('Direct Chromecast casting is not supported on Web');
}
