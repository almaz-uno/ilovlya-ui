import 'dart:async';
import 'dart:math';

import '../utils/logger_provider.dart';
import 'cast_message.dart';
import 'cast_models.dart';
import 'cast_transport.dart';

const Map<int, String> _castDetailedErrorLabels = <int, String>{
  100: 'MEDIA_UNKNOWN',
  101: 'MEDIA_ABORTED',
  102: 'MEDIA_DECODE',
  103: 'MEDIA_NETWORK',
  104: 'MEDIA_SRC_NOT_SUPPORTED',
  900: 'LOAD_FAILED',
  901: 'LOAD_CANCELLED',
  902: 'LOAD_INTERRUPTED',
  903: 'INVALID_COMMAND',
  904: 'INVALID_MEDIA_SESSION_ID',
  905: 'SKIP_LIMIT_REACHED',
  906: 'NOT_SUPPORTED',
};

/// Classifies a Cast media failure into a UI [CastErrorKind] and concise
/// diagnostic detail string (e.g. `LOAD_FAILED: 102 MEDIA_DECODE`).
(CastErrorKind kind, String detail) classifyCastMediaError({
  required String messageType,
  int? detailedErrorCode,
  String? reason,
}) {
  final trimmedReason = reason?.trim();
  final normalizedReason = (trimmedReason != null && trimmedReason.isNotEmpty) ? trimmedReason : null;

  final isUnsupported = detailedErrorCode == 104 ||
      detailedErrorCode == 906 ||
      normalizedReason == 'NOT_SUPPORTED';
  final kind = isUnsupported ? CastErrorKind.unsupportedMedia : CastErrorKind.playbackFailed;

  final String detail;
  if (detailedErrorCode != null) {
    final label = _castDetailedErrorLabels[detailedErrorCode];
    detail = label != null
        ? '$messageType: $detailedErrorCode $label'
        : '$messageType: code $detailedErrorCode';
  } else if (normalizedReason != null) {
    detail = '$messageType: $normalizedReason';
  } else {
    detail = messageType;
  }

  return (kind, detail);
}

/// Standard Cast v2 namespaces.
const String castNamespaceConnection = 'urn:x-cast:com.google.cast.tp.connection';
const String castNamespaceHeartbeat = 'urn:x-cast:com.google.cast.tp.heartbeat';
const String castNamespaceReceiver = 'urn:x-cast:com.google.cast.receiver';
const String castNamespaceMedia = 'urn:x-cast:com.google.cast.media';

const String castReceiverDestinationId = 'receiver-0';

/// Default Cast v2 heartbeat cadence and liveness timeout.
const Duration castHeartbeatInterval = Duration(seconds: 5);
const Duration castHeartbeatTimeout = Duration(seconds: 15);

/// Events emitted asynchronously by [CastClient].
sealed class CastClientEvent {
  const CastClientEvent();
}

/// Emitted when `RECEIVER_STATUS` updates volume or running applications.
class CastReceiverStatusEvent extends CastClientEvent {
  const CastReceiverStatusEvent({
    required this.volume,
    required this.appSessionId,
    required this.transportId,
  });

  final CastVolume? volume;
  final String? appSessionId;
  final String? transportId;
}

/// Emitted when `MEDIA_STATUS` reports playback state for the active media session.
class CastMediaStatusEvent extends CastClientEvent {
  const CastMediaStatusEvent({
    required this.mediaSessionId,
    required this.playerState,
    required this.currentTime,
    required this.duration,
    this.idleReason,
    this.contentId,
  });

  final int? mediaSessionId;
  final String playerState;
  final double currentTime;
  final double duration;
  final String? idleReason;
  final String? contentId;
}

/// Emitted when media loading or playback fails (`LOAD_FAILED`, `INVALID_REQUEST`, or `idleReason == ERROR`).
class CastMediaErrorEvent extends CastClientEvent {
  const CastMediaErrorEvent({
    required this.kind,
    this.reason,
  });

  final CastErrorKind kind;
  final String? reason;
}

/// Emitted once when the Cast connection terminates (cleanly, by error/timeout, or by external takeover).
class CastDisconnectedEvent extends CastClientEvent {
  const CastDisconnectedEvent({this.error});

