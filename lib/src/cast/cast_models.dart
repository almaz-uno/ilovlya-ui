import 'dart:convert';

import '../model/download.dart';

/// Default TCP port used by Cast v2 receivers on the LAN.
const int defaultChromecastPort = 8009;

/// Default Media Receiver application ID built into all Chromecast devices.
const String defaultMediaReceiverAppId = 'CC1AD845';

/// Formats a normalized endpoint key (`host:port`, or `[ipv6]:port` for IPv6 literals).
String formatEndpointKey(String host, int port) {
  final normalized = host.trim().toLowerCase();
  if (normalized.contains(':') && !normalized.startsWith('[')) {
    return '[$normalized]:$port';
  }
  return '$normalized:$port';
}

/// Formats a human-readable endpoint label, omitting the default port `8009` for brevity.
String formatEndpointLabel(String host, int port) {
  final trimmed = host.trim();
  if (port == defaultChromecastPort) {
    return trimmed;
  }
  return formatEndpointKey(trimmed, port);
}

/// Decodes RFC 1035 decimal byte escapes (`\DDD`) that Avahi/mDNS may emit for non-ASCII TXT values.
///
/// Ordinary UTF-8 strings without `\DDD` sequences are returned unchanged.
String decodeDnsEscapes(String input) {
  if (!input.contains(r'\')) {
    return input;
  }

  final bytes = <int>[];
  var i = 0;
  while (i < input.length) {
    final codeUnit = input.codeUnitAt(i);
    if (codeUnit == 0x5C /* \ */ && i + 1 < input.length) {
      if (i + 3 < input.length &&
          _isAsciiDigit(input.codeUnitAt(i + 1)) &&
          _isAsciiDigit(input.codeUnitAt(i + 2)) &&
          _isAsciiDigit(input.codeUnitAt(i + 3))) {
        final value = int.parse(input.substring(i + 1, i + 4));
        if (value <= 255) {
          bytes.add(value);
          i += 4;
          continue;
        }
      }
      // Escaped literal character such as `\.` or `\\`.
      bytes.addAll(utf8.encode(input[i + 1]));
      i += 2;
      continue;
    }

    // Preserve multi-byte UTF-8 code points (including surrogate pairs) intact.
    if (codeUnit >= 0xD800 && codeUnit <= 0xDBFF && i + 1 < input.length) {
      bytes.addAll(utf8.encode(input.substring(i, i + 2)));
      i += 2;
    } else {
      bytes.addAll(utf8.encode(input[i]));
      i += 1;
    }
  }

  try {
    return utf8.decode(bytes);
  } on FormatException {
    return input;
  }
}

bool _isAsciiDigit(int c) => c >= 0x30 && c <= 0x39;

/// Selects the best host address from Bonsoir `hostAddresses` and fallback `hostname`.
///
/// Prefers IPv4 first, then non-link-local IPv6 (excluding `fe80::/10`), and falls
/// back to [hostname] when no usable IP address was resolved.
String? selectPreferredHostAddress(List<String> hostAddresses, String? hostname) {
  String? fallbackIpv6;

  for (final raw in hostAddresses) {
    final addr = _stripIpv6Brackets(raw.trim());
    if (addr.isEmpty) {
      continue;
    }
    if (_isIpv4(addr)) {
      return addr;
    }
    if (fallbackIpv6 == null && addr.contains(':') && !_isLinkLocalIpv6(addr)) {
      fallbackIpv6 = addr;
    }
  }

  if (fallbackIpv6 != null) {
    return fallbackIpv6;
  }

  final cleanedHostname = hostname?.trim();
  if (cleanedHostname != null && cleanedHostname.isNotEmpty) {
    return cleanedHostname.endsWith('.') ? cleanedHostname.substring(0, cleanedHostname.length - 1) : cleanedHostname;
  }
  return null;
}

bool _isIpv4(String value) {
  final parts = value.split('.');
  if (parts.length != 4) {
    return false;
  }
  for (final part in parts) {
    if (part.isEmpty || part.length > 3) {
      return false;
    }
    final n = int.tryParse(part);
    if (n == null || n < 0 || n > 255) {
      return false;
    }
  }
  return true;
}

bool _isLinkLocalIpv6(String value) {
  final lower = value.toLowerCase();
  return lower.startsWith('fe8') || lower.startsWith('fe9') || lower.startsWith('fea') || lower.startsWith('feb');
}

String _stripIpv6Brackets(String value) {
  if (value.startsWith('[') && value.endsWith(']') && value.length > 2) {
    return value.substring(1, value.length - 1);
  }
  return value;
}

/// Validates and parses a user-supplied host and optional port (`host`, `host:port`, `[ipv6]`, `[ipv6]:port`, or bare `ipv6`).
///
/// Returns `(host, port)` with unbracketed [host] and validated [port] in `1..65535`, or `null` if invalid.
(String host, int port)? parseHostPort(String rawHost, {String? rawPort}) {
  var hostInput = rawHost.trim();
  if (hostInput.isEmpty) {
    return null;
  }

  // Strip accidental scheme prefixes such as http:// or https://.
  if (hostInput.contains('://')) {
    return null;
  }

  String host;
  int? embeddedPort;

  if (hostInput.startsWith('[')) {
    final closeIdx = hostInput.indexOf(']');
    if (closeIdx <= 1) {
      return null;
    }
    host = hostInput.substring(1, closeIdx).trim();
    final rest = hostInput.substring(closeIdx + 1).trim();
    if (rest.isNotEmpty) {
      if (!rest.startsWith(':')) {
        return null;
      }
      embeddedPort = int.tryParse(rest.substring(1).trim());
      if (embeddedPort == null) {
        return null;
      }
    }
  } else {
    final firstColon = hostInput.indexOf(':');
    final lastColon = hostInput.lastIndexOf(':');
    if (firstColon != -1 && firstColon == lastColon) {
      // Single colon: host:port (IPv4 or hostname).
      host = hostInput.substring(0, firstColon).trim();
      embeddedPort = int.tryParse(hostInput.substring(firstColon + 1).trim());
      if (embeddedPort == null) {
        return null;
      }
    } else {
      // No colon (IPv4/hostname) or multiple colons (unbracketed IPv6).
      host = hostInput;
    }
  }

  if (!_isValidHost(host)) {
    return null;
  }

  int port;
  final trimmedPort = rawPort?.trim();
  if (trimmedPort != null && trimmedPort.isNotEmpty) {
    final parsed = int.tryParse(trimmedPort);
    if (parsed == null) {
      return null;
    }
    port = parsed;
  } else {
    port = embeddedPort ?? defaultChromecastPort;
  }

  if (port < 1 || port > 65535) {
    return null;
  }

  return (host, port);
}

final _hostnamePattern = RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*\.?$');
final _ipv6CharPattern = RegExp(r'^[0-9A-Fa-f:.]+$');

bool _isValidHost(String host) {
  if (host.isEmpty || host.contains(RegExp(r'\s')) || host.contains('/') || host.contains('?') || host.contains('#')) {
    return false;
  }
  if (_isIpv4(host)) {
    return true;
  }
  if (host.contains(':')) {
    // Basic IPv6 literal validation: valid hex/colon/dot chars and at least two colons.
    return _ipv6CharPattern.hasMatch(host) && ':'.allMatches(host).length >= 2;
  }
  return _hostnamePattern.hasMatch(host);
}

/// Maps a [Download] to a Cast Default Media Receiver MIME `contentType`.
String mimeTypeForDownload(Download download) {
  var ext = download.ext.trim().toLowerCase();
  if (ext.startsWith('.')) {
    ext = ext.substring(1);
  }
  final audioOnly = !download.hasVideo && download.hasAudio;

  return switch (ext) {
    'mp4' || 'm4v' => audioOnly ? 'audio/mp4' : 'video/mp4',
    'webm' => audioOnly ? 'audio/webm' : 'video/webm',
    'm4a' => 'audio/mp4',
    'mp3' => 'audio/mpeg',
    'ogg' || 'oga' || 'opus' => 'audio/ogg',
    'flac' => 'audio/flac',
    'wav' => 'audio/wav',
    'mkv' => 'video/x-matroska',
    _ => audioOnly ? 'audio/mp4' : 'video/mp4',
  };
}

/// Returns `true` only when [url] is an HTTP(S) URI with a real resource path.
///
/// Guards against `api_riverpod.dart` producing a bare `serverURL` when a recording
/// has an empty thumbnail path.
bool hasValidThumbnailUrl(String? url) {
  if (url == null || url.trim().isEmpty) {
    return false;
  }
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    return false;
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    return false;
  }
  return uri.path.isNotEmpty && uri.path != '/';
}

