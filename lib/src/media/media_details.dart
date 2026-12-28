import 'dart:async';
import 'dart:io';

import 'package:audio_video_progress_bar/audio_video_progress_bar.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../localization/app_localizations.dart';
import '../keyboard_shortcuts.dart';
import 'package:external_path/external_path.dart';
import 'package:universal_platform/universal_platform.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:wheel_chooser/wheel_chooser.dart';

import '../alert_dialog.dart';
import '../api/api.dart';
import '../api/api_riverpod.dart';
import '../api/downloads_riverpod.dart';
import '../api/local_download_task_riverpod.dart';
import '../api/directories_riverpod.dart';
import '../api/progress_journal_riverpod.dart';
import '../api/recording_riverpod.dart';
import '../api/recording_mutation_riverpod.dart';
import '../api/tags_riverpod.dart';
import '../model/download.dart';
import '../model/local_download.dart';
import '../model/recording_info.dart';
import '../model/tag.dart';
import '../playback_download/playback_downloads.dart';
import '../settings/settings_provider.dart';
import '../settings/settings_view.dart';
import '../theme/media_player_theme.dart';
import '../utils/file_opener.dart';
import '../utils/logger_provider.dart';
import 'downloads_table.dart';
import 'format.dart';
import 'local_download_progress.dart';
import 'formats_table.dart';
import 'intents.dart';
import '../cast/cast_models.dart';
import '../cast/cast_picker_view.dart';
import '../cast/cast_providers.dart';
import '../tv/tv_api.dart';
import '../tv/tv_models.dart';
import '../tv/tv_pairing_view.dart';
import 'media_kit/audio_handler.dart';
import 'media_kit/recording_play.dart';
import 'media_list.dart';
import 'mpv.dart';
import 'tag_picker_sheet.dart';

String _formatDuration(Duration duration) {
  var positive = true;
  if (duration.isNegative) {
    positive = false;
    duration = -duration;
  }
  return (positive ? "" : "⏴⏴ ") + formatDuration(duration) + (positive ? " ⏵⏵" : "");
}

String _formatTimePosition(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  final seconds = duration.inSeconds.remainder(60);

  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  } else {
    return '${minutes.toString()}:${seconds.toString().padLeft(2, '0')}';
  }
}

const _cleanServerMediaIcon = Icon(Icons.clear);
const _cleanDownloadedMediaIcon = Icon(Icons.cleaning_services);
const _copyCURLIcon = Icon(Icons.terminal);
const _hFlipIcon = Icon(Icons.flip_sharp);
const _playMpvIcon = Icon(Icons.play_circle);
// const _ffPlayer = "/app/bin/ffplay";
//const _ffmpeg = "/app/bin/ffmpeg";
const _mpvPlayer = "/app/bin/mpv";

/// Picks the most appropriate downloads for a recording, keeping [ready] strictly `status == "ready"` so TV Cast and
/// explicit background downloads never receive an `in_progress` download, while exposing eligible early-playable
/// `in_progress` downloads in [playable].
@visibleForTesting
(Download? local, Download? ready, Download? playable, Download? stale) findAppropriateDownloads(List<Download> downloads) {
  Download? local;
  Download? ready;
  Download? playable;
  Download? stale;
  for (var d in downloads) {
    if (d.updatedAt == null) {
      continue;
    }
    if ((local == null || d.size > local.size) && d.fullPathMedia != null) {
      local = d;
    }
    if ((ready == null || d.updatedAt!.isAfter(ready.updatedAt!)) && d.status == "ready") {
      ready = d;
    }
    if ((playable == null || d.updatedAt!.isAfter(playable.updatedAt!)) && d.status == "in_progress" && d.playable) {
      playable = d;
    }
    if ((stale == null || d.updatedAt!.isAfter(stale.updatedAt!)) && d.status == "stale") {
      stale = d;
    }
  }

  return (local, ready, playable, stale);
}

/// Whether the player plays: details are not polled meanwhile. Tests replace it,
/// the player needing media_kit initialization.
@visibleForTesting
bool Function() mediaDetailsPlayerPlaying = () => MKPlayerHandler.player.state.playing;

/// Pauses local playback when handing off to a cast receiver. Tests replace it
/// so widget tests do not require `MKPlayerHandler` initialization.
@visibleForTesting
Future<void> Function() mediaDetailsPauseLocalPlayer = () => MKPlayerHandler.player.pause();

class MediaDetailsView extends ConsumerStatefulWidget {
  const MediaDetailsView({
    super.key,
    this.id = "",
  });
  final String id;

  static String routeName(String id) {
    return "/$pathRecordings/$id";
  }

  @override
  ConsumerState<MediaDetailsView> createState() => _MediaDetailsViewState();
}

class _MediaDetailsViewState extends ConsumerState<MediaDetailsView> {
  String? title;
  StreamSubscription? _updatePullSubs;
  late String _mpvSocketPath;
  bool settingSeen = false;
  bool settingHidden = false;
  Duration _rewinding = Duration.zero;
  Timer? _rewindTimer;
  Duration? _currentPosition; // Local position override
  bool _formatsExpanded = false; // Tracks if formats section is expanded
  bool _showTables = false; // Delay tables rendering until animation completes
  Animation<double>? _routeAnimation; // Page transition animation, used to defer heavy work
  // The television this recording is cast to. While it is set, the playback
  // controls of this screen act on the television instead of on this device.
  String? _castSessionId;
  ProviderSubscription<AsyncValue<TvSession>>? _castSessionSubscription;
  // The television reports its position every few seconds; between reports the
  // position shown here advances by the clock, so it moves like the picture.
  int _castReported = -1;
  DateTime _castReportedAt = DateTime.now();

  static const _updatePullPeriod = Duration(seconds: 3);