  /// `null` for a deliberate clean disconnect; non-null for connection loss or takeover.
  final CastErrorKind? error;
}

/// Pure-Dart Cast v2 protocol client running over an injected [CastTransport].
class CastClient {
  CastClient({
    required CastTransport transport,
    String? senderId,
    this.heartbeatInterval = castHeartbeatInterval,
    this.heartbeatTimeout = castHeartbeatTimeout,
    DateTime Function()? clock,
  })  : _channel = transport,
        _clock = clock ?? DateTime.now,
        senderId = senderId ?? _generateSenderId();

  final CastTransport _channel;
  final DateTime Function() _clock;
  final Duration heartbeatInterval;
  final Duration heartbeatTimeout;
  final String senderId;

  final StreamController<CastClientEvent> _events = StreamController<CastClientEvent>.broadcast();
  StreamSubscription<CastMessage>? _sub;
  Timer? _heartbeatTimer;
  Timer? _watchdogTimer;
  DateTime _lastInboundAt = DateTime.fromMillisecondsSinceEpoch(0);

  int _requestIdSeq = 0;
  bool _started = false;
  bool _closed = false;
  bool _heartbeatPaused = false;

  String? _appSessionId;
  String? _transportId;
  CastVolume? _volume;
  int? _mediaSessionId;
  double _lastMediaDuration = 0;
  String? _expectedContentUrl;
  int? _pendingLoadRequestId;
  bool _expectingApp = false;

  Completer<void>? _initialStatusCompleter;
  Completer<void>? _launchCompleter;
  Completer<void>? _loadCompleter;

  Stream<CastClientEvent> get events => _events.stream;
  bool get isClosed => _closed;
  String? get appSessionId => _appSessionId;
  String? get transportId => _transportId;
  bool get hasRunningDefaultReceiver => _transportId != null && _appSessionId != null;
  int? get mediaSessionId => _mediaSessionId;
  CastVolume? get volume => _volume;

  static String _generateSenderId() {
    final r = Random();
    final suffix = List.generate(8, (_) => r.nextInt(16).toRadixString(16)).join();
    return 'sender-$suffix';
  }

  int _nextRequestId() => ++_requestIdSeq;

  /// Connects the virtual receiver channel, starts the heartbeat loop, and queries initial receiver status.
  Future<void> connect({Duration timeout = const Duration(seconds: 5)}) async {
    if (_started) {
      return;
    }
    _started = true;
    _lastInboundAt = _clock();

    _sub = _channel.messages.listen(
      _onMessage,
      onError: (Object e, StackTrace st) => _handleDisconnect(CastErrorKind.connectionLost),
      onDone: () => _handleDisconnect(CastErrorKind.connectionLost),
      cancelOnError: false,
    );

    _startHeartbeat();

    await _sendJson(castReceiverDestinationId, castNamespaceConnection, {'type': 'CONNECT'});

    final statusCompleter = Completer<void>();
    _initialStatusCompleter = statusCompleter;
    try {
      await _sendJson(castReceiverDestinationId, castNamespaceReceiver, {
        'type': 'GET_STATUS',
        'requestId': _nextRequestId(),
      });
    } catch (_) {
      if (identical(_initialStatusCompleter, statusCompleter)) {
        _initialStatusCompleter = null;
      }
      rethrow;
    }

    await statusCompleter.future.timeout(
      timeout,
      onTimeout: () {
        _initialStatusCompleter = null;
        throw TimeoutException('Timed out waiting for initial RECEIVER_STATUS');
      },
    );
  }

  /// Launches Default Media Receiver (`CC1AD845`) or joins an already-running instance.
  Future<void> ensureDefaultReceiver({Duration timeout = const Duration(seconds: 15)}) async {
    _ensureOpen();
    if (_transportId != null && _appSessionId != null) {
      await _sendJson(_transportId!, castNamespaceConnection, {'type': 'CONNECT'});
      _expectingApp = true;
      return;
    }

    final completer = Completer<void>();
    _launchCompleter = completer;

    try {
      await _sendJson(castReceiverDestinationId, castNamespaceReceiver, {
        'type': 'LAUNCH',
        'appId': defaultMediaReceiverAppId,
        'requestId': _nextRequestId(),
      });
    } catch (_) {
      if (identical(_launchCompleter, completer)) {
        _launchCompleter = null;
      }
      rethrow;
    }

    await completer.future.timeout(
      timeout,
      onTimeout: () {
        if (identical(_launchCompleter, completer)) {
          _launchCompleter = null;
        }
        throw TimeoutException('Timed out launching Default Media Receiver');
      },
    );

    final tid = _transportId;
    if (tid == null) {
      throw StateError('Default Media Receiver launched without transportId');
    }
    await _sendJson(tid, castNamespaceConnection, {'type': 'CONNECT'});
    _expectingApp = true;
  }

