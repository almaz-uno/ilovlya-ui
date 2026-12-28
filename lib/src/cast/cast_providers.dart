import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../api/api_riverpod.dart';
import '../api/recording_riverpod.dart';
import '../model/download.dart';
import '../model/recording_info.dart';
import '../settings/settings_provider.dart';
import '../utils/logger_provider.dart';
import 'cast_client.dart';
import 'cast_discovery.dart';
import 'cast_models.dart';
import 'cast_transport.dart';
import 'manual_devices_store.dart';

part 'cast_providers.g.dart';

/// How often the active Chromecast controller polls `GET_STATUS` while playing or buffering.
const Duration chromecastStatusPollInterval = Duration(seconds: 5);

/// Short follow-up delay for polling `GET_STATUS` while waiting for `BUFFERING` -> `PLAYING`.
const Duration chromecastQuickStatusCheckDelay = Duration(seconds: 1);

/// Minimum cooldown between consecutive foreground auto-reconnect attempts to prevent tight loops.
const Duration _foregroundReconnectCooldown = Duration(seconds: 5);

/// How long an optimistic seek override stays active before falling back to reported time.
const Duration chromecastPendingSeekTimeout = Duration(seconds: 3);

/// How long Chromecast may stay in `BUFFERING` after a `SEEK` before we transparently
/// reload the active media via `LOAD(currentTime: target)`.
///
/// Works around a Chrome 90 / `CrKey/1.56` `FFmpegDemuxer` bug where seeking backwards in
/// progressive fragmented MP4 (`fMP4`) leaves audio and video tracks on different fragments
/// and deadlocks in `BUFFERING`.
const Duration chromecastSeekStallTimeout = Duration(seconds: 10);

/// Merged list of discovered and manually saved Chromecasts for the picker UI.
class ChromecastDevicesView {
  const ChromecastDevicesView({
    this.devices = const [],
    this.isScanning = false,
    this.discoveryError,
  });

  final List<ChromecastDevice> devices;
  final bool isScanning;
  final Object? discoveryError;
}

/// Whether direct Chromecast casting is supported on this platform (overridable in tests).
@riverpod
bool castSupported(Ref ref) => isChromecastSupported;

/// Platform transport connector (overridable in unit/widget tests).
@Riverpod(keepAlive: true)
CastTransportConnector castTransportConnector(Ref ref) => connectCastTransport;

/// Platform mDNS discovery source (overridable in unit/widget tests).
@riverpod
CastDiscoverySource castDiscoverySource(Ref ref) => createCastDiscoverySource();

/// Persistent store for manually added Chromecast endpoints.
@riverpod
ManualChromecastDevicesStore manualChromecastDevicesStore(Ref ref) => const ManualChromecastDevicesStore();

/// Clock function used for playback interpolation and timestamps (overridable in tests).
@Riverpod(keepAlive: true)
DateTime Function() castClock(Ref ref) => DateTime.now;

/// Polling period for `MEDIA_STATUS` while playing (overridable in tests).
@Riverpod(keepAlive: true)
Duration castPollInterval(Ref ref) => chromecastStatusPollInterval;

/// Stall timeout before recovering a `SEEK` stuck in `BUFFERING` via `LOAD` (overridable in tests).
final castSeekStallTimeoutProvider = Provider<Duration>((ref) => chromecastSeekStallTimeout);

/// Managed list of user-entered Chromecast endpoints stored in `SharedPreferences`.
@riverpod
class ManualChromecastDevices extends _$ManualChromecastDevices {
  @override
  Future<List<ManualChromecastEndpoint>> build() {
    return ref.read(manualChromecastDevicesStoreProvider).load();
  }

  Future<ManualChromecastEndpoint> addEndpoint({
    required String host,
    int port = defaultChromecastPort,
    String name = '',
  }) async {
    final endpoint = ManualChromecastEndpoint(
      host: host.trim(),
      port: port,
      name: name.trim(),
    );
    final updated = await ref.read(manualChromecastDevicesStoreProvider).add(endpoint);
    if (ref.mounted) {
      state = AsyncData(updated);
    }
    return endpoint;
  }

  Future<void> removeEndpoint(String host, int port) async {
    final updated = await ref.read(manualChromecastDevicesStoreProvider).remove(host, port);
    if (ref.mounted) {
      state = AsyncData(updated);
    }
  }
}

/// Pure auto-dispose mDNS discovery stream.
///
/// Kept independent of [manualChromecastDevicesProvider] so adding or deleting a manual
/// endpoint never restarts the underlying mDNS browser.
@riverpod
Stream<CastDiscoverySnapshot> chromecastDiscovery(Ref ref) {
  return ref.watch(castDiscoverySourceProvider).discover();
}