  @override
  void initState() {
    super.initState();

    _mpvSocketPath = "/tmp/${widget.id}";

    // Defer table rendering and the first server refresh until the page
    // transition animation has finished, so nothing competes with it for the
    // frame budget. Gating on the real route animation (instead of a fixed
    // 300ms timer) adapts to the actual transition duration and refresh rate.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final anim = _routeAnimation = ModalRoute.of(context)?.animation;
      if (anim == null || anim.status == AnimationStatus.completed || anim.status == AnimationStatus.dismissed) {
        _onTransitionFinished();
      } else {
        anim.addStatusListener(_onRouteAnimStatus);
      }
    });

    _updatePullSubs = Stream.periodic(_updatePullPeriod).listen((event) {
      if (mediaDetailsPlayerPlaying()) {
        AppLoggers.ui.d('Skip pull details while playing');
        return;
      }
      _pullRefresh(force: false);
    });
  }

  void _onRouteAnimStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _routeAnimation?.removeStatusListener(_onRouteAnimStatus);
      _onTransitionFinished();
    }
  }

  // Runs once the page transition animation has settled.
  void _onTransitionFinished() {
    if (!mounted) return;
    setState(() {
      _showTables = true;
    });
    _pullRefresh(force: false);
    _adoptCastSession();
  }

  @override
  void deactivate() {
    _routeAnimation?.removeStatusListener(_onRouteAnimStatus);
    _updatePullSubs?.cancel();
    _rewindTimer?.cancel();
    super.deactivate();
  }

  @override
  void dispose() {
    _castSessionSubscription?.close();
    super.dispose();
  }

  void _listenToCastSession(String sessionId) {
    _castSessionSubscription?.close();
    _castSessionSubscription = ref.listenManual(tvSessionStateProvider(sessionId), _onCastSession);
  }

  void _toggleSeen(RecordingInfo recording) async {
    if (settingSeen) return;
    try {
      setState(() {
        settingSeen = true;
      });
      await runRecordingMutation(ref, recording.id, RecordingMutation.seen, () async {
        if (recording.seenAt == null) {
          await ref.read(setSeenProvider(recording.id).future);
        } else {
          await ref.read(unsetSeenProvider(recording.id).future);
        }
        if (!mounted) return;
        // On native builds, local state is already updated and queued in the journal;
        // skipping the blocking server refresh keeps toggles under 300 ms even offline.
        if (isProgressJournalWebPlatform()) {
          await _pullRefresh(force: true);
        }
      });
    } finally {
      if (mounted) setState(() => settingSeen = false);
    }
  }

  void _toggleHidden(RecordingInfo recording) async {
    if (settingHidden) return;
    try {
      setState(() {
        settingHidden = true;
      });
      await runRecordingMutation(ref, recording.id, RecordingMutation.hidden, () async {
        if (recording.hiddenAt == null) {
          await ref.read(setHiddenProvider(recording.id).future);
        } else {
          await ref.read(unsetHiddenProvider(recording.id).future);
        }
        if (!mounted) return;
        if (isProgressJournalWebPlatform()) {
          await _pullRefresh(force: true);
        }
      });
    } finally {
      if (mounted) setState(() => settingHidden = false);
    }
  }

  Future<void> _detachTag(RecordingInfo recording, TagRef tag) async {
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await runRecordingMutation(ref, recording.id, RecordingMutation.tags, () async {
        await ref.read(tagsProvider.notifier).detachTag(recording.id, tag.id);
      });
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.tagMutationFailed('$e'))),
      );
    }
  }

  Future<void> _openTagPicker(RecordingInfo recording) async {
    final selection = await showTagPicker(
      context: context,
      ref: ref,
      recording: recording,
    );
    if (selection == null || !mounted) return;

    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await runRecordingMutation(ref, recording.id, RecordingMutation.tags, () async {
        if (selection.existingTag != null) {
          await ref.read(tagsProvider.notifier).attachTag(recording.id, selection.existingTag!);
        } else if (selection.newTagName != null) {
          await ref.read(tagsProvider.notifier).attachTagByName(recording.id, selection.newTagName!);
        }
      });
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.tagMutationFailed('$e'))),
      );
    }
  }

  /// Opens a file in an external application
  Future<void> _openInExternalApp(BuildContext context, Download d) async {
    final filePath = d.fullPathMedia;

    // If no local file, try to open URL in browser
    if (filePath == null) {
      launchUrlString(d.url);
      return;
    }

    // Try to open local file with MIME type
    final mimeType = FileOpener.getMimeType(filePath);
    final success = mimeType != null ? await FileOpener.openFileWithType(filePath, mimeType) : await FileOpener.openFile(filePath);

    if (!success && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${AppLocalizations.of(context)!.couldNotOpenFile}: ${d.filename}'),
          action: SnackBarAction(
            label: 'OK',
            onPressed: () {},
          ),
        ),
      );
    }
  }

  /// Opens the folder containing the file in the system file manager
  Future<void> _openFileLocation(BuildContext context, Download d) async {
    final filePath = d.fullPathMedia;

    // Only works for local files
    if (filePath == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.couldNotOpenFileLocation),
            action: SnackBarAction(
              label: 'OK',
              onPressed: () {},
            ),
          ),
        );
      }
      return;
    }

    final success = await FileOpener.openFileLocation(filePath);

    if (!success && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.couldNotOpenFileLocation),
          action: SnackBarAction(
            label: 'OK',
            onPressed: () {},
          ),
        ),
      );
    }
  }

  /// Copies the local file to the public Downloads folder (Android only)
  Future<void> _copyToDownloads(BuildContext context, Download d) async {
    final filePath = d.fullPathMedia;

    if (filePath == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.copyToDownloadsFailed),
            action: SnackBarAction(label: 'OK', onPressed: () {}),
          ),
        );
      }
      return;
    }

    try {
      // Construct filename: <title>-<formatId>.<ext>
      // Sanitize title to remove forbidden characters and limit length
      final safeTitle = sanitizeForFilename(d.title, maxLength: 180);
      final fileName = '$safeTitle-${d.formatId}.${d.ext}';
      final downloadsPath = await ExternalPath.getExternalStoragePublicDirectory(
        ExternalPath.DIRECTORY_DOWNLOAD,
      );
      final destPath = '$downloadsPath/$fileName';
      await File(filePath).copy(destPath);

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.copiedToDownloads(fileName)),
            action: SnackBarAction(label: 'OK', onPressed: () {}),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.copyToDownloadsFailed),
            action: SnackBarAction(label: 'OK', onPressed: () {}),
          ),
        );
      }
    }
  }

  void _sendPosition(String recordingId, Duration position, bool autoFinished) {
    if (!mounted) return;
    if (ref.read(settingsProvider.select((s) => s.value?.autoViewed)) == false) {
      autoFinished = false;
    }
    unawaited(
      ref.read(putPositionProvider(recordingId, position, autoFinished).future).catchError((Object e) {
        AppLoggers.player.w('Failed to send position for $recordingId', error: e);
      }),
    );
  }

  /// Sets playback position in mpv player and records/sends it via putPositionProvider
  /// (which updates local cache + progress journal on native, or sends HTTP on Web).
  void _seekToPosition(Duration position) {
    unawaited(
      ref.read(putPositionProvider(widget.id, position, false).future).catchError((Object e) {
        AppLoggers.player.w('Failed to update position for ${widget.id}', error: e);
      }),
    );
    setMpvPlaybackPosition(_mpvSocketPath, position.inSeconds.toDouble(), () {
      _sendPosition(widget.id, position, false);
    });
  }

  Duration _effectiveDuration(RecordingInfo recording) {
    final cc = ref.read(chromecastSessionProvider);
    if (cc.controlsRecording(widget.id) && cc.duration > Duration.zero) {
      return cc.duration;
    }
    final tvDuration = _castSession?.duration ?? 0;
    if (tvDuration > 0) {
      return Duration(seconds: tvDuration);
    }
    return Duration(seconds: recording.duration);
  }

  void _seek(Duration position) {
    if (position.isNegative) {
      position = Duration.zero;
    }
    final recording = ref.read(recordingProvider(widget.id)).value;
    if (recording != null) {
      final maxDur = _effectiveDuration(recording);
      if (maxDur > Duration.zero && position > maxDur) {
        position = maxDur;
      }
    }

    final cc = ref.read(chromecastSessionProvider);
    if (cc.controlsRecording(widget.id)) {
      unawaited(ref.read(chromecastSessionProvider.notifier).seek(position));
      return;
    }

    // Immediately update local position for UI
    setState(() {
      _currentPosition = position;
    });

    if (_castSessionId != null) {
      _castCommand(TvCommand.seek(position.inSeconds));
      return;
    }

    _seekToPosition(position);
  }

  void _rewind(Duration interval) {
    final recording = ref.read(recordingProvider(widget.id)).value;
    if (recording == null) return;

    final currentPosition = _getCurrentPosition(recording);
    final newPosition = currentPosition + interval;

    _seek(newPosition);

    if (_rewindTimer != null) {
      _rewinding += interval;
      _rewindTimer?.cancel();
    } else {
      _rewinding = interval;
    }

    _rewindTimer = Timer(const Duration(seconds: 3), () {
      setState(() {
        _rewinding = Duration.zero;
      });
    });

    setState(() {});
  }

  /// Get current position with local override for immediate UI updates.
  /// While casting, the position is the receiver's.
  Duration _getCurrentPosition(RecordingInfo recording) {
    final cc = ref.read(chromecastSessionProvider);
    if (cc.controlsRecording(widget.id)) {
      return cc.interpolatedPosition(
        ref.read(castClockProvider)(),
        fallbackDuration: Duration(seconds: recording.duration),
      );
    }
    final override = _currentPosition;
    if (override != null) {
      return override;
    }
    final cast = _castSession;
    if (cast == null) {
      return Duration(seconds: recording.position);
    }
    var position = Duration(seconds: cast.position);
    if (cast.isPlaying && cast.position == _castReported) {
      // Never further than one report interval ahead of what was reported.
      final elapsed = DateTime.now().difference(_castReportedAt);
      position += elapsed < _castReportInterval ? elapsed : _castReportInterval;
    }
    return position;
  }

  static const _castReportInterval = Duration(seconds: 5);

  /// Remembers when the reported position last changed, for interpolation.
  void _onCastSession(AsyncValue<TvSession>? previous, AsyncValue<TvSession> next) {
    final session = next.value;
    if (session != null && session.position != _castReported) {
      _castReported = session.position;
      _castReportedAt = DateTime.now();
    }
  }

  /// The session of the television this screen casts to, as last polled.
  TvSession? get _castSession {
    final id = _castSessionId;
    return id == null ? null : ref.read(tvSessionStateProvider(id)).value;
  }

  /// Shows manual seek dialog with hour, minute, second inputs
  void _showManualSeekDialog(BuildContext context, RecordingInfo recording) {
    final currentPos = _getCurrentPosition(recording);
    final maxDuration = _effectiveDuration(recording);

    int hours = currentPos.inHours;
    int minutes = currentPos.inMinutes.remainder(60);
    int seconds = currentPos.inSeconds.remainder(60);

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return DialogShortcuts(child: StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(AppLocalizations.of(context)!.seekToPosition),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${AppLocalizations.of(context)!.duration}: ${_formatTimePosition(maxDuration)}'),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      // Hours
                      Column(
                        children: [
                          Text(AppLocalizations.of(context)!.hours),
                          SizedBox(
                            height: 120,
                            width: 80,
                            child: WheelChooser.integer(
                              onValueChanged: (value) => setDialogState(() => hours = value),
                              initValue: hours,
                              minValue: 0,
                              maxValue: 23,
                              step: 1,
                            ),
                          ),
                        ],
                      ),
                      // Minutes
                      Column(
                        children: [
                          Text(AppLocalizations.of(context)!.minutes),
                          SizedBox(
                            height: 120,
                            width: 80,
                            child: WheelChooser.integer(
                              onValueChanged: (value) => setDialogState(() => minutes = value),
                              initValue: minutes,
                              minValue: 0,
                              maxValue: 59,
                              step: 1,
                            ),
                          ),
                        ],
                      ),
                      // Seconds
                      Column(
                        children: [
                          Text(AppLocalizations.of(context)!.seconds),
                          SizedBox(
                            height: 120,
                            width: 80,
                            child: WheelChooser.integer(
                              onValueChanged: (value) => setDialogState(() => seconds = value),
                              initValue: seconds,
                              minValue: 0,
                              maxValue: 59,
                              step: 1,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    AppLocalizations.of(context)!.selectedPosition(_formatTimePosition(Duration(hours: hours, minutes: minutes, seconds: seconds))),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(AppLocalizations.of(context)!.cancel),
                ),
                TextButton(
                  autofocus: isDesktopKeyboardPlatform,
                  onPressed: () {
                    final targetPosition = Duration(hours: hours, minutes: minutes, seconds: seconds);
                    if (targetPosition <= maxDuration) {
                      _seek(targetPosition);
                      Navigator.of(context).pop();
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(AppLocalizations.of(context)!.positionExceedsVideoDuration)),
                      );
                    }
                  },
                  child: Text(AppLocalizations.of(context)!.seek),
                ),
              ],
            );
          },
        ));
      },
    );
  }

  (Download? local, Download? ready, Download? playable, Download? stale) _findAppropriateDownloads(List<Download> downloads) =>
      findAppropriateDownloads(downloads);

  Future<void> _pullRefresh({bool force = false, bool refreshTags = false}) async {
    if (!mounted) return;
    final mutationNotifier = ref.read(recordingMutationProvider.notifier);
    int? epoch;
    bool Function()? shouldCommit;

    if (!force) {
      if (mutationNotifier.isPending(widget.id)) {
        AppLoggers.ui.d('Skip periodic pull details while mutation is pending for ${widget.id}');
        return;
      }
      epoch = mutationNotifier.mutationEpoch(widget.id);
      shouldCommit = () =>
          mutationNotifier.mutationEpoch(widget.id) == epoch &&
          !mutationNotifier.isPending(widget.id);
    }

    getMpvPlaybackPosition(_mpvSocketPath, (double? pos) {
      AppLoggers.player.d('MPV current position: $pos');
      if (pos != null) {
        _sendPosition(widget.id, Duration(seconds: pos.toInt()), false);
      }
    });
    await ref
        .read(recordingProvider(widget.id).notifier)
        .refreshFromServer(shouldCommit: shouldCommit);
    if (!mounted) return;
    if (shouldCommit != null && !shouldCommit()) return;
    await ref.read(downloadsProvider(widget.id).notifier).refreshFromServer();
    if (!mounted) return;

    if (refreshTags || (force && (ref.read(tagsProvider).value?.isOffline ?? false))) {
      try {
        await ref.read(tagsProvider.notifier).refreshFromServer();
      } catch (e, s) {
        AppLoggers.ui.w('Failed to refresh tag catalog from MediaDetailsView', error: e, stackTrace: s);
      }
      if (!mounted) return;
    }

    // Reset local position after server refresh
    setState(() {
      _currentPosition = null;
    });
  }

  /// Opens the unified receiver picker on native platforms, or falls back to
  /// the direct Browser TV flow on Web.
  Future<void> _castToReceiver(RecordingInfo recording) async {
    final downloads = ref.read(downloadsProvider(recording.id)).value;
    final (_, ready, _, _) = _findAppropriateDownloads(downloads ?? <Download>[]);

    if (ready == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.tvNoReadyDownload)));
      }
      return;
    }

    if (!ref.read(castSupportedProvider)) {
      await _castToTv(recording);
      return;
    }

    final choice = await CastPickerView.show(context, recordingId: recording.id);
    if (choice == null || !mounted) {
      return;
    }

    switch (choice) {
      case CastPickerChromecast(:final device):
        if (mediaDetailsPlayerPlaying()) {
          await mediaDetailsPauseLocalPlayer();
        }
        if (_castSessionId != null) {
          await _stopCasting(disconnect: false);
        }
        if (!mounted) return;
        await ref.read(chromecastSessionProvider.notifier).castRecording(
              device: device,
              recording: recording,
              download: ready,
              startPosition: _getCurrentPosition(recording),
            );
      case CastPickerBrowserTv(:final session):
        if (ref.read(chromecastSessionProvider).isConnected) {
          await ref.read(chromecastSessionProvider.notifier).disconnect();
        }
        if (mediaDetailsPlayerPlaying()) {
          await mediaDetailsPauseLocalPlayer();
        }
        if (!mounted) return;
        setState(() => _castSessionId = session.id);
        _listenToCastSession(session.id);
        await _castCommand(TvCommand.play(ready.id, position: _getCurrentPosition(recording).inSeconds));
      case CastPickerDisconnectChromecast():
        await _stopChromecast(disconnect: true);
    }
  }

  Future<void> _stopChromecast({required bool disconnect}) async {
    final notifier = ref.read(chromecastSessionProvider.notifier);
    final last = disconnect ? await notifier.disconnect() : await notifier.stopCasting();
    if (!mounted) {
      return;
    }
    if (last != null) {
      setState(() {
        _currentPosition = last;
      });
    }
    await _pullRefresh(force: true);
  }

  void _onChromecastSessionChange(ChromecastSessionState? previous, ChromecastSessionState next) {
    if (!mounted) return;
    final notice = next.terminalNotice;
    if (notice != null && next.terminalNoticeSeq != (previous?.terminalNoticeSeq ?? 0)) {
      final l10n = AppLocalizations.of(context)!;
      final text = _chromecastErrorText(l10n, notice);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
      ref.read(chromecastSessionProvider.notifier).clearTerminalNotice();
    }
  }

  String _chromecastErrorText(AppLocalizations l10n, CastErrorKind error, {String? details}) {
    final base = switch (error) {
      CastErrorKind.connectionFailed => l10n.castErrorConnectionFailed,
      CastErrorKind.launchFailed => l10n.castErrorLaunchFailed,
      CastErrorKind.unsupportedMedia => l10n.castErrorUnsupportedMedia,
      CastErrorKind.playbackFailed => l10n.castErrorPlaybackFailed,
      CastErrorKind.connectionLost => l10n.castErrorConnectionLost,
      CastErrorKind.takenOver => l10n.castErrorTakenOver,
    };
    final trimmed = details?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      return '$base ($trimmed)';
    }
    return base;
  }

  String _chromecastStatusText(AppLocalizations l10n, ChromecastSessionState cc) {
    final deviceName = cc.device?.name ?? 'Chromecast';
    return switch (cc.phase) {
      CastPlaybackPhase.connecting => l10n.castStatusConnecting(deviceName),
      CastPlaybackPhase.launching || CastPlaybackPhase.loading => l10n.castStatusLoading(deviceName),
      CastPlaybackPhase.buffering => l10n.castStatusBuffering(deviceName),
      CastPlaybackPhase.playing => l10n.castStatusPlaying(deviceName),
      CastPlaybackPhase.paused => l10n.castStatusPaused(deviceName),
      CastPlaybackPhase.idle || CastPlaybackPhase.error || CastPlaybackPhase.disconnected => l10n.castStatusReady(deviceName),
    };
  }

  Widget _chromecastStatusLine(BuildContext context, ChromecastSessionState cc) {
    final l10n = AppLocalizations.of(context)!;
    final error = cc.error;
    final errorStyle = TextStyle(color: Theme.of(context).colorScheme.error);
    return Padding(
      key: const ValueKey('chromecast_status_line'),
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cast_connected, size: 18),
              const SizedBox(width: 8),
              Text(_chromecastStatusText(l10n, cc), style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
          if (error != null) Text(_chromecastErrorText(l10n, error, details: cc.errorDetails), style: errorStyle),
          if (cc.volume != null && cc.volume!.isAdjustable)
            _ChromecastVolumeBar(
              volume: cc.volume!,
              onVolumeChanged: (level) => ref.read(chromecastSessionProvider.notifier).setVolume(level),
              onToggleMute: () => ref.read(chromecastSessionProvider.notifier).toggleMute(),
            ),
        ],
      ),
    );
  }

  /// Casting needs a file the server holds: a television cannot reach a copy
  /// that lives on this device. A paired session is remembered by the server,
  /// so pairing is asked for only when none is live.
  Future<void> _castToTv(RecordingInfo recording) async {
    final downloads = ref.read(downloadsProvider(recording.id)).value;
    final (_, ready, _, _) = _findAppropriateDownloads(downloads ?? <Download>[]);

    if (ready == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.tvNoReadyDownload)));
      }
      return;
    }

    TvSession? session;
    try {
      final sessions = await ref.read(tvSessionsProvider.future);
      for (final s in sessions) {
        if (s.isLive) {
          session = s;
          break;
        }
      }
    } catch (e, st) {
      AppLoggers.api.w('Failed to list tv sessions', error: e, stackTrace: st);
    }

    if (!mounted) {
      return;
    }

    session ??= await TvPairingView.show(context);
    if (session == null || !mounted) {
      return;
    }

    // One picture at a time: local playback stops where the television takes over.
    if (mediaDetailsPlayerPlaying()) {
      await mediaDetailsPauseLocalPlayer();
    }

    setState(() => _castSessionId = session!.id);
    _listenToCastSession(session.id);

    // The television continues from what this screen shows, so switching to it
    // does not jump.
    await _castCommand(TvCommand.play(ready.id, position: _getCurrentPosition(recording).inSeconds));
  }

  /// A television already casting this recording — the screen was left and
  /// opened again — is taken over without restarting it.
  Future<void> _adoptCastSession() async {
    if (ref.read(chromecastSessionProvider).controlsRecording(widget.id)) {
      return;
    }
    if (_castSessionId != null) {
      return;
    }
    try {
      final sessions = await ref.read(tvSessionsProvider.future);
      for (final s in sessions) {
        if (s.isLive && s.recordingId == widget.id && !s.isIdle) {
          if (mounted) {
            setState(() => _castSessionId = s.id);
            _listenToCastSession(s.id);
          }
          return;
        }
      }
    } catch (e, st) {
      AppLoggers.api.w('Failed to list tv sessions', error: e, stackTrace: st);
    }
  }

  Future<void> _castCommand(TvCommand cmd) async {
    final id = _castSessionId;
    if (id == null) {
      return;
    }
    try {
      await ref.read(tvSessionStateProvider(id).notifier).command(cmd);
    } catch (e, st) {
      AppLoggers.api.w('The television refused a command', error: e, stackTrace: st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.tvCommandFailed)));
      }
    }
  }

  /// The play button while casting: start the recording on an idle television,
  /// otherwise pause or resume it.
  Future<void> _castPlayPause(Download? ready) async {
    final session = _castSession;
    if (session == null) {
      return;
    }
    if (session.isIdle || session.recordingId != widget.id) {
      if (ready != null) {
        final recording = ref.read(recordingProvider(widget.id)).value;
        await _castCommand(TvCommand.play(ready.id, position: recording == null ? null : _getCurrentPosition(recording).inSeconds));
      }
      return;
    }
    await _castCommand(TvCommand(type: session.isPlaying ? TvCommandType.pause : TvCommandType.resume));
  }

  /// Hands playback back to this device at the frame the television shows: the
  /// television is paused first, so the position it reports is exact, and that
  /// position is stored before the television lets the recording go — a stopped
  /// session no longer records positions for it.
  Future<void> _stopCasting({required bool disconnect}) async {
    final id = _castSessionId;
    if (id == null) {
      return;
    }
    final notifier = ref.read(tvSessionStateProvider(id).notifier);
    Duration? last;

    try {
      final session = _castSession;
      if (session != null && session.isLive && session.recordingId == widget.id) {
        var current = session;
        if (current.isPlaying) {
          await notifier.command(TvCommand(type: TvCommandType.pause));
          final deadline = DateTime.now().add(const Duration(seconds: 2));
          while (DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 200));
            current = await ref.read(tvSessionStateProvider(id).future);
            if (current.phase == TvPhase.paused) {
              break;
            }
          }
        }
        last = Duration(seconds: current.position);
        await ref.read(putPositionProvider(widget.id, last, false).future);
      }
      if (disconnect) {
        await notifier.end();
      } else if (session != null && session.isLive) {
        await notifier.command(TvCommand(type: TvCommandType.stop));
      }
    } catch (e, st) {
      // The television may be gone; control returns to this device regardless.
      AppLoggers.api.w('Failed to stop casting cleanly', error: e, stackTrace: st);
    }

    ref.invalidate(tvSessionsProvider);
    if (!mounted) {
      return;
    }
    setState(() {
      _castSessionId = null;
      if (last != null) {
        _currentPosition = last;
      }
    });
    _castSessionSubscription?.close();
    _castSessionSubscription = null;
    await _pullRefresh(force: true);
  }

  String _castStatus(AppLocalizations l10n, AsyncValue<TvSession> session) {
    final s = session.value;
    if (s == null) {
      return session.hasError ? l10n.tvSessionLost : l10n.tvStatusLoading;
    }
    if (!s.connected) {
      return l10n.tvStatusDisconnected;
    }
    switch (s.phase) {
      case TvPhase.playing:
        return l10n.tvStatusPlaying;
      case TvPhase.paused:
        return l10n.tvStatusPaused;
      case TvPhase.loading:
        return l10n.tvStatusLoading;
      default:
        return l10n.tvStatusReady;
    }
  }

  Widget _castStatusLine(BuildContext context, AsyncValue<TvSession> session) {
    final l10n = AppLocalizations.of(context)!;
    final error = session.value?.error;
    final errorStyle = TextStyle(color: Theme.of(context).colorScheme.error);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cast_connected, size: 18),
              const SizedBox(width: 8),
              Text(_castStatus(l10n, session), style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
          if (error != null) Text(error.code == TvErrorCode.unsupportedMedia ? l10n.tvErrorUnsupportedMedia : l10n.tvErrorPlayback, style: errorStyle),
        ],
      ),
    );
  }

  Widget _castButton(RecordingInfo recording) {
    final l10n = AppLocalizations.of(context)!;
    final cc = ref.watch(chromecastSessionProvider);
    if (cc.controlsRecording(widget.id)) {
      return PopupMenuButton<bool>(
        key: const ValueKey('chromecast_connected_menu'),
        icon: const Icon(Icons.cast_connected),
        tooltip: l10n.tvCast,
        onSelected: (disconnect) => _stopChromecast(disconnect: disconnect),
        itemBuilder: (context) => [
          PopupMenuItem(value: false, child: Text(l10n.tvStop)),
          PopupMenuItem(value: true, child: Text(l10n.tvDisconnect)),
        ],
      );
    }
    if (_castSessionId == null) {
      return IconButton(
        key: const ValueKey('cast_action_button'),
        icon: const Icon(Icons.cast),
        tooltip: l10n.tvCast,
        onPressed: () => _castToReceiver(recording),
      );
    }
    return PopupMenuButton<bool>(
      icon: const Icon(Icons.cast_connected),
      tooltip: l10n.tvCast,
      onSelected: (disconnect) => _stopCasting(disconnect: disconnect),
      itemBuilder: (context) => [
        PopupMenuItem(value: false, child: Text(l10n.tvStop)),
        PopupMenuItem(value: true, child: Text(l10n.tvDisconnect)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ChromecastSessionState>(chromecastSessionProvider, _onChromecastSessionChange);
    final recording = ref.watch(recordingProvider(widget.id));
    // final downloads = ref.watch(listDownloadsProvider(widget.id));
    // if (downloads.hasValue && recording.hasValue) {
    //   var (ready, _) = _findAppropriateDownloads(downloads.requireValue);
    //   if (ready != null && _shouldPlay) {
    //     _recordView(context, recording.requireValue, ready);
    //     _shouldPlay = false;
    //   }
    // }
    return ScreenShortcuts(
      shortcuts: <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.backspace, includeRepeats: false): BackIntent(),
        SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): BackIntent(),
        SingleActivator(LogicalKeyboardKey.keyR): RefreshIntent(),
        SingleActivator(LogicalKeyboardKey.f5): RefreshIntent(),
        SingleActivator(LogicalKeyboardKey.keyV): ToggleSeenIntent(),
        SingleActivator(LogicalKeyboardKey.keyH): ToggleHiddenIntent(),
        if (isDesktopKeyboardPlatform) ...{
          SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): PlayRecordingIntent(),
          SingleActivator(LogicalKeyboardKey.space, includeRepeats: false): PlayRecordingIntent(),
          SingleActivator(LogicalKeyboardKey.keyD, includeRepeats: false): DownloadRecordingIntent(),
          SingleActivator(LogicalKeyboardKey.delete, includeRepeats: false): DeleteLocalRecordingIntent(),
          SingleActivator(LogicalKeyboardKey.keyO): OpenInBrowserIntent(),
          SingleActivator(LogicalKeyboardKey.keyC): CastRecordingIntent(),
        },
      },
      ignoreWhenActivateFocused: const {PlayRecordingIntent},
      actions: <Type, Action<Intent>>{
          BackIntent: CallbackAction<BackIntent>(
            onInvoke: (BackIntent intent) {
              Navigator.of(context).pop(true);
              return null;
            },
          ),
          RefreshIntent: CallbackAction<RefreshIntent>(
            onInvoke: (RefreshIntent intent) {
              _pullRefresh(force: true, refreshTags: true);
              return null;
            },
          ),
          ToggleSeenIntent: CallbackAction<ToggleSeenIntent>(
            onInvoke: (ToggleSeenIntent intent) async {
              if (recording.hasValue) {
                _toggleSeen(recording.requireValue);
              }
              return null;
            },
          ),
          ToggleHiddenIntent: CallbackAction<ToggleHiddenIntent>(
            onInvoke: (ToggleHiddenIntent intent) async {
              if (recording.hasValue) {
                _toggleHidden(recording.requireValue);
              }
              return null;
            },
          ),
        PlayRecordingIntent: CallbackAction<PlayRecordingIntent>(onInvoke: (_) {
          if (recording.hasValue) {
            final downloads = ref.read(downloadsProvider(widget.id));
            if (downloads.hasValue) {
              _play(context, recording.requireValue, downloads);
            }
          }
          return null;
        }),
        DownloadRecordingIntent: CallbackAction<DownloadRecordingIntent>(onInvoke: (_) {
          if (!UniversalPlatform.isWeb && recording.hasValue) {
            final downloads = ref.read(downloadsProvider(widget.id));
            if (downloads.hasValue && downloads.requireValue.isNotEmpty) {
              final (_, ready, _, stale) = _findAppropriateDownloads(downloads.requireValue);
              if (ready != null && ready.fullPathMedia == null) {
                downloadFile(context, ready);
              } else if (stale != null) {
                _startPreparation(context, stale.formatId);
              } else {
                final fresh = downloads.requireValue.where((d) => d.status == 'new').toList();
                if (fresh.isNotEmpty) _startPreparation(context, fresh.first.formatId);
              }
            }
          }
          return null;
        }),
        DeleteLocalRecordingIntent: CallbackAction<DeleteLocalRecordingIntent>(onInvoke: (_) {
          if (recording.hasValue) {
            final downloads = ref.read(downloadsProvider(widget.id));
            if (downloads.hasValue) {
              final localFiles = downloads.requireValue.where((d) => d.fullPathMedia != null).toList();
              if (localFiles.isNotEmpty) {
                _confirmLocalDownloadDelete(context, localFiles);
              }
            }
          }
          return null;
        }),
        OpenInBrowserIntent: CallbackAction<OpenInBrowserIntent>(onInvoke: (_) {
          if (recording.hasValue) {
            launchUrlString(recording.requireValue.webpageUrl);
          }
          return null;
        }),
        CastRecordingIntent: CallbackAction<CastRecordingIntent>(onInvoke: (_) {
          if (recording.hasValue) {
            _castToReceiver(recording.requireValue);
          }
          return null;
        }),
      },
      help: [
        ShortcutHelpEntry('Esc / Backspace', AppLocalizations.of(context)!.goBackOrClose),
        ShortcutHelpEntry('Enter / Space', AppLocalizations.of(context)!.playOrPause),
        ShortcutHelpEntry('d', AppLocalizations.of(context)!.downloadToLocalStorage),
        ShortcutHelpEntry('Delete', AppLocalizations.of(context)!.deleteLocalFile),
        ShortcutHelpEntry('o', AppLocalizations.of(context)!.openRecordingInBrowser),
        ShortcutHelpEntry('c', AppLocalizations.of(context)!.tvCast),
        ShortcutHelpEntry('r / F5', AppLocalizations.of(context)!.refreshRecord),
        ShortcutHelpEntry('v / h', '${AppLocalizations.of(context)!.markAsSeen} / ${AppLocalizations.of(context)!.hideRecording}'),
      ],
          child: Scaffold(
            appBar: AppBar(
              title: recording.hasValue ? Text(recording.requireValue.title) : Text(AppLocalizations.of(context)!.loadingInfo),
              actions: [
                if (recording.hasValue) _castButton(recording.requireValue),
                IconButton(
                  icon: _cleanServerMediaIcon,
                  tooltip: AppLocalizations.of(context)!.cleanAllDownloadedContentOnServer,
                  onPressed: () {
                    if (recording.hasValue) {
                      confirmDialog(context, AppLocalizations.of(context)!.areYouSure, AppLocalizations.of(context)!.deleteAllFilesOnServer, () {
                        ref.read(deleteRecordingDownloadsContentProvider(recording.requireValue.id));
                        _pullRefresh(force: true);
                        Navigator.pop(context);
                      });
                    }
                  },
                ),
                IconButton(
                  icon: _cleanDownloadedMediaIcon,
                  tooltip: AppLocalizations.of(context)!.cleanAllDownloadedMediaFromDevice,
                  onPressed: () {
                    confirmDialog(context, AppLocalizations.of(context)!.areYouSure, AppLocalizations.of(context)!.deleteAllLocalFilesOnDevice, () {
                      ref.read(downloadsProvider(widget.id).notifier).cleanAll();
                      Navigator.pop(context);
                    });
                  },
                ),
                _addSeenButton(recording),
                _addHiddenButton(recording),
                IconButton(
                  icon: const Icon(Icons.refresh),
                  tooltip: AppLocalizations.of(context)!.refreshRecord,
                  onPressed: () => _pullRefresh(force: true, refreshTags: true),
                ),
                IconButton(
                  icon: const Icon(Icons.settings),
                  tooltip: AppLocalizations.of(context)!.settings,
                  onPressed: () {
                    Navigator.restorablePushNamed(context, SettingsView.routeName);
                  },
                ),
              ],
            ),
            body: Stack(
              children: [
                // Visibility(visible: recording.isLoading, child: const LinearProgressIndicator()),
                SingleChildScrollView(
                  child: _buildRecording(recording),
                ),
              ],
        ),
      ),
    );
  }

  Widget _buildRecording(AsyncValue<RecordingInfo> recording) {
    if (!recording.hasValue) {
      return Center(child: Text(AppLocalizations.of(context)!.loading));
    }

    if (recording.hasError) {
      return ErrorWidget(recording.error!);
    }

    return _buildForm(context, recording.requireValue);
  }

  Widget _buildForm(BuildContext context, RecordingInfo recording) {
    final downloads = ref.watch(downloadsProvider(recording.id));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeader(context, recording),
        _buildTags(context, recording),
        _buildPreview(context, recording, downloads),
        if (_showTables && downloads.hasValue) ...[
          _localDownloadsTable(context, recording, downloads.requireValue),
          Center(
            child: DownloadsTable(
              recording: recording,
              downloads: downloads.requireValue,
              recordView: _recordView,
              startPreparation: _startPreparation,
              buildActions: _buildActions,
            ),
          ),
        ] else if (_showTables)
          Text(AppLocalizations.of(context)!.downloadsInfoIsLoading)
        else
          const SizedBox(height: 100), // Placeholder during animation
        if (_showTables && recording.formats != null && recording.formats!.isNotEmpty)
          Align(
            alignment: Alignment.center,
            child: IntrinsicWidth(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
                child: ExpansionTile(
                  title: Text(
                    AppLocalizations.of(context)!.availableFormats,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  subtitle: Text(
                    AppLocalizations.of(context)!.formatsCount(recording.formats!.length),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  initiallyExpanded: false,
                  onExpansionChanged: (expanded) {
                    setState(() {
                      _formatsExpanded = expanded;
                    });
                  },
                  children: [
                    if (_formatsExpanded)
                      FormatsTable(
                        recording: recording,
                        startPreparation: _startPreparation,
                      )
                    else
                      const SizedBox.shrink(),
                  ],
                ),
              ),
            ),
          )
        else if (_showTables)
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Text(AppLocalizations.of(context)!.noFormatsForRecord),
          )
        else
          const SizedBox(height: 50), // Placeholder during animation
      ],
    );
  }

  Widget _buildHeader(BuildContext context, RecordingInfo recording) {
    return Center(
      child: InkWell(
        onTap: () async => await launchUrlString(recording.webpageUrl),
        child: Padding(
          padding: const EdgeInsets.all(8.0),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("${recording.id}: ${recording.title}", style: Theme.of(context).textTheme.bodyLarge),
                Text("${recording.uploader} • ${recording.extractor}"),
                Text(AppLocalizations.of(context)!
                    .createdAtWithDate(formatDateLong(recording.createdAt), since(recording.createdAt, false, Localizations.localeOf(context).languageCode))),
                Text(AppLocalizations.of(context)!
                    .updatedAtWithDate(formatDateLong(recording.updatedAt), since(recording.updatedAt, false, Localizations.localeOf(context).languageCode))),
                Row(
                  children: [
                    Text(recording.webpageUrl, style: const TextStyle(overflow: TextOverflow.fade, decoration: TextDecoration.underline, color: Colors.blue)),
                    IconButton(
                      icon: copyURLIcon,
                      tooltip: AppLocalizations.of(context)!.copyVideoUrlToClipboard,
                      onPressed: () => copyToClipboard(context, recording.webpageUrl),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTags(BuildContext context, RecordingInfo recording) {
    final l10n = AppLocalizations.of(context)!;
    final tagsState = ref.watch(tagsProvider).value ?? const TagsState();
    final isMutating = ref.watch(
      recordingMutationProvider.select((m) => m[recording.id]?.isNotEmpty ?? false),
    );
    final isWeb = isProgressJournalWebPlatform();
    // On native builds, tag edits queue locally in ProgressJournalNotifier and
    // stay enabled while offline; on Web, tag editing remains online-only.
    final canEdit = tagsState.supported && (!isWeb || !tagsState.isOffline) && !isMutating;

    return Padding(
      key: const ValueKey('media_details_tags_section'),
      padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 4.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8.0,
            runSpacing: 4.0,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final tag in recording.tags)
                InputChip(
                  label: Text(tag.name),
                  deleteButtonTooltipMessage: l10n.removeTagTooltip,
                  onDeleted: canEdit ? () => _detachTag(recording, tag) : null,
                ),
              if (tagsState.supported)
                ActionChip(
                  label: Text(l10n.addTag),
                  onPressed: canEdit ? () => _openTagPicker(recording) : null,
                ),
              RecordingMutationIndicator(recordingId: recording.id),
            ],
          ),
          if (!tagsState.supported)
            Padding(
              padding: const EdgeInsets.only(top: 4.0),
              child: Text(
                l10n.tagsUnsupportedNotice,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            )
          else if (tagsState.isOffline)
            Padding(
              padding: const EdgeInsets.only(top: 4.0),
              child: Text(
                isWeb ? l10n.tagsOfflineNotice : l10n.tagsOfflineSyncHint,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ),
        ],
      ),
    );
  }

  /// Play on this device, or — while casting — play or pause the receiver.
  void _play(BuildContext context, RecordingInfo recording, AsyncValue<List<Download>> downloads) {
    final cc = ref.read(chromecastSessionProvider);
    if (cc.controlsRecording(widget.id)) {
      unawaited(ref.read(chromecastSessionProvider.notifier).togglePlayPause());
      return;
    }
    var (local, ready, playable, stale) = downloads.hasValue ? _findAppropriateDownloads(downloads.requireValue) : (null, null, null, null);
    if (_castSessionId != null) {
      _castPlayPause(ready);
    } else if (local != null) {
      _recordView(context, recording, local);
    } else if (ready != null) {
      _recordView(context, recording, ready);
    } else if (!UniversalPlatform.isWeb && playable != null) {
      _recordView(context, recording, playable);
    } else if (stale != null) {
      _startPreparation(context, stale.formatId);
    }
  }

  Widget _buildPreview(BuildContext context, RecordingInfo recording, AsyncValue<List<Download>> downloads) {
    final castId = _castSessionId;
    // The manual subscription (attached after session discovery) keeps position
    // updates flowing when this route is covered by an opaque route.
    final cast = castId == null ? null : ref.watch(tvSessionStateProvider(castId));
    final cc = ref.watch(chromecastSessionProvider);
    final ccControls = cc.controlsRecording(widget.id);
    final castPlaying = ccControls ? cc.isPlaying : (cast?.value?.isPlaying ?? false);
    final totalDuration = _effectiveDuration(recording);
    final l10n = AppLocalizations.of(context)!;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: InkWell(
          onTap: () => _play(context, recording, downloads),
          child: Column(
            children: [
              _ChromecastPlaybackTicker(
                active: ccControls && cc.isPlaying,
                builder: (context) {
                  final pos = _getCurrentPosition(recording);
                  return Column(
                    children: [
                      SizedBox(
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            createThumb(
                              ref,
                              recording.thumbnailUrl,
                              // Decode to screen width in physical pixels instead of the
                              // full source resolution — avoids a decode spike on the
                              // first detail frame during the transition.
                              cacheWidth: (MediaQuery.of(context).size.width * MediaQuery.of(context).devicePixelRatio).round(),
                            ),
                            // Current position display (top center)
                            Positioned(
                              top: 16,
                              left: 0,
                              right: 0,
                              child: Center(
                                child: GestureDetector(
                                  onTap: () => _showManualSeekDialog(context, recording),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: Colors.black54,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      _formatTimePosition(pos),
                                      style: Theme.of(context).textTheme.titleLarge?.copyWith(color: Colors.white),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            // Rewind indicator overlay (center)
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 500),
                              child: Text(
                                _rewinding != Duration.zero ? _formatDuration(_rewinding) : "",
                                style: Theme.of(context).textTheme.titleLarge?.copyWith(color: Colors.white),
                                key: ValueKey(_rewinding),
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Progress bar similar to recording_play.dart
                      ProgressBar(
                        progressBarColor: MediaPlayerTheme.getProgressBarColor(context),
                        timeLabelLocation: TimeLabelLocation.sides,
                        progress: pos,
                        total: totalDuration,
                        timeLabelType: TimeLabelType.remainingTime,
                        onSeek: (position) {
                          _seek(position);
                        },
                      ),
                    ],
                  );
                },
              ),
              // Control buttons similar to recording_play.dart
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onLongPress: () {
                      _rewind(-const Duration(minutes: 5));
                    },
                    onPressed: () {
                      _rewind(-const Duration(minutes: 1));
                    },
                    child: const Icon(Icons.fast_rewind),
                  ),
                  TextButton(
                    onLongPress: () {
                      _rewind(-const Duration(seconds: 30));
                    },
                    onPressed: () {
                      _rewind(-const Duration(seconds: 15));
                    },
                    child: const Icon(Icons.fast_rewind),
                  ),
                  TextButton(
                    onPressed: () => _play(context, recording, downloads),
                    child: Tooltip(
                      message: castPlaying ? l10n.tvPause : l10n.tvPlay,
                      child: Icon(castPlaying ? Icons.pause : Icons.play_arrow),
                    ),
                  ),
                  TextButton(
                    onLongPress: () {
                      _rewind(const Duration(seconds: 30));
                    },
                    onPressed: () {
                      _rewind(const Duration(seconds: 15));
                    },
                    child: const Icon(Icons.fast_forward),
                  ),
                  TextButton(
                    onLongPress: () {
                      _rewind(const Duration(minutes: 5));
                    },
                    onPressed: () {
                      _rewind(const Duration(minutes: 1));
                    },
                    child: const Icon(Icons.fast_forward),
                  ),
                ],
              ),
              if (ccControls) _chromecastStatusLine(context, cc) else if (cast != null) _castStatusLine(context, cast),
            ],
          ),
        ),
      ),
    );
  }

  Widget _localDownloadsTable(BuildContext context, RecordingInfo recording, List<Download> downloads) {
    final downloadTasks = ref.watch(localDTProvider.select((value) {
      return <String, LocalDownloadTask>{
        for (final d in downloads)
          if (value.containsKey(d.id)) d.id: value[d.id]!
      };
    }));

    if (downloadTasks.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.all(8.0),
      child: Column(
        children: [for (final dt in downloadTasks.values) LocalDownloadProgress(task: dt)],
      ),
    );
  }

  Future<void> _confirmLocalDownloadDelete(BuildContext context, List<Download> files) async {
    final l10n = AppLocalizations.of(context)!;
    Download? selected;
    if (files.length == 1) {
      selected = files.single;
    } else {
      selected = await showDialog<Download>(
        context: context,
        builder: (dialogContext) {
          Download? choice;
          return StatefulBuilder(
            builder: (context, setDialogState) => DialogShortcuts(
              child: AlertDialog(
                title: Text(l10n.deleteLocalFile),
                content: RadioGroup<Download>(
                  groupValue: choice,
                  onChanged: (value) => setDialogState(() => choice = value),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [for (final file in files) RadioListTile<Download>(value: file, title: Text(file.filename))],
                  ),
                ),
                actions: [
                  TextButton(autofocus: isDesktopKeyboardPlatform, onPressed: () => Navigator.pop(dialogContext), child: Text(l10n.cancel)),
                  TextButton(onPressed: choice == null ? null : () => Navigator.pop(dialogContext, choice), child: Text(l10n.continueButton)),
                ],
              ),
            ),
          );
        },
      );
    }
    if (selected == null || !context.mounted) return;

    confirmDialog(context, l10n.areYouSure, l10n.deleteLocalFileConfirmation(selected.filename), () {
      ref.read(downloadsProvider(widget.id).notifier).clean(selected!.id);
      Navigator.of(context).pop();
    });
  }

  Future<void> _startPreparation(BuildContext context, String format) async {
    ref.read(newDownloadProvider(widget.id, format).future).then((d) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(AppLocalizations.of(context)!.preparationStarting(d.formatId)),
      ));
    }).catchError((err) {
      if (!context.mounted) return;
      showDialog(
          context: context,
          barrierDismissible: true,
          builder: (BuildContext context) => DialogShortcuts(child: Dialog(
                child: Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Text(err.toString())))));
    });
  }

  Future<void> _recordView(BuildContext context, RecordingInfo recording, Download d) async {
    if (ref.read(chromecastSessionProvider).controlsRecording(recording.id)) {
      await ref.read(chromecastSessionProvider.notifier).stopCasting();
    }
    final source = await _playbackSource(d);
    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (BuildContext context) => RecordingViewMediaKitHandler(recording: recording, download: d, source: source)),
    );
  }

  /// The URL a playback reads from when "Download while playing" is on: the playback download's, which is downloaded
  /// once and played from as it arrives. `null` keeps today's paths — the local file when there is one, the server's URL
  /// with the setting off or on the web, and the stream-then-switch while an explicit download of the file runs.
  Future<Uri?> _playbackSource(Download d) async {
    if (UniversalPlatform.isWeb || d.fullPathMedia != null) return null;
    final settings = await ref.read(settingsProvider.future);
    if (!settings.downloadWhilePlaying) return null;
    final playback = ref.read(playbackDownloadsProvider.notifier);
    final task = ref.read(localDTProvider)[d.id];
    final explicitRunning = task != null && task.status != null && !task.status!.isFinalState && !playback.owns(d.id);
    if (explicitRunning) return null;
    try {
      final url = await playback.open(d);
      return url.toString() == d.url ? null : url;
    } catch (e, s) {
      AppLoggers.download.e('Playback download of ${d.id} could not start; streaming instead', error: e, stackTrace: s);
      return null;
    }
  }

  Widget _buildActions(
    BuildContext context,
    RecordingInfo recording,
    Download d,
  ) {
    final hasLocalFile = d.fullPathMedia != null;
    final isReady = d.status == "ready";

    final actions = <Widget>[];

    AppLoggers.media.d('Building actions for download with status: ${d.status}, hasLocalFile: $hasLocalFile');

    // 1. Кнопка подготовки/прогресса/просмотра серверного файла
    switch (d.status) {
      case "stale":
      case "new":
        actions.add(IconButton(
          onPressed: () {
            _startPreparation(context, d.formatId);
          },
          tooltip: AppLocalizations.of(context)!.downloadServerFormat,
          icon: downloadFormatIcon,
        ));
      case "in_progress":
        actions.add(Center(child: CircularProgressIndicator(value: d.progressByLastLine())));
        if (!UniversalPlatform.isWeb && d.playable) {
          actions.add(
            IconButton(
              onPressed: () {
                _recordView(context, recording, d);
              },
              tooltip: AppLocalizations.of(context)!.openMediaKit,
              icon: const Icon(Icons.play_arrow),
            ),
          );
        }
      case "ready":
        // Показываем play для серверного файла всегда
        actions.add(
          IconButton(
            onPressed: () async {
              if (ref.read(chromecastSessionProvider).controlsRecording(recording.id)) {
                await ref.read(chromecastSessionProvider.notifier).stopCasting();
              }
              if (!context.mounted) return;
              Navigator.of(context).push(
                MaterialPageRoute(builder: (BuildContext context) => RecordingViewMediaKitHandler(recording: recording, download: d)),
              );
            },
            onLongPress: () async {
              if (UniversalPlatform.isLinux) {
                await Process.start("/usr/bin/flatpak-spawn",
                    <String>[_mpvPlayer, "--title=${recording.title}", "--start=${recording.position}", "--input-ipc-server=$_mpvSocketPath", d.url],
                    mode: ProcessStartMode.detached);
              }
            },
            tooltip: AppLocalizations.of(context)!.openMediaKit,
            icon: const Icon(Icons.flag_circle_outlined),
          ),
        );
      default:
    }

    // 2. Троеточие (PopupMenuButton)
    actions.add(PopupMenuButton(
        tooltip: AppLocalizations.of(context)!.doWithIt,
        icon: const Icon(Icons.more_vert),
        onSelected: (String choice) async {
          switch (choice) {
            case "copy":
              copyToClipboard(context, d.url);
            case "copy-curl":
              copyToClipboard(context, "curl '${d.url}' -o '${d.filename}'");
            case "mpv-play":
              await Process.start(
                  "/usr/bin/flatpak-spawn",
                  <String>[
                    _mpvPlayer,
                    "--start=${recording.position}",
                    "--title=${recording.title}",
                    "--input-ipc-server=$_mpvSocketPath",
                    d.fullPathMedia ?? d.url
                  ],
                  mode: ProcessStartMode.detached);
            case "mpv-play-horizontal-flip":
              await Process.start(
                  "/usr/bin/flatpak-spawn",
                  <String>[
                    _mpvPlayer,
                    "--vf=hflip",
                    "--start=${recording.position}",
                    "--title=${recording.title}",
                    "--input-ipc-server=$_mpvSocketPath",
                    d.fullPathMedia ?? d.url
                  ],
                  mode: ProcessStartMode.detached);
            case "default":
              await _openInExternalApp(context, d);
            case "open-location":
              await _openFileLocation(context, d);
            case "copy-to-downloads":
              await _copyToDownloads(context, d);
            case "share-file":
              if (d.fullPathMedia != null) {
                final file = File(d.fullPathMedia!);
                if (file.existsSync()) {
                  final box = context.findRenderObject() as RenderBox?;
                  await SharePlus.instance.share(ShareParams(
                    files: [XFile(d.fullPathMedia!)],
                    sharePositionOrigin: box != null ? box.localToGlobal(Offset.zero) & box.size : null,
                  ));
                }
              }
            case "server-delete":
              confirmDialog(context, AppLocalizations.of(context)!.areYouSure, AppLocalizations.of(context)!.deleteServerMediaFile, () {
                ref.read(deleteDownloadContentProvider(d.id));
                _pullRefresh(force: true);
                Navigator.pop(context);
              });
            case "local-delete":
              confirmDialog(context, AppLocalizations.of(context)!.areYouSure, AppLocalizations.of(context)!.deleteLocalDownloadedMediaFile, () {
                ref.read(downloadsProvider(recording.id).notifier).clean(d.id);
                Navigator.pop(context);
              });
            case "share-url":
              await SharePlus.instance.share(ShareParams(uri: Uri.parse(d.url)));
            case "download":
              if (UniversalPlatform.isWeb) {
                return;
              }
              downloadFile(context, d);
          }
          setState(() {});
        },
        itemBuilder: (BuildContext context) {
          final l10n = AppLocalizations.of(context)!;
          final isDesktop = !UniversalPlatform.isAndroid && !UniversalPlatform.isIOS && !UniversalPlatform.isWeb;
          var menuItems = <PopupMenuItem<String>>[];

          // Copy file link — isReady
          if (isReady) {
            menuItems.add(PopupMenuItem<String>(
              value: "copy",
              child: Row(children: [copyURLIcon, Expanded(child: Text(l10n.copyFileLinkToClipboard))]),
            ));
          }

          // Copy curl command — isReady
          if (isReady) {
            menuItems.add(PopupMenuItem<String>(
              value: "copy-curl",
              child: Row(children: [_copyCURLIcon, Expanded(child: Text(l10n.copyCurlCommandToClipboard))]),
            ));
          }

          // Play with mpv — Linux AND (isReady OR hasLocalFile)
          if (UniversalPlatform.isLinux && (isReady || hasLocalFile)) {
            menuItems.add(PopupMenuItem<String>(
              value: "mpv-play",
              child: Row(children: [_playMpvIcon, Expanded(child: Text(l10n.playWithEmbeddedMpvPlayer))]),
            ));
          }

          // Play with mpv (horizontal flip) — Linux AND (isReady OR hasLocalFile)
          if (UniversalPlatform.isLinux && (isReady || hasLocalFile)) {
            menuItems.add(PopupMenuItem<String>(
              value: "mpv-play-horizontal-flip",
              child: Row(children: [_playMpvIcon, _hFlipIcon, Expanded(child: Text(l10n.playWithEmbeddedMpvPlayerHorizontalFlip))]),
            ));
          }

          // Open in default app — isReady OR hasLocalFile
          if (isReady || hasLocalFile) {
            menuItems.add(PopupMenuItem<String>(
              value: "default",
              child: Row(children: [
                Icon(hasLocalFile ? Icons.open_in_new : Icons.open_in_browser),
                Expanded(child: Text(l10n.openInDefaultApplication)),
              ]),
            ));
          }

          // Copy to Downloads — hasLocalFile AND Android
          if (hasLocalFile && UniversalPlatform.isAndroid) {
            menuItems.add(PopupMenuItem<String>(
              value: "copy-to-downloads",
              child: Row(children: [const Icon(Icons.download), Expanded(child: Text(l10n.copyToDownloads))]),
            ));
          }

          // Share file — hasLocalFile AND iOS
          if (hasLocalFile && UniversalPlatform.isIOS) {
            menuItems.add(PopupMenuItem<String>(
              value: "share-file",
              child: Row(children: [const Icon(Icons.ios_share), Expanded(child: Text(l10n.shareFile))]),
            ));
          }

          // Open file location — hasLocalFile AND desktop
          if (hasLocalFile && isDesktop) {
            menuItems.add(PopupMenuItem<String>(
              value: "open-location",
              child: Row(children: [const Icon(Icons.folder_open), Expanded(child: Text(l10n.openFileLocation))]),
            ));
          }

          // Delete file on server — isReady
          if (isReady) {
            menuItems.add(PopupMenuItem<String>(
              value: "server-delete",
              child: Row(children: [_cleanServerMediaIcon, Expanded(child: Text(l10n.deleteFileOnServerAndFreeQuota))]),
            ));
          }

          // Delete local file — not Web AND hasLocalFile
          if (!UniversalPlatform.isWeb && hasLocalFile) {
            menuItems.add(PopupMenuItem<String>(
              value: "local-delete",
              child: Row(children: [_cleanDownloadedMediaIcon, Expanded(child: Text(l10n.deleteLocalFile))]),
            ));
          }

          // Download to local storage — not Web AND isReady AND NOT hasLocalFile
          if (!UniversalPlatform.isWeb && isReady && !hasLocalFile) {
            menuItems.add(PopupMenuItem<String>(
              value: "download",
              child: Row(children: [const Icon(Icons.download), Expanded(child: Text(l10n.downloadLocalFile))]),
            ));
          }

          return menuItems;
        }));

    // 5. Download to Device — not Web AND isReady AND NOT hasLocalFile
    if (!UniversalPlatform.isWeb && isReady && !hasLocalFile) {
      actions.add(
        IconButton(
          onPressed: () {
            downloadFile(context, d);
          },
          icon: const Icon(Icons.download),
          tooltip: AppLocalizations.of(context)!.downloadToLocalStorage,
        ),
      );
    }

    // 6. Play — Local File — not Web AND hasLocalFile
    if (!UniversalPlatform.isWeb && hasLocalFile) {
      actions.add(
        IconButton(
          onPressed: () async {
            if (ref.read(chromecastSessionProvider).controlsRecording(recording.id)) {
              await ref.read(chromecastSessionProvider.notifier).stopCasting();
            }
            if (!context.mounted) return;
            Navigator.of(context).push(
              MaterialPageRoute(builder: (BuildContext context) => RecordingViewMediaKitHandler(recording: recording, download: d)),
            );
          },
          onLongPress: () async {
            if (UniversalPlatform.isLinux) {
              await Process.start("/usr/bin/flatpak-spawn",
                  <String>[_mpvPlayer, "--title=${recording.title}", "--start=${recording.position}", "--input-ipc-server=$_mpvSocketPath", d.fullPathMedia!],
                  mode: ProcessStartMode.detached);
            }
          },
          tooltip: AppLocalizations.of(context)!.localFileDownloaded,
          icon: const Icon(Icons.download_done),
        ),
      );
    }

    return Row(children: actions);
  }

  Widget _addSeenButton(AsyncValue<RecordingInfo> recording) {
    if (!recording.hasValue) {
      return const SizedBox();
    }

    if (settingSeen) {
      return const Center(child: CircularProgressIndicator());
    }

    final r = recording.requireValue;

    if (r.seenAt == null) {
      return IconButton(
        icon: const Icon(Icons.check_box_outline_blank_rounded),
        tooltip: AppLocalizations.of(context)!.markAsSeen,
        onPressed: () async {
          _toggleSeen(r);
        },
      );
    } else {
      return IconButton(
        icon: const Icon(Icons.check_box_outlined),
        tooltip: AppLocalizations.of(context)!.markAsUnseen,
        onPressed: () async {
          _toggleSeen(r);
        },
      );
    }
  }

  Widget _addHiddenButton(AsyncValue<RecordingInfo> recording) {
    if (!recording.hasValue) {
      return const Icon(null);
    }

    if (settingHidden) {
      return const Center(child: CircularProgressIndicator());
    }

    final r = recording.requireValue;

    if (r.hiddenAt == null) {
      return IconButton(
        icon: const Icon(Icons.visibility_outlined),
        tooltip: AppLocalizations.of(context)!.hideRecording,
        onPressed: () async {
          _toggleHidden(r);
        },
      );
    } else {
      return IconButton(
        icon: const Icon(Icons.visibility_off_outlined),
        tooltip: AppLocalizations.of(context)!.showRecording,
        onPressed: () async {
          _toggleHidden(r);
        },
      );
    }
  }

  Future<void> downloadFile(BuildContext context, Download download) async {
    // A paused playback download yields to the explicit one: two downloaders do not share a partial file. An active one
    // is caught by the guard below and shows its progress instead.
    final playback = ref.read(playbackDownloadsProvider.notifier);
    if (playback.owns(download.id) && !playback.isActive(download.id)) {
      await playback.discard(download.id);
    }

    // Check if download is not already in progress
    final task = ref.read(localDTProvider.select((tasks) => tasks[download.id]));

    // Start download only if task doesn't exist or is in final state
    if (task != null && task.status != null && !task.status!.isFinalState) {
      AppLoggers.download.d('Download already in progress for ${download.id}');
      return;
    }

    final sp = await (context as WidgetRef).watch(storePlacesProvider.future);

    final downloadTask = DownloadTask(
      taskId: download.id,
      url: download.url,
      directory: sp.media().path,
      baseDirectory: BaseDirectory.root,
      filename: download.filename,
      retries: 8,
      updates: Updates.statusAndProgress,
      displayName: download.title,
      //metaData: "",
    );

    FileDownloader().enqueue(downloadTask);
  }
}