  /// Joins an already-running Default Media Receiver (`CC1AD845`) without launching a new
  /// instance, and requests its current `MEDIA_STATUS`.
  ///
  /// Returns `false` if `CC1AD845` is not currently running on the receiver.
  Future<bool> joinDefaultReceiverIfRunning({String? expectedContentUrl}) async {
    _ensureOpen();
    final tid = _transportId;
    if (tid == null || _appSessionId == null) {
      return false;
    }
    _expectedContentUrl = expectedContentUrl;
    await _sendJson(tid, castNamespaceConnection, {'type': 'CONNECT'});
    _expectingApp = true;
    await requestMediaStatus();
    return true;
  }

  /// Suspends heartbeat and liveness watchdog timers while the host OS puts the app to sleep.
  void pauseHeartbeat() {
    _heartbeatPaused = true;
    cancelTimers();
  }

  /// Resumes heartbeat and liveness watchdog timers after returning from background/sleep.
  void resumeHeartbeat() {
    _heartbeatPaused = false;
    if (_closed || !_started) {
      return;
    }
    _lastInboundAt = _clock();
    _startHeartbeat();
  }

  /// Loads [contentUrl] into the active Default Media Receiver starting at [currentTime] seconds.
  Future<void> load({
    required String contentUrl,
    required String contentType,
    required String title,
    String? subtitle,
    String? thumbnailUrl,
    double currentTime = 0,
    bool autoplay = true,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    _ensureOpen();
    final tid = _transportId;
    if (tid == null) {
      throw StateError('Cannot LOAD before Default Media Receiver is connected');
    }

    // Clear prior media session before LOAD so unsolicited events from a previous item are ignored.
    _mediaSessionId = null;
    _lastMediaDuration = 0;
    _expectedContentUrl = contentUrl;

    final reqId = _nextRequestId();
    _pendingLoadRequestId = reqId;
    final completer = Completer<void>();
    _loadCompleter = completer;

    final metadata = <String, dynamic>{
      'metadataType': 0, // GenericMediaMetadata
      'title': title,
      if (subtitle != null && subtitle.trim().isNotEmpty) 'subtitle': subtitle.trim(),
      if (hasValidThumbnailUrl(thumbnailUrl))
        'images': [
          {'url': thumbnailUrl!.trim()},
        ],
    };

    try {
      await _sendJson(tid, castNamespaceMedia, {
        'type': 'LOAD',
        'requestId': reqId,
        'autoplay': autoplay,
        'currentTime': currentTime < 0 ? 0 : currentTime,
        'media': {
          'contentId': contentUrl,
          'streamType': 'BUFFERED',
          'contentType': contentType,
          'metadata': metadata,
        },
      });
    } catch (_) {
      if (identical(_loadCompleter, completer)) {
        _loadCompleter = null;
        _pendingLoadRequestId = null;
      }
      rethrow;
    }

    await completer.future.timeout(
      timeout,
      onTimeout: () {
        if (identical(_loadCompleter, completer)) {
          _loadCompleter = null;
          _pendingLoadRequestId = null;
        }
        throw TimeoutException('Timed out waiting for LOAD response');
      },
    );
  }

  /// Resumes playback when a media session is active.
  Future<void> play() async {
    final tid = _transportId;
    final msid = _mediaSessionId;
    if (_closed || tid == null || msid == null) {
      return;
    }
    await _sendJson(tid, castNamespaceMedia, {
      'type': 'PLAY',
      'mediaSessionId': msid,
      'requestId': _nextRequestId(),
    });
  }

  /// Pauses playback when a media session is active.
  Future<void> pause() async {
    final tid = _transportId;
    final msid = _mediaSessionId;
    if (_closed || tid == null || msid == null) {
      return;
    }
    await _sendJson(tid, castNamespaceMedia, {
      'type': 'PAUSE',
      'mediaSessionId': msid,
      'requestId': _nextRequestId(),
    });
  }

  /// Seeks to [seconds] when a media session is active.
  Future<void> seek(double seconds) async {
    final tid = _transportId;
    final msid = _mediaSessionId;
    if (_closed || tid == null || msid == null) {
      return;
    }
    await _sendJson(tid, castNamespaceMedia, {
      'type': 'SEEK',
      'mediaSessionId': msid,
      'currentTime': seconds < 0 ? 0 : seconds,
      'requestId': _nextRequestId(),
    });
  }

  /// Stops current media playback while keeping the Default Media Receiver session alive.
  Future<void> stopMedia() async {
    final tid = _transportId;
    final msid = _mediaSessionId;
    _expectedContentUrl = null;
    if (_closed || tid == null || msid == null) {
      _mediaSessionId = null;
      _lastMediaDuration = 0;
      return;
    }
    await _sendJson(tid, castNamespaceMedia, {
      'type': 'STOP',
      'mediaSessionId': msid,
      'requestId': _nextRequestId(),
    });
    _mediaSessionId = null;
    _lastMediaDuration = 0;
  }

  /// Requests an updated `MEDIA_STATUS` snapshot from the active media app.
  Future<void> requestMediaStatus() async {
    final tid = _transportId;
    if (_closed || tid == null) {
      return;
    }
    await _sendJson(tid, castNamespaceMedia, {
      'type': 'GET_STATUS',
      'requestId': _nextRequestId(),
    });
  }

  /// Adjusts receiver volume level (`0.0..1.0`) and/or mute flag.
  ///
  /// Chromecast firmware ignores `muted` when bundled with `level` in a single
  /// `SET_VOLUME` message, so level and mute updates are sent as separate commands.
  Future<void> setVolume({double? level, bool? muted}) async {
    if (_closed) {
      return;
    }
    var effectiveMuted = muted;
    if (level != null) {
      final rounded = (level.clamp(0.0, 1.0) * 100).round() / 100.0;
      await _sendJson(castReceiverDestinationId, castNamespaceReceiver, {
        'type': 'SET_VOLUME',
        'volume': {'level': rounded},
        'requestId': _nextRequestId(),
      });
      // Unmute automatically when raising volume from muted state.
      if (effectiveMuted == null && rounded > 0 && (_volume?.muted ?? false)) {
        effectiveMuted = false;
      }
    }
    if (effectiveMuted != null) {
      await _sendJson(castReceiverDestinationId, castNamespaceReceiver, {
        'type': 'SET_VOLUME',
        'volume': {'muted': effectiveMuted},
        'requestId': _nextRequestId(),
      });
    }
  }

  /// Cancels heartbeat and watchdog timers synchronously (safe to call from synchronous dispose hooks).
  void cancelTimers() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
  }

