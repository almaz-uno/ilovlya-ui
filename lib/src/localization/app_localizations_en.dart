// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Ilovlya';

  @override
  String get settings => 'Settings';

  @override
  String get addNewMedia => 'Add new media';

  @override
  String get search => 'Search...';

  @override
  String appVersion(String version) {
    return 'Version: v$version';
  }

  @override
  String get language => 'Language';

  @override
  String get systemLanguage => 'System language';

  @override
  String get english => 'English';

  @override
  String get russian => 'Русский';

  @override
  String get refreshList => 'Refresh list';

  @override
  String get moreOptions => 'More options';

  @override
  String get showSeen => 'show seen';

  @override
  String get showHidden => 'show hidden';

  @override
  String get sortByCreated => 'sort by created';

  @override
  String get sortByUpdated => 'sort by updated';

  @override
  String get showOnlyWithServerFile => 'show only with server file';

  @override
  String get showOnlyWithLocalFile => 'show only with local file';

  @override
  String get pasteFromClipboard => 'Paste from clipboard';

  @override
  String get enterMediaUrl => 'Enter media URL';

  @override
  String get lookupMediaInfo => 'Lookup media info';

  @override
  String get toViewInfoPressLookup => 'To view info press lookup button above';

  @override
  String get successfullyAdded => 'successfully added';

  @override
  String get addingUrl => 'Adding url';

  @override
  String get noRecordingsInUrl => 'There is no recordings in the url';

  @override
  String get mediaInfoAcquiring => 'Media info acquiring in progress...';

  @override
  String get systemTheme => 'System Theme';

  @override
  String get lightTheme => 'Light Theme';

  @override
  String get darkTheme => 'Dark Theme';

  @override
  String get autoMarkViewedWhenPlayed => 'Auto mark recording as viewed when fully played';

  @override
  String get updateThumbnailProgress => 'Update thumbnail according to video viewing progress';

  @override
  String get localMediaInfo => 'Local media info';

  @override
  String get totalSize => 'total size';

  @override
  String get cleanStaleMedia => 'Clean stale downloaded media';

  @override
  String get cleanAllMedia => 'Clean ALL downloaded media';

  @override
  String get cleanAllMetadata => 'Clean ALL metadata for recordings';

  @override
  String get cleaned => 'cleaned';

  @override
  String get recordingsCleaned => 'recordings cleaned';

  @override
  String get cleaningStaleFiles => 'cleaning stale media local files...';

  @override
  String get loading => 'loading...';

  @override
  String get loadingInfo => 'Loading info...';

  @override
  String get downloadsInfoLoading => 'Downloads info is loading...';

  @override
  String get noFormatsForRecord => 'No formats for the record';

  @override
  String createdAt(String date, String time) {
    return 'Created at: $date ($time ago)';
  }

  @override
  String get noRecordingsCheckFilters => 'No recordings. Check the filters.';

  @override
  String get unauthorizedCheckTokenAndServer => 'Unauthorized: please check and specify token and server URL in settings';

  @override
  String get recordingsLoadFailed => 'Could not load recordings';

  @override
  String get loadingInProgress => 'Loading in progress...';

  @override
  String get addArbitraryMedia => 'Add an arbitrary media';

  @override
  String get addFromClipboard => 'Add from clipboard';

  @override
  String quotaUsageInfo(String quota, String usage, int files, String free, String store) {
    String _temp0 = intl.Intl.pluralLogic(files, locale: localeName, other: '$files files', one: '$files file');
    return 'quota: $quota usage: $usage ($_temp0) free: $free$store';
  }

  @override
  String get waitingDataFromServer => 'waiting data from the server...';

  @override
  String get withAudioHandler => 'With audio handler!';

  @override
  String get seenAt => 'seen at';

  @override
  String get duration => 'Duration';

  @override
  String get hours => 'Hours';

  @override
  String get minutes => 'Minutes';

  @override
  String get seconds => 'Seconds';

  @override
  String updatedAt(String date, String time) {
    return 'Updated at: $date ($time ago)';
  }

  @override
  String get ago => 'ago';

  @override
  String get copyFileLinkToClipboard => 'Copy file link to clipboard';

  @override
  String get copyCurlCommandToClipboard => 'Copy curl command to clipboard';

  @override
  String get playWithEmbeddedMpvPlayer => 'Play with embedded mpv player';

  @override
  String get playWithEmbeddedMpvPlayerHorizontalFlip => 'Play with embedded mpv player with horizontal flip';

  @override
  String get openInDefaultApplication => 'Open in default application';

  @override
  String get deleteFileOnServerAndFreeQuota => 'Delete file on the server and free server usage quota';

  @override
  String get deleteLocalFile => 'Delete local file';

  @override
  String get shareDownloadUrlIn => 'Share the download URL in...';

  @override
  String get downloadLocalFile => 'Download local file';

  @override
  String preparationStarting(String formatId) {
    return 'Preparation for $formatId is starting';
  }

  @override
  String get downloadServerFormat => 'Download this format again on the server (prepare for viewing)';

  @override
  String get openMediaKit => 'Open with MediaKit with handler';

  @override
  String get doWithIt => 'Do with it...';

  @override
  String get areYouSure => 'Are you sure?';

  @override
  String get deleteServerMediaFile => 'Delete server media file?';

  @override
  String get deleteLocalDownloadedMediaFile => 'Delete local downloaded media file?';

  @override
  String unexpectedDownloadStatus(String status) {
    return 'Unexpected download status $status';
  }

  @override
  String get localFileDownloaded => 'Local file is downloaded. Click to play.';

  @override
  String get downloadToLocalStorage => 'Download media to local storage';

  @override
  String get markAsSeen => 'Mark this recording as seen';

  @override
  String get markAsUnseen => 'Mark this recording as unseen';

  @override
  String get hideRecording => 'Hide this recording (archive it)';

  @override
  String get showRecording => 'Show this recording (unarchive it)';

  @override
  String get scrollUp => 'Scroll to top';

  @override
  String get scrollDown => 'Scroll to bottom';

  @override
  String get debugCreatedAt => 'created at';

  @override
  String get debugUpdatedAt => 'updated at';

  @override
  String get debugDuration => 'duration';

  @override
  String get debugPosition => 'position';

  @override
  String get debugBuffered => 'buffered';

  @override
  String get debugBuffering => 'buffering';

  @override
  String get debugVolume => 'volume';

  @override
  String get debugAudioBitrate => 'audio bitrate';

  @override
  String get debugAudioDevice => 'audio device';

  @override
  String get debugSize => 'size';

  @override
  String get debugVideoParams => 'video params';

  @override
  String get debugAudioParams => 'audio params';

  @override
  String get playingFrom => 'Playing from';

  @override
  String get sizeLabel => 'Size';

  @override
  String get copyVideoUrl => 'Copy video URL to the clipboard';

  @override
  String get cleanServerContent => 'Clean all downloaded content on the server';

  @override
  String get cleanDeviceMedia => 'Clean all downloaded media from the device';

  @override
  String get refreshRecord => 'Refresh record (reread from the server)';

  @override
  String get copyFileLink => 'Copy file link to clipboard';

  @override
  String get copyCurlCommand => 'Copy curl command to clipboard';

  @override
  String get playEmbeddedMpv => 'Play with embedded mpv player';

  @override
  String get playEmbeddedMpvFlipped => 'Play with embedded mpv player with horizontal flip';

  @override
  String get openDefaultApp => 'Open in default application';

  @override
  String get deleteServerFile => 'Delete file on the server and free server usage quota';

  @override
  String get shareDownloadUrl => 'Share the download URL in...';

  @override
  String copiedToClipboard(String text) {
    return '$text copied to clipboard';
  }

  @override
  String get preparing => 'preparing...';

  @override
  String get acquiringInfo => 'Acquiring info...';

  @override
  String get seekToPosition => 'Seek to Position';

  @override
  String get cancel => 'Cancel';

  @override
  String get seek => 'Seek';

  @override
  String get positionExceedsDuration => 'Position exceeds video duration';

  @override
  String get duration_ => 'duration';

  @override
  String get position => 'position';

  @override
  String get buffered => 'buffered';

  @override
  String get buffering => 'buffering';

  @override
  String get volume => 'volume';

  @override
  String get audioBitrate => 'audio bitrate';

  @override
  String get audioDevice => 'audio device';

  @override
  String get size => 'size';

  @override
  String get videoParams => 'video params';

  @override
  String get audioParams => 'audio params';

  @override
  String blockedAt(String date) {
    return 'Blocked at $date';
  }

  @override
  String get unauthorized => 'Unauthorized: please check and specify token and server URL in settings';

  @override
  String get noRecordings => 'No recordings. Check the filters.';

  @override
  String get userProfile => 'User profile';

  @override
  String get housekeeping => 'Housekeeping';

  @override
  String get downloadWhilePlaying => 'Download while playing';

  @override
  String get downloadWhilePlayingDescription => 'Save the file while playing. Playback runs from the file being downloaded, and nothing is downloaded twice.';

  @override
  String get playbackDownloadNotSaved => 'The file cannot be saved. Playback continues without saving.';

  @override
  String playbackInterrupted(String position) {
    return 'Playback was interrupted. Press play to continue from $position.';
  }

  @override
  String playbackDownloadNoAnswer(String duration) {
    return 'no answer from the server for $duration';
  }

  @override
  String get yourTokenProvidedByBot => 'Your token, provided by the bot';

  @override
  String get serverUrlProvidedByBot => 'Server URL, provided by the bot';

  @override
  String get applicationColorTheme => 'Application color theme';

  @override
  String get playerSpeedRate => 'Player speed rate';

  @override
  String get mediaDirectory => 'Media directory';

  @override
  String get deleteAllDownloadedMediaFiles => 'This will delete ALL downloaded media files';

  @override
  String deleteAllMetadataMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count recordings', one: '$count recording');
    return 'This will delete ALL metadata for $_temp0,\ndownloaded media files will be retained.\nThis data can be downloaded from the server.';
  }

  @override
  String get deleteAllFilesOnServer => 'Delete all files on the server?';

  @override
  String get deleteAllLocalFilesOnDevice => 'Delete all local files on the device?';

  @override
  String get continueButton => 'Continue';

  @override
  String get downloadThisFormatOnServer => 'Download this format and the best audio on the server (prepare for viewing)';

  @override
  String get copyUrlFragmentToClipboard => 'Copy URL this fragment into clipboard';

  @override
  String get bestVideoAudio => 'Best video and audio (b)';

  @override
  String get bestAudio => 'Best audio (ba*)';

  @override
  String get commonAvailableFormats => 'Common available formats:';

  @override
  String get availableFormats => 'Available formats:';

  @override
  String formatsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count formats', one: '$count format');
    return '$_temp0';
  }

  @override
  String get downloadExactFormat => 'Download exact this format (prepare this format for viewing)';

  @override
  String selectedPosition(String position) {
    return 'Selected position: $position';
  }

  @override
  String get positionExceedsVideoDuration => 'Position exceeds video duration';

  @override
  String get cleanAllDownloadedContentOnServer => 'Clean all downloaded content on the server';

  @override
  String get cleanAllDownloadedMediaFromDevice => 'Clean all downloaded media from the device';

  @override
  String get downloadsInfoIsLoading => 'Downloads info is loading...';

  @override
  String get copyVideoUrlToClipboard => 'Copy video URL to the clipboard';

  @override
  String get downloadThisFormatAgainOnServer => 'Download this format again on the server (prepare for viewing)';

  @override
  String get openWithMediaKitHandler => 'Open with MediaKit with handler';

  @override
  String get playWithEmbeddedMpvPlayerWithHorizontalFlip => 'Play with embedded mpv player with horizontal flip';

  @override
  String get couldNotOpenFile => 'Could not open file';

  @override
  String get openFileLocation => 'Open file location...';

  @override
  String get couldNotOpenFileLocation => 'Could not open file location';

  @override
  String get copyToDownloads => 'Copy to Downloads';

  @override
  String copiedToDownloads(String fileName) {
    return 'Copied to Downloads: $fileName';
  }

  @override
  String get copyToDownloadsFailed => 'Failed to copy file';

  @override
  String get shareFile => 'Share file...';

  @override
  String get localFileDownloadedClickToPlay => 'Local file is downloaded. Click to play.';

  @override
  String get downloadMediaToLocalStorage => 'Download media to local storage';

  @override
  String get markRecordingAsSeen => 'Mark this recording as seen';

  @override
  String get markRecordingAsUnseen => 'Mark this recording as unseen';

  @override
  String quota(String quota) {
    return 'Quota: $quota';
  }

  @override
  String used(String used) {
    return 'Used: $used';
  }

  @override
  String free(String free) {
    return 'Free: $free';
  }

  @override
  String files(int files) {
    String _temp0 = intl.Intl.pluralLogic(files, locale: localeName, other: '$files files', one: '$files file');
    return '$_temp0';
  }

  @override
  String local(String local) {
    return 'Local: $local';
  }

  @override
  String storage(String storage) {
    return 'Storage: $storage';
  }

  @override
  String recordings(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count recordings', one: '$count recording');
    return '$_temp0';
  }

  @override
  String filesWithSize(int number, String size) {
    String _temp0 = intl.Intl.pluralLogic(number, locale: localeName, other: '$number files', one: '$number file');
    return '$_temp0, total size: $size';
  }

  @override
  String get cleanStaleDownloadedMedia => 'Clean stale downloaded media';

  @override
  String filesCleanedMessage(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Cleaned $count files, $size', one: 'Cleaned $count file, $size');
    return '$_temp0';
  }

  @override
  String get cleanAllDownloadedMedia => 'Clean ALL downloaded media';

  @override
  String cleanAllMetadataForRecordings(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count recordings', one: '$count recording');
    return 'Clean ALL metadata for $_temp0';
  }

  @override
  String dataLocalPath(String path) {
    return 'Data local path: $path';
  }

  @override
  String downloadedLocalMediaPath(String path) {
    return 'Downloaded local media path: $path';
  }

  @override
  String get cleaningStaleMediaLocalFiles => 'cleaning stale media local files...';

  @override
  String tapToPlayInEmbeddingPlayer(String filename) {
    return '$filename tap to play in embedding player';
  }

  @override
  String get noDownloadsForRecording => 'No downloads for recording';

  @override
  String get filesForThisRecording => 'Files for this recording';

  @override
  String get formatHeader => 'format';

  @override
  String get resolutionHeader => 'resolution';

  @override
  String get fpsHeader => 'fps';

  @override
  String get sizeHeader => 'size';

  @override
  String get id => 'id';

  @override
  String get url => 'URL';

  @override
  String get ext => 'ext';

  @override
  String get resolution => 'resolution';

  @override
  String get fps => 'fps';

  @override
  String get format => 'format';

  @override
  String get preparingEllipsis => 'preparing...';

  @override
  String successfullyAddedMessage(String title) {
    return '$title successfully added';
  }

  @override
  String addingUrlWithVariable(String url) {
    return 'Adding url $url...';
  }

  @override
  String createdAtWithDate(String date, String timeAgo) {
    return 'Created at: $date ($timeAgo)';
  }

  @override
  String updatedAtWithDate(String date, String timeAgo) {
    return 'Updated at: $date ($timeAgo)';
  }

  @override
  String localDownloadHeader(String status) {
    return 'Local download $status:';
  }

  @override
  String localDownloadSpeed(String speed) {
    return '≈ $speed MB/s';
  }

  @override
  String localDownloadEta(String eta) {
    return 'ETA $eta';
  }

  @override
  String recordingsCleanedMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Cleaned $count recordings', one: 'Cleaned $count recording');
    return '$_temp0';
  }

  @override
  String copiedToClipboardMessage(String text) {
    return '$text copied to clipboard';
  }

  @override
  String quotaLabel(String quota) {
    return 'Quota: $quota';
  }

  @override
  String usedLabel(String used) {
    return 'Used: $used';
  }

  @override
  String freeLabel(String free) {
    return 'Free: $free';
  }

  @override
  String filesLabel(int files) {
    String _temp0 = intl.Intl.pluralLogic(files, locale: localeName, other: '$files files', one: '$files file');
    return '$_temp0';
  }

  @override
  String localLabel(String local) {
    return 'Local: $local';
  }

  @override
  String storageLabel(String storage) {
    return 'Storage: $storage';
  }

  @override
  String recordingsLabel(int recordings) {
    String _temp0 = intl.Intl.pluralLogic(recordings, locale: localeName, other: '$recordings recordings', one: '$recordings recording');
    return '$_temp0';
  }

  @override
  String filesTotalSizeLabel(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count files', one: '$count file');
    return '$_temp0, total size: $size';
  }

  @override
  String blockedAtLabel(String date) {
    return 'Blocked at $date';
  }

  @override
  String get speedSlow => 'slow';

  @override
  String get speedNormal => 'normal';

  @override
  String get speedMedium => 'medium';

  @override
  String get speedFast => 'fast';

  @override
  String get speedVeryFast => 'very fast';

  @override
  String get speedSuperFast => 'super fast';

  @override
  String get taskStatusEnqueued => 'enqueued';

  @override
  String get taskStatusRunning => 'running';

  @override
  String get taskStatusComplete => 'complete';

  @override
  String get taskStatusNotFound => 'not found';

  @override
  String get taskStatusFailed => 'failed';

  @override
  String get taskStatusCanceled => 'canceled';

  @override
  String get taskStatusWaitingToRetry => 'waiting to retry';

  @override
  String get taskStatusPaused => 'paused';

  @override
  String get cachingMedia => 'Caching media. After download completes, playback will use the downloaded file.';

  @override
  String nowPlayingFromLocalFile(String filename) {
    return 'Now playing from local file: $filename';
  }

  @override
  String localFileNotFound(String filename) {
    return 'Local file not found: $filename';
  }

  @override
  String failedToSwitchToLocalFile(String error) {
    return 'Failed to switch to local file: $error';
  }

  @override
  String get tvCast => 'Cast to TV';

  @override
  String get tvNoReadyDownload => 'No file is ready on the server yet';

  @override
  String get tvPairTitle => 'Connect to a television';

  @override
  String get tvPairHint => 'Open the /tv page in the television browser and type the code it shows';

  @override
  String get tvPairCodeLabel => 'Pairing code';

  @override
  String get tvPairScan => 'Scan';

  @override
  String get tvPairConnect => 'Connect';

  @override
  String get tvPairingFailed => 'The code is unknown or has expired';

  @override
  String get tvScanTitle => 'Scan the code';

  @override
  String get tvScanHint => 'Point the camera at the code on the television';

  @override
  String get tvStatusPlaying => 'Playing on the television';

  @override
  String get tvStatusPaused => 'Paused on the television';

  @override
  String get tvStatusLoading => 'Loading on the television';

  @override
  String get tvStatusReady => 'Television is ready';

  @override
  String get tvStatusDisconnected => 'Television is not connected';

  @override
  String get tvDisconnect => 'Disconnect the television';

  @override
  String get tvPlay => 'Play';

  @override
  String get tvPause => 'Pause';

  @override
  String get tvStop => 'Stop casting';

  @override
  String get tvCommandFailed => 'The television did not take the command';

  @override
  String get tvSessionLost => 'Lost the connection to the television';

  @override
  String get tvErrorUnsupportedMedia => 'The television cannot play this format';

  @override
  String get tvErrorPlayback => 'Playback failed on the television';

  @override
  String get playbackDetails => 'Details';

  @override
  String cleanStaleMediaFailed(String error) {
    return 'Cleaning stale media failed: $error';
  }

  @override
  String get keyboardShortcuts => 'Keyboard shortcuts';

  @override
  String get showShortcutHelp => 'Show this help';

  @override
  String get selectPreviousRecording => 'Select previous recording';

  @override
  String get selectNextRecording => 'Select next recording';

  @override
  String get openSelectedRecording => 'Open selected recording';

  @override
  String get openRecordingInBrowser => 'Open recording in browser';

  @override
  String get submitMediaUrl => 'Add media from the entered URL';

  @override
  String get seekByTenSeconds => 'Seek by 10 seconds';

  @override
  String get seekByThirtySeconds => 'Seek by 30 seconds';

  @override
  String get seekByMinute => 'Seek by 1 minute';

  @override
  String get seekByFiveMinutes => 'Seek by 5 minutes';

  @override
  String get changeVolumeByFivePercent => 'Change volume by 5%';

  @override
  String get selectFirstLastRecording => 'Select the first or last recording';

  @override
  String get goBackOrClose => 'Go back or close this screen';

  @override
  String get playOrPause => 'Play or pause recording';

  @override
  String deleteLocalFileConfirmation(String filename) {
    return 'Delete the local file $filename?';
  }

  @override
  String get confirmWithEnter => 'Enter — confirm';

  @override
  String get cancelWithEscape => 'Esc — cancel';

  @override
  String get showDialogShortcutHelp => '? — show dialog help';

  @override
  String get filterSeen => 'Seen';

  @override
  String get filterHidden => 'Hidden';

  @override
  String get filterLocal => 'Local';

  @override
  String get filterServer => 'Server';

  @override
  String get filterAudio => 'Audio';

  @override
  String get filterVideo => 'Video';

  @override
  String get filterExtractor => 'Extractor';

  @override
  String get allExtractors => 'All extractors';

  @override
  String get filterUntagged => 'Untagged';

  @override
  String get clearFilters => 'Clear filters';

  @override
  String get resetFilters => 'Reset filters';

  @override
  String get tags => 'Tags';

  @override
  String get addTag => '+ Tag';

  @override
  String get addTagTitle => 'Add tag';

  @override
  String get tagNameHint => 'Tag name';

  @override
  String createAndAttachTag(String name) {
    return 'Create \"$name\"';
  }

  @override
  String get removeTagTooltip => 'Remove tag';

  @override
  String get tagAdded => 'Tag added';

  @override
  String get tagRemoved => 'Tag removed';

  @override
  String tagMutationFailed(String error) {
    return 'Failed to update tags: $error';
  }

  @override
  String get tagErrorEmpty => 'Tag name cannot be empty';

  @override
  String get tagErrorTooLong => 'Tag name must be 50 characters or fewer';

  @override
  String get tagErrorInvalidChars => 'Use only letters, numbers, spaces, hyphens, and underscores';

  @override
  String get tagErrorDuplicate => 'A tag with this name already exists';

  @override
  String get tagsOfflineNotice => 'Offline — tag editing requires server connection';

  @override
  String get tagsUnsupportedNotice => 'Tags are not supported by this server version';

  @override
  String get noTagsYet => 'No tags yet';

  @override
  String get addTagsHint => 'Add tag (or comma-separated list)';

  @override
  String get addButton => 'Add';

  @override
  String get addStarterSet => 'Add starter set';

  @override
  String get starterSetTitle => 'Starter tag set';

  @override
  String get starterSetDescription => 'Choose tags to add to your library. Existing tags are kept untouched.';

  @override
  String get starterTagNews => 'News';

  @override
  String get starterTagFilms => 'Films';

  @override
  String get starterTagCommentary => 'Commentary';

  @override
  String get starterTagEntertainment => 'Entertainment';

  @override
  String get starterTagAudiobooks => 'Audiobooks';

  @override
  String get starterTagMusic => 'Music';

  @override
  String get renameTag => 'Rename tag';

  @override
  String get rename => 'Rename';

  @override
  String get deleteTag => 'Delete tag';

  @override
  String get delete => 'Delete';

  @override
  String get selectTags => 'Select';

  @override
  String deleteSelectedTags(int count) {
    return 'Delete selected ($count)';
  }

  @override
  String deleteTagConfirmMessage(String name, int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count recordings', one: '$count recording');
    return 'Delete tag \"$name\"? It will be detached from $_temp0.';
  }

  @override
  String deleteTagsBatchConfirmMessage(int tagCount, int linkCount) {
    String _temp0 = intl.Intl.pluralLogic(tagCount, locale: localeName, other: '$tagCount selected tags', one: '$tagCount selected tag');
    String _temp1 = intl.Intl.pluralLogic(linkCount, locale: localeName, other: '$linkCount recording links', one: '$linkCount recording link');
    return 'Delete $_temp0? This will detach $_temp1.';
  }

  @override
  String tagRecordingsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count recordings', one: '$count recording', zero: '0 recordings');
    return '$_temp0';
  }

  @override
  String get save => 'Save';

  @override
  String get castPickerTitle => 'Cast to receiver';

  @override
  String get castSectionChromecast => 'Chromecast';

  @override
  String get castSectionBrowserTv => 'Browser TV';

  @override
  String get castBrowserTvLabel => 'Browser TV';

  @override
  String castBrowserTvLabelWithId(String shortId) {
    return 'Browser TV ($shortId)';
  }

  @override
  String castActiveDeviceBanner(String device) {
    return 'Connected to $device';
  }

  @override
  String get castHere => 'Cast here';

  @override
  String get castScanning => 'Searching for Chromecast devices…';

  @override
  String get castNoChromecastFound => 'No Chromecast devices found on the local network';

  @override
  String get castDiscoveryUnavailable => 'Automatic device discovery is unavailable — add a Chromecast by IP address below';

  @override
  String get castAddByIp => 'Add Chromecast by IP';

  @override
  String get castPairBrowserTv => 'Pair browser TV';

  @override
  String get castManualDialogTitle => 'Add Chromecast by IP';

  @override
  String get castManualHostLabel => 'IP address or hostname';

  @override
  String get castManualHostHint => '192.168.1.50';

  @override
  String get castManualPortLabel => 'Port';

  @override
  String get castManualNameLabel => 'Name (optional)';

  @override
  String get castManualInvalidHost => 'Enter a valid IP address or hostname';

  @override
  String get castManualInvalidPort => 'Port must be between 1 and 65535';

  @override
  String get castRemoveManualDevice => 'Remove saved Chromecast';

  @override
  String castStatusConnecting(String device) {
    return 'Connecting to $device…';
  }

  @override
  String castStatusLoading(String device) {
    return 'Loading on $device…';
  }

  @override
  String castStatusBuffering(String device) {
    return 'Buffering on $device…';
  }

  @override
  String castStatusPlaying(String device) {
    return 'Playing on $device';
  }

  @override
  String castStatusPaused(String device) {
    return 'Paused on $device';
  }

  @override
  String castStatusReady(String device) {
    return 'Ready on $device';
  }

  @override
  String get castErrorConnectionFailed => 'Could not connect to Chromecast';

  @override
  String get castErrorLaunchFailed => 'Could not start receiver app on Chromecast';

  @override
  String get castErrorUnsupportedMedia => 'Chromecast cannot play this format';

  @override
  String get castErrorPlaybackFailed => 'Playback failed on Chromecast';

  @override
  String get castErrorConnectionLost => 'Lost connection to Chromecast';

  @override
  String get castErrorTakenOver => 'Chromecast playback was stopped by another app or device';

  @override
  String get castVolumeMute => 'Mute';

  @override
  String get castVolumeUnmute => 'Unmute';

  @override
  String get castVolumeSlider => 'Chromecast volume';

  @override
  String get tagsOfflineSyncHint => 'Offline — tag edits will sync when connected';

  @override
  String deleteAllMetadataUnsentWarning(int count, int unsentCount) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count recordings', one: '$count recording');
    String _temp1 = intl.Intl.pluralLogic(unsentCount, locale: localeName, other: '$unsentCount recordings have', one: '$unsentCount recording has');
    return 'This will delete ALL metadata for $_temp0,\ndownloaded media files will be retained.\nWarning: $_temp1 unsent progress or tag changes. They will be kept in the offline queue and synced when the server is reachable.';
  }

  @override
  String rereadPositionButton(String position) {
    return 'Re-read position ($position)';
  }

  @override
  String refusedPositionBannerMessage(String position) {
    return 'Server has a newer position: $position';
  }

  @override
  String get dismiss => 'Dismiss';
}