/// Derived view merging live mDNS discoveries with manually saved endpoints.
///
/// Deduplicates by `id` / normalized endpoint key (`host:port` or `[ipv6]:port`). When a
/// manual endpoint matches a discovered device's endpoint key, it is merged onto the
/// discovered entry (`isManual: true`) rather than listed twice.
@riverpod
ChromecastDevicesView chromecastDevices(Ref ref) {
  final discoveryAsync = ref.watch(chromecastDiscoveryProvider);
  final manualAsync = ref.watch(manualChromecastDevicesProvider);

  final snapshot = discoveryAsync.value;
  final discovered = snapshot?.devices ?? const <ChromecastDevice>[];
  final manuals = manualAsync.value ?? const <ManualChromecastEndpoint>[];

  final manualByKey = <String, ManualChromecastEndpoint>{
    for (final m in manuals) m.endpointKey: m,
  };

  final merged = <ChromecastDevice>[];
  final usedKeys = <String>{};

  for (final d in discovered) {
    final key = d.endpointKey;
    if (!usedKeys.add(key)) {
      continue;
    }
    final matchingManual = manualByKey[key];
    merged.add(matchingManual != null ? d.copyWith(isManual: true) : d);
  }

  for (final m in manuals) {
    if (usedKeys.add(m.endpointKey)) {
      merged.add(m.toDevice());
    }
  }

  merged.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  return ChromecastDevicesView(
    devices: merged,
    isScanning: discoveryAsync.isLoading || (snapshot?.isScanning ?? false),
    discoveryError: snapshot?.error ?? (discoveryAsync.hasError ? discoveryAsync.error : null),
  );
}

/// Global Chromecast session controller surviving navigation across screens.
@Riverpod(keepAlive: true)
class ChromecastSession extends _$ChromecastSession {
  CastClient? _client;
  StreamSubscription<CastClientEvent>? _eventSub;
  AppLifecycleListener? _lifecycleListener;
  Timer? _pollTimer;
  Timer? _quickStatusTimer;
  Timer? _pendingSeekTimer;
  Timer? _seekStallTimer;

  RecordingInfo? _activeRecording;
  Download? _activeDownload;
  bool _hasConfirmedPlayback = false;
  bool _isBackgrounded = false;
  bool _needsReconnectOnResume = false;
  bool _reconnecting = false;
  Duration? _pendingSeekStallTarget;
  bool _seekWasPaused = false;
  bool _seekStallRecoveryAttempted = false;
  DateTime? _lastForegroundReconnectAt;
  int? _lastWrittenSec;
  String? _lastWrittenRecordingId;
  int _operationSeq = 0;

  @override
  ChromecastSessionState build() {
    try {
      _lifecycleListener = AppLifecycleListener(
        onPause: () => unawaited(handleAppLifecycleState(AppLifecycleState.paused)),
        onHide: () => unawaited(handleAppLifecycleState(AppLifecycleState.hidden)),
        onResume: () => unawaited(handleAppLifecycleState(AppLifecycleState.resumed)),
      );
    } catch (_) {
      // Pure unit tests without an initialized WidgetsBinding skip OS lifecycle binding.
    }
    ref.onDispose(() {
      _lifecycleListener?.dispose();
      _lifecycleListener = null;
      unawaited(_disposeClient(stopApp: false));
    });
    return const ChromecastSessionState();
  }