  /// Stops the running receiver application (returning the TV to Backdrop) and closes the connection cleanly.
  Future<void> disconnect({bool stopApp = true}) async {
    if (_closed) {
      return;
    }
    _expectingApp = false;
    cancelTimers();

    final sid = _appSessionId;
    final tid = _transportId;

    if (stopApp && sid != null) {
      try {
        await _sendJson(castReceiverDestinationId, castNamespaceReceiver, {
          'type': 'STOP',
          'sessionId': sid,
          'requestId': _nextRequestId(),
        });
      } catch (_) {}
    }

    if (tid != null) {
      try {
        await _sendJson(tid, castNamespaceConnection, {'type': 'CLOSE'});
      } catch (_) {}
    }
    try {
      await _sendJson(castReceiverDestinationId, castNamespaceConnection, {'type': 'CLOSE'});
    } catch (_) {}

    await _shutdown(error: null);
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('CastClient is closed');
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) {
      if (_closed) {
        return;
      }
      unawaited(
        _sendJson(castReceiverDestinationId, castNamespaceHeartbeat, {'type': 'PING'}).catchError((Object _) {
          _handleDisconnect(CastErrorKind.connectionLost);
        }),
      );
    });
    _resetWatchdog();
  }

  void _resetWatchdog() {
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer(heartbeatTimeout, () {
      if (_closed) {
        return;
      }
      final elapsed = _clock().difference(_lastInboundAt);
      if (elapsed >= heartbeatTimeout) {
        _handleDisconnect(CastErrorKind.connectionLost);
      } else {
        _resetWatchdog();
      }
    });
  }

  Future<void> _sendJson(String destinationId, String namespace, Map<String, dynamic> payload) {
    return _channel.send(
      CastMessage.json(
        sourceId: senderId,
        destinationId: destinationId,
        namespace: namespace,
        payload: payload,
      ),
    );
  }

  void _onMessage(CastMessage message) {
    if (_closed) {
      return;
    }
    _lastInboundAt = _clock();
    if (!_heartbeatPaused) {
      _resetWatchdog();
    }

    final json = message.decodeJsonPayload();
    if (json == null) {
      return;
    }
    final type = json['type'] as String?;

    switch (message.namespace) {
      case castNamespaceHeartbeat:
        if (type == 'PING') {
          unawaited(_sendJson(message.sourceId, castNamespaceHeartbeat, {'type': 'PONG'}).catchError((Object _) {}));
        }
      case castNamespaceConnection:
        if (type == 'CLOSE') {
          if (message.sourceId == _transportId && _expectingApp) {
            _handleDisconnect(CastErrorKind.takenOver);
          } else if (message.sourceId == castReceiverDestinationId) {
            _handleDisconnect(CastErrorKind.connectionLost);
          }
        }
      case castNamespaceReceiver:
        _handleReceiverMessage(type, json);
      case castNamespaceMedia:
        _handleMediaMessage(type, json);
      default:
        break;
    }
  }

  void _handleReceiverMessage(String? type, Map<String, dynamic> json) {
    if (type == 'LAUNCH_ERROR') {
      final completer = _launchCompleter;
      _launchCompleter = null;
      if (completer != null && !completer.isCompleted) {
        completer.completeError(StateError('LAUNCH_ERROR: ${json['reason']}'));
      }
      return;
    }

    if (type != 'RECEIVER_STATUS') {
      return;
    }

    final status = json['status'] as Map<String, dynamic>?;
    if (status == null) {
      return;
    }

    // Parse volume.
    final volMap = status['volume'] as Map<String, dynamic>?;
    if (volMap != null) {
      final level = (volMap['level'] as num?)?.toDouble() ?? _volume?.level ?? 1.0;
      final muted = (volMap['muted'] as bool?) ?? _volume?.muted ?? false;
      final controlType = (volMap['controlType'] as String?) ?? _volume?.controlType ?? 'attenuation';
      final stepInterval = (volMap['stepInterval'] as num?)?.toDouble() ?? _volume?.stepInterval ?? 0.05;
      _volume = CastVolume(
        level: level.clamp(0.0, 1.0),
        muted: muted,
        controlType: controlType,
        stepInterval: stepInterval,
      );
    }

    // Parse applications looking for Default Media Receiver (CC1AD845).
    String? foundSessionId;
    String? foundTransportId;
    final apps = status['applications'] as List<dynamic>?;
    if (apps != null) {
      for (final raw in apps) {
        if (raw is Map<String, dynamic> && raw['appId'] == defaultMediaReceiverAppId) {
          foundSessionId = raw['sessionId'] as String?;
          foundTransportId = raw['transportId'] as String?;
          break;
        }
      }
    }

    final prevSessionId = _appSessionId;
    final hadExpectedApp = _expectingApp;

    if (hadExpectedApp && (foundSessionId == null || (prevSessionId != null && foundSessionId != prevSessionId))) {
      // Another app was launched or another sender restarted Default Media Receiver.
      _handleDisconnect(CastErrorKind.takenOver);
      return;
    }

    _appSessionId = foundSessionId;
    _transportId = foundTransportId;

    if (_initialStatusCompleter != null && !_initialStatusCompleter!.isCompleted) {
      _initialStatusCompleter!.complete();
      _initialStatusCompleter = null;
    }

    if (foundTransportId != null && _launchCompleter != null && !_launchCompleter!.isCompleted) {
      _launchCompleter!.complete();
      _launchCompleter = null;
    }

    _emit(
      CastReceiverStatusEvent(
        volume: _volume,
        appSessionId: _appSessionId,
        transportId: _transportId,
      ),
    );
  }

  void _handleMediaMessage(String? type, Map<String, dynamic> json) {
    final requestId = (json['requestId'] as num?)?.toInt();

    if (type == 'LOAD_FAILED' || type == 'LOAD_CANCELLED') {
      final extendedStatus = json['extendedStatus'];
      final extendedMap = extendedStatus is Map<String, dynamic> ? extendedStatus : null;
      final detailedErrorCode =
          (json['detailedErrorCode'] as num?)?.toInt() ?? (extendedMap?['detailedErrorCode'] as num?)?.toInt();
      final reason = json['reason']?.toString() ?? extendedMap?['reason']?.toString();
      final (kind, detail) = classifyCastMediaError(
        messageType: type!,
        detailedErrorCode: detailedErrorCode,
        reason: reason,
      );
      AppLoggers.cast.w(
        'Chromecast media error: type=$type, detailedErrorCode=$detailedErrorCode, '
        'reason=$reason, extendedStatus=$extendedStatus, contentUrl=$_expectedContentUrl',
      );
      _pendingLoadRequestId = null;
      _emit(CastMediaErrorEvent(kind: kind, reason: detail));
      _completeLoadError(StateError('Media load failed ($detail)'));
      return;
    }

    if (type == 'INVALID_REQUEST') {
      final extendedStatus = json['extendedStatus'];
      final extendedMap = extendedStatus is Map<String, dynamic> ? extendedStatus : null;
      final detailedErrorCode =
          (json['detailedErrorCode'] as num?)?.toInt() ?? (extendedMap?['detailedErrorCode'] as num?)?.toInt();
      final reason = json['reason']?.toString() ?? extendedMap?['reason']?.toString();
      if (_pendingLoadRequestId != null && (requestId == null || requestId == _pendingLoadRequestId)) {
        final (kind, detail) = classifyCastMediaError(
          messageType: type!,
          detailedErrorCode: detailedErrorCode,
          reason: reason,
        );
        AppLoggers.cast.w(
          'Chromecast media error: type=$type, detailedErrorCode=$detailedErrorCode, '
          'reason=$reason, extendedStatus=$extendedStatus, contentUrl=$_expectedContentUrl',
        );
        _pendingLoadRequestId = null;
        _emit(CastMediaErrorEvent(kind: kind, reason: detail));
        _completeLoadError(StateError('Media load invalid request ($detail)'));
      }
      return;
    }

    if (type != 'MEDIA_STATUS') {
      return;
    }

    final statusList = json['status'] as List<dynamic>?;
    if (statusList == null || statusList.isEmpty) {
      // Empty status list means the media app is idle (e.g. after STOP).
      if (_pendingLoadRequestId != null && requestId != _pendingLoadRequestId) {
        // Ignore stale idle status from before our pending LOAD completed.
        return;
      }
      _mediaSessionId = null;
      _lastMediaDuration = 0;
      _emit(
        const CastMediaStatusEvent(
          mediaSessionId: null,
          playerState: 'IDLE',
          currentTime: 0,
          duration: 0,
        ),
      );
      return;
    }

    final item = statusList.first;
    if (item is! Map<String, dynamic>) {
      return;
    }

    final msid = (item['mediaSessionId'] as num?)?.toInt();
    final playerState = (item['playerState'] as String?) ?? 'IDLE';
    final currentTime = (item['currentTime'] as num?)?.toDouble() ?? 0.0;
    final idleReason = item['idleReason'] as String?;
    final media = item['media'] as Map<String, dynamic>?;
    final contentId = media?['contentId'] as String?;
    final mediaDuration = (media?['duration'] as num?)?.toDouble();

    // While a LOAD is in flight, ignore unsolicited events from a previous mediaSessionId.
    if (_pendingLoadRequestId != null) {
      final isCorrelated = requestId == _pendingLoadRequestId;
      final matchesExpectedContent =
          contentId != null && _expectedContentUrl != null && _contentUrlsMatch(contentId, _expectedContentUrl!);
      if (!isCorrelated && !matchesExpectedContent) {
        return;
      }
      _pendingLoadRequestId = null;
      _mediaSessionId = msid;
      if (mediaDuration != null && mediaDuration > 0) {
        _lastMediaDuration = mediaDuration;
      }
      if (_loadCompleter != null && !_loadCompleter!.isCompleted) {
        _loadCompleter!.complete();
        _loadCompleter = null;
      }
    } else if (_mediaSessionId != null && msid != null && msid != _mediaSessionId) {
      // Another sender loaded a different media session on the same CC1AD845 instance.
      if (_expectedContentUrl != null) {
        _handleDisconnect(CastErrorKind.takenOver);
      }
      return;
    } else if (_mediaSessionId == null && msid != null) {
      if (_expectedContentUrl != null && contentId != null && !_contentUrlsMatch(contentId, _expectedContentUrl!)) {
        _handleDisconnect(CastErrorKind.takenOver);
        return;
      }
      _mediaSessionId = msid;
    }

    if (_expectedContentUrl != null && contentId != null && !_contentUrlsMatch(contentId, _expectedContentUrl!)) {
      _handleDisconnect(CastErrorKind.takenOver);
      return;
    }

    if (mediaDuration != null && mediaDuration > 0) {
      _lastMediaDuration = mediaDuration;
    }

    if (playerState == 'IDLE' && idleReason == 'INTERRUPTED' && _expectedContentUrl != null) {
      _handleDisconnect(CastErrorKind.takenOver);
      return;
    }

    if (playerState == 'IDLE' && idleReason == 'ERROR') {
      final extendedStatus = item['extendedStatus'];
      final extendedMap = extendedStatus is Map<String, dynamic> ? extendedStatus : null;
      final detailedErrorCode =
          (extendedMap?['detailedErrorCode'] as num?)?.toInt() ?? (item['detailedErrorCode'] as num?)?.toInt();
      final reason = extendedMap?['reason']?.toString() ?? item['reason']?.toString();
      final (kind, detail) = classifyCastMediaError(
        messageType: 'ERROR',
        detailedErrorCode: detailedErrorCode,
        reason: reason,
      );
      AppLoggers.cast.w(
        'Chromecast media error: type=MEDIA_STATUS(IDLE/ERROR), detailedErrorCode=$detailedErrorCode, '
        'reason=$reason, extendedStatus=$extendedStatus, contentUrl=${contentId ?? _expectedContentUrl}',
      );
      _mediaSessionId = null;
      _emit(CastMediaErrorEvent(kind: kind, reason: detail));
      return;
    }

    if (playerState == 'IDLE' && (idleReason == 'FINISHED' || idleReason == 'CANCELLED')) {
      _mediaSessionId = null;
    }

    _emit(
      CastMediaStatusEvent(
        mediaSessionId: msid,
        playerState: playerState,
        currentTime: currentTime,
        duration: _lastMediaDuration,
        idleReason: idleReason,
        contentId: contentId,
      ),
    );
  }

  bool _contentUrlsMatch(String a, String b) {
    if (a == b) {
      return true;
    }
    try {
      return Uri.decodeFull(a) == Uri.decodeFull(b);
    } catch (_) {
      return false;
    }
  }

  void _completeLoadError(Object error) {
    final completer = _loadCompleter;
    _loadCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.completeError(error);
    }
  }

  void _handleDisconnect(CastErrorKind error) {
    unawaited(_shutdown(error: error));
  }

  Future<void> _shutdown({required CastErrorKind? error}) async {
    if (_closed) {
      return;
    }
    _closed = true;
    cancelTimers();

    final err = StateError('CastClient disconnected ($error)');
    for (final c in [_initialStatusCompleter, _launchCompleter, _loadCompleter]) {
      if (c != null && !c.isCompleted) {
        c.completeError(err);
      }
    }
    _initialStatusCompleter = null;
    _launchCompleter = null;
    _loadCompleter = null;

    _emit(CastDisconnectedEvent(error: error));

    await _sub?.cancel();
    _sub = null;

    try {
      await _channel.close();
    } catch (_) {}

    if (!_events.isClosed) {
      await _events.close();
    }
  }

  void _emit(CastClientEvent event) {
    if (!_events.isClosed) {
      _events.add(event);
    }
  }
}
