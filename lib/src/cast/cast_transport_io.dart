import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'cast_message.dart';
import 'cast_transport.dart';

/// Cast v2 over TLS TCP sockets is supported on all native `dart:io` platforms.
bool get isChromecastSupported => true;

/// Connects to a Chromecast receiver over TLS port `8009`.
///
/// Certificate verification is bypassed exclusively for this LAN socket via
/// [SecureSocket.connect]'s `onBadCertificate` callback; the global HTTPS API
/// client is completely unaffected.
Future<CastTransport> connectCastTransport(
  String host,
  int port, {
  Duration timeout = defaultCastConnectTimeout,
}) async {
  final socket = await SecureSocket.connect(
    host,
    port,
    timeout: timeout,
    onBadCertificate: (_) => true,
  );
  return _SocketCastTransport(socket);
}

class _SocketCastTransport implements CastTransport {
  _SocketCastTransport(this._socket) {
    _socketSub = _socket.listen(
      _onData,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: false,
    );
  }

  final SecureSocket _socket;
  final CastFrameDecoder _decoder = CastFrameDecoder();
  final StreamController<CastMessage> _controller = StreamController<CastMessage>.broadcast();
  late final StreamSubscription<Uint8List> _socketSub;
  Future<void> _writeQueue = Future<void>.value();
  bool _closed = false;

  @override
  Stream<CastMessage> get messages => _controller.stream;

  void _onData(Uint8List chunk) {
    if (_closed || _controller.isClosed) {
      return;
    }
    try {
      final decoded = _decoder.addChunk(chunk);
      for (final msg in decoded) {
        if (!_controller.isClosed) {
          _controller.add(msg);
        }
      }
    } catch (e, st) {
      if (!_controller.isClosed) {
        _controller.addError(e, st);
      }
      unawaited(close());
    }
  }

  void _onError(Object error, StackTrace stackTrace) {
    if (!_controller.isClosed) {
      _controller.addError(error, stackTrace);
    }
  }

  void _onDone() {
    _closed = true;
    if (!_controller.isClosed) {
      unawaited(_controller.close());
    }
  }

  @override
  Future<void> send(CastMessage message) {
    if (_closed) {
      return Future<void>.error(StateError('CastTransport is closed'));
    }
    final frame = encodeCastFrame(message);
    final next = _writeQueue.then((_) async {
      if (_closed) {
        throw StateError('CastTransport is closed');
      }
      _socket.add(frame);
      await _socket.flush();
    });
    // Keep the queue alive even if a single write fails.
    _writeQueue = next.catchError((Object _) {});
    return next;
  }

  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    await _socketSub.cancel();
    try {
      await _socket.close();
    } catch (_) {
      _socket.destroy();
    }
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }
}
