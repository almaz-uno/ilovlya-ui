import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:universal_platform/universal_platform.dart';

import '../../model/download.dart';
import '../../model/recording_info.dart';
import '../../utils/logger_provider.dart';
import '../../utils/screen_inhibit_service.dart';

class MKPlayerHandler extends BaseAudioHandler with SeekHandler {
  static late final MKPlayerHandler _handler;

  static MKPlayerHandler get handler => _handler;

  static Player get player => _handler._player;

  final _player = Player(
      configuration: const PlayerConfiguration(
    bufferSize: 32 * 1024 * 1024,
    logLevel: MPVLogLevel.info,
    osc: false,
  ));

  // Single shared video controller, reused across every open/close of the
  // player screen. Recreating a VideoController per open (and letting it be
  // torn down on close) caused a ~0.5-0.9s native video-output teardown that
  // froze the return transition. Created lazily on first playback and kept for
  // the app lifetime so the texture is never re-created/destroyed on the fly.
  static VideoController get videoController => _handler._videoController;
  late final VideoController _videoController = VideoController(
    _player,
    configuration: const VideoControllerConfiguration(enableHardwareAcceleration: true),
  );

  bool _wasPlayingBeforeInterruption = false;

  static void init() async {
    if (UniversalPlatform.isDesktop) {
      _handler = MKPlayerHandler();
      return;
    }

    _handler = await AudioService.init<MKPlayerHandler>(
      builder: () => MKPlayerHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'uno.almaz.ilovlya.channel.audio',
        androidNotificationChannelName: 'MKVideo playback',
        androidNotificationOngoing: true,
      ),
    );

