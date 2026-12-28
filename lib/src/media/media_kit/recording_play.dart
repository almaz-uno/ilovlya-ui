import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:async/async.dart';
import 'package:audio_video_progress_bar/audio_video_progress_bar.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'package:universal_platform/universal_platform.dart';

import '../../api/api_riverpod.dart';
import '../../api/local_download_task_riverpod.dart';
import '../../api/media_list_riverpod.dart';
import '../../api/progress_journal_riverpod.dart';
import '../../api/recording_riverpod.dart';
import '../../api/thumbnail_riverpod.dart';
import '../../localization/app_localizations.dart';
import '../../model/download.dart';
import '../../model/local_download.dart';
import '../../model/recording_info.dart';
import '../../playback_download/partial_source.dart';
import '../../playback_download/playback_downloads.dart';
import '../../settings/settings_provider.dart';
import '../../theme/media_player_theme.dart';
import '../../utils/logger_provider.dart';
import '../format.dart';
import '../local_download_progress.dart';
import '../intents.dart';
import '../../keyboard_shortcuts.dart';
import '../media_details.dart';
import '../media_list.dart';
import '../thumbnail_capture.dart';
import '../thumbnail_refresher.dart';
import 'audio_handler.dart';

String _formatDuration(Duration duration) {
  var positive = true;
  if (duration.isNegative) {
    positive = false;
    duration = -duration;
  }
  return (positive ? "" : "⏴⏴ ") + formatDuration(duration) + (positive ? " ⏵⏵" : "");
}

/// Key for the static thumbnail overlay drawn over the video surface when no video frames are active.
const recordingThumbnailOverlayKey = ValueKey('recording-thumbnail-overlay');

/// Whether [width] and [height] represent an active video frame (both strictly positive).
bool hasActiveVideoDimensions(int? width, int? height) => width != null && width > 0 && height != null && height > 0;

/// Whether the static thumbnail overlay should be drawn over the `<Video>` widget.
///
/// Hidden when server metadata already marks the download as containing video (`hasVideo == true`) or when the player
/// reports active video dimensions for the current media (for example during `in_progress` playback before `mediainfo`
/// populates `has_video`, or for direct `.mp4` URLs without codec metadata).
bool shouldShowThumbnailOverlay({
  required bool downloadHasVideo,
  required bool hasCurrentMediaVideoDimensions,
}) =>
    !downloadHasVideo && !hasCurrentMediaVideoDimensions;

class RecordingViewMediaKitHandler extends ConsumerStatefulWidget {
  final RecordingInfo recording;
  final Download download;
  final bool inFull;

  /// Where to read from instead of the download itself: the local endpoint of a playback download. `null` plays the
  /// local file or the server's URL, as before, and keeps the switch to a local file an explicit download completes.
  final Uri? source;

  @visibleForTesting
  final Player? playerOverride;

  @visibleForTesting
  final Future<void> Function(
    RecordingInfo recording,
    Download download,
    Uri thumbnailUrl, {
    bool useCaching,
    String? mediaDirectory,
    Uri? source,
  })? playRecordingOverride;

  @visibleForTesting
  final VoidCallback? onStopOverride;

  @visibleForTesting
  final WidgetBuilder? videoBuilderOverride;

  const RecordingViewMediaKitHandler({
    super.key,
    required this.recording,
    required this.download,
    this.inFull = false,
    this.source,
    this.playerOverride,
    this.playRecordingOverride,
    this.onStopOverride,
    this.videoBuilderOverride,
  });

  @override
  ConsumerState<RecordingViewMediaKitHandler> createState() => _RecordingViewMediaKitHandlerState();
}

const _positionSendPeriod = Duration(seconds: 1);

/// How long after an error libmpv reports while opening the source it is given to load regardless; libmpv retries a
/// connection on its own for a while.
const _openErrorGrace = Duration(seconds: 2);

/// How long the server of a playback download must have answered, after a return to the foreground, before a source
/// that has still not loaded is opened again.
const _openAfterResumeGrace = Duration(seconds: 10);

/// Positions written per recording, by any player: a position kept for a server that is away gives way to a newer one.
final _positionWrites = <String, int>{};

class _RecordingViewMediaKitHandlerState extends ConsumerState<RecordingViewMediaKitHandler> {
  // String get url => widget.download.url;
  Player get _player => widget.playerOverride ?? MKPlayerHandler.player;
  // Shared, app-lifetime controller (see MKPlayerHandler.videoController):
  // avoids per-open video-output creation/teardown that froze the return.
  VideoController get _controller => MKPlayerHandler.videoController;
  StreamSubscription? _durationSubs;
  StreamSubscription? _volumeSubs;
  StreamSubscription? _completedSubs;
  StreamSubscription? _positionSendSubs;
  StreamSubscription? _uiUpdateSubs;
  StreamSubscription? _playingSubs;
  ThumbnailRefresher? _thumbnails;
  final _thumbnailSubs = <StreamSubscription>[];
  Duration _rewinding = Duration.zero;
  Timer? _rewindTimer;
  bool _hasAttemptedSwitch = false; // Flag to prevent multiple switch attempts
  bool _isFirstDurationEvent = true; // Flag to auto-play only on first duration event
  bool _mediaOpened = false; // Guards against stale video dimensions from a previous recording on the shared Player
  bool _wasPlaying = false;
  bool _deactivated = false;
  bool _interrupted = false; // The stream ended before the recording did; reopening at the position
  int _reopenAttempts = 0;
  Timer? _reopenRetry;
  StreamSubscription? _errorSubs;
  AppLifecycleListener? _lifecycle;
  Timer? _openCheck;
  bool _watchingOpen = false; // Back in the foreground with nothing loaded; see _watchOpen
  DateTime? _answeringSince;