  /// Handles OS foreground/background transitions so sleeping the phone does not
  /// tear down an active Chromecast session with a spurious `connectionLost` notice.
  @visibleForTesting
  Future<void> handleAppLifecycleState(AppLifecycleState lifecycleState) async {
    if (!ref.mounted) {
      return;
    }

    switch (lifecycleState) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        if (_isBackgrounded) {
          return;
        }
        _isBackgrounded = true;
        _stopPolling();
        _cancelQuickStatusCheck();
        _cancelSeekStallTimer();
        _client?.pauseHeartbeat();
        if (state.isConnected) {
          unawaited(_flushCurrentPosition(finished: false));
        }

      case AppLifecycleState.resumed:
        final wasBackgrounded = _isBackgrounded;
        _isBackgrounded = false;
        if (!state.isConnected || state.device == null) {
          _needsReconnectOnResume = false;
          return;
        }

        final client = _client;
        if (_needsReconnectOnResume || client == null || client.isClosed) {
          _needsReconnectOnResume = false;
          await _reconnectAndRejoin(isResume: true);
          return;
        }

        if (wasBackgrounded) {
          client.resumeHeartbeat();
        }
        try {
          await client.requestMediaStatus();
        } catch (e, st) {
          AppLoggers.cast.d('Chromecast resume probe failed; reconnecting', error: e, stackTrace: st);
          if (ref.mounted && state.isConnected) {
            await _reconnectAndRejoin(isResume: true);
          }
          return;
        }

        if (ref.mounted && state.isConnected && _shouldPollPhase(state.phase)) {
          _startPolling();
          if (state.phase == CastPlaybackPhase.buffering || state.phase == CastPlaybackPhase.loading) {
            _scheduleQuickStatusCheck();
          }
        }

      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Connects (or reuses the existing connection to [device]) and casts [recording]/[download].
  Future<void> castRecording({
    required ChromecastDevice device,
    required RecordingInfo recording,
    required Download download,
    required Duration startPosition,
  }) async {
    final opId = ++_operationSeq;
    _cancelSeekStallTimer();
    _seekStallRecoveryAttempted = false;
    _needsReconnectOnResume = false;
    _lastForegroundReconnectAt = null;
    final clock = ref.read(castClockProvider);

    // Flush progress of any previous recording before switching.
    if (state.isConnected && state.recordingId != null && state.recordingId != recording.id) {
      await _flushCurrentPosition(finished: false);
    }

    final initialStart = _normalizeStartPosition(startPosition, recording.duration);
    final reuseExisting = _client != null &&
        !_client!.isClosed &&
        state.isConnected &&
        state.device?.endpointKey == device.endpointKey;

    if (!reuseExisting) {
      await _disposeClient(stopApp: false);
      if (!ref.mounted || _operationSeq != opId) return;

      state = ChromecastSessionState(
        device: device,
        recordingId: recording.id,
        downloadId: download.id,
        phase: CastPlaybackPhase.connecting,
        position: initialStart,
        reportedAt: clock(),
        duration: Duration(seconds: recording.duration),
        isConnected: true,
        terminalNoticeSeq: state.terminalNoticeSeq,
      );

      final CastTransport transport;
      try {
        final connect = ref.read(castTransportConnectorProvider);
        transport = await connect(device.host, device.port, timeout: defaultCastConnectTimeout);
      } catch (e, st) {
        AppLoggers.cast.w('Failed to connect to Chromecast ${device.endpointKey}', error: e, stackTrace: st);
        if (!ref.mounted || _operationSeq != opId) return;
        _setDisconnectedWithNotice(CastErrorKind.connectionFailed);
        return;
      }

      if (!ref.mounted || _operationSeq != opId) {
        await transport.close();
        return;
      }

      final client = CastClient(transport: transport, clock: clock);
      _client = client;
      _eventSub = client.events.listen((event) {
        if (!identical(_client, client)) {
          return;
        }
        _onClientEvent(event);
      });

      try {
        await client.connect(timeout: defaultCastConnectTimeout);
      } catch (e, st) {
        AppLoggers.cast.w('Cast v2 handshake failed for ${device.endpointKey}', error: e, stackTrace: st);
        await _disposeClient(stopApp: false);
        if (!ref.mounted || _operationSeq != opId) return;
        _setDisconnectedWithNotice(CastErrorKind.connectionFailed);
        return;
      }

      if (!ref.mounted || _operationSeq != opId) return;
      state = state.copyWith(
        phase: CastPlaybackPhase.launching,
        volume: client.volume,
        clearError: true,
      );

      try {
        await client.ensureDefaultReceiver();
      } catch (e, st) {
        AppLoggers.cast.w('Failed to launch Default Media Receiver on ${device.endpointKey}', error: e, stackTrace: st);
        await _disposeClient(stopApp: false);
        if (!ref.mounted || _operationSeq != opId) return;
        _setDisconnectedWithNotice(CastErrorKind.launchFailed);
        return;
      }
    } else {
      state = state.copyWith(
        device: device,
        recordingId: recording.id,
        downloadId: download.id,
        phase: CastPlaybackPhase.loading,
        position: initialStart,
        reportedAt: clock(),
        clearPendingSeekPosition: true,
        duration: Duration(seconds: recording.duration),
        clearError: true,
        isConnected: true,
      );
    }

    if (!ref.mounted || _operationSeq != opId) return;

    _activeRecording = recording;
    _activeDownload = download;
    _hasConfirmedPlayback = false;
    _lastWrittenRecordingId = recording.id;
    _lastWrittenSec = initialStart.inSeconds;

    state = state.copyWith(
      phase: CastPlaybackPhase.loading,
      recordingId: recording.id,
      downloadId: download.id,
      position: initialStart,
      reportedAt: clock(),
      clearPendingSeekPosition: true,
      duration: Duration(seconds: recording.duration),
      volume: _client?.volume ?? state.volume,
      clearError: true,
      isConnected: true,
    );

    try {
      await _client!.load(
        contentUrl: download.url,
        contentType: mimeTypeForDownload(download),
        title: recording.title,
        subtitle: recording.uploader,
        thumbnailUrl: recording.thumbnailUrl,
        currentTime: initialStart.inSeconds.toDouble(),
      );
      if (ref.mounted &&
          _operationSeq == opId &&
          !_isBackgrounded &&
          (state.phase == CastPlaybackPhase.loading || state.phase == CastPlaybackPhase.buffering)) {
        _startPolling();
        _scheduleQuickStatusCheck();
      }
    } catch (e, st) {
      AppLoggers.cast.w('Chromecast LOAD failed for ${recording.id}', error: e, stackTrace: st);
      if (!ref.mounted || _operationSeq != opId) return;
      _stopPolling();
      _cancelQuickStatusCheck();
      if (state.isConnected && state.error == null) {
        state = state.copyWith(
          phase: CastPlaybackPhase.error,
          error: CastErrorKind.playbackFailed,
          errorDetails: _formatCastException(e),
          clearPendingSeekPosition: true,
        );
      }
    }
  }

  /// Toggles play/pause, or reloads the bound recording when the receiver is idle (e.g. after FINISHED).
  Future<void> togglePlayPause() async {
    final client = _client;
    if (client == null || client.isClosed || !state.isConnected) {
      return;
    }
    if (state.phase == CastPlaybackPhase.playing) {
      await pause();
    } else if (state.phase == CastPlaybackPhase.buffering) {
      if (client.mediaSessionId != null) {
        await pause();
      }
      await _safeRequestMediaStatus(client);
    } else if (state.phase == CastPlaybackPhase.paused) {
      await play();
    } else if (state.phase == CastPlaybackPhase.idle && _activeRecording != null && _activeDownload != null && state.device != null) {
      final start = state.pendingSeekPosition ?? Duration.zero;
      await castRecording(
        device: state.device!,
        recording: _activeRecording!,
        download: _activeDownload!,
        startPosition: start,
      );
    }
  }

  Future<void> play() async {
    final client = _client;
    if (client == null || client.isClosed || client.mediaSessionId == null) {
      return;
    }
    try {
      await client.play();
    } catch (e, st) {
      AppLoggers.cast.w('Chromecast PLAY failed', error: e, stackTrace: st);
    }
  }

  Future<void> pause() async {
    final client = _client;
    if (client == null || client.isClosed || client.mediaSessionId == null) {
      return;
    }
    try {
      await client.pause();
    } catch (e, st) {
      AppLoggers.cast.w('Chromecast PAUSE failed', error: e, stackTrace: st);
    }
  }

  /// Seeks to [target], setting an optimistic position inside state so UI updates immediately.
  Future<void> seek(Duration target) async {
    final client = _client;
    if (client == null || client.isClosed || !state.isConnected) {
      return;
    }
    if (state.phase == CastPlaybackPhase.connecting ||
        state.phase == CastPlaybackPhase.launching ||
        state.phase == CastPlaybackPhase.loading ||
        state.phase == CastPlaybackPhase.error) {
      return;
    }

    var clamped = target.isNegative ? Duration.zero : target;
    final cap = state.duration;
    if (cap > Duration.zero && clamped > cap) {
      clamped = cap;
    }

    if (client.mediaSessionId == null) {
      if (state.phase == CastPlaybackPhase.idle && _activeRecording != null && _activeDownload != null && state.device != null) {
        await castRecording(
          device: state.device!,
          recording: _activeRecording!,
          download: _activeDownload!,
          startPosition: clamped,
        );
      }
      return;
    }

    if (state.phase != CastPlaybackPhase.buffering) {
      _seekWasPaused = state.phase == CastPlaybackPhase.paused;
    }
    _seekStallRecoveryAttempted = false;

    final clock = ref.read(castClockProvider);
    state = state.copyWith(
      pendingSeekPosition: clamped,
      position: clamped,
      reportedAt: clock(),
    );
    _armPendingSeekTimer();
    _armSeekStallTimer(clamped);

    try {
      await client.seek(clamped.inSeconds.toDouble());
      if (_hasConfirmedPlayback) {
        await _writePositionForActive(clamped, finished: false, force: true);
      }
    } catch (e, st) {
      AppLoggers.cast.w('Chromecast SEEK failed', error: e, stackTrace: st);
      _cancelSeekStallTimer();
      if (ref.mounted) {
        state = state.copyWith(clearPendingSeekPosition: true);
      }
    }
  }

  Future<void> setVolume(double level) async {
    final client = _client;
    if (client == null || client.isClosed || !state.isConnected) {
      return;
    }
    final clamped = (level.clamp(0.0, 1.0) * 100).round() / 100.0;
    final currentVol = state.volume;
    if (currentVol != null) {
      state = state.copyWith(
        volume: currentVol.copyWith(
          level: clamped,
          muted: clamped > 0 ? false : currentVol.muted,
        ),
      );
    }
    try {
      await client.setVolume(level: clamped);
    } catch (e, st) {
      AppLoggers.cast.w('Chromecast SET_VOLUME failed', error: e, stackTrace: st);
    }
  }

  Future<void> toggleMute() async {
    final client = _client;
    final currentVol = state.volume;
    if (client == null || client.isClosed || !state.isConnected || currentVol == null) {
      return;
    }
    final nextMuted = !currentVol.muted;
    state = state.copyWith(volume: currentVol.copyWith(muted: nextMuted));
    try {
      await client.setVolume(muted: nextMuted);
    } catch (e, st) {
      AppLoggers.cast.w('Chromecast mute toggle failed', error: e, stackTrace: st);
    }
  }

  /// Stops media playback on the Chromecast while keeping the receiver connected and idle.
  ///
  /// Clears `recordingId` and `downloadId` so `MediaDetailsView` returns cleanly to local
  /// control at the returned final position.
  Future<Duration?> stopCasting() async {
    _stopPolling();
    _cancelQuickStatusCheck();
    _cancelSeekStallTimer();
    _pendingSeekTimer?.cancel();
    _pendingSeekTimer = null;
    _needsReconnectOnResume = false;

    final last = await _flushCurrentPosition(finished: false);
    final client = _client;
    if (client != null && !client.isClosed) {
      try {
        await client.stopMedia();
      } catch (e, st) {
        AppLoggers.cast.w('Chromecast STOP media failed', error: e, stackTrace: st);
      }
    }

    _activeRecording = null;
    _activeDownload = null;
    _hasConfirmedPlayback = false;
    _lastWrittenSec = null;
    _lastWrittenRecordingId = null;

    if (ref.mounted && state.isConnected) {
      state = state.copyWith(
        clearRecordingId: true,
        clearDownloadId: true,
        phase: CastPlaybackPhase.idle,
        position: Duration.zero,
        clearReportedAt: true,
        clearPendingSeekPosition: true,
        duration: Duration.zero,
        clearError: true,
      );
    }
    return last;
  }

  /// Stops the receiver application (returning the TV to Backdrop) and closes the TLS socket.
  Future<Duration?> disconnect() async {
    ++_operationSeq;
    _stopPolling();
    _cancelQuickStatusCheck();
    _cancelSeekStallTimer();
    _pendingSeekTimer?.cancel();
    _pendingSeekTimer = null;
    _needsReconnectOnResume = false;
    _lastForegroundReconnectAt = null;

    final last = await _flushCurrentPosition(finished: false);
    await _disposeClient(stopApp: true);

    _activeRecording = null;
    _activeDownload = null;
    _hasConfirmedPlayback = false;
    _lastWrittenSec = null;
    _lastWrittenRecordingId = null;

    if (ref.mounted) {
      state = ChromecastSessionState(terminalNoticeSeq: state.terminalNoticeSeq);
    }
    return last;
  }

  void clearTerminalNotice() {
    if (ref.mounted && state.terminalNotice != null) {
      state = state.copyWith(clearTerminalNotice: true);
    }
  }

  void _onClientEvent(CastClientEvent event) {
    if (!ref.mounted) {
      return;
    }

    switch (event) {
      case CastReceiverStatusEvent(:final volume):
        if (volume != null) {
          state = state.copyWith(volume: volume);
        }

      case CastMediaStatusEvent(:final playerState, :final currentTime, :final duration, :final idleReason):
        _pendingSeekTimer?.cancel();
        _pendingSeekTimer = null;
        final clock = ref.read(castClockProvider);
        final reportedPos = Duration(seconds: currentTime.round().clamp(0, 1 << 30));
        final reportedDur = duration > 0 ? Duration(seconds: duration.round()) : state.duration;

        switch (playerState) {
          case 'PLAYING':
            _hasConfirmedPlayback = true;
            _cancelQuickStatusCheck();
            _cancelSeekStallTimer();
            _seekStallRecoveryAttempted = false;
            state = state.copyWith(
              phase: CastPlaybackPhase.playing,
              position: reportedPos,
              reportedAt: clock(),
              clearPendingSeekPosition: true,
              duration: reportedDur,
              clearError: true,
            );
            if (!_isBackgrounded) {
              _startPolling();
            }
            unawaited(_writePositionForActive(reportedPos, finished: false, force: false));

          case 'PAUSED':
            _hasConfirmedPlayback = true;
            _stopPolling();
            _cancelQuickStatusCheck();
            _cancelSeekStallTimer();
            _seekStallRecoveryAttempted = false;
            state = state.copyWith(
              phase: CastPlaybackPhase.paused,
              position: reportedPos,
              reportedAt: clock(),
              clearPendingSeekPosition: true,
              duration: reportedDur,
              clearError: true,
            );
            unawaited(_writePositionForActive(reportedPos, finished: false, force: true));

          case 'BUFFERING':
            // Do not mark confirmed playback or interpolate while buffering,
            // but keep polling GET_STATUS so we never miss the transition to PLAYING.
            state = state.copyWith(
              phase: CastPlaybackPhase.buffering,
              position: _hasConfirmedPlayback ? reportedPos : state.position,
              reportedAt: clock(),
              clearPendingSeekPosition: true,
              duration: reportedDur,
              clearError: true,
            );
            if (!_isBackgrounded) {
              _startPolling();
              _scheduleQuickStatusCheck();
            }

          default: // IDLE
            _stopPolling();
            _cancelQuickStatusCheck();
            _cancelSeekStallTimer();
            if (idleReason == 'FINISHED') {
              final finalPos = reportedDur > Duration.zero ? reportedDur : state.interpolatedPosition(clock());
              final autoViewed = ref.read(settingsProvider).value?.autoViewed ?? false;
              state = state.copyWith(
                phase: CastPlaybackPhase.idle,
                position: finalPos,
                reportedAt: clock(),
                clearPendingSeekPosition: true,
                duration: reportedDur,
                clearError: true,
              );
              unawaited(_writePositionForActive(finalPos, finished: autoViewed, force: true));
            } else {
              state = state.copyWith(
                phase: CastPlaybackPhase.idle,
                position: _hasConfirmedPlayback ? reportedPos : state.position,
                reportedAt: clock(),
                clearPendingSeekPosition: true,
                duration: reportedDur,
              );
            }
        }

      case CastMediaErrorEvent(:final kind, :final reason):
        _stopPolling();
        _cancelQuickStatusCheck();
        _cancelSeekStallTimer();
        _pendingSeekTimer?.cancel();
        _pendingSeekTimer = null;
        state = state.copyWith(
          phase: CastPlaybackPhase.error,
          error: kind,
          errorDetails: reason,
          clearPendingSeekPosition: true,
        );

      case CastDisconnectedEvent(:final error):
        _stopPolling();
        _cancelQuickStatusCheck();
        _cancelSeekStallTimer();
        _pendingSeekTimer?.cancel();
        _pendingSeekTimer = null;
        if (error != null) {
          if (error == CastErrorKind.connectionLost && state.isConnected && state.device != null) {
            if (_isBackgrounded) {
              // The OS likely suspended our TLS socket while the TV keeps playing.
              // Keep the session bound and transparently rejoin on AppLifecycleState.resumed.
              unawaited(_flushCurrentPosition(finished: false));
              _detachClientReferences();
              _needsReconnectOnResume = true;
              return;
            }
            if (_reconnecting) {
              return;
            }
            final clock = ref.read(castClockProvider);
            final lastAttempt = _lastForegroundReconnectAt;
            final cooldownElapsed =
                lastAttempt == null || clock().difference(lastAttempt) >= _foregroundReconnectCooldown;
            if (cooldownElapsed) {
              _lastForegroundReconnectAt = clock();
              _detachClientReferences();
              unawaited(_reconnectAndRejoin(isResume: false));
              return;
            }
          }
          unawaited(_flushCurrentPosition(finished: false));
          _detachClientReferences();
          _clearActiveMedia();
          _setDisconnectedWithNotice(error);
        }
    }
  }

  Future<void> _reconnectAndRejoin({required bool isResume}) async {
    if (_reconnecting || !ref.mounted) {
      return;
    }
    final device = state.device;
    if (!state.isConnected || device == null) {
      return;
    }

    _reconnecting = true;
    final opId = ++_operationSeq;
    final clock = ref.read(castClockProvider);

    try {
      await _disposeClient(stopApp: false);
      if (!ref.mounted || _operationSeq != opId || !state.isConnected) {
        return;
      }

      final CastTransport transport;
      try {
        final connect = ref.read(castTransportConnectorProvider);
        transport = await connect(device.host, device.port, timeout: defaultCastConnectTimeout);
      } catch (e, st) {
        AppLoggers.cast.w('Chromecast reconnect transport failed for ${device.endpointKey}', error: e, stackTrace: st);
        if (!ref.mounted || _operationSeq != opId) return;
        if (_isBackgrounded) {
          _needsReconnectOnResume = true;
          return;
        }
        await _flushCurrentPosition(finished: false);
        _clearActiveMedia();
        _setDisconnectedWithNotice(CastErrorKind.connectionLost);
        return;
      }

      if (!ref.mounted || _operationSeq != opId) {
        await transport.close();
        return;
      }

      final client = CastClient(transport: transport, clock: clock);
      _client = client;
      _eventSub = client.events.listen((event) {
        if (!identical(_client, client)) {
          return;
        }
        _onClientEvent(event);
      });

      try {
        await client.connect(timeout: defaultCastConnectTimeout);
      } catch (e, st) {
        AppLoggers.cast.w('Chromecast reconnect handshake failed for ${device.endpointKey}', error: e, stackTrace: st);
        await _disposeClient(stopApp: false);
        if (!ref.mounted || _operationSeq != opId) return;
        if (_isBackgrounded) {
          _needsReconnectOnResume = true;
          return;
        }
        await _flushCurrentPosition(finished: false);
        _clearActiveMedia();
        _setDisconnectedWithNotice(CastErrorKind.connectionLost);
        return;
      }

      if (!ref.mounted || _operationSeq != opId) {
        return;
      }

      if (client.volume != null) {
        state = state.copyWith(volume: client.volume, clearError: true);
      }

      if (!client.hasRunningDefaultReceiver) {
        final hadActivePlayback = _activeRecording != null && state.phase != CastPlaybackPhase.idle;
        await _flushCurrentPosition(finished: false);
        await _disposeClient(stopApp: false);
        if (!ref.mounted || _operationSeq != opId) return;
        _clearActiveMedia();
        if (hadActivePlayback) {
          _setDisconnectedWithNotice(CastErrorKind.takenOver);
        } else {
          state = ChromecastSessionState(terminalNoticeSeq: state.terminalNoticeSeq);
        }
        return;
      }

      try {
        final joined = await client.joinDefaultReceiverIfRunning(
          expectedContentUrl: _activeDownload?.url,
        );
        if (!joined) {
          final hadActivePlayback = _activeRecording != null && state.phase != CastPlaybackPhase.idle;
          await _flushCurrentPosition(finished: false);
          await _disposeClient(stopApp: false);
          if (!ref.mounted || _operationSeq != opId) return;
          _clearActiveMedia();
          if (hadActivePlayback) {
            _setDisconnectedWithNotice(CastErrorKind.takenOver);
          } else {
            state = ChromecastSessionState(terminalNoticeSeq: state.terminalNoticeSeq);
          }
          return;
        }
      } catch (e, st) {
        AppLoggers.cast.w('Chromecast rejoin failed for ${device.endpointKey}', error: e, stackTrace: st);
        await _disposeClient(stopApp: false);
        if (!ref.mounted || _operationSeq != opId) return;
        if (_isBackgrounded) {
          _needsReconnectOnResume = true;
          return;
        }
        await _flushCurrentPosition(finished: false);
        _clearActiveMedia();
        _setDisconnectedWithNotice(CastErrorKind.connectionLost);
        return;
      }

      if (!ref.mounted || _operationSeq != opId || !state.isConnected) {
        return;
      }

      if (_isBackgrounded) {
        client.pauseHeartbeat();
        return;
      }

      if (isResume) {
        _lastForegroundReconnectAt = null;
      }
      if (_shouldPollPhase(state.phase)) {
        _startPolling();
        if (state.phase == CastPlaybackPhase.buffering || state.phase == CastPlaybackPhase.loading) {
          _scheduleQuickStatusCheck();
        }
      }
    } finally {
      _reconnecting = false;
    }
  }

  void _detachClientReferences() {
    final sub = _eventSub;
    _eventSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    _client?.cancelTimers();
    _client = null;
  }

  void _clearActiveMedia() {
    _activeRecording = null;
    _activeDownload = null;
    _hasConfirmedPlayback = false;
    _needsReconnectOnResume = false;
    _lastWrittenSec = null;
    _lastWrittenRecordingId = null;
  }

  Future<void> _safeRequestMediaStatus(CastClient client) async {
    try {
      await client.requestMediaStatus();
    } catch (e, st) {
      AppLoggers.cast.d('Chromecast GET_STATUS failed', error: e, stackTrace: st);
    }
  }

  void _setDisconnectedWithNotice(CastErrorKind notice) {
    state = ChromecastSessionState(
      terminalNotice: notice,
      terminalNoticeSeq: state.terminalNoticeSeq + 1,
    );
  }

  bool _shouldPollPhase(CastPlaybackPhase phase) {
    return phase == CastPlaybackPhase.playing ||
        phase == CastPlaybackPhase.buffering ||
        phase == CastPlaybackPhase.loading;
  }

  void _startPolling() {
    if (_pollTimer != null) {
      return;
    }
    final period = ref.read(castPollIntervalProvider);
    _pollTimer = Timer.periodic(period, (_) {
      final client = _client;
      if (!ref.mounted ||
          _isBackgrounded ||
          client == null ||
          client.isClosed ||
          !_shouldPollPhase(state.phase)) {
        _stopPolling();
        return;
      }
      unawaited(_safeRequestMediaStatus(client));
    });
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _scheduleQuickStatusCheck() {
    if (_quickStatusTimer != null) {
      return;
    }
    final period = ref.read(castPollIntervalProvider);
    final delay = period < chromecastQuickStatusCheckDelay ? period : chromecastQuickStatusCheckDelay;
    _quickStatusTimer = Timer(delay, () {
      _quickStatusTimer = null;
      final client = _client;
      if (!ref.mounted || _isBackgrounded || client == null || client.isClosed) {
        return;
      }
      if (state.phase != CastPlaybackPhase.buffering && state.phase != CastPlaybackPhase.loading) {
        return;
      }
      unawaited(_safeRequestMediaStatus(client));
    });
  }

  void _cancelQuickStatusCheck() {
    _quickStatusTimer?.cancel();
    _quickStatusTimer = null;
  }

  void _armPendingSeekTimer() {
    _pendingSeekTimer?.cancel();
    _pendingSeekTimer = Timer(chromecastPendingSeekTimeout, () {
      if (ref.mounted && state.pendingSeekPosition != null) {
        state = state.copyWith(clearPendingSeekPosition: true);
      }
    });
  }

  void _armSeekStallTimer(Duration target) {
    _seekStallTimer?.cancel();
    _pendingSeekStallTarget = target;
    final timeout = ref.read(castSeekStallTimeoutProvider);
    _seekStallTimer = Timer(timeout, () {
      _seekStallTimer = null;
      unawaited(_onSeekStallTimeout());
    });
  }

  void _cancelSeekStallTimer() {
    _seekStallTimer?.cancel();
    _seekStallTimer = null;
    _pendingSeekStallTarget = null;
  }

  Future<void> _onSeekStallTimeout() async {
    if (!ref.mounted || _isBackgrounded || _reconnecting || !state.isConnected) {
      return;
    }
    if (state.phase != CastPlaybackPhase.buffering || _seekStallRecoveryAttempted) {
      return;
    }
    final client = _client;
    final recording = _activeRecording;
    final download = _activeDownload;
    if (client == null || client.isClosed || recording == null || download == null) {
      return;
    }

    final target = _pendingSeekStallTarget ?? state.position;
    _pendingSeekStallTarget = null;
    _seekStallRecoveryAttempted = true;
    final opId = ++_operationSeq;
    final clock = ref.read(castClockProvider);

    AppLoggers.cast.w(
      'Chromecast stuck in BUFFERING after SEEK to ${target.inSeconds}s for ${recording.id}; reloading via LOAD',
    );

    state = state.copyWith(
      phase: CastPlaybackPhase.loading,
      position: target,
      reportedAt: clock(),
      clearPendingSeekPosition: true,
      clearError: true,
    );

    try {
      await client.load(
        contentUrl: download.url,
        contentType: mimeTypeForDownload(download),
        title: recording.title,
        subtitle: recording.uploader,
        thumbnailUrl: recording.thumbnailUrl,
        currentTime: target.inSeconds.toDouble(),
        autoplay: !_seekWasPaused,
      );
      if (ref.mounted &&
          _operationSeq == opId &&
          !_isBackgrounded &&
          (state.phase == CastPlaybackPhase.loading || state.phase == CastPlaybackPhase.buffering)) {
        _startPolling();
        _scheduleQuickStatusCheck();
      }
    } catch (e, st) {
      AppLoggers.cast.w('Chromecast seek-stall LOAD recovery failed for ${recording.id}', error: e, stackTrace: st);
      if (!ref.mounted || _operationSeq != opId) return;
      _stopPolling();
      _cancelQuickStatusCheck();
      if (state.isConnected && state.error == null) {
        state = state.copyWith(
          phase: CastPlaybackPhase.error,
          error: CastErrorKind.playbackFailed,
          errorDetails: _formatCastException(e),
          clearPendingSeekPosition: true,
        );
      }
    }
  }

  Future<Duration?> _flushCurrentPosition({required bool finished}) async {
    final recId = state.recordingId;
    if (recId == null || !_hasConfirmedPlayback) {
      return null;
    }
    final clock = ref.read(castClockProvider);
    final pos = state.interpolatedPosition(clock());
    await _writePositionForActive(pos, finished: finished, force: true);
    return pos;
  }

  Future<void> _writePositionForActive(
    Duration position, {
    required bool finished,
    required bool force,
  }) async {
    final recId = state.recordingId;
    if (recId == null) {
      return;
    }
    if (!_hasConfirmedPlayback && !finished) {
      return;
    }

    final sec = position.inSeconds;
    if (!force && !finished && _lastWrittenRecordingId == recId && _lastWrittenSec == sec) {
      return;
    }
    _lastWrittenRecordingId = recId;
    _lastWrittenSec = sec;

    final container = ref.container;

    // Auto-dispose-safe server PUT /api/recordings/{id}/position first so it is not blocked by disk I/O.
    final provider = putPositionProvider(recId, position, finished);
    final keepAlive = container.listen(provider, (_, _) {});
    try {
      await container.read(provider.future);
    } catch (e, st) {
      AppLoggers.cast.w('Failed to persist Chromecast position ${sec}s for $recId', error: e, stackTrace: st);
    } finally {
      keepAlive.close();
    }

    if (!ref.mounted) {
      return;
    }

    // Best-effort local JSON cache update on native builds.
    try {
      final recProvider = recordingProvider(recId);
      final recSub = container.listen(recProvider, (_, _) {});
      try {
        await container.read(recProvider.notifier).putPosition(position, finished);
      } finally {
        recSub.close();
      }
    } catch (e, st) {
      AppLoggers.cast.d('Local cache position update skipped for $recId', error: e, stackTrace: st);
    }
  }

  Future<void> _disposeClient({required bool stopApp}) async {
    _stopPolling();
    _cancelQuickStatusCheck();
    _cancelSeekStallTimer();
    _pendingSeekTimer?.cancel();
    _pendingSeekTimer = null;
    final client = _client;
    _client = null;
    client?.cancelTimers();
    final sub = _eventSub;
    _eventSub = null;
    await sub?.cancel();
    if (client != null && !client.isClosed) {
      await client.disconnect(stopApp: stopApp);
    }
  }

  String _formatCastException(Object error) {
    var text = error.toString().trim();
    const prefix = 'Bad state: ';
    if (text.startsWith(prefix)) {
      text = text.substring(prefix.length).trim();
    }
    return text;
  }

  Duration _normalizeStartPosition(Duration position, int recordingDurationSec) {
    if (position.isNegative) {
      return Duration.zero;
    }
    if (recordingDurationSec > 0) {
      final maxDur = Duration(seconds: recordingDurationSec);
      if (position >= maxDur) {
        return Duration.zero;
      }
    }
    return position;
  }
}
