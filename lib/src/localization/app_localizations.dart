import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ru.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'localization/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale) : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate = _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates = <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('en'), Locale('ru')];

  /// The title of the application
  ///
  /// In en, this message translates to:
  /// **'Ilovlya'**
  String get appTitle;

  /// Settings button tooltip
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// Title for adding new media
  ///
  /// In en, this message translates to:
  /// **'Add new media'**
  String get addNewMedia;

  /// Search field placeholder
  ///
  /// In en, this message translates to:
  /// **'Search...'**
  String get search;

  /// Application version display
  ///
  /// In en, this message translates to:
  /// **'Version: v{version}'**
  String appVersion(String version);

  /// Language setting label
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// System language option
  ///
  /// In en, this message translates to:
  /// **'System language'**
  String get systemLanguage;

  /// English language option
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get english;

  /// Russian language option
  ///
  /// In en, this message translates to:
  /// **'Русский'**
  String get russian;

  /// Tooltip for refresh list button
  ///
  /// In en, this message translates to:
  /// **'Refresh list'**
  String get refreshList;

  /// Tooltip for more options menu
  ///
  /// In en, this message translates to:
  /// **'More options'**
  String get moreOptions;

  /// Option to show seen recordings
  ///
  /// In en, this message translates to:
  /// **'show seen'**
  String get showSeen;

  /// Option to show hidden recordings
  ///
  /// In en, this message translates to:
  /// **'show hidden'**
  String get showHidden;

  /// Option to sort by creation date
  ///
  /// In en, this message translates to:
  /// **'sort by created'**
  String get sortByCreated;

  /// Option to sort by update date
  ///
  /// In en, this message translates to:
  /// **'sort by updated'**
  String get sortByUpdated;

  /// Option to show only recordings with server file
  ///
  /// In en, this message translates to:
  /// **'show only with server file'**
  String get showOnlyWithServerFile;

  /// Option to show only recordings with local file
  ///
  /// In en, this message translates to:
  /// **'show only with local file'**
  String get showOnlyWithLocalFile;

  /// Tooltip for paste from clipboard button
  ///
  /// In en, this message translates to:
  /// **'Paste from clipboard'**
  String get pasteFromClipboard;

  /// Hint text for media URL input field
  ///
  /// In en, this message translates to:
  /// **'Enter media URL'**
  String get enterMediaUrl;

  /// Tooltip for lookup media info button
  ///
  /// In en, this message translates to:
  /// **'Lookup media info'**
  String get lookupMediaInfo;

  /// Message about how to view media info
  ///
  /// In en, this message translates to:
  /// **'To view info press lookup button above'**
  String get toViewInfoPressLookup;

  /// Message about successful media addition
  ///
  /// In en, this message translates to:
  /// **'successfully added'**
  String get successfullyAdded;

  /// Message about URL adding process
  ///
  /// In en, this message translates to:
  /// **'Adding url'**
  String get addingUrl;

  /// No recordings found in URL message
  ///
  /// In en, this message translates to:
  /// **'There is no recordings in the url'**
  String get noRecordingsInUrl;

  /// Media info acquisition progress message
  ///
  /// In en, this message translates to:
  /// **'Media info acquiring in progress...'**
  String get mediaInfoAcquiring;

  /// System theme option
  ///
  /// In en, this message translates to:
  /// **'System Theme'**
  String get systemTheme;

  /// Light theme option
  ///
  /// In en, this message translates to:
  /// **'Light Theme'**
  String get lightTheme;

  /// Dark theme option
  ///
  /// In en, this message translates to:
  /// **'Dark Theme'**
  String get darkTheme;

  /// Setting for auto marking recordings as viewed
  ///
  /// In en, this message translates to:
  /// **'Auto mark recording as viewed when fully played'**
  String get autoMarkViewedWhenPlayed;

  /// Setting for updating thumbnail by viewing progress
  ///
  /// In en, this message translates to:
  /// **'Update thumbnail according to video viewing progress'**
  String get updateThumbnailProgress;

  /// Header for local media information
  ///
  /// In en, this message translates to:
  /// **'Local media info'**
  String get localMediaInfo;

  /// Total files size
  ///
  /// In en, this message translates to:
  /// **'total size'**
  String get totalSize;

  /// Button for cleaning stale media
  ///
  /// In en, this message translates to:
  /// **'Clean stale downloaded media'**
  String get cleanStaleMedia;

  /// Button for cleaning all media
  ///
  /// In en, this message translates to:
  /// **'Clean ALL downloaded media'**
  String get cleanAllMedia;

  /// Button for cleaning all metadata
  ///
  /// In en, this message translates to:
  /// **'Clean ALL metadata for recordings'**
  String get cleanAllMetadata;

  /// Cleaning completion message
  ///
  /// In en, this message translates to:
  /// **'cleaned'**
  String get cleaned;

  /// Recordings cleaning completion message
  ///
  /// In en, this message translates to:
  /// **'recordings cleaned'**
  String get recordingsCleaned;

  /// Stale files cleaning process
  ///
  /// In en, this message translates to:
  /// **'cleaning stale media local files...'**
  String get cleaningStaleFiles;

  /// Loading text
  ///
  /// In en, this message translates to:
  /// **'loading...'**
  String get loading;

  /// Loading text for media info
  ///
  /// In en, this message translates to:
  /// **'Loading info...'**
  String get loadingInfo;

  /// Downloads info loading message
  ///
  /// In en, this message translates to:
  /// **'Downloads info is loading...'**
  String get downloadsInfoLoading;

  /// Text when no formats available
  ///
  /// In en, this message translates to:
  /// **'No formats for the record'**
  String get noFormatsForRecord;

  /// Created date text
  ///
  /// In en, this message translates to:
  /// **'Created at: {date} ({time} ago)'**
  String createdAt(String date, String time);

  /// Empty library message suggesting local filters, not credentials
  ///
  /// In en, this message translates to:
  /// **'No recordings. Check the filters.'**
  String get noRecordingsCheckFilters;

  /// Unauthorized error message
  ///
  /// In en, this message translates to:
  /// **'Unauthorized: please check and specify token and server URL in settings'**
  String get unauthorizedCheckTokenAndServer;

  /// Generic recording list error, without an authorization hint
  ///
  /// In en, this message translates to:
  /// **'Could not load recordings'**
  String get recordingsLoadFailed;

  /// Loading indicator message
  ///
  /// In en, this message translates to:
  /// **'Loading in progress...'**
  String get loadingInProgress;

  /// Tooltip for add media button
  ///
  /// In en, this message translates to:
  /// **'Add an arbitrary media'**
  String get addArbitraryMedia;

  /// Tooltip for add from clipboard button
  ///
  /// In en, this message translates to:
  /// **'Add from clipboard'**
  String get addFromClipboard;

  /// Quota and usage information
  ///
  /// In en, this message translates to:
  /// **'quota: {quota} usage: {usage} ({files, plural, one{{files} file} other{{files} files}}) free: {free}{store}'**
  String quotaUsageInfo(String quota, String usage, int files, String free, String store);

  /// Message about waiting data from server
  ///
  /// In en, this message translates to:
  /// **'waiting data from the server...'**
  String get waitingDataFromServer;

  /// Technical info about audio handler
  ///
  /// In en, this message translates to:
  /// **'With audio handler!'**
  String get withAudioHandler;

  /// Seen time
  ///
  /// In en, this message translates to:
  /// **'seen at'**
  String get seenAt;

  /// Video duration
  ///
  /// In en, this message translates to:
  /// **'Duration'**
  String get duration;

  /// Hours in seek dialog
  ///
  /// In en, this message translates to:
  /// **'Hours'**
  String get hours;

  /// Minutes in seek dialog
  ///
  /// In en, this message translates to:
  /// **'Minutes'**
  String get minutes;

  /// Seconds in seek dialog
  ///
  /// In en, this message translates to:
  /// **'Seconds'**
  String get seconds;

  /// Updated date text
  ///
  /// In en, this message translates to:
  /// **'Updated at: {date} ({time} ago)'**
  String updatedAt(String date, String time);

  /// Time suffix 'ago'
  ///
  /// In en, this message translates to:
  /// **'ago'**
  String get ago;

  /// Menu item text
  ///
  /// In en, this message translates to:
  /// **'Copy file link to clipboard'**
  String get copyFileLinkToClipboard;

  /// Menu item text
  ///
  /// In en, this message translates to:
  /// **'Copy curl command to clipboard'**
  String get copyCurlCommandToClipboard;

  /// Menu item text
  ///
  /// In en, this message translates to:
  /// **'Play with embedded mpv player'**
  String get playWithEmbeddedMpvPlayer;

  /// Button text to play with embedded player with horizontal flip
  ///
  /// In en, this message translates to:
  /// **'Play with embedded mpv player with horizontal flip'**
  String get playWithEmbeddedMpvPlayerHorizontalFlip;

  /// Menu item text
  ///
  /// In en, this message translates to:
  /// **'Open in default application'**
  String get openInDefaultApplication;

  /// Menu item text
  ///
  /// In en, this message translates to:
  /// **'Delete file on the server and free server usage quota'**
  String get deleteFileOnServerAndFreeQuota;

  /// Menu item text
  ///
  /// In en, this message translates to:
  /// **'Delete local file'**
  String get deleteLocalFile;

  /// Button text to share download URL
  ///
  /// In en, this message translates to:
  /// **'Share the download URL in...'**
  String get shareDownloadUrlIn;

  /// Menu item text
  ///
  /// In en, this message translates to:
  /// **'Download local file'**
  String get downloadLocalFile;

  /// Snackbar text when preparation starts
  ///
  /// In en, this message translates to:
  /// **'Preparation for {formatId} is starting'**
  String preparationStarting(String formatId);

  /// Tooltip for downloading server format
  ///
  /// In en, this message translates to:
  /// **'Download this format again on the server (prepare for viewing)'**
  String get downloadServerFormat;

  /// Tooltip for opening with MediaKit
  ///
  /// In en, this message translates to:
  /// **'Open with MediaKit with handler'**
  String get openMediaKit;

  /// Tooltip for actions menu
  ///
  /// In en, this message translates to:
  /// **'Do with it...'**
  String get doWithIt;

  /// Confirmation dialog title
  ///
  /// In en, this message translates to:
  /// **'Are you sure?'**
  String get areYouSure;

  /// Confirmation dialog for deleting server file
  ///
  /// In en, this message translates to:
  /// **'Delete server media file?'**
  String get deleteServerMediaFile;

  /// Confirmation dialog for deleting local file
  ///
  /// In en, this message translates to:
  /// **'Delete local downloaded media file?'**
  String get deleteLocalDownloadedMediaFile;

  /// Error message for unexpected status
  ///
  /// In en, this message translates to:
  /// **'Unexpected download status {status}'**
  String unexpectedDownloadStatus(String status);

  /// Tooltip for playing downloaded file
  ///
  /// In en, this message translates to:
  /// **'Local file is downloaded. Click to play.'**
  String get localFileDownloaded;

  /// Tooltip for downloading to local storage
  ///
  /// In en, this message translates to:
  /// **'Download media to local storage'**
  String get downloadToLocalStorage;

  /// Tooltip for marking as seen
  ///
  /// In en, this message translates to:
  /// **'Mark this recording as seen'**
  String get markAsSeen;

  /// Tooltip for marking as unseen
  ///
  /// In en, this message translates to:
  /// **'Mark this recording as unseen'**
  String get markAsUnseen;

  /// Tooltip for hide recording
  ///
  /// In en, this message translates to:
  /// **'Hide this recording (archive it)'**
  String get hideRecording;

  /// Tooltip for show recording
  ///
  /// In en, this message translates to:
  /// **'Show this recording (unarchive it)'**
  String get showRecording;

  /// Scroll up button tooltip
  ///
  /// In en, this message translates to:
  /// **'Scroll to top'**
  String get scrollUp;

  /// Scroll down button tooltip
  ///
  /// In en, this message translates to:
  /// **'Scroll to bottom'**
  String get scrollDown;

  /// Debug: Creation timestamp
  ///
  /// In en, this message translates to:
  /// **'created at'**
  String get debugCreatedAt;

  /// Debug: Update timestamp
  ///
  /// In en, this message translates to:
  /// **'updated at'**
  String get debugUpdatedAt;

  /// Debug: Media duration
  ///
  /// In en, this message translates to:
  /// **'duration'**
  String get debugDuration;

  /// Debug: Current position
  ///
  /// In en, this message translates to:
  /// **'position'**
  String get debugPosition;

  /// Debug: Buffered amount
  ///
  /// In en, this message translates to:
  /// **'buffered'**
  String get debugBuffered;

  /// Debug: Buffering status
  ///
  /// In en, this message translates to:
  /// **'buffering'**
  String get debugBuffering;

  /// Debug: Volume level
  ///
  /// In en, this message translates to:
  /// **'volume'**
  String get debugVolume;

  /// Debug: Audio bitrate
  ///
  /// In en, this message translates to:
  /// **'audio bitrate'**
  String get debugAudioBitrate;

  /// Debug: Audio device
  ///
  /// In en, this message translates to:
  /// **'audio device'**
  String get debugAudioDevice;

  /// Debug: Video dimensions
  ///
  /// In en, this message translates to:
  /// **'size'**
  String get debugSize;

  /// Debug: Video parameters
  ///
  /// In en, this message translates to:
  /// **'video params'**
  String get debugVideoParams;

  /// Debug: Audio parameters
  ///
  /// In en, this message translates to:
  /// **'audio params'**
  String get debugAudioParams;

  /// Playback source
  ///
  /// In en, this message translates to:
  /// **'Playing from'**
  String get playingFrom;

  /// File size label
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get sizeLabel;

  /// Tooltip for copying video URL
  ///
  /// In en, this message translates to:
  /// **'Copy video URL to the clipboard'**
  String get copyVideoUrl;

  /// Tooltip for cleaning server content
  ///
  /// In en, this message translates to:
  /// **'Clean all downloaded content on the server'**
  String get cleanServerContent;

  /// Tooltip for cleaning device media
  ///
  /// In en, this message translates to:
  /// **'Clean all downloaded media from the device'**
  String get cleanDeviceMedia;

  /// Tooltip for refresh button
  ///
  /// In en, this message translates to:
  /// **'Refresh record (reread from the server)'**
  String get refreshRecord;

  /// Action to copy file link
  ///
  /// In en, this message translates to:
  /// **'Copy file link to clipboard'**
  String get copyFileLink;

  /// Action to copy curl command
  ///
  /// In en, this message translates to:
  /// **'Copy curl command to clipboard'**
  String get copyCurlCommand;

  /// Action to play with mpv
  ///
  /// In en, this message translates to:
  /// **'Play with embedded mpv player'**
  String get playEmbeddedMpv;

  /// Action to play with mpv flipped
  ///
  /// In en, this message translates to:
  /// **'Play with embedded mpv player with horizontal flip'**
  String get playEmbeddedMpvFlipped;

  /// Action to open in default app
  ///
  /// In en, this message translates to:
  /// **'Open in default application'**
  String get openDefaultApp;

  /// Action to delete server file
  ///
  /// In en, this message translates to:
  /// **'Delete file on the server and free server usage quota'**
  String get deleteServerFile;

  /// Menu item text
  ///
  /// In en, this message translates to:
  /// **'Share the download URL in...'**
  String get shareDownloadUrl;

  /// Snackbar text when copied to clipboard
  ///
  /// In en, this message translates to:
  /// **'{text} copied to clipboard'**
  String copiedToClipboard(String text);

  /// Preparing message
  ///
  /// In en, this message translates to:
  /// **'preparing...'**
  String get preparing;

  /// Acquiring info message
  ///
  /// In en, this message translates to:
  /// **'Acquiring info...'**
  String get acquiringInfo;

  /// Title for seek dialog
  ///
  /// In en, this message translates to:
  /// **'Seek to Position'**
  String get seekToPosition;

  /// Cancel button text
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// Seek button text
  ///
  /// In en, this message translates to:
  /// **'Seek'**
  String get seek;

  /// Error message for position exceeding duration
  ///
  /// In en, this message translates to:
  /// **'Position exceeds video duration'**
  String get positionExceedsDuration;

  /// Technical info about duration
  ///
  /// In en, this message translates to:
  /// **'duration'**
  String get duration_;

  /// Technical info about position
  ///
  /// In en, this message translates to:
  /// **'position'**
  String get position;

  /// Technical info about buffering
  ///
  /// In en, this message translates to:
  /// **'buffered'**
  String get buffered;

  /// Technical info about buffering process
  ///
  /// In en, this message translates to:
  /// **'buffering'**
  String get buffering;

  /// Technical info about volume
  ///
  /// In en, this message translates to:
  /// **'volume'**
  String get volume;

  /// Technical info about audio bitrate
  ///
  /// In en, this message translates to:
  /// **'audio bitrate'**
  String get audioBitrate;

  /// Technical info about audio device
  ///
  /// In en, this message translates to:
  /// **'audio device'**
  String get audioDevice;

  /// File or video size
  ///
  /// In en, this message translates to:
  /// **'size'**
  String get size;

  /// Technical info about video parameters
  ///
  /// In en, this message translates to:
  /// **'video params'**
  String get videoParams;

  /// Technical info about audio parameters
  ///
  /// In en, this message translates to:
  /// **'audio params'**
  String get audioParams;

  /// User blocked date
  ///
  /// In en, this message translates to:
  /// **'Blocked at {date}'**
  String blockedAt(String date);

  /// Unauthorized error message
  ///
  /// In en, this message translates to:
  /// **'Unauthorized: please check and specify token and server URL in settings'**
  String get unauthorized;

  /// No recordings message
  ///
  /// In en, this message translates to:
  /// **'No recordings. Check the filters.'**
  String get noRecordings;

  /// User profile tab title
  ///
  /// In en, this message translates to:
  /// **'User profile'**
  String get userProfile;

  /// Housekeeping tab title
  ///
  /// In en, this message translates to:
  /// **'Housekeeping'**
  String get housekeeping;

  /// Download while playing switch label
  ///
  /// In en, this message translates to:
  /// **'Download while playing'**
  String get downloadWhilePlaying;

  /// Download while playing switch description
  ///
  /// In en, this message translates to:
  /// **'Save the file while playing. Playback runs from the file being downloaded, and nothing is downloaded twice.'**
  String get downloadWhilePlayingDescription;

  /// Shown once when a playback download cannot write its file and the playback continues as a plain stream
  ///
  /// In en, this message translates to:
  /// **'The file cannot be saved. Playback continues without saving.'**
  String get playbackDownloadNotSaved;

  /// Shown when the stream ended before the recording did, typically because the server became unreachable
  ///
  /// In en, this message translates to:
  /// **'Playback was interrupted. Press play to continue from {position}.'**
  String playbackInterrupted(String position);

  /// On the figures line of a playback download waiting to retry a server that does not answer, instead of the speed and the time remaining
  ///
  /// In en, this message translates to:
  /// **'no answer from the server for {duration}'**
  String playbackDownloadNoAnswer(String duration);

  /// Token input field label
  ///
  /// In en, this message translates to:
  /// **'Your token, provided by the bot'**
  String get yourTokenProvidedByBot;

  /// Server URL input field label
  ///
  /// In en, this message translates to:
  /// **'Server URL, provided by the bot'**
  String get serverUrlProvidedByBot;

  /// Theme selection dropdown label
  ///
  /// In en, this message translates to:
  /// **'Application color theme'**
  String get applicationColorTheme;

  /// Player speed selection dropdown label
  ///
  /// In en, this message translates to:
  /// **'Player speed rate'**
  String get playerSpeedRate;

  /// Media directory selection dropdown label
  ///
  /// In en, this message translates to:
  /// **'Media directory'**
  String get mediaDirectory;

  /// Confirmation message for deleting all media files
  ///
  /// In en, this message translates to:
  /// **'This will delete ALL downloaded media files'**
  String get deleteAllDownloadedMediaFiles;

  /// Confirmation message for deleting all metadata
  ///
  /// In en, this message translates to:
  /// **'This will delete ALL metadata for {count, plural, one{{count} recording} other{{count} recordings}},\ndownloaded media files will be retained.\nThis data can be downloaded from the server.'**
  String deleteAllMetadataMessage(int count);

  /// Confirmation dialog text for server cleanup
  ///
  /// In en, this message translates to:
  /// **'Delete all files on the server?'**
  String get deleteAllFilesOnServer;

  /// Confirmation dialog text for device cleanup
  ///
  /// In en, this message translates to:
  /// **'Delete all local files on the device?'**
  String get deleteAllLocalFilesOnDevice;

  /// Continue button in dialogs
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get continueButton;

  /// Tooltip for downloading format on server
  ///
  /// In en, this message translates to:
  /// **'Download this format and the best audio on the server (prepare for viewing)'**
  String get downloadThisFormatOnServer;

  /// Tooltip for copying URL fragment
  ///
  /// In en, this message translates to:
  /// **'Copy URL this fragment into clipboard'**
  String get copyUrlFragmentToClipboard;

  /// Best video and audio format option
  ///
  /// In en, this message translates to:
  /// **'Best video and audio (b)'**
  String get bestVideoAudio;

  /// Best audio format option
  ///
  /// In en, this message translates to:
  /// **'Best audio (ba*)'**
  String get bestAudio;

  /// Header for common available formats section
  ///
  /// In en, this message translates to:
  /// **'Common available formats:'**
  String get commonAvailableFormats;

  /// Header for the available formats section
  ///
  /// In en, this message translates to:
  /// **'Available formats:'**
  String get availableFormats;

  /// Number of available formats
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{{count} format} other{{count} formats}}'**
  String formatsCount(int count);

  /// Tooltip for downloading exact format
  ///
  /// In en, this message translates to:
  /// **'Download exact this format (prepare this format for viewing)'**
  String get downloadExactFormat;

  /// Shows selected time position
  ///
  /// In en, this message translates to:
  /// **'Selected position: {position}'**
  String selectedPosition(String position);

  /// Error message when seek position is too long
  ///
  /// In en, this message translates to:
  /// **'Position exceeds video duration'**
  String get positionExceedsVideoDuration;

  /// Tooltip for cleaning server content
  ///
  /// In en, this message translates to:
  /// **'Clean all downloaded content on the server'**
  String get cleanAllDownloadedContentOnServer;

  /// Tooltip for cleaning device content
  ///
  /// In en, this message translates to:
  /// **'Clean all downloaded media from the device'**
  String get cleanAllDownloadedMediaFromDevice;

  /// Loading text for downloads
  ///
  /// In en, this message translates to:
  /// **'Downloads info is loading...'**
  String get downloadsInfoIsLoading;

  /// Tooltip for copying video URL
  ///
  /// In en, this message translates to:
  /// **'Copy video URL to the clipboard'**
  String get copyVideoUrlToClipboard;

  /// Tooltip for re-downloading format
  ///
  /// In en, this message translates to:
  /// **'Download this format again on the server (prepare for viewing)'**
  String get downloadThisFormatAgainOnServer;

  /// Tooltip for opening with MediaKit
  ///
  /// In en, this message translates to:
  /// **'Open with MediaKit with handler'**
  String get openWithMediaKitHandler;

  /// Menu item text
  ///
  /// In en, this message translates to:
  /// **'Play with embedded mpv player with horizontal flip'**
  String get playWithEmbeddedMpvPlayerWithHorizontalFlip;

  /// Error message when file cannot be opened
  ///
  /// In en, this message translates to:
  /// **'Could not open file'**
  String get couldNotOpenFile;

  /// Menu item to open file location in file manager
  ///
  /// In en, this message translates to:
  /// **'Open file location...'**
  String get openFileLocation;

  /// Error message when file location cannot be opened
  ///
  /// In en, this message translates to:
  /// **'Could not open file location'**
  String get couldNotOpenFileLocation;

  /// Menu item to copy file to Downloads folder
  ///
  /// In en, this message translates to:
  /// **'Copy to Downloads'**
  String get copyToDownloads;

  /// Success message when file is copied
  ///
  /// In en, this message translates to:
  /// **'Copied to Downloads: {fileName}'**
  String copiedToDownloads(String fileName);

  /// Error message when file copy fails
  ///
  /// In en, this message translates to:
  /// **'Failed to copy file'**
  String get copyToDownloadsFailed;

  /// Menu item to share file via system share dialog
  ///
  /// In en, this message translates to:
  /// **'Share file...'**
  String get shareFile;

  /// Tooltip for downloaded file
  ///
  /// In en, this message translates to:
  /// **'Local file is downloaded. Click to play.'**
  String get localFileDownloadedClickToPlay;

  /// Tooltip for download button
  ///
  /// In en, this message translates to:
  /// **'Download media to local storage'**
  String get downloadMediaToLocalStorage;

  /// Tooltip for mark as seen
  ///
  /// In en, this message translates to:
  /// **'Mark this recording as seen'**
  String get markRecordingAsSeen;

  /// Tooltip for mark as unseen
  ///
  /// In en, this message translates to:
  /// **'Mark this recording as unseen'**
  String get markRecordingAsUnseen;

  /// User quota information
  ///
  /// In en, this message translates to:
  /// **'Quota: {quota}'**
  String quota(String quota);

  /// Used storage information
  ///
  /// In en, this message translates to:
  /// **'Used: {used}'**
  String used(String used);

  /// Free storage information
  ///
  /// In en, this message translates to:
  /// **'Free: {free}'**
  String free(String free);

  /// Number of files
  ///
  /// In en, this message translates to:
  /// **'{files, plural, one{{files} file} other{{files} files}}'**
  String files(int files);

  /// Local storage information
  ///
  /// In en, this message translates to:
  /// **'Local: {local}'**
  String local(String local);

  /// Storage information
  ///
  /// In en, this message translates to:
  /// **'Storage: {storage}'**
  String storage(String storage);

  /// Number of recordings
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{{count} recording} other{{count} recordings}}'**
  String recordings(int count);

  /// Files count and total size
  ///
  /// In en, this message translates to:
  /// **'{number, plural, one{{number} file} other{{number} files}}, total size: {size}'**
  String filesWithSize(int number, String size);

  /// Button text for cleaning stale media
  ///
  /// In en, this message translates to:
  /// **'Clean stale downloaded media'**
  String get cleanStaleDownloadedMedia;

  /// Files cleaned message
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{Cleaned {count} file, {size}} other{Cleaned {count} files, {size}}}'**
  String filesCleanedMessage(int count, String size);

  /// Button text for cleaning all media
  ///
  /// In en, this message translates to:
  /// **'Clean ALL downloaded media'**
  String get cleanAllDownloadedMedia;

  /// Button text for cleaning metadata
  ///
  /// In en, this message translates to:
  /// **'Clean ALL metadata for {count, plural, one{{count} recording} other{{count} recordings}}'**
  String cleanAllMetadataForRecordings(int count);

  /// Local data path information
  ///
  /// In en, this message translates to:
  /// **'Data local path: {path}'**
  String dataLocalPath(String path);

  /// Local media path information
  ///
  /// In en, this message translates to:
  /// **'Downloaded local media path: {path}'**
  String downloadedLocalMediaPath(String path);

  /// Progress message when cleaning stale files
  ///
  /// In en, this message translates to:
  /// **'cleaning stale media local files...'**
  String get cleaningStaleMediaLocalFiles;

  /// Tooltip message for playing media
  ///
  /// In en, this message translates to:
  /// **'{filename} tap to play in embedding player'**
  String tapToPlayInEmbeddingPlayer(String filename);

  /// Message when there are no downloads
  ///
  /// In en, this message translates to:
  /// **'No downloads for recording'**
  String get noDownloadsForRecording;

  /// Header for downloads table
  ///
  /// In en, this message translates to:
  /// **'Files for this recording'**
  String get filesForThisRecording;

  /// Table header for format column
  ///
  /// In en, this message translates to:
  /// **'format'**
  String get formatHeader;

  /// Table header for resolution column
  ///
  /// In en, this message translates to:
  /// **'resolution'**
  String get resolutionHeader;

  /// Table header for fps column
  ///
  /// In en, this message translates to:
  /// **'fps'**
  String get fpsHeader;

  /// Table header for size column
  ///
  /// In en, this message translates to:
  /// **'size'**
  String get sizeHeader;

  /// ID column header
  ///
  /// In en, this message translates to:
  /// **'id'**
  String get id;

  /// URL column header
  ///
  /// In en, this message translates to:
  /// **'URL'**
  String get url;

  /// Extension column header
  ///
  /// In en, this message translates to:
  /// **'ext'**
  String get ext;

  /// Resolution column header
  ///
  /// In en, this message translates to:
  /// **'resolution'**
  String get resolution;

  /// FPS column header
  ///
  /// In en, this message translates to:
  /// **'fps'**
  String get fps;

  /// Format column header
  ///
  /// In en, this message translates to:
  /// **'format'**
  String get format;

  /// Preparing message with ellipsis
  ///
  /// In en, this message translates to:
  /// **'preparing...'**
  String get preparingEllipsis;

  /// Successfully added message
  ///
  /// In en, this message translates to:
  /// **'{title} successfully added'**
  String successfullyAddedMessage(String title);

  /// Adding URL message
  ///
  /// In en, this message translates to:
  /// **'Adding url {url}...'**
  String addingUrlWithVariable(String url);

  /// Created at with date and time ago
  ///
  /// In en, this message translates to:
  /// **'Created at: {date} ({timeAgo})'**
  String createdAtWithDate(String date, String timeAgo);

  /// Updated at with date and time ago
  ///
  /// In en, this message translates to:
  /// **'Updated at: {date} ({timeAgo})'**
  String updatedAtWithDate(String date, String timeAgo);

  /// The first line of a local download in progress: its status
  ///
  /// In en, this message translates to:
  /// **'Local download {status}:'**
  String localDownloadHeader(String status);

  /// The speed of a local download, in MB/s, on its figures line
  ///
  /// In en, this message translates to:
  /// **'≈ {speed} MB/s'**
  String localDownloadSpeed(String speed);

  /// The time a local download has left, on its figures line
  ///
  /// In en, this message translates to:
  /// **'ETA {eta}'**
  String localDownloadEta(String eta);

  /// Recordings cleaned message
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{Cleaned {count} recording} other{Cleaned {count} recordings}}'**
  String recordingsCleanedMessage(int count);

  /// Copied to clipboard message
  ///
  /// In en, this message translates to:
  /// **'{text} copied to clipboard'**
  String copiedToClipboardMessage(String text);

  /// Quota label with value
  ///
  /// In en, this message translates to:
  /// **'Quota: {quota}'**
  String quotaLabel(String quota);

  /// Used label with value
  ///
  /// In en, this message translates to:
  /// **'Used: {used}'**
  String usedLabel(String used);

  /// Free label with value
  ///
  /// In en, this message translates to:
  /// **'Free: {free}'**
  String freeLabel(String free);

  /// Files label with count
  ///
  /// In en, this message translates to:
  /// **'{files, plural, one{{files} file} other{{files} files}}'**
  String filesLabel(int files);

  /// Local label with value
  ///
  /// In en, this message translates to:
  /// **'Local: {local}'**
  String localLabel(String local);

  /// Storage label with value
  ///
  /// In en, this message translates to:
  /// **'Storage: {storage}'**
  String storageLabel(String storage);

  /// Recordings label with count
  ///
  /// In en, this message translates to:
  /// **'{recordings, plural, one{{recordings} recording} other{{recordings} recordings}}'**
  String recordingsLabel(int recordings);

  /// Files count and total size label
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{{count} file} other{{count} files}}, total size: {size}'**
  String filesTotalSizeLabel(int count, String size);

  /// Blocked at label with date
  ///
  /// In en, this message translates to:
  /// **'Blocked at {date}'**
  String blockedAtLabel(String date);

  /// Slow playback speed label
  ///
  /// In en, this message translates to:
  /// **'slow'**
  String get speedSlow;

  /// Normal playback speed label
  ///
  /// In en, this message translates to:
  /// **'normal'**
  String get speedNormal;

  /// Medium playback speed label
  ///
  /// In en, this message translates to:
  /// **'medium'**
  String get speedMedium;

  /// Fast playback speed label
  ///
  /// In en, this message translates to:
  /// **'fast'**
  String get speedFast;

  /// Very fast playback speed label
  ///
  /// In en, this message translates to:
  /// **'very fast'**
  String get speedVeryFast;

  /// Super fast playback speed label
  ///
  /// In en, this message translates to:
  /// **'super fast'**
  String get speedSuperFast;

  /// TaskStatus.enqueued localization
  ///
  /// In en, this message translates to:
  /// **'enqueued'**
  String get taskStatusEnqueued;

  /// TaskStatus.running localization
  ///
  /// In en, this message translates to:
  /// **'running'**
  String get taskStatusRunning;

  /// TaskStatus.complete localization
  ///
  /// In en, this message translates to:
  /// **'complete'**
  String get taskStatusComplete;

  /// TaskStatus.notFound localization
  ///
  /// In en, this message translates to:
  /// **'not found'**
  String get taskStatusNotFound;

  /// TaskStatus.failed localization
  ///
  /// In en, this message translates to:
  /// **'failed'**
  String get taskStatusFailed;

  /// TaskStatus.canceled localization
  ///
  /// In en, this message translates to:
  /// **'canceled'**
  String get taskStatusCanceled;

  /// TaskStatus.waitingToRetry localization
  ///
  /// In en, this message translates to:
  /// **'waiting to retry'**
  String get taskStatusWaitingToRetry;

  /// TaskStatus.paused localization
  ///
  /// In en, this message translates to:
  /// **'paused'**
  String get taskStatusPaused;

  /// Message shown when media is being cached during playback
  ///
  /// In en, this message translates to:
  /// **'Caching media. After download completes, playback will use the downloaded file.'**
  String get cachingMedia;

  /// Success message when playback switched to local file
  ///
  /// In en, this message translates to:
  /// **'Now playing from local file: {filename}'**
  String nowPlayingFromLocalFile(String filename);

  /// Error message when local file is missing
  ///
  /// In en, this message translates to:
  /// **'Local file not found: {filename}'**
  String localFileNotFound(String filename);

  /// Error message when switching to local file fails
  ///
  /// In en, this message translates to:
  /// **'Failed to switch to local file: {error}'**
  String failedToSwitchToLocalFile(String error);

  /// Action that starts casting a recording to a browser on a television
  ///
  /// In en, this message translates to:
  /// **'Cast to TV'**
  String get tvCast;

  /// Shown when casting is asked for but no download is ready
  ///
  /// In en, this message translates to:
  /// **'No file is ready on the server yet'**
  String get tvNoReadyDownload;

  /// Title of the pairing dialog
  ///
  /// In en, this message translates to:
  /// **'Connect to a television'**
  String get tvPairTitle;

  /// Instruction in the pairing dialog
  ///
  /// In en, this message translates to:
  /// **'Open the /tv page in the television browser and type the code it shows'**
  String get tvPairHint;

  /// Label of the pairing code field
  ///
  /// In en, this message translates to:
  /// **'Pairing code'**
  String get tvPairCodeLabel;

  /// Button that opens the QR scanner
  ///
  /// In en, this message translates to:
  /// **'Scan'**
  String get tvPairScan;

  /// Button that submits the pairing code
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get tvPairConnect;

  /// Shown when pairing is refused
  ///
  /// In en, this message translates to:
  /// **'The code is unknown or has expired'**
  String get tvPairingFailed;

  /// Title of the QR scanner screen
  ///
  /// In en, this message translates to:
  /// **'Scan the code'**
  String get tvScanTitle;

  /// Instruction on the QR scanner screen
  ///
  /// In en, this message translates to:
  /// **'Point the camera at the code on the television'**
  String get tvScanHint;

  /// Cast status
  ///
  /// In en, this message translates to:
  /// **'Playing on the television'**
  String get tvStatusPlaying;

  /// Cast status
  ///
  /// In en, this message translates to:
  /// **'Paused on the television'**
  String get tvStatusPaused;

  /// Cast status
  ///
  /// In en, this message translates to:
  /// **'Loading on the television'**
  String get tvStatusLoading;

  /// Cast status
  ///
  /// In en, this message translates to:
  /// **'Television is ready'**
  String get tvStatusReady;

  /// Cast status
  ///
  /// In en, this message translates to:
  /// **'Television is not connected'**
  String get tvStatusDisconnected;

  /// Ends the cast session; the television shows a new pairing code
  ///
  /// In en, this message translates to:
  /// **'Disconnect the television'**
  String get tvDisconnect;

  /// Transport control
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get tvPlay;

  /// Transport control
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get tvPause;

  /// Hands playback back to the device at the television's position
  ///
  /// In en, this message translates to:
  /// **'Stop casting'**
  String get tvStop;

  /// Shown when a cast command fails
  ///
  /// In en, this message translates to:
  /// **'The television did not take the command'**
  String get tvCommandFailed;

  /// Shown when the cast session cannot be read
  ///
  /// In en, this message translates to:
  /// **'Lost the connection to the television'**
  String get tvSessionLost;

  /// Receiver reported an unsupported codec
  ///
  /// In en, this message translates to:
  /// **'The television cannot play this format'**
  String get tvErrorUnsupportedMedia;

  /// Receiver reported a playback failure
  ///
  /// In en, this message translates to:
  /// **'Playback failed on the television'**
  String get tvErrorPlayback;

  /// Title of the collapsible section under the player with the recording's and the player's details
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get playbackDetails;

  /// Shown when cleaning stale downloaded media fails unexpectedly
  ///
  /// In en, this message translates to:
  /// **'Cleaning stale media failed: {error}'**
  String cleanStaleMediaFailed(String error);

  /// Title of the screen shortcuts help dialog
  ///
  /// In en, this message translates to:
  /// **'Keyboard shortcuts'**
  String get keyboardShortcuts;

  /// Help entry for opening the keyboard shortcuts dialog
  ///
  /// In en, this message translates to:
  /// **'Show this help'**
  String get showShortcutHelp;

  /// No description provided for @selectPreviousRecording.
  ///
  /// In en, this message translates to:
  /// **'Select previous recording'**
  String get selectPreviousRecording;

  /// No description provided for @selectNextRecording.
  ///
  /// In en, this message translates to:
  /// **'Select next recording'**
  String get selectNextRecording;

  /// No description provided for @openSelectedRecording.
  ///
  /// In en, this message translates to:
  /// **'Open selected recording'**
  String get openSelectedRecording;

  /// No description provided for @openRecordingInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Open recording in browser'**
  String get openRecordingInBrowser;

  /// No description provided for @submitMediaUrl.
  ///
  /// In en, this message translates to:
  /// **'Add media from the entered URL'**
  String get submitMediaUrl;

  /// No description provided for @seekByTenSeconds.
  ///
  /// In en, this message translates to:
  /// **'Seek by 10 seconds'**
  String get seekByTenSeconds;

  /// No description provided for @seekByThirtySeconds.
  ///
  /// In en, this message translates to:
  /// **'Seek by 30 seconds'**
  String get seekByThirtySeconds;

  /// No description provided for @seekByMinute.
  ///
  /// In en, this message translates to:
  /// **'Seek by 1 minute'**
  String get seekByMinute;

  /// No description provided for @seekByFiveMinutes.
  ///
  /// In en, this message translates to:
  /// **'Seek by 5 minutes'**
  String get seekByFiveMinutes;

  /// No description provided for @changeVolumeByFivePercent.
  ///
  /// In en, this message translates to:
  /// **'Change volume by 5%'**
  String get changeVolumeByFivePercent;

  /// No description provided for @selectFirstLastRecording.
  ///
  /// In en, this message translates to:
  /// **'Select the first or last recording'**
  String get selectFirstLastRecording;

  /// No description provided for @goBackOrClose.
  ///
  /// In en, this message translates to:
  /// **'Go back or close this screen'**
  String get goBackOrClose;

  /// No description provided for @playOrPause.
  ///
  /// In en, this message translates to:
  /// **'Play or pause recording'**
  String get playOrPause;

  /// Confirmation naming the local media file to delete
  ///
  /// In en, this message translates to:
  /// **'Delete the local file {filename}?'**
  String deleteLocalFileConfirmation(String filename);

  /// No description provided for @confirmWithEnter.
  ///
  /// In en, this message translates to:
  /// **'Enter — confirm'**
  String get confirmWithEnter;

  /// No description provided for @cancelWithEscape.
  ///
  /// In en, this message translates to:
  /// **'Esc — cancel'**
  String get cancelWithEscape;

  /// No description provided for @showDialogShortcutHelp.
  ///
  /// In en, this message translates to:
  /// **'? — show dialog help'**
  String get showDialogShortcutHelp;

  /// Filter strip chip toggling seen recordings
  ///
  /// In en, this message translates to:
  /// **'Seen'**
  String get filterSeen;

  /// Filter strip chip toggling hidden recordings
  ///
  /// In en, this message translates to:
  /// **'Hidden'**
  String get filterHidden;

  /// Filter strip chip showing only locally downloaded recordings
  ///
  /// In en, this message translates to:
  /// **'Local'**
  String get filterLocal;

  /// Filter strip chip showing only recordings with a server file
  ///
  /// In en, this message translates to:
  /// **'Server'**
  String get filterServer;

  /// Filter strip chip showing only audio recordings
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get filterAudio;

  /// Filter strip chip showing only video recordings
  ///
  /// In en, this message translates to:
  /// **'Video'**
  String get filterVideo;

  /// Filter strip chip label for extractor filter
  ///
  /// In en, this message translates to:
  /// **'Extractor'**
  String get filterExtractor;

  /// Option to clear the extractor filter
  ///
  /// In en, this message translates to:
  /// **'All extractors'**
  String get allExtractors;

  /// Filter strip chip showing only untagged recordings
  ///
  /// In en, this message translates to:
  /// **'Untagged'**
  String get filterUntagged;

  /// Chip button clearing active session filters
  ///
  /// In en, this message translates to:
  /// **'Clear filters'**
  String get clearFilters;

  /// Button in empty library state resetting active session filters
  ///
  /// In en, this message translates to:
  /// **'Reset filters'**
  String get resetFilters;

  /// Title of the Tags tab and tags section
  ///
  /// In en, this message translates to:
  /// **'Tags'**
  String get tags;

  /// Action chip label to attach or create a tag on a recording
  ///
  /// In en, this message translates to:
  /// **'+ Tag'**
  String get addTag;

  /// Title of the tag picker sheet or dialog
  ///
  /// In en, this message translates to:
  /// **'Add tag'**
  String get addTagTitle;

  /// Hint text for tag name input
  ///
  /// In en, this message translates to:
  /// **'Tag name'**
  String get tagNameHint;

  /// Option to create a new tag and attach it to the recording
  ///
  /// In en, this message translates to:
  /// **'Create \"{name}\"'**
  String createAndAttachTag(String name);

  /// Tooltip for removing a tag from a recording
  ///
  /// In en, this message translates to:
  /// **'Remove tag'**
  String get removeTagTooltip;

  /// Snackbar confirming tag attachment
  ///
  /// In en, this message translates to:
  /// **'Tag added'**
  String get tagAdded;

  /// Snackbar confirming tag detachment
  ///
  /// In en, this message translates to:
  /// **'Tag removed'**
  String get tagRemoved;

  /// Snackbar shown when a tag mutation fails
  ///
  /// In en, this message translates to:
  /// **'Failed to update tags: {error}'**
  String tagMutationFailed(String error);

  /// Validation error for empty tag name
  ///
  /// In en, this message translates to:
  /// **'Tag name cannot be empty'**
  String get tagErrorEmpty;

  /// Validation error for tag name longer than 50 Unicode runes
  ///
  /// In en, this message translates to:
  /// **'Tag name must be 50 characters or fewer'**
  String get tagErrorTooLong;

  /// Validation error for disallowed characters in a tag name
  ///
  /// In en, this message translates to:
  /// **'Use only letters, numbers, spaces, hyphens, and underscores'**
  String get tagErrorInvalidChars;

  /// Inline error shown on HTTP 409 Conflict when creating or renaming a tag
  ///
  /// In en, this message translates to:
  /// **'A tag with this name already exists'**
  String get tagErrorDuplicate;

  /// Notice shown when tag mutations are unavailable offline
  ///
  /// In en, this message translates to:
  /// **'Offline — tag editing requires server connection'**
  String get tagsOfflineNotice;

  /// Notice shown when the server answers 404 to /api/tags
  ///
  /// In en, this message translates to:
  /// **'Tags are not supported by this server version'**
  String get tagsUnsupportedNotice;

  /// Empty state text in Settings -> Tags
  ///
  /// In en, this message translates to:
  /// **'No tags yet'**
  String get noTagsYet;

  /// Input placeholder for adding one or multiple tags in Settings -> Tags
  ///
  /// In en, this message translates to:
  /// **'Add tag (or comma-separated list)'**
  String get addTagsHint;

  /// Button label to add tags
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get addButton;

  /// Button opening the localized starter tag set picker
  ///
  /// In en, this message translates to:
  /// **'Add starter set'**
  String get addStarterSet;

  /// Dialog title for choosing starter tags
  ///
  /// In en, this message translates to:
  /// **'Starter tag set'**
  String get starterSetTitle;

  /// Helper text inside the starter tag set dialog
  ///
  /// In en, this message translates to:
  /// **'Choose tags to add to your library. Existing tags are kept untouched.'**
  String get starterSetDescription;

  /// Starter set tag: News
  ///
  /// In en, this message translates to:
  /// **'News'**
  String get starterTagNews;

  /// Starter set tag: Films
  ///
  /// In en, this message translates to:
  /// **'Films'**
  String get starterTagFilms;

  /// Starter set tag: Commentary
  ///
  /// In en, this message translates to:
  /// **'Commentary'**
  String get starterTagCommentary;

  /// Starter set tag: Entertainment
  ///
  /// In en, this message translates to:
  /// **'Entertainment'**
  String get starterTagEntertainment;

  /// Starter set tag: Audiobooks
  ///
  /// In en, this message translates to:
  /// **'Audiobooks'**
  String get starterTagAudiobooks;

  /// Starter set tag: Music
  ///
  /// In en, this message translates to:
  /// **'Music'**
  String get starterTagMusic;

  /// Dialog title for renaming a tag
  ///
  /// In en, this message translates to:
  /// **'Rename tag'**
  String get renameTag;

  /// Action button to rename a tag
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get rename;

  /// Dialog title or tooltip for deleting a tag
  ///
  /// In en, this message translates to:
  /// **'Delete tag'**
  String get deleteTag;

  /// Confirm delete button
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// Toggle multi-select mode in Settings -> Tags
  ///
  /// In en, this message translates to:
  /// **'Select'**
  String get selectTags;

  /// Batch delete button label in Settings -> Tags
  ///
  /// In en, this message translates to:
  /// **'Delete selected ({count})'**
  String deleteSelectedTags(int count);

  /// Confirmation message when deleting a tag assigned to one or more recordings
  ///
  /// In en, this message translates to:
  /// **'Delete tag \"{name}\"? It will be detached from {count, plural, one{{count} recording} other{{count} recordings}}.'**
  String deleteTagConfirmMessage(String name, int count);

  /// Confirmation message when batch-deleting tags with assigned recordings
  ///
  /// In en, this message translates to:
  /// **'Delete {tagCount, plural, one{{tagCount} selected tag} other{{tagCount} selected tags}}? This will detach {linkCount, plural, one{{linkCount} recording link} other{{linkCount} recording links}}.'**
  String deleteTagsBatchConfirmMessage(int tagCount, int linkCount);

  /// Subtitle showing how many recordings carry a tag
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{0 recordings} one{{count} recording} other{{count} recordings}}'**
  String tagRecordingsCount(int count);

  /// Generic save button
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// Title of the unified Cast receiver picker
  ///
  /// In en, this message translates to:
  /// **'Cast to receiver'**
  String get castPickerTitle;

  /// Section header for Chromecast receivers in the picker
  ///
  /// In en, this message translates to:
  /// **'Chromecast'**
  String get castSectionChromecast;

  /// Section header for paired browser TV receivers in the picker
  ///
  /// In en, this message translates to:
  /// **'Browser TV'**
  String get castSectionBrowserTv;

  /// Row label for a paired browser TV session
  ///
  /// In en, this message translates to:
  /// **'Browser TV'**
  String get castBrowserTvLabel;

  /// Row label for a paired browser TV session when multiple live sessions exist
  ///
  /// In en, this message translates to:
  /// **'Browser TV ({shortId})'**
  String castBrowserTvLabelWithId(String shortId);

  /// Banner in picker showing the currently connected Chromecast
  ///
  /// In en, this message translates to:
  /// **'Connected to {device}'**
  String castActiveDeviceBanner(String device);

  /// One-tap action to cast the current recording to the already connected Chromecast
  ///
  /// In en, this message translates to:
  /// **'Cast here'**
  String get castHere;

  /// Status shown while LAN mDNS discovery is scanning
  ///
  /// In en, this message translates to:
  /// **'Searching for Chromecast devices…'**
  String get castScanning;

  /// Empty state when mDNS discovery finds no Chromecast devices
  ///
  /// In en, this message translates to:
  /// **'No Chromecast devices found on the local network'**
  String get castNoChromecastFound;

  /// Non-blocking warning when mDNS discovery fails or Local Network permission is denied
  ///
  /// In en, this message translates to:
  /// **'Automatic device discovery is unavailable — add a Chromecast by IP address below'**
  String get castDiscoveryUnavailable;

  /// Action opening the manual Chromecast IP entry dialog
  ///
  /// In en, this message translates to:
  /// **'Add Chromecast by IP'**
  String get castAddByIp;

  /// Action opening the browser TV pairing dialog
  ///
  /// In en, this message translates to:
  /// **'Pair browser TV'**
  String get castPairBrowserTv;

  /// Title of the manual Chromecast endpoint dialog
  ///
  /// In en, this message translates to:
  /// **'Add Chromecast by IP'**
  String get castManualDialogTitle;

  /// Host input label in manual Chromecast dialog
  ///
  /// In en, this message translates to:
  /// **'IP address or hostname'**
  String get castManualHostLabel;

  /// Host input hint in manual Chromecast dialog
  ///
  /// In en, this message translates to:
  /// **'192.168.1.50'**
  String get castManualHostHint;

  /// Port input label in manual Chromecast dialog
  ///
  /// In en, this message translates to:
  /// **'Port'**
  String get castManualPortLabel;

  /// Optional friendly name label in manual Chromecast dialog
  ///
  /// In en, this message translates to:
  /// **'Name (optional)'**
  String get castManualNameLabel;

  /// Validation error for invalid Chromecast host
  ///
  /// In en, this message translates to:
  /// **'Enter a valid IP address or hostname'**
  String get castManualInvalidHost;

  /// Validation error for invalid Chromecast port
  ///
  /// In en, this message translates to:
  /// **'Port must be between 1 and 65535'**
  String get castManualInvalidPort;

  /// Tooltip for deleting a manually saved Chromecast endpoint
  ///
  /// In en, this message translates to:
  /// **'Remove saved Chromecast'**
  String get castRemoveManualDevice;

  /// Status while establishing TLS connection to Chromecast
  ///
  /// In en, this message translates to:
  /// **'Connecting to {device}…'**
  String castStatusConnecting(String device);

  /// Status while launching or loading media on Chromecast
  ///
  /// In en, this message translates to:
  /// **'Loading on {device}…'**
  String castStatusLoading(String device);

  /// Status while Chromecast is buffering
  ///
  /// In en, this message translates to:
  /// **'Buffering on {device}…'**
  String castStatusBuffering(String device);

  /// Status while Chromecast is playing
  ///
  /// In en, this message translates to:
  /// **'Playing on {device}'**
  String castStatusPlaying(String device);

  /// Status while Chromecast is paused
  ///
  /// In en, this message translates to:
  /// **'Paused on {device}'**
  String castStatusPaused(String device);

  /// Status when Chromecast is idle and ready
  ///
  /// In en, this message translates to:
  /// **'Ready on {device}'**
  String castStatusReady(String device);

  /// Error when TLS connection or handshake to Chromecast fails
  ///
  /// In en, this message translates to:
  /// **'Could not connect to Chromecast'**
  String get castErrorConnectionFailed;

  /// Error when launching Default Media Receiver fails
  ///
  /// In en, this message translates to:
  /// **'Could not start receiver app on Chromecast'**
  String get castErrorLaunchFailed;

  /// Error when Chromecast rejects the media with LOAD_FAILED
  ///
  /// In en, this message translates to:
  /// **'Chromecast cannot play this format'**
  String get castErrorUnsupportedMedia;

  /// Error when Chromecast reports media playback error
  ///
  /// In en, this message translates to:
  /// **'Playback failed on Chromecast'**
  String get castErrorPlaybackFailed;

  /// Error when Chromecast socket drops or heartbeat times out
  ///
  /// In en, this message translates to:
  /// **'Lost connection to Chromecast'**
  String get castErrorConnectionLost;

  /// Notice when another app or sender takes over the Chromecast
  ///
  /// In en, this message translates to:
  /// **'Chromecast playback was stopped by another app or device'**
  String get castErrorTakenOver;

  /// Tooltip for muting Chromecast audio
  ///
  /// In en, this message translates to:
  /// **'Mute'**
  String get castVolumeMute;

  /// Tooltip for unmuting Chromecast audio
  ///
  /// In en, this message translates to:
  /// **'Unmute'**
  String get castVolumeUnmute;

  /// Semantic label for Chromecast volume slider
  ///
  /// In en, this message translates to:
  /// **'Chromecast volume'**
  String get castVolumeSlider;

  /// Subtle hint shown on native builds when editing tags offline
  ///
  /// In en, this message translates to:
  /// **'Offline — tag edits will sync when connected'**
  String get tagsOfflineSyncHint;

  /// Confirmation message for deleting all metadata when unsent offline progress or tag changes remain
  ///
  /// In en, this message translates to:
  /// **'This will delete ALL metadata for {count, plural, one{{count} recording} other{{count} recordings}},\ndownloaded media files will be retained.\nWarning: {unsentCount, plural, one{{unsentCount} recording has} other{{unsentCount} recordings have}} unsent progress or tag changes. They will be kept in the offline queue and synced when the server is reachable.'**
  String deleteAllMetadataUnsentWarning(int count, int unsentCount);

  /// Action button in player to jump to a newer position reported by the server
  ///
  /// In en, this message translates to:
  /// **'Re-read position ({position})'**
  String rereadPositionButton(String position);

  /// Non-blocking banner message in player when the server refused a stale local position
  ///
  /// In en, this message translates to:
  /// **'Server has a newer position: {position}'**
  String refusedPositionBannerMessage(String position);

  /// Tooltip or label to dismiss a non-blocking banner
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get dismiss;
}

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>['en', 'ru'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ru':
      return AppLocalizationsRu();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