    // Setup audio session interruption handling for iOS
    await _handler._setupAudioSessionHandling();
  }

  Future<void> _setupAudioSessionHandling() async {
    final session = await AudioSession.instance;

    // Listen to audio interruptions (phone calls, alarms, etc.)
    session.interruptionEventStream.listen((event) {
      AppLoggers.player.i('Audio interruption event: type=${event.type}, begin=${event.begin}');

      if (event.begin) {
        // Interruption began (phone call, alarm, etc.)
        if (_player.state.playing) {
          _wasPlayingBeforeInterruption = true;
          _player.pause();
          AppLoggers.player.i('Paused playback due to interruption');
        }
      } else {
        // Interruption ended - resume playback if it was playing before
        if (_wasPlayingBeforeInterruption) {
          // Add small delay to ensure audio session is ready
          Future.delayed(const Duration(milliseconds: 500), () {
            if (_wasPlayingBeforeInterruption) {
              _player.play();
              AppLoggers.player.i('Resumed playback after interruption');
            }
            _wasPlayingBeforeInterruption = false;
          });
        }
      }
    });

    // Listen to becoming noisy events (headphones unplugged)
    session.becomingNoisyEventStream.listen((_) {
      AppLoggers.player.i('Becoming noisy - pausing playback');
      if (_player.state.playing) {
        _player.pause();
      }
    });
  }

  /// libmpv's read timeout for the local endpoint of a playback download. The endpoint holds a read while the server is
  /// away and gives up on its own after 45 s (`PartialSource.defaultGiveUpAfter`); with media_kit's 5 s libmpv would
  /// reconnect instead, and a reconnect may be sleeping out its delay when the server returns.
  static const loopbackNetworkTimeout = Duration(seconds: 60);

  /// libmpv's read timeout for direct streaming of an `in_progress` server download: strictly greater than the server's
  /// `T_wait` (10 s) and `T_stall` (10 s) so libmpv receives `503 + Retry-After` or resumed bytes instead of aborting at 5 s.
  static const inProgressNetworkTimeout = Duration(seconds: 15);

  /// Default libmpv read timeout for direct `ready` URLs and local files.
  static const defaultNetworkTimeout = Duration(seconds: 5);

  /// Returns the libmpv `network-timeout` for [url]: [loopbackNetworkTimeout] (60 s) for `127.0.0.1`,
  /// [inProgressNetworkTimeout] (15 s) for remote (non-`file://`, non-loopback) `in_progress` URLs, and
  /// [defaultNetworkTimeout] (5 s) otherwise.
  static Duration networkTimeoutFor(String url, {bool inProgress = false}) {
    final uri = Uri.tryParse(url);
    if (uri?.host == '127.0.0.1') return loopbackNetworkTimeout;
    final isRemote = uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
    if (inProgress && isRemote) return inProgressNetworkTimeout;
    return defaultNetworkTimeout;
  }

  /// Opens [url], with the network timeout that suits it: [loopbackNetworkTimeout] for the local endpoint,
  /// [inProgressNetworkTimeout] for remote `in_progress` downloads, and [defaultNetworkTimeout] for everything else,
  /// since the player is shared.
  static Future<void> openMedia(String url, {bool play = true, bool inProgress = false}) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      final timeout = networkTimeoutFor(url, inProgress: inProgress);
      // Through `dynamic`: on the web `NativePlayer` is media_kit's stub, which has no `setProperty`, and the build fails
      // to compile against it. The web never gets here — its player is not a `NativePlayer`.
      await (platform as dynamic).setProperty('network-timeout', '${timeout.inSeconds}');
    }
    await player.open(Media(url), play: play);
  }

  /// Opens [download] — from [source] when given, the local endpoint of a playback download, otherwise from the local
  /// file or the server's URL. Completes once [openMedia] has finished resetting the shared player and opening the
  /// target URL.
  Future<void> playRecording(RecordingInfo recording, Download download, Uri thumbnailUrl, {bool useCaching = false, String? mediaDirectory, Uri? source}) async {
    final url = source?.toString() ?? download.fullPathMedia ?? download.url;

    final openFuture = openMedia(url, inProgress: download.status == 'in_progress');

    player.stream.playing.listen((event) {
      _handler.updatePlaybackState();
      // Inhibit screen lock when playing, uninhibit when paused
      if (event) {
        ScreenInhibitService.inhibit();
      } else {
        ScreenInhibitService.uninhibit();
      }
    });
    player.stream.position.listen((event) {
      _handler.updatePlaybackState();
    });

    player.stream.duration.listen((event) {
      mediaItem.add(MediaItem(
        // The endpoint's port changes per process; the media session's identity should not.
        id: source == null ? url : download.url,
        title: recording.title,
        artist: recording.uploader,
        album: recording.extractor,
        artUri: thumbnailUrl,
        duration: player.state.duration,
      ));
      _handler.updatePlaybackState();
    });
    player.stream.buffer.listen((event) {
      _handler.updatePlaybackState();
    });
    player.stream.rate.listen((event) {
      _handler.updatePlaybackState();
    });

    await openFuture;
  }

  void updatePlaybackState() {
    // If mediaItem is null, set state to idle (removes lock screen notification)
    final bool hasMedia = mediaItem.value != null;

    _handler.playbackState.add(PlaybackState(
      processingState: hasMedia
          ? AudioProcessingState.ready
          : AudioProcessingState.idle,
      controls: hasMedia ? [
        MediaControl.rewind,
        if (_player.state.playing) MediaControl.pause else MediaControl.play,
        MediaControl.fastForward,
      ] : [],
      systemActions: hasMedia ? const {
        MediaAction.seek,
        MediaAction.playPause,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      } : {},
      playing: _player.state.playing,
      updatePosition: _player.state.position,
      bufferedPosition: _player.state.buffer,
      speed: _player.state.rate,
      queueIndex: null,
    ));
  }

  static void dispose() {
    // Uninhibit screen lock when disposing
    ScreenInhibitService.uninhibit();

    _handler._player.dispose();

    _handler.mediaItem.add(null);
    //_handler.playbackState.add(_handler.playbackState.value.copyWith());
  }

  /// Clear media session (removes lock screen notification)
  static void clearMediaSession() {
    _handler.mediaItem.add(null);
    _handler.updatePlaybackState();
  }

  @override
  Future<void> play() async {
    _player.play();
    super.play();
  }

  @override
  Future<void> pause() async {
    _player.pause();
    super.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    _player.seek(position);
    super.seek(position);
  }

  @override
  Future<void> stop() async {
    // final session = await AudioSession.instance;
    // await session.setActive(false);

    // Uninhibit screen lock when stopping
    await ScreenInhibitService.uninhibit();

    _player.stop();

    // Clear the media item to remove lock screen notification
    _handler.mediaItem.add(null);
    _handler.updatePlaybackState();

    super.stop();
  }
}