Future<void> copyToClipboard(BuildContext context, String textData) async {
  await Clipboard.setData(ClipboardData(text: textData)).then((value) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(AppLocalizations.of(context)!.copiedToClipboard(textData)),
    ));
  });
}

/// Scoped 1 Hz ticker that advances displayed Chromecast playback position while playing.
///
/// Active only when [active] is `true`, and cancelled cleanly on `deactivate()` / `dispose()`
/// so idle or paused states never hold open periodic timers.
class _ChromecastPlaybackTicker extends StatefulWidget {
  const _ChromecastPlaybackTicker({
    required this.active,
    required this.builder,
  });

  final bool active;
  final WidgetBuilder builder;

  @override
  State<_ChromecastPlaybackTicker> createState() => _ChromecastPlaybackTickerState();
}

class _ChromecastPlaybackTickerState extends State<_ChromecastPlaybackTicker> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant _ChromecastPlaybackTicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _syncTimer();
    }
  }

  void _syncTimer() {
    if (widget.active) {
      _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) {
          setState(() {});
        }
      });
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void deactivate() {
    _timer?.cancel();
    _timer = null;
    super.deactivate();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Inline volume slider and mute button for an active Chromecast session.
class _ChromecastVolumeBar extends StatefulWidget {
  const _ChromecastVolumeBar({
    required this.volume,
    required this.onVolumeChanged,
    required this.onToggleMute,
  });

  final CastVolume volume;
  final ValueChanged<double> onVolumeChanged;
  final VoidCallback onToggleMute;

  @override
  State<_ChromecastVolumeBar> createState() => _ChromecastVolumeBarState();
}

class _ChromecastVolumeBarState extends State<_ChromecastVolumeBar> {
  double? _draggingValue;
  DateTime? _lastSentAt;

  static const _throttleInterval = Duration(milliseconds: 200);

  void _onChanged(double value) {
    setState(() => _draggingValue = value);
    final now = DateTime.now();
    if (_lastSentAt == null || now.difference(_lastSentAt!) >= _throttleInterval) {
      _lastSentAt = now;
      widget.onVolumeChanged(value);
    }
  }

  void _onChangeEnd(double value) {
    setState(() => _draggingValue = null);
    _lastSentAt = DateTime.now();
    widget.onVolumeChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final sliderValue = (_draggingValue ?? widget.volume.level).clamp(0.0, 1.0);
    final isMuted = widget.volume.muted;

    return Padding(
      key: const ValueKey('chromecast_volume_bar'),
      padding: const EdgeInsets.only(top: 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              key: const ValueKey('chromecast_mute_button'),
              icon: Icon(isMuted || sliderValue == 0 ? Icons.volume_off : Icons.volume_up, size: 20),
              tooltip: isMuted ? l10n.castVolumeUnmute : l10n.castVolumeMute,
              onPressed: widget.onToggleMute,
            ),
            Expanded(
              child: Slider(
                key: const ValueKey('chromecast_volume_slider'),
                value: sliderValue,
                min: 0.0,
                max: 1.0,
                label: '${(sliderValue * 100).round()}%',
                semanticFormatterCallback: (v) => '${l10n.castVolumeSlider}: ${(v * 100).round()}%',
                onChanged: _onChanged,
                onChangeEnd: _onChangeEnd,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