/// A Chromecast receiver discovered on the LAN and/or saved manually by the user.
class ChromecastDevice {
  const ChromecastDevice({
    required this.id,
    required this.name,
    required this.host,
    this.port = defaultChromecastPort,
    this.model = '',
    this.capabilities,
    this.isManual = false,
    this.isDiscovered = false,
  });

  final String id;
  final String name;
  final String model;
  final String host;
  final int port;
  final int? capabilities;
  final bool isManual;
  final bool isDiscovered;

  /// Normalized `host:port` (or `[ipv6]:port`) deduplication key.
  String get endpointKey => formatEndpointKey(host, port);

  /// Whether the Cast `ca` capability bitmask advertises video output (defaults true when unknown).
  bool get isVideoCapable => capabilities == null || (capabilities! & 0x01) != 0;

  ChromecastDevice copyWith({
    String? id,
    String? name,
    String? model,
    String? host,
    int? port,
    int? capabilities,
    bool? isManual,
    bool? isDiscovered,
  }) {
    return ChromecastDevice(
      id: id ?? this.id,
      name: name ?? this.name,
      model: model ?? this.model,
      host: host ?? this.host,
      port: port ?? this.port,
      capabilities: capabilities ?? this.capabilities,
      isManual: isManual ?? this.isManual,
      isDiscovered: isDiscovered ?? this.isDiscovered,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChromecastDevice &&
          id == other.id &&
          name == other.name &&
          model == other.model &&
          host == other.host &&
          port == other.port &&
          capabilities == other.capabilities &&
          isManual == other.isManual &&
          isDiscovered == other.isDiscovered;

  @override
  int get hashCode => Object.hash(id, name, model, host, port, capabilities, isManual, isDiscovered);
}

/// A user-entered Chromecast endpoint persisted in `SharedPreferences`.
class ManualChromecastEndpoint {
  const ManualChromecastEndpoint({
    required this.host,
    this.port = defaultChromecastPort,
    this.name = '',
  });

  factory ManualChromecastEndpoint.fromJson(Map<String, dynamic> json) {
    return ManualChromecastEndpoint(
      host: (json['host'] as String? ?? '').trim(),
      port: (json['port'] as num?)?.toInt() ?? defaultChromecastPort,
      name: (json['name'] as String? ?? '').trim(),
    );
  }

  final String host;
  final int port;
  final String name;

  String get endpointKey => formatEndpointKey(host, port);

  String get displayName => name.isNotEmpty ? name : formatEndpointLabel(host, port);

  Map<String, dynamic> toJson() => {
        'host': host,
        'port': port,
        if (name.isNotEmpty) 'name': name,
      };

  ChromecastDevice toDevice() {
    return ChromecastDevice(
      id: 'manual:$endpointKey',
      name: displayName,
      host: host,
      port: port,
      isManual: true,
      isDiscovered: false,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ManualChromecastEndpoint && endpointKey == other.endpointKey && name == other.name;

  @override
  int get hashCode => Object.hash(endpointKey, name);
}

/// High-level playback/connection phase of the active Chromecast session.
enum CastPlaybackPhase {
  disconnected,
  connecting,
  launching,
  loading,
  buffering,
  playing,
  paused,
  idle,
  error,
}

/// Volume state reported by a Chromecast receiver in `RECEIVER_STATUS`.
class CastVolume {
  const CastVolume({
    required this.level,
    required this.muted,
    this.controlType = 'attenuation',
    this.stepInterval = 0.05,
  });

  final double level;
  final bool muted;
  final String controlType;
  final double stepInterval;

  bool get isAdjustable => controlType != 'fixed';

  CastVolume copyWith({
    double? level,
    bool? muted,
    String? controlType,
    double? stepInterval,
  }) {
    return CastVolume(
      level: (level ?? this.level).clamp(0.0, 1.0),
      muted: muted ?? this.muted,
      controlType: controlType ?? this.controlType,
      stepInterval: stepInterval ?? this.stepInterval,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CastVolume &&
          level == other.level &&
          muted == other.muted &&
          controlType == other.controlType &&
          stepInterval == other.stepInterval;

  @override
  int get hashCode => Object.hash(level, muted, controlType, stepInterval);
}

/// Categorized errors surfaced to the UI.
enum CastErrorKind {
  connectionFailed,
  launchFailed,
  unsupportedMedia,
  playbackFailed,
  connectionLost,
  takenOver,
}

/// Global immutable snapshot of the active Chromecast session.
class ChromecastSessionState {
  const ChromecastSessionState({
    this.device,
    this.recordingId,
    this.downloadId,
    this.phase = CastPlaybackPhase.disconnected,
    this.position = Duration.zero,
    this.reportedAt,
    this.pendingSeekPosition,
    this.duration = Duration.zero,
    this.volume,
    this.error,
    this.errorDetails,
    this.isConnected = false,
    this.terminalNotice,
    this.terminalNoticeSeq = 0,
  });

  final ChromecastDevice? device;
  final String? recordingId;
  final String? downloadId;
  final CastPlaybackPhase phase;
  final Duration position;
  final DateTime? reportedAt;
  final Duration? pendingSeekPosition;
  final Duration duration;
  final CastVolume? volume;
  final CastErrorKind? error;
  final String? errorDetails;
  final bool isConnected;
  final CastErrorKind? terminalNotice;
  final int terminalNoticeSeq;

  bool get isPlaying => phase == CastPlaybackPhase.playing;
  bool get isPaused => phase == CastPlaybackPhase.paused;
  bool get isBusy =>
      phase == CastPlaybackPhase.connecting ||
      phase == CastPlaybackPhase.launching ||
      phase == CastPlaybackPhase.loading ||
      phase == CastPlaybackPhase.buffering;

  /// Whether this Chromecast session currently owns playback controls for [targetRecordingId].
  bool controlsRecording(String targetRecordingId) => isConnected && recordingId == targetRecordingId;

  /// Computes the display position at [now], applying optimistic seek override or 1 Hz playing interpolation.
  Duration interpolatedPosition(DateTime now, {Duration? fallbackDuration}) {
    if (pendingSeekPosition != null) {
      return pendingSeekPosition!;
    }
    var result = position;
    if (phase == CastPlaybackPhase.playing && reportedAt != null) {
      final elapsed = now.difference(reportedAt!);
      if (!elapsed.isNegative) {
        result += elapsed;
      }
    }
    final cap = duration > Duration.zero ? duration : (fallbackDuration ?? Duration.zero);
    if (cap > Duration.zero && result > cap) {
      return cap;
    }
    if (result.isNegative) {
      return Duration.zero;
    }
    return result;
  }

  ChromecastSessionState copyWith({
    ChromecastDevice? device,
    bool clearDevice = false,
    String? recordingId,
    bool clearRecordingId = false,
    String? downloadId,
    bool clearDownloadId = false,
    CastPlaybackPhase? phase,
    Duration? position,
    DateTime? reportedAt,
    bool clearReportedAt = false,
    Duration? pendingSeekPosition,
    bool clearPendingSeekPosition = false,
    Duration? duration,
    CastVolume? volume,
    bool clearVolume = false,
    CastErrorKind? error,
    String? errorDetails,
    bool clearError = false,
    bool clearErrorDetails = false,
    bool? isConnected,
    CastErrorKind? terminalNotice,
    bool clearTerminalNotice = false,
    int? terminalNoticeSeq,
  }) {
    return ChromecastSessionState(
      device: clearDevice ? null : (device ?? this.device),
      recordingId: clearRecordingId ? null : (recordingId ?? this.recordingId),
      downloadId: clearDownloadId ? null : (downloadId ?? this.downloadId),
      phase: phase ?? this.phase,
      position: position ?? this.position,
      reportedAt: clearReportedAt ? null : (reportedAt ?? this.reportedAt),
      pendingSeekPosition: clearPendingSeekPosition ? null : (pendingSeekPosition ?? this.pendingSeekPosition),
      duration: duration ?? this.duration,
      volume: clearVolume ? null : (volume ?? this.volume),
      error: clearError ? null : (error ?? this.error),
      errorDetails: (clearError || clearErrorDetails) ? null : (errorDetails ?? this.errorDetails),
      isConnected: isConnected ?? this.isConnected,
      terminalNotice: clearTerminalNotice ? null : (terminalNotice ?? this.terminalNotice),
      terminalNoticeSeq: terminalNoticeSeq ?? this.terminalNoticeSeq,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChromecastSessionState &&
          device == other.device &&
          recordingId == other.recordingId &&
          downloadId == other.downloadId &&
          phase == other.phase &&
          position == other.position &&
          reportedAt == other.reportedAt &&
          pendingSeekPosition == other.pendingSeekPosition &&
          duration == other.duration &&
          volume == other.volume &&
          error == other.error &&
          errorDetails == other.errorDetails &&
          isConnected == other.isConnected &&
          terminalNotice == other.terminalNotice &&
          terminalNoticeSeq == other.terminalNoticeSeq;

  @override
  int get hashCode => Object.hash(
        device,
        recordingId,
        downloadId,
        phase,
        position,
        reportedAt,
        pendingSeekPosition,
        duration,
        volume,
        error,
        errorDetails,
        isConnected,
        terminalNotice,
        terminalNoticeSeq,
      );
}