  bool get _hasCurrentMediaVideoDimensions => _mediaOpened && hasActiveVideoDimensions(_player.state.width, _player.state.height);

  Future<void> _playRecording(
    RecordingInfo recording,
    Download download,
    Uri thumbnailUrl, {
    bool useCaching = false,
    String? mediaDirectory,
    Uri? source,
  }) {
    final override = widget.playRecordingOverride;
    if (override != null) {
      return override(
        recording,
        download,
        thumbnailUrl,
        useCaching: useCaching,
        mediaDirectory: mediaDirectory,
        source: source,
      );
    }
    return MKPlayerHandler.handler.playRecording(
      recording,
      download,
      thumbnailUrl,
      useCaching: useCaching,
      mediaDirectory: mediaDirectory,
      source: source,
    );
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _deactivated) return;
      _init();
    });
  }

  void _init() async {
    final thumbnailUrl = UniversalPlatform.isWeb ? Uri.parse(widget.recording.thumbnailUrl) : (await ref.read(thumbnailDataProvider(widget.recording.thumbnailUrl).notifier).getThumbnailUri());
    if (!mounted || _deactivated) return;

    final settings = ref.read(settingsProvider).requireValue;
    final useCaching = settings.downloadWhilePlaying;
    final mediaDirectory = settings.mediaStorageDirectory;

    // Combine multiple UI-updating streams into one to avoid excessive setState calls.
    // Subscribed before opening media so early video dimension updates are never missed.
    _uiUpdateSubs = StreamGroup.merge([
      _player.stream.buffering,
      _player.stream.buffer,
      _player.stream.playing,
      _player.stream.videoParams,
      _player.stream.width,
      _player.stream.height,
      _player.stream.position,
    ]).listen((event) {
      if (!mounted) return;
      setState(() {});
    });

    final openFuture = _playRecording(
      widget.recording,
      widget.download,
      thumbnailUrl,
      useCaching: useCaching,
      mediaDirectory: mediaDirectory,
      source: widget.source,
    );
    unawaited(openFuture.then((_) {
      if (!mounted || _deactivated) return;
      setState(() {
        _mediaOpened = true;
      });
    }, onError: (Object e, StackTrace s) {
      AppLoggers.player.w('Opening ${widget.recording.id} failed', error: e, stackTrace: s);
    }));

    if (UniversalPlatform.isDesktop || UniversalPlatform.isWeb) {
      await _player.setVolume(ref.read(settingsProvider).requireValue.volume);
      if (!mounted || _deactivated) return;
    }

    _durationSubs = _player.stream.duration.listen((event) {
      if (!mounted) return;
      if (_interrupted && event > Duration.zero) {
        // The reopened source has loaded; play continues from the position the seek below restores.
        _interrupted = false;
        _reopenRetry?.cancel();
      }
      _seek(Duration(seconds: widget.recording.position));
      // Auto-play only on first duration event (initial load)
      if (_isFirstDurationEvent) {
        _player.play();
        _isFirstDurationEvent = false;
      }
      _player.setRate(ref.read(settingsProvider.select((s) => s.value?.playerSpeed)) ?? 1.0);
    });

    if (!UniversalPlatform.isWeb && mounted) {
      // `ref` is gone once the player is closed, and the last capture comes after that.
      final container = ProviderScope.containerOf(context, listen: false);
      final thumbnailUrl = widget.recording.thumbnailUrl;
      final thumbnails = ThumbnailRefresher(
        canCapture: () => _loaded && (container.read(settingsProvider).value?.updateThumbnails ?? false),
        capture: () => _captureThumbnail(container, thumbnailUrl),
      );
      _thumbnails = thumbnails;
      _thumbnailSubs.addAll([
        _player.stream.playing.listen(thumbnails.onPlaying),
        _player.stream.position.listen(thumbnails.onPosition),
      ]);
    }

    // Track playing transitions: forward playback-download state when active and
    // persist/flush position immediately on pause (true -> false) on native builds.
    _wasPlaying = _player.state.playing;
    _playingSubs = _player.stream.playing.listen((playing) {
      if (widget.source != null) {
        ref.read(playbackDownloadsProvider.notifier).playerPlaying = playing;
      }
      if (!isProgressJournalWebPlatform() && _wasPlaying && !playing && mounted && !_deactivated) {
        final pos = _player.state.position;
        if (pos > Duration.zero) {
          _sendPosition(widget.recording.id, pos, false);
          final journal = ref.read(progressJournalProvider.notifier);
          unawaited(journal.persistNow());
          journal.scheduleFlushForEdit();
        }
      }
      _wasPlaying = playing;
    });

    // While it plays from a playback download, the local endpoint keeps listening with the application in the background.
    if (widget.source != null) {
      // An open that fails leaves the player at 0:00 with nothing to wait for: libmpv reports an error and goes idle,
      // and no `completed` follows. That happens when the endpoint gave up the read, or lost its connections, while the
      // application was in the background (#144). Errors once the source has loaded are left to libmpv.
      _errorSubs = _player.stream.error.listen((error) {
        if (!mounted || _loaded) return;
        AppLoggers.player.w('Opening ${widget.recording.id} reported an error: $error');
        _openCheck?.cancel();
        _openCheck = Timer(_openErrorGrace, () {
          if (mounted && !_loaded) _onOpenFailed('an error while opening');
        });
      });
      _lifecycle = AppLifecycleListener(onResume: () {
        if (_loaded || _interrupted) return;
        _watchingOpen = true;
        _answeringSince = null;
      });
    }

    _volumeSubs = _player.stream.volume.listen((double volume) {
      if (!mounted) return;
      setState(() {});
      ref.read(settingsProvider.notifier).updateVolume(volume);
    });

    _completedSubs = _player.stream.completed.listen((event) {
      if (!mounted) return;
      // `false` arrives on every open and seek, while the position may still be zero; it says nothing the periodic
      // tick does not, and sending it wrote a zero to the server at every start.
      if (!event) return;
      if (_reachedEnd()) {
        _sendPosition(widget.recording.id, _player.state.position, true);
        if (widget.source != null) {
          unawaited(ref.read(playbackDownloadsProvider.notifier).ended(widget.download.id));
        }
      } else {
        _onInterrupted();
      }
      setState(() {});
    });

    _positionSendSubs = Stream.periodic(_positionSendPeriod).listen((event) {
      if (!mounted) return;
      _watchOpen();
      if (_player.state.playing && !_player.state.buffering && _player.state.position != Duration.zero) {
        _sendPosition(
          widget.recording.id,
          _player.state.position,
          _player.state.position == _player.state.duration,
        );
      }
      setState(() {});
    });
  }

  /// Whether the player's end of file is the end of the recording: within max(2 s, 1 %) of the duration. libmpv reports
  /// the end of the file also when the server went away and the buffer ran out, at the position where the bytes did.
  /// Without a duration the end of the file keeps its old meaning.
  bool _reachedEnd() {
    final duration = _player.state.duration;
    if (duration <= Duration.zero) return true;
    final tolerance = Duration(milliseconds: max(2000, duration.inMilliseconds ~/ 100));
    return duration - _player.state.position <= tolerance;
  }

  /// The stream ended before the recording did. The position is kept as an ordinary one, not as finished, and the same
  /// source is opened again, paused at that position: a completed player would otherwise start from zero on play.
  void _onInterrupted() {
    final position = _player.state.position;
    AppLoggers.player.w('Playback of ${widget.recording.id} ended at ${position.inSeconds}s of ${_player.state.duration.inSeconds}s: an interruption, not the end');
    _keepPosition(position);
    widget.recording.position = position.inSeconds;
    if (!_interrupted) {
      final l10n = AppLocalizations.of(context)!;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.playbackInterrupted(formatDuration(position)))));
    }
    _interrupted = true;
    _reopenAttempts = 0;
    _reopen();
  }

  /// Whether the source has loaded: the player knows its duration.
  bool get _loaded => _player.state.duration > Duration.zero;

  /// Back in the foreground with nothing loaded, the server is watched: once it has answered for
  /// [_openAfterResumeGrace] and the source has still not loaded, libmpv is taken to have given up on an open nobody
  /// was told about, and the source is opened again.
  void _watchOpen() {
    if (!_watchingOpen) return;
    if (_loaded || _interrupted) {
      _watchingOpen = false;
      return;
    }
    if (ref.read(playbackDownloadsProvider.notifier).notAnsweringFor(widget.download.id) != null) {
      _answeringSince = null;
      return;
    }
    final since = _answeringSince ??= DateTime.now();
    if (DateTime.now().difference(since) < _openAfterResumeGrace) return;
    _watchingOpen = false;
    _onOpenFailed('nothing loaded ${_openAfterResumeGrace.inSeconds} s after the server answered again');
  }

  /// The source did not load. It is opened again through the same path as an interruption — waiting while the server
  /// is away, tried every 5 s — at the saved position, and played once it loads; nothing was played, so nothing is
  /// announced and no position is written.
  void _onOpenFailed(String why) {
    if (!mounted || _interrupted || _loaded) return;
    AppLoggers.player.w('Opening ${widget.recording.id} failed ($why); opening it again at ${widget.recording.position}s');
    _interrupted = true;
    _reopenAttempts = 0;
    _reopen();
  }

  /// Sends the position of an interruption until the server takes it: on native
  /// builds this delegates directly to the persistent progress journal; on Web it
  /// keeps the in-memory retry loop because Web has no local journal store.
  void _keepPosition(Duration position) {
    final id = widget.recording.id;
    final container = ProviderScope.containerOf(context, listen: false);
    final generation = _positionWrites[id] = (_positionWrites[id] ?? 0) + 1;
    if (!isProgressJournalWebPlatform()) {
      final provider = putPositionProvider(id, position, false);
      final keepAlive = container.listen(provider, (_, _) {});
      unawaited(() async {
        try {
          await container.read(provider.future);
          final journal = container.read(progressJournalProvider.notifier);
          await journal.persistNow();
          journal.scheduleFlushForEdit();
        } catch (e, s) {
          AppLoggers.player.w('Failed to journal interrupted position for $id', error: e, stackTrace: s);
        } finally {
          keepAlive.close();
        }
      }());
      return;
    }

    unawaited(() async {
      for (var attempt = 1; attempt <= 120 && _positionWrites[id] == generation; attempt++) {
        final provider = putPositionProvider(id, position, false);
        final keepAlive = container.listen(provider, (_, _) {}); // an auto-dispose provider read once may not finish
        try {
          await container.read(provider.future);
          return;
        } on Object catch (e) {
          if (attempt == 1) {
            AppLoggers.player.w('The server did not take the position ${position.inSeconds}s of $id; trying again every 5 s', error: e);
          }
        } finally {
          keepAlive.close();
        }
        await Future<void>.delayed(const Duration(seconds: 5));
      }
    }());
  }

  /// Opens the source again, paused; the duration listener seeks to the kept position once it loads, which ends the
  /// interruption. A source that does not load — the server still away — is tried again every 5 s, 24 times, while
  /// the screen is open. A playback download is opened through its owner again, which starts it over if its file
  /// changed on the server — but not while its server is away: the local endpoint would open at once and give up again
  /// at the first byte it does not hold, leaving the player at an end it does not leave. It is checked every 5 s
  /// instead, and opened once the server answers.
  Future<void> _reopen() async {
    if (!mounted || !_interrupted) return;
    final downloads = ref.read(playbackDownloadsProvider.notifier);
    if (widget.source != null && downloads.serverAway(widget.download.id)) {
      AppLoggers.player.i('Reopening ${widget.recording.id} waits for the server');
    } else {
      _reopenAttempts++;
      AppLoggers.player.i('Reopening ${widget.recording.id} (attempt $_reopenAttempts), the player reporting ${_player.state.duration.inSeconds}s');
      try {
        final url = widget.source == null ? widget.download.fullPathMedia ?? widget.download.url : (await downloads.open(widget.download)).toString();
        if (!mounted || !_interrupted) return;
        _mediaOpened = false;
        await MKPlayerHandler.openMedia(url, play: false, inProgress: widget.download.status == 'in_progress');
        if (!mounted || _deactivated) return;
        setState(() {
          _mediaOpened = true;
        });
      } catch (e, s) {
        AppLoggers.player.w('Reopening ${widget.recording.id} failed (attempt $_reopenAttempts)', error: e, stackTrace: s);
      }
    }
    _reopenRetry?.cancel();
    // Until the reopened source reports its duration; not `state.duration`, which a skipped open leaves as it was.
    _reopenRetry = Timer(const Duration(seconds: 5), () {
      if (mounted && _interrupted && _reopenAttempts < 24) _reopen();
    });
  }

  /// Switch playback from remote to local file
  Future<void> _switchToLocalFile(LocalDownloadTask task) async {
    if (!mounted) return;

    final settings = ref.read(settingsProvider).requireValue;
    final localFilePath = p.join(settings.mediaStorageDirectory, task.filename);
    final localFile = File(localFilePath);

    // 1. Verify file exists
    if (!localFile.existsSync()) {
      AppLoggers.player.e('Cannot switch to local file: file not found at $localFilePath');
      final l10n = AppLocalizations.of(context)!;
      _showErrorSnackBar(l10n.localFileNotFound(task.filename));
      return;
    }

    // 2. Check if already playing from local file
    if (_player.state.playlist.medias.isEmpty) {
      AppLoggers.player.w('Playlist is empty, cannot check current source');
      return;
    }

    final currentSource = _player.state.playlist.medias[0].uri;
    final localFileUri = 'file://$localFilePath';
    AppLoggers.player.d("Current source: $currentSource, Local file URI: $localFileUri");

    if (currentSource == localFileUri) {
      AppLoggers.player.i('Already playing from local file: ${task.filename}');
      return;
    }

    // 3. Save current playback state
    final currentPosition = _player.state.position;
    final isPlaying = _player.state.playing;

    AppLoggers.player.i('Switching to local file: ${task.filename} at position ${currentPosition.inSeconds}s');

    try {
      // 4. Save position to recording (will be restored automatically on open)
      _sendPosition(
        widget.recording.id,
        currentPosition,
        false, // Not finished
      );

      widget.recording.position = currentPosition.inSeconds;

      // 4. Open local file
      await _player.open(
        Media('file://$localFilePath'),
        play: false, // Don't play yet
      );

      // 5. Restore playback state
      if (isPlaying) {
        await _player.play();
      }

      // 6. Show success notification
      if (mounted) {
        final l10n = AppLocalizations.of(context)!;
        _showSuccessSnackBar(l10n.nowPlayingFromLocalFile(task.filename));
      }

      AppLoggers.player.i('Successfully switched to local file: ${task.filename}');
    } catch (e, s) {
      AppLoggers.player.e(
        'Failed to switch to local file',
        error: e,
        stackTrace: s,
      );

      // Revert to remote source on error
      try {
        final thumbnailUrl =
            UniversalPlatform.isWeb ? Uri.parse(widget.recording.thumbnailUrl) : (await ref.read(thumbnailDataProvider(widget.recording.thumbnailUrl).notifier).getThumbnailUri());

        // Save position to recording before reverting
        _sendPosition(
          widget.recording.id,
          currentPosition,
          false,
        );

        await _playRecording(
          widget.recording,
          widget.download,
          thumbnailUrl,
          useCaching: true,
          mediaDirectory: settings.mediaStorageDirectory,
        );
        if (mounted && !_deactivated) {
          setState(() {
            _mediaOpened = true;
          });
        }

        if (isPlaying) {
          await _player.play();
        }

        if (mounted) {
          final l10n = AppLocalizations.of(context)!;
          _showErrorSnackBar(l10n.failedToSwitchToLocalFile(e.toString()));
        }
      } catch (revertError) {
        AppLoggers.player.e('Failed to revert to remote source', error: revertError);
      }
    }
  }

  /// Show success SnackBar
  void _showSuccessSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.green,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  /// Show error SnackBar
  void _showErrorSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red,
        duration: const Duration(seconds: 5),
      ),
    );
  }

  /// Takes the thumbnail from the frame shown and stores it in place of the recording's.
  static Future<bool> _captureThumbnail(ProviderContainer container, String thumbnailUrl) async {
    try {
      final thumbnail = await captureThumbnail(MKPlayerHandler.player);
      if (thumbnail == null) return false;
      await container.read(thumbnailDataProvider(thumbnailUrl).notifier).updateThumbnailImg(thumbnail);
      return true;
    } catch (e) {
      AppLoggers.player.w('Capturing the thumbnail failed: $e');
      return false;
    }
  }

  void _cancelSubscriptions() {
    for (final subs in _thumbnailSubs) {
      subs.cancel();
    }
    _thumbnailSubs.clear();
    _thumbnails?.stop();
    _durationSubs?.cancel();
    _durationSubs = null;
    _volumeSubs?.cancel();
    _volumeSubs = null;
    _completedSubs?.cancel();
    _completedSubs = null;
    _positionSendSubs?.cancel();
    _positionSendSubs = null;
    _uiUpdateSubs?.cancel();
    _uiUpdateSubs = null;
    _playingSubs?.cancel();
    _playingSubs = null;
    _errorSubs?.cancel();
    _errorSubs = null;
    _rewindTimer?.cancel();
    _rewindTimer = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    _openCheck?.cancel();
    _openCheck = null;
    _watchingOpen = false;
    _reopenRetry?.cancel();
    _reopenRetry = null;
    _interrupted = false;
  }

  @override
  void deactivate() {
    _deactivated = true;
    // Persist the current playback position and flush the journal on exit (native).
    if (!isProgressJournalWebPlatform()) {
      final container = ProviderScope.containerOf(context, listen: false);
      final pos = _player.state.position;
      final recId = widget.recording.id;
      if (pos > Duration.zero) {
        final provider = putPositionProvider(recId, pos, false);
        final keepAlive = container.listen(provider, (_, _) {});
        unawaited(() async {
          try {
            await container.read(provider.future);
          } catch (_) {
            // Best-effort save on exit.
          } finally {
            keepAlive.close();
          }
          if (container.exists(progressJournalProvider)) {
            final journal = container.read(progressJournalProvider.notifier);
            await journal.persistNow();
            journal.scheduleFlushForEdit();
          }
        }());
      } else if (container.exists(progressJournalProvider)) {
        final journal = container.read(progressJournalProvider.notifier);
        unawaited(journal.persistNow());
      }
    }
    // Stop UI-updating streams immediately.
    _cancelSubscriptions();
    // A playback download outlives the player: it continues unattended.
    if (widget.source != null) {
      final downloads = ref.read(playbackDownloadsProvider.notifier);
      downloads.playerPlaying = false;
      downloads.detach(widget.download.id);
    }
    // Defer the native player teardown until after the pop transition. The
    // native stop() (releasing the HW video decoder) otherwise blocks the
    // platform thread during the reverse slide, causing a visible jerk.
    Future.delayed(const Duration(milliseconds: 400), () {
      if (widget.onStopOverride != null) {
        widget.onStopOverride!();
      } else {
        MKPlayerHandler.player.stop();
        MKPlayerHandler.clearMediaSession(); // Clear lock screen notification
      }
    });
    super.deactivate();
  }

  @override
  void activate() {
    _deactivated = false;
    super.activate();
  }

  @override
  void dispose() {
    _deactivated = true;
    _cancelSubscriptions();
    super.dispose();
  }

  void _rewind(Duration interval) {
    _seek(_player.state.position + interval);

    if (_rewindTimer != null) {
      _rewinding += interval;
      _rewindTimer?.cancel();
    } else {
      _rewinding = interval;
    }

    _rewindTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      setState(() {
        _rewinding = Duration.zero;
      });
    });
  }

  void _seek(Duration position) {
    if (position.isNegative) {
      position = Duration.zero;
    }
    if (position > _player.state.duration) {
      position = _player.state.duration;
    }
    _player.seek(position);
  }

  void _sendPosition(String recordingId, Duration position, bool autoFinished) {
    _positionWrites[recordingId] = (_positionWrites[recordingId] ?? 0) + 1;
    if (ref.read(settingsProvider.select((s) => s.value?.autoViewed)) == false) {
      autoFinished = false;
    }
    unawaited(
      ref.read(putPositionProvider(recordingId, position, autoFinished).future).catchError((Object e) {
        AppLoggers.player.w('Failed to write position for $recordingId', error: e);
      }),
    );
  }

  /// What "Playing from" shows. A playback download is played through the local endpoint whatever its state, so its
  /// loopback URL is not shown: the server's URL while the file arrives, the local file once it has. Watching the state
  /// rebuilds the line when the download completes.
  String _shownSource() {
    final played = _player.state.playlist.medias[0].uri;
    if (widget.source == null) return played;
    ref.watch(playbackDownloadsProvider.select((s) => s[widget.download.id]));
    return ref.read(playbackDownloadsProvider.notifier).shownSource(widget.download.id) ?? widget.download.fullPathMedia ?? widget.download.url;
  }

  @override
  Widget build(BuildContext context) {
    double aspectRatio = 9.0 / 16.0;
    if (_hasCurrentMediaVideoDimensions) {
      aspectRatio = _player.state.height!.toDouble() / _player.state.width!.toDouble();
    }

    double mediaW = MediaQuery.of(context).size.width * 0.8;
    double mediaH = MediaQuery.of(context).size.height * 0.8;

    double playerW = mediaW;
    double playerH = mediaW * aspectRatio;

    if (playerH > mediaH) {
      playerH = mediaH;
      playerW = playerW * mediaH / playerH;
    }

    if (widget.source != null) {
      // Told once: writing the file failed, and the playback goes on as a plain stream.
      ref.listen(playbackDownloadsProvider.select((s) => s[widget.download.id]), (previous, next) {
        if (next == SourceState.passThrough && previous != SourceState.passThrough && ref.read(playbackDownloadsProvider.notifier).savingFailed(widget.download.id)) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.playbackDownloadNotSaved)));
        }
      });
    }
    // final rewindTextStyle = Theme.of(context).textTheme.titleSmall;
    final techInfoStyle = GoogleFonts.ptMono();
    return PopScope(
      onPopInvokedWithResult: (bool didPop, Object? result) {
        // No more captures while playing or paused; the last one follows the pop.
        final thumbnails = _thumbnails?..stop();
        // Capture the container now: `ref` becomes invalid once this widget is
        // disposed by the pop, but the container outlives it.
        final container = ProviderScope.containerOf(context, listen: false);
        final recId = widget.recording.id;
        // Defer the teardown (thumbnail screenshot + provider invalidations)
        // past the pop transition. Run synchronously here it rebuilds/refetches
        // the details and the whole media list underneath, blocking the button's
        // programmatic pop animation (a swipe hides it — it is finger-driven).
        Future.delayed(const Duration(milliseconds: 350), () {
          if (thumbnails != null) unawaited(thumbnails.captureLast());
          container.invalidate(recordingProvider(recId));
          unawaited(() async {
            try {
              final rec = await container.read(recordingProvider(recId).future);
              if (container.exists(rawMediaListProvider)) {
                await container.read(rawMediaListProvider.notifier).upsertLocalRecording(
                      rec,
                      persistToDisk: false,
                    );
              }
            } catch (_) {
              // Best-effort sync of the updated recording into the list cache.
            }
          }());
        });
      },
      child: Scaffold(
        // appBar: AppBar(
        //   centerTitle: true,
        //   // toolbarHeight: titleSmall?.height,
        //   scrolledUnderElevation: null,
        //   elevation: null,
        //   title: Text(
        //     "${widget.recording.title} • ${formatDuration(_player.state.duration)}",
        //     // textScaler: TextScaler.linear(0.5),
        //     style: titleSmall,
        //   ),
        //   // actions: [
        //   //   IconButton(
        //   //     onPressed: () {},
        //   //     icon: const Icon(Icons.open_in_full),
        //   //   )
        //   // ],
        // ),
        body: SafeArea(
          child: ScreenShortcuts(
            shortcuts: const <ShortcutActivator, Intent>{
              SingleActivator(LogicalKeyboardKey.backspace): BackIntent(),
              SingleActivator(LogicalKeyboardKey.escape): BackIntent(),
              SingleActivator(LogicalKeyboardKey.space): PlayPauseIntent(),
              SingleActivator(
                LogicalKeyboardKey.arrowLeft,
                control: true,
                shift: true,
              ): ChangePositionIntent(Duration(seconds: -300)),
              SingleActivator(LogicalKeyboardKey.arrowLeft, control: false, shift: true): ChangePositionIntent(Duration(seconds: -60)),
              SingleActivator(LogicalKeyboardKey.arrowLeft, control: true, shift: false): ChangePositionIntent(Duration(seconds: -30)),
              SingleActivator(LogicalKeyboardKey.arrowLeft, control: false, shift: false): ChangePositionIntent(Duration(seconds: -10)),
              SingleActivator(LogicalKeyboardKey.arrowRight, control: true, shift: true): ChangePositionIntent(Duration(seconds: 300)),
              SingleActivator(LogicalKeyboardKey.arrowRight, control: false, shift: true): ChangePositionIntent(Duration(seconds: 60)),
              SingleActivator(LogicalKeyboardKey.arrowRight, control: true, shift: false): ChangePositionIntent(Duration(seconds: 30)),
              SingleActivator(LogicalKeyboardKey.arrowRight, control: false, shift: false): ChangePositionIntent(Duration(seconds: 10)),
              SingleActivator(LogicalKeyboardKey.arrowDown, control: false, shift: false): ChangeVolumeIntent(-5),
              SingleActivator(LogicalKeyboardKey.arrowUp, control: false, shift: false): ChangeVolumeIntent(5),
            },
            actions: <Type, Action<Intent>>{
                BackIntent: CallbackAction<BackIntent>(
                  onInvoke: (BackIntent intent) {
                    Navigator.of(context).pop(true);
                    return null;
                  },
                ),
                PlayPauseIntent: CallbackAction<PlayPauseIntent>(onInvoke: (PlayPauseIntent intent) {
                  _player.playOrPause();
                  return null;
                }),
                ChangePositionIntent: CallbackAction<ChangePositionIntent>(onInvoke: (ChangePositionIntent intent) {
                  _rewind(intent.duration);
                  return null;
                }),
                ChangeVolumeIntent: CallbackAction<ChangeVolumeIntent>(onInvoke: (ChangeVolumeIntent intent) {
                  var nv = (_player.state.volume).toInt() + intent.change;
                  if (nv < 0) {
                    nv = 0;
                  }
                  if (nv > 100) {
                    nv = 100;
                  }

                  _player.setVolume(nv.toDouble());
                  return null;
                }),
              },
            help: [
              ShortcutHelpEntry('Space', AppLocalizations.of(context)!.playOrPause),
              ShortcutHelpEntry('← / →', AppLocalizations.of(context)!.seekByTenSeconds),
              ShortcutHelpEntry('Ctrl + ← / →', AppLocalizations.of(context)!.seekByThirtySeconds),
              ShortcutHelpEntry('Shift + ← / →', AppLocalizations.of(context)!.seekByMinute),
              ShortcutHelpEntry('Ctrl + Shift + ← / →', AppLocalizations.of(context)!.seekByFiveMinutes),
              ShortcutHelpEntry('↑ / ↓', AppLocalizations.of(context)!.changeVolumeByFivePercent),
              ShortcutHelpEntry('Esc / Backspace', AppLocalizations.of(context)!.goBackOrClose),
            ],
              child: Focus(
                autofocus: true,
                child: SingleChildScrollView(
                  child: Column(
                    children: <Widget>[
                      Row(
                        children: [
                          const BackButton(),
                          Expanded(child: Text("${widget.recording.title} • ${formatDuration(_player.state.duration)}")),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                        child: SizedBox(
                          width: playerW,
                          height: playerH,
                          child: Stack(
                            alignment: Alignment.topCenter,
                            children: <Widget>[
                              if (widget.videoBuilderOverride != null)
                                widget.videoBuilderOverride!(context)
                              else
                                Video(
                                  controller: _controller,
                                  pauseUponEnteringBackgroundMode: false,
                                  resumeUponEnteringForegroundMode: true,
                                  onEnterFullscreen: _onEnterFullscreen,
                                ),
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 500),
                                child: Text(
                                  _rewinding != Duration.zero ? _formatDuration(_rewinding) : "",
                                  style: Theme.of(context).textTheme.titleLarge?.copyWith(color: Colors.white),
                                  key: ValueKey(_rewinding),
                                ),
                              ),
                              if (shouldShowThumbnailOverlay(
                                downloadHasVideo: widget.download.hasVideo,
                                hasCurrentMediaVideoDimensions: _hasCurrentMediaVideoDimensions,
                              ))
                                SizedBox(
                                  key: recordingThumbnailOverlayKey,
                                  width: playerW,
                                  height: playerH,
                                  child: createThumb(ref, widget.recording.thumbnailUrl),
                                ),
                            ],
                          ),
                        ),
                      ),
                      // Non-blocking "Re-read position" affordance when the server reports
                      // a newer position for this recording (ilovlya-ui#41).
                      Consumer(
                        builder: (context, ref, child) {
                          final refused = ref.watch(
                            progressJournalProvider.select((s) => s.refusedPositions[widget.recording.id]),
                          );
                          if (refused == null) return const SizedBox.shrink();
                          final l10n = AppLocalizations.of(context)!;
                          final formatted = formatDuration(refused.serverPosition);
                          return Padding(
                            key: const ValueKey('refused_position_banner'),
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                            child: Material(
                              color: Theme.of(context).colorScheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    Text(
                                      l10n.refusedPositionBannerMessage(formatted),
                                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                            color: Theme.of(context).colorScheme.onSecondaryContainer,
                                          ),
                                    ),
                                    FilledButton.tonal(
                                      key: const ValueKey('reread_position_button'),
                                      onPressed: () {
                                        _seek(refused.serverPosition);
                                        widget.recording.position = refused.serverPosition.inSeconds;
                                        ref
                                            .read(progressJournalProvider.notifier)
                                            .dismissRefusedPosition(widget.recording.id);
                                      },
                                      child: Text(l10n.rereadPositionButton(formatted)),
                                    ),
                                    IconButton(
                                      key: const ValueKey('dismiss_refused_position_button'),
                                      tooltip: l10n.dismiss,
                                      icon: const Icon(Icons.close, size: 18),
                                      onPressed: () {
                                        ref
                                            .read(progressJournalProvider.notifier)
                                            .dismissRefusedPosition(widget.recording.id);
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                        child: PlayerControls(
                          player: _player,
                          onSeek: (duration) => _seek(duration),
                          onRewind: (interval) => _rewind(interval),
                          ref: ref,
                        ),
                      ),
                      // Download progress indicator
                      Consumer(
                        builder: (context, ref, child) {
                          // Find task for current download using selector
                          final task = ref.watch(localDTProvider.select((tasks) => tasks[widget.download.id]));

                          // Check if download completed and file exists, then switch to local
                          // Only a playback that reads the server's URL switches; a playback download is the file already.
                          if (widget.source == null && task != null && task.status == TaskStatus.complete && !_hasAttemptedSwitch) {
                            final settings = ref.read(settingsProvider).requireValue;
                            final localFilePath = p.join(settings.mediaStorageDirectory, task.filename);
                            final localFile = File(localFilePath);

                            if (localFile.existsSync()) {
                              // Schedule switch after this frame to avoid calling setState during build
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (!_hasAttemptedSwitch && mounted) {
                                  _hasAttemptedSwitch = true;
                                  _switchToLocalFile(task);
                                }
                              });
                            }
                          }

                          // Show progress only if task exists, is not complete, and has progress
                          if (task != null && task.status != null) {
                            return PlayerDownloadProgress(task: task, downloadId: widget.download.id, playbackDownload: widget.source != null);
                          }
                          return const SizedBox.shrink();
                        },
                      ),
                      // The details, collapsed as "Available formats" on the recording's screen, but to the left: the arrow
                      // before the title rather than at the far end of the row.
                      ExpansionTile(
                        title: Text(AppLocalizations.of(context)!.playbackDetails, style: Theme.of(context).textTheme.titleMedium),
                        controlAffinity: ListTileControlAffinity.leading,
                        initiallyExpanded: false,
                        expandedAlignment: Alignment.centerLeft,
                        expandedCrossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            alignment: Alignment.centerLeft,
                            padding: const EdgeInsets.all(8),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(AppLocalizations.of(context)!
                                      .createdAtWithDate(formatDateLong(widget.recording.createdAt), since(widget.recording.createdAt, false, Localizations.localeOf(context).languageCode))),
                                  if (_player.state.playlist.medias.isNotEmpty)
                                    Row(
                                      children: [
                                        Text("${AppLocalizations.of(context)!.playingFrom}: ${_shownSource()}"),
                                        IconButton(
                                          onPressed: () {
                                            copyToClipboard(context, _shownSource());
                                          },
                                          icon: const Icon(Icons.copy),
                                        )
                                      ],
                                    ),
                                  Text("${AppLocalizations.of(context)!.sizeLabel}: ${fileSizeHumanReadable(widget.download.size)}"),
                                ],
                              ),
                            ),
                          ),
                          Container(
                            alignment: Alignment.topLeft,
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(AppLocalizations.of(context)!.withAudioHandler, style: techInfoStyle),
                                if (widget.recording.seenAt != null)
                                  Text("${AppLocalizations.of(context)!.seenAt}: ${widget.recording.seenAt} (${DateTime.now().difference(widget.recording.seenAt!)} ago)", style: techInfoStyle),
                                Text("${AppLocalizations.of(context)!.debugCreatedAt}: ${widget.download.createdAt}", style: techInfoStyle),
                                Text("${AppLocalizations.of(context)!.debugUpdatedAt}: ${widget.download.updatedAt}", style: techInfoStyle),
                                Text("${AppLocalizations.of(context)!.debugDuration}: ${formatDuration(_player.state.duration)}", style: techInfoStyle),
                                Text("${AppLocalizations.of(context)!.debugPosition}: ${formatDuration(_player.state.position)}", style: techInfoStyle),
                                Text("${AppLocalizations.of(context)!.debugBuffered}: ${formatDuration(_player.state.buffer)}", style: techInfoStyle),
                                Text("${AppLocalizations.of(context)!.debugBuffering}: ${_player.state.buffering ? '>>' : '__'}", style: techInfoStyle),
                                Text("${AppLocalizations.of(context)!.debugVolume}: ${_player.state.volume}", style: techInfoStyle),
                                Text("${AppLocalizations.of(context)!.debugAudioBitrate}: ${_player.state.audioBitrate}", style: techInfoStyle),
                                Text("${AppLocalizations.of(context)!.debugAudioDevice}: ${_player.state.audioDevice}", style: techInfoStyle),
                                Text("${AppLocalizations.of(context)!.debugSize}: ${_player.state.width}x${_player.state.height}", style: techInfoStyle),
                                Text("${AppLocalizations.of(context)!.debugVideoParams}: ${_player.state.videoParams}", style: techInfoStyle),
                                Text("${AppLocalizations.of(context)!.debugAudioParams}: ${_player.state.audioParams}", style: techInfoStyle),
                                // Text("${_controller.value}"),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
  }

  Future<void> _onEnterFullscreen() async {
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        await Future.wait(
          [
            SystemChrome.setEnabledSystemUIMode(
              SystemUiMode.immersiveSticky,
              overlays: [],
            ),
            SystemChrome.setPreferredOrientations(
              [],
            ),
          ],
        );
      } else if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
        await const MethodChannel('com.alexmercerind/media_kit_video').invokeMethod(
          'Utils.EnterNativeFullscreen',
        );
      }
    } catch (exception, stacktrace) {
      AppLoggers.player.e('Failed to enter fullscreen', error: exception, stackTrace: stacktrace);
    }
  }
}

class PlayerControls extends StatelessWidget {
  final Player player;
  final void Function(Duration) onSeek;
  final void Function(Duration) onRewind;
  final WidgetRef ref;

  const PlayerControls({
    super.key,
    required this.player,
    required this.onSeek,
    required this.onRewind,
    required this.ref,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ProgressBar(
          progressBarColor: MediaPlayerTheme.getProgressBarColor(context),
          timeLabelLocation: TimeLabelLocation.sides,
          progress: player.state.position,
          total: player.state.duration,
          timeLabelType: TimeLabelType.remainingTime,
          buffered: player.state.buffer,
          onSeek: onSeek,
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onLongPress: () {
                onRewind(-const Duration(minutes: 5));
              },
              onPressed: () {
                onRewind(-const Duration(minutes: 1));
              },
              child: const Icon(Icons.fast_rewind),
            ),
            TextButton(
              onLongPress: () {
                onRewind(-const Duration(seconds: 30));
              },
              onPressed: () {
                onRewind(-const Duration(seconds: 15));
              },
              child: const Icon(Icons.fast_rewind),
            ),
            if (player.state.playing)
              TextButton(
                onPressed: () {
                  player.playOrPause();
                },
                child: const Icon(Icons.pause),
              ),
            if (!player.state.playing)
              TextButton(
                onPressed: () {
                  player.playOrPause();
                },
                child: const Icon(Icons.play_arrow),
              ),
            TextButton(
              onLongPress: () {
                onRewind(const Duration(seconds: 30));
              },
              onPressed: () {
                onRewind(const Duration(seconds: 15));
              },
              child: const Icon(Icons.fast_forward),
            ),
            TextButton(
              onLongPress: () {
                onRewind(const Duration(minutes: 5));
              },
              onPressed: () {
                onRewind(const Duration(minutes: 1));
              },
              child: const Icon(Icons.fast_forward),
            ),
          ],
        ),
        IntrinsicWidth(
          child: DropdownButton<double>(
            icon: const Icon(Icons.speed),
            value: ref.watch(settingsProvider.select((s) => s.value?.playerSpeed)),
            onChanged: (value) {
              ref.read(settingsProvider.notifier).updatePlayerSpeed(value ?? 1.0);
              player.setRate(value ?? 1.0);
            },
            items: [
              for (final e in getSpeedRates(AppLocalizations.of(context)!).entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
          ),
        )
      ],
    );
  }
}
